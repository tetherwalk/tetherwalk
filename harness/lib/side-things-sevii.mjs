// SPDX-License-Identifier: GPL-3.0-or-later

// The Sevii Islands of the side-content walk (harness/walk-people.mjs): Bill's trip step by step, the boats between the islands and
// Vermilion, what opens after the League and the Day Care after walking. Each step of the trip starts from the states the step
// before it saved (`mint`); walking between places is a teleport (invented setup), the thing itself is keys.
import { KEY } from './emu.mjs';
import { varGet, setVar, setFlag, flag, setDex, giveItem, giveOwn, pos, PLAYER_PARTY, PLAYER_PARTY_COUNT, BATTLE_MONS, BM } from './game.mjs';
import { REC, sym } from './addr.mjs';
import { chooseHalf, replaceFallen } from './walk-menus.mjs';
import { talk, converse, choose, tap, free, takeItem, sb1 } from './side-act.mjs';
import { teleport } from './story-case.mjs';

// pret include/constants/vars.h and flags.h (reference only)
const CIN = 0x4071, CELIO = 0x4076, CORNER = 0x4079, THREE = 0x407B, HARBOR1 = 0x4075;
const PC_DISABLED = 0x841, SEVII_MAP = 0x845, RESCUED = 0x2A3, GOT_MOON = 0x2FB;
const TRI_PASS = 367, METEORITE = 280, TOWN_MAP = 361, MOON_STONE = 94, IAPAPA = 147, BERRY_POUCH = 365;
const value = (e, v) => varGet(e, v - 0x4000);

// --- keys ------------------------------------------------------------------------------------------------------------------
// a player with nothing of its own to do, brought into a scene with a battle: A now and then on any screen but the field
// a party list: the choice before a battle (each entered once, then the confirm), or one slot down and that one chosen (a fainted
// Pokemon only says so, the next slot is tried); B at the end leaves a list opened by mistake with nobody to send, and is refused where
// somebody must be chosen
const NEXT_SLOT = [KEY.DOWN, 0, 0, 0, 0, KEY.A, 0, 0, 0, 0, KEY.A, 0, 0, 0, 0, KEY.A, 0, 0, 0, 0, KEY.B, 0, 0, 0, 0, KEY.B, 0, 0, 0, 0];
async function* partyKeys(e) {
  const pick = await chooseHalf(e);
  if (pick) { yield* tap(KEY[pick], 6); return true; }
  const next = REC.id === 'rr41' && await replaceFallen(e);
  if (next === 'A') { yield* tap(KEY.A, 6); yield* tap(KEY.A, 12); return true; }
  if (next) { yield* tap(KEY[next], 6); return true; }
  const want = await lastAlive(e), at = await e.r8(sym('gPartyMenu') + 9);
  if (REC.id !== 'rr41' || want < 1 || at > 5) { yield* NEXT_SLOT; return false; }
  // Radical Red's two columns, slots 0 2 4 and 1 3 5: straight to the last one standing, A opens its menu and A sends it
  if (at === want) { yield* tap(KEY.A, 6); yield* tap(KEY.A, 12); yield* tap(KEY.B, 6); return true; }
  yield* tap((at & 1) !== (want & 1) ? (want & 1 ? KEY.RIGHT : KEY.LEFT) : at < want ? KEY.DOWN : KEY.UP, 6);
  return true;
}
async function lastAlive(e) {
  for (let i = (await e.r8(PLAYER_PARTY_COUNT)) - 1; i >= 0; i--) if (await e.r16(PLAYER_PARTY + 100 * i + 86)) return i;
  return -1;
}
// invented for a battle that is only on the way (`soft`): the other side at 1 HP
async function soften(e) {
  for (let i = 0; i < 6; i++) if ((await e.r16(sym('gEnemyParty') + 100 * i + 86)) > 1) await e.w16(sym('gEnemyParty') + 100 * i + 86, 1);
  for (const i of [1, 3]) { const at = BATTLE_MONS + BM.bytes * i + BM.hp; if ((await e.r16(at)) > 1) await e.w16(at, 1); }
}
// one turn of a battle: UP and LEFT to FIGHT (Radical Red keeps the menu's cursor, so A alone could change Pokemon for ever), then one of
// the moves, another row or column each time (a move of no use is not tried for ever)
const PICK = [0, KEY.DOWN, KEY.RIGHT, 0];
const turnKeys = (n) => [KEY.UP, 0, 0, KEY.LEFT, 0, 0, KEY.A, 0, 0, 0, 0, 0, PICK[n % PICK.length], 0, 0, KEY.A, 0, 0, 0, 0, 0];
// Radical Red: the key its menus ask for now, read from the player's own controller: FIGHT, then the moves in turn, and A on the rest
const DEAL = { action: sym('HandleInputChooseAction#1') | 1, move: sym('HandleInputChooseMove') | 1 };
async function menuKey(e, n) {
  for (let b = 0; b < 4; b++) {
    const fn = (await e.r32(sym('gBattlerControllerFuncs') + 4 * b)) | 1;
    if (fn === DEAL.action) return [KEY.A, KEY.LEFT, KEY.UP, KEY.LEFT][await e.r8(sym('gActionSelectionCursor') + b) & 3];
    if (fn !== DEAL.move) continue;
    const at = await e.r8(sym('gMoveSelectionCursor') + b), want = (n >> 3) & 3;
    return at === want ? KEY.A : (at & 1) !== (want & 1) ? (want & 1 ? KEY.RIGHT : KEY.LEFT) : at < want ? KEY.DOWN : KEY.UP;
  }
  return KEY.A;
}
// the bag, opened by mistake
async function* shutBag() { yield* tap(KEY.B, 8); return true; }
async function* battling(c, soft) {
  // either game may be the one that runs the battle
  if (soft) for (const e of c.d.all) await soften(e);
  if (REC.id === 'rr41') { yield* tap(await menuKey(c.e, c.turn = (c.turn ?? 0) + 1), 3); return true; }
  yield* turnKeys(c.turn = (c.turn ?? 0) + 1);
  return true;
}
const fighting = (c, soft) => {
  const n = [0, 0];
  c.screens ??= (x, s) => (s.is('CB2_UpdatePartyMenu') ? partyKeys(c.e) : s.is('CB2_BagMenuRun') ? shutBag() : s.is('BattleMainCB2') ? battling(c, soft) : null);
  c.d.idle ??= async (k, s) => {
    if (s.overworld) return null;
    const t = ++n[k], pick = s.is('CB2_UpdatePartyMenu') ? await chooseHalf(c.d.all[k]) : null;
    if (pick) return t % 6 ? 0 : KEY[pick];
    const next = REC.id === 'rr41' && s.is('CB2_UpdatePartyMenu') ? await replaceFallen(c.d.all[k]) : null;
    if (next) return t % 6 ? 0 : KEY[next];
    if (s.is('CB2_UpdatePartyMenu')) return NEXT_SLOT[t % NEXT_SLOT.length];
    if (s.is('CB2_BagMenuRun')) return t % 6 ? 0 : KEY.B;
    if (s.is('BattleMainCB2') && REC.id === 'rr41') return t % 4 ? 0 : menuKey(c.d.all[k], t >> 2);
    if (s.is('BattleMainCB2')) { const keys = turnKeys(0).length; return turnKeys(Math.floor(t / keys))[t % keys]; }
    return t % 4 ? 0 : KEY.A;
  };
};
// one step or through one door: the direction until the field locks
async function* walk(c) {
  for (let i = 0; i < 6; i++) {
    if (!(await free(c.e))) return true;
    yield* tap(KEY[c.dir], 8);
  }
  for (let i = 0; i < 40 && (await free(c.e)); i++) yield 0; // a map's own scene locks a moment after the step
  return !(await free(c.e));
}
const scene = (start, soft = false) => async function* act(c) {
  fighting(c, soft);
  if (!(yield* start(c))) { c.notes.push(`${'AB'[c.k]}: nothing answered`); return; }
  // a long scene crosses screens that read as free for a moment (a warp between two of its maps): go on while it locks again
  for (let i = 0; i < 4; i++) {
    if (!(yield* converse(c, { max: soft ? 20000 : 3000 }))) { c.notes.push(`${'AB'[c.k]}: still held at the end of the conversation`); return; }
    for (let n = 0; n < 20; n++) yield 0;
    if (await free(c.e)) return;
  }
};
const talked = scene((c) => talk(c.e, c.dir)), beaten = scene((c) => talk(c.e, c.dir), true);
const walked = scene(walk), walkedBeaten = scene(walk, true);

