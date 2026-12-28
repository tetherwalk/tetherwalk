// SPDX-License-Identifier: GPL-3.0-or-later

// steven-second-talk: Steven in Mossdeep's Space Center marks himself as talked to on the first talk, and only the second one asks
// whether the player is ready and leads to the battle beside him. Two players in Together mode get all the way: both talks run in
// both games, each player picks three Pokemon, and the battle runs in both.
//   (1) A talks, then B talks; both say yes and win: one story, Steven gone, nobody held.
//   (2) Both say no: free again, and a later talk asks again.
//   (3) Both lose: both wake up where they last healed with Steven still waiting, and the scene can be done again.
//   (4) B on another map: A's second talk waits for B; once B is there A talks again and it runs.
//   (5) Individual: A does it alone.
// Invented memory setup: the story's vars and flags as they stand once the three grunts upstairs are beaten.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { flag, BATTLE_MONS, BATTLE_MON_BYTES, giveOwn, givePokemon, PLAYER_PARTY, pos, posStr, setFlag, clearFlag, setVar, varGet } from '../lib/game.mjs';
import { REC } from '../lib/addr.mjs';
import { STRONG, teleport } from '../lib/story-case.mjs';
import { Bot, look, tap } from '../lib/bot.mjs';

export const title = 'Mossdeep Space Center: the second talk with Steven, and the battle beside him, with two players';
export const skip = () => (REC.id === 'bpee' ? undefined : `Emerald only: the active ROM is ${REC.id}`);

const ROOM = [14, 10], CITY = 0x5D, CENTER = 0x9F, HOUSE = 0xC6; // VAR_MOSSDEEP_CITY_STATE, VAR_MOSSDEEP_SPACE_CENTER_STATE, VAR_STEVENS_HOUSE_STATE
const TALKED = 0xCD, WON = 0x75, STEVEN_GONE = 0x35F, MAGMA_GONE = 0x35E;
const WEAK = { species: 277, level: 5, exp: 135, hp: 1, stat: 1, moves: [[45, 40]] };
const only = (process.env.COOP_SECOND_TALK ?? '').split(',').filter(Boolean);

async function party(e, mon) {
  for (let i = 0; i < 3; i++) await givePokemon(e, { ...mon, slot: i, count: 3 });
  await giveOwn(e, { ...mon, count: 3 });
}
/** Both games with the three grunts beaten and Steven waiting; the players of `there` in the room, below and beside him. */
async function setup(d, mon, there) {
  for (const e of [d.A, d.B]) {
    await setVar(e, CITY, 2); await setVar(e, CENTER, 2);
    for (const f of [TALKED, WON, STEVEN_GONE, MAGMA_GONE]) await clearFlag(e, f);
    await party(e, mon);
  }
  await d.step(90);
  for (const e of there) await teleport(d, e, ...ROOM, 1, e === d.A ? 7 : 6);
  await d.step(60);
}
const story = async (e) => `talked ${await flag(e, TALKED)}, won ${await flag(e, WON)}, vars ${await varGet(e, CITY)} ${await varGet(e, CENTER)} ${await varGet(e, HOUSE)}`;
const told = (e, n) => e.logs.slice(n).filter((l) => !l.startsWith('@@') && /lock-step|refus|can't go|cannot|rror|together/i.test(l)).slice(-6).join(' | ').slice(0, 700);

/** A battle about to be lost: Steven's three (slots 3 to 5 of the party) down to 1 HP, or he would win it alone, and the player's second and
 *  third out of it (the menu of the next one keeps two players' Pokemon in one layout, which the bot's cursor does not know). */
async function weaken(e) {
  const hp = (i) => PLAYER_PARTY + i * 100 + 0x56;
  for (const a of [hp(3), hp(4), hp(5), BATTLE_MONS + 2 * BATTLE_MON_BYTES + 0x28]) if ((await e.r16(a)) > 1) await e.w16(a, 1);
  for (const a of [hp(1), hp(2)]) if (await e.r16(a)) await e.w16(a, 0);
}

/** Bots play both games until both are free for a while (or `max` ticks). `until` ends it earlier. */
async function play(d, answers, { max = 2500, calm = 12, lose = false } = {}) {
  const bots = [d.A, d.B].map((e) => { const b = new Bot(e, { answers: [...answers], screens: true }); b.holdAnswer = true; return b; });
  const seen = { battle: [false, false], picked: [false, false] };
  let still = 0, ticks = 0;
  for (; ticks < max && still < calm; ticks++) {
    const s = [await look(d.A), await look(d.B)];
    for (let i = 0; i < 2; i++) { seen.battle[i] ||= !!s[i].bat; seen.picked[i] ||= !!s[i].party; }
    still = s[0].free && s[1].free ? still + 1 : 0;
    if (lose) for (let i = 0; i < 2; i++) if (s[i].bat) await weaken(i ? d.B : d.A);
    await tap(d, [[d.A, bots[0].next(s[0])], [d.B, bots[1].next(s[1])]]);
  }
  return { ...seen, free: still >= calm, ticks };
}
/** `e` faces Steven, who stands below, and talks; then both are played until free. */
async function talk(d, e, answers = [], opts) {
  const p = await pos(e);
  if (p.y !== 7 || p.x !== 1) await teleport(d, e, ...ROOM, 1, 7);
  await e.press(KEY.DOWN, 4, 4); await d.step(20);
  const n = [d.A.logs.length, d.B.logs.length];
  await e.press(KEY.A, 4, 4);
  await d.step(30);
  const r = await play(d, answers, opts);
  return { ...r, why: `${r.ticks} ticks, picked ${r.picked}, battle ${r.battle}; A ${posStr(await pos(d.A))} ${await story(d.A)}; B ${posStr(await pos(d.B))} ${await story(d.B)}; A: ${told(d.A, n[0])}; B: ${told(d.B, n[1])}` };
}
const won = async (e) => (await flag(e, WON)) === 1 && (await flag(e, STEVEN_GONE)) === 1 && (await varGet(e, CITY)) === 3 && (await varGet(e, CENTER)) === 3 && (await varGet(e, HOUSE)) === 1;
const waiting = async (e) => (await flag(e, WON)) === 0 && (await varGet(e, CITY)) === 2;

async function room(t, states, name, run, rule) {
  if (only.length && !only.includes(name)) return;
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    if (rule) { await d.A.lua(`coop.client:set_rule(${rule})`); await d.step(60); }
    await run(d);
  } finally {
    if (process.env.COOP_SECOND_TALK_SHOTS) for (const e of [d.A, d.B]) await e.shot(`${process.env.COOP_SECOND_TALK_SHOTS}/${name}-${e.name}.png`);
    await d.close();
  }
}

