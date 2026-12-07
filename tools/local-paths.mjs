// SPDX-License-Identifier: GPL-3.0-or-later

// Where this machine keeps its game dumps. The repository names no personal folder: a path comes from, in order,
//   1. the environment: COOP_ROM (one ROM file) and COOP_ROMS (a folder searched for dumps);
//   2. the machine's own file ~/.config/tetherwalk/paths.conf (or $COOP_PATHS): lines `rom=<file>` and `roms=<folder>`, `#` comments;
//   3. a neutral default: ~/tetherwalk-roms (and the English Emerald dump inside it).
// The file lives outside every checkout, so all worktrees share it and nothing of it can be committed or exported.
import { homedir } from 'node:os';
import { join } from 'node:path';
import { existsSync, readFileSync } from 'node:fs';

export const NEUTRAL_ROMS = join(homedir(), 'tetherwalk-roms');
export const NEUTRAL_ROM = join(NEUTRAL_ROMS, 'Pokemon - Emerald Version (USA, Europe).gba');

export const configPath = () => process.env.COOP_PATHS || join(homedir(), '.config', 'tetherwalk', 'paths.conf');

export function parseConf(text) {
  const out = {};
  for (const line of text.split(/\r?\n/)) {
    const m = /^\s*(rom|roms)\s*=\s*(.+?)\s*$/.exec(line);
    if (m && !line.trimStart().startsWith('#')) out[m[1]] = m[2];
  }
  return out;
}

export function readConf(path = configPath()) {
  try { return existsSync(path) ? parseConf(readFileSync(path, 'utf8')) : {}; } catch { return {}; }
}

// The ROM to boot when COOP_ROM is not set.
export const defaultRom = (conf = readConf()) => conf.rom ?? NEUTRAL_ROM;
// The folder searched for dumps by game code and SHA-1.
export const romsDir = (conf = readConf()) => process.env.COOP_ROMS || conf.roms || NEUTRAL_ROMS;
