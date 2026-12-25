// SPDX-License-Identifier: GPL-3.0-or-later

// Headless check of the portal: Godot (--headless) loads the MgbaCore extension, runs the ROM with our Lua client, sends
// the settings and connects it to a relay started here. Passes when the relay created the room the client asked for, the
// client's status channel ("@@coop-status" lines) reported that room, the second player (a plain socket opened here)
// showed up as partner and then left, and leaving the room and loading a second game both worked.
// Usage: node portal/check.mjs        (needs sh portal/build.sh once; variables: COOP_ROM, GODOT, COOP_PORTAL_FRAMES)
// It emulates the game: on a shared machine, hold the bench lock while it runs. No window.
import { spawn as rawSpawn, spawnSync as rawSpawnSync } from 'node:child_process';
import { unexpected } from './engine-errors.mjs';
import net from 'node:net';
import { existsSync, mkdirSync, readdirSync, rmSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createServer } from '../server/server.mjs';
import { DEFAULT_ROM, findGodot } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const ROM = process.env.COOP_ROM ?? DEFAULT_ROM;
const GODOT = findGodot();
const OUT = join(ROOT, '.local', 'portal-check');
const DLL = join(PROJECT, 'bin', { win32: 'libmgba_godot.windows.template_release.x86_64.dll',
  darwin: `libmgba_godot.macos.template_release.${process.arch === 'arm64' ? 'arm64' : 'x86_64'}.dylib` }[process.platform] ?? 'libmgba_godot.linux.template_release.x86_64.so');

process.env.COOP_PORTAL_LANG = 'en'; // the checks find controls by their English text; the UI checks switch language themselves for the per-language pass
const UI_ONLY = process.argv[2] === 'ui'; // node portal/check.mjs ui: only the UI logic check, no ROM, no emulation, no lock
// node portal/check.mjs pages draws under a virtual screen: without xvfb-run it is skipped before anything else is asked for
const PAGES = process.argv[2] === 'pages';
if (PAGES && rawSpawnSync('which', ['xvfb-run'], { windowsHide: true }).status !== 0) { console.log('SKIP  settings pages audit (needs xvfb-run)'); process.exit(0); }
for (const [what, p, fix] of [['Godot', GODOT, 'set GODOT'], ...(UI_ONLY ? [] : [['ROM', ROM, 'set COOP_ROM'], ['extension', DLL, 'run sh portal/build.sh']])]) {
  if (!existsSync(p)) { console.error(`missing ${what}: ${p} (${fix})`); process.exit(2); }
}
mkdirSync(OUT, { recursive: true });
const save = join(OUT, 'game.sav');
rmSync(save, { force: true }); // a blank flash every run
// Each run gets its own Godot user://. Godot keeps user:// per app name ("Tetherwalk"), so every worktree,
// every check run and the real portal on this machine shared one folder: two checks at once (two worktrees' pre-push,
// check.sh beside a bench run) wiped each other's scratch ROMs, crash markers and settings, and the UI check failed once and
// passed on the rerun. Godot builds user:// from XDG_DATA_HOME (Linux) or APPDATA (Windows); this folder is new each run
// and removed at the end, and the scratch cfgs live in it too, so nothing is shared and real user data is never touched.
const RUN = join(OUT, `run-${process.pid}`);
rmSync(RUN, { recursive: true, force: true });
mkdirSync(join(RUN, 'data'), { recursive: true });
process.env.XDG_DATA_HOME = join(RUN, 'data');
process.env.APPDATA = join(RUN, 'data');
process.on('exit', () => rmSync(RUN, { recursive: true, force: true }));

// Every Godot run's output is kept and read for engine errors at the end (engine-errors.mjs): they fail the check even when
// its own lines pass.
const ran = [];
const keep = (args) => { const run = { check: args.join(' '), stdout: '', stderr: '' }; ran.push(run); return run; };
const spawn = (cmd, args, opts) => {
  const p = rawSpawn(cmd, args, opts);
  if (cmd !== GODOT) return p;
  const run = keep(args);
  p.stdout.on('data', (d) => { run.stdout += d; });
  p.stderr.on('data', (d) => { run.stderr += d; });
  return p;
};
const spawnSync = (cmd, args, opts) => {
  const r = rawSpawnSync(cmd, args, { maxBuffer: 1 << 28, ...opts }); // the default 1 MB killed a check that prints a lot
  if (cmd === GODOT) Object.assign(keep(args), { stdout: r.stdout ?? '', stderr: r.stderr ?? '' });
  return r;
};
process.on('exit', () => {
  for (const run of ran) {
    const bad = [...unexpected(run.check, run.stdout), ...unexpected(run.check, run.stderr)];
    if (!bad.length) continue;
    process.exitCode = 1;
    console.log(`FAIL  engine errors in ${run.check.match(/res:\/\/\S+/)?.[0] ?? run.check}\n${[...new Set(bad)].slice(0, 20).join('\n')}`);
  }
});

// async spawn so the relay in this process keeps serving; windowsHide: no window opens
const godot = (args) => new Promise((res) => {
  const p = spawn(GODOT, ['--headless', '--path', PROJECT, ...args], { windowsHide: true });
  let out = '';
  p.stdout.on('data', (d) => { out += d; });
  p.stderr.on('data', (d) => { out += d; });
  const t = setTimeout(() => p.kill(), 180_000);
  p.on('exit', (code) => { clearTimeout(t); res({ code, out }); });
});

// Godot registers GDExtensions during the project import (.godot/extension_list.cfg): import once if needed
if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--import'], { windowsHide: true, encoding: 'utf8', timeout: 180_000 });
  if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) { console.error(r.stdout, r.stderr); console.error('FAIL: the import did not register the extension'); process.exit(1); }
}

