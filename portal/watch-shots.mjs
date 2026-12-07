// SPDX-License-Identifier: GPL-3.0-or-later

// The watch panel's visual review: check_watch.gd shots under Xvfb, one PNG per fixture state (no battle, watching mid-battle, battle ended,
// fighter refused) at a phone width (360 px) and a desktop width (1440 px), in English and Spanish. No ROM art: only the portal.
// Usage: node portal/watch-shots.mjs <outdir>      (run inside flock /tmp/tetherwalk-xvfb.lock)
import { spawn } from 'node:child_process';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';
import { findGodot } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const OUT = resolve(process.argv[2] ?? join(ROOT, '.local', 'watch-shots'));
const SIZES = [{ tag: 'w360', w: 360, h: 740 }, { tag: 'w1440', w: 1440, h: 900 }];
mkdirSync(OUT, { recursive: true });
for (const lang of ['en', 'es']) {
  for (const p of SIZES) {
    const scratch = mkdtempSync(join(tmpdir(), 'watchshots-'));
    mkdirSync(join(scratch, 'data'), { recursive: true });
    writeFileSync(join(scratch, 'portal.cfg'), '');
    const env = {
      ...process.env, XDG_DATA_HOME: join(scratch, 'data'), APPDATA: join(scratch, 'data'), COOP_PORTAL_CFG: join(scratch, 'portal.cfg'),
      COOP_PORTAL_ROMS: join(scratch, 'roms'), COOP_PORTAL_LANG: lang, COOP_SHOTS_OUT: OUT, COOP_SHOTS_INFO: JSON.stringify(p),
    };
    delete env.COOP_ROM; delete env.COOP_PATCH;
    const args = ['-a', '-s', `-screen 0 ${p.w}x${p.h}x24`, GODOT, '--path', PROJECT, '--script', 'res://tests/check_watch.gd',
      '--display-driver', 'x11', '--rendering-driver', 'opengl3', '--resolution', `${p.w}x${p.h}`, '--position', '0,0', '--', 'shots'];
    const out = await new Promise((res) => {
      const c = spawn('xvfb-run', args, { env, windowsHide: true });
      let o = '';
      c.stdout.on('data', (d) => { o += d; });
      c.stderr.on('data', (d) => { o += d; });
      const t = setTimeout(() => c.kill('SIGKILL'), 200_000);
      c.on('exit', (code) => { clearTimeout(t); res(`${o}\nexit ${code}`); });
    });
    rmSync(scratch, { recursive: true, force: true });
    if (process.env.WATCH_DEBUG) console.log(out.split('\n').filter((l) => l.startsWith('WATCH row')).join('\n'));
    const bad = out.split('\n').filter((l) => /SCRIPT ERROR|ERROR:/.test(l) && !/ALSA|pulse|audio/i.test(l));
    console.log(`${/WATCH done failed=0/.test(out) && bad.length === 0 ? 'OK ' : 'BAD'} ${lang} ${p.tag}`);
    for (const l of bad.slice(0, 6)) console.log('  ' + l);
  }
}
