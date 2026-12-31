// SPDX-License-Identifier: GPL-3.0-or-later

// Services of the side-content walk (harness/walk-people.mjs): FireRed's Day Care, Name Rater, move tutors, Move Deleter and Move
// Maniac, each done by keys. The party's second mon, the money and the mushroom are invented setup; the party is compared byte by
// byte with what the game alone would leave.
import { KEY } from './emu.mjs';
import { K, REC } from './addr.mjs';
import { giveItem, giveOwn, PLAYER_PARTY, PLAYER_PARTY_COUNT, SUB_ORDER } from './game.mjs';
import { talk, converse, wait, tap, toMember, takeItem, setMoney } from './side-act.mjs';

const VENUSAUR = 3, CUT = 15, STRENGTH = 70, SUBSTITUTE = 164, BODY_SLAM = 34, BIG_MUSHROOM = 104;
const PARTY = 100;

// --- the party as bytes and its second mon's moves -------------------------------------------------------------------------
async function raw(e) {
  const out = [];
  for (let i = 0, n = await e.r8(PLAYER_PARTY_COUNT); i < n; i++) out.push(Buffer.from(await e.rr(PLAYER_PARTY + i * PARTY, 80)));
  return out;
}
// the moves of a BoxPokemon (pret pokemon.h: substructure A of 48 bytes, keyed by personality and trainer id)
function moves(b) {
  if (K.MON_PLAIN) return [0, 1, 2, 3].map((i) => b.readUInt16LE(44 + 2 * i)).filter(Boolean); // CFRU: neither keyed nor shuffled
  const pid = b.readUInt32LE(0), key = (pid ^ b.readUInt32LE(4)) >>> 0, at = 32 + SUB_ORDER[pid % 24].indexOf('A') * 12;
  const a = (b.readUInt32LE(at) ^ key) >>> 0, c = (b.readUInt32LE(at + 4) ^ key) >>> 0;
  return [a & 0xffff, a >>> 16, c & 0xffff, c >>> 16].filter(Boolean);
}
// the nickname's bytes up to its end mark
const nickname = (b) => { const n = b.subarray(8, 18), end = n.indexOf(0xff); return n.subarray(0, end < 0 ? 10 : end).toString('hex'); };

// --- conversations -------------------------------------------------------------------------------------------------------------
// the party screen: the second mon; `submenu` where the game asks what to do with it first
const partyScreen = (submenu) => (c, s) => {
  if (!s.is('CB2_UpdatePartyMenu')) return null;
  if (c.picked) { // the "learned it" text stays on this screen, and a player brought into the scene presses nothing by itself
    if (++c.stale % 60) return null;
    return (async function* () { yield* tap(KEY.A, 30); return true; })();
  }
  c.picked = true;
  c.stale = 0;
  return (async function* () {
    yield* wait(10);
    yield* toMember(1, 6);
    yield* tap(KEY.A, submenu ? 12 : 30);
    if (submenu) yield* tap(KEY.A, 30);
    return true;
  })();
};
// an NPC the partner is at answers nobody: asked again a while
async function* open_(c) {
  for (let i = 0; i < 8; i++) {
    if (yield* talk(c.e, c.dir, 2)) return true;
    if (!i) c.notes.push(`${'AB'[c.k]}: the first press did nothing`);
    yield* wait(30);
  }
  return false;
}
// a shared scene brings the partner in: its own screens are served as the starter's, with a state of its own
function partner(c, screens) {
  const own = [0, 1].map(() => ({ notes: c.notes })), going = [null, null], make = [screens(c), screens(c)];
  return async (k, s) => {
    going[k] ??= make[k](own[k], s);
    if (!going[k]) return null;
    const r = await going[k].next();
    if (r.done) { going[k] = null; return 0; }
    return r.value;
  };
}
// a talk with a party screen in it; `screens` for the rest of its own
const service = (screens, { max = 900 } = {}) => async function* act(c) {
  c.screens = screens(c);
  c.d.idle ??= partner(c, screens);
  if (!(yield* open_(c))) return;
  if (!(yield* converse(c, { max }))) c.notes.push(`${'AB'[c.k]}: still held at the end of the conversation`);
};

