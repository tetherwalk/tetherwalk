// SPDX-License-Identifier: GPL-3.0-or-later

// Pictures of "Two players in one window" at many window sizes and OS scales, resized in one running game (tests/shots_one_window.gd),
// under Xvfb: nothing shows on a display. Writes PNGs and measures.json into .local/one-window-shots/ (or the folder given).
// Usage: node portal/one-window-shots.mjs [out-dir] [--only=1920x1080,3840x2160]
// Needs: xvfb-run, Godot, sh portal/build.sh once, and COOP_ROM (default: the Emerald USA dump; a scratch copy is used).
import { spawnSync } from 'node:child_process';
import { copyFileSync, existsSync, mkdirSync, rmSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { DEFAULT_ROM, findGodot, ownPorts, scratchEnv } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const args = process.argv.slice(2);
const out = resolve(args.find((a) => !a.startsWith('--')) ?? join(ROOT, '.local', 'one-window-shots'));
const rom = process.env.COOP_ROM ?? DEFAULT_ROM;
if (!existsSync(rom)) throw new Error(`no ROM at ${rom} (set COOP_ROM)`);

const scratch = scratchEnv('ows');
const roms = join(dirname(scratch.env.COOP_PORTAL_CFG), 'roms');
mkdirSync(roms, { recursive: true });
const copy = join(dirname(scratch.env.COOP_PORTAL_CFG), 'game.gba');
copyFileSync(rom, copy);
rmSync(out, { recursive: true, force: true });
mkdirSync(out, { recursive: true });
const env = { ...scratch.env, ...ownPorts(), COOP_PORTAL_ROMS: roms, COOP_SHOTS_OUT: out };
delete env.COOP_PORTAL_CFG; // the second seat takes its own files, as it does for a player
delete env.COOP_ROM;
const only = args.filter((a) => a.startsWith('--only='));
const r = spawnSync('xvfb-run', ['-a', '-s', '-screen 0 3840x2160x24', findGodot(), '--path', PROJECT, '--script', 'res://tests/shots_one_window.gd',
  '--display-driver', 'x11', '--rendering-driver', 'opengl3', '--audio-driver', 'Dummy', '--resolution', '1280x720', '--position', '0,0',
  '--', `--rom=${copy}`, ...only], { env, stdio: 'inherit', timeout: 480_000 });
scratch.cleanup();
process.exit(r.status ?? 1);
