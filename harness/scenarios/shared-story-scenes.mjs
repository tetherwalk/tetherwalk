// SPDX-License-Identifier: GPL-3.0-or-later

// shared-story-scenes: a one-time story scene that starts in one game starts in the partner's game
// too, and the box sync keeps both on the same box.
//   (1) A steps on Littleroot Town's trigger at (11,1) (VAR_LITTLEROOT_TOWN_STATE = 1, the scene together-rule-trainer-sight uses) with B 4 tiles away:
//       B's game starts the same script, both wait at the same boxes, A and B take turns pressing A and the other game follows,
//       both end free with the same shared flags and vars, and nothing is delivered.
//   (2) The same trigger with B far away (7 tiles): the scene does not start (together-rule-trainer-sight's "not together" behaviour: A is stepped
//       back to (11,2)) and B's game is not asked.
//   (3) A talks to the Cutter (Rustboro City) with B in the same house: B's game runs the Cutter's scene too, so each game's
//       own script gives HM01 once, and no delivery goes either way.
// Invented setup (it does not exist in the game): VAR_LITTLEROOT_TOWN_STATE written in both games for (1) and (2).
// A game whose Littleroot Town has no such trigger names its own one-time scene in PLACE.sharedScene (a game: Route 101's
// StartBirchRescue): both players are warped there (invented setup), A steps onto its tile, B nearby is on the same
// route; far away, B stays in the town; the scene is the same one-time story row in both games (the image has no Emerald symbol).
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, setVar, varGet, warpVia, bagCount } from '../lib/game.mjs';
import { VAR_LITTLEROOT_TOWN_STATE } from '../lib/boot.mjs';
import { bothAt } from './shared-hm-tm-key-items.mjs';
import { sym, hex8, K, PLACE } from '../lib/addr.mjs';
import { msgAny } from '../lib/msg.mjs';

export const title = 'shared scenes: a one-time scene starts in both games and both see the same boxes';

const SH = PLACE.sharedScene; // undefined on Emerald: Littleroot Town's trigger below
const SCENE = SH ? null : sym('LittlerootTown_EventScript_GoSaveBirchTrigger'); // LittlerootTown_EventScript_GoSaveBirchTrigger (story, one-time table)
const STEP = SH?.step ?? 'UP', BACK = SH ? SH.back : [11, 2];
// a story row of the image's one-time table (lua/data/<id>/onetime.lua, kind 2) at this address
const storyRow = (e, ptr) => e.lua(`for _, r in ipairs(require("data.onetime")) do if r[1] == ${ptr} then return tostring(r[3]) end end return "none"`);
const HM01 = K.ITEM_HM01; // 339 on Emerald, 682 on pokeemerald-expansion (per ROM: the data)
const STATUS = A.sGlobalScriptContextStatus;