// --- things ------------------------------------------------------------------------------------------------------------------------
// `mine`: the second mon's moves before; `expect(before)`: what the game alone makes of the party, as a list of checks
function serviced(o) {
  const kept = new Map();
  return {
    flags: {}, leg: 'home', gain: {}, invented: 'second party mon, money and items set', ...o,
    async setup({ e, k }) {
      for (let i = PARTY; i < 6 * PARTY; i += 4) await e.w32(PLAYER_PARTY + i, 0); // the game counts the party again by itself
      await giveOwn(e, { species: VENUSAUR, level: 75, slot: 1, count: 2, moves: (o.mine ?? [CUT, STRENGTH]).map((id) => [id, 10]) });
      await setMoney(e, 50000);
      await o.more?.(e);
      kept.set(k, await raw(e));
    },
    async check({ e, k, problems }) {
      const was = kept.get(k), now = await raw(e), who = 'AB'[k];
      o.expect(was, now, (ok, what) => { if (!ok) problems.push(`${who}: ${what}`); });
    },
  };
}
const unchanged = (was, now, want) => want(was.length === now.length && was.every((m, i) => m.equals(now[i])), 'party bytes changed');
const onlySecond = (was, now, want) => want(was.length === now.length && was.every((m, i) => i === 1 || m.equals(now[i])), 'another mon changed');
const movesAre = (list) => (was, now, want) => {
  onlySecond(was, now, want);
  const got = now[1] ? moves(now[1]) : [];
  want(got.join() === list.join(), `moves ${got.join(' ')}, wanted ${list.join(' ')}`);
};

// the yes/no of a service; No (the noYes way) leaves at once
const asks = (o) => serviced({ answers: [true], no: [false], ...o });
const tutor = (o) => asks({ act: service(() => partyScreen(false)), ...o });

// Day Care of Route 5: leave the second mon
const leave = service(() => partyScreen(true));
// and take it back at once, paying: two conversations
const leaveAndTake = async function* act(c) {
  const yes = (c.answers.length > 1 ? c.answers.shift() : c.answers[0]) ?? true;
  c.answers = [yes];
  yield* leave(c);
  if (!yes) return;
  yield* wait(20);
  yield* leave(c);
};
const DAYCARE = { map: 'Route5_PokemonDayCare', lid: 1, spots: [{ x: 4, y: 5, dir: 'UP' }, { x: 4, y: 5, dir: 'UP' }] };

// the naming screen: one letter typed, then OK
const rename = () => {
  const party = partyScreen(false);
  return (c, s) => {
    if (s.is('CB2_NamingScreen') || s.is('CB2_LoadNamingScreen')) {
      return (async function* () { yield* wait(20); yield* tap(KEY.A, 8); yield* tap(KEY.START, 8); yield* tap(KEY.A, 30); return true; })();
    }
    return party(c, s);
  };
};
// the Deleter: the party, then the summary's first move
const forget = () => {
  const party = partyScreen(false);
  return (c, s) => {
    if (s.is('CB2_InitSummaryScreen') || (c.picked && !s.overworld && !s.is('CB2_UpdatePartyMenu'))) {
      return (async function* () { yield* wait(30); yield* tap(KEY.A, 30); return true; })();
    }
    return party(c, s);
  };
};

