// SPDX-License-Identifier: GPL-3.0-or-later

import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

// Removes the states `names` of `dir` that another version of `maker` (a file) made, and returns the names removed. The stamp is
// written first: a second run at that moment finds states missing, not old.
export function freshStates(dir, names, maker) {
  const made = createHash('sha256').update(readFileSync(maker, 'utf8').replaceAll('\r', '')).digest('hex');
  const stamp = join(dir, 'made-by.txt');
  if (existsSync(stamp) && readFileSync(stamp, 'utf8') === made) return [];
  mkdirSync(dir, { recursive: true });
  writeFileSync(stamp, made);
  const old = names.filter((n) => existsSync(join(dir, `${n}.ss0`)));
  for (const n of old) rmSync(join(dir, `${n}.ss0`));
  return old;
}
