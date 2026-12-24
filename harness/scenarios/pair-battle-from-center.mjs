// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-from-center: a trainer battles both players while the partner is on the ground floor of a Pokemon Center. That floor
// runs the game's own wireless task (InitUnionRoom), which used to live on into the battle and take its link: both games ended on
// "Communication error... turn the power OFF and ON". A walks into the trainer's sight and B goes into the center at a swept moment
// around A's request, from "the battle starts as soon as the floor is on screen" to "B has been standing there for a while".
// Every run must connect the two games; the first one is fought to its end, both must be back in the world, and the floor must work for
// B as ever: the game has its wireless task again, the nurse heals, the PC opens and the way to the upper floor leads there.
// Invented memory setup: each player's Pokemon, and B's trip to the center (a warp instead of the walk).
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, MON, inOverworld, giveOwn, pos, setRule, posStr, PLAYER_PARTY, PLAYER_PARTY_COUNT, faceNpc } from '../lib/game.mjs';
import { FAMILY, PLACE } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';

export const title = 'a pair battle starts while the partner is in a Pokemon Center (the wireless task of its ground floor)';
export const unlocked = true;

const PAIR = PLACE.pair;
const CENTER = FAMILY === 'emerald' ? [2, 2] : [5, 4]; // Oldale Town / Viridian City
const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[57, 15]], ...PAIR?.strong };
// frames between B's warp and A's request: the warp takes about 45 to show the floor, the task about 80 to reach its listening state
const LEADS = [40, 45, 50, 55, 60, 70, 80, 100, 160];
// LEADS=50,60 runs only those (to look at one)
const leads = process.env.LEADS ? process.env.LEADS.split(',').map(Number) : LEADS;
// the floor's tiles, the same in every town of its game: in front of the nurse and of the PC, and the one beside the escalator (entered from its right)
const FLOOR = { nurse: [7, 4], pc: [FAMILY === 'emerald' ? 10 : 11, 2], up: [2, 6] };
const UNMET = 420; // the game gives up 300 frames after opening the link
// B's "choose 3" screen: the first three (A opens the slot's menu, A enters it), then CONFIRM
const PICK = [KEY.A, KEY.A, KEY.DOWN, KEY.A, KEY.A, KEY.DOWN, KEY.A, KEY.A, KEY.A];
const state = (e) => e.lua('return tostring(coop.client.pair.state)');
const asked = (e) => e.lua('return tostring(coop.client.pb_request ~= nil or coop.client.pair.state ~= nil)').then((s) => s === 'true');
const free = async (e) => (await inOverworld(e)) && (await e.r8(A.sLockFieldControls)) === 0 && (await state(e)) === 'nil';

const enter = (e) => e.lua(`local mb = require("lib.mailbox"); local base = mb.ADDR + mb.OFF.FOLLOW
  local b = string.pack("<BBBBI2I2BB", 0x39, ${CENTER[0]}, ${CENTER[1]}, 0xFF, 7, 6, 0x27, 0x02)
  for k = 1, #b do coop.client.env.mem.write8(base + k - 1, b:byte(k)) end
  coop.client.box:send({ cmd = mb.CMD.SCENE, go = base })`);

// B walks to a tile of the center's floor, both games going on (every way used here is clear: along row 5, then up or down)
async function go(d, e, [x, y]) {
  const p0 = await pos(e), map = `${p0.group}:${p0.map}`;
  for (const [tx, ty] of [[null, 5], [x, 5], [x, y]]) {
    for (let i = 0; i < 40; i++) {
      const p = await pos(e);
      if (!p || `${p.group}:${p.map}` !== map) return;
      const dx = tx === null ? 0 : tx - p.x, dy = ty - p.y;
      if (!dx && !dy) break;
      await e.keys(KEY[dx ? (dx > 0 ? 'RIGHT' : 'LEFT') : dy > 0 ? 'DOWN' : 'UP']); await d.step(10);
      await e.keys(0); await d.step(12);
    }
  }
}

// The state of the floor's wireless task (3: listening, as when a player walks in), -1 without it
async function wireless(e) {
  if (!A.Task_InitUnionRoom || !A.gTasks) return null;
  for (let i = 0; i < 16; i++) {
    const at = A.gTasks + i * 0x28;
    if ((await e.r8(at + 4)) && (await e.r32(at)) === (A.Task_InitUnionRoom | 1)) return e.r8((await e.r32(A.sWirelessLinkMain)) + 0x14);
  }
  return -1;
}

