// SPDX-License-Identifier: GPL-3.0-or-later

import { spawn, spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, rmSync, copyFileSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { loadavg } from 'node:os';
import { DEFAULT_ROM, findGodot } from '../harness/lib/platform.mjs';
import { CODES } from './lang.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const OUT = join(ROOT, '.local', 'ui-shots');
const GODOT = findGodot();
const STALL_MS = 180_000; // no new file in the run folder for this long: the longest quiet stretch of a healthy run is a few seconds
const RUN_KILL_MS = 600_000;
const ROM = process.env.COOP_ROM ?? DEFAULT_ROM;

// A device: window pixels, diagonal in inches, what the OS reports (Android densityDpi, or the dpi Windows reports for its scaling),
// the OS scale factor (Windows), touch or mouse, phone/tablet (handheld) or PC.
export const PROFILES = [
  { name: 'phone-720x1600-6.1in-portrait', w: 720, h: 1600, inches: 6.1, dpi: 320, touch: true, handheld: true, os: 'android' },
  { name: 'phone-1080x2400-6.5in-portrait', w: 1080, h: 2400, inches: 6.5, dpi: 420, touch: true, handheld: true, os: 'android' },
  { name: 'phone-2400x1080-6.5in-landscape', w: 2400, h: 1080, inches: 6.5, dpi: 420, touch: true, handheld: true, os: 'android' },
  { name: 'phone-1920x1080-5.5in-landscape', w: 1920, h: 1080, inches: 5.5, dpi: 480, touch: true, handheld: true, os: 'android' },
  { name: 'phone-1080x1920-5.5in-portrait', w: 1080, h: 1920, inches: 5.5, dpi: 480, touch: true, handheld: true, os: 'android' },
  { name: 'phone-1440x3200-6.8in-portrait', w: 1440, h: 3200, inches: 6.8, dpi: 560, touch: true, handheld: true, os: 'android' },
  { name: 'tablet-1600x2560-10.5in-portrait', w: 1600, h: 2560, inches: 10.5, dpi: 320, touch: true, handheld: true, os: 'android' },
  { name: 'tablet-2560x1600-10.5in-landscape', w: 2560, h: 1600, inches: 10.5, dpi: 320, touch: true, handheld: true, os: 'android' },
  { name: 'pc-1366x768-15.6in', w: 1366, h: 768, inches: 15.6, dpi: 96, os_scale: 1.0, touch: false, handheld: false, os: 'windows' },
  { name: 'pc-1920x1080-14in-win125', w: 1920, h: 1080, inches: 14, dpi: 120, os_scale: 1.25, touch: false, handheld: false, os: 'windows' },
  { name: 'monitor-2560x1440-27in', w: 2560, h: 1440, inches: 27, dpi: 96, os_scale: 1.0, touch: false, handheld: false, os: 'windows' },
  { name: 'monitor-3840x2160-27in-win150', w: 3840, h: 2160, inches: 27, dpi: 144, os_scale: 1.5, touch: false, handheld: false, os: 'windows' },
  // only when named on the command line, so the full sweep of the gate costs the same: a handheld PC (a Steam Deck's screen) and a television
  { name: 'deck-1280x800-7in', w: 1280, h: 800, inches: 7, dpi: 96, os_scale: 1.0, touch: true, handheld: false, os: 'linux', console: true, extra: true },
  { name: 'handheld-640x480-3.5in', w: 640, h: 480, inches: 3.5, dpi: 96, os_scale: 1.0, touch: false, handheld: false, os: 'linux', console: true, extra: true }, // the Linux handhelds people ask for
  { name: 'tv-1920x1080-43in', w: 1920, h: 1080, inches: 43, dpi: 96, os_scale: 1.0, touch: false, handheld: false, os: 'linux', console: true, extra: true },
];
export const LANGS = ['es', 'en', ...CODES.slice(1)]; // es first, as the shots always had it

// What the sweep gate counts in one run's measures.json: buttons whose text is cut, overlapping controls, controls outside the view
export function sweepCounts(m) {
  const sum = (k) => (m.shots ?? []).reduce((n, s) => n + (Number(s[k]) || 0), 0);
  const cut = (m.shots ?? []).reduce((n, s) => n + (s.cut_buttons?.length ?? 0), 0);
  return { cut_buttons: cut, overlaps: sum('overlaps'), outside: sum('outside_view') };
}

export function fakeOf(p) {
  return `dpi=${p.dpi},handheld=${p.handheld ? 1 : 0}${p.os_scale ? `,os_scale=${p.os_scale}` : ''}${p.console ? ',console=1' : ''}`;
}

// One run's verdict, shared by its own PASS/FAIL line and the final exit code: it finished, exited 0 and printed no script errors.
export const runOk = (r) => r.done && r.code === 0 && r.errors.length === 0;
export const folderOf = (p, lang, theme) => `${p.name}-${lang}${theme === 'light' ? '-light' : ''}`;

function attempt(p, lang, theme, work, romCopy) {
  const tag = folderOf(p, lang, theme);
  const dir = join(OUT, tag);
  rmSync(dir, { recursive: true, force: true });
  mkdirSync(dir, { recursive: true });
  const scratch = join(work, tag);
  rmSync(scratch, { recursive: true, force: true });
  mkdirSync(join(scratch, 'data'), { recursive: true });
  const env = {
    ...process.env,
    XDG_DATA_HOME: join(scratch, 'data'), APPDATA: join(scratch, 'data'),
    COOP_PORTAL_CFG: join(scratch, 'portal.cfg'), COOP_PORTAL_ROMS: join(scratch, 'roms'), COOP_PORTAL_LANG: lang, COOP_UI_THEME: theme,
    COOP_UI_FAKE: fakeOf(p), COOP_SHOTS_OUT: dir, COOP_SHOTS_INFO: JSON.stringify({ ...p, lang, theme }), COOP_SHOTS_ROM: romCopy ?? '',
  };
  delete env.COOP_ROM;
  const args = ['-a', '-s', `-screen 0 ${p.w}x${p.h}x24`, GODOT, '--path', PROJECT, '--script', 'res://tests/check_shots.gd',
    '--display-driver', 'x11', '--rendering-driver', 'opengl3', '--resolution', `${p.w}x${p.h}`, '--position', '0,0'];
  return new Promise((res) => {
    const child = spawn('xvfb-run', args, { env, windowsHide: true, detached: true }); // its own process group: a kill takes Xvfb and Godot too
    let out = '';
    child.stdout.on('data', (d) => { out += d; });
    child.stderr.on('data', (d) => { out += d; });
    const t0 = Date.now();
    let killed = '';
    const killGroup = (why) => { killed = why; try { process.kill(-child.pid, 'SIGKILL'); } catch { /* already gone */ } };
    const timer = setTimeout(() => killGroup(`the ${RUN_KILL_MS / 1000} s limit`), RUN_KILL_MS);
    // a run that writes no new png for STALL_MS is stalled, not slow: the machine was starved
    let seen = -1, lastMove = Date.now();
    const watch = setInterval(() => {
      const n = existsSync(dir) ? readdirSync(dir).length : 0;
      if (n !== seen) { seen = n; lastMove = Date.now(); } else if (Date.now() - lastMove > STALL_MS) killGroup(`no new file for ${STALL_MS / 1000} s`);
    }, 10_000);
    child.on('exit', (code, signal) => {
      clearTimeout(timer);
      clearInterval(watch);
      rmSync(scratch, { recursive: true, force: true });
      const pngs = existsSync(dir) ? readdirSync(dir).filter((f) => f.endsWith('.png')).length : 0;
      const errors = out.split('\n').filter((l) => /SCRIPT ERROR|ERROR:/.test(l) && !/ALSA|pulse|audio/i.test(l));
      writeFileSync(join(dir, 'godot.log'), out);
      res({ name: tag, code, signal, killed, secs: Math.round((Date.now() - t0) / 1000), pngs, errors, done: /SHOTS done/.test(out),
        measured: existsSync(join(dir, 'measures.json')), tail: out.trim().split('\n').slice(-3).join(' | ').slice(0, 300) });
    });
  });
}

// A stalled or killed run is run once more: the sweep measures the layout, a starved machine is not a layout defect.
async function run(p, lang, theme, work, romCopy) {
  let r = await attempt(p, lang, theme, work, romCopy);
  const first = r;
  if (r.killed) {
    console.log(`RETRY ${r.name}: killed after ${r.secs} s (${r.killed}), ${r.pngs} png; load ${loadavg().map((x) => x.toFixed(1)).join(' ')}`);
    r = await attempt(p, lang, theme, work, romCopy);
    r.secs += first.secs; r.retried = true;
  }
  return r;
}

// Why a run left no measures.json, for the gate's own output: killed by the time limit, died on a signal or an exit code, never reached the end.
function why(r) {
  const how = r.killed ? `killed (${r.killed})` : r.signal ? `died on ${r.signal}` : `exit ${r.code}${r.done ? '' : ', no "SHOTS done"'}`;
  return `${how} after ${r.secs} s, ${r.pngs} png; last output: ${r.tail}`;
}

async function main() {
  const args = process.argv.slice(2);
  const jobs = Number((args.find((a) => a.startsWith('--jobs=')) ?? '--jobs=2').slice(7)) || 2;
  const langOnly = (args.find((a) => a.startsWith('--lang=')) ?? '').slice(7);
  const themeArg = (args.find((a) => a.startsWith('--theme=')) ?? '--theme=dark').slice(8);
  if (!['dark', 'light', 'both'].includes(themeArg)) { console.error('--theme is dark, light or both'); process.exit(2); }
  const themes = themeArg === 'both' ? ['dark', 'light'] : [themeArg];
  const picks = args.filter((a) => !a.startsWith('--'));
  const profiles = PROFILES.filter((p) => (picks.length === 0 && !p.extra) || picks.some((s) => p.name.includes(s)));
  const langs = LANGS.filter((l) => !langOnly || l === langOnly);
  if (!existsSync(GODOT)) { console.error(`missing Godot: ${GODOT} (set GODOT)`); process.exit(2); }
  // Godot registers the emulator extension during the project import (as check.mjs): without it the game screen gets the pattern
  if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) {
    spawnSync(GODOT, ['--headless', '--path', PROJECT, '--import'], { windowsHide: true, encoding: 'utf8', timeout: 180_000 });
  }
  const work = join(OUT, '.work');
  mkdirSync(work, { recursive: true });
  let romCopy = null;
  if (existsSync(ROM)) { // a scratch copy: the dump itself is only ever read
    romCopy = join(work, 'game.gba');
    rmSync(romCopy, { force: true }); // the copy keeps the dump's read-only mode, so a second run could not overwrite it
    copyFileSync(ROM, romCopy);
  }
  const queue = profiles.flatMap((p) => langs.flatMap((l) => themes.map((t) => [p, l, t])));
  const results = [];
  const lane = async () => {
    while (queue.length) {
      const [p, l, t] = queue.shift();
      const r = await run(p, l, t, work, romCopy);
      results.push(r);
      console.log(`${runOk(r) ? 'PASS' : 'FAIL'}  ${r.name}  ${r.pngs} png  ${r.secs} s${r.retried ? ' (after a retry)' : ''}${r.errors.length ? `  ${r.errors.length} errors: ${r.errors.slice(0, 3).join(' | ')}` : ''}`);
    }
  };
  await Promise.all(Array.from({ length: Math.min(jobs, 2) }, lane)); // at most two windows at once (shared machine)
  rmSync(work, { recursive: true, force: true });
  const total = results.reduce((n, r) => n + r.pngs, 0);
  const index = results.map((r) => {
    const m = join(OUT, r.name, 'measures.json');
    return existsSync(m) ? JSON.parse(readFileSync(m, 'utf8')) : { profile: r.name, missing: true };
  });
  writeFileSync(join(OUT, 'index.json'), JSON.stringify(index, null, 2));
  console.log(`${results.every(runOk) ? 'PASS' : 'FAIL'}  ${results.length} runs, ${total} png in ${OUT}`);
  let gateOk = true;
  if (args.includes('--gate')) {
    for (const [r, m] of results.map((r, i) => [r, index[i]])) {
      const c = m.missing ? null : sweepCounts(m);
      const bad = !c || c.cut_buttons + c.overlaps + c.outside > 0;
      if (bad) gateOk = false;
      console.log(`${bad ? 'FAIL' : 'PASS'}  sweep ${r.name}  ${c ? `cut_buttons=${c.cut_buttons} overlaps=${c.overlaps} outside=${c.outside}` : `no measures.json (${why(r)})`}`);
    }
  }
  if (!results.every(runOk)) gateOk = false; // a run that printed FAIL fails the gate even when its measures are clean
  if (!gateOk) { console.log('FAIL  sweep gate'); process.exit(1); }
  process.exit(results.every(runOk) ? 0 : 1);
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) main();
