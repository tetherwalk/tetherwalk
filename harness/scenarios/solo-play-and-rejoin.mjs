// SPDX-License-Identifier: GPL-3.0-or-later

// solo-play-and-rejoin. (1) Story "together": B plays alone in its own room (the portal's
// "Play alone"): Birch's scene in Littleroot Town stays blocked (B is stepped back off the trigger and walks away) and so does a
// trainer on Route 102; B picks up the Route 102 Potion, wins a wild battle (levels up) and saves natively. The next day (fresh
// emulators) B continues from that save and joins A, who stands next to the Potion's Poké Ball: the ball stays in A's game and A
// takes its own Potion (items belong to each player), both games end with the same shared flags and vars, and B keeps its Potion
// and its level. (2) Story "individual": B alone gets HM01 from the Cutter, which is not delivered to A (each player gets their
// own), and saves; the next day A hosts in "together": the join merge gives A B's story and, with
// the Cutter's "received" flag, HM01 itself; the shared flags and vars are equal.
// Invented memory setup (it does not exist in the game): the teleports from Littleroot Town (warpVia), Birch's scene var, and a
// level 5 Pokémon for B through memory.
import { join } from 'node:path';
import { rmSync, mkdirSync, existsSync, statSync } from 'node:fs';
import { Duo } from '../lib/duo.mjs';
import { KEY, LOCAL } from '../lib/emu.mjs';
import { A, MON, pos, posStr, setVar, setFlag, warpVia, walk, inOverworld, givePokemon, bagCount, objActive, runScript, faceNpc, PLAYER_PARTY, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { VAR_LITTLEROOT_TOWN_STATE } from '../lib/boot.mjs';
import { lua, tap, free, synced, START_ACTIONS, START_COUNT, START_CURSOR, MENU_ACTION_SAVE } from './joint-save.mjs';
import { continueGame } from './reset-without-saving.mjs';
import { PLACE } from '../lib/addr.mjs';
import { msgAny } from '../lib/msg.mjs';

export const title = 'solo play and rejoin: blocked alone in "together", nothing given twice, lost or undone the next day';
export const unlocked = true;
export const skip = () => (PLACE.solo || PLACE.gifts ? undefined : 'this game has no solo places yet (harness/lib/addr.mjs PLACE.solo)');

// The run's places per game: PLACE.solo where a game has its own, else Emerald's
// below. scene: the one-time scene (its var and value, the walk from the home town's start to the tile below it, `reset`: the
// var's value after it, else as it was; warp: [group, map, x, y] where a hack's scene room is reached by a warp first; back: the walk
// from the step-back tile to the town's door, else Emerald's; null with sceneWhy where the bench cannot run it yet); ball: the ground item B and then A pick up
// (where to stand and face, its hide flag and local id); grass: the walk from the ball into the grass and the first way to sway
// there; trainer: the legs to the one-time trainer (a direction, or 'x'/'y' toward that coordinate), the tile they end on and
// the facing of the talk; mon: the Pokemon given to B (one EXP point short of level 6); gift: the story NPC's (shared-hm-tm-key-items's)
const EMERALD_SOLO = {
  scene: { var: [VAR_LITTLEROOT_TOWN_STATE, 1], reset: 0, tile: [11, 1], path: [['DOWN', 1], ['RIGHT', 7], ['UP', 8]] },
  ball: { group: 0, map: 17, a: [10, 15], face: 'RIGHT', item: PLACE.items?.ball?.item, flag: 0x3E8, lid: 6 }, // Route 102: the ball at (11,15)
  grass: { legs: [['LEFT', 1]], sway: 'LEFT' }, // tall grass at (6-8,15)
  trainer: { legs: [['UP', 14], ['LEFT', 7], ['UP', 12], ['RIGHT', 8], ['UP', 8]], at: [8, 8], face: 'UP' }, // local id 4 at (8,7)
  mon: { species: 277, level: 5, exp: 178, hp: 40, stat: 40 },
  gift: { ...PLACE.gifts?.[0], group: 11, map: 11, a: [7, 6], b: [3, 6], face: 'UP' }, // the Cutter's house; he is at (7,5)
};
const SOLO = PLACE.solo ?? EMERALD_SOLO;
const SC = SOLO.scene, BALL = SOLO.ball, GIFT = SOLO.gift;
const POTION = BALL.item, POTION_FLAG = BALL.flag, BALL_LID = BALL.lid, HM01 = GIFT.item;
const [SX, SY] = SC?.tile ?? [0, 0];
// the step onto the scene's tile (SC.dir, UP by default) and the tile B is stepped back to
const STEP = SC?.dir ?? 'UP';
const DXY = { UP: [0, -1], DOWN: [0, 1], LEFT: [-1, 0], RIGHT: [1, 0] }[STEP];
const [BX, BY] = [SX - DXY[0], SY - DXY[1]];
// what the ground ball gives: an item counted in the bag, or (BALL.mon, a game) a Pokemon counted in the party
const THING = BALL.name ?? 'Potion';
const own = async (e) => (BALL.mon ? e.r8(PLAYER_PARTY_COUNT) : bagCount(e, POTION));
const OPP = { LEFT: 'RIGHT', RIGHT: 'LEFT', UP: 'DOWN', DOWN: 'UP' };
const SAV = join(LOCAL, 'solo-play-and-rejoin');

const box = async (e, n) => Number(await e.lua(`return coop.client.box:u32("${n}")`));
const boxb = async (e, n) => Number(await e.lua(`return coop.client.box:u8("${n}")`));
const idle = async (e) => (await e.r8(A.sGlobalScriptContextStatus)) === 2;
const level = (e) => e.r8(PLAYER_PARTY + MON.level);
const exp = async (e) => Number(await e.lua(`return require("lib.pair").mon_exp(coop.client.env.mem.readRange(${PLAYER_PARTY}, ${MON.bytes}))`));
// The shared part of the story (policy 1 and 2 flags set, shared vars) as one line: equal in both games after the join
const shared = (e) => e.lua(`local policy = require("lib.flagpolicy"); local s = coop.client.save; local t = {}
  for id = 0, policy.FLAGS_COUNT - 1 do if policy.flag(id) ~= 0 and s:flag(id) == 1 then t[#t + 1] = string.format("%x", id) end end
  for i = 0, policy.VARS_COUNT - 1 do if policy.var(i) and s:var(i) ~= 0 then t[#t + 1] = string.format("v%x=%d", i, s:var(i)) end end
  return table.concat(t, ",")`);
const diff = (a, b) => { const x = new Set(a.split(',')), y = new Set(b.split(',')); return [...x].filter((k) => !y.has(k)).concat([...y].filter((k) => !x.has(k)).map((k) => `-${k}`)).join(' ') || 'none'; };

// "Play alone": `e` hosts its own room and nobody joins
async function alone(d, e) {
  await e.lua(`coop.host("127.0.0.1", ${d.ports.get(e)})`);
  return d.until(async () => (await e.lua('return tostring(coop.client.in_room)')) === 'true', { max: 300 });
}

// FIGHT, first move, until the battle and its texts are over
async function win(e) {
  for (let i = 0; i < 120 && !(await inOverworld(e)); i++) await e.press(KEY.A, 4, 40);
  for (let i = 0; i < 40 && !((await inOverworld(e)) && (await idle(e)) && (await e.r8(A.sLockFieldControls)) === 0); i++) await e.press(KEY.A, 4, 40);
  await e.frames(60);
}

// One tile at a time; a wild battle on the way is won and the step is taken again
async function go(e, dir, n = 1) {
  for (let k = 0; k < n; k++) {
    for (let tries = 0; tries < 4; tries++) {
      const p = await pos(e);
      const q = await walk(e, dir, 1);
      if (!(await inOverworld(e))) { await win(e); continue; }
      if (q.x !== p.x || q.y !== p.y) break;
    }
  }
  return pos(e);
}

// A leg toward a coordinate: 'x' or 'y' picks the direction from where the player stands
async function leg(e, dir, to) {
  if (dir !== 'x' && dir !== 'y') return goTo1(e, dir, to);
  const p = await pos(e);
  return goTo1(e, dir === 'x' ? (p.x < to ? 'RIGHT' : 'LEFT') : (p.y < to ? 'DOWN' : 'UP'), to);
}

// Holds `dir` until the player's tile along that axis is `to` (the key is let go when the step toward it starts, so it stops
// exactly there however the facing turn or the frame phase falls); a wild battle on the way is won and the walk goes on
async function goTo1(e, dir, to) {
  const axis = dir === 'LEFT' || dir === 'RIGHT' ? 'x' : 'y';
  for (let tries = 0; tries < 6; tries++) {
    if ((await pos(e))[axis] === to) break;
    await e.keys(KEY[dir]);
    for (let i = 0; i < 120 && (await pos(e))[axis] !== to && (await inOverworld(e)); i++) await e.frames(1);
    await e.keys(0);
    await e.frames(20);
    if (!(await inOverworld(e))) await win(e);
  }
  return pos(e);
}

// The native save from the start menu, alone (no partner ever seen in this game's life: the original save)
async function saveAlone(d, e) {
  await e.w16(A.gSaveAttemptStatus, 0);
  await tap(d, e, KEY.START, 4, 30);
  if (START_CURSOR) {
    const n = await e.r8(START_COUNT);
    const want = [...(await e.rr(START_ACTIONS, 9))].slice(0, n).indexOf(MENU_ACTION_SAVE);
    if (want < 0) return false;
    for (let i = 0; i < 9 && (await e.r8(START_CURSOR)) !== want; i++) await tap(d, e, KEY.DOWN, 4, 10);
    await tap(d, e, KEY.A, 4, 60);
  } else { await d.step(40); await tap(d, e, KEY.START, 8, 60); } // A game's own start menu: START inside it saves
  for (let i = 0; i < 20; i++) {
    if ((await e.r16(A.gSaveAttemptStatus)) === 1 && (await free(e)) && (await idle(e))) return true;
    await tap(d, e, KEY.A, 4, 60);
  }
  return false;
}

// The one-time scene, B alone (Emerald: Birch's in Littleroot Town, (11,1) with VAR_LITTLEROOT_TOWN_STATE 1, as in together-rule-trainer-sight): the walk
// onto its tile is stepped back; then back to the town's door, the var as it was. SC.apart (a game: Route 101's StartBirchRescue,
// whose only way back to the town crosses the scene's own tiles) runs it in a session of its own before day 1 and stops there
async function scenePart(t, d) {
  const var0 = Number(await lua(d.B, `coop.client.save:var(${SC.var[0]})`));
  if (SC.warp) await warpVia(d.B, ...SC.warp, { adv: (n) => d.step(n) }); // a hack's scene room, reached by warp
  await setVar(d.B, ...SC.var);
  for (const [dir, n] of SC.path) await d.walk(d.B, dir, n);
  const from = d.B.logs.length;
  await d.walk(d.B, STEP, 1); await d.step(90);
  t.check(`(1) alone, the one-time story scene does not start and B is stepped back to (${BX},${BY}) (story kind, notice)`,
    (await pos(d.B)).x === BX && (await pos(d.B)).y === BY && (await idle(d.B)) && (await boxb(d.B, 'BLOCKED_KIND')) === 2
    && d.B.hasLog(msgAny(['note.together_on', 'note.together_at']), from),
    `${posStr(await pos(d.B))}, kind ${await boxb(d.B, 'BLOCKED_KIND')}, blocks ${await box(d.B, 'BLOCKED_COUNT')}`);
  const off = await d.walk(d.B, OPP[STEP], 1);
  // away along the way it came
  const away = DXY[0] ? off.y === BY && (off.x - BX) * -DXY[0] > 0 : off.x === BX && (off.y - BY) * -DXY[1] > 0;
  t.check('(1) and B walks away the way it came', away, posStr(off));
  if (SC.apart) return;
  for (const [dir, n] of SC.back ?? [['DOWN', 10 - off.y], ['LEFT', 7], ['UP', 1]]) { if (dir === 'x' || dir === 'y') await leg(d.B, dir, n); else await d.walk(d.B, dir, n); } // 'x'/'y': to that coordinate
  await setVar(d.B, SC.var[0], SC.reset ?? var0); // back as it was (reset: the value Emerald's run always wrote)
}

// The ground ball's script: A starts it; BALL.key answers the rest
const ballKeys = () => { let n = 0; return BALL.key ? { key: async () => (n++ === 0 ? KEY.A : KEY[BALL.key]) } : {}; };

// The next day: A from the Littleroot state at (group, map, a), B continues its save; then A hosts and B joins
async function nextDay(states, sav, [group, map, a]) {
  const d = await Duo.start({ stateA: states.littleroot, savB: sav });
  try {
    const back = await continueGame(d, d.B);
    if (back < 0) throw new Error('B does not get back into its saved game');
    for (const f of SOLO.flags ?? []) await setFlag(d.A, f); // the story stage the route needs (SOLO.flags)
    await warpVia(d.A, group, map, a[0], a[1], { adv: (n) => d.step(n) });
    await d.connect();
    await d.until(() => synced(d), { max: 900 });
    await d.step(120);
  } catch (x) { await d.close(); throw x; }
  return d;
}

export default async function (t, states) {
  mkdirSync(SAV, { recursive: true });

  // ==== (1) story "together": B alone ===================================================================================
  const sav1 = join(SAV, 'together.sav');
  rmSync(sav1, { force: true });
  if (SC?.apart) {
    const d0 = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try { await alone(d0, d0.B); await scenePart(t, d0); } finally { await d0.close(); }
  }
  let d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot, savB: sav1 });
  let day1;
  try {
    const inRoom = await alone(d, d.B);
    t.check('(1) B plays alone: its own room, no partner', inRoom >= 0 && (await lua(d.B, 'coop.client.partner_present')) === 'false', `${inRoom} frames`);

    if (SC && !SC.apart) await scenePart(t, d);
    else if (!SC) t.note(`(1) the one-time story scene part is not run on this game: ${SOLO.sceneWhy}`);

    // the ground item (Emerald: Route 102, the Potion's Poke Ball at (11,15), tall grass at (6-8,15))
    for (const f of SOLO.flags ?? []) await setFlag(d.B, f); // the story stage the route needs
    await warpVia(d.B, BALL.group, BALL.map, ...BALL.a, { adv: (n) => d.step(n) });
    await givePokemon(d.B, SOLO.mon); // one point short of level 6
    const p0 = await own(d.B);
    await tap(d, d.B, KEY[BALL.face]);
    await runScript(d, d.B, ballKeys());
    const potion = (await own(d.B)) - p0;
    t.check(`(1) alone, B picks up its own ${THING}`,
      potion === 1 && !(await objActive(d.B, BALL_LID)) && (await lua(d.B, `coop.client.save:flag(${POTION_FLAG})`)) === '1', `Potions ${potion}`);

    const lv0 = await level(d.B), x0 = await exp(d.B);
    for (const [dir, n] of SOLO.grass.legs) await (dir === 'x' || dir === 'y' ? leg(d.B, dir, n) : go(d.B, dir, n)); // x/y: to that tile
    const sway = [SOLO.grass.sway, OPP[SOLO.grass.sway]];
    let fought = false;
    for (let i = 0; i < 60 && !fought; i++) {
      await walk(d.B, sway[i % 2], 3);
      if (!(await inOverworld(d.B))) { fought = true; await win(d.B); }
    }
    if (SOLO.noExp) { // A game: no experience from battles by default (SOLO.noExp says why); the battle is still won alone
      t.check(`(1) alone, a wild battle (the original 1v1) is won by B; no experience, as the game itself: ${SOLO.noExp}`,
        fought && (await inOverworld(d.B)) && (await d.B.r8(A.gBattleOutcome)) === 1 && (await level(d.B)) === lv0 && (await exp(d.B)) === x0, `battle ${fought}, outcome ${await d.B.r8(A.gBattleOutcome)}; level ${lv0} -> ${await level(d.B)}, exp ${x0} -> ${await exp(d.B)}`);
    } else t.check('(1) alone, a wild battle (the original 1v1) gives B its experience and a level', fought && (await level(d.B)) > lv0 && (await exp(d.B)) > x0,
      `battle ${fought}; level ${lv0} -> ${await level(d.B)}, exp ${x0} -> ${await exp(d.B)}`);

    // a one-time trainer (Emerald: local id 4 at (8,7)): walk up to him through the grass and talk to him
    const c0 = await box(d.B, 'BLOCKED_COUNT');
    for (const [dir, to] of SOLO.trainer.legs) await leg(d.B, dir, to);
    const at = await pos(d.B);
    await tap(d, d.B, KEY[SOLO.trainer.face]);
    await tap(d, d.B, KEY.A, 4, 60);
    await d.step(60);
    t.check('(1) alone, the one-time trainer does not battle B (trainer kind, B keeps control)',
      at.x === SOLO.trainer.at[0] && at.y === SOLO.trainer.at[1] && (await inOverworld(d.B)) && (await idle(d.B)) && (await box(d.B, 'BLOCKED_COUNT')) > c0 && (await boxb(d.B, 'BLOCKED_KIND')) === 1,
      `${posStr(at)}; blocks ${c0} -> ${await box(d.B, 'BLOCKED_COUNT')}, kind ${await boxb(d.B, 'BLOCKED_KIND')}`);

    const saved = await saveAlone(d, d.B);
    day1 = { potion: await own(d.B), level: await level(d.B), exp: await exp(d.B), pos: await pos(d.B) };
    t.check('(1) alone, B saves natively (no partner seen: the original save)', saved && existsSync(sav1) && statSync(sav1).size > 0,
      `status ${await d.B.r16(A.gSaveAttemptStatus)}; ${JSON.stringify(day1)}`);
  } finally { await d.close(); }

  // ---- the next day: A next to the Poké Ball, B continues and joins
  d = await nextDay(states, sav1, [BALL.group, BALL.map, BALL.a]);
  try {
    t.check(`(1) next day: B is back where it saved, with its ${THING} and its level`, (await pos(d.B)).x === day1.pos.x && (await pos(d.B)).y === day1.pos.y &&
      (await own(d.B)) === day1.potion && (await level(d.B)) === day1.level && (await exp(d.B)) === day1.exp,
      `B ${posStr(await pos(d.B))}, ${THING} ${await own(d.B)}, level ${await level(d.B)}, exp ${await exp(d.B)}`);
    t.check(`(1) the join merge leaves the ${THING === 'Potion' ? 'Potion' : 'ball'}'s flag and its ball alone in A's game (items belong to each player)`,
      (await lua(d.A, `coop.client.save:flag(${POTION_FLAG})`)) === '0' && (await objActive(d.A, BALL_LID)) && !d.A.hasLog(new RegExp(`object ${BALL_LID} removed`)),
      `flag A ${await lua(d.A, `coop.client.save:flag(${POTION_FLAG})`)}`);
    const a0 = await own(d.A);
    await tap(d, d.A, KEY[BALL.face]);
    const ran = await runScript(d, d.A, ballKeys());
    await d.step(60);
    t.check(`(1) A takes its own ${THING}; B keeps its one`, ran > 0 && (await own(d.A)) - a0 === 1 && (await own(d.B)) === day1.potion,
      `script ${ran}; ${THING} A ${a0} -> ${await own(d.A)}, B ${await own(d.B)}`);
    const [sa, sb] = [await shared(d.A), await shared(d.B)];
    t.check('(1) both games hold the same shared flags and vars', sa === sb, `difference A vs B: ${diff(sa, sb)}`);
  } finally { await d.close(); }

  // ==== (2) story "individual": B alone goes on with the story ===========================================================
  const sav2 = join(SAV, 'individual.sav');
  rmSync(sav2, { force: true });
  d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot, savB: sav2 });
  try {
    await alone(d, d.B);
    await d.B.lua('coop.client:set_rule("free_mode", true)');
    await d.until(async () => (await boxb(d.B, 'GATE_CLOSED')) === 0, { max: 300 });
    await warpVia(d.B, GIFT.group, GIFT.map, ...GIFT.a, { adv: (n) => d.step(n) }); // the giver's place (Emerald: the Cutter's house; he is at (7,5))
    const from = d.B.logs.length;
    if (GIFT.wanders ?? PLACE.solo) await faceNpc(d, d.B); // a giver who wanders: talk when he is next to B
    else await tap(d, d.B, KEY.UP);
    await runScript(d, d.B);
    await d.step(60);
    t.check('(2) individual, alone: the Cutter gives B HM01 and nothing is delivered to A',
      (await bagCount(d.B, HM01)) === 1 && d.B.hasLog(new RegExp(`not delivered \\(each player gets their own\\): type 1, ${HM01}\\b`), from),
      `HM01 ${await bagCount(d.B, HM01)}; ${d.B.logs.slice(from).filter((l) => /deliver/.test(l)).join(' / ') || 'no log'}`);
    const saved = await saveAlone(d, d.B);
    t.check('(2) B saves alone', saved, `status ${await d.B.r16(A.gSaveAttemptStatus)}`);
  } finally { await d.close(); }

  d = await nextDay(states, sav2, [GIFT.group, GIFT.map, GIFT.b]);
  try {
    await d.step(300);
    const got = d.A.logs.filter((l) => /partner delivery|story item/.test(l));
    t.check('(2) next day: no delivery, but the story A now shares gives it HM01 (the Cutter\'s flag came with it); B keeps its own',
      (await bagCount(d.A, HM01)) === 1 && got.length === 1 && new RegExp(`story item: ${HM01} -> 0`).test(got[0]) && (await bagCount(d.B, HM01)) === 1,
      `HM01 A ${await bagCount(d.A, HM01)}, B ${await bagCount(d.B, HM01)}; A: ${got.join(' / ') || 'nothing'}`);
    const [sa, sb] = [await shared(d.A), await shared(d.B)];
    t.check('(2) both games hold the same shared flags and vars (B\'s story is not undone)', sa === sb && sb.length > 0,
      `difference A vs B: ${diff(sa, sb)}`);
  } finally { await d.close(); }
}
