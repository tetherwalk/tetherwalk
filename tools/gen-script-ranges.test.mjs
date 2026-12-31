// SPDX-License-Identifier: GPL-3.0-or-later

// The range generator (tools/gen-script-ranges.mjs) on made-up images: the walk, what it accepts and what fails it. No dump.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { walkPairs, toRanges, render, lookup, unanswered, ownLiteral } from './gen-script-ranges.mjs';

const ROM = 0x08000000;
const data = {
  cmds: { 0x02: { name: 'end', len: 1 }, 0x05: { name: 'goto', len: 5 }, 0x16: { name: 'setvar', len: 5 },
    0x28: { name: 'delay', len: 3 }, 0x30: { name: 'waitse', len: 1 }, 0x67: { name: 'message', len: 5 } },
  tb: {},
};
const word = (v) => [v & 0xFF, (v >>> 8) & 0xFF, (v >>> 16) & 0xFF, v >>> 24];
// one image: the script at +0x10, its second part at `second`
function image(body, tail, second = 0x40) {
  const rom = Buffer.alloc(0x100);
  Buffer.from([...body(ROM + second)]).copy(rom, 0x10);
  Buffer.from(tail).copy(rom, second);
  return rom;
}
// message <text>, goto <second>; there: setvar 0x4001 1, end
const message = (text) => [0x67, ...word(text)];
const goto = (to) => [0x05, ...word(to)];
const SETVAR = [0x16, 0x01, 0x40, 0x01, 0x00];
const roots = [[ROM + 0x10, ROM + 0x10, 'root']];
const ref = image((to) => [...message(ROM + 0x80), ...goto(to)], [...SETVAR, 0x02]);

test('another text address and another script address are not a difference', () => {
  const own = image((to) => [...message(ROM + 0x90), ...goto(to)], [...SETVAR, 0x02], 0x48);
  const w = walkPairs(ref, own, roots, data);
  assert.deepEqual(w.problems, []);
  assert.equal(w.map.get(ROM + 0x40).to, ROM + 0x48);
  const R = toRanges(ref, own, w.map);
  assert.deepEqual(R.problems, []);
  assert.deepEqual(R.ranges, [[ROM + 0x10, ROM + 0x10, 10], [ROM + 0x40, ROM + 0x48, 6]]);
});

test('another operand fails, a wait of another length does not', () => {
  const own = image((to) => [...message(ROM + 0x80), ...goto(to)], [0x16, 0x01, 0x40, 0x02, 0x00, 0x02]);
  assert.match(walkPairs(ref, own, roots, data).problems.join(), /setvar .* another operand at \+3/);
  const a = image((to) => goto(to), [0x28, 0x0F, 0x00, 0x02]), b = image((to) => goto(to), [0x28, 0x3C, 0x00, 0x02]);
  assert.deepEqual(walkPairs(a, b, roots, data).problems, []);
});

test('a command the other side does not have fails unless it is a known difference', () => {
  const own = image((to) => [...message(ROM + 0x80), ...goto(to)], [0x28, 0x3C, 0x00, ...SETVAR, 0x02]);
  assert.match(walkPairs(ref, own, roots, data).problems.join(), /the command is 22, at .* it is 40/);
  const w = walkPairs(ref, own, roots, data, new Map([[ROM + 0x40, { ref: 0, own: 3, why: 'a delay' }]]));
  assert.deepEqual(w.problems, []);
  assert.equal(w.used.size, 1);
  assert.equal(w.map.get(ROM + 0x40).to, ROM + 0x43);
  // the delay itself is nowhere in the ranges: the position before it is a point
  const R = toRanges(ref, own, w.map);
  assert.deepEqual(R.ranges, [[ROM + 0x10, ROM + 0x10, 10], [ROM + 0x40, ROM + 0x43, 6]]);
  assert.deepEqual([...w.points], [[ROM + 0x40, ROM + 0x40]]);
  assert.deepEqual(unanswered(R.ranges, w.points, w.map), []);
  assert.equal(lookup(R.ranges, w.points, 0, ROM + 0x40), ROM + 0x40, 'from the reference the inserted command runs');
  assert.equal(lookup(R.ranges, w.points, 1, ROM + 0x40), ROM + 0x40);
  assert.equal(lookup(R.ranges, w.points, 1, ROM + 0x43), ROM + 0x40);
  assert.match(unanswered(R.ranges, new Map(), w.map).join(), /^$/);
  assert.match(unanswered([R.ranges[0]], new Map(), w.map).join(), /has no position here.*has no position in the reference/);
});