// invented setup for a lost battle: the lead alone, at 1 HP and no strength (side-drive.mjs weaken); the party's bytes as they were
async function weaken(e) {
  const n = await e.r8(PLAYER_PARTY_COUNT), was = Buffer.from(await e.rr(PLAYER_PARTY, 100 * n));
  for (let i = 0; i < n; i++) {
    await e.w16(PLAYER_PARTY + 100 * i + 86, i ? 0 : 1);
    for (const at of [90, 94, 96]) await e.w16(PLAYER_PARTY + 100 * i + at, 1);
  }
  return was;
}
async function restore(e, was) { for (let i = 0; i < was.length; i += 2) await e.w16(PLAYER_PARTY + i, was.readUInt16LE(i)); }

// invented setup between the steps: the game's own heal (`special HealPlayerParty`), so that a later battle has its PP
async function heal(d, e) {
  await e.lua(`local mb = require("lib.mailbox"); local base = mb.ADDR + mb.OFF.FOLLOW
    local b = string.char(0x25, 0x00, 0x00, 0x02)
    for i = 1, #b do coop.client.env.mem.write8(base + i - 1, b:byte(i)) end
    coop.client.box:send({ cmd = mb.CMD.SCENE, go = base })`);
  await d.step(90);
}

// --- the trip ----------------------------------------------------------------------------------------------------------------
// `vars`: what the game alone leaves; `reached`: [var, value] from which a player has had the step
function step(o) {
  const [v, n] = o.reached, kept = new Map();
  return {
    flags: {}, gain: {}, max: 8000, invented: 'the party healed; the earlier steps from the states each one saved', ...o,
    async done(e) {
      if (v === 'at') { const p = await pos(e); return p.group === n[0] && p.map === n[1]; }
      return v === 'flag' ? flag(e, n) : (await value(e, v)) >= n;
    },
    async setup({ e, k, d, way }) {
      await heal(d, e);
      await o.invent?.(e);
      await d.step(30);
      const who = way.split('@')[1];
      if (who === 'lostBoth' || who === `lost${'AB'[k]}`) kept.set(k, await weaken(e));
    },
    async heal({ e, k }) { await restore(e, kept.get(k)); },
    async check({ e, k, problems }) {
      for (const [id, want] of o.vars ?? []) { const got = await value(e, id); if (got !== want) problems.push(`${'AB'[k]}: var ${id.toString(16)} is ${got}, wanted ${want}`); }
    },
  };
}
const beside = (x, y, dir) => [{ x, y, dir }, { x, y, dir }];