if (process.argv[2] === 'events') {
  // Two runs, one per way the relay can drop the host: "reset" (a crashed relay, a cut Wi-Fi: RST) and "fin" (a relay that is stopped or a Local
  // host phone whose app closes normally: a plain close; NET1, mGBA reports its end of stream as "again").
  const t1 = Date.now();
  let allGood = true;
  for (const drop of ['reset', 'fin']) {
    const log = [];
    const { server } = createServer({ log: (m) => log.push(m) });
    await new Promise((res) => server.listen(0, '127.0.0.1', res));
    let dropped = false;
    const socks = new Set();
    server.on('connection', (c) => { socks.add(c); c.on('close', () => socks.delete(c)); });
    const watch = setInterval(() => { // the second scenario hosts a room: once it exists, drop every connection (the client must report lost_server)
      if (!dropped && log.some((l) => /^a room was created$/.test(l))) {
        dropped = true;
        setTimeout(() => { for (const c of socks) { if (drop === 'fin') c.end(); else c.resetAndDestroy(); } }, 1500);
      }
    }, 50);
    const r = await godot(['--script', 'res://tests/check_events.gd', '--', `--rom=${ROM}`, `--save=${save}`, `--server=127.0.0.1:${server.address().port}`, `--drop=${drop}`]);
    clearInterval(watch);
    server.close();
    server.closeAllConnections?.();
    const lines = r.out.split('\n').filter((l) => l.startsWith('EV '));
    const bad = [...lines.filter((l) => / FAIL|=FAIL/.test(l)), ...r.out.split('\n').filter((l) => /SCRIPT ERROR/.test(l))];
    const good = bad.length === 0 && lines.some((l) => l.startsWith('EV done'));
    console.log(lines.join('\n'));
    if (!good) console.log(r.out.split('\n').slice(-40).join('\n'));
    console.log(`${good ? 'PASS' : 'FAIL'}  portal events end to end (relay drop: ${drop})`);
    if (!good) allGood = false;
  }
  console.log(`${allGood ? 'PASS' : 'FAIL'}  portal events end to end, ${((Date.now() - t1) / 1000).toFixed(1)} s`);
  process.exit(allGood ? 0 : 1);
}

// node portal/check.mjs audit: the game-rule options (A to H, Convenience, Cheats) along the real path of the APK, in the real core with
// the real Lua client: check_game_rule_wiring.gd. Also part of the full run (it needs the ROM, so not of `ui`).
async function auditCheck() {
  const r = await godot(['--script', 'res://tests/check_game_rule_wiring.gd', '--', `--rom=${ROM}`, `--save=${save}`]);
  const lines = r.out.split('\n').filter((l) => l.startsWith('AUD '));
  const bad = [...lines.filter((l) => /=FAIL|error=/.test(l)), ...r.out.split('\n').filter((l) => /SCRIPT ERROR/.test(l))];
  const good = bad.length === 0 && lines.some((l) => l.startsWith('AUD done'));
  if (!good) console.log(lines.join('\n'), r.out.split('\n').filter((l) => /ERROR|SCRIPT/.test(l)).join('\n'));
  console.log(`${good ? 'PASS' : 'FAIL'}  game-rule options reach the client  (${lines.find((l) => l.startsWith('AUD done')) ?? 'no result'})`);
  return good;
}
if (process.argv[2] === 'audit') process.exit((await auditCheck()) ? 0 : 1);

// node portal/check.mjs w1: two MgbaCore instances in one process, one ROM, two saves: Lua globals isolated, logs not mixed, both give audio,
// a FATAL in one does not stop the other (check_two_cores.gd). Also part of the full run.
async function w1Check() {
  const r = await godot(['--script', 'res://tests/check_two_cores.gd', '--', `--rom=${ROM}`, `--dir=${OUT}`]);
  const lines = r.out.split('\n').filter((l) => l.startsWith('W1 '));
  const bad = [...lines.filter((l) => /=FAIL/.test(l)), ...r.out.split('\n').filter((l) => /SCRIPT ERROR/.test(l))];
  const good = bad.length === 0 && lines.some((l) => l === 'W1 done failed=0');
  if (!good) console.log(lines.join('\n'), r.out.split('\n').filter((l) => /ERROR|SCRIPT/.test(l)).join('\n'));
  console.log(`${good ? 'PASS' : 'FAIL'}  two cores in one process  (${lines.find((l) => l.startsWith('W1 done')) ?? 'no result'})`);
  rmSync(join(OUT, 'w1_a.sav'), { force: true });
  rmSync(join(OUT, 'w1_b.sav'), { force: true });
  return good;
}
if (process.argv[2] === 'w1') process.exit((await w1Check()) ? 0 : 1);

