// SPDX-License-Identifier: GPL-3.0-or-later

// second-talk-goes-on: a script that marks itself on its first talk and goes on from a later one is not "already done" for the
// partner. Two players in Together mode answer "No" on the first talk, then talk again and say yes:
//   (1) Mr. Briney's house (its script has no flag that ends it): both sail to Dewford.
//   (2) Steven on Route 120 (it ends with the Devon Scope): both battle the Kecleon and get the scope.
//   (3) the berry master's wife, who gave one of her five berries on another day: she asks both for a phrase again.
// The long case of the same class: steven-second-talk. FireRed's own (the first flag of each script is already set):
//   (4) the ferry's sailor in Vermilion, who has seen the ticket before: "cancel", then both sail to Navel Rock.
//   (5) the fossil scientist of Cinnabar with one fossil revived: he takes the Old Amber and hands both the Pokemon.
//   (6) the thirsty girl of Celadon, who has given one TM: another drink gives both the next one.
// Invented memory setup: only what each script reads.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { flag, inOverworld, setFlag, setVar, giveItem, giveOwn, bagCount, pos, posStr, clearFlag, faceNpc } from '../lib/game.mjs';
import { REC, sym } from '../lib/addr.mjs';
import { STRONG, teleport } from '../lib/story-case.mjs';
import { Bot, look, sig, tap } from '../lib/bot.mjs';

export const title = 'A scene answered "No" the first time goes on at a later talk, with two players';
const GAMES = { bpee: emerald, bpre: firered, rr41: firered };
export const skip = () => (GAMES[REC.id] ? undefined : `Emerald and FireRed only: the active ROM is ${REC.id}`);

const DEWFORD = [0, 11], INTRO = 0x93, NO_BRINEY = 0x2E3, NO_PEEKO = 0x371;
const ASKED = 0x122, SCOPE = 0x11D, NO_STEVEN = 0x3CC, NO_KECLEON = 0x3CA, NO_SHADOW = 0x3D5;

const told = (e, n) => e.logs.slice(n).filter((l) => !l.startsWith('@@') && /lock-step|refus|can't go|rror/i.test(l)).slice(-5).join(' | ').slice(0, 500);

/** Bots play both games until both are free for a while. */
async function play(d, answers, max = 2500) {
  const bots = [d.A, d.B].map((e) => { const b = new Bot(e, { answers: [...answers], screens: true }); b.holdAnswer = true; return b; });
  const battle = [false, false];
  let still = 0, ticks = 0;
  for (; ticks < max && still < 15; ticks++) {
    const s = [await look(d.A), await look(d.B)];
    for (let i = 0; i < 2; i++) battle[i] ||= !!s[i].bat;
    still = s[0].free && s[1].free ? still + 1 : 0;
    await tap(d, [[d.A, bots[0].next(s[0])], [d.B, bots[1].next(s[1])]]);
  }
  return { battle, free: still >= 15, ticks };
}
/** Both leave the phrase screen (B, then "yes") and close the texts. */
async function noPhrase(d, max = 300) {
  const seen = [0, 0]; // ticks on the screen: B once it is drawn, then "yes"
  let still = 0, ticks = 0;
  for (; ticks < max && still < 15; ticks++) {
    const s = [await look(d.A), await look(d.B)], own = [];
    for (const [i, e] of [d.A, d.B].entries()) {
      const screen = !(await inOverworld(e));
      if (screen) seen[i]++;
      own.push([e, screen ? { 10: KEY.B, 15: KEY.UP, 18: KEY.A }[seen[i] % 30] ?? 0 : s[i].free ? 0 : KEY.A]);
    }
    still = s[0].free && s[1].free ? still + 1 : 0;
    await tap(d, own);
  }
  return { battle: [false, false], free: still >= 15, ticks, screens: seen, end: await Promise.all([d.A, d.B].map(async (e) => sig(await look(e)))) };
}
/** `e`, on tile x, y of the map, talks to the person beside it; both games are then played until free. `ran`: the talk ran in both games
 *  (a person who walks off just before the press leaves nothing to check, so the talk is made again). */
async function talk(d, e, at, answers, drive = play) {
  await teleport(d, e, ...at);
  const n = [d.A.logs.length, d.B.logs.length], started = () => [d.A, d.B].every((g, i) => g.logs.slice(n[i]).some((l) => /starts in both games/.test(l)));
  let who, r;
  for (let k = 0; k < 3 && !started(); k++) {
    who = await faceNpc(d, e, 2400);
    await e.press(KEY.A, 4, 4); await d.step(30);
    r = await drive(d, answers);
  }
  return { ...r, free: r.free && started(), why: `${started() ? 'ran in both' : 'NOT run in both'}, person ${who?.lid}, ${r.ticks} ticks, battle ${r.battle}; A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}; A: ${told(d.A, n[0])}; B: ${told(d.B, n[1])}` };
}
async function scene(states, setup, run) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    for (const e of [d.A, d.B]) { await giveOwn(e, STRONG); await setup(e); }
    await d.step(90);
    await run(d);
  } finally { await d.close(); }
}

