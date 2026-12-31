// SPDX-License-Identifier: GPL-3.0-or-later

// What two people who talk to each other do in a battle fought together: both moves and both targets are picked at once, by what
// the turn would leave standing, in the order the speeds give. No game's own data here: a move comes as { power, type, acc, prio,
// target, effect, special, status }, a Pokemon as { species, level, hp, maxHp, atk, def, spa, spd, spe, types, ability, moves,
// weight, grounded }. Used by the walk (harness/walkthrough.mjs) and offline, against a leader's team.
import { effect } from './walk-moves.mjs';

const BOTH = 8, ALL = 32; // a move's target byte: both foes; both foes and the partner
const FLYING = 2, FAIRY = 23, PSYCHIC = 14;
const FIRE = 10, WATER = 11, BLIZZARD = 59;
// what is held and counts, by Radical Red's numbers
// What the table's power leaves out, counted where the battle asks for it (`field.full`): the blows of an attack that strikes more
// than once, by its effect (two to five: three on average; Triple Axel's grow, its three are worth six) or its number; the ones that
// are always critical (Storm Throw, Frost Breath, Wicked Blow, Surging Strikes, Flower Trick); and Grassy Terrain (`field.grassy`),
// where Grass attacks do more and Grassy Glide goes first
const BLOWS = { 29: 3, 44: 2, 104: 6 }, TWICE = [41, 673], CRITS = [421, 407, 733, 734, 765], GRASS = 12, GLIDE = 719;
const times = (id, m, field) => (field.full ? (TWICE.includes(id) ? 2 : BLOWS[m.effect] ?? 1) * (CRITS.includes(id) ? 1.5 : 1) : 1);
const green = (me, field) => !!(field.full && field.grassy) && grounded(me);
const first = (me, id, moves, field) => (moves[id]?.prio ?? 0) + (id === GLIDE && green(me, field) ? 1 : 0);
const LIFE_ORB = 678, EVIOLITE = 700, CHOICE_BAND = 186, CHOICE_SCARF = 695, CHOICE_SPECS = 696, ASSAULT_VEST = 711;
const SWIFT_SWIM = 33, CHLOROPHYLL = 34, SLUSH_RUSH = 171, LEVITATE = 26, WATER_BUBBLE = 177, ADAPTABILITY = 88, TECHNICIAN = 82, SHEER_FORCE = 92, SHADOW_SHIELD = 81, PROTEAN = 156, PUNK_ROCK = 246;
const TURNS = { 135: 15, 136: FAIRY, 137: FLYING }; // Refrigerate, Pixilate, Aerilate: a Normal move of that type
const LOUD = [173, 253, 304, 362, 418, 473, 503, 538, 547, 563, 584, 612, 691, 702, 766]; // the attacks made of sound
const TOUGH_CLAWS = 128, HARD = { 37: 2, 215: 1.5, [TOUGH_CLAWS]: 1.3 }; // Huge Power, Gorilla Tactics, Tough Claws (not what does not touch: Earthquake)
const SIDE = [2, 4, 5, 6, 31, 68, 69, 70, 71, 72, 73, 76]; // the effects that come with a hit by chance: what Sheer Force trades for power
// Move effects of the CFRU: explosion, recoil and one-hit moves are left out of the table the walk reads (power 0)
const EXPANDING = 215;
// ... unless the battle is told of it (`field.blast`): then a foe that explodes is expected to, with the move's own power (`blast`)
const BLAST = 7, bursts = (m, field) => m.effect === BLAST && m.blast > 0 && !!field.blast;
// what an attack costs or gives the one that uses it: part of the damage taken back or healed, half of all its HP, a stage of its own
// stats gone at each use; and the attack that only works in the first turn out
const RECOIL = 48, FLARE = 4, VOLT = 6, HEAD_CHARGE = 69, HALF_OF_ALL = [757, 712, 661]; // (Chloroblast, Steel Beam, Mind Blown)
const LESS = [36, 66, 423, 545], MORE = [380, 667]; // a quarter: Take Down, Submission, Wild Charge, Head Charge; a half: Head Smash, Light of Ruin
const OBLIVION_WING = 540, DRAIN = 3, WEAKENS = 182, OVERHEATS = 204, FIRST_TURN = 158;
const COST = { 276: ['atk', 'def'], 379: ['spe'], 511: ['def'], 554: ['def', 'spd', 'spe'], 584: ['def'], 788: ['spa'] }; // of WEAKENS; the others: both defences
// the moves that make their user stronger, by the stages of each stat: worth a turn only to a player alone (`alone`), whose one Pokemon
// then meets all that is left
export const RAISES = { 452: { atk: 2, spa: 2, spe: 2, def: -1, spd: -1 }, 349: { atk: 1, spe: 1 }, 415: { spa: 1, spd: 1, spe: 1 }, 339: { atk: 1, def: 1 }, 347: { spa: 1, spd: 1 }, 14: { atk: 2 }, 97: { spe: 2 } };
// Hidden Power's type (from the six IVs of a party's place, HP Attack Defense Speed and the two Special: Fighting first, Dark last, no Normal nor '???')
export const hiddenType = (ivs) => { const n = Math.floor(([0, 5, 10, 15, 20, 25].reduce((x, at, i) => x + (((ivs >>> at) & 1) << i), 0) * 15) / 63) + 1; return n >= 9 ? n + 1 : n; };
const HADRON = 153, DARK_AURA = 132, QUARK = 195, ELECTRIC = 13, DARK = 17, HIDDEN_POWER = 237, ACROBATICS = 440;
// Ditto's Imposter: it comes in as whoever stands before it, with its own HP and item. The paper took it for one that does nothing
export const IMPOSTER = 197;
export const copied = (ditto, me) => ({ ...me, pid: ditto.pid, b: ditto.b, item: ditto.item, hp: ditto.hp, maxHp: ditto.maxHp, sleep: ditto.sleep, turns: ditto.turns ?? 0,
  atk: me.atk * (ditto.harder ?? 1), spa: me.spa * (ditto.harder ?? 1), fresh: undefined, place: undefined });
