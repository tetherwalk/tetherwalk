// SPDX-License-Identifier: GPL-3.0-or-later
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { hit, plan, next, battle, turn, choose, alone, together, relief, copied, hiddenType } from './walk-plan.mjs';

const NORMAL = 0, FIRE = 10, WATER = 11, GRASS = 12, DARK = 17, FAIRY = 23, STEEL = 8;
const m = (power, type, more = {}) => ({ power, type, acc: 100, prio: 0, target: 0, effect: 0, special: true, status: false, ...more });
const moves = { 1: m(80, WATER), 2: m(80, FIRE), 3: m(80, GRASS), 4: m(60, WATER, { target: 8 }), 5: m(80, WATER, { target: 32 }), 6: m(80, DARK), 7: m(90, FAIRY, { target: 8 }), 8: m(40, NORMAL, { prio: 1 }), 532: m(1, STEEL, { special: false }) };
const mon = (types, ids, more = {}) => ({ species: 1, level: 50, hp: 150, maxHp: 150, atk: 100, def: 100, spa: 100, spd: 100, spe: 100, types, ability: 0, weight: 500, moves: ids, ...more });

test('the two leave nothing standing that they can knock out between them, whoever goes first', () => {
  const ours = [mon([WATER, WATER], [1, 6], { spe: 120 }), mon([WATER, WATER], [1, 6], { spe: 110 })], foes = [mon([FIRE, FIRE], [2], { hp: 40 }), mon([FIRE, FIRE], [2], { hp: 40 })];
  const [, left] = turn(ours, foes, plan(ours, foes, moves).acts, [null, null], moves);
  assert.deepEqual(left.map((f) => f.hp), [0, 0]);
});
test('a move on everybody spares the partner it would knock out', () => {
  const ours = [mon([WATER, WATER], [5, 4], { spe: 120 }), mon([FIRE, FIRE], [2], { hp: 60 })];
  assert.equal(plan(ours, [mon([FIRE, FIRE], [2]), mon([FIRE, FIRE], [2])], moves).acts[0].id, 4);
});
test('Heavy Slam goes by the weights, and nothing that goes first reaches the ground of Psychic Terrain', () => {
  const heavy = mon([STEEL, STEEL], [532], { weight: 2500 });
  assert.ok(hit(532, moves[532], heavy, mon([FAIRY, FAIRY], [], { weight: 50 })) > 2 * hit(532, moves[532], heavy, mon([FAIRY, FAIRY], [], { weight: 1500 })));
  assert.equal(hit(8, moves[8], heavy, mon([FIRE, FIRE], []), { psychic: true }), 0);
});
test('no Ground move reaches one that holds an Air Balloon', () => {
  const quake = { 9: m(100, 4, { special: false }) }, own = mon([STEEL, STEEL], [9]), foe = mon([FIRE, FIRE], []);
  assert.ok(hit(9, quake[9], own, foe) > 0);
  assert.equal(hit(9, quake[9], own, { ...foe, item: 703 }), 0);
});
test('the one sent out does much and takes little', () => {
  const foes = [mon([FAIRY, FAIRY], [7])];
  assert.equal(next([mon([DARK, DARK], [6], { species: 2 }), mon([STEEL, STEEL], [532], { species: 3, weight: 2500 })], foes, moves).species, 3);
  assert.equal(next([], foes, moves), null);
});
test('a battle on paper is won by the better side', () => {
  const water = () => mon([WATER, WATER], [1]), fire = () => mon([FIRE, FIRE], [2]);
  assert.ok(battle([[water()], [water()]], [fire(), fire(), fire()], moves) > 0);
  assert.ok(battle([[fire()], [fire()]], [water(), water(), water()], moves) < 0);
});
test('the threes leave out the one that is of no use', () => {
  const water = (n) => mon([WATER, WATER], [1], { species: n }), idle = (n) => mon([GRASS, GRASS], [], { species: n }), fire = () => mon([FIRE, FIRE], [2]);
  const best = choose([idle(1), water(2), water(3), water(4)], [water(5), water(6), idle(7), water(8)], [fire(), fire(), fire(), fire()], moves);
  assert.ok(best.value > 0 && best.a[0].species !== 1 && best.b[0].species !== 7);
});
test('nobody aims at a foe it cannot touch, counting on the partner to fell it first', () => {
  const ghost = mon([7, 7], [6], { hp: 40 }), ours = [mon([STEEL, STEEL], [9], { spe: 60 }), mon([DARK, DARK], [6], { spe: 90 })];
  assert.equal(plan(ours, [ghost, mon([NORMAL, NORMAL], [8])], { ...moves, 9: m(70, 1) }).acts[0].target, 1);
});
test('a foe alone is a battle too', () => {
  const team = [1, 2, 3].map((n) => mon([WATER, WATER], [1], { species: n }));
  assert.ok(choose(team, team, [mon([FIRE, FIRE], [2])], moves).value > 0);
});
test('an attack that costs half of one\'s own HP gives way to one that does as much for nothing', () => {
  const table = { ...moves, 757: m(80, GRASS) }, foe = () => mon([WATER, WATER], [2], { hp: 400, maxHp: 400 });
  assert.equal(plan([mon([GRASS, GRASS], [757, 3])], [foe()], table).acts[0].id, 3);
  assert.equal(turn([mon([GRASS, GRASS], [757])], [foe()], [{ id: 757, target: 0 }], [null], table)[0][0].hp, 75);
});
test('alone: one that can do nothing leaves, a good one stays and attacks, and one asleep is woken', () => {
  const foe = mon([FIRE, FIRE], [2]), weak = mon([NORMAL, NORMAL], []), good = mon([WATER, WATER], [1]);
  assert.equal(alone(weak, [good], foe, [], moves).who, good);
  assert.equal(alone(good, [weak], foe, [], moves).id, 1);
  assert.equal(alone({ ...good, sleep: 3 }, [weak], foe, [], moves, {}, { cure: 1 }).kind, 'cure');
});
test('together: a pair that wins attacks, and one with nothing to do brings back the fallen one that decides it', () => {
  const foe = (o) => mon([FIRE, FIRE], [2], o), weak = () => mon([NORMAL, NORMAL], [], { hp: 400, maxHp: 400 }), good = (o) => mon([WATER, WATER], [1], o);
  assert.deepEqual(together([good(), good()], [[], []], [foe(), foe()], [], moves).acts, [null, null]);
  const down = good({ hp: 0 }), said = together([weak(), weak()], [[down], []], [foe(), foe()], [], moves, {}, [{ revive: 1 }, {}]);
  assert.deepEqual([said.acts[0].kind, said.acts[0].who === down, said.acts[1]], ['revive', true, null]);
});
test('a foe that explodes: the pair told of it steps back together, and one that is not attacks', () => {
  const table = { ...moves, 9: m(0, NORMAL, { effect: 7, blast: 300, target: 32 }) };
  const bomb = () => mon([NORMAL, NORMAL], [9], { hp: 300, maxHp: 300, spe: 200 }), last = () => mon([FIRE, FIRE], [2], { hp: 200, maxHp: 200, def: 60, spd: 60 });
  const good = () => mon([WATER, WATER], [1], { hp: 120, maxHp: 120 }), weak = () => mon([NORMAL, NORMAL], [], { hp: 10, maxHp: 10 });
  const said = (field) => together([good(), good()], [[weak()], [weak()]], [bomb(), last()], [last()], table, field).acts.map((x) => x?.kind ?? null);
  assert.deepEqual(said({ blast: true }), ['switch', 'switch']);
  assert.deepEqual(said({}), [null, null]);
});
test('what the table leaves out counts only where the battle asks for it', () => {
  const axel = m(20, NORMAL, { effect: 104 }), grass = m(50, 12), me = mon([FIRE, FIRE], []), foe = mon([FIRE, FIRE], []);
  assert.ok(Math.abs(hit(30, axel, me, foe, { full: true }) / hit(30, axel, me, foe, {}) - 6) < 1e-9);
  assert.ok(Math.abs(hit(765, grass, me, foe, { full: true }) / hit(765, grass, me, foe, {}) - 1.5) < 1e-9);
  assert.ok(Math.abs(hit(31, grass, me, foe, { full: true, grassy: true }) / hit(31, grass, me, foe, { grassy: true }) - 1.3) < 1e-9);
});
test('First Impression is an attack of the first turn out only', () => {
  const table = { ...moves, 9: m(100, WATER, { effect: 158, prio: 2 }) }, foe = mon([FIRE, FIRE], [2], { hp: 400, maxHp: 400 });
  assert.equal(plan([mon([WATER, WATER], [1, 9], { turns: 0 })], [foe], table).acts[0].id, 9);
  assert.equal(plan([mon([WATER, WATER], [1, 9], { turns: 1 })], [foe], table).acts[0].id, 1);
});
test('Close Combat leaves its user easier to hurt, a drain gives HP back, and a Focus Sash holds a whole one at 1', () => {
  const table = { ...moves, 9: m(80, WATER, { effect: 182 }), 10: m(80, WATER, { effect: 3 }) }, foe = () => mon([FIRE, FIRE], [], { item: 683, hp: 20, maxHp: 20 });
  const [[after], [left]] = turn([mon([WATER, WATER], [9])], [foe()], [{ id: 9, target: 0 }], [null], table);
  assert.deepEqual([after.def, after.spd, left.hp], [70, 70, 1]);
  assert.ok(turn([mon([WATER, WATER], [10], { hp: 50 })], [foe()], [{ id: 10, target: 0 }], [null], table)[0][0].hp > 50);
});
test('an attack on everybody hurts ours, not the leader\'s other one, and thinking of it hurts nobody', () => {
  const table = { ...moves, 11: m(100, NORMAL, { target: 32 }) }, side = () => [mon([NORMAL, NORMAL], [11]), mon([NORMAL, NORMAL], [])], act = { id: 11, target: null };
  const [ours] = turn(side(), side(), [act, null], [null, null], table), [, theirs] = turn(side(), side(), [null, null], [act, null], table);
  assert.ok(ours[1].hp < 150 && theirs[1].hp === 150);
  const [a, b] = [side(), side()];
  plan(a, b, table);
  assert.deepEqual([...a, ...b].map((p) => p.hp), [150, 150, 150, 150]);
});
test('of two attacks that come to the same the harder one is used, and a Life Orb is paid for', () => {
  const foe = () => mon([FIRE, FIRE], [12], { spe: 200 }), table = { ...moves, 12: m(900, NORMAL), 13: m(20, WATER), 14: m(60, WATER) };
  assert.equal(plan([mon([WATER, WATER], [13, 14], { hp: 1 })], [foe()], table).acts[0].id, 14);
  assert.equal(turn([mon([WATER, WATER], [1], { item: 678 })], [mon([FIRE, FIRE], [], { hp: 900, maxHp: 900 })], [{ id: 1, target: 0 }], [null], table)[0][0].hp, 135);
});
test('rain makes Water harder, Fire weaker, and a swimmer the first to move', () => {
  const me = mon([NORMAL, NORMAL], [1, 2]), foe = mon([NORMAL, NORMAL], [1]), of = (id, field) => hit(id, moves[id], me, foe, field);
  assert.ok(Math.abs(of(1, { rain: true }) / of(1) - 1.5) < 0.01 && Math.abs(of(2, { rain: true }) / of(2) - 0.5) < 0.01);
  assert.ok(Math.abs(of(2, { sun: true }) / of(2) - 1.5) < 0.01 && Math.abs(of(1, { sun: true }) / of(1) - 0.5) < 0.01);
  const first = (field) => turn([mon([NORMAL, NORMAL], [1], { hp: 1 })], [mon([NORMAL, NORMAL], [1], { hp: 1, spe: 60, ability: 33 })], [{ id: 1, target: 0 }], [{ id: 1, target: 0 }], moves, field)[1][0].hp > 0;
  assert.equal(first({}), false);
  assert.equal(first({ rain: true }), true);
});
test('apart: a player whose own have all fainted gets none of the partner\'s', () => {
  const water = () => mon([WATER, WATER], [1]), fire = () => mon([FIRE, FIRE], [2]), sides = () => [[mon([GRASS, GRASS], [3], { hp: 1 })], [water(), water(), water()]];
  assert.ok(battle(sides(), [fire(), fire(), fire(), fire()], moves, { apart: true }) < battle(sides(), [fire(), fire(), fire(), fire()], moves));
});
test('pack: the two foes fell one of ours together, where each alone would hit another', () => {
  // the first foe does more to the Grass one, the second to the Water one: apart nobody falls, together one does, before it moves
  const ours = [mon([GRASS, GRASS], [3], { spe: 50 }), mon([WATER, WATER], [1], { spe: 50 })], foes = [mon([FIRE, FIRE], [2, 6]), mon([GRASS, GRASS], [3, 6])];
  const low = ours.map((p) => ({ ...p, hp: 130 }));
  assert.ok(plan(low, foes, moves, { pack: true }).value < plan(low, foes, moves).value);
  assert.equal(plan(ours, [foes[0]], moves, { pack: true }).value, plan(ours, [foes[0]], moves).value);
});
test('alone, a move that makes its user stronger is used first where it wins the rest, and not by one about to fall', () => {
  const list = { ...moves, 452: m(0, NORMAL, { status: true, power: 0 }) }, foe = () => mon([WATER, WATER], [8], { maxHp: 170, hp: 170, spa: 75 });
  const shell = mon([WATER, WATER], [6, 452], { spa: 150 }), up = turn([shell], [foe()], [{ id: 452, target: null }], [null], list)[0][0];
  assert.deepEqual([up.spa, up.spe, up.def / 100].map((x) => Math.round(x * 100) / 100), [300, 200, 0.67]);
  assert.equal(alone(shell, [], foe(), [foe(), foe()], list).id, 452);
  assert.equal(alone({ ...shell, hp: 15 }, [], foe(), [], list).id, 6);
});
test('full: Hadron Engine and its terrain, Dark Aura, Quark Drive, Hidden Power and Tough Claws count as the game counts them', () => {
  const list = { 237: m(60, NORMAL, { special: true }), 7: m(100, NORMAL, { special: false, touch: false }), 8: m(100, NORMAL, { special: false, touch: true }), 9: m(80, 13, { special: true }), 440: m(55, 2) };
  const of = (id, me, foe = {}, field = { full: true }) => hit(id, list[id], mon([NORMAL, NORMAL], [id], me), mon([NORMAL, NORMAL], [8], foe), field), near = (a, b) => assert.ok(Math.abs(a - b) < 0.1, `${a} for ${b}`);
  near(of(9, { ability: 153 }) / of(9, {}), (4 / 3) * 1.3);
  near(of(9, {}, { ability: 153 }) / of(9, {}), 1.3);
  assert.equal(of(9, { ability: 153 }, {}, {}), of(9, {}, {}, {}));
  near(of(237, { hidden: FIRE }) * 1.5 / of(237, {}), 1);
  near(of(7, { ability: 128 }) / of(7, {}), 1);
  near(of(8, { ability: 128 }) / of(8, {}), 1.3);
  near(of(440, { item: 0 }) / of(440, { item: 200 }), 2);
  assert.equal(hiddenType((31) | (30 << 5) | (31 << 10) | (30 << 15) | (30 << 20) | (31 << 25)), FIRE);
});
test('full: a Ditto fights as whoever stands before it, and the relief is the one that wins the rest', () => {
  const ditto = mon([NORMAL, NORMAL], [], { ability: 197, hp: 40, maxHp: 90, item: 695 }), me = mon([WATER, WATER], [1], { atk: 140 }), c = copied(ditto, me);
  assert.deepEqual([c.types, c.moves, c.atk, c.hp, c.item], [[WATER, WATER], [1], 140, 40, 695]);
  // the Fire one falls to what comes behind, the Water one beats both
  const fire = mon([FIRE, FIRE], [2]), water = mon([WATER, WATER], [1]), foes = [mon([GRASS, GRASS], [4], { hp: 60 }), mon([FIRE, FIRE], [2]), mon([FIRE, FIRE], [2])];
  assert.equal(relief([fire, water], foes[1], [foes[2]], moves, { full: true }), water);
  assert.equal(relief([], foes[0], [], moves), null);
});
test('alone, only one of the party Mega Evolves: the other that holds a stone is reckoned as it is once the first has attacked', () => {
  // the second in its new form would beat what comes behind; as it is it does not, whoever attacks first
  const grown = (more) => { const p = mon([WATER, WATER], [1], more); return { ...p, atk: 300, spa: 300, spe: 300, plain: p }; };
  const foes = () => [mon([FIRE, FIRE], [6], { hp: 1 }), mon([NORMAL, NORMAL], [6], { spa: 160, spe: 400 })], other = grown({ spa: 60 });
  const both = alone(grown({ hp: 1 }), [other], foes()[0], [foes()[1]], moves).value, none = alone(grown({ hp: 1 }), [{ ...other, plain: undefined }], foes()[0], [foes()[1]], moves).value;
  assert.ok(both < none, `${both} under ${none}`);
});
test('full: a Sucker Punch is reckoned with in a foe that is planned against, and never pressed', () => {
  const list = { ...moves, 458: { ...m(0, DARK, { special: false, prio: 1 }), sure: 70 } }, foe = mon([DARK, DARK], [458], { spe: 10 }), low = mon([NORMAL, NORMAL], [1], { hp: 20 });
  assert.equal(hit(458, list[458], foe, low, { full: true }), 0);
  assert.ok(hit(458, list[458], { ...foe, harder: 1 }, low, { full: true }) > 20);
  assert.equal(hit(458, list[458], { ...foe, harder: 1 }, low, {}), 0);
});
test('a slow foe with Trick Room moves last, turns the order round, and goes first from then on', () => {
  // (each side fells the other in two blows: whoever goes first wins, the two fast ones without it)
  const us = () => [[mon([NORMAL, NORMAL], [1], { spe: 90 })], [mon([NORMAL, NORMAL], [1], { spe: 90 })]], six = (more) => [0, 1].map(() => mon([NORMAL, NORMAL], [1, ...more], { spe: 10 }));
  const list = { ...moves, 632: { ...m(0, NORMAL), status: true } };
  const plain = battle(us(), six([]), list), room = battle(us(), six([632]), list);
  assert.ok(plain > 0, `${plain}`);
  assert.notEqual(room, plain);
});