// node portal/check.mjs audit2: the options matrix, every option x every game x every scope (check_options_matrix.gd). Every game the
// portal knows is checked; the ones whose dump is on this machine (COOP_ROM, the roms= folder of paths.conf or COOP_ROMS; a playable hack: its
// base dump plus its patch from the hacks= folder, patched here into the run folder and verified by sha1) are booted with the real Lua client,
// the others get the portal-side cells only ("data only"). Two Godot processes share the list (at most 2 emulators at once). In check.sh under
// the COOP_ROM gate, after `audit`. Prints the KNOWN (reported, not fixed) cells and one line per game.
async function audit2Check() {
  const t0 = Date.now();
  const { createHash } = await import('node:crypto');
  const { readFileSync, readdirSync, statSync, writeFileSync } = await import('node:fs');
  const { romsDir, readConf } = await import('../tools/local-paths.mjs');
  const { hacksDir } = await import('../tools/report-load.mjs');
  const { apply } = await import('../harness/lib/patch.mjs');
  const hash = (b) => createHash('sha1').update(b).digest('hex');
  const walk = (dir, re, out = []) => {
    let names = [];
    try { names = readdirSync(dir, { withFileTypes: true }); } catch { return out; }
    for (const d of names) {
      const p = join(dir, d.name);
      if (d.isDirectory()) walk(p, re, out);
      else if (re.test(d.name)) out.push(p);
    }
    return out;
  };
  const bySha = (files) => { // each file hashed once
    const m = new Map();
    for (const p of files) {
      try { if (statSync(p).size > 32 * 1024 * 1024 || statSync(p).size < 1024) continue; } catch { continue; }
      const h = hash(readFileSync(p));
      if (!m.has(h)) m.set(h, p);
    }
    return m;
  };
  const conf = readConf();
  const roms = bySha([...new Set([ROM, conf.rom, ...walk(romsDir(conf), /\.gba$/i)].filter((p) => p && existsSync(p)))]);
  const patches = bySha(walk(hacksDir(), /\.(ups|ips|bps)$/i));
  const lib = readFileSync(join(PROJECT, 'rom_library.gd'), 'utf8');
  const hacks = readFileSync(join(PROJECT, 'rom_hacks.gd'), 'utf8');
  const games = [];
  for (const m of lib.matchAll(/\{"code": "(\w+)", "revision": (\d), "sha1": "(\w+)"/g)) games.push({ sha1: m[3], rom: roms.get(m[3]) ?? '' });
  for (const m of hacks.matchAll(/\{"id": "(\w+)",[^{}]*?"sha1": "(\w+)", "base": "(\w+)",[^{}]*?"patch_sha1": "(\w+)", "playable": (true|false)/g)) {
    let rom = '';
    const base = roms.get(m[3]);
    const patch = patches.get(m[4]);
    if (m[5] === 'true' && base && patch) {
      try {
        const img = apply(readFileSync(base), readFileSync(patch)).data;
        if (hash(img) === m[2]) { rom = join(RUN, `${m[1]}.gba`); writeFileSync(rom, img); }
      } catch { /* left data only */ }
    }
    games.push({ sha1: m[2], rom });
  }
  const dir = join(RUN, 'audit2');
  mkdirSync(dir, { recursive: true });
  // two lists of about the same emulation work: the booted games dealt alternately, then the data-only ones
  const lanes = [[], []];
  [...games.filter((g) => g.rom), ...games.filter((g) => !g.rom)].forEach((g, i) => lanes[i % 2].push(g));
  const run = (list, n) => new Promise((res) => {
    const file = join(dir, `list-${n}.json`);
    writeFileSync(file, JSON.stringify(list));
    const args = ['--headless', '--path', PROJECT, '--script', 'res://tests/check_options_matrix.gd', '--', `--list=${file}`, `--dir=${join(dir, `lane-${n}`)}`, ...(n === 0 ? ['--records=1'] : [])];
    const p = spawn(GODOT, args, { windowsHide: true });
    let out = '';
    p.stdout.on('data', (d) => { out += d; });
    p.stderr.on('data', (d) => { out += d; });
    const t = setTimeout(() => p.kill(), 540_000);
    p.on('exit', (code) => { clearTimeout(t); res({ code, out }); });
  });
  const results = await Promise.all(lanes.map((l, n) => run(l, n)));
  let good = true;
  let checks = 0, failed = 0, known = 0;
  for (const r of results) {
    const lines = r.out.split('\n').filter((l) => l.startsWith('AUD2 '));
    const bad = [...lines.filter((l) => /=FAIL|error=/.test(l)), ...r.out.split('\n').filter((l) => /SCRIPT ERROR/.test(l))];
    const done = lines.find((l) => l.startsWith('AUD2 done'));
    if (bad.length || !done) {
      good = false;
      console.log(bad.slice(0, 60).join('\n'));
      if (!done) console.log(r.out.split('\n').slice(-30).join('\n'));
    }
    for (const l of lines.filter((x) => /=KNOWN|AUD2 game=/.test(x))) console.log(l);
    const m = /checks=(\d+) failed=(\d+) known=(\d+)/.exec(done ?? '');
    if (m) { checks += +m[1]; failed += +m[2]; known += +m[3]; }
  }
  const booted = games.filter((g) => g.rom).length;
  console.log(`${good ? 'PASS' : 'FAIL'}  options matrix  (${games.length} games, ${booted} with the client, ${games.length - booted} data only; checks=${checks} failed=${failed} known=${known}; ${((Date.now() - t0) / 1000).toFixed(1)} s)`);
  return good;
}
if (process.argv[2] === 'audit2') process.exit((await audit2Check()) ? 0 : 1);

function profilesCheck(games) {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_profiles_path.gd'],
    { windowsHide: true, encoding: 'utf8', timeout: 600_000, env: { ...process.env, COOP_PORTAL_CFG: join(RUN, 'portal-profiles.cfg'), PROFILE_GAMES: games ?? '' } });
  const lines = (r.stdout ?? '').split('\n').filter((l) => l.startsWith('UI '));
  const bad = [...lines.filter((l) => /=FAIL/.test(l)), ...`${r.stdout ?? ''}\n${r.stderr ?? ''}`.split('\n').filter((l) => /SCRIPT ERROR/.test(l))];
  const good = bad.length === 0 && lines.some((l) => l.startsWith('UI done'));
  if (!good || process.argv[2] === 'profiles') console.log(lines.filter((l) => !good ? /=FAIL|done/.test(l) : true).join('\n'), bad.filter((l) => /SCRIPT/.test(l)).join('\n'));
  console.log(`${good ? 'PASS' : 'FAIL'}  profiles through the UI per game  (${lines.length - 1} checks)`);
  return good;
}

// The measures.json gate: the screen shots (shots.mjs, Xvfb) of device profiles in en and es, dark and light, add up cut_buttons,
// overlaps and outside_view over every shot; any non-zero count fails. `profiles` runs all 12 devices (about 20 min); the full run
// a reduced set (a narrow phone, a tablet, a monitor). The runs share user:// with every other Godot check: callers hold the lock.
function measuresGate(only, langs = ['en', 'es']) {
  if (spawnSync('which', ['xvfb-run'], { windowsHide: true }).status !== 0) { console.log('SKIP  measures gate (needs xvfb-run)'); return true; }
  let good = true;
  for (const lang of langs) {
    const r = spawnSync('node', [join(ROOT, 'portal', 'shots.mjs'), ...(only ?? []), `--lang=${lang}`, '--theme=both', '--gate'],
      { windowsHide: true, encoding: 'utf8', timeout: 3_600_000, env: process.env });
    const lines = (r.stdout ?? '').split('\n').filter((l) => /^(FAIL|PASS)  sweep/.test(l));
    const bad = lines.filter((l) => l.startsWith('FAIL'));
    const ok = r.status === 0 && lines.length > 0 && bad.length === 0;
    // each run's own line (PASS/FAIL, png, seconds, errors) and the sweep line with its reason, so a failure explains itself
    const runs = (r.stdout ?? '').split('\n').filter((l) => /^(FAIL|PASS)  (?!sweep)/.test(l));
    console.log(runs.join('\n'), lines.join('\n'));
    if (!ok) { good = false; if (!lines.length) console.log((r.stdout ?? '').split('\n').slice(-12).join('\n')); }
    console.log(`${ok ? 'PASS' : 'FAIL'}  measures gate ${lang}  (${lines.length} runs: cut buttons, overlaps and outside the view all zero)`);
  }
  return good;
}
// VQ1 layer 0: `node portal/check.mjs gate` = the reduced sweep (phone, tablet, monitor; English; dark and light), run by check.sh.
if (process.argv[2] === 'gate') process.exit(measuresGate(['phone-720', 'tablet-2560', 'monitor-2560'], ['en']) ? 0 : 1);
// `node portal/check.mjs pages` = the settings audit (audp.mjs: every option of the portal's own settings pages with a real core, each
// effect read back), as a phone and as a desktop; run by check.sh.
if (PAGES) {
  let good = true;
  for (const profile of ['phone', 'desktop']) {
    const r = spawnSync('node', [join(ROOT, 'portal', 'audp.mjs'), ROM, 'bpee', profile], { windowsHide: true, encoding: 'utf8', timeout: 900_000 });
    const lines = (r.stdout ?? '').split('\n');
    if (r.status !== 0) { good = false; console.log(lines.filter((l) => /FAIL|SCRIPT ERROR|^AUDP done/.test(l)).join('\n'), r.stderr ?? ''); }
    console.log(`${r.status === 0 ? 'PASS' : 'FAIL'}  settings pages audit ${profile}  (${lines.filter((l) => /^AUDP \S+=ok/.test(l)).length} checks ok)`);
  }
  process.exit(good ? 0 : 1);
}
if (process.argv[2] === 'profiles') process.exit((profilesCheck(process.argv[3]) && measuresGate()) ? 0 : 1);

// The UI logic checks (tests/ui/check_ui_*.gd, one file per area): settings, cheat-mode confirmation, friends, the Lua sent, the screens
// building. Each group is its own Godot process with its own scratch cfg, never the real user://portal.cfg.
const uiGroups = readdirSync(join(PROJECT, 'tests', 'ui')).filter((f) => /^check_ui_.+\.gd$/.test(f)).sort();
const ui = { stdout: '', stderr: '', error: null, signal: null };
let uiDone = uiGroups.length > 0;
for (const g of uiGroups) {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', `res://tests/ui/${g}`],
    { windowsHide: true, encoding: 'utf8', timeout: 1_800_000, maxBuffer: 1 << 28, env: { ...process.env, COOP_PORTAL_CFG: join(RUN, `portal-${g}.cfg`) } }); // 900 s was cut short on a loaded machine since the languages went from five to ten
  ui.stdout += r.stdout ?? ''; ui.stderr += r.stderr ?? '';
  if (!(r.stdout ?? '').split('\n').some((l) => l.startsWith('UI done'))) uiDone = false;
  if (r.error?.code === 'ENOBUFS') console.log(`FAIL portal UI logic ${g}: stopped because it printed over 256 MB; look for a line it repeats`);
  else if (r.error?.code === 'ETIMEDOUT' || r.signal) { ui.error = r.error; ui.signal = r.signal; console.log(`FAIL portal UI logic ${g}: killed (${r.error?.code ?? r.signal}), no "UI done" line; ${r.error?.code === 'ETIMEDOUT' ? 'the 1800 s limit: the machine was probably overloaded, run it again' : 'not the time limit: read what it printed'}`); }
}
const uiLines = ui.stdout.split('\n').filter((l) => l.startsWith('UI '));
const uiBad = [...uiLines.filter((l) => / FAIL|=FAIL/.test(l)), ...`${ui.stdout}\n${ui.stderr}`.split('\n').filter((l) => /SCRIPT ERROR/.test(l))]; // a check function that aborted must not pass
console.log(`${uiBad.length === 0 && uiDone ? 'PASS' : 'FAIL'}  portal UI logic  (${uiLines.filter((l) => !l.startsWith('UI done')).length} checks in ${uiGroups.length} groups)`);
if (uiBad.length || !uiDone) { console.log(uiLines.join('\n')); console.log(`${ui.stdout ?? ''}\n${ui.stderr ?? ''}`.split('\n').filter((l) => /ERROR|SCRIPT/.test(l)).join('\n')); }
// UI4 (check_ui_size.gd): the UI size default and its steps, the drop-down maximum size, the story panel's placement. No ROM.
const ui4 = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_ui_size.gd'],
  { windowsHide: true, encoding: 'utf8', timeout: 120_000, env: { ...process.env, COOP_PORTAL_CFG: join(RUN, 'portal-ui4.cfg') } });