const peak = (p) => ['atk', 'def', 'spa', 'spd', 'spe'].reduce((x, k) => (p[k] > p[x] ? k : x));
const charged = (field, ...all) => (field.full && !field.electric && all.some((p) => p?.hp > 0 && p.ability === HADRON) ? { ...field, electric: true } : field);
const quark = (p, field, k) => field.electric && p.ability === QUARK && peak(p) === k;
const FOCUS_SASH = 683, LEFTOVERS = 200, STURDY = 5, AIR_BALLOON = 703, GROUND = 4, PSYCHIC_SEED = 721;
const HEAVY = [532, 544], LOW = [67, 377]; // Heavy Slam, Heat Crash (by the ratio of weights); Low Kick, Grass Knot (by the foe's)

export function powerOf(id, m, me, foe, field) {
  if (HEAVY.includes(id)) { const r = me.weight / (foe.weight || 1); return !me.weight || !foe.weight ? 40 : r >= 5 ? 120 : r >= 4 ? 100 : r >= 3 ? 80 : r >= 2 ? 60 : 40; }
  if (LOW.includes(id)) { const w = foe.weight || 250; return w >= 2000 ? 120 : w >= 1000 ? 100 : w >= 500 ? 80 : w >= 250 ? 60 : w >= 100 ? 40 : 20; }
  if (m.effect === EXPANDING && field.psychic && grounded(me)) return m.power * 1.5;
  if (bursts(m, field)) return m.blast;
  // (`sure`: Sucker Punch, no attack of ours, and a foe's all the same: it goes first and fells who is about to finish it)
  if (m.sure && me.harder && field.full) return m.sure;
  if (id === ACROBATICS && field.full && me.item === 0) return 2 * m.power;
  return m.power;
}
const grounded = (p) => !p.types.includes(FLYING) && p.ability !== LEVITATE;
export const hitsBoth = (id, m, me, field) => m.target === BOTH || m.target === ALL ? !(m.effect === EXPANDING && !(field.psychic && grounded(me))) : false;

