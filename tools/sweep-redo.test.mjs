// SPDX-License-Identifier: GPL-3.0-or-later

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { redoOnce } from '../harness/lib/sweep-redo.mjs';

test('a batched --redo moves the output aside once and the children run without the flag', () => {
  const moved = [];
  const out = redoOnce(['rr41', '--orders', 'O1@0', '--redo'], '/x/out.txt', (a, b) => moved.push([a, b]), () => true);
  assert.deepEqual(out, ['rr41', '--orders', 'O1@0']);
  assert.deepEqual(moved, [['/x/out.txt', '/x/out.txt.prev']]);
});
test('with no output file nothing is moved', () => {
  const moved = [];
  redoOnce(['rr41', '--redo'], '/x/o', (a, b) => moved.push(a), () => false);
  assert.equal(moved.length, 0);
});
test('--only keeps its flag and its file; no --redo is untouched', () => {
  const moved = [];
  const mv = () => moved.push(1);
  assert.deepEqual(redoOnce(['a', '--only', 'r', '--redo'], '/o', mv, () => true), ['a', '--only', 'r', '--redo']);
  assert.deepEqual(redoOnce(['a'], '/o', mv, () => true), ['a']);
  assert.equal(moved.length, 0);
});
test('--list (a dry run) never moves the file', () => {
  const moved = [];
  redoOnce(['a', '--list', '--redo'], '/o', () => moved.push(1), () => true);
  assert.equal(moved.length, 0);
});
