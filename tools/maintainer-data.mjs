// SPDX-License-Identifier: GPL-3.0-or-later

// Where the optional maintainer data lives: calibration rows, the notes the generators write and similar working files. The folder
// exists in the maintainers' repository and is absent in the public one. Tools that read or write it resolve every path here, so a
// missing folder is handled in one way: generators skip their notes, tools that need the data exit with a clear message and tests
// that need it skip with a reason.
import { existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

export const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
// The folder name is a separate segment on purpose: the export's text scrub rewrites a literal path through that folder, which would
// leave an unusable string in exported code.
export const MAINTAINER_DIR = join(ROOT, 'private');

/** Absolute path of a file or folder inside the maintainer data folder, e.g. maintainerPath('docs', 'tune', 'bpee.json'). */
export const maintainerPath = (...parts) => join(MAINTAINER_DIR, ...parts);

/** The same inside another checkout root (tests and tools that take a root argument). */
export const maintainerPathIn = (root, ...parts) => join(root, 'private', ...parts);

/** True when the maintainer data folder (or, with parts, that file inside it) exists. */
export const hasMaintainerData = (...parts) => existsSync(maintainerPath(...parts));

/** Exits with a clear message when the maintainer data a tool needs is not there; returns the absolute path otherwise. */
export function requireMaintainerData(tool, ...parts) {
  const p = maintainerPath(...parts);
  if (!existsSync(p)) {
    console.error(`${tool}: needs maintainer data (${parts.join('/') || 'the data folder'}), which is not part of the public repository`);
    process.exit(2);
  }
  return p;
}
