// SPDX-License-Identifier: GPL-3.0-or-later

import { spawn } from 'node:child_process';
import { mkdirSync, rmSync, writeFileSync, existsSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';
import { findGodot } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const PROFILES = {
  landscape: { name: 'phone-1920x1080', w: 1920, h: 1080, inches: 5.5, dpi: 480, touch: true, handheld: true },
  portrait: { name: 'phone-1080x1920', w: 1080, h: 1920, inches: 5.5, dpi: 480, touch: true, handheld: true },
};
const args = process.argv.slice(2);
const flag = (k, d) => (args.find((a) => a.startsWith(`--${k}=`)) ?? `--${k}=${d}`).split('=')[1];
const pos = args.filter((a) => !a.startsWith('--'));
const outdir = resolve(pos[0] ?? '.local/c4-shots');
const tags = pos.slice(1).length ? pos.slice(1) : ['rr41'];
const profiles = flag('profiles', 'landscape,portrait').split(',');
const lang = flag('lang', 'en');

function run(tag, key) {
  const p = PROFILES[key];
  const dir = join(outdir, `${p.name}-${tag}`);
  rmSync(dir, { recursive: true, force: true });
  mkdirSync(dir, { recursive: true });
  const scratch = join(tmpdir(), `c4shots-${process.pid}-${tag}-${key}`);
  rmSync(scratch, { recursive: true, force: true });
  mkdirSync(join(scratch, 'data'), { recursive: true });
  const cfg = join(scratch, 'portal.cfg');
  writeFileSync(cfg, '');
  const env = {
    ...process.env, XDG_DATA_HOME: join(scratch, 'data'), APPDATA: join(scratch, 'data'), COOP_PORTAL_CFG: cfg,
    COOP_PORTAL_ROMS: join(scratch, 'roms'), COOP_PORTAL_LANG: lang, COOP_UI_FAKE: `dpi=${p.dpi},handheld=1`,
    COOP_SHOTS_OUT: dir, COOP_SHOTS_INFO: JSON.stringify({ ...p, tag, lang }),
  };
  delete env.COOP_ROM; delete env.COOP_PATCH;
  const a = ['-a', '-s', `-screen 0 ${p.w}x${p.h}x24`, GODOT, '--path', PROJECT, '--script', 'res://tests/check_hack_settings_shots.gd',
    '--display-driver', 'x11', '--rendering-driver', 'opengl3', '--resolution', `${p.w}x${p.h}`, '--position', '0,0'];
  return new Promise((res) => {
    const child = spawn('xvfb-run', a, { env, windowsHide: true });
    let out = '';
    child.stdout.on('data', (d) => { out += d; });
    child.stderr.on('data', (d) => { out += d; });
    const timer = setTimeout(() => child.kill('SIGKILL'), 400_000);
    child.on('exit', (code) => {
      clearTimeout(timer);
      rmSync(scratch, { recursive: true, force: true });
      const lines = out.split('\n');
      const done = lines.filter((l) => l.startsWith('C4SHOTS'));
      const bad = lines.filter((l) => /SCRIPT ERROR|Parse Error/.test(l));
      console.log(`${done.length && !bad.length && code === 0 ? 'PASS' : 'FAIL'}  ${p.name} ${tag}: ${done.join(' ') || 'no output'} -> ${dir}`);
      if (!done.length || bad.length) console.log(lines.slice(-30).join('\n'));
      res(done.length && !bad.length && code === 0);
    });
  });
}

if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) console.error('note: portal/project/.godot missing; open it once with --import');
let ok = true;
for (const tag of tags) for (const key of profiles) ok = (await run(tag, key)) && ok;
process.exit(ok ? 0 : 1);
