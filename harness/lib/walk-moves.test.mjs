// SPDX-License-Identifier: GPL-3.0-or-later

// The walkthrough's player leaves a move the battle turned down (no ROM): node --test harness/lib/walk-moves.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { MoveMemory, bestAttack, offered } from './walk-moves.mjs';

const LIST = [{ n: 0, id: 33, pp: 35 }, { n: 1, id: 45, pp: 40 }, { n: 2, id: 145, pp: 30 }];
const ids = (l) => l.map((m) => m.id);

test('a refused move is left for the rest of the battle', () => {
  const mem = new MoveMemory();
  assert.deepEqual(ids(mem.open(LIST, 'Go BULBASAUR')), [33, 45, 145]);
  mem.press(33);
  mem.away();
  assert.deepEqual(ids(mem.open(LIST, 'BULBASAURs TACKLE is disabled')), [45, 145]);
  mem.press(145);
  mem.away();
  assert.deepEqual(ids(mem.open(LIST, 'BULBASAUR used BUBBLE')), [45, 145]);
  mem.reset();
  assert.equal(mem.open(LIST, '').length, 3);
});

test('the old message does not refuse the move just pressed, and the same message twice refuses both', () => {
  const mem = new MoveMemory();
  mem.open(LIST, ''); mem.press(33); mem.away();
  assert.equal(mem.open(LIST, 'Theres no PP left for this move').length, 2);
  mem.press(45); // the list is still on screen for a tick
  assert.equal(mem.open(LIST, 'Theres no PP left for this move').length, 2);
  mem.away();
  assert.deepEqual(ids(mem.open(LIST, 'Theres no PP left for this move')), [145]);
});

test('a refusal the opening list writes over counts all the same', () => {
  const mem = new MoveMemory();
  mem.open(LIST, 'TYPE/NORMAL'); mem.press(33, 'TYPE/NORMAL');
  mem.away('TYPE/NORMAL');
  mem.away('WARTORTLEs TACKLE is disabled');
  mem.away('WARTORTLEs TACKLE is disabled');
  assert.deepEqual(ids(mem.open(LIST, 'TYPE/NORMAL')), [45, 145]);
});

test('with every move refused all of them are tried again', () => {
  const mem = new MoveMemory(), one = LIST.slice(0, 1);
  mem.open(one, ''); mem.press(33); mem.away();
  assert.deepEqual(ids(mem.open(one, 'TACKLE is disabled')), [33]);
});

test('the attack that does most to the foes still standing is pressed', () => {
  const GRASS = 12, POISON = 3, FLYING = 2, ROCK = 5, GROUND = 4, NORMAL = 0, WATER = 11, GHOST = 7;
  const ivysaur = [{ n: 0, id: 33 }, { n: 1, id: 75 }, { n: 2, id: 45 }], own = [GRASS, POISON];
  assert.equal(bestAttack(ivysaur, own, [[NORMAL, NORMAL]]).id, 75);
  assert.equal(bestAttack(ivysaur, own, [[POISON, FLYING]]).id, 33); // a Zubat
  assert.equal(bestAttack(ivysaur, own, [[ROCK, GROUND]]).id, 75);
  assert.equal(bestAttack([{ n: 0, id: 33 }, { n: 1, id: 145 }], [WATER, WATER], [[ROCK, GROUND]]).id, 145);
  assert.equal(bestAttack([{ n: 0, id: 33 }], own, [[GHOST, POISON]]), null);
  assert.equal(bestAttack([{ n: 2, id: 45 }], own, [[NORMAL, NORMAL]]), null);
});

test('the moves come from the request, without the empty places and those with no PP left', () => {
  // Wartortle's request in FireRed: Tackle (no PP left here), Tail Whip, Bubble, Withdraw
  const b = Buffer.from('2100270091006e00001e1e28231e1e2808000b0b', 'hex');
  assert.deepEqual(offered(b), { moves: [{ n: 1, id: 39, pp: 30 }, { n: 2, id: 145, pp: 30 }, { n: 3, id: 110, pp: 40 }], species: 8, types: [11, 11] });
  assert.deepEqual(offered(Buffer.alloc(20)).moves, []);
});