export default async function (t, states) {
  await room(t, states, 'win', async (d) => {
    await setup(d, STRONG, [d.A, d.B]);
    let r = await talk(d, d.A);
    t.check('the first talk runs in both games', r.free && (await flag(d.A, TALKED)) === 1 && (await flag(d.B, TALKED)) === 1 && !r.battle[0], r.why);
    r = await talk(d, d.B, [1]);
    t.check('the second talk leads both to the choice and to the battle', r.picked.every(Boolean) && r.battle.every(Boolean), r.why);
    t.check('won: both games carry the same story, and nobody is held', r.free && (await won(d.A)) && (await won(d.B)), r.why);
  });
  await room(t, states, 'no', async (d) => {
    await setup(d, STRONG, [d.A, d.B]);
    await talk(d, d.A);
    let r = await talk(d, d.A, [0]);
    t.check('"No": both are free, no battle, and he still waits', r.free && !r.picked.some(Boolean) && (await waiting(d.A)) && (await waiting(d.B)) && /ready for the partner/.test(r.why), r.why);
    r = await talk(d, d.B, [1]);
    t.check('after a "No", a later talk still leads to the battle, won in both games', r.free && r.battle.every(Boolean) && (await won(d.A)) && (await won(d.B)), r.why);
  });
  await room(t, states, 'lose', async (d) => {
    await setup(d, WEAK, [d.A, d.B]);
    await talk(d, d.A);
    let r = await talk(d, d.A, [1], { lose: true });
    const p = [await pos(d.A), await pos(d.B)];
    t.check('lost: both wake up where they last healed and he still waits', r.free && r.battle.every(Boolean) && p.every((x) => x && !(x.group === ROOM[0] && x.map === ROOM[1])) && (await waiting(d.A)) && (await waiting(d.B)), r.why);
    for (const e of [d.A, d.B]) await party(e, STRONG);
    for (const e of [d.A, d.B]) await teleport(d, e, ...ROOM, 1, e === d.A ? 7 : 6);
    await talk(d, d.A);
    r = await talk(d, d.A, [1]);
    t.check('lost, then done again: won in both games', r.free && (await won(d.A)) && (await won(d.B)), r.why);
  });
  await room(t, states, 'apart', async (d) => {
    await setup(d, STRONG, [d.A, d.B]);
    await talk(d, d.A);
    await teleport(d, d.B, 0, 9, 10, 10);
    await d.A.press(KEY.DOWN, 4, 4); await d.step(20);
    const n = d.A.logs.length;
    await d.A.press(KEY.A, 4, 4);
    await d.step(300);
    const s = await look(d.A);
    t.check('B on another map: the second talk waits for B and starts nothing alone', !s.bat && (await waiting(d.A)), `${await story(d.A)}; ${told(d.A, n)}`);
    await teleport(d, d.B, ...ROOM, 1, 6);
    // entering the room clears the mark of the first talk (the map's own script, in both games): he introduces himself once more
    await talk(d, d.A);
    const r = await talk(d, d.A, [1]);
    t.check('B comes: he introduces himself again, then the battle, won in both games', r.free && r.battle.every(Boolean) && (await won(d.A)) && (await won(d.B)), r.why);
  });
  await room(t, states, 'individual', async (d) => {
    await setup(d, STRONG, [d.A]);
    await talk(d, d.A);
    const was = await pos(d.B), r = await talk(d, d.A, [1]);
    t.check('Individual: A alone does it all, B is not touched', r.free && r.battle[0] && !r.battle[1] && (await won(d.A)) && !(await won(d.B)) && posStr(await pos(d.B)) === posStr(was), r.why);
  }, '"free_mode", true');
}
