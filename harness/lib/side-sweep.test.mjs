// SPDX-License-Identifier: GPL-3.0-or-later
import test from 'node:test';
import assert from 'node:assert';
import { flagChanges, varChanges, readingChanges, parseSlice, sliceOf, listLine, parseRef, ownFlags } from './side-sweep.mjs';

const vars = (values = {}) => {
  const b = Buffer.alloc(0x200);
  for (const [id, v] of Object.entries(values)) b.writeUInt16LE(v, (Number(id) - 0x4000) * 2);
  return b;
};
const reading = (over = {}) => ({ flags: Buffer.alloc(4), ext: Buffer.alloc(0), vars: vars(), ...over });

test('flags set and cleared are named from the base', () => {
  const before = Buffer.from([0b0001, 0]), after = Buffer.from([0b0100, 0b10000000]);
  assert.deepStrictEqual(flagChanges(before, after), ['-0', '+2', '+f']);
  assert.deepStrictEqual(flagChanges(before, after, 0x900), ['-900', '+902', '+90f']);
});

test('a variable that moved is named with its new value', () => {
  assert.deepStrictEqual(varChanges(vars({ 0x4050: 1 }), vars({ 0x4050: 2, 0x40ff: 7 })), ['v4050=2', 'v40ff=7']);
});

test('two equal readings differ in nothing', () => {
  assert.deepStrictEqual(readingChanges(reading(), reading()), []);
});

test('a reading difference holds flags, the far flags and variables, not the temporary ones', () => {
  const after = reading({ flags: Buffer.from([1, 0, 0, 0]), ext: Buffer.from([2]), vars: vars({ 0x4001: 5, 0x4020: 5, 0x403f: 5, 0x4010: 3 }) });
  assert.deepStrictEqual(readingChanges(reading({ ext: Buffer.alloc(1) }), after), ['+0', '+901', 'v4010=3']);
});

test('a slice takes every n-th line, and a line reads back', () => {
  assert.deepStrictEqual(sliceOf('a\nb\n\nc\nd\n', parseSlice('1/2')), ['b', 'd']);
  assert.throws(() => parseSlice('2/2'));
  assert.deepStrictEqual(parseRef(listLine('Route8', 17, 0x81abcde)), { ref: 'Route8#17', name: 'Route8', lid: 17 });
});

test('ownFlags: the flags a script asks about and sets, through its jumps; not those it only sets', () => {
  const cmds = { 1: { name: 'checkflag', len: 3 }, 2: { name: 'setflag', len: 3 }, 3: { name: 'goto_if', len: 6 }, 4: { name: 'end', len: 1 } };
  // 0: checkflag 7; goto_if 20; setflag 9; end   20: setflag 7; end
  const mem = [1, 7, 0, 3, 1, 20, 0, 0, 0, 2, 9, 0, 4, 0, 0, 0, 0, 0, 0, 0, 2, 7, 0, 4];
  const r8 = (a) => mem[a], r16 = (a) => mem[a] | mem[a + 1] << 8;
  assert.deepEqual(ownFlags(0, { ok: (a) => a < mem.length, r8, r16, r32: (a) => r16(a), cmds, tb: {} }), [7]);
});