const FIRERED = [
  serviced({ id: 'daycare-leave', ...DAYCARE, ways: ['turns', 'same', 'cut', 'reopen'], answers: [true], act: leave, gain: { party: -1 },
    expect: (was, now, want) => want(now.length === 1 && now[0].equals(was[0]), 'the first mon is not all that is left') }),
  asks({ id: 'daycare-take', ...DAYCARE, ways: ['late60', 'battle', 'menu', 'noYes'], act: leaveAndTake, gain: { money: -100 },
    // the day care gives the moves' points back (pret daycare.c): the same mon by identity and moves, not by every byte
    expect: (was, now, want) => {
      onlySecond(was, now, want);
      want(now[1] && now[1].subarray(0, 18).equals(was[1].subarray(0, 18)) && moves(now[1]).join() === moves(was[1]).join(), 'the second mon is not the one left');
    } }),
  asks({ id: 'name-rater', map: 'LavenderTown_House2', lid: 1, ways: ['late10', 'town', 'noYes'], act: service(rename), gain: {},
    expect: (was, now, want) => {
      onlySecond(was, now, want);
      const n = now[1] ? nickname(now[1]) : '';
      want(n === 'bb', `nickname ${n}, wanted A`);
      want(now[1] && moves(now[1]).join() === moves(was[1]).join(), 'moves changed');
    } }),
  tutor({ id: 'tutor-substitute', map: 'FuchsiaCity', at: [15, 11], ways: ['turns', 'same', 'reopen'], expect: movesAre([CUT, STRENGTH, SUBSTITUTE]), flags: { [0x2C8]: 1 }, clear: [0x2C8] }),
  tutor({ id: 'tutor-bodyslam', map: 'FourIsland_House1', at: [8, 3], ways: ['noYes', 'late60'], expect: movesAre([CUT, STRENGTH, BODY_SLAM]), flags: { [0x2CE]: 1 }, clear: [0x2CE] }),
  tutor({ id: 'tutor-cannot', map: 'Route4', at: [47, 3], ways: ['same', 'cut'], expect: unchanged, flags: { [0x2C4]: 0 }, clear: [0x2C4] }),
  asks({ id: 'move-deleter', map: 'FuchsiaCity_House3', lid: 1, ways: ['same', 'late10', 'noYes'], act: service(forget), mine: [CUT, STRENGTH], expect: movesAre([STRENGTH]) }),
  asks({ id: 'move-maniac', map: 'TwoIsland_House', lid: 1, ways: ['turns', 'town'], act: service(forget), mine: [CUT],
    gain: { bag: { [BIG_MUSHROOM]: -1 } },
    async more(e) { await takeItem(e, BIG_MUSHROOM); await giveItem(e, BIG_MUSHROOM, 1); },
    expect: (was, now, want) => { onlySecond(was, now, want); want(now[1] && moves(now[1]).length === 2 && moves(now[1])[0] === CUT, `moves ${now[1] && moves(now[1])}, wanted Cut and one more`); } }),
];

// Radical Red 4.1: its Day Care takes two and asks for one more before it gives one back, and the Deleter's neighbour teaches an egg move
// once her four cries were guessed (0x104D, invented). The Audinos of Lavender are battles: harness/lib/walk-rr41-side.mjs.
const spotted = (x, y, dir) => ({ spots: [{ x, y, dir }, { x, y, dir }] });
const RR_DAYCARE = { map: 'Route5_PokemonDayCare', lid: 1, ...spotted(2, 4, 'UP') };
const rrLeaveAndTake = async function* act(c) {
  const yes = (c.answers.length > 1 ? c.answers.shift() : c.answers[0]) ?? true;
  c.answers = [yes, false];
  yield* leave(c);
  if (!yes) return;
  c.answers = [false, true]; // another one? would you take yours back?
  c.picked = false;
  yield* wait(20);
  yield* leave(c);
};
const tutored = () => {
  const party = partyScreen(false);
  return (c, s) => {
    if (c.picked && !s.overworld && !s.is('CB2_UpdatePartyMenu')) return (async function* () { yield* wait(30); yield* tap(KEY.A, 30); return true; })();
    return party(c, s);
  };
};
const RADICAL = [
  serviced({ ...FIRERED.find((t) => t.id === 'daycare-leave'), ...RR_DAYCARE, answers: [true, false] }),
  asks({ ...FIRERED.find((t) => t.id === 'daycare-take'), ...RR_DAYCARE, act: rrLeaveAndTake }),
  asks({ ...FIRERED.find((t) => t.id === 'move-deleter'), ...spotted(4, 5, 'UP') }),
  asks({ id: 'egg-tutor', map: 'FuchsiaCity_House3', lid: 2, ...spotted(7, 5, 'UP'), set: [0x104D], ways: ['turns', 'same', 'late10', 'noYes'],
    act: service(tutored), flags: { 0x917: 0 },
    expect: (was, now, want) => { onlySecond(was, now, want); want(now[1] && moves(now[1]).length === 3, `moves ${now[1] && moves(now[1])}, wanted one more`); } }),
];

export const THINGS = REC.id === 'rr41' ? RADICAL : FIRERED;

export { asks, service, partyScreen, spotted, unchanged };