export const TRIP = [
  // Bill at the Cinnabar Center: Yes sails to One Island and runs on to Celio (the Meteorite, the Tri-Pass, the Town Map)
  step({ id: 'bill-invite', leg: 'blaine', map: 'CinnabarIsland_PokemonCenter_1F', lid: 7, act: talked, answers: [true], no: [false],
    ways: ['turns', 'same', 'noYes', 'menu', 'battle', 'town', 'cut', 'reopen'], mint: { way: 'turns', leg: 'sevii1' },
    reached: [CELIO, 1], vars: [[CELIO, 1], [CIN, 2], [HARBOR1, 3]], flags: { [SEVII_MAP]: 1, [PC_DISABLED]: 1 },
    gain: { bag: { [TRI_PASS]: 1, [METEORITE]: 1, [TOWN_MAP]: 1 } } }),
  // Two Island's Game Corner: the father asks for his daughter (a scene on arriving through the door)
  step({ id: 'corner-asks', leg: 'sevii1', map: 'TwoIsland', at: [39, 9], spots: beside(39, 10, 'UP'), act: walked,
    ways: ['turns', 'late10', 'town'], mint: { way: 'turns', leg: 'sevii2' },
    reached: [CORNER, 1], vars: [[CORNER, 1], [THREE, 2]] }),
  // Three Island: the bikers' argument on the way up
  step({ id: 'bikers-argue', leg: 'sevii2', map: 'ThreeIsland', at: [8, 27], spots: [{ x: 8, y: 28, dir: 'UP' }, { x: 9, y: 28, dir: 'UP' }],
    act: walked, ways: ['turns', 'same', 'late60', 'menu'], mint: { way: 'turns', leg: 'sevii3' },
    reached: [THREE, 3], vars: [[THREE, 3]] }),
  // ... and their four battles
  step({ id: 'bikers-fight', leg: 'sevii3', map: 'ThreeIsland', at: [8, 26], spots: [{ x: 8, y: 27, dir: 'UP' }, { x: 9, y: 27, dir: 'UP' }],
    act: walked, answers: [true], no: [false], ignore: ['money'],
    ways: ['turns', 'noYes', 'turns@lostA', 'same@lostBoth', 'battle'], mint: { way: 'turns', leg: 'sevii4' },
    reached: [THREE, 4], vars: [[THREE, 4]] }),
  // Berry Forest: the girl, the Hypno, and back to her father
  step({ id: 'lostelle', leg: 'sevii4', map: 'ThreeIsland_BerryForest', lid: 1, act: talked,
    ways: ['turns', 'same', 'late10@lostA', 'same@lostBoth', 'cut', 'town'], mint: { way: 'turns', leg: 'sevii5' },
    reached: [CORNER, 3], vars: [[CORNER, 3]], flags: { [RESCUED]: 1 }, gain: { bag: { [IAPAPA]: 1, [BERRY_POUCH]: 1 } },
    // the one who lost alone follows the winner to her father (the walk is invented): his scene waits there for both
    async after(h) {
      if (h.variant !== 'lostA') return;
      await teleport(h.d, h.d.A, 3, 13, 39, 10); // Two Island, below the Game Corner's door
      await h.d.step(200);
      const c = h.ctx(0);
      c.dir = 'UP';
      await h.go([{ k: 0, start: 0, gen: walked(c) }], 'A follows B');
    } }),
  step({ id: 'meteorite', leg: 'sevii5', map: 'TwoIsland_JoyfulGameCorner', lid: 1, act: talked,
    ways: ['turns', 'late60', 'reopen', 'menu'], mint: { way: 'turns', leg: 'sevii6' },
    reached: [CELIO, 2], vars: [[CELIO, 2]], flags: { [GOT_MOON]: 1 }, gain: { bag: { [MOON_STONE]: 1, [METEORITE]: -1 } } }),
  // One Island's Center: Bill is done; walking past him sails back to Cinnabar
  step({ id: 'bill-leaves', leg: 'sevii6', map: 'OneIsland_PokemonCenter_1F', at: [12, 7],
    spots: [{ x: 13, y: 7, dir: 'LEFT' }, { x: 13, y: 8, dir: 'LEFT' }], act: walked,
    ways: ['turns', 'same', 'late10', 'menu', 'town', 'reopen'], mint: { way: 'turns', leg: 'sevii7' },
    reached: [CELIO, 3], vars: [[CELIO, 3], [CIN, 4]] }),
];

// --- the boats -----------------------------------------------------------------------------------------------------------------
// Ports by pret's Seagallop numbers. A move is one player's crossing from the port it is at: the walk to the sailor is invented (a
// teleport beside him), the talk, the menu and the crossing are keys.
const PORTS = ['VermilionCity', 'OneIsland_Harbor', 'TwoIsland_Harbor', 'ThreeIsland_Harbor', 'FourIsland_Harbor',
  'FiveIsland_Harbor', 'SixIsland_Harbor', 'SevenIsland_Harbor'];
