// SPDX-License-Identifier: GPL-3.0-or-later

// The watch card's visual review: check_watch.gd shots under Xvfb (a virtual display, no window), one PNG per screen (phone upright and lying,
// tablet, two desktops), theme, text size and state, in English and German. No ROM art: a stand-in picture with a text box.
// Usage: node portal/watch-shots.mjs <outdir> [lang,lang] [screen,screen]
// (run inside flock ~/.cache/tetherwalk-godot.lock)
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
const SIZES = [{ screen: 'upright', w: 412, h: 915 }, { screen: 'lying', w: 915, h: 412 }, { screen: 'upright360', w: 360, h: 800 }, { screen: 'lying360', w: 800, h: 360 }, { screen: 'tablet', w: 1024, h: 768 },
  { screen: 'desk720', w: 1280, h: 720 }, { screen: 'desk1080', w: 1920, h: 1080 }];
mkdirSync(OUT, { recursive: true });
for (const lang of (process.argv[3] ?? 'en,de').split(',')) {
  for (const p of SIZES.filter((s) => !process.argv[4] || process.argv[4].split(',').includes(s.screen))) {
    const scratch = mkdtempSync(join(tmpdir(), 'watchshots-'));
    mkdirSync(join(scratch, 'data'), { recursive: true });
    writeFileSync(join(scratch, 'portal.cfg'), '[portal]\n\nbeta_notice="seen"\n'); // no first-run notice over the captures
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
    console.log(`${/WATCH done failed=0/.test(out) && bad.length === 0 ? 'OK ' : 'BAD'} ${lang} ${p.screen}`);
    for (const l of bad.slice(0, 6)) console.log('  ' + l);
  }
}