// The HP one hit takes, on average (the roll and the accuracy counted in), `spread` when it goes to more than one
export function hit(id, m, me, foe, field = {}, spread = false) {
  if (!m || m.status) return 0;
  field = charged(field, me, foe);
  const power = powerOf(id, m, me, foe, field);
  if (!power) return 0;
  // no move that goes first reaches one standing on Psychic Terrain
  if (m.prio > 0 && field.psychic && grounded(foe)) return 0;
  if (m.type === GROUND && foe.item === AIR_BALLOON) return 0; // (it bursts at the first hit, and the item is gone then)
  const pixie = m.type === 0 && !!TURNS[me.ability], type = pixie ? TURNS[me.ability] : id === HIDDEN_POWER && field.full ? me.hidden ?? m.type : m.type;
  const strong = (m.special || (me.ability === TOUGH_CLAWS && m.touch === false) ? 1 : HARD[me.ability] ?? 1) * (me.ability === TECHNICIAN && power <= 60 ? 1.5 : 1)
    * (me.ability === SHEER_FORCE && SIDE.includes(m.effect) ? 1.3 : 1) * (me.ability === WATER_BUBBLE && type === WATER ? 2 : 1)
    * (foe.ability === WATER_BUBBLE && type === FIRE ? 0.5 : 1) * (me.ability === PUNK_ROCK && LOUD.includes(id) ? 1.3 : 1) * (foe.ability === PUNK_ROCK && LOUD.includes(id) ? 0.5 : 1) * (foe.ability === SHADOW_SHIELD && foe.hp === foe.maxHp ? 0.5 : 1);
  const drought = (field.sun || field.rain) && (type === FIRE || type === WATER) ? ((type === FIRE) === !!field.sun ? 1.5 : 0.5) : 1;
  const held = (me.item === LIFE_ORB ? 1.3 : me.item === (m.special ? CHOICE_SPECS : CHOICE_BAND) ? 1.5 : 1)
    / (foe.item === EVIOLITE || (m.special && foe.item === ASSAULT_VEST) ? 1.5 : 1);
  const n = effect(type, foe) * drought * held * strong * (me.types.includes(type) || me.ability === PROTEAN ? (me.ability === ADAPTABILITY ? 2 : 1.5) : 1) * (pixie ? 1.2 : 1) * (spread && !bursts(m, field) ? 0.75 : 1)
    * ((type === PSYCHIC && field.psychic && grounded(me)) || (type === GRASS && green(me, field)) ? 1.3 : 1) * times(id, m, field)
    * (type === ELECTRIC && field.electric && grounded(me) ? 1.3 : 1) * (field.full && type === DARK && (me.ability === DARK_AURA || foe.ability === DARK_AURA) ? 4 / 3 : 1)
    * (m.special && field.full && me.ability === HADRON ? 4 / 3 : 1) * (quark(me, field, m.special ? 'spa' : 'atk') ? 1.3 : 1);
  if (!n) return 0;
  const ratio = m.special ? me.spa / (foe.spd || 1) : me.atk / (foe.def || 1);
  return ((((2 * me.level) / 5 + 2) * power * ratio) / 50 + 2) * n * 0.925 * ((id === BLIZZARD && field.hail ? 100 : m.acc || 100) / 100);
}

// What one that is out can do: { id, target } with target an index among the other side's, or null for a move on both
export function options(me, foes, moves, field) {
  const list = [];
  for (const id of me.moves) {
    const m = moves[id];
    if (!m || m.status || !(m.power > 0 || bursts(m, field) || (m.sure && me.harder && field.full)) || (m.effect === FIRST_TURN && me.turns > 0)) continue;
    if (hitsBoth(id, m, me, field)) list.push({ id, target: null });
    else foes.forEach((f, i) => { if (f.hp > 0) list.push({ id, target: i }); });
  }
  return list.length ? list : [{ id: 0, target: null }];
}

