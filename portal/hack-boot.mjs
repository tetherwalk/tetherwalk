// SPDX-License-Identifier: GPL-3.0-or-later

// Boots each real ROM hack from this machine's dumps and patches, one at a time, headless (portal/project/tests/check_hack_boot.gd).
// The patches are read from the hacks folder and the originals from the dump folder (paths.conf or the environment, tools/local-paths.mjs)
// the way the bench finds them. Nothing is written but the scratch run folder and the title-screen PNGs in .local/hack-boot/.
// Usage: node portal/hack-boot.mjs [hack id ...] [--frames=N] [--cold]      (default: all five; run sh portal/build.sh once first)
import { spawn } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, rmSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot } from '../harness/lib/platform.mjs';
import { findRom } from '../tools/story-lib.mjs';
import { hacksDir } from '../tools/report-load.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const HACKS_DIR = hacksDir();
const OUT = join(ROOT, '.local', 'hack-boot');
const FIRERED = { gameCode: 'BPRE', revision: 0, sha1: '41cb23d8dccc8ebd7c649cd8fbb58eeace6e2fdc' };
const HACKS = {
  rr41: { dir: 'radical-red-4.1', ext: 'ups', base: FIRERED },
};
const args = process.argv.slice(2);
const frames = (args.find((a) => a.startsWith('--frames=')) ?? '--frames=6000').slice(9);
const cold = args.includes('--cold') ? ['--cold'] : []; // Start without the cached image, as before the cache
const ids = args.filter((a) => !a.startsWith('--'));
const run = (ids.length ? ids : Object.keys(HACKS));

const godot = findGodot();
let failed = 0;
for (const id of run) {
  const h = HACKS[id];
  if (!h) { console.log(`FAIL ${id}: unknown hack`); failed++; continue; }
  const dir = join(HACKS_DIR, h.dir);
  const patch = existsSync(dir) ? readdirSync(dir).find((f) => f.toLowerCase().endsWith(`.${h.ext}`)) : null;
  const base = findRom(h.base);
  if (!patch || !base) { console.log(`FAIL ${id}: ${!patch ? `no .${h.ext} patch in ${dir}` : `no ${h.base.gameCode} dump found (paths.conf)`}`); failed++; continue; }
  const scratch = join(OUT, `run-${id}-${process.pid}`);
  rmSync(scratch, { recursive: true, force: true });
  mkdirSync(join(scratch, 'data'), { recursive: true });
  mkdirSync(join(scratch, 'roms'), { recursive: true });
  const env = { ...process.env, XDG_DATA_HOME: join(scratch, 'data'), APPDATA: join(scratch, 'data'), COOP_PORTAL_CFG: join(scratch, 'portal.cfg'),
    COOP_PORTAL_ROMS: join(scratch, 'roms'), COOP_PORTAL_LANG: 'en' };
  const out = await new Promise((res) => {
    const p = spawn(godot, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_hack_boot.gd', '--', `--id=${id}`, `--base=${base}`,
      `--patch=${join(dir, patch)}`, `--frames=${frames}`, `--out=${OUT}`, ...cold], { windowsHide: true, env });
    let text = '';
    p.stdout.on('data', (d) => { text += d; });
    p.stderr.on('data', (d) => { text += d; });
    const t = setTimeout(() => p.kill(), 280_000);
    p.on('exit', (code) => { clearTimeout(t); res({ code, text }); });
  });
  rmSync(scratch, { recursive: true, force: true });
  const lines = out.text.split('\n').filter((l) => l.startsWith('HACKBOOT '));
  const scriptErrors = out.text.split('\n').filter((l) => /SCRIPT ERROR/.test(l));
  const ok = out.code === 0 && lines.some((l) => l === 'HACKBOOT booted=true') && scriptErrors.length === 0;
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${id}  (${patch})`);
  for (const l of lines) console.log(`      ${l.slice(9)}`);
  for (const l of scriptErrors) console.log(`      ${l}`);
  if (!ok) failed++;
}
process.exit(failed ? 1 : 0);