const RAINBOW_PASS = 368, VERMILION = 0;
// where each player stands to talk to the port's sailor
const SPOTS = [
  [{ x: 24, y: 32, dir: 'DOWN' }, { x: 24, y: 32, dir: 'DOWN' }], // (23,33) is on the pier's trigger
  ...PORTS.slice(1).map(() => [{ x: 8, y: 5, dir: 'DOWN' }, { x: 9, y: 6, dir: 'LEFT' }]),
];
// The destination menu from `here`: the pages of entries. Tri-Pass: one page, the other ports of the three islands and Vermilion.
// Rainbow Pass: four ports, More, Exit; then the rest (pret script_menu.c GetSelectedSeagallopDestination)
function pages(here, rainbow) {
  if (!rainbow) return [[0, 1, 2, 3].filter((p) => p !== here)];
  const first = [0, 1, 2, 3, 4].filter((p) => p !== here).slice(0, 4);
  return [first, [4, 5, 6, 7].filter((p) => p !== here && !first.includes(p))];
}

// one player's crossing as a job of the runner; `cancel` leaves by the menu's B first
function crossing(h, k, from, to, { rainbow = false, cancel = false, onList, then } = {}) {
  const c = h.ctx(k), spot = SPOTS[from][k];
  c.dir = spot.dir;
  let page = 0, chosen = false;
  c.multi = () => {
    c.asked++;
    onList?.();
    // pulled into the partner's list once landed: the same answer as the partner's (the shared scene asks for it)
    if (then !== undefined && chosen) { from = VERMILION; to = then; page = 0; chosen = false; }
    const list = pages(from, rainbow);
    if (cancel) return tap(KEY.B, 10);
    const at = list[page].indexOf(to);
    if (at >= 0) { chosen = true; return choose(c.e, at); }
    page++;
    return choose(c.e, list[0].length);
  };
  return asked(c);
}
// a sailor the partner is at may answer nobody: asked again a while
const asked = scene(async function* (c) {
  for (let i = 0; i < 8; i++) {
    if (yield* talk(c.e, c.dir, 2)) return true;
    if (!i) c.notes.push(`${'AB'[c.k]}: the first press on the sailor did nothing`);
    for (let n = 0; n < 24; n++) yield 0;
  }
  return false;
});

async function at(h, k, port) {
  const e = h.d.all[k], m = h.mapOf(PORTS[port]), [g, n] = m.key.split('.').map(Number), p = await pos(e);
  return { ok: p.group === g && p.map === n, g, n, p };
}
// the invented walk to the sailor of the port the player is at
async function walkTo(h, k, port) {
  const { g, n } = await at(h, k, port), spot = SPOTS[port][k];
  await teleport(h.d, h.d.all[k], g, n, spot.x, spot.y);
}
// the players ride: `moves` = [{ k, from, to, late }] started together; each lands at its port and the other stays where it was
async function ride(h, moves, label, o = {}) {
  for (const mv of moves) await walkTo(h, mv.k, mv.from);
  await h.d.step(100);
  const was = [await pos(h.d.A), await pos(h.d.B)];
  const jobs = moves.map((mv) => ({ k: mv.k, start: mv.late ?? 0, gen: crossing(h, mv.k, mv.from, mv.to, o) }));
  await h.go(jobs, label, o.need && { need: o.need });
  await h.d.step(200);
  for (const mv of moves) {
    const r = await at(h, mv.k, o.cancel ? mv.from : mv.to);
    if (!r.ok) h.problems.push(`${label}: ${'AB'[mv.k]} is on ${r.p.group}.${r.p.map} (${r.p.x},${r.p.y}), not at ${PORTS[o.cancel ? mv.from : mv.to]}`);
  }
  for (const k of [0, 1]) {
    if (moves.some((mv) => mv.k === k) || o.need) continue;
    const p = await pos(h.d.all[k]);
    if (p.group !== was[k].group || p.map !== was[k].map) h.problems.push(`${label}: ${'AB'[k]} did not ride, yet moved to ${p.group}.${p.map}`);
  }
}

