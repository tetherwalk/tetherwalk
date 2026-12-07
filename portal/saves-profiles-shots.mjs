// SPDX-License-Identifier: GPL-3.0-or-later

// Screenshots: the Saves screen, the first-run assistant, the Settings > Profiles drop-down and the profile card
// (before, after applying Nuzlocke, after reopening) at the phone profiles x UI size Small / Normal, under Xvfb (headless).
// Usage: node portal/saves-profiles-shots.mjs <out dir> [--lang=es]
import { spawnSync } from 'node:child_process';
import { mkdirSync, rmSync, writeFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { PROFILES, fakeOf } from './shots.mjs';
import { findGodot } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const OUT = resolve(process.argv[2] ?? join(ROOT, '.local', 'beta4-int-shots'));
const LANG = (process.argv.find((a) => a.startsWith('--lang=')) ?? '--lang=es').slice(7);
mkdirSync(OUT, { recursive: true });
const picks = ['phone-1920x1080', 'phone-1080x1920'];
let bad = 0;
for (const p of PROFILES.filter((q) => picks.some((s) => q.name.startsWith(s)))) {
  for (const size of ['small', 'normal']) {
    const scratch = join(OUT, '.work', `${p.name}-${size}`);
    rmSync(scratch, { recursive: true, force: true });
    mkdirSync(join(scratch, 'data'), { recursive: true });
    writeFileSync(join(scratch, 'portal.cfg'), `[portal]\nui_size="${size}"\nsetup="done"\nlanguage="${LANG}"\n`);
    const env = { ...process.env, XDG_DATA_HOME: join(scratch, 'data'), COOP_PORTAL_CFG: join(scratch, 'portal.cfg'), COOP_PORTAL_ROMS: join(scratch, 'roms'),
      COOP_PORTAL_LANG: LANG, COOP_UI_FAKE: fakeOf(p), COOP_SHOTS_OUT: OUT, COOP_SHOTS_TAG: `${p.w}x${p.h}-${size}` };
    delete env.COOP_ROM;
    const r = spawnSync('xvfb-run', ['-a', '-s', `-screen 0 ${p.w}x${p.h}x24`, findGodot(), '--path', PROJECT, '--script', 'res://tests/check_profiles_dropdown_shots.gd',
      '--display-driver', 'x11', '--rendering-driver', 'opengl3', '--resolution', `${p.w}x${p.h}`, '--position', '0,0'], { env, encoding: 'utf8', timeout: 300_000 });
    const out = (r.stdout ?? '') + (r.stderr ?? '');
    const ok = /SHOTS done/.test(out) && !/SCRIPT ERROR/.test(out);
    if (!ok) bad++;
    console.log(ok ? 'PASS' : 'FAIL', p.name, size, out.split('\n').filter((l) => /SCRIPT ERROR|INTSHOT/.test(l)).slice(0, 4).join(' | '));
    rmSync(scratch, { recursive: true, force: true });
  }
}
process.exit(bad ? 1 : 0);
