// SPDX-License-Identifier: GPL-3.0-or-later

// "Delete a move?" answered for the Pokemon that asks, over a faked memory (no ROM): node --test harness/lib/walk-team.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { learnKey, giveUpSlot, menuAsk } from './walk-team.mjs';
import { KEY } from './emu.mjs';
import { sym, K } from './addr.mjs';
import { PLAYER_PARTY, PLAYER_PARTY_COUNT } from './game.mjs';

const chars = (s) => Buffer.from([...s, '\0'].map((c) => (c === '\0' ? 0xff : 0xbb + c.charCodeAt(0) - 65)));
// id -> [power, type]: Tackle, Rock Smash, Surf, Water Gun, Earthquake, Slam, Leaf Blade, Quick Attack
const MOVES = { 33: [35, 0], 249: [20, 1], 57: [95, 11], 55: [40, 11], 89: [100, 4], 21: [80, 0], 348: [70, 12], 98: [40, 0] };

// a game whose party is the host's Pokemon first and the asking one in slot 3, as the guest of a shared battle holds it
function fake({ count = 3, getter = 3 } = {}) {
  const mem = new Map(), STRUCT = PLAYER_PARTY + 0x4000; // (anywhere clear of the rest)
  const put = (at, b) => b.forEach((v, i) => mem.set(at + i, v));
  const num = (at, v, n) => { const b = Buffer.alloc(n); b.writeUIntLE(v, 0, n); put(at, b); };
  const read = (at, n) => Buffer.from(Uint8Array.from({ length: n }, (_, i) => mem.get(at + i) ?? 0));
  const mon = (slot, name, moves) => {
    const at = PLAYER_PARTY + 100 * slot; // personality 0 = the substructs in the order G A E M, key 0
    put(at + 8, chars(name));
    moves.forEach((id, i) => num(at + 32 + 12 + 2 * i, id, 2));
  };
  mon(0, 'SCEPTILE', [21, 249, 348, 98]);
  mon(3, 'SWAMPERT', [33, 249, 57, 55]);
  num(PLAYER_PARTY_COUNT, count, 1);
  num(sym('gMoveToLearn'), 89, 2);
  num(sym('gBattleStruct'), STRUCT, 4);
  num(STRUCT + (K.BS_EXP_GETTER_MON ?? 0x10), getter, 1);
  const table = sym('gBattleMoves');
  for (const [id, [power, type]] of Object.entries(MOVES)) put(table + 12 * id, Buffer.from([0, power, type, 100]));
  return { name: 'B', rr: async (at, n) => read(at, n), r8: async (at) => read(at, 1)[0], r16: async (at) => read(at, 2).readUInt16LE(0), r32: async (at) => read(at, 4).readUInt32LE(0) };
}
const ASK = 'Delete a move to make room for EARTHQUAKE';

test('the moves read are those of the Pokemon the message names, not the first of the party', async () => {
  const me = {}, e = fake({ getter: 0 });
  assert.equal(await learnKey(e, false, me, 'SWAMPERT is trying to learn EARTHQUAKE.'), null);
  assert.equal(await learnKey(e, false, me, ASK), KEY.A);
  assert.equal(me.forget.slot, 0); // Tackle: Rock Smash and Surf are HMs, Water Gun hits harder
});

test('with no name read, the one the game gives experience to, past the guest party count', async () => {
  const me = {};
  assert.equal(await learnKey(fake(), false, me, ASK), KEY.A);
  assert.equal(me.forget.slot, 0);
});

test('a move turned down stays turned down while the question stands', async () => {
  const me = {}, t = fake(), ASK_TACKLE = 'Delete a move to make room for TACKLE';
  const tackle = async (at) => (at === sym('gMoveToLearn') ? 33 : t.r16(at)); // Tackle, which it knows already
  assert.equal(await learnKey({ ...t, r16: tackle }, false, me, ASK_TACKLE), KEY.B);
  assert.equal(await learnKey({ ...t, r16: tackle }, false, me, ASK_TACKLE), KEY.B);
  assert.equal(me.forget, undefined);
});

test('a list that stays open goes one row further down and A again', async () => {
  const me = {}, e = fake();
  assert.equal(await learnKey(e, false, me, ASK), KEY.A); // the battle's screen reads as 0: not BattleMainCB2
  const keys = [];
  for (let i = 0; i < 40; i++) keys.push(await learnKey(e, false, me, ASK));
  const pressed = keys.filter((k) => k !== 0);
  assert.equal(pressed[0], KEY.A); // slot 0: no DOWN on the way in
  assert.deepEqual([...new Set(pressed.slice(0, pressed.indexOf(KEY.DOWN)))], [KEY.A]);
  assert.equal(pressed[pressed.indexOf(KEY.DOWN) + 1], KEY.A);
});

test('a machine from the bag never goes over an HM move, which the game does not delete', () => {
  const t = { 70: [80, 0], 55: [40, 11], 44: [60, 17], 352: [60, 11], 39: [0, 0] }, keep = [70, 55, 44, 352];
  assert.equal(giveUpSlot(t, [70, 44, 55, 352], keep), 2); // every one is fought with: the weakest that is no HM
  assert.equal(giveUpSlot(t, [70, 44, 39, 352], keep), 2); // one is not fought with
  assert.equal(giveUpSlot(null, [70, 44, 55, 352], keep), 1); // no table read: still no HM
});

test("the party menu's question after a Rare Candy is the battles' question", () => {
  const said = menuAsk('BLASTOISE wants to learn the move HYDRO PUMP. However, BLASTOISE already knows four moves. Should a move be deleted and replaced with HYDRO PUMP?');
  assert.match(said, /^BLASTOISE is trying to learn/);
  assert.match(said, /make +room/);
  assert.equal(menuAsk('BLASTOISE was elevated to Lv. 72.'), 'BLASTOISE was elevated to Lv. 72.');
});

test('the move that makes its user stronger is learned over the one it does not keep, though no table gives it a power', async () => {
  const e = fake(), r16 = e.r16;
  e.r16 = async (x) => (x === sym('gMoveToLearn') ? 452 : r16(x));
  const me = { learner: { slot: 3, types: [0, 0], raise: { move: 452, keep: [33] } } };
  // (it knows 33, 249, 57 and 55: 33 is kept, 249 and 57 are hidden moves)
  assert.equal(await learnKey(e, true, me, ASK), KEY.A);
  assert.equal(me.forget.slot, 3);
  assert.equal(await learnKey(e, true, { learner: { slot: 3, types: [0, 0] } }, ASK), KEY.B);
});