// The ways of a pair of ports' journey: `x`, `y` two islands (both players start on `x`)
function boats(o) {
  const { x, y, z, rainbow = false } = o, r = { rainbow };
  const A = (from, to, more) => ({ k: 0, from, to, ...more }), B = (from, to, more) => ({ k: 1, from, to, ...more });
  // leaving Vermilion is done by both at once, to one island: its sailor is a shared scene (the `alone` way records that)
  const both = (from, to) => [A(from, to), B(from, to)];
  const PLANS = {
    // apart and back together: each reaches the other from an island and from Kanto
    async apart(h) {
      await ride(h, [A(x, VERMILION)], 'A to Kanto', r);
      await ride(h, [B(x, y)], 'B to another island', r);
      await ride(h, [B(y, VERMILION)], 'B reaches A in Kanto', r);
      await ride(h, both(VERMILION, z), 'both from Kanto', r);
      await ride(h, [B(z, x)], 'B leaves', r);
      await ride(h, [A(z, x)], 'A reaches B', r);
    },
    async same(h) {
      await ride(h, both(x, VERMILION), 'both to Kanto on one frame', r);
      await ride(h, both(VERMILION, y), 'both from Kanto on one frame', r);
      await ride(h, [A(y, z)], 'A leaves', r);
      await ride(h, [A(z, x), B(y, x)], 'each back on one frame', r);
    },
    // A in Kanto with the partner on an island: does its own sailor take it?
    async alone(h) {
      await ride(h, [A(x, VERMILION)], 'A to Kanto', r);
      await walkTo(h, 0, VERMILION);
      await walkTo(h, 1, x);
      await h.d.step(100);
      let listed = 0, ticks = 0;
      const a = crossing(h, 0, VERMILION, y, { ...r, onList: () => { listed ||= ticks; } });
      const counted = (async function* () {
        for (let n = await a.next(); !n.done; n = await a.next()) { ticks++; yield n.value; }
      })();
      const theirs = crossing(h, 1, x, VERMILION, { ...r, then: y });
      await h.go([{ k: 0, start: 0, gen: counted }, { k: 1, start: 160, gen: theirs }], 'A alone at the Vermilion sailor, then B comes over', { need: [1] });
      h.notes.push(`A got its list after ${listed * 5} frames; B set off at ${160 * 5}`);
      if (!listed || listed >= 160) h.problems.push(`A alone at the Vermilion sailor: no destination list in ${160 * 5} frames, with B on an island (it waits for the partner)`);
      // who comes over after the partner has sailed is asked nothing: it lands in Vermilion and takes the next boat itself
      if ((await at(h, 1, VERMILION)).ok) await ride(h, [B(VERMILION, y)], 'B follows on its own', r);
      for (const k of [0, 1]) if (!(await at(h, k, y)).ok) h.problems.push(`${'AB'[k]} did not land with the partner`);
    },
    async late10(h) {
      await ride(h, [A(x, y), B(x, y, { late: 2 })], 'B 10 frames late', r);
      await ride(h, [B(y, z), A(y, z, { late: 2 })], 'A 10 frames late', r);
    },
    async late60(h) {
      await ride(h, [A(x, VERMILION), B(x, z, { late: 12 })], 'B 60 frames late, elsewhere', r);
      await ride(h, [B(z, VERMILION)], 'B reaches A', r);
    },
    // No at the menu, then the crossing
    async cancel(h) {
      await ride(h, [A(x, y)], 'A leaves the menu', { ...r, cancel: true });
      await ride(h, [A(x, y)], 'A', r);
      await ride(h, [B(x, y), A(y, VERMILION)], 'B after A who goes on', r);
      await ride(h, [B(y, VERMILION)], 'B reaches A', r);
    },
    async menu(h) {
      await walkTo(h, 0, x);
      await h.d.step(100);
      const theirs = (async function* () {
        yield* tap(KEY.START, 8);
        for (let i = 0; i < 260; i++) yield 0;
        for (let i = 0; i < 40 && !(await free(h.d.B)); i++) yield* tap(KEY.B, 6);
      })();
      await h.go([{ k: 0, start: 8, gen: crossing(h, 0, x, VERMILION, r) }, { k: 1, start: 0, gen: theirs }], 'A crosses with B in the menu');
      if (!(await at(h, 0, VERMILION)).ok) h.problems.push('A is not in Kanto');
      await ride(h, [B(x, VERMILION)], 'B after its menu', r);
    },
    async battle(h) {
      await h.intoBattle();
      await ride(h, [A(x, y)], 'A crosses with B in a battle', { ...r, need: [0] });
      await h.flee();
      await h.d.step(200);
      await ride(h, [B(x, y)], 'B after its battle', r);
    },
    // B far from every port
    async town(h) {
      await teleport(h.d, h.d.B, 3, 0, 12, 12); // Pallet Town
      await h.d.step(200);
      await ride(h, [A(x, y)], 'A crosses with B in Pallet Town', r);
      await ride(h, [A(y, VERMILION)], 'A to Kanto', r);
      await teleport(h.d, h.d.B, 3, 5, 24, 32); // the partner back at the port
      await ride(h, both(VERMILION, z), 'both on', r);
    },
    async cut(h) {
      await walkTo(h, 0, x);
      await h.d.step(100);
      const inner = crossing(h, 0, x, y, r);
      let shown = 0, cutDone = false;
      const a = (async function* () {
        for (let n = await inner.next(); !n.done; n = await inner.next()) {
          shown = (await free(h.d.A)) ? 0 : shown + 1;
          if (!cutDone && shown >= 6) { cutDone = true; h.d.net.cut(h.d.B); }
          yield n.value;
        }
      })();
      await h.go([{ k: 0, start: 0, gen: a }], 'A crosses while B is cut off');
      if (!cutDone) h.problems.push('setup: nothing was open to cut');
      await h.d.step(300);
      await h.rejoin();
      if (!(await at(h, 0, y)).ok) h.problems.push('A did not land');
      await ride(h, [B(x, y)], 'B once back', r);
    },
    async reopen(h) {
      await ride(h, [A(x, VERMILION)], 'A to Kanto', r);
      await h.reload();
      for (const [k, port] of [[0, VERMILION], [1, x]]) if (!(await at(h, k, port)).ok) h.problems.push(`${'AB'[k]} is elsewhere after Continue`);
      await ride(h, [B(x, VERMILION)], 'B reaches A after Continue', r);
      await ride(h, both(VERMILION, y), 'both to an island', r);
      await h.reload();
      await ride(h, [A(y, x), B(y, x)], 'both back after Continue', r);
    },
  };
  return {
    flags: {}, gain: {}, max: 8000, map: PORTS[x], at: [8, 6], spots: SPOTS[x],
    invented: 'walks to each sailor by teleport' + (rainbow ? ', Celio\'s scene variable and the Rainbow Pass set' : ''),
    async setup({ e }) {
      if (!rainbow) return;
      await setVar(e, CELIO - 0x4000, 5);
      await setFlag(e, SEVII_MAP + 1);
      await takeItem(e, TRI_PASS);
      await giveItem(e, RAINBOW_PASS, 1, 'key');
    },
    async play(h) { await PLANS[h.kind](h); },
    ...o,
  };
}
const BOAT_WAYS = ['alone', 'apart', 'same', 'late10', 'late60', 'cancel', 'menu', 'battle', 'town', 'cut', 'reopen'];
export const BOATS = [
  // the Tri-Pass: the first three islands and Vermilion
  boats({ id: 'boats-tri', leg: 'sevii7', x: 1, y: 2, z: 3, ways: BOAT_WAYS }),
  // the Rainbow Pass: the far islands, the menu's two pages
  boats({ id: 'boats-rainbow', leg: 'sevii7', x: 4, y: 7, z: 5, rainbow: true, ways: ['alone', 'apart', 'same', 'cancel', 'town', 'reopen'] }),
  boats({ id: 'boats-rainbow-near', leg: 'sevii7', x: 6, y: 1, z: 2, rainbow: true, ways: ['late10', 'late60', 'menu', 'battle', 'cut'] }),
];