export default (t, states) => GAMES[REC.id](t, states);

async function emerald(t, states) {
  const HOUSE = [17, 0, 5, 5], BESIDE = [17, 0, 4, 5];
  await scene(states, async (e) => { for (const f of [INTRO, NO_BRINEY, NO_PEEKO]) await clearFlag(e, f); }, async (d) => {
    await teleport(d, d.B, ...BESIDE);
    let r = await talk(d, d.A, HOUSE, [0]);
    t.check('Briney, "No": the first talk ran in both games and both are free', r.free && (await flag(d.A, INTRO)) === 1 && (await flag(d.B, INTRO)) === 1 && (await pos(d.A)).group === 17, r.why);
    r = await talk(d, d.A, HOUSE, [1]);
    const p = [await pos(d.A), await pos(d.B)];
    t.check('Briney, the second talk: both sail to Dewford', r.free && p.every((x) => x.group === DEWFORD[0] && x.map === DEWFORD[1]), r.why);
  });
  const BRIDGE = [0, 35, 14, 15], NEAR = [0, 35, 13, 16];
  await scene(states, async (e) => { for (const f of [ASKED, SCOPE, NO_STEVEN, NO_KECLEON, NO_SHADOW]) await clearFlag(e, f); }, async (d) => {
    await teleport(d, d.B, ...NEAR);
    let r = await talk(d, d.A, BRIDGE, [0]);
    t.check('Route 120, "No": he still waits in both games and both are free', r.free && (await flag(d.A, ASKED)) === 1 && (await flag(d.B, ASKED)) === 1 && !r.battle[0], r.why);
    r = await talk(d, d.A, BRIDGE, [1]);
    t.check('Route 120, the second talk: both battle and both have the Devon Scope', r.free && r.battle.every(Boolean) && (await flag(d.A, SCOPE)) === 1 && (await flag(d.B, SCOPE)) === 1, r.why);
  });
  const WIFE = [31, 0, 7, 5], BY_WIFE = [31, 0, 6, 5], SPELON = 0xF8;
  await scene(states, async (e) => { await setFlag(e, SPELON); }, async (d) => {
    await teleport(d, d.B, ...BY_WIFE);
    const r = await talk(d, d.A, WIFE, null, (g) => noPhrase(g));
    t.check('the berry master\'s wife, one berry given: she asks both for a phrase, and both are free after leaving it', r.free && r.screens.every(Boolean), `screens ${r.screens}, at the end ${r.end}; ${r.why}`);
  });
}