test('a command only the reference has: the position before it goes to the next one', () => {
  const a = image((to) => goto(to), [...SETVAR, 0x30, 0x02]), b = image((to) => goto(to), [...SETVAR, 0x02]);
  const w = walkPairs(a, b, roots, data, new Map([[ROM + 0x45, { ref: 1, own: 0, why: 'a waitse' }]]));
  assert.deepEqual(w.problems, []);
  const R = toRanges(a, b, w.map);
  assert.deepEqual(unanswered(R.ranges, w.points, w.map), []);
  assert.equal(lookup(R.ranges, w.points, 0, ROM + 0x45), ROM + 0x45);
  assert.equal(lookup(R.ranges, w.points, 1, ROM + 0x45), ROM + 0x46, 'a position both sides hold wins towards the reference');
});

// special 0x188 before special 0x3B: one opcode, so only the operand tells that the command is another
test('a known difference applies when only the operand differs', () => {
  const special = { cmds: { ...data.cmds, 0x25: { name: 'special', len: 3 } }, tb: {} };
  const a = image((to) => goto(to), [0x25, 0x3B, 0x00, 0x02]), b = image((to) => goto(to), [0x25, 0x88, 0x01, 0x25, 0x3B, 0x00, 0x02]);
  assert.match(walkPairs(a, b, roots, special).problems.join(), /another operand/);
  const known = new Map([[ROM + 0x40, { ref: 0, own: 3, why: 'one special more' }]]);
  const w = walkPairs(a, b, roots, special, known);
  assert.deepEqual(w.problems, []);
  assert.equal(w.map.get(ROM + 0x40).to, ROM + 0x43);
  assert.deepEqual(walkPairs(a, a, roots, special, known).used.size, 0, 'the same command: nothing to skip');
});

// push; bl; ldr r0, =RAM; ldr r1, =script; [one more instruction in the other build]; bx lr; the words
function thumb(ram, script, extra) {
  const rom = Buffer.alloc(0x100), code = [0xB500, 0xF000, 0xF800, 0x2000, 0x2100, 0x2200, 0x2300, 0x2400, 0x2500];
  const ldr = (at, reg, word) => { code[at / 2] = 0x4800 | (reg << 8) | ((word - ((0x10 + at + 4) & ~3)) / 4); };
  code.push(0, 0, ...(extra ? [0x2601] : []), 0x4770);
  ldr(18, 0, 0x40);
  ldr(20, 1, 0x44);
  code.forEach((h, i) => rom.writeUInt16LE(h, 0x10 + 2 * i));
  rom.writeUInt32LE(ram, 0x40);
  rom.writeUInt32LE(script, 0x44);
  return rom;
}

test('the word a function loads is found in the other build, the function changed or not', () => {
  const a = thumb(0x02000100, ROM + 0x80, false), size = 0x40 - 0x10;
  assert.equal(ownLiteral(a, thumb(0x02000100, ROM + 0x90, false), 0x10, size, 0x44), ROM + 0x90);
  assert.equal(ownLiteral(a, thumb(0x02000100, ROM + 0x90, true), 0x10, size, 0x44), ROM + 0x90);
  assert.equal(ownLiteral(a, thumb(0x02000200, ROM + 0x90, true), 0x10, size, 0x44), undefined, 'other words: not the same');
  assert.equal(ownLiteral(a, Buffer.alloc(0x100), 0x10, size, 0x44), undefined);
});

test('neighbours of one shift join only over bytes that are the same', () => {
  const map = new Map([[ROM + 0x10, { to: ROM + 0x10, len: 1 }], [ROM + 0x20, { to: ROM + 0x20, len: 1 }]]);
  const a = Buffer.alloc(0x40), b = Buffer.alloc(0x40);
  assert.equal(toRanges(a, b, map).ranges.length, 1);
  b[0x18] = 7;
  assert.equal(toRanges(a, b, map).ranges.length, 2);
  a.writeUInt32LE(ROM + 0x30, 0x17);
  b.writeUInt32LE(ROM + 0x34, 0x17);
  assert.equal(toRanges(a, b, map).ranges.length, 1, 'a pointer between them is not a difference');
});

test('the file holds positions only', () => {
  const text = render('x', 'y', [[ROM + 0x10, ROM + 0x20, 10]], new Map([[ROM + 0x1A, ROM + 0x2A]]));
  assert.match(text, /\{ 0x08000010, 0x08000020, 0xA \},\n  \{ 0x0800001A, 0x0800002A, 0x0 \},/);
});