// The HP `foe` loses to a blow of `n`: one with a Focus Sash, or Sturdy, keeps 1 when it was whole
function wound(foe, n) {
  const was = foe.hp, keeps = foe.hp === foe.maxHp && (foe.item === FOCUS_SASH || foe.ability === STURDY) ? 1 : 0;
  foe.hp = Math.max(keeps, foe.hp - n);
  return was - foe.hp;
}
// What the attack leaves on the one that used it, `done` being the HP it took
function price(id, m, me, done) {
  if (m.effect === BLAST) me.hp = 0;
  else if (HALF_OF_ALL.includes(id)) me.hp = Math.max(0, me.hp - me.maxHp / 2);
  else if ([RECOIL, FLARE, VOLT, HEAD_CHARGE].includes(m.effect)) me.hp = Math.max(0, me.hp - done / (LESS.includes(id) ? 4 : MORE.includes(id) ? 2 : 3));
  else if (m.effect === DRAIN) me.hp = Math.min(me.maxHp, me.hp + done * (id === OBLIVION_WING ? 0.75 : 0.5));
  else if (m.effect === WEAKENS && done) for (const k of COST[id] ?? ['def', 'spd']) me[k] *= 0.7;
  else if (m.effect === OVERHEATS && done) me.spa *= 0.5;
  if (me.item === LIFE_ORB && done && !(me.ability === SHEER_FORCE && SIDE.includes(m.effect))) me.hp = Math.max(0, me.hp - me.maxHp / 10);
}

// One attack carried out on copies of both sides
function strike(me, act, foes, mates, moves, field) {
  const m = moves[act.id];
  if (!m) return;
  // (`ups`: the stages it has already; without them, none)
  if (RAISES[act.id]) {
    const at = (n) => (2 + Math.max(0, n)) / (2 - Math.min(0, n));
    me.ups = { ...me.ups };
    for (const [k, n] of Object.entries(RAISES[act.id])) { const was = me.ups[k] ?? 0, is = Math.max(-6, Math.min(6, was + n)); me[k] *= at(is) / at(was); me.ups[k] = is; }
    return;
  }
  const up = foes.filter((f) => f.hp > 0);
  if (act.target === null) {
    const near = m.target === ALL ? mates.filter((x) => x !== me && x.hp > 0) : [], n = up.length + near.length;
    let done = 0;
    for (const f of [...up, ...near]) done += wound(f, hit(act.id, m, me, f, field, n > 1));
    price(act.id, m, me, done);
    return;
  }
  // the other one, when the foe meant is down by then. That counts for less: a partner's blow that falls short of it leaves this
  // one going at a foe it may not even touch (two Hariyama on a Froslass, for a whole battle)
  const meant = foes[act.target]?.hp > 0, at = meant ? foes[act.target] : up[0];
  if (at) price(act.id, m, me, wound(at, hit(act.id, m, me, at, field) * (meant ? 1 : 0.5)));
}

// (Swift Swim in the rain, Chlorophyll in the sun and Slush Rush in the hail go twice as fast)
const pace = (p, field) => p.spe * (p.item === CHOICE_SCARF ? 1.5 : 1) * (quark(p, field, 'spe') ? 1.5 : 1) * ((p.ability === SWIFT_SWIM && field.rain) || (p.ability === CHLOROPHYLL && field.sun) || (p.ability === SLUSH_RUSH && field.hail) ? 2 : 1), speed = (p, field) => (field.room ? -pace(p, field) : pace(p, field));

// (a leader's attack on everybody leaves the leader's other one alone, as twelve of a Swellow's and a Heliolisk's Boomburst did;
// ours takes from the partner. On paper six foes that felled each other lost to anybody)
// One turn: `ours` and `theirs` each [{...}], the acts by index. Returns the two sides as they stand after it
export function turn(ours, theirs, acts, answers, moves, field = {}) {
  const a = ours.map((p) => ({ ...p })), b = theirs.map((p) => ({ ...p }));
  field = charged(field, ...a, ...b);
  const order = [...a.map((p, i) => ({ p, act: acts[i], foes: b, mates: a })), ...b.map((p, i) => ({ p, act: answers[i], foes: a, mates: [] }))]
    .filter((x) => x.p.hp > 0 && x.act)
    .sort((x, y) => first(y.p, y.act.id, moves, field) - first(x.p, x.act.id, moves, field) || speed(y.p, field) - speed(x.p, field));
  for (const x of order) if (x.p.hp > 0) { if (x.p.sleep > 0) x.p.sleep--; else strike(x.p, x.act, x.foes, x.mates, moves, field); } // (`sleep`: the turns left)
  for (const p of [...a, ...b]) if (p.hp > 0) { p.turns = (p.turns ?? 0) + 1; if (p.item === LEFTOVERS) p.hp = Math.min(p.maxHp, p.hp + p.maxHp / 16); }
  return [a, b];
}

