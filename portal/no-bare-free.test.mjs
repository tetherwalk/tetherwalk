// SPDX-License-Identifier: GPL-3.0-or-later

// A bare free() call compiles in the editor and not in a release export template ("not found in base self"): the script
// that has one does not load in the APK or the Windows build, and neither does anything that needs it. No Godot needed.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join, resolve, dirname, relative } from 'node:path';
import { fileURLToPath } from 'node:url';

const PROJECT = resolve(dirname(fileURLToPath(import.meta.url)), 'project');

test('no script of the app calls free() on itself', () => {
  const found = [];
  for (const name of readdirSync(PROJECT, { recursive: true })) {
    if (!name.endsWith('.gd')) continue;
    readFileSync(join(PROJECT, name), 'utf8').split('\n').forEach((line, i) => {
      const code = line.split('#')[0];
      if (/(^|[\s;:(])(self\.)?free\(\)/.test(code) && !/\bfunc\s+free\b/.test(code)) found.push(`${relative(PROJECT, join(PROJECT, name))}:${i + 1}`);
    });
  }
  assert.deepEqual(found, []);
});
