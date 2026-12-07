// SPDX-License-Identifier: GPL-3.0-or-later

// The randomizer presets' screenshot driver: runs check_rnd_shots.gd (Settings > Profiles list scrolled to the randomizer presets and the card of
// one of them, UI Small and Normal) under Xvfb for one device profile. Usage: node portal/randomizer-presets-shots.mjs <profile-name-substring> <outdir> [--lang=es]
// The PNGs go to <outdir>/<profile>-<lang>, outside git.
import { spawn } from 'node:child_process';
import { existsSync, mkdirSync, rmSync, copyFileSync, writeFileSync, readdirSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { DEFAULT_ROM, findGodot } from '../harness/lib/platform.mjs';
import { PROFILES, fakeOf } from './shots.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const argv = process.argv.slice(2).filter((a) => !a.startsWith('--'));
const lang = (process.argv.find((a) => a.startsWith('--lang=')) ?? '--lang=en').slice(7);
const [pick, outdir] = argv;
const p = PROFILES.find((x) => x.name.includes(pick));
if (!p || !outdir) { console.error('usage: node portal/randomizer-presets-shots.mjs <profile> <outdir> [--lang=es]'); process.exit(2); }
const ROM = process.env.COOP_ROM ?? DEFAULT_ROM;
const out = resolve(outdir, p.name + '-' + lang);
const scratch = join(out, '.scratch');
rmSync(scratch, { recursive: true, force: true });
mkdirSync(join(scratch, 'data'), { recursive: true });
let rom = '';
if (existsSync(ROM)) { rom = join(scratch, 'game.gba'); copyFileSync(ROM, rom); }
const env = {
  ...process.env, XDG_DATA_HOME: join(scratch, 'data'), APPDATA: join(scratch, 'data'),
  COOP_PORTAL_CFG: join(scratch, 'portal.cfg'), COOP_PORTAL_ROMS: join(scratch, 'roms'), COOP_PORTAL_LANG: lang,
  COOP_UI_FAKE: fakeOf(p), COOP_SHOTS_OUT: out, COOP_SHOTS_INFO: JSON.stringify({ ...p, lang }), COOP_SHOTS_ROM: rom,
};
delete env.COOP_ROM;
const args = ['-a', '-s', `-screen 0 ${p.w}x${p.h}x24`, findGodot(), '--path', PROJECT, '--script', 'res://tests/check_rnd_shots.gd',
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
  console.log(`${code === 0 && /RNDS done/.test(log) && !errs.length ? 'PASS' : 'FAIL'}  ${p.name}  ${readdirSync(out).filter((f) => f.endsWith('.png')).length} png  ${errs.slice(0, 3).join(' | ')}`);
  process.exit(code === 0 && /RNDS done/.test(log) && !errs.length ? 0 : 1);
});