const alive = (p) => (p.hp > 0 ? 0.6 + 0.4 * (p.hp / p.maxHp) : 0);
const worth = (side) => side.reduce((n, p) => n + alive(p), 0);

// The attack a foe is expected to make: the one that leaves our side worst off
export function answer(me, foes, moves, field) {
  let best = null, least = Infinity;
  for (const act of options(me, foes, moves, field)) {
    const after = foes.map((f) => ({ ...f }));
    strike({ ...me }, act, after, [], moves, field);
    const n = worth(after);
    if (n < least) { least = n; best = act; }
  }
  return best;
}

// What the other side does in a turn: each its own best attack, or with `field.pack` the pair of blows that together leaves the turn
// best for them, ours expected to attack back. Giovanni's two went for the same one and felled it before it had moved: the paper,
// that let each choose alone, promised nearly twice the damage those turns did
function replies(theirs, ours, moves, field) {
  const single = (side, foes) => side.map((p) => (p.hp > 0 ? answer(p, foes, moves, field) : null));
  if (!field.pack || theirs.filter((p) => p.hp > 0).length < 2) return single(theirs, ours);
  const back = single(ours, theirs), lists = theirs.map((p) => options(p, ours, moves, field));
  let best = null, least = Infinity;
  for (const x of lists[0]) for (const y of lists[1]) {
    const [a, b] = turn(ours, theirs, back, [x, y], moves, field), n = worth(a) - worth(b);
    if (n < least) { least = n; best = [x, y]; }
  }
  return best;
}

// How it stands after a turn, `ahead` more of them played with everybody's best single attack: the foe that hits hardest is
// worth felling first, which the HP left after one turn does not show
function outlook(a, b, moves, field, ahead) {
  let value = worth(a) - worth(b);
  const act = (side, foes) => side.map((p) => (p.hp > 0 ? answer(p, foes, moves, field) : null));
  for (let i = 0; i < ahead; i++) {
    // (a side felled at once counts for every turn, or winning late would look better)
    if (a.some((p) => p.hp > 0) && b.some((p) => p.hp > 0)) [a, b] = turn(a, b, act(a, b), act(b, a), moves, field);
    value += worth(a) - worth(b);
  }
  return value;
}

// The best pair of acts for `ours` (one or two that are out) against `theirs`: { acts, value }
export function plan(ours, theirs, moves, field = {}, ahead = 2) {
  const answers = replies(theirs, ours, moves, field);
  const lists = ours.map((p) => (p.hp > 0 ? options(p, theirs, moves, field) : [null]));
  // how hard the acts would hit with nobody down before: what tells apart those that come to the same on paper (a Venusaur
  // expected to fall first went at everything with its first move, Cut)
  const force = ours.map((p, i) => new Map(lists[i].map((x) => [x, !x || !moves[x.id] ? 0
    : theirs.reduce((n, f, j) => (f.hp > 0 && (x.target === null || x.target === j) ? n + Math.min(1, hit(x.id, moves[x.id], p, f, field) / f.hp) : n), 0)])));
  let best = null;
  for (const x of lists[0]) for (const y of lists[1] ?? [null]) {
    const [a, b] = turn(ours, theirs, [x, y], answers, moves, field), value = outlook(a, b, moves, field, ahead);
    const hard = force[0].get(x) + (force[1]?.get(y) ?? 0);
    if (!best || value > best.value + 1e-9 || (value > best.value - 1e-9 && hard > best.hard + 1e-9)) best = { acts: [x, y], value, hard };
  }
  return best;
}

// Which of `bench` to send out against the foes standing: what it would do to them less what they would do to it
export function next(bench, foes, moves, field = {}) {
  let best = null, top = -Infinity;
  const up = foes.filter((f) => f.hp > 0);
  for (const p of bench.filter((x) => x.hp > 0)) {
    const give = Math.max(0, ...options(p, up, moves, field).flatMap(({ id }) => up.map((f) => Math.min(1, hit(id, moves[id], p, f, field) / f.hp))));
    const take = up.map((f) => Math.max(0, ...options(f, [p], moves, field).map(({ id }) => hit(id, moves[id], f, p, field) / p.hp)));
    const n = give - 0.7 * Math.min(1, take.reduce((s, x) => s + x, 0));
    if (n > top) { top = n; best = p; }
  }
  return best;
}