// --- after the League --------------------------------------------------------------------------------------------------------
// The National Dex starts from the end of the League; the rest from the states it saved, each with what its own scene asks for
// invented by variables, flags and items (none of them needs the step before it)
const OAK = 0x4050, MT_EMBER = 0x407F, ICEFALL = 0x4080, TOWER = 0x4082;
const HIDE_BILL1 = 0x72, DETOUR = 0x2A1, GOT_RUBY = 0x2DD, SAPPHIRE_BACK = 0x2DC, PASSWORD = 0x2D8, DOOR = 0x2D6;
const NATIONAL = 0x840, CAN_LINK = 0x844, RUBY = 373, SAPPHIRE = 374;
// Celio and the Sevii Islands as they are after Bill's trip
const tripDone = (celio) => async (e) => {
  await setVar(e, CELIO - 0x4000, celio);
  await setVar(e, CIN - 0x4000, 4);
  await setFlag(e, SEVII_MAP);
  await setFlag(e, DETOUR);
  await setFlag(e, HIDE_BILL1);
  await giveItem(e, TRI_PASS, 1, 'key');
};
const post = (o) => step({ leg: 'post1', ...o });
// a walk that ends at a list: its first entry
const entered = async function* (c) {
  c.multi = () => { c.asked++; return choose(c.e, 0); };
  yield* walked(c);
  for (let i = 0; i < 3 && c.k === 0; i++) yield* tap(KEY.UP, 8); // on into the lift's passage: the trigger tile is left free
};