const ui4Lines = (ui4.stdout ?? '').split('\n').filter((l) => l.startsWith('UI4 '));
const ui4Bad = [...ui4Lines.filter((l) => / FAIL|=FAIL/.test(l)), ...`${ui4.stdout ?? ''}\n${ui4.stderr ?? ''}`.split('\n').filter((l) => /SCRIPT ERROR/.test(l))];
const ui4Ok = ui4Bad.length === 0 && ui4Lines.some((l) => l.startsWith('UI4 done'));
console.log(`${ui4Ok ? 'PASS' : 'FAIL'}  UI4 size, drop-down and story panel  (${ui4Lines.length - 1} checks)`);
// a script error goes to stderr: it must show too
if (!ui4Ok) { console.log(ui4Lines.join('\n')); console.log(`${ui4.stdout ?? ''}\n${ui4.stderr ?? ''}`.split('\n').filter((l) => /ERROR|SCRIPT/.test(l)).join('\n')); }
// Seat prefs (check_seat_prefs.gd): the prefs belong to a seat (two seats in one process), the in-game menu follows the pad's focus, Sharp is whole
// multiples in real pixels, the screen lock holds only while a game runs. Own user:// folder: the shell seats write real cfg files. No ROM.
const n9Data = join(RUN, 'n9-data');
mkdirSync(n9Data, { recursive: true });
const n9Env = { ...process.env, XDG_DATA_HOME: n9Data };
delete n9Env.COOP_PORTAL_CFG;
const n9 = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_seat_prefs.gd'],
  { windowsHide: true, encoding: 'utf8', timeout: 180_000, env: n9Env });
const n9Lines = (n9.stdout ?? '').split('\n').filter((l) => l.startsWith('N9 '));
const n9Bad = [...n9Lines.filter((l) => / FAIL|=FAIL/.test(l)), ...`${n9.stdout ?? ''}\n${n9.stderr ?? ''}`.split('\n').filter((l) => /SCRIPT ERROR/.test(l))];
const n9Ok = n9Bad.length === 0 && n9Lines.some((l) => l.startsWith('N9 done'));
console.log(`${n9Ok ? 'PASS' : 'FAIL'}  N9 seat prefs, menu focus, Sharp scaling, screen lock  (${n9Lines.length - 1} checks)`);
if (!n9Ok) { console.log(n9Lines.join('\n')); console.log((n9.stdout ?? '').split('\n').filter((l) => /ERROR|SCRIPT/.test(l)).join('\n')); }
// Seat window and language (check_seat_controller_settings.gd): Settings > Controller names the seat's own window and offers no second window in a shell, the language belongs to a seat,
// the rail's up key reaches the search box.
const n10Data = join(RUN, 'n10-data');
mkdirSync(n10Data, { recursive: true });
const n10Env = { ...process.env, XDG_DATA_HOME: n10Data };
delete n10Env.COOP_PORTAL_CFG;
const n10 = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_seat_controller_settings.gd'],
  { windowsHide: true, encoding: 'utf8', timeout: 180_000, env: n10Env });
