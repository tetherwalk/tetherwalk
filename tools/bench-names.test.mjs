// SPDX-License-Identifier: GPL-3.0-or-later

// A scenario's name used as code: `${story-flags-shared}` is a subtraction of names nobody defines, and it only throws when the
// bench reaches that line. A mass rename left two scenarios that way for weeks.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const dir = join(dirname(fileURLToPath(import.meta.url)), '..', 'harness', 'scenarios');
const files = readdirSync(dir).filter((f) => f.endsWith('.mjs'));
const names = files.map((f) => f.slice(0, -4)).filter((n) => n.includes('-'));

test('no scenario uses another scenario\'s file name as a variable', () => {
  const bad = [];
  for (const f of files) {
    readFileSync(join(dir, f), 'utf8').split('\n').forEach((line, i) => {
      for (const m of line.matchAll(/\$\{([^}]*)/g)) {
        const code = m[1].replace(/'[^']*'|"[^"]*"/g, '');
        if (names.some((n) => new RegExp(`(?<![\\w-])${n}(?![\\w-])`).test(code))) bad.push(`${f}:${i + 1} ${m[0]}`);
      }
    });
  }
  assert.deepEqual(bad, []);
});
