// SPDX-License-Identifier: GPL-3.0-or-later
import test from 'node:test';
import assert from 'node:assert/strict';
import { abreast } from './walk-rr41.mjs';
import { stepsOf } from './branch-steps.mjs';

test('nobody goes on to the Champion until both have come to the step before his door', () => {
  const list = [{}, {}], gate = abreast(list), ctx = { me: [{ step: 2 }, { step: 1 }] };
  list.push(gate);
  assert.equal(gate.until({}, 0, ctx), false); // the partner is a step behind
  ctx.me[1].step = 2;
  assert.equal(gate.until({}, 0, ctx), true);
  list.unshift({}); // a step put in front later (the shopping) moves the place with it
  assert.equal(gate.until({}, 0, ctx), false);
});

test('played on its own, step by step, that wait is over at once', () => {
  const list = [{}, {}], ctx = { me: [{ step: 0 }, { step: 0 }] };
  list.push(abreast(list));
  assert.equal(list[2].until({}, 0, ctx), false);
  assert.equal(stepsOf({ id: 'elite', title: 'The League', list })[2].list[0].until({}, 0, ctx), true);
});
