// SPDX-License-Identifier: GPL-3.0-or-later

// tools/thumb-mini.mjs on hand-assembled Thumb: the flags of a compare, a call answered by the caller, a patched halfword, and a
// refusal of what it does not decode
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { runThumb } from './thumb-mini.mjs';

const ROM = 0x08000000;
const image = (halves) => { const b = Buffer.alloc(0x100); halves.forEach((h, i) => b.writeUInt16LE(h, i * 2)); return b; };

// push {r4, lr}; bl 0x08000040; movs r1, r0; movs r0, #0; adds r0, #69; cmp r0, r1; sbcs r0, r0; negs r0, r0; pop {r4, pc}:
// 1 when the call's answer is above 69 (a fishing rod's roll)
const OLD_ROD = [0xB510, 0xF000, 0xF81D, 0x0001, 0x2000, 0x3045, 0x4288, 0x4180, 0x4240, 0xBD10];

test('a compare and a carry give the old rod slot', () => {
  const img = image(OLD_ROD);
  const run = (v, patch) => runThumb(img, ROM, { calls: { [ROM + 0x40]: () => v }, patch }).r0;
  assert.equal(run(69), 0);
  assert.equal(run(70), 1);
  assert.equal(run(0), 0);
  assert.equal(run(49, { [ROM + 10]: 0x3031 }), 0);
  assert.equal(run(50, { [ROM + 10]: 0x3031 }), 1);
});

test('an unanswered call and an unknown instruction throw', () => {
  assert.throws(() => runThumb(image(OLD_ROD), ROM), /nobody answers/);
  assert.throws(() => runThumb(image([0x5800]), ROM), /not decoded/); // ldr r0, [r0, r0]
});

test('stores by an immediate offset come back, and a load outside the image and the stores throws', () => {
  // movs r1, #60; strb r1, [r0, #0]; movs r2, #250; lsls r2, r2, #2; strh r2, [r0, #2]; ldrb r0, [r0, #0]; bx lr
  const img = image([0x213C, 0x7001, 0x22FA, 0x0092, 0x8042, 0x7800, 0x4770]);
  const r = runThumb(img, ROM, { regs: { 0: 0x0201B23C } });
  assert.equal(r.r0, 60);
  assert.deepEqual(r.stores, { [0x0201B23C]: { value: 60, bytes: 1 }, [0x0201B23E]: { value: 1000, bytes: 2 } });
  assert.throws(() => runThumb(image([0x6800, 0x4770]), ROM, { regs: { 0: 0x03000000 } }), /a load from 0x3000000/);
});

test('conditional branches and a register shift', () => {
  // movs r1, #3; lsls r0, r1 (r0 << 3); cmp r0, #40; bls +2 (to movs r0, #1); bx lr; movs r0, #1; bx lr
  const img = image([0x2103, 0x4088, 0x2828, 0xD900, 0x4770, 0x2001, 0x4770]);
  assert.equal(runThumb(img, ROM, { regs: { 0: 5 } }).r0, 1);
  assert.equal(runThumb(img, ROM, { regs: { 0: 6 } }).r0, 48);
});