// What B can do on the floor after the battle
async function floorWorks(d, B) {
  const r = {};
  await d.step(120);
  r.wireless = await wireless(B);
  const press = async (key, until, max = 150) => {
    for (let i = 0; i < max && !(await until()); i++) { await B.keys(key); await d.step(4); await B.keys(0); await d.step(12); }
    return until();
  };
  const face = async () => { await B.keys(KEY.UP); await d.step(6); await B.keys(0); await d.step(16); };
  // in together mode the escalator, and Radical Red's scene of the first visit, wait for the partner (the mod's own rule, with or
  // without a battle): what B can do alone is looked at in free mode
  await setRule(d, 'free_mode', true); await d.step(60);
  await press(KEY.B, () => free(B));
  await go(d, B, FLOOR.nurse); r.walked = posStr(await pos(B)); await face();
  await B.w16(PLAYER_PARTY + MON.hp, 1);
  r.healed = await press(KEY.A, async () => (await B.r16(PLAYER_PARTY + MON.hp)) > 1);
  await press(KEY.B, () => free(B));
  await go(d, B, FLOOR.pc); await face();
  r.pc = await press(KEY.A, async () => !(await free(B)), 6);
  await press(KEY.B, () => free(B));
  r.pcAt = posStr(await pos(B));
  await go(d, B, FLOOR.up);
  await B.keys(KEY.LEFT); await d.step(20); await B.keys(0); await d.step(300);
  const p = await pos(B);
  r.up = posStr(p);
  r.upstairs = p?.group === CENTER[0] && p?.map !== CENTER[1] && (await free(B));
  return r;
}

