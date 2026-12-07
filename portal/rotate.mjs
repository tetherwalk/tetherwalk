// SPDX-License-Identifier: GPL-3.0-or-later

import { spawn, spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, rmSync, copyFileSync, writeFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { DEFAULT_ROM, findGodot } from '../harness/lib/platform.mjs';
import { fakeOf } from './shots.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const outdir = process.argv[2];
if (!outdir) { console.error('usage: node portal/rotate.mjs <outdir>'); process.exit(2); }
const p = { name: 'phone-1920x1080-5.5in-rotate', w: 1920, h: 1080, inches: 5.5, dpi: 480, touch: true, handheld: true, os: 'android' };
if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) {
  spawnSync(GODOT, ['--headless', '--path', PROJECT, '--import'], { windowsHide: true, encoding: 'utf8', timeout: 180_000 });
}
const out = resolve(outdir);
rmSync(out, { recursive: true, force: true }); // only this run's pictures
const scratch = join(out, '.scratch');
rmSync(scratch, { recursive: true, force: true });
mkdirSync(join(scratch, 'data'), { recursive: true });
const ROM = process.env.COOP_ROM ?? DEFAULT_ROM;
let rom = '';
if (existsSync(ROM)) { rom = join(scratch, 'game.gba'); copyFileSync(ROM, rom); }
const env = {
  ...process.env, XDG_DATA_HOME: join(scratch, 'data'), APPDATA: join(scratch, 'data'),
  COOP_PORTAL_CFG: join(scratch, 'portal.cfg'), COOP_PORTAL_ROMS: join(scratch, 'roms'), COOP_PORTAL_LANG: 'en',
  COOP_UI_FAKE: fakeOf(p), COOP_SHOTS_OUT: out, COOP_SHOTS_INFO: JSON.stringify({ ...p, lang: 'en' }), COOP_SHOTS_ROM: rom,
};
delete env.COOP_ROM; delete env.COOP_PATCH;
const args = ['-a', '-s', '-screen 0 1920x1920x24', GODOT, '--path', PROJECT, '--script', 'res://tests/check_rotate.gd',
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
  const lines = log.split('\n');
  console.log(lines.filter((l) => l.startsWith('ROTATE ')).join('\n'));
  const errs = lines.filter((l) => /SCRIPT ERROR|ERROR:/.test(l) && !/ALSA|pulse|audio/i.test(l));
  if (errs.length) console.log(errs.slice(0, 8).join('\n'));
  const ok = code === 0 && /ROTATE done fails=0/.test(log) && !errs.length;
  console.log(`${ok ? 'PASS' : 'FAIL'}  live rotation (exit ${code})`);
  process.exit(ok ? 0 : 1);
});