async function firered(t, states) {
  const party = (e) => e.r8(sym('gPlayerPartyCount'));
  const both = async (d, f) => Promise.all([f(d.A), f(d.B)]);

  // the sailor: the Mystic Ticket is in the bag and was shown before
  const SHOWN = 0x2F0, SHIP = 0x84A, TICKET = 370, CITY_VAR = 0x7E, SEVII_VAR = 0x76, NAVEL = [2, 59];
  const PIER = [3, 5, 24, 32], ON_PIER = [3, 5, 24, 31];
  await scene(states, async (e) => {
    await setFlag(e, SHOWN); await setFlag(e, SHIP); await setVar(e, CITY_VAR, 3); await setVar(e, SEVII_VAR, 5); await giveItem(e, TICKET, 1, 'key');
  }, async (d) => {
    await teleport(d, d.B, ...ON_PIER);
    let r = await talk(d, d.A, PIER, [2]);
    t.check('the ferry, "cancel": both stay on the pier and are free', r.free && (await both(d, pos)).every((p) => p.group === PIER[0] && p.map === PIER[1]), r.why);
    r = await talk(d, d.A, PIER, [1]);
    t.check('the ferry, the next talk: both sail to Navel Rock', r.free && (await both(d, pos)).every((p) => p.group === NAVEL[0] && p.map === NAVEL[1]), r.why);
  });

  // the fossil scientist: Helix is done, the Old Amber is in the bag
  const GOT_HELIX = 0x273, GOT_AMBER = 0x25E, HELIX = 0x2ED, AMBER = 0x2EE, OLD_AMBER = 354, STATE_VAR = 0x6A;
  const LAB = [12, 4, 11, 3], IN_LAB = [12, 4, 10, 3], HALL = [12, 1, 20, 7], IN_HALL = [12, 1, 21, 7];
  await scene(states, async (e) => {
    for (const f of [GOT_HELIX, GOT_AMBER, HELIX]) await setFlag(e, f);
    await clearFlag(e, AMBER); await setVar(e, STATE_VAR, 0); await giveItem(e, OLD_AMBER, 1, 'key');
  }, async (d) => {
    await teleport(d, d.B, ...IN_LAB);
    let r = await talk(d, d.A, LAB, [0, 1]);
    t.check('the second fossil: he takes the Old Amber of both', r.free && (await both(d, (e) => bagCount(e, OLD_AMBER))).every((n) => n === 0), r.why);
    await teleport(d, d.A, ...HALL); await teleport(d, d.B, ...IN_HALL); // the hall's arrival script finishes his work
    await teleport(d, d.B, ...IN_LAB);
    r = await talk(d, d.A, LAB, [0]);
    const n = await both(d, party), got = await both(d, (e) => flag(e, AMBER));
    t.check('the second fossil: both get the Pokemon, once', r.free && n.every((x) => x === 2) && got.every((x) => x === 1), `party ${n}, flag ${got}; ${r.why}`);
    r = await talk(d, d.B, LAB, [0]);
    const m = await both(d, party);
    t.check('nothing left: a talk more, asked by the other player, gives nothing and frees both', r.free && m.every((x) => x === 2), `party ${m}; ${r.why}`);
  });

  // the thirsty girl: TM16 was given; a Soda Pop gives TM20. She is another script in the hack
  if (REC.id !== 'bpre') return;
  const GAVE_16 = 0x296, GAVE_20 = 0x295, SODA = 27, TM20 = 308, ROOF = [10, 5, 6, 4], ON_ROOF = [10, 5, 8, 5];
  await scene(states, async (e) => { await setFlag(e, GAVE_16); await clearFlag(e, GAVE_20); await giveItem(e, SODA, 2); }, async (d) => {
    await teleport(d, d.B, ...ON_ROOF);
    let r = await talk(d, d.A, ROOF, [1, 0]);
    const tms = await both(d, (e) => bagCount(e, TM20));
    t.check('the thirsty girl, the second drink: both get its TM, once', r.free && tms.every((x) => x === 1), `TM20 ${tms}; ${r.why}`);
    r = await talk(d, d.A, ROOF, [1, 0]);
    const again = await both(d, (e) => bagCount(e, TM20));
    t.check('the same drink again gives nothing more', r.free && again.every((x) => x === 1), `TM20 ${again}; ${r.why}`);
  });
}
