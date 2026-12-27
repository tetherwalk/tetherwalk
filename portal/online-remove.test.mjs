// SPDX-License-Identifier: GPL-3.0-or-later

// "Remove player" in an online room, end to end on a real ROM (project/tests/check_online_remove.gd): two apps and the real relay
// (server/index.mjs).
//   flock -w 3600 ~/.cache/tetherwalk-godot.lock node --test portal/online-remove.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { existsSync, mkdirSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv, ownPorts, freePort } from '../harness/lib/platform.mjs';
import { findRom, readRoms } from '../tools/story-lib.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const rom = existsSync(GODOT) ? findRom(readRoms().find((r) => r.id === 'bpee')) : null;

async function startRelay(port) {
  const child = spawn(process.execPath, [join(ROOT, 'server', 'index.mjs'), String(port)], { env: { ...process.env, VOICE: 'off', HOST: '127.0.0.1' }, stdio: ['ignore', 'pipe', 'pipe'] });
  await new Promise((ok, bad) => {
    const t = setTimeout(() => bad(new Error('relay did not start')), 10000);
    child.stdout.on('data', (d) => { if (String(d).includes('listening')) { clearTimeout(t); ok(); } });
    child.on('exit', (c) => bad(new Error(`relay exited ${c}`)));
  });
  return child;
}

test('the host of an online room removes the guest, who stays out; the host comes back and the new code works (check_online_remove.gd)', { skip: !existsSync(GODOT) ? 'no Godot' : !rom && 'no BPEE dump', timeout: 900000 }, async () => {
  const scratch = scratchEnv('orem');
  const root = dirname(scratch.env.COOP_PORTAL_CFG);
  const port = freePort();
  const relay = await startRelay(port);
  try {
    const env = { ...scratch.env, ...ownPorts(), COOP_PORTAL_ROMS: join(root, 'roms') };
    delete env.COOP_PORTAL_CFG;
    mkdirSync(env.COOP_PORTAL_ROMS, { recursive: true });
    if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) spawnSync(GODOT, ['--headless', '--path', PROJECT, '--import'], { timeout: 180000 });
    const r = await new Promise((ok) => {
      const child = spawn(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_online_remove.gd', '--', `--rom=${rom}`, `--server=127.0.0.1:${port}`], { env, stdio: ['ignore', 'pipe', 'pipe'] });
      let text = '';
      child.stdout.on('data', (d) => { text += d; });
      child.stderr.on('data', (d) => { text += d; });
      const t = setTimeout(() => child.kill('SIGKILL'), 600000);
      child.on('close', (status) => { clearTimeout(t); ok({ status, text }); });
    });
    const out = r.text.split('\n').filter((l) => l.startsWith('ONLINEO '));
    const tail = () => [...out, r.text.slice(-2500)].join('\n');
    assert.ok(!/SCRIPT ERROR|Parse Error/.test(r.text), r.text.slice(-2500));
    assert.deepEqual(out.filter((l) => /=FAIL/.test(l)), [], tail());
    assert.ok(out.some((l) => l.startsWith('ONLINEO done failed=0')), tail());
    assert.equal(r.status, 0, tail());
  } finally { relay.kill('SIGKILL'); scratch.cleanup(); }
});
