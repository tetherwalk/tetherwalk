// SPDX-License-Identifier: GPL-3.0-or-later

// Self-update: version compare, manifest parse, the adapters, "no update"/"offline" staying quiet, a bad
// sha refused, never offered during a game. The portal's own code runs headless in Godot (check_update.gd, no ROM) against a local HTTP server.
import test from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { createHash, randomBytes } from 'node:crypto';
import { spawn } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { signManifest, publicKeyHex } from '../tools/sign-manifest.mjs';
import { findGodot, scratchEnv, freePort } from '../harness/lib/platform.mjs';
import { CODES } from './lang.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const skip = existsSync(GODOT) ? false : 'needs Godot';

const apk = Buffer.from('not really an apk, but bytes');
const sha = createHash('sha256').update(apk).digest('hex');
// a throwaway key made for this run: the real one never exists in the repository
const seed = randomBytes(32).toString('hex');
const otherSeed = randomBytes(32).toString('hex');
const manifest = (version, shaHex, signWith = seed) => {
  const m = { version, name: `build ${version}`, notes: 'test', files: { android: { url: `Tetherwalk-build${version}.apk`, sha256: shaHex, size: apk.length } } };
  return JSON.stringify(signWith ? { ...m, signature: signManifest(m, signWith) } : m);
};

test('self-update: the portal code, headless, against a local server', { skip }, async () => {
  const server = createServer((req, res) => {
    const u = req.url.split('?')[0];
    const send = (body, type = 'application/json') => { res.writeHead(200, { 'content-type': type }); res.end(body); };
    if (u === '/good/manifest.json') return send(manifest(99999, sha));
    if (u === '/badsha/manifest.json') return send(manifest(99999, 'f'.repeat(64)));
    if (u === '/unsigned/manifest.json') return send(manifest(99999, sha, null));
    if (u === '/wrongkey/manifest.json') return send(manifest(99999, sha, otherSeed));
    if (u === '/tampered/manifest.json') return send(manifest(99999, sha).replace(sha, 'e'.repeat(64)));
    if (u === '/same/manifest.json') return send(manifest(99999, sha));
    if (u === '/junk/manifest.json') return send('<html>nope</html>', 'text/html');
    if (u.endsWith('.apk') && u.includes('99999') && !u.startsWith('/slow/')) return send(apk, 'application/octet-stream');
    // a slow line sends one byte at a time; a stalled one sends a few and falls silent
    if (u === '/slow/manifest.json') return send(manifest(99999, sha));
    if (u.startsWith('/slow/') || u.startsWith('/stall/')) {
      res.writeHead(200, { 'content-type': 'application/octet-stream', 'content-length': apk.length });
      let i = 0;
      const tick = setInterval(() => {
        if (i >= (u.startsWith('/stall/') ? 5 : apk.length)) { clearInterval(tick); if (i >= apk.length) res.end(); return; }
        res.write(apk.subarray(i, ++i));
      }, 100);
      res.on('close', () => clearInterval(tick));
      return;
    }
    res.writeHead(404); res.end('no');
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const base = `http://127.0.0.1:${server.address().port}`;
  const closed = `http://127.0.0.1:${freePort()}`;
  const { env, cleanup } = scratchEnv('upd');
  try {
    // async spawn: the server above must keep answering while Godot runs
    const r = await new Promise((done) => {
      const p = spawn(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_update.gd', '--', `--base=${base}`, `--closed=${closed}`, `--sha=${sha}`, `--pub=${publicKeyHex(seed)}`], { env });
      let stdout = '', stderr = '';
      p.stdout.on('data', (d) => { stdout += d; });
      p.stderr.on('data', (d) => { stderr += d; });
      const timer = setTimeout(() => p.kill(), 240000);
      p.on('close', () => { clearTimeout(timer); done({ stdout, stderr }); });
    });
    const out = `${r.stdout}\n${r.stderr}`;
    const lines = out.split('\n').filter((l) => l.startsWith('UPD '));
    const failed = lines.filter((l) => l.includes('=FAIL'));
    assert.deepEqual(failed, [], out.slice(-3000));
    assert.ok(lines.some((l) => l.startsWith('UPD done failed=0')), out.slice(-3000));
    assert.ok(lines.length > 40, `only ${lines.length} checks ran`);
  } finally { server.close(); cleanup(); }
});

test('self-update: every new string is in the four tables', () => {
  for (const code of ['en', ...CODES]) {
    const t = JSON.parse(readFileSync(join(PROJECT, 'lang', `${code}.json`), 'utf8'));
    for (const k of ['A new version is available', 'Check for updates', 'You have the latest version.', 'Version %s is available. Your saves and settings are kept.']) assert.ok(k in t, `${code} lacks "${k}"`);
  }
});