// Only one of a party Mega Evolves in a battle: once `me` attacks in its new form, the others that hold a stone stay as they are
const plainly = (p) => (p.plain ? { ...p, ...p.plain, hp: p.hp, sleep: p.sleep, turns: p.turns, place: p.place, plain: undefined } : p);

// A player alone against a trainer, from here to the end on paper: who is out and `bench` against the foe out and `rest` (those
// known of), each attacking its best and the next one out chosen by `next`. What is left on both sides, > 0 a win
function finish(me, bench, foe, rest, moves, field) {
  bench = [...bench]; rest = [...rest];
  for (let t = 0; t < 40; t++) {
    if (foe.hp <= 0) {
      if (!rest.length) break;
      const f = next(rest, [me.hp > 0 ? me : bench.find((p) => p.hp > 0) ?? me], moves, field) ?? rest[0];
      rest.splice(rest.indexOf(f), 1); foe = f;
    }
    if (me.hp <= 0) {
      const p = next(bench, [foe], moves, field);
      if (!p) break;
      bench.splice(bench.indexOf(p), 1); me = p;
    }
    if (field.full && foe.ability === IMPOSTER) foe = copied(foe, me);
    if (me.plain) { me = { ...me, plain: undefined }; bench = bench.map(plainly); }
    [[me], [foe]] = turn([me], [foe], plan([me], [foe], moves, field, 0).acts, [answer(foe, [me], moves, field)], moves, field);
  }
  return worth([me, ...bench]) - worth([foe, ...rest]);
}

// What that player does this turn: { kind: 'attack', id }, { kind: 'switch', who }, { kind: 'heal' }, { kind: 'cure' } or
// { kind: 'revive', who }. Each is played out to the end, with the foes hitting as computed and harder; whatever is no attack
// gives the foe a free blow, meant for the one that was out. `stock`: how many of each may be used, and the HP a heal gives back
export function alone(me, bench, foe, rest, moves, field = {}, stock = {}) {
  if (field.full && foe.ability === IMPOSTER) foe = copied(foe, me);
  const acts = options(me, [foe], moves, field).map(({ id }) => ({ kind: 'attack', id, cost: 0 }));
  // (a move that raises its own stats is one more attack of its list)
  for (const id of me.moves) if (RAISES[id] && moves[id]) acts.push({ kind: 'attack', id, cost: 0 });
  if (stock.switch !== false) for (const who of bench) if (who.hp > 0) acts.push({ kind: 'switch', who, cost: 0.1 });
  if (stock.heal && me.hp < 0.7 * me.maxHp) acts.push({ kind: 'heal', cost: 0.15 });
  if (stock.cure && me.sleep > 0) acts.push({ kind: 'cure', cost: 0.1 });
  if (stock.revive) for (const who of bench) if (who.hp <= 0) acts.push({ kind: 'revive', who, cost: 0.2 });
  let best = null;
  for (const act of acts) {
    let value = -act.cost;
    for (const k of [1, 1.25, 1.5]) {
      const hard = (f) => ({ ...f, atk: f.atk * k, spa: f.spa * k, harder: k }), it = hard(foe), blow = answer(it, [me], moves, field);
      let own = { ...me }, others = bench.map((p) => ({ ...p })), a, b;
      const at = act.who ? bench.indexOf(act.who) : -1;
      if (act.kind === 'attack' && own.plain) { own.plain = undefined; others = others.map(plainly); }
      if (act.kind === 'attack') [[a], [b]] = turn([own], [it], [{ id: act.id, target: RAISES[act.id] || hitsBoth(act.id, moves[act.id] ?? {}, me, field) ? null : 0 }], [blow], moves, field);
      else {
        // (stat changes stay behind with the one that leaves: `fresh` is it without them)
        if (act.kind === 'switch') { const inn = { ...others[at], turns: 0 }; others[at] = { ...own, ...own.fresh }; own = inn; }
        if (act.kind === 'heal') { own.hp = Math.min(own.maxHp, own.hp + stock.gives); }
        if (act.kind === 'cure') own.sleep = 0;
        if (act.kind === 'revive') others[at].hp = others[at].maxHp / 2;
        // (it Mega Evolves as it attacks, not before: the blow of this turn meets the plain form, a Venusaur without Thick Fat)
        const bare = plainly(own);
        [[a], [b]] = turn([bare], [it], [null], [blow], moves, field);
        if (bare !== own) a = { ...own, hp: a.hp, turns: a.turns };
      }
      value += finish(a, others, b, rest.map(hard), moves, field) / 3;
    }
    if (!best || value > best.value + 1e-9) best = { ...act, value };
  }
  return best;
}

