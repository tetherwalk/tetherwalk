// SPDX-License-Identifier: GPL-3.0-or-later

// Godot 4.7.2 crashes in a font import when two import threads overlap: the project must import on one.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const FILE = join(resolve(dirname(fileURLToPath(import.meta.url)), '..'), 'portal', 'project', 'project.godot');

test('the portal project imports single-threaded, under [editor]', () => {
  const text = readFileSync(FILE, 'utf8');
  const sec = /^\[editor\]\s*$([\s\S]*?)(?=^\[|(?![\s\S]))/m.exec(text);
  assert.ok(sec, '[editor] section exists');
  assert.match(sec[1], /^import\/use_multiple_threads=false$/m);
});
