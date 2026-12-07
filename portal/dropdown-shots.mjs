// SPDX-License-Identifier: GPL-3.0-or-later

// Screenshot driver: runs check_dropdown_shots.gd (Settings > Profiles drop-down opened by a finger tap and scrolled by a drag,
// UI Small and Normal) under Xvfb for one device profile. Usage: node portal/dropdown-shots.mjs <profile-name-substring> <outdir>
// The PNGs go to <outdir>, outside git.
import { spawn } from 'node:child_process';
import { existsSync, mkdirSync, rmSync, copyFileSync, writeFileSync, readdirSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { DEFAULT_ROM, findGodot } from '../harness/lib/platform.mjs';
import { PROFILES, fakeOf } from './shots.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const [pick, outdir] = process.argv.slice(2);
const p = PROFILES.find((x) => x.name.includes(pick));
if (!p || !outdir) { console.error('usage: node portal/dropdown-shots.mjs <profile> <outdir> '); process.exit(2); }
const ROM = process.env.COOP_ROM ?? DEFAULT_ROM;
const out = resolve(outdir, p.name);
const scratch = join(out, '.scratch');
rmSync(scratch, { recursive: true, force: true });
mkdirSync(join(scratch, 'data'), { recursive: true });
let rom = '';
if (existsSync(ROM)) { rom = join(scratch, 'game.gba'); copyFileSync(ROM, rom); }
const env = {
  ...process.env, XDG_DATA_HOME: join(scratch, 'data'), APPDATA: join(scratch, 'data'),
  COOP_PORTAL_CFG: join(scratch, 'portal.cfg'), COOP_PORTAL_ROMS: join(scratch, 'roms'), COOP_PORTAL_LANG: 'en',
  COOP_UI_FAKE: fakeOf(p), COOP_SHOTS_OUT: out, COOP_SHOTS_INFO: JSON.stringify({ ...p, lang: 'en' }), COOP_SHOTS_ROM: rom,
};
delete env.COOP_ROM;
const args = ['-a', '-s', `-screen 0 ${p.w}x${p.h}x24`, findGodot(), '--path', PROJECT, '--script', 'res://tests/check_dropdown_shots.gd',
  '--display-driver', 'x11', '--rendering-driver', 'opengl3', '--resolution', `${p.w}x${p.h}`, '--position', '0,0'];
const child = spawn('xvfb-run', args, { env, windowsHide: true });
let log = '';
child.stdout.on('data', (d) => { log += d; });
child.stderr.on('data', (d) => { log += d; });
const timer = setTimeout(() => child.kill('SIGKILL'), 600_000);
child.on('exit', (code) => {
  clearTimeout(timer);
  rmSync(scratch, { recursive: true, force: true });
  writeFileSync(join(out, 'godot.log'), log);
  const errs = log.split('\n').filter((l) => /SCRIPT ERROR|ERROR:/.test(l) && !/ALSA|pulse|audio/i.test(l));
  console.log(`${code === 0 && /DDS done/.test(log) && !errs.length ? 'PASS' : 'FAIL'}  ${p.name}  ${readdirSync(out).filter((f) => f.endsWith('.png')).length} png  ${errs.slice(0, 3).join(' | ')}`);
  process.exit(code === 0 && /DDS done/.test(log) && !errs.length ? 0 : 1);
});
