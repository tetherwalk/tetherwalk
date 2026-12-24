// SPDX-License-Identifier: GPL-3.0-or-later
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { undeclared, scripts, parserHere } from './undeclared-names.mjs';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const skip = parserHere() ? false : 'web/node_modules is not installed';

test('a name nobody declares is found, a declared one is not', { skip }, async () => {
  const bad = await undeclared('const P2 = 1;\nconst f = (a, { b: [c] }) => `${P2} ${a}${c}`;\nf(`out:${story-flags}`);\nP1.x = f.y;');
  assert.deepEqual(bad, [{ name: 'story', line: 3 }, { name: 'flags', line: 3 }, { name: 'P1', line: 4 }]);
  assert.deepEqual(await undeclared('import a, { b as c } from "x"; l: for (const i of a) { try { c(i); } catch (e) { e.z; break l; } } class K { m() { return new K(); } }'), []);
});

test('no script of the bench, the tools, the portal or the server uses an undeclared name', { skip }, async () => {
  const out = [];
  for (const f of scripts()) for (const u of await undeclared(readFileSync(join(ROOT, f), 'utf8'))) out.push(`${f}:${u.line} ${u.name}`);
  assert.deepEqual(out, []);
});
