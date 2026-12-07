// SPDX-License-Identifier: GPL-3.0-or-later

// Tests of the keys the story bench presses while it places a player (harness/lib/place-keys.mjs). the teleport's A
// presses fought a trainer's sight battle during placement and the turn's RIGHT picked Growl in its move menu (Simon, Mt. Pyre).
import test from 'node:test';
import assert from 'node:assert/strict';
import { teleportPress, turnAllowed, FACING } from '../harness/lib/place-keys.mjs';

test('teleport: A closes an arrival message, before the warp or on the destination tile (the SS Tidal)', () => {
  assert.equal(teleportPress({ arrived: true, trainer: false, free: false, used: 60 }), true);
  // May's house 1F: the message of the map the player is on holds the warp script
  assert.equal(teleportPress({ arrived: false, free: false, used: 60 }), true);
  assert.equal(teleportPress({ arrived: false, free: false, used: 90 }), true);
  // not on every frame, and not before the warp had a chance
  assert.equal(teleportPress({ arrived: false, free: false, used: 66 }), false);
  assert.equal(teleportPress({ arrived: false, free: false, used: 30 }), false);
  // a player with control needs no key
  assert.equal(teleportPress({ arrived: false, free: true, used: 60 }), false);
});

test('teleport: a trainer that saw the player on the destination tile gets no key (its battle belongs to the case)', () => {
  for (let used = 0; used < 900; used += 6) assert.equal(teleportPress({ arrived: true, trainer: true, free: false, used }), false, `used ${used}`);
});

test('turn: a direction key only with control in the overworld (in a battle it moves the move cursor)', () => {
  assert.equal(turnAllowed({ free: true, dir: 2, face: 'DOWN' }), true);
  assert.equal(turnAllowed({ free: false, dir: 2, face: 'DOWN' }), false);
});

test('turn: no key toward a direction the player already faces (it would step, onto a trigger tile)', () => {
  for (const [face, dir] of Object.entries(FACING)) {
    assert.equal(turnAllowed({ free: true, dir, face }), false, face);
    assert.equal(turnAllowed({ free: true, dir: dir % 4 + 1, face }), true, face);
  }
});
