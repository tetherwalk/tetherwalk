// SPDX-License-Identifier: GPL-3.0-or-later

// The portal's main screen is main.gd plus the controllers split out of it (project/screens/*.gd). Tests that read its source text
// use this one view so a regex finds the code wherever it lives. settings/ and local/ hold the controllers split out of
// settings_screen.gd and local_game.gd; they are included on request.
import { readFileSync, readdirSync, existsSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

export const PROJECT = join(resolve(dirname(fileURLToPath(import.meta.url))), 'project');

// The .gd files of a project subfolder, sorted, as project-relative paths
export function folderFiles(dir) {
  const d = join(PROJECT, dir);
  return existsSync(d) ? readdirSync(d).filter((f) => f.endsWith('.gd')).sort().map((f) => `${dir}/${f}`) : [];
}

// main.gd followed by every screens/*.gd (plus the dirs named in `also`, e.g. ['settings', 'local']), joined by a newline
export function mainSource(also = []) {
  const files = ['main.gd', ...folderFiles('screens'), ...also.flatMap(folderFiles)];
  return files.map((f) => readFileSync(join(PROJECT, f), 'utf8')).join('\n');
}