export const LATER = [
  // Oak stops a player who leaves home with sixty kinds caught
  step({ id: 'national-dex', leg: 'home', map: 'PalletTown_PlayersHouse_1F', at: [4, 7], spots: [{ x: 4, y: 7, dir: 'DOWN' }, { x: 5, y: 7, dir: 'DOWN' }],
    act: walked, ways: ['turns', 'same', 'late60', 'menu', 'battle', 'town', 'cut', 'reopen'], mint: { way: 'turns', leg: 'post1' },
    invented: 'sixty kinds marked caught, Oak waiting in the town, One Island marked visited', async invent(e) { await setDex(e, 60); await setVar(e, OAK - 0x4000, 2); await setFlag(e, 0x89B); },
    reached: [OAK, 3], vars: [[OAK, 3]], flags: { [NATIONAL]: 1 } }),
  // Celio asks for the Ruby
  post({ id: 'celio-asks', map: 'OneIsland_PokemonCenter_1F', lid: 3, act: talked, answers: [true], no: [false],
    ways: ['turns', 'same', 'late10', 'menu', 'town'], invent: tripDone(3),
    reached: [CELIO, 4], vars: [[CELIO, 4], [MT_EMBER, 1]] }),
  // the two Rockets at Mt. Ember say the first password
  post({ id: 'ember-password', map: 'MtEmber_Exterior', at: [38, 43], spots: beside(38, 44, 'UP'), act: walked,
    ways: ['turns', 'same', 'late60', 'town', 'menu'], async invent(e) { await tripDone(4)(e); await setVar(e, MT_EMBER - 0x4000, 1); },
    reached: [MT_EMBER, 2], vars: [[MT_EMBER, 2]] }),
  post({ id: 'ruby', map: 'MtEmber_RubyPath_B5F', lid: 1, act: talked, ways: ['turns', 'late10', 'menu', 'reopen'],
    invent: tripDone(4), reached: ['flag', GOT_RUBY], flags: { [GOT_RUBY]: 1 }, gain: { bag: { [RUBY]: 1 } } }),
  // Celio takes the Ruby and the Tri-Pass for the Rainbow Pass
  post({ id: 'celio-ruby', map: 'OneIsland_PokemonCenter_1F', lid: 3, act: talked, answers: [true], ways: ['turns', 'same', 'late60', 'cut', 'reopen'], // a No only asks again: no way leaves on it
    async invent(e) { await tripDone(4)(e); await setFlag(e, GOT_RUBY); await giveItem(e, RUBY, 1, 'key'); },
    reached: [CELIO, 5], vars: [[CELIO, 5]], gain: { bag: { [RUBY]: -1, [TRI_PASS]: -1, [RAINBOW_PASS]: 1 } } }),
  // the thief in the Dotted Hole takes the Sapphire and gives the password away
  post({ id: 'dotted-hole', map: 'SixIsland_DottedHole_SapphireRoom', lid: 1, act: talked,
    ways: ['turns', 'same', 'late10', 'battle', 'cut'], invent: tripDone(5),
    reached: ['flag', PASSWORD], flags: { [PASSWORD]: 1 } }),
  post({ id: 'warehouse-door', map: 'FiveIsland_Meadow', at: [12, 21], spots: beside(12, 22, 'UP'), act: talked,
    ways: ['turns', 'same', 'town', 'reopen'], async invent(e) { await tripDone(5)(e); await setFlag(e, PASSWORD); },
    reached: ['flag', DOOR], flags: { [DOOR]: 1 } }),
  // the scientist in the warehouse: his battle and the Sapphire
  post({ id: 'sapphire', map: 'FiveIsland_RocketWarehouse', lid: 6, act: talked, ignore: ['money'],
    ways: ['turns', 'turns@lostA', 'same@lostBoth', 'late10', 'battle'],
    async invent(e) { await tripDone(5)(e); await setFlag(e, PASSWORD); await setFlag(e, DOOR); },
    reached: ['flag', SAPPHIRE_BACK], flags: { [SAPPHIRE_BACK]: 1 }, gain: { bag: { [SAPPHIRE]: 1 } } }),
  post({ id: 'celio-sapphire', map: 'OneIsland_PokemonCenter_1F', lid: 3, act: talked, ways: ['turns', 'same', 'menu', 'cut', 'reopen'],
    async invent(e) { await tripDone(5)(e); await setFlag(e, SAPPHIRE_BACK); await giveItem(e, SAPPHIRE, 1, 'key'); },
    reached: [CELIO, 6], vars: [[CELIO, 6]], flags: { [CAN_LINK]: 1 }, gain: { bag: { [SAPPHIRE]: -1 } } }),
  // Lorelei and the Rockets in Icefall Cave
  post({ id: 'icefall', map: 'FourIsland_IcefallCave_Back', at: [12, 18], spots: beside(12, 19, 'UP'), act: walked, ignore: ['money'],
    ways: ['turns', 'same', 'turns@lostA', 'same@lostBoth', 'battle', 'town'], invent: tripDone(5),
    reached: [ICEFALL, 1], vars: [[ICEFALL, 1]] }),
  // The Sevii trainers' building: the lobby's receptionist (Yes, single battles), then the first floor's trainer
  post({ id: 'trainers-enter', map: 'TrainerTower_Lobby', at: [9, 7], spots: [{ x: 9, y: 9, dir: 'UP' }, { x: 9, y: 10, dir: 'UP' }], act: entered, answers: [true], no: [false],
    ways: ['turns', 'noYes', 'menu', 'town'], mint: { way: 'turns', leg: 'post2' }, // one trigger tile in a corridor: no same frame
    invented: 'none but the teleport into the hall', reached: [TOWER, 1], vars: [[TOWER, 1]] }),
  step({ id: 'trainers-floor', leg: 'post2', map: 'TrainerTower_1F', at: [10, 13], spots: [{ x: 10, y: 14, dir: 'UP' }, { x: 10, y: 15, dir: 'UP' }],
    act: walked, ignore: ['money'], ways: ['turns', 'same', 'turns@lostA', 'battle', 'late10'],
    reached: [0x4000 + 14, 1], vars: [] }),
  // the second League, up to the first room
  post({ id: 'league-door', map: 'IndigoPlateau_PokemonCenter_1F', at: [4, 1], spots: [{ x: 4, y: 2, dir: 'UP' }, { x: 4, y: 3, dir: 'UP' }],
    act: walked, ways: ['turns', 'same', 'late10', 'late60', 'menu', 'battle', 'town', 'cut', 'reopen'],
    async invent(e) { await tripDone(6)(e); await setFlag(e, CAN_LINK); }, reached: ['at', [1, 75]] }),
];

