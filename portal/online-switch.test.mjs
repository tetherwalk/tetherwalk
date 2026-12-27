// SPDX-License-Identifier: GPL-3.0-or-later

// The online rooms switched on in Settings, and the notices of a server that is missing, off, full or restarted, end to end on a real ROM
// (project/tests/check_online_switch.gd): two apps and the real relay (server/index.mjs), which this test starts and kills on demand.
//   flock -w 3600 ~/.cache/tetherwalk-godot.lock node --test portal/online-switch.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv, ownPorts, freePort } from '../harness/lib/platform.mjs';
import { findRom, readRoms } from '../tools/story-lib.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const rom = existsSync(GODOT) ? findRom(readRoms().find((r) => r.id === 'bpee')) : null;

// one room at most: the second one asked for is refused as a full server refuses it
async function startRelay(port) {
  const child = spawn(process.execPath, [join(ROOT, 'server', 'index.mjs'), String(port)], { env: { ...process.env, VOICE: 'off', HOST: '127.0.0.1', MAX_ROOMS: '1' }, stdio: ['ignore', 'pipe', 'pipe'] });
  await new Promise((ok, bad) => {
    const t = setTimeout(() => bad(new Error('relay did not start')), 10000);
    child.stdout.on('data', (d) => { if (String(d).includes('listening')) { clearTimeout(t); ok(); } });
    child.on('exit', (c) => bad(new Error(`relay exited ${c}`)));
  });
  return child;
}

test('rooms switched on in Settings; no server, server off, full and restarted (check_online_switch.gd)', { skip: !existsSync(GODOT) ? 'no Godot' : !rom && 'no BPEE dump', timeout: 900000 }, async () => {
  const scratch = scratchEnv('oswitch');
  const root = dirname(scratch.env.COOP_PORTAL_CFG);
  const ctl = join(root, 'ctl');
  mkdirSync(ctl);
  const port = freePort();
  let relay = null;
  const stop = async () => {
    if (relay === null) return;
    const gone = new Promise((ok) => relay.on('exit', ok));
    relay.kill('SIGKILL');
    await gone;
    relay = null;
  };
  let next = 1;
  let busy = false;
  const poll = setInterval(async () => {
    const cmd = join(ctl, `cmd-${next}`);
    if (busy || !existsSync(cmd)) return;
    busy = true;
    if (readFileSync(cmd, 'utf8') === 'up') relay = await startRelay(port);
    else await stop();
    writeFileSync(join(ctl, 'tmp'), '');
    renameSync(join(ctl, 'tmp'), join(ctl, `ack-${next}`));
    next += 1;
    busy = false;
  }, 100);
  try {
    const env = { ...scratch.env, ...ownPorts(), COOP_PORTAL_ROMS: join(root, 'roms') };
    delete env.COOP_PORTAL_CFG;
    delete env.COOP_SERVER;
    mkdirSync(env.COOP_PORTAL_ROMS, { recursive: true });
    if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) spawnSync(GODOT, ['--headless', '--path', PROJECT, '--import'], { windowsHide: true, timeout: 180000 });
    const r = await new Promise((ok) => {
      const child = spawn(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_online_switch.gd', '--', `--rom=${rom}`, `--server=127.0.0.1:${port}`, `--ctl=${ctl}`], { env, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
      let text = '';
      child.stdout.on('data', (d) => { text += d; });
      child.stderr.on('data', (d) => { text += d; });
      const t = setTimeout(() => child.kill('SIGKILL'), 800000);
      child.on('close', (status) => { clearTimeout(t); ok({ status, text }); });
    });
    const out = r.text.split('\n').filter((l) => /^ONLINE[OP] /.test(l));
    const tail = () => [...out, r.text.slice(-2500)].join('\n');
    console.log(out.filter((l) => l.startsWith('ONLINEP ')).join('\n'));
    assert.ok(!/SCRIPT ERROR|Parse Error/.test(r.text), tail());
    assert.deepEqual(out.filter((l) => /=FAIL/.test(l)), [], tail());
    assert.ok(out.some((l) => l.startsWith('ONLINEO done failed=0')), tail());
    assert.equal(r.status, 0, tail());
  } finally { clearInterval(poll); await stop(); scratch.cleanup(); }
});
