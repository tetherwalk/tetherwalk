// SPDX-License-Identifier: GPL-3.0-or-later

// Times two newcomers' path through the app, from its first start to both standing in the same game, then the same with
// Continue (project/tests/time_newcomer.gd, one Godot process per device). Prints median and worst of each wait.
// Usage: COOP_ROM=... COOP_SAV=<native save in the overworld> node portal/time-newcomer.mjs [runs]
// COOP_SAV is the seed of harness/scenarios/play-alone-seed-game.mjs; without it the Continue half is skipped.
import { spawn } from 'node:child_process';
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readdirSync, rmSync } from 'node:fs';
import { loadavg, tmpdir, cpus, hostname } from 'node:os';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, ownPorts } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const ROM = process.env.COOP_ROM || '';
const SAV = process.env.COOP_SAV || '';
const RUNS = Number(process.argv[2] || 5);
if (!existsSync(GODOT) || !existsSync(ROM)) { console.error('needs Godot and COOP_ROM'); process.exit(2); }

// One device: its own data folder, kept from the first start to Continue
function device(base, name, ports) {
  const data = join(base, name);
  mkdirSync(join(data, 'roms'), { recursive: true });
  return { name, data, env: { ...process.env, ...ports, XDG_DATA_HOME: data, XDG_CONFIG_HOME: join(data, 'config'), COOP_PORTAL_CFG: join(data, 'portal.cfg'), COOP_PORTAL_ROMS: join(data, 'roms') } };
}

function start(dev, mode, shared) {
  const t0 = Date.now();
  const p = spawn(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/time_newcomer.gd', '--',
    `--role=${dev.name}`, `--mode=${mode}`, `--rom=${ROM}`, `--shared=${shared}`], { env: dev.env, windowsHide: true });
  let text = '';
  p.stdout.on('data', (d) => { text += d; });
  p.stderr.on('data', (d) => { text += d; });
  const kill = setTimeout(() => p.kill('SIGKILL'), 240000);
  return new Promise((res) => p.on('close', (code) => {
    clearTimeout(kill);
    const t = { spawn: t0 };
    for (const m of text.matchAll(/^T (\S+) (\d+)$/gm)) t[m[1]] ??= Number(m[2]);
    res({ code, t, notes: [...text.matchAll(/^NOTE (.*)$/gm)].map((m) => m[1]), text });
  }));
}

async function pair(a, b, mode, base, run) {
  const shared = join(base, `shared-${mode}`);
  mkdirSync(shared);
  const [h, j] = await Promise.all([start(a, mode, shared), start(b, mode, shared)]);
  let ok = true;
  for (const [who, r] of [['host', h], ['join', j]]) {
    if (r.code !== 0 || !r.t.done) {
      console.log(`run ${run} ${mode} ${who} FAILED (code ${r.code}): ${r.notes.join(' | ')}\n${r.text.slice(-3000)}`);
      process.exitCode = 1;
      ok = false;
    }
  }
  return { host: h, join: j, ok };
}

// [row, side, from, to]; "host:x" reads the other side's mark
const ROWS = [
  ['App start to first screen', 'both', 'spawn', 'first_screen'],
  ['  of it: engine up', 'both', 'spawn', 'engine_up'],
  ["  of it: the app's scripts and scene loaded", 'both', 'engine_up', 'scene_loaded'],
  ["  of it: the app's own start (_ready) to the screen", 'both', 'scene_loaded', 'first_screen'],
  ['Setup assistant, all steps (with the ROM step)', 'both', 'setup_start', 'setup_done'],
  ['Add the ROM (copy + check)', 'both', 'rom_start', 'rom_done'],
  ['ROM added to its cover picture (not blocking)', 'both', 'rom_done', 'cover_done'],
  ['New game to the names step', 'host', 'create_start', 'names_shown'],
  ['Create (or Continue) to the QR', 'host', 'create_start', 'qr_shown'],
  ['Join with a code to its screen', 'join', 'join_open', 'join_screen'],
  ['Join (or Continue) to the host answering', 'join', 'join_pressed', 'connected'],
  ['Start the game to the core loaded, host', 'host', 'start_pressed', 'core_loaded'],
  ['Start the game to the first picture, host', 'host', 'start_pressed', 'first_picture'],
  ["Host's Start to the joiner seeing it in game", 'join', 'host:start_pressed', 'host_seen_in_game'],
  ["Host's Start to the joiner's core loaded", 'join', 'host:start_pressed', 'core_loaded'],
  ["Host's Start to the first picture, joiner", 'join', 'host:start_pressed', 'first_picture'],
  ['First picture to the overworld (the title screen, A pressed for the player)', 'both', 'first_picture', 'overworld'],
  ['Overworld to the partner drawn', 'both', 'overworld', 'partner_seen'],
  ['Own first picture to the partner in the room', 'both', 'first_picture', 'partner_in_room'],
  ['Own first picture to the partner drawn on the map', 'both', 'first_picture', 'partner_seen'],
  ["Host's Start to the joiner seeing the partner drawn", 'join', 'host:start_pressed', 'partner_seen'],
];

function table(mode, runs) {
  console.log(`\n${mode}: ${runs.length} runs (ms, median / worst)`);
  console.log('| Wait | Side | median | worst |\n|---|---|---|---|');
  for (const [name, side, from, to] of ROWS) {
    for (const who of side === 'both' ? ['host', 'join'] : [side]) {
      const v = [];
      for (const r of runs) {
        const a = from.startsWith('host:') ? r.host.t[from.slice(5)] : r[who].t[from];
        const b = r[who].t[to];
        if (a !== undefined && b !== undefined) v.push(b - a);
      }
      if (!v.length) continue;
      v.sort((x, y) => x - y);
      const median = v.length % 2 ? v[(v.length - 1) / 2] : (v[v.length / 2 - 1] + v[v.length / 2]) / 2;
      console.log(`| ${name} | ${who} | ${median} | ${v[v.length - 1]} |`);
    }
  }
  console.log('notes: ' + [...new Set(runs.flatMap((r) => [...r.host.notes.map((n) => 'host: ' + n), ...r.join.notes.map((n) => 'join: ' + n)]))].join(' | '));
}

const results = { new: [], continue: [] };
console.log(`machine ${hostname()}, ${cpus().length} threads, load at start ${loadavg().map((n) => n.toFixed(1)).join(' ')}`);
for (let run = 1; run <= RUNS; run++) {
  const base = mkdtempSync(join(tmpdir(), 'tnew-'));
  try {
    const ports = ownPorts();
    const a = device(base, 'host', ports);
    const b = device(base, 'join', ports);
    const first = await pair(a, b, 'new', base, run);
    if (!first.ok) continue;
    results.new.push(first);
    if (!SAV) continue;
    // both continue from the same save in the overworld: what a pair that played past the opening holds
    for (const dev of [a, b]) {
      const saves = join(dev.data, 'roms', 'saves');
      for (const f of readdirSync(saves).filter((f) => f.endsWith('.sav'))) copyFileSync(SAV, join(saves, f));
    }
    const again = await pair(a, b, 'continue', base, run);
    if (again.ok) results.continue.push(again);
  } finally {
    rmSync(base, { recursive: true, force: true });
  }
  console.log(`run ${run} done, load ${loadavg().map((n) => n.toFixed(1)).join(' ')}`);
}
table('First time (new game)', results.new);
if (SAV) table('Continue', results.continue);