// --- the Day Care ------------------------------------------------------------------------------------------------------------
// Four Island's Day Care: each player leaves a Ditto and a Venusaur (keys), then walks. SaveBlock1 as scenarios/daycare-rules.mjs
// reads it: two slots of 0x8C bytes with their steps at +0x88, the offspring halfword at +0x118, the egg step counter at +0x11A
const DAYCARE = 0xBE << 6, DITTO = 132, VENUSAUR = 3;
const daycare = async (e) => {
  const dc = (await sb1(e)) + DAYCARE;
  return { steps: [await e.r32(dc + 0x88), await e.r32(dc + 0x8C + 0x88)], egg: await e.r16(dc + 0x118), counter: await e.r8(dc + 0x11A), dc };
};
// leave the two added mons with the lady: each time the party screen opens, the second in the list
function deposit(h, k) {
  const c = h.ctx(k);
  c.dir = 'UP';
  c.answers = [true];
  let open = false;
  c.screens = (_, s) => {
    if (!s.is('CB2_UpdatePartyMenu')) { open = false; return null; }
    if (open) return null;
    open = true;
    return (async function* () {
      yield* tap(KEY.DOWN, 6);
      yield* tap(KEY.A, 14);
      yield* tap(KEY.A, 40);
      return true;
    })();
  };
  return (async function* () {
    if (!(yield* talk(c.e, c.dir))) { c.notes.push(`${'AB'[k]}: nothing answered`); return; }
    if (!(yield* converse(c, { max: 2000 }))) c.notes.push(`${'AB'[k]}: still held`);
  })();
}
// one player's walk to and fro along the Day Care's floor
async function* pace(h, k, steps) {
  const e = h.d.all[k];
  for (let j = 0; j < 8 && (await pos(e)).y < 5; j++) { // off the counter's nook, onto the open floor
    for (let n = 0; n < 4; n++) yield KEY.DOWN;
    for (let n = 0; n < 3; n++) yield 0;
  }
  for (let i = 0, dir = 'LEFT'; i < steps * 2 && (await daycare(e)).steps[0] < steps; i++) {
    const was = await pos(e);
    for (let j = 0; j < 4; j++) yield KEY[dir]; // held: a short tap only turns
    for (let j = 0; j < 3; j++) yield 0;
    const now = await pos(e);
    if (was.x === now.x && was.y === now.y) dir = dir === 'LEFT' ? 'RIGHT' : 'LEFT';
  }
}
const WALK = 40;
export const DAY_CARE = [{
  id: 'daycare', leg: 'home', map: 'FourIsland_PokemonDayCare', lid: 1, ways: ['turns', 'same', 'battle', 'reopen'],
  flags: {}, gain: {}, max: 8000, invented: 'a Ditto and a Venusaur added to each party, the egg step counter set near its roll',
  ignore: ['party'],
  async setup({ e }) {
    await giveOwn(e, { species: DITTO, level: 30, slot: 1, count: 3, moves: [[144, 10]] });
    await giveOwn(e, { species: VENUSAUR, level: 40, slot: 2, count: 3, moves: [[33, 30]] });
  },
  async play(h) {
    const { d, kind, problems, notes } = h, was = [];
    for (const e of d.all) was.push(await e.r8(PLAYER_PARTY_COUNT));
    // opts: with the partner in a battle only this player has to end free
    const visit = async (ks, label, opts) => {
      for (const k of ks) await teleport(d, d.all[k], ...(await home(h)), 2, 3);
      await d.step(100);
      await h.go(ks.map((k) => ({ k, start: 0, gen: deposit(h, k) })), `${label}: deposit`, opts);
      for (const k of ks) {
        const n = await d.all[k].r8(PLAYER_PARTY_COUNT);
        if (n !== was[k] - 2) problems.push(`${'AB'[k]}: ${n} in the party after leaving two of ${was[k]}`);
        const dc = await daycare(d.all[k]);
        await d.all[k].w8(dc.dc + 0x11A, 250);
      }
      const other = ks.length === 1 ? await daycare(d.all[1 - ks[0]]) : null;
      await h.go(ks.map((k) => ({ k, start: 0, gen: pace(h, k, WALK) })), `${label}: walk`, opts);
      for (const k of ks) {
        const dc = await daycare(d.all[k]);
        notes.push(`${'AB'[k]}: ${dc.steps.join('/')} steps, egg ${dc.egg ? 'yes' : 'no'}`);
        if (dc.steps[0] < WALK || dc.steps[0] > WALK + 8) problems.push(`${'AB'[k]}: ${dc.steps.join('/')} steps counted, ${WALK} walked`);
      }
      if (other) {
        const now = await daycare(d.all[1 - ks[0]]);
        if (now.steps.join() !== other.steps.join() || now.counter !== other.counter || now.egg !== other.egg) {
          problems.push(`${'AB'[1 - ks[0]]} stood still, yet its Day Care moved: ${other.steps.join('/')} to ${now.steps.join('/')}`);
        }
      }
    };
    if (kind === 'same') await visit([0, 1], 'both');
    else {
      if (kind === 'battle') await h.intoBattle();
      await visit([0], 'A', kind === 'battle' ? { need: [0] } : undefined);
      if (kind === 'battle') { await h.flee(); await d.step(200); }
      if (kind === 'reopen') {
        const before = await daycare(d.A);
        await h.reload();
        const after = await daycare(d.A);
        if (after.steps.join() !== before.steps.join() || after.egg !== before.egg) problems.push(`A: the Day Care after Continue: ${after.steps.join('/')}, before ${before.steps.join('/')}`);
      }
      await visit([1], 'B');
    }
  },
}];
// the Day Care's map, as the runner knows it
const home = async (h) => h.mapOf('FourIsland_PokemonDayCare').key.split('.').map(Number);

export const THINGS = [...TRIP, ...BOATS, ...LATER, ...DAY_CARE];

export { step, talked, beaten, walked, walkedBeaten, scene, beside, boats };
