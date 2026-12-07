// SPDX-License-Identifier: GPL-3.0-or-later

// Fast unit test of the credits chain's pure parts: no emulator, no ROM.
import assert from 'node:assert/strict';
import { Bot } from './lib/bot.mjs';
import { KEY } from './lib/emu.mjs';
import { StuckDetector, CHAIN_RR41, CHAIN_BPEE, CHAIN_BPRE, CHAIN_BPGE, flagId, verdict, summaryMarkdown, startStateFor, clearedBy } from './lib/chain.mjs';

const sd = new StuckDetector(600);
assert.equal(sd.tick('a', 100), null);
assert.equal(sd.tick('a', 400), null); // 400 frames still
assert.ok(sd.tick('a', 200), 'stuck after 600 frames without a change');
assert.equal(sd.tick('b', 100), null, 'a change resets the clock');
assert.equal(sd.tick('b', 590, true), null, 'a known long scene resets it too');

assert.equal(new Set(CHAIN_RR41.map((c) => c.id)).size, CHAIN_RR41.length, 'unique ids');
assert.equal(CHAIN_RR41.filter((c) => c.end).length, 1);
assert.ok(CHAIN_RR41.at(-1).end, 'the last stretch is the end');
assert.equal(CHAIN_RR41.filter((c) => c.badge).length, 8, 'eight badges');

// the other three games' chains
for (const [name, ch] of [['bpee', CHAIN_BPEE], ['bpre', CHAIN_BPRE], ['bpge', CHAIN_BPGE]]) {
  assert.equal(new Set(ch.map((c) => c.id)).size, ch.length, `${name}: unique ids`);
  assert.equal(ch.filter((c) => c.end).length, 1, `${name}: one end`);
  assert.ok(ch.at(-1).end, `${name}: the last stretch is the end`);
  assert.equal(ch.filter((c) => c.badge).length, 8, `${name}: eight badges`);
  assert.equal(ch.findIndex((c) => c.id === 'victory-road'), 8, `${name}: the Victory Road gate follows the eight gyms`);
}
const flagsOf = (dir) => ({ rec: { dir } });
assert.equal(flagId(flagsOf(null), 'FLAG_BADGE01_GET'), 0x867, 'Emerald badge 1');
assert.equal(flagId(flagsOf(null), 'FLAG_SYS_GAME_CLEAR'), 0x864, 'Emerald game clear');
assert.equal(flagId(flagsOf('bpre'), 'FLAG_BADGE08_GET'), 0x827, 'FireRed badge 8');
assert.equal(flagId(flagsOf('bpge'), 'FLAG_SYS_GAME_CLEAR'), 0x82C, 'LeafGreen game clear');
assert.equal(flagId(flagsOf('bpre'), 0x820), 0x820, 'a numeric id passes through');
assert.throws(() => flagId(flagsOf('bpre'), 'FLAG_NOPE'), /not in/);

const g = (id, extra = {}) => ({ id, title: id, status: 'green', secs: 61, ...extra });
assert.match(verdict([g('a'), g('b', { end: true })]), /^GREEN/);
assert.match(verdict([g('a'), g('b', { status: 'red', where: 'map 1.2' })]), /^RED: 1\/2.*first red: b \(map 1.2\)/);
assert.match(verdict([g('a')]), /^INCOMPLETE/);
const md = summaryMarkdown([g('a'), g('b', { status: 'red', code: 'STUCK', where: 'x|y' })], { game: 'rr41', date: '2000-01-01' });
assert.match(md, /^# Credits chain rr41 2000-01-01\n\n\*\*RED/);
assert.match(md, /\| 1m01s \|/);
assert.ok(md.includes('STUCK x/y |'), 'a pipe in a cell is escaped');
assert.equal(startStateFor([g('a', { state: 'A.ss' }), g('b', { status: 'red' }), g('c')], 2), 'A.ss');
assert.equal(startStateFor([], 0), null);
// the end reached by the stretch before (the flag went up there), never by a stale state
const st = { A: 'A.ss', B: 'B.ss' };
assert.equal(clearedBy([g('drake', { state: st, clear: [0, 0] }), g('champion', { state: st, clear: [1, 1] })], 2), 'champion');
assert.equal(clearedBy([g('drake', { state: st, clear: [1, 1] }), g('champion', { state: st, clear: [1, 1] })], 2), null, 'set before: stale');
assert.equal(clearedBy([g('drake', { state: st }), g('champion', { state: st, clear: [1, 1] })], 2), null, 'unknown before: play the row');
assert.equal(clearedBy([g('drake', { state: st, clear: [0, 0] }), g('champion', { state: st, clear: [1, 0] })], 2), null, 'one game only');
assert.equal(clearedBy([g('drake', { state: st, clear: [0, 0] }), g('champion', { status: 'red', clear: [1, 1] })], 2), null);

// a move the battle refuses (Torment) brings the move list back with no action menu; the cursor leaves that move
{
  const bot = new Bot(null);
  const list = (cursor) => ({ bat: 'x', bmenu: { kind: 'move', cursor } }), text = { bat: 'x', bmenu: null };
  assert.equal(bot.moveKey({ bat: 'x', bmenu: { kind: 'action' } }), null);
  assert.equal(bot.moveKey(list(0)), null, 'the first list of a turn: the generic A picks');
  assert.equal(bot.moveKey(text), null, 'the refusal text');
  assert.equal(bot.moveKey(list(0)), KEY.RIGHT, 'back in the list on the same move: the cursor leaves it');
  assert.equal(bot.moveKey(list(0)), KEY.DOWN, 'an empty slot did not take the cursor: the next arrow');
  assert.equal(bot.moveKey(list(1)), null, 'the cursor moved: A picks the other move');
  assert.equal(bot.moveKey({ bat: 'x', bmenu: { kind: 'action' } }), null, 'a new turn');
  assert.equal(bot.moveKey(list(1)), null, 'a new turn starts from a first list');
}
console.log('test-chain: ok');
