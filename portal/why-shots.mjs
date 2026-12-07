// SPDX-License-Identifier: GPL-3.0-or-later

import { spawn } from 'node:child_process';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';
import { findGodot } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const [hack, outdir, ...rest] = process.argv.slice(2);
const lang = (rest.find((a) => a.startsWith('--lang=')) ?? '--lang=en').slice(7);
const size = (rest.find((a) => a.startsWith('--size=')) ?? '--size=small').slice(7);
const PROFILES = [
  { tag: 'phone1920x1080', w: 1920, h: 1080, inches: 5.5, dpi: 480 },
  { tag: 'phone1080x1920', w: 1080, h: 1920, inches: 5.5, dpi: 480 },
];
const OUT = resolve(outdir);
mkdirSync(OUT, { recursive: true });
for (const p of PROFILES) {
  const scratch = mkdtempSync(join(tmpdir(), 'whyshots-'));
  mkdirSync(join(scratch, 'data'), { recursive: true });
  writeFileSync(join(scratch, 'portal.cfg'), '');
  const env = {
    ...process.env, XDG_DATA_HOME: join(scratch, 'data'), APPDATA: join(scratch, 'data'),
    COOP_PORTAL_CFG: join(scratch, 'portal.cfg'), COOP_PORTAL_ROMS: join(scratch, 'roms'), COOP_PORTAL_LANG: lang,
    COOP_UI_FAKE: `dpi=${p.dpi},handheld=1`, COOP_SHOTS_OUT: OUT, COOP_WHY_GAME: hack, COOP_WHY_SIZE: size, COOP_SHOTS_INFO: JSON.stringify(p),
  };
  delete env.COOP_ROM; delete env.COOP_PATCH;
  const args = ['-a', '-s', `-screen 0 ${p.w}x${p.h}x24`, GODOT, '--path', PROJECT, '--script', 'res://tests/check_why_shots.gd',
    '--display-driver', 'x11', '--rendering-driver', 'opengl3', '--resolution', `${p.w}x${p.h}`, '--position', '0,0'];
  const out = await new Promise((res) => {
    const c = spawn('xvfb-run', args, { env, windowsHide: true });
    let o = '';
    c.stdout.on('data', (d) => { o += d; });
    c.stderr.on('data', (d) => { o += d; });
    const t = setTimeout(() => c.kill('SIGKILL'), 300_000);
    c.on('exit', (code) => { clearTimeout(t); res(`${o}\nexit ${code}`); });
  });
  rmSync(scratch, { recursive: true, force: true });
  const bad = out.split('\n').filter((l) => /SCRIPT ERROR|ERROR:/.test(l) && !/ALSA|pulse|audio/i.test(l));
  console.log(`${/WHYSHOTS done/.test(out) && bad.length === 0 ? 'OK ' : 'BAD'} ${hack} ${p.tag}: ${(out.match(/WHYSHOTS done.*/) ?? ['no done line'])[0]}`);
  for (const l of bad.slice(0, 6)) console.log('  ' + l);
}
