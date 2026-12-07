// SPDX-License-Identifier: GPL-3.0-or-later

// node --test tools/c-enum.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { cEnumValue } from './c-enum.mjs';

test('implicit numbering, comments skipped, another enum ignored', () => {
  const src = `enum { OTHER_A, OTHER_B };\nenum\n{\n    S_FIRST, // c\n    /* x, y */ S_SECOND,\n    S_THIRD\n};`;
  assert.equal(cEnumValue(src, 'S_FIRST'), 0);
  assert.equal(cEnumValue(src, 'S_THIRD'), 2);
  assert.equal(cEnumValue(src, 'OTHER_B'), 1);
});

test('the same enumerators shift by one when the enum starts with one more entry (Emerald vs FireRed)', () => {
  const fr = 'enum { A, B, C, D_STANDBY, D_CONFIRMED };';
  const em = 'enum { START, A, B, C, D_STANDBY, D_CONFIRMED };';
  assert.deepEqual([cEnumValue(fr, 'D_STANDBY'), cEnumValue(fr, 'D_CONFIRMED')], [3, 4]);
  assert.deepEqual([cEnumValue(em, 'D_STANDBY'), cEnumValue(em, 'D_CONFIRMED')], [4, 5]);
});

test('explicit values and a missing name', () => {
  assert.equal(cEnumValue('enum { A = 5, B, C = 0x10, D };', 'D'), 17);
  assert.throws(() => cEnumValue('enum { A };', 'Z'), /not found/);
});

test('the real pret trees, when present: 4/5 in Emerald, 3/4 in FireRed', { skip: !process.env.PRET_DIR }, async () => {
  const { readFileSync } = await import('node:fs');
  const v = (d) => ['STATE_WAIT_ACTION_CONFIRMED_STANDBY', 'STATE_WAIT_ACTION_CONFIRMED']
    .map((n) => cEnumValue(readFileSync(`${process.env.PRET_DIR}/${d}/src/battle_main.c`, 'utf8'), n));
  assert.deepEqual(v('master'), [4, 5]);
  assert.deepEqual(v('pokefirered'), [3, 4]);
});
