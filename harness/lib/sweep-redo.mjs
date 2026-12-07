// SPDX-License-Identifier: GPL-3.0-or-later

// The story sweep's supervisor runs one child per batch of cases and every batch resumes from the output file. `--redo` means "play
// every case again", so it must act ONCE, in the supervisor: the old output file is moved aside and the children run without the flag
// (a child that kept `--redo` ignored the file, restarted at case 0 and exited 3 again, for ever).
// A `--list` (dry) or `--only` run keeps its flag and its file: it plays a few named rows and the rest of the file stays.
import { existsSync, renameSync } from 'node:fs';

export function redoOnce(argv, outPath, move = renameSync, exists = existsSync) {
  if (!argv.includes('--redo') || argv.includes('--only') || argv.includes('--list')) return argv;
  if (exists(outPath)) move(outPath, `${outPath}.prev`);
  return argv.filter((a) => a !== '--redo');
}