// Alone, the one to send out when the last has fallen: each of `bench` played to the end as `alone` does, for a look at the first blow
// only (`next`) spends the one that beats what is still behind
export function relief(bench, foe, rest, moves, field = {}) {
  let best = null, top = -Infinity;
  for (const p of bench) {
    if (!(p.hp > 0)) continue;
    let value = 0;
    for (const k of [1, 1.25, 1.5]) {
      const hard = (f) => ({ ...f, atk: f.atk * k, spa: f.spa * k, harder: k });
      value += finish(p, bench.filter((x) => x !== p), hard(foe), rest.map(hard), moves, field);
    }
    if (value > top) { top = value; best = p; }
  }
  return best;
}

// A whole battle on paper: each player's three in order against the leader's six. What is left on both sides, > 0 a win
export function battle([first, second], six, moves, field = {}, ahead = 0, turns = 25) {
  const copy = (list) => list.map((p) => ({ ...p })), bench = [copy(first), copy(second)], rest = copy(six), out = bench.map((b) => b.shift());
  return play(out, bench, [rest.shift(), rest.shift()].filter(Boolean), rest, moves, field, ahead, turns); // (one alone, too)
}
const TRICK_ROOM = 632;
// The same from any point of it: the two out, what each keeps behind, the foes out and the others
function play(out, bench, foes, rest, moves, field, ahead = 0, turns = 25) {
  let room = field.room ? 3 : 0; // the turns left of it
  for (let t = 0; t < turns; t++) {
    field = { ...field, room: room > 0 };
    for (const i of [0, 1]) if (foes[i]?.hp <= 0 && rest.length) { const f = next(rest, out.some((x) => x.hp > 0) ? out : bench.flat(), moves, field) ?? rest[0]; rest.splice(rest.indexOf(f), 1); foes[i] = f; }
    // a player with none left sends out one of the partner's; `field.apart`: stays without, as the mod has it (the place is left empty)
    for (const i of [0, 1]) if (out[i].hp <= 0) {
      const from = field.apart || bench[i].some((p) => p.hp > 0) ? bench[i] : bench[1 - i], n = next(from, foes, moves, field);
      if (n) { from.splice(from.indexOf(n), 1); bench[i].push(out[i]); out[i] = n; }
    }
    if (!foes.some((f) => f.hp > 0)) return worth([...out, ...bench.flat()]);
    if (!out.some((x) => x.hp > 0)) return -worth([...foes, ...rest]);
    const p = plan(out, foes, moves, field, ahead), answers = replies(foes, out, moves, field);
    // a slow foe that knows Trick Room gives its first turn to it, last of all, and from then on the slow go first
    const by = room ? -1 : foes.findIndex((f) => f.hp > 0 && f.moves.includes(TRICK_ROOM) && out.some((x) => x.hp > 0 && pace(x, field) > pace(f, field)));
    if (by >= 0) answers[by] = null;
    const [a, b] = turn(out, foes, p.acts, answers, moves, field);
    room = by >= 0 && b[by].hp > 0 ? 4 : Math.max(0, room - 1);
    a.forEach((x, i) => { out[i] = x; }); b.forEach((x, i) => { foes[i] = x; });
  }
  return worth([...out, ...bench.flat()]) - worth([...foes, ...rest]);
}