const n10Lines = (n10.stdout ?? '').split('\n').filter((l) => l.startsWith('N10 '));
const n10Bad = [...n10Lines.filter((l) => / FAIL|=FAIL/.test(l)), ...`${n10.stdout ?? ''}\n${n10.stderr ?? ''}`.split('\n').filter((l) => /SCRIPT ERROR/.test(l))];
const n10Ok = n10Bad.length === 0 && n10Lines.some((l) => l.startsWith('N10 done'));
console.log(`${n10Ok ? 'PASS' : 'FAIL'}  N10 seat window number, seat language, rail search focus  (${n10Lines.length - 1} checks)`);
if (!n10Ok) { console.log(n10Lines.join('\n')); console.log((n10.stdout ?? '').split('\n').filter((l) => /ERROR|SCRIPT/.test(l)).join('\n')); }
// Theme, part 2 (check_theme.gd; part 1 is theme.test.mjs): each component in each state rendered in a real (virtual-display) window
// and its text and boundary pixels read against the declared ratios, once per theme. The dummy headless renderer has no pixels, so it runs
// under Xvfb with the GL renderer where xvfb-run exists (Linux); elsewhere it is reported as skipped. No ROM, nothing saved.
let themeOk = true;
if (spawnSync('which', ['xvfb-run'], { windowsHide: true }).status === 0) {
  for (const look of ['dark', 'light']) {
    const th = spawnSync('xvfb-run', ['-a', '-s', '-screen 0 800x600x24', GODOT, '--path', PROJECT, '--script', 'res://tests/check_theme.gd',
      '--display-driver', 'x11', '--rendering-driver', 'opengl3', '--resolution', '800x600', '--position', '0,0'],
    { windowsHide: true, encoding: 'utf8', timeout: 240_000, env: { ...process.env, COOP_UI_THEME: look, COOP_PORTAL_CFG: join(RUN, `portal-theme-${look}.cfg`) } });
    const lines = (th.stdout ?? '').split('\n').filter((l) => l.startsWith('THEME '));
    const bad = [...lines.filter((l) => l.startsWith('THEME FAIL')), ...`${th.stdout ?? ''}\n${th.stderr ?? ''}`.split('\n').filter((l) => /SCRIPT ERROR/.test(l))];
    const ok = bad.length === 0 && th.status === 0 && lines.some((l) => l.startsWith('THEME done'));
    themeOk = themeOk && ok;
    console.log(`${ok ? 'PASS' : 'FAIL'}  check_theme part 2, ${look}  (${lines.length - 2} checks)`);
    if (!ok) { console.log(bad.join('\n')); console.log(lines.slice(-4).join('\n')); }
  }
} else console.log('SKIP  check_theme part 2 (needs xvfb-run)');
// Lobby (check_lobby.gd): the lobby on six view sizes x five library states, once per theme (dark, light): nothing outside the view, no empty
// side margins, one "Add a ROM", real ROM names, an overflow per row, no legal or build text. In memory (sub-viewports); no ROM, nothing saved.
let lobbyOk = true;
for (const look of ['dark', 'light']) {
  const lb = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_lobby.gd'],
    { windowsHide: true, encoding: 'utf8', timeout: 240_000, env: { ...process.env, COOP_UI_THEME: look, COOP_PORTAL_CFG: join(RUN, `portal-lobby-${look}.cfg`) } });
  const lbLines = (lb.stdout ?? '').split('\n').filter((l) => l.startsWith('LOBBY '));
  const lbBad = [...lbLines.filter((l) => l.startsWith('LOBBY FAIL')), ...`${lb.stdout ?? ''}\n${lb.stderr ?? ''}`.split('\n').filter((l) => /SCRIPT ERROR/.test(l))];
  const lbOk = lbBad.length === 0 && lb.status === 0 && lbLines.some((l) => l.startsWith('LOBBY done'));
  lobbyOk = lobbyOk && lbOk;
  console.log(`${lbOk ? 'PASS' : 'FAIL'}  U2c lobby per size and state, ${look}  (${lbLines.length - 2} checks)`);
  if (!lbOk) { console.log(lbBad.join('\n')); console.log(lbLines.slice(-4).join('\n')); }
}
// REACH (check_reach.gd): every option has a place in option_meta.gd and back; the option row's steppers. No ROM.
const reach = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_reach.gd'],
  { windowsHide: true, encoding: 'utf8', timeout: 120_000, env: { ...process.env, COOP_PORTAL_CFG: join(RUN, 'portal-reach.cfg') } });
const reachLines = (reach.stdout ?? '').split('\n').filter((l) => l.startsWith('REACH '));
const reachBad = [...reachLines.filter((l) => / FAIL|=FAIL/.test(l)), ...`${reach.stdout ?? ''}\n${reach.stderr ?? ''}`.split('\n').filter((l) => /SCRIPT ERROR/.test(l))];
const reachOk = reachBad.length === 0 && reachLines.some((l) => l.startsWith('REACH done failed=0'));
console.log(`${reachOk ? 'PASS' : 'FAIL'}  option reach and steppers  (${reachLines.length - 1} checks)`);
if (!reachOk) { console.log(reachLines.join('\n')); console.log((reach.stdout ?? '').split('\n').filter((l) => /ERROR|SCRIPT/.test(l)).join('\n')); }
// Trio reserve picture (check_battle_picture.gd): the battle picture of a trio's reserve, its status card when the frames stop, the frame codec, the link's roles. No ROM.
const tg9 = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_battle_picture.gd'],
  { windowsHide: true, encoding: 'utf8', timeout: 120_000, env: { ...process.env, COOP_PORTAL_CFG: join(RUN, 'portal-tg9.cfg') } });