// One battle. warpAt: the frame B goes into the center (null: B stays beside A). Returns { ask: the frame of A's request, met }
// stuck: B's game never finds its wireless task listening, so it never asks it to end; then the battle is cancelled and asked for again
// late: the cancel comes after the game's own link error screen in A's game (it was up for good, or the world came back frozen).
// The game puts that screen up 300 frames into the wait in the English editions and FireRed, but 480 in the translated Emeralds, so
// there the mod's "partner left the battle" rule (600 frames) would cancel first: it is pushed back to 900 for this case.
async function start(states, warpAt, { mons = 1, fight = false, stuck = false, late = false } = {}) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  const r = { ask: -1, met: false, at: '', back: null };
  try {
    await d.connect();
    for (const e of [d.A, d.B]) await giveOwn(e, strong);
    // Radical Red: the aide of Viridian's center talks on each player's first visit (var 0x513B at 0) and would hold B, who presses
    // nothing here; the scene is counted as seen
    if (PLACE.extVars) for (const e of [d.A, d.B]) await e.w16(PLACE.extVars + (0x513B - 0x5000) * 2, 1);
    if (mons > 1) {
      const one = await d.B.rr(PLAYER_PARTY, MON.bytes);
      for (let k = 1; k < mons; k++) for (let i = 0; i < MON.bytes; i++) await d.B.w8(PLAYER_PARTY + k * MON.bytes + i, one[i]);
      await d.B.w8(PLAYER_PARTY_COUNT, mons);
    }
    if (PAIR.sight) { await teleport(d, d.B, ...PAIR.sight.b); await teleport(d, d.A, ...PAIR.sight.at); }
    const listening = (v) => d.B.lua(`local u = require("lib.pair").UNION_ROOM; local was = u.LISTENING; u.LISTENING = ${v}; return tostring(was)`);
    const home = await pos(d.B);
    const was = stuck ? await listening(0xFF) : null;
    if (late) {
      await d.B.lua('require("lib.pair").ROOM_WAIT = 1e9; return ""');
      for (const e of [d.A, d.B]) await e.lua('require("lib.pair").STUCK_FRAMES = 900; return ""');
    }
    const walk = (PAIR.sight?.walk ?? PLACE.trainer.sight).flatMap(([dir, n]) => Array(n * 16).fill(KEY[dir]));
    let battle = -1, menu = -1, began = false;
    for (let f = 0; f < 2400 && !(!stuck && battle >= 0 && f - battle > UNMET); f++) {
      if (f === warpAt) await enter(d.B);
      const going = r.ask >= 0;
      if (!going && (await asked(d.A))) r.ask = f;
      if (stuck && going) {
        const none = (await state(d.B)) === 'nil' && (await state(d.A)) === 'nil';
        if (!none) began = true;
        else if (began) { r.cancelled = f - r.ask; break; }
        if ((await d.A.r32(A.gMain)) === 0) r.error = true; // the link error screen empties callback1
      }
      const press = f % 18 < 4;
      await d.A.keys(f < walk.length ? walk[f] : press && !going ? KEY.A : 0);
      if (menu < 0 && (await state(d.B)) === 'menu_in') menu = f + 90; // the screen takes keys a little after it opens
      const at = f - menu, key = menu >= 0 && at >= 0 && at % 26 < 4 ? PICK[Math.floor(at / 26)] : undefined;
      await d.B.keys(key ?? 0);
      await d.step(1);
      if (battle < 0 && (await state(d.A)) === 'battle' && (await state(d.B)) === 'battle') { battle = f; r.at = `B at ${posStr(await pos(d.B))}`; }
      if (battle >= 0 && (await d.A.r8(A.gReceivedRemoteLinkPlayers)) && (await d.B.r8(A.gReceivedRemoteLinkPlayers))) { r.met = true; break; }
    }
    r.battle = battle >= 0;
    if (stuck && r.cancelled) {
      await d.A.keys(0); await d.B.keys(0);
      for (let n = 0; n < 60 && !((await free(d.A)) && (await free(d.B))); n++) { await d.step(4); for (const e of [d.A, d.B]) if (!(await free(e))) await e.keys(KEY.B); await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(16); }
      r.back = (await free(d.A)) && (await free(d.B));
      r.wireless = await wireless(d.B);
      await listening(was);
      if (r.back) {
        await d.B.lua('require("lib.pair").ROOM_WAIT = 300; return ""');
        // together: this trainer takes no challenge with the partner in another map, so B comes back to A's side
        await teleport(d, d.B, home.group, home.map, home.x, home.y);
        await faceNpc(d, d.A);
      }
      for (let n = 0; n < 200 && !r.again; n++) {
        await d.A.keys((await asked(d.A)) ? 0 : KEY.A); await d.step(4); await d.A.keys(0); await d.step(14);
        r.again = !!(await d.A.r8(A.gReceivedRemoteLinkPlayers)) && !!(await d.B.r8(A.gReceivedRemoteLinkPlayers));
      }
    }
    if (fight && r.met) {
      for (let n = 0; n < 900 && !((await free(d.A)) && (await free(d.B))); n++) {
        for (const e of [d.A, d.B]) if (!(await free(e))) await e.keys(KEY.A);
        await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
      }
      r.back = (await free(d.A)) && (await free(d.B));
      if (r.back) r.floor = await floorWorks(d, d.B);
    }
  } finally { await d.close(); }
  return r;
}

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  const near = await start(states, null);
  t.check('(control) B beside A: the battle connects', near.met && near.ask > 0, JSON.stringify(near));
  if (!(near.ask > 0)) return;
  let bad = 0;
  for (const lead of leads) {
    const r = await start(states, near.ask - lead, { fight: lead === leads[0] });
    if (!r.met) bad++;
    t.check(`B goes into the center ${lead} frames before the request: both games connect`, r.met, JSON.stringify(r));
    if (r.back !== null) t.check(`... and after the battle both are back in the world`, r.back, JSON.stringify(r));
    if (r.floor) {
      const f = r.floor, all = JSON.stringify(f);
      if (f.wireless !== null) t.check("... the center's own wireless task runs again", f.wireless === 3, all);
      t.check('... B walks to the nurse and is healed', f.healed, all);
      t.check('... B opens the PC', f.pc, all);
      t.check('... B goes to the upper floor', f.upstairs, all);
    }
  }
  for (const late of A.Task_InitUnionRoom ? [false, true] : []) {
    const r = await start(states, near.ask - 100, { stuck: true, late }), all = JSON.stringify(r);
    t.check(`the wireless task never ends: the battle is cancelled in both games ${late ? "after A's link error screen" : 'and A never sees the link error screen'}`, !r.met && r.cancelled > 0 && !!r.error === late, all);
    t.check('... both are free in the world', r.back === true, all);
    t.check('... and once it ends as usual, asking again connects both games', r.again === true, all);
  }
  const menu = await start(states, near.ask - 100, { mons: 4 });
  if (!menu.met) bad++;
  t.check('B has four Pokemon and chooses three of them inside the center: both games connect', menu.met, JSON.stringify(menu));
  t.note(`${bad} of ${leads.length + 1} battles did not connect`);
}