// What the two do this turn, as `alone` for a pair: { value, acts, attack }: `acts` a place for each player, null for whoever attacks
// (by `plan`, `attack`), else what that one does ({ kind, who }, as above). One of them at a time does something else, but with a foe
// out that explodes, when both may step back together. `out` and `bench` a place for each, `stock` too
export function together(out, bench, foes, rest, moves, field = {}, stock = [{}, {}]) {
  const lead = plan(out, foes, moves, field).acts, list = [{ acts: [null, null], cost: 0 }], back = [[], []];
  for (const by of [0, 1]) {
    const me = out[by], has = stock[by], add = (act, cost) => list.push({ acts: by ? [null, act] : [act, null], cost });
    if (!(me.hp > 0)) continue;
    if (has.switch !== false) for (const who of bench[by]) if (who.hp > 0) { const act = { kind: 'switch', who }; back[by].push(act); add(act, 0.4); }
    if (has.heal && me.hp < 0.7 * me.maxHp) add({ kind: 'heal' }, 0);
    if (has.cure && me.sleep > 0) add({ kind: 'cure' }, 0.1);
    if (has.revive) for (const who of bench[by]) if (who.hp <= 0) add({ kind: 'revive', who }, 0);
  }
  if (foes.some((f) => f.hp > 0 && f.moves.some((id) => moves[id] && bursts(moves[id], field)))) for (const x of back[0]) for (const y of back[1]) list.push({ acts: [x, y], cost: 0.4 });
  let best = null;
  for (const { acts, cost } of list) {
    let value = -cost;
    for (const k of [1, 1.25, 1.5]) {
      const hard = (f) => ({ ...f, atk: f.atk * k, spa: f.spa * k }), them = foes.map(hard), blows = replies(them, out, moves, field);
      const us = out.map((p) => ({ ...p })), behind = bench.map((b) => b.map((p) => ({ ...p })));
      acts.forEach((act, by) => {
        if (!act) return;
        const at = act.who ? bench[by].indexOf(act.who) : -1;
        if (act.kind === 'switch') { const inn = { ...behind[by][at], turns: 0 }; behind[by][at] = { ...us[by], ...us[by].fresh }; us[by] = inn; }
        if (act.kind === 'heal') us[by].hp = Math.min(us[by].maxHp, us[by].hp + stock[by].gives);
        if (act.kind === 'cure') us[by].sleep = 0;
        if (act.kind === 'revive') behind[by][at].hp = behind[by][at].maxHp / 2;
      });
      const [a, b] = turn(us, them, lead.map((x, i) => (acts[i] ? null : x)), blows, moves, field);
      value += play(a, behind, b, rest.map(hard), moves, field) / 3;
    }
    if (!best || value > best.value + 1e-9) best = { acts, value, attack: lead };
  }
  return best;
}

// Every choice of three (which one leads counts, the order of the other two does not) of each player's party, best first
export function threes(party) {
  const list = [], n = party.length;
  for (let i = 0; i < n; i++) for (let j = 0; j < n; j++) for (let k = j + 1; k < n; k++) if (i !== j && i !== k) list.push([party[i], party[j], party[k]]);
  return n < 3 ? [party] : list;
}
// The best pair of threes against `six`: the value is the average over foes hitting as computed and up to 1.8 times as hard
const HARDER = [1, 1.25, 1.5, 1.8], FINALISTS = 40;
// (`lost`: how many times the choice on paper already lost to them; the paper thinks too little of them, so they hit harder; past
// the third it goes round again, or the foes would hit so hard that every choice loses alike)
export function choose(a, b, six, moves, field, lost = 0) {
  // (a Psychic Seed, used up as its holder comes in on that terrain, raises its Sp. Def by a stage)
  const foes = HARDER.map((h) => h * (1 + 0.3 * (lost % 4))).map((k) => six.map((p) => ({ ...p, atk: p.atk * k, spa: p.spa * k, spd: p.spd * (field?.psychic && p.item === PSYCHIC_SEED ? 1.5 : 1) })));
  const value = (x, y, ahead) => foes.reduce((n, f) => n + battle([x, y], f, moves, field, ahead), 0) / foes.length;
  // all of them in short, then the first ones with a turn more looked ahead
  const all = threes(a).flatMap((x) => threes(b).map((y) => ({ a: x, b: y, value: value(x, y, 0) }))).sort((p, q) => q.value - p.value);
  return all.slice(0, FINALISTS).map((c) => ({ ...c, value: value(c.a, c.b, 1) })).sort((p, q) => q.value - p.value)[0];
}