const tg9Lines = (tg9.stdout ?? '').split('\n').filter((l) => l.startsWith('BATTLEPIC '));
const tg9Bad = [...tg9Lines.filter((l) => / FAIL|=FAIL/.test(l)), ...`${tg9.stdout ?? ''}\n${tg9.stderr ?? ''}`.split('\n').filter((l) => /SCRIPT ERROR/.test(l))];
const tg9Ok = tg9Bad.length === 0 && tg9Lines.some((l) => l.startsWith('BATTLEPIC done'));
console.log(`${tg9Ok ? 'PASS' : 'FAIL'}  BATTLEPIC battle picture and status card  (${tg9Lines.length - 1} checks)`);
if (!tg9Ok) { console.log(tg9Lines.join('\n')); console.log((tg9.stdout ?? '').split('\n').filter((l) => /ERROR|SCRIPT/.test(l)).join('\n')); }
// Reserve command card (check_reserve_command_card.gd): the reserve's command card (reserve_cmd.gd, command_card.gd), recorded bc / bw messages, the room card's two controls. No ROM.
const tg8c = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_reserve_command_card.gd'],
  { windowsHide: true, encoding: 'utf8', timeout: 200_000, env: { ...process.env, COOP_PORTAL_CFG: join(RUN, 'portal-tg8c.cfg') } });
const tg8cLines = (tg8c.stdout ?? '').split('\n').filter((l) => l.startsWith('RESERVE '));
const tg8cBad = [...tg8cLines.filter((l) => / FAIL|=FAIL/.test(l)), ...`${tg8c.stdout ?? ''}\n${tg8c.stderr ?? ''}`.split('\n').filter((l) => /SCRIPT ERROR/.test(l))];
const tg8cOk = tg8cBad.length === 0 && tg8cLines.some((l) => l.startsWith('RESERVE done'));
console.log(`${tg8cOk ? 'PASS' : 'FAIL'}  RESERVE reserve command card and room card controls  (${tg8cLines.length - 1} checks)`);
if (!tg8cOk) { console.log(tg8cLines.join('\n')); console.log((tg8c.stdout ?? '').split('\n').filter((l) => /ERROR|SCRIPT/.test(l)).join('\n')); }
// PADFIX (check_pad_navigation.gd): the lobby with the pad alone, a wheel over a slider scrolls the page, the Controller page keeps its place. No ROM.
// Own user:// folder: the lobby part expects an empty library, not the ROMs other runs left in the shared one.
const pfData = join(RUN, 'padfix-data');
mkdirSync(pfData, { recursive: true });
const pf = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_pad_navigation.gd'],
  { windowsHide: true, encoding: 'utf8', timeout: 120_000, env: { ...process.env, COOP_PORTAL_CFG: join(RUN, 'portal-padfix.cfg'), XDG_DATA_HOME: pfData, APPDATA: pfData } });
const pfLines = (pf.stdout ?? '').split('\n').filter((l) => l.startsWith('PADFIX '));
const pfBad = [...pfLines.filter((l) => / FAIL|=FAIL/.test(l)), ...`${pf.stdout ?? ''}\n${pf.stderr ?? ''}`.split('\n').filter((l) => /SCRIPT ERROR/.test(l))];
const pfOk = pfBad.length === 0 && pfLines.some((l) => l.startsWith('PADFIX done'));
console.log(`${pfOk ? 'PASS' : 'FAIL'}  PADFIX lobby pad, slider wheel, Controller page  (${pfLines.length - 1} checks)`);
if (!pfOk) { console.log(pfLines.join('\n')); console.log((pf.stdout ?? '').split('\n').filter((l) => /ERROR|SCRIPT/.test(l)).join('\n')); }
// Drop-down (check_dropdown.gd): a drop-down's list on a touch screen scrolls with a drag, picks only on a tap. No ROM.
const dd = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_dropdown.gd'],
  { windowsHide: true, encoding: 'utf8', timeout: 120_000, env: { ...process.env, COOP_PORTAL_CFG: join(RUN, 'portal-dd.cfg') } });
const ddLines = (dd.stdout ?? '').split('\n').filter((l) => l.startsWith('DD '));
const ddBad = [...ddLines.filter((l) => / FAIL|=FAIL/.test(l)), ...`${dd.stdout ?? ''}\n${dd.stderr ?? ''}`.split('\n').filter((l) => /SCRIPT ERROR/.test(l))];
const ddOk = ddBad.length === 0 && ddLines.some((l) => l.startsWith('DD done'));
console.log(`${ddOk ? 'PASS' : 'FAIL'}  touch drop-down list scrolls and picks on a tap  (${ddLines.length - 1} checks)`);
if (!ddOk) { console.log(ddLines.join('\n')); console.log((dd.stdout ?? '').split('\n').filter((l) => /ERROR|SCRIPT/.test(l)).join('\n')); }
// Android touches (check_touch_android.gd): the event order Android sends (emulated mouse, then touch) inside a scroll list: a drop-down
// opens, a slider drags, -/+ step, and a lost lift freezes nothing. No ROM.
const ta = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_touch_android.gd'],
  { windowsHide: true, encoding: 'utf8', timeout: 120_000, env: { ...process.env, COOP_PORTAL_CFG: join(RUN, 'portal-ta.cfg') } });
const taLines = (ta.stdout ?? '').split('\n').filter((l) => l.startsWith('TA '));
const taBad = [...taLines.filter((l) => / FAIL|=FAIL/.test(l)), ...`${ta.stdout ?? ''}\n${ta.stderr ?? ''}`.split('\n').filter((l) => /SCRIPT ERROR/.test(l))];
const taOk = taBad.length === 0 && taLines.some((l) => l.startsWith('TA done'));
console.log(`${taOk ? 'PASS' : 'FAIL'}  Android touches in a scroll list: drop-down, slider, -/+  (${taLines.length - 1} checks)`);
if (!taOk) console.log(taLines.join('\n'));
const snd = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_sound.gd'],
  { windowsHide: true, encoding: 'utf8', timeout: 120_000, env: { ...process.env, COOP_PORTAL_CFG: join(RUN, 'portal-snd.cfg') } });
