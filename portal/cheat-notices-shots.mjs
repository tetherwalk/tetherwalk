// SPDX-License-Identifier: GPL-3.0-or-later

import { spawn } from 'node:child_process';
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';
import { findGodot } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const [rom, tag, outdir] = process.argv.slice(2);
if (!rom || !existsSync(rom) || !tag || !outdir) { console.error('usage: node portal/cheat-notices-shots.mjs <rom.gba> <tag> <outdir>'); process.exit(2); }
const PROFILES = [
  { tag: 'phone1920x1080', w: 1920, h: 1080 },
  { tag: 'phone1080x1920', w: 1080, h: 1920 },
];
const OUT = resolve(outdir);
mkdirSync(OUT, { recursive: true });
let bad = 0;
for (const p of PROFILES) {
  const scratch = mkdtempSync(join(tmpdir(), 'c5notices-'));
  mkdirSync(join(scratch, 'data'), { recursive: true });
  writeFileSync(join(scratch, 'portal.cfg'), '');
  copyFileSync(rom, join(scratch, 'game.gba'));
  const env = {
    ...process.env, XDG_DATA_HOME: join(scratch, 'data'), APPDATA: join(scratch, 'data'),
    COOP_PORTAL_CFG: join(scratch, 'portal.cfg'), COOP_PORTAL_ROMS: join(scratch, 'roms'), COOP_PORTAL_LANG: 'en', COOP_UI_FAKE: 'dpi=480,handheld=1',
  };
  delete env.COOP_ROM; delete env.COOP_PATCH;
  const args = ['-a', '-s', `-screen 0 ${p.w}x${p.h}x24`, GODOT, '--path', PROJECT, '--script', 'res://tests/check_cheat_notices_shots.gd',
    '--display-driver', 'x11', '--rendering-driver', 'opengl3', '--resolution', `${p.w}x${p.h}`, '--position', '0,0',
    '--', `--rom=${join(scratch, 'game.gba')}`, `--tag=${tag}-${p.tag}`, `--shots=${OUT}`];
  const out = await new Promise((res) => {
    const c = spawn('xvfb-run', args, { env, windowsHide: true });
    let o = '';
    c.stdout.on('data', (d) => { o += d; });
    c.stderr.on('data', (d) => { o += d; });
    const t = setTimeout(() => c.kill('SIGKILL'), 400_000);
    c.on('exit', (code) => { clearTimeout(t); res(`${o}\nexit ${code}`); });
  });
  rmSync(scratch, { recursive: true, force: true });
  const lines = out.split('\n');
  console.log(lines.filter((l) => l.startsWith('C5NOTICES') || /SCRIPT ERROR/.test(l)).join('\n'));
  if (!lines.some((l) => l.startsWith('C5NOTICES done')) || lines.some((l) => /SCRIPT ERROR/.test(l))) { bad++; console.log(lines.slice(-30).join('\n')); }
}
process.exit(bad ? 1 : 0);
