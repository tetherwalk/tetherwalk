// SPDX-License-Identifier: GPL-3.0-or-later

// A report bundle built by the portal's own code (portal/project/report_bundle.gd, run headless by check_bundle.gd) is opened by the
// reader wrote (tools/report-load.mjs). The format is. Skips with no Godot; the part that starts the
// emulator on the bundle's game skips with no ROM. Run by `node --test portal/*.test.mjs`.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot } from '../harness/lib/platform.mjs';
import { readBundle, checkpointEntries, sha1, run, findBase } from '../tools/report-load.mjs';
import { readConf } from '../tools/local-paths.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const tmp = mkdtempSync(join(tmpdir(), 'bt3-bundle-'));
test.after(() => rmSync(tmp, { recursive: true, force: true }));

const EMERALD_SHA1 = 'f3ae088181bf583e55daf962a92bb46f4f1d07b7'; // the supported Emerald (USA, Europe) dump, as rom_library.gd lists it

function fakeSav() {
  const b = Buffer.alloc(131072);
  for (let i = 0; i < b.length; i++) b[i] = (i * 5 + 3) & 0xff;
  b.writeUInt32LE(0x08012025, 0xff8);
  return b;
}

// Builds the bundle with Godot; returns its path (or null when Godot is not there)
function build(sha) {
  const src = join(tmp, 'src'); mkdirSync(src, { recursive: true });
  const sav = fakeSav();
  writeFileSync(join(src, 'sav.bin'), sav);
  writeFileSync(join(src, 'index.json'), JSON.stringify({ v: 1, pairs: {}, solo: [{ id: 'solo-1', t: 1790000000, zone: 'Route 102', n: 1 }] }));
  const state = Buffer.from('not a real state, only bytes');
  writeFileSync(join(src, 'solo-1.ss'), state);
  const data = join(tmp, 'data'); mkdirSync(data, { recursive: true });
  const out = join(tmp, 'report.zip');
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_bundle.gd', '--', `--src=${src}`, `--sha=${sha}`, `--out=${out}`],
    { encoding: 'utf8', timeout: 120_000, windowsHide: true, env: { ...process.env, XDG_DATA_HOME: data, APPDATA: data } });
  assert.equal(r.status, 0, `${r.stdout}\n${r.stderr}`);
  assert.ok(!/SCRIPT ERROR/.test(r.stdout + r.stderr), r.stdout + r.stderr);
  return { out, sav, state };
}

test('a bundle the portal writes is read whole by tools/report-load.mjs', { skip: !existsSync(GODOT) && 'no Godot' }, () => {
  const { out, sav, state } = build(EMERALD_SHA1);
  const b = readBundle(out);
  assert.deepEqual(b.problems, [], 'every file matches its size and sha1');
  assert.deepEqual(b.extras, [], 'nothing outside the manifest');
  const m = b.manifest;
  assert.equal(m.format, 3);
  assert.match(m.platform, /^(android|windows|linux)$/);
  assert.equal(m.rom.sha1, EMERALD_SHA1);
  assert.equal(m.rom.base_sha1, EMERALD_SHA1);
  assert.equal(m.rom.id, 'BPEE');
  assert.equal(m.rom.hack, null);
  assert.ok(Number.isInteger(m.build) && typeof m.build_hash === 'string');
  assert.match(m.time, /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/);
  assert.deepEqual(m.partner, { build: 41 }, 'the partner build the portal learnt (BT5b)');
  assert.deepEqual([...b.files.keys()].sort(), ['checkpoints/' + EMERALD_SHA1 + '/index.json', 'checkpoints/' + EMERALD_SHA1 + '/solo-1.ss', 'crash.txt', 'manifest.json', 'portal.cfg', 'saves/' + EMERALD_SHA1 + '.sav']);
  assert.ok(b.files.get('saves/' + EMERALD_SHA1 + '.sav').equals(sav));
  assert.ok(b.files.get('checkpoints/' + EMERALD_SHA1 + '/solo-1.ss').equals(state));
  assert.match(b.files.get('crash.txt').toString('utf8'), /^Build: /, 'the crash text starts with the build');
  for (const f of m.files) assert.equal(sha1(b.files.get(f.path)), f.sha1);
  const cfg = b.files.get('portal.cfg').toString('utf8');
  assert.match(cfg, /name="tester"[\s\S]*"name": "Ana"[\s\S]*tls:\/\/x:443/, 'the settings travel');
  assert.ok(!cfg.includes('abab') && cfg.includes('"secret": ""'), "a partner's secret never does: it opens their room");
  const cps = checkpointEntries(b);
  assert.equal(cps.length, 1);
  assert.equal(cps[0].id, 'solo-1');
  assert.ok(![...b.files.keys()].some((k) => /\.(gba|ips|ups|bps|png)$/i.test(k)), 'never a ROM, a patch or an image');
});

const conf = readConf();
const haveRom = !!findBase(EMERALD_SHA1, conf);
const haveHost = [join(ROOT, '.local', 'bin', 'coophost'), join(ROOT, '.local', 'bin', 'coophost.exe')].some(existsSync);
test('tools/report-load.mjs opens the portal bundle on the real game', { skip: (!existsSync(GODOT) && 'no Godot') || (!haveRom && 'no Emerald dump on this machine') || (!haveHost && 'the bench host is not built (sh harness/build.sh)'), timeout: 280_000 }, async () => {
  const { out } = build(EMERALD_SHA1);
  const lines = [];
  const r = await run([out, '--sav'], (l) => lines.push(l));
  assert.ok(r.players.length === 1, lines.join('\n'));
  assert.ok(lines.some((l) => /game BPEE/.test(l)), lines.join('\n'));
  assert.ok(!lines.some((l) => /PROBLEM/.test(l)), lines.join('\n'));
});