const tap = async (d, e, key, hold = 4, after = 0) => { await e.keys(KEY[key]); await d.step(hold); await e.keys(0); await d.step(after); };
const idle = async (e) => (await e.r8(STATUS)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;
const seq = async (e) => Number(await e.lua('return coop.client.box:u32("SCENE_SEQ")'));
const scenePtr = async (e) => Number(await e.lua('return coop.client.box:u32("SCENE_PTR")'));
// the wait the screen sync sees in this game (its key), or '' when the game waits for nothing
const key = (e) => e.lua('local l = coop.client.screen.last; return l and l.ready and l.key or ""');
// the story both players share: shared flags that are set and shared vars that are not 0 (lib/flagpolicy.lua)
const shared = (e) => e.lua(`local c = coop.client; local pol = require("lib.flagpolicy")
  local f, v, out = c.save:flags_raw(), c.save:vars_raw(), {}
  for id = 0, pol.FLAGS_COUNT - 1 do if pol.flag(id) ~= 0 and (f:byte(id // 8 + 1) >> (id % 8)) & 1 == 1 then out[#out + 1] = id end end
  for i = 0, pol.VARS_COUNT - 1 do
    local x = v:byte(i * 2 + 1) | v:byte(i * 2 + 2) << 8
    if pol.var(i) and x ~= 0 then out[#out + 1] = "v" .. i .. "=" .. x end
  end
  return table.concat(out, ",")`);
const deliveries = (e, from) => e.logs.slice(from).filter((l) => /delivery/.test(l));
const stateVar = async (e) => (SH ? varGet(e, SH.var[0]) : e.r16((await e.r32(A.gSaveBlock1Ptr)) + 0x139c + VAR_LITTLEROOT_TOWN_STATE * 2));
// (1)/(2)'s start: the scene var in both games, A on the tile before the scene's and, when near, B a few tiles from it
export async function sceneStart(d, near) {
  if (!SH) {
    await setVar(d.A, VAR_LITTLEROOT_TOWN_STATE, 1); await setVar(d.B, VAR_LITTLEROOT_TOWN_STATE, 1);
    await route(d, d.A, [['DOWN', 1], ['RIGHT', 7], ['UP', 8]]);      // (11,2)
    if (near) await route(d, d.B, [['DOWN', 1], ['RIGHT', 7], ['UP', 5]]); // (11,5): 4 tiles from (11,1); else B stays at (4,9): 7 tiles
    return;
  }
  await setVar(d.A, ...SH.var); await setVar(d.B, ...SH.var);
  await warpVia(d.A, ...SH.warp, { adv: (n) => d.step(n) }); await route(d, d.A, SH.path);
  if (near) { await warpVia(d.B, ...SH.warp, { adv: (n) => d.step(n) }); await route(d, d.B, SH.near); } // else B stays in the town
}

export async function route(d, who, steps) { let p; for (const [dir, n] of steps) p = await d.walk(who, dir, n); return p; }

// Both games wait at the same box; A and B take turns pressing A once per box. Returns { boxes, followed, stuck }.
export async function playTogether(d) {
  let boxes = 0, followed = 0, stuck = '';
  for (let i = 0; i < 40; i++) {
    const f = await d.until(async () => {
      const ka = await key(d.A);
      return (ka !== '' && ka === (await key(d.B))) || ((await idle(d.A)) && (await idle(d.B)));
    }, { max: 900 }); // the item fanfare takes a while
    if ((await idle(d.A)) && (await idle(d.B))) break;
    if (f < 0) { stuck = `A ${await key(d.A) || '-'} | B ${await key(d.B) || '-'}`; break; }
    await d.step(30); // the text has finished printing in both
    const k = await key(d.A);
    if (k === '' || k !== (await key(d.B))) continue;
    const [me, other] = boxes % 2 === 0 ? [d.A, d.B] : [d.B, d.A];
    await tap(d, me, 'A');
    boxes++;
    if ((await d.until(async () => (await key(other)) !== k, { max: 120 })) >= 0) followed++;
  }
  return { boxes, followed, stuck };
}

export default async function (t, states) {
  // ---- (1) the trigger with B nearby
  let d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(30);
    await sceneStart(d, true);
    await d.step(60);
    const before = [await shared(d.A), await shared(d.B)];
    const sB0 = await seq(d.B), fromA = d.A.logs.length, fromB = d.B.logs.length;
    const at = `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`;
    await tap(d, d.A, STEP, 18, 0);                                    // A steps on (11,1)
    const started = await d.until(async () => (await d.B.r8(STATUS)) !== 2 && (await seq(d.B)) > sB0, { max: 120 });
    const ptr = SCENE ?? await scenePtr(d.A), row = SCENE ? '2' : await storyRow(d.A, ptr);
    t.check('A steps on the trigger and B\'s game starts the same script (no button pressed in B)', started >= 0 && !(await idle(d.A)) && row === '2'
      && (await scenePtr(d.A)) === ptr && (await scenePtr(d.B)) === ptr && d.B.hasLog(new RegExp(`story lock-step: ${hex8(ptr)} starts in both games`), fromB),
      `${at}; B started after ${started} frames; ptr A 0x${(await scenePtr(d.A)).toString(16)} B 0x${(await scenePtr(d.B)).toString(16)} (one-time row kind ${row})`);
    const k0 = await d.until(async () => { const ka = await key(d.A); return ka !== '' && ka === (await key(d.B)); }, { max: 400 });
    t.check('both games wait at the same first box', k0 >= 0, `A ${await key(d.A) || '-'} | B ${await key(d.B) || '-'}`);
    const r = await playTogether(d);
    t.check('either player advances a box and the other game advances it too (A and B take turns)', r.boxes >= 2 && r.followed === r.boxes && !r.stuck,
      `${r.boxes} boxes, the other followed ${r.followed}${r.stuck ? `; stuck at ${r.stuck}` : ''}`);
    await d.step(90); // the flags travel (SYNC_EVERY)
    const after = [await shared(d.A), await shared(d.B)];
    const st = [await stateVar(d.A), await stateVar(d.B)];
    t.check('the scene ends in both: controls free, the same shared flags and vars, the scene\'s var moved on in both',
      (await idle(d.A)) && (await idle(d.B)) && after[0] === after[1] && st[0] === st[1] && st[0] !== 1,
      `${SH ? `var 0x${(0x4000 + SH.var[0]).toString(16)}` : 'VAR_LITTLEROOT_TOWN_STATE'} A ${st[0]} B ${st[1]}; shared story ${after[0] === after[1] ? 'equal' : `A ${after[0]} | B ${after[1]}`} (before: ${before[0] === before[1] ? 'equal' : 'different'})`);
    t.check('nothing delivered either way and B did not send the scene back', deliveries(d.A, fromA).length === 0 && deliveries(d.B, fromB).length === 0
      && !d.A.hasLog(/ready for the partner's/, fromA), [...deliveries(d.A, fromA), ...deliveries(d.B, fromB)].join(' / ') || 'none');
    // (SH.free: a way out of the scene's own tiles; a game's DOWN steps onto the route's "don't leave me" trigger)
    const fd = SH?.free ?? 'DOWN', b0 = await pos(d.B), moved = await d.walk(d.B, fd, 1);
    t.check('B walks on its own afterwards', fd === 'DOWN' ? moved.y === b0.y + 1 : (moved.x !== b0.x || moved.y !== b0.y) && (await idle(d.B)),
      `${posStr(b0)} -> ${posStr(moved)}`);
  } finally { await d.close(); }

  // ---- (2) the same trigger with B far away: together-rule-trainer-sight's behaviour, and B's game is not asked
  d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(30);
    // from before the walk: a game that runs may already be stepped back on the
    // way to the tile before the scene's, and the notice is said once in NOTICE_EVERY
    const sB0 = await seq(d.B), fromA = d.A.logs.length;
    await sceneStart(d, false);
    await d.step(60);
    await d.walk(d.A, STEP, 1);
    await d.step(90);
    let bScript = false;
    for (let i = 0; i < 10; i++) { if ((await d.B.r8(STATUS)) !== 2) bScript = true; await d.step(6); }
    t.check('with B far away the scene does not start in A (notice) and B\'s game is not asked',
      (await pos(d.A)).x === BACK[0] && (await pos(d.A)).y === BACK[1] && (await idle(d.A)) && d.A.hasLog(msgAny(['note.together_on', 'note.together_at']), fromA)
      && !bScript && (await seq(d.B)) === sB0, `A ${posStr(await pos(d.A))} (idle ${await idle(d.A)}, notice ${d.A.hasLog(msgAny(['note.together_on', 'note.together_at']), fromA)}), B script seen ${bScript}, B scenes ${sB0} -> ${await seq(d.B)}`);
  } finally { await d.close(); }

  // ---- (3) a talk with a gift: the Cutter, B in the same house
  d = await bothAt(states, 11, 11, [7, 6], [3, 6]); // the Cutter is at (7,5)
  try {
    const n0 = [await bagCount(d.A, HM01), await bagCount(d.B, HM01)];
    const fromA = d.A.logs.length, fromB = d.B.logs.length;
    await tap(d, d.A, 'UP', 4, 16);
    await tap(d, d.A, 'A', 4, 0);
    const started = await d.until(async () => (await d.B.r8(STATUS)) !== 2, { max: 120 });
    const r = await playTogether(d);
    await d.step(120); // in case a delivery would come
    const n1 = [await bagCount(d.A, HM01), await bagCount(d.B, HM01)];
    t.check('A talks to the Cutter and B\'s game runs his scene too, box by box', started >= 0 && r.boxes >= 2 && r.followed === r.boxes && !r.stuck,
      `B started after ${started} frames; ${r.boxes} boxes, the other followed ${r.followed}${r.stuck ? `; stuck at ${r.stuck}` : ''}`);
    t.check('HM01 once in each bag, each from its own game\'s script: no delivery either way',
      n0[0] === 0 && n0[1] === 0 && n1[0] === 1 && n1[1] === 1 && deliveries(d.A, fromA).length === 0 && deliveries(d.B, fromB).length === 0,
      `before A ${n0[0]} B ${n0[1]}, after A ${n1[0]} B ${n1[1]}; ${[...deliveries(d.A, fromA), ...deliveries(d.B, fromB)].join(' / ') || 'no delivery'}`);
  } finally { await d.close(); }
}