const sndLines = (snd.stdout ?? '').split('\n').filter((l) => l.startsWith('SND '));
const sndBad = [...sndLines.filter((l) => / FAIL|=FAIL/.test(l)), ...`${snd.stdout ?? ''}\n${snd.stderr ?? ''}`.split('\n').filter((l) => /SCRIPT ERROR/.test(l))];
const sndOk = sndBad.length === 0 && sndLines.some((l) => l.startsWith('SND done'));
console.log(`${sndOk ? 'PASS' : 'FAIL'}  sound, volume, full screen and button-layout texts  (${sndLines.length - 1} checks)`);
if (!sndOk) { console.log(sndLines.join('\n')); console.log((snd.stdout ?? '').split('\n').filter((l) => /ERROR|SCRIPT/.test(l)).join('\n')); }
// The string tables as files (lang.mjs): every language has every key, placeholders agree, nothing left in English by mistake.
const langs = spawnSync(process.execPath, [join(ROOT, 'portal', 'lang.mjs'), 'check'], { encoding: 'utf8', timeout: 60_000 });
const langLines = (langs.stdout ?? '').split('\n').filter((l) => /^(PASS|FAIL)/.test(l));
console.log(`${langs.status === 0 ? 'PASS' : 'FAIL'}  portal string tables  (${langLines.filter((l) => l.startsWith('PASS')).length} of ${langLines.length} languages clean)`);
if (langs.status !== 0) { console.log(langs.stdout, langs.stderr); }
// The OBS view (check_obs.gd): the loopback server, its routes, the feed and the Settings page. No ROM, no emulation; it binds a
// port on 127.0.0.1 for a moment and frees it. Its own scratch cfg: it never touches the real portal.cfg.
const obs = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_obs.gd'],
  { windowsHide: true, encoding: 'utf8', timeout: 120_000, env: { ...process.env, COOP_PORTAL_CFG: join(RUN, 'portal-obs.cfg') } });
const obsLines = (obs.stdout ?? '').split('\n').filter((l) => l.startsWith('OBS '));
const obsBad = [...obsLines.filter((l) => / FAIL|=FAIL/.test(l)), ...`${obs.stdout ?? ''}\n${obs.stderr ?? ''}`.split('\n').filter((l) => /SCRIPT ERROR/.test(l))];
const obsDone = obsLines.some((l) => l.startsWith('OBS done'));
const obsOk = obsBad.length === 0 && obsDone;
console.log(`${obsOk ? 'PASS' : 'FAIL'}  OBS view  (${obsLines.length - 1} checks)`);
if (!obsOk) { console.log(obsLines.join('\n')); console.log((obs.stdout ?? '').split('\n').filter((l) => /ERROR|SCRIPT/.test(l)).join('\n')); }
// The phone pad server (check_phone.gd): token and code pairing, Host/Origin/private-peer checks, one phone per seat, the QR screen and the
// Settings row. No ROM; its sockets bind 127.0.0.1 only for a moment. Its own scratch cfg: it never touches the real portal.cfg.
const phone = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_phone.gd'],
  { windowsHide: true, encoding: 'utf8', timeout: 120_000, env: { ...process.env, COOP_PORTAL_CFG: join(RUN, 'portal-phone.cfg'), COOP_PORTAL_LANG: 'en' } });
const phoneLines = (phone.stdout ?? '').split('\n').filter((l) => l.startsWith('PHONE '));
const phoneBad = [...phoneLines.filter((l) => / FAIL|=FAIL/.test(l)), ...`${phone.stdout ?? ''}\n${phone.stderr ?? ''}`.split('\n').filter((l) => /SCRIPT ERROR/.test(l))];
const phoneOk = phoneBad.length === 0 && phoneLines.some((l) => l.startsWith('PHONE done failed=0'));
console.log(`${phoneOk ? 'PASS' : 'FAIL'}  phone pad server  (${phoneLines.length - 1} checks)`);
if (!phoneOk) { console.log(phoneLines.join('\n')); console.log((phone.stdout ?? '').split('\n').filter((l) => /ERROR|SCRIPT/.test(l)).join('\n')); }
// The Setup assistant (check_setup.gd): each step x {Skip, Esc, Android back, controller B}, the flag, the defaults, the next launch, a guest,
// the deferred banner, the pickers, the Help page and the migration. No ROM; its own scratch cfg and library: it never touches the real portal.cfg.
const setup = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_setup.gd'],
  { windowsHide: true, encoding: 'utf8', timeout: 280_000, env: { ...process.env, COOP_PORTAL_CFG: join(RUN, 'portal-setup.cfg'), COOP_PORTAL_LANG: 'en' } });
const setupLines = (setup.stdout ?? '').split('\n').filter((l) => l.startsWith('UI '));
const setupBad = [...setupLines.filter((l) => / FAIL|=FAIL/.test(l)), ...`${setup.stdout ?? ''}\n${setup.stderr ?? ''}`.split('\n').filter((l) => /SCRIPT ERROR/.test(l))];
const setupOk = setupBad.length === 0 && setupLines.length > 60 && setupLines.some((l) => l.startsWith('UI done (0 failed)'));
console.log(`${setupOk ? 'PASS' : 'FAIL'}  Setup assistant  (${setupLines.length - 1} checks)`);
if (!setupOk) { console.log(setupLines.join('\n')); console.log((setup.stdout ?? '').split('\n').filter((l) => /ERROR|SCRIPT/.test(l)).join('\n')); }
// Prepare OBS (check_obs_ws.gd): the plan's rectangles, the obs-websocket client's pure parts and the Settings > OBS widgets. The
// fake-server scenarios run in portal/obs-ws.test.mjs. Its own scratch cfg and data folder; no network beyond a refused loopback connection.
const obsws = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_obs_ws.gd'],
  { windowsHide: true, encoding: 'utf8', timeout: 180_000, env: { ...process.env, COOP_PORTAL_CFG: join(RUN, 'portal-obsws.cfg'), COOP_PORTAL_LANG: 'en', XDG_DATA_HOME: join(RUN, 'obsws-data'), APPDATA: join(RUN, 'obsws-data') } });
const obswsLines = (obsws.stdout ?? '').split('\n').filter((l) => l.startsWith('OBSWS ') && !l.startsWith('OBSWS_RESULT'));
const obswsBad = [...obswsLines.filter((l) => / FAIL|=FAIL/.test(l)), ...`${obsws.stdout ?? ''}\n${obsws.stderr ?? ''}`.split('\n').filter((l) => /SCRIPT ERROR/.test(l))];
const obswsOk = obswsBad.length === 0 && obswsLines.some((l) => l.startsWith('OBSWS done'));
console.log(`${obswsOk ? 'PASS' : 'FAIL'}  Prepare OBS  (${obswsLines.length - 1} checks)`);
if (!obswsOk) { console.log(obswsLines.join('\n')); console.log((obsws.stdout ?? '').split('\n').filter((l) => /ERROR|SCRIPT/.test(l)).join('\n')); }
// ROM hacks (check_patch.gd): IPS/UPS/BPS appliers and the portal flow on synthetic ROMs and patches; no real ROM, nothing outside OUT.
const patchTmp = join(RUN, 'patch-tmp');
const pat = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_patch.gd'],
  { windowsHide: true, encoding: 'utf8', timeout: 240_000, env: { ...process.env, COOP_PORTAL_CFG: join(RUN, 'portal-patch.cfg'), COOP_PATCH_TMP: patchTmp } });
