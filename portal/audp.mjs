// SPDX-License-Identifier: GPL-3.0-or-later

import { spawn, spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, rmSync, copyFileSync, writeFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';
import { findGodot } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const [rom, tag = 'bpee', profile = 'phone', ...rest] = process.argv.slice(2);
const shots = (rest.find((a) => a.startsWith('--shots=')) ?? '').slice(8);
if (!rom || !existsSync(rom)) { console.error('usage: node portal/audp.mjs <rom.gba> <tag> [phone|phone1080|phone1080p|desktop] [--shots=DIR]'); process.exit(2); }
if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) {
  spawnSync(GODOT, ['--headless', '--path', PROJECT, '--import'], { windowsHide: true, encoding: 'utf8', timeout: 180_000 });
}
const PROFILE_SIZES = {
  desktop: { w: 1366, h: 768, fake: 'dpi=96,handheld=0,os_scale=1.0' },
  phone: { w: 720, h: 1600, fake: 'dpi=320,handheld=1' },
  phone1080: { w: 1920, h: 1080, fake: 'dpi=480,handheld=1' },
  phone1080p: { w: 1080, h: 1920, fake: 'dpi=480,handheld=1' },
};
const P = PROFILE_SIZES[profile] ?? PROFILE_SIZES.phone;
const scratch = join(tmpdir(), `audp-${process.pid}`);
rmSync(scratch, { recursive: true, force: true });
mkdirSync(join(scratch, 'data'), { recursive: true });
const copy = join(scratch, 'game.gba');
copyFileSync(rom, copy);
const env = {
  ...process.env, XDG_DATA_HOME: join(scratch, 'data'), APPDATA: join(scratch, 'data'),
  COOP_PORTAL_CFG: join(scratch, 'portal.cfg'), COOP_PORTAL_ROMS: join(scratch, 'roms'), COOP_PORTAL_LANG: process.env.AUDP_LANG ?? 'en', COOP_UI_FAKE: P.fake,
};
delete env.COOP_ROM; delete env.COOP_PATCH;
writeFileSync(env.COOP_PORTAL_CFG, '');
const args = ['-a', '-s', `-screen 0 ${P.w}x${P.h}x24`, GODOT, '--path', PROJECT, '--script', 'res://tests/check_settings_pages_audit.gd',
  '--display-driver', 'x11', '--rendering-driver', 'opengl3', '--resolution', `${P.w}x${P.h}`, '--position', '0,0',
  '--', `--rom=${copy}`, `--tag=${tag}`, ...(shots ? [`--shots=${shots}`] : []), ...(profile === 'desktop' ? ['--desktop'] : []), ...(process.env.AUDP_WARM ? [`--warm=${process.env.AUDP_WARM}`] : [])];
const child = spawn('xvfb-run', args, { env, windowsHide: true });
let out = '';
child.stdout.on('data', (d) => { out += d; });
child.stderr.on('data', (d) => { out += d; });
const timer = setTimeout(() => child.kill('SIGKILL'), 840_000);
child.on('exit', (code) => {
  clearTimeout(timer);
  rmSync(scratch, { recursive: true, force: true });
  const lines = out.split('\n');
  console.log(lines.filter((l) => l.startsWith('AUDP ')).join('\n'));
  if (process.env.AUDP_RAW) writeFileSync(process.env.AUDP_RAW, out);
  const bad = lines.filter((l) => / FAIL|=FAIL|SCRIPT ERROR/.test(l) && !/ALSA|pulse/i.test(l));
  const done = lines.some((l) => l.startsWith('AUDP done'));
  if (!done || bad.length) console.log(lines.slice(-40).join('\n'));
  console.log(`${done && bad.length === 0 && code === 0 ? 'PASS' : 'FAIL'}  audit AUD-P ${tag} ${profile} (exit ${code})`);
  process.exit(done && bad.length === 0 && code === 0 ? 0 : 1);
});
