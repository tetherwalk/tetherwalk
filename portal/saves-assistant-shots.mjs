// SPDX-License-Identifier: GPL-3.0-or-later

// Screenshots: the Saves screen and the first-run assistant at the phone profiles x UI size Small / Normal, English, under Xvfb.
// Usage: node portal/saves-assistant-shots.mjs <out dir>      (headless: nothing shows on a display)
import { spawnSync } from 'node:child_process';
import { mkdirSync, rmSync, writeFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { PROFILES, fakeOf } from './shots.mjs';
import { findGodot } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const OUT = resolve(process.argv[2] ?? join(ROOT, '.local', 'beta4-l3-shots'));
mkdirSync(OUT, { recursive: true });
const picks = ['phone-1920x1080', 'phone-1080x1920'];
for (const p of PROFILES.filter((q) => picks.some((s) => q.name.startsWith(s)))) {
  for (const size of ['small', 'normal']) {
    const scratch = join(OUT, '.work', `${p.name}-${size}`);
    rmSync(scratch, { recursive: true, force: true });
    mkdirSync(join(scratch, 'data'), { recursive: true });
    writeFileSync(join(scratch, 'portal.cfg'), `[portal]\nui_size="${size}"\nsetup="done"\nlanguage="en"\n`);
    const env = { ...process.env, XDG_DATA_HOME: join(scratch, 'data'), COOP_PORTAL_CFG: join(scratch, 'portal.cfg'), COOP_PORTAL_ROMS: join(scratch, 'roms'),
      COOP_PORTAL_LANG: 'en', COOP_UI_FAKE: fakeOf(p), COOP_SHOTS_OUT: OUT, COOP_SHOTS_TAG: `${p.w}x${p.h}-${size}` };
    delete env.COOP_ROM;
    const r = spawnSync('xvfb-run', ['-a', '-s', `-screen 0 ${p.w}x${p.h}x24`, findGodot(), '--path', PROJECT, '--script', 'res://tests/check_saves_screen_shots.gd',
      '--display-driver', 'x11', '--rendering-driver', 'opengl3', '--resolution', `${p.w}x${p.h}`, '--position', '0,0'], { env, encoding: 'utf8', timeout: 300_000 });
    const out = (r.stdout ?? '') + (r.stderr ?? '');
    if (process.env.DBG) console.log(out.split('\n').filter((l) => /ERROR/.test(l)).join('\n')); console.log(/SHOTS done/.test(out) ? 'PASS' : 'FAIL', p.name, size, out.split('\n').filter((l) => /SCRIPT ERROR|Parse Error/.test(l)).slice(0, 3).join(' | '));
    rmSync(scratch, { recursive: true, force: true });
  }
}