const patLines = (pat.stdout ?? '').split('\n').filter((l) => l.startsWith('PATCH '));
const patBad = [...patLines.filter((l) => / FAIL|=FAIL/.test(l)), ...`${pat.stdout ?? ''}\n${pat.stderr ?? ''}`.split('\n').filter((l) => /SCRIPT ERROR/.test(l))];
const patOk = patBad.length === 0 && patLines.some((l) => l.startsWith('PATCH done'));
console.log(`${patOk ? 'PASS' : 'FAIL'}  ROM hack patches  (${patLines.length - 1} checks)`);
for (const l of (pat.stdout ?? '').split('\n').filter((x) => x.startsWith('PATCH info real_hack'))) console.log(`      ${l.slice(11)}`); // COOP_PATCH set: what the portal said about the real hack
if (!patOk) { console.log(patLines.join('\n')); console.log((pat.stdout ?? '').split('\n').filter((l) => /ERROR|SCRIPT/.test(l)).join('\n')); }
const profOk = profilesCheck(); // all four games
const measuresOk = measuresGate(['phone-720', 'tablet-2560', 'monitor-2560']); // the reduced sweep
if (UI_ONLY) process.exit(uiBad.length === 0 && uiDone && ui4Ok && n9Ok && n10Ok && themeOk && lobbyOk && tg9Ok && tg8cOk && pfOk && ddOk && taOk && sndOk && obsOk && phoneOk && setupOk && reachOk && obswsOk && patOk && profOk && measuresOk && langs.status === 0 ? 0 : 1);

const serverLog = [];
const { server, rooms } = createServer({ log: (m) => serverLog.push(m) }); // the log never names a room: its code is read from the relay's own table
let created = null; // the code of the room the client created
await new Promise((res) => server.listen(0, '127.0.0.1', res));
const port = server.address().port;
const t0 = Date.now();
// the second player: joins the room the client creates, stays 2 s, then closes (the client must see it come and go)
let partnerSaw = '';
const watcher = setInterval(() => {
  const code = [...rooms.keys()][0];
  if (!code) return;
  clearInterval(watcher);
  created = code;
  const s = net.connect(port, '127.0.0.1', () => s.write(JSON.stringify({ t: 'join', room: code }) + '\n'));
  s.on('data', (d) => { partnerSaw += d; });
  s.on('error', () => {});
  setTimeout(() => s.destroy(), 2000);
}, 50);
const r = await godot(['--script', 'res://tests/check_core_connect.gd', '--', `--rom=${ROM}`, `--save=${save}`,
  `--server=127.0.0.1:${port}`, `--frames=${process.env.COOP_PORTAL_FRAMES ?? 300}`, `--shot=${join(OUT, 'frame.png')}`]);
clearInterval(watcher);
server.close();
server.closeAllConnections?.();

const kv = Object.fromEntries([...r.out.matchAll(/^CHECK (\w+)=(.*)$/gm)].map((m) => [m[1], m[2].trim()]));
const checks = [
  ['Godot loaded the extension, the ROM and the Lua client and ran the frames', Number(kv.frames) > 0 && !kv.error, kv.error ?? `${kv.frames} frames`],
  ['video frame 240x160', kv.image === '240x160', kv.image],
  ['audio produced', Number(kv.audio_frames) > 0, `${kv.audio_frames} stereo frames`],
  ["the client's first message (create) reached the relay", created !== null && serverLog.filter((l) => l === 'a room was created').length === 1, serverLog.join(' | ') || 'relay saw nothing'],
  ['the status channel reported no room before connecting', kv.first_status === 'in_room=false room=', kv.first_status],
  ['the settings reached the client (rules and the 6b options table)', kv.settings_sent === 'true' && kv.settings_read === 'true', `sent ${kv.settings_sent}, read back ${kv.settings_read}`],
  ["the game's own difficulty table is loaded in the app's core", kv.tune_table === 'true', kv.tune_table],
  ['the status channel reported the room code and that we host it', kv.room && kv.room === created && kv.status_host === 'true', `client ${kv.room}, relay ${created}, host ${kv.status_host}`],
  ['the second player joined and the portal saw "connected"', kv.seen_partner === 'true' && kv.partner_state === 'connected' && /"joined"/.test(partnerSaw), `${kv.partner_state}`],
  ['the second player left and the portal saw "disconnected"', kv.seen_gone === 'true' && kv.gone_state === 'disconnected', `${kv.gone_state}`],
  ['leaving the room is reported by the status channel', kv.left === 'true', kv.left],
  ['the relay closed the room after we left', serverLog.includes('a room closed'), serverLog.join(' | ')],
  ['a second game loads in the same process (quit to menu, play again)', kv.second_game === 'true', kv.second_game],
];
let failed = (uiBad.length === 0 && uiDone ? 0 : 1) + (obsOk ? 0 : 1) + (patOk ? 0 : 1) + (langs.status === 0 && profOk && measuresOk ? 0 : 1) + (ddOk ? 0 : 1) + (taOk ? 0 : 1) + (sndOk ? 0 : 1) + (ui4Ok ? 0 : 1) + (n9Ok ? 0 : 1) + (n10Ok ? 0 : 1) + (themeOk ? 0 : 1) + (lobbyOk ? 0 : 1) + (tg9Ok ? 0 : 1) + (tg8cOk ? 0 : 1) + (pfOk ? 0 : 1) + (obswsOk ? 0 : 1) + (phoneOk ? 0 : 1) + (setupOk ? 0 : 1) + (reachOk ? 0 : 1); // BETA4-INT: UI4 counts too
if (!(await auditCheck())) failed++;
if (!(await w1Check())) failed++;
for (const [name, ok, ev] of checks) { console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}  (${ev})`); if (!ok) failed++; }
if (failed) console.log(r.out.split('\n').slice(-40).join('\n'));
console.log(`${failed ? 'FAIL' : 'PASS'}  portal check, ${((Date.now() - t0) / 1000).toFixed(1)} s, Godot exit ${r.code}`);
process.exit(failed ? 1 : 0);
