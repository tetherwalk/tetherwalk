// SPDX-License-Identifier: GPL-3.0-or-later

// story-invitation: a player alone at a story moment invites the partner,
// who is guided there by the indicator, and the scene starts in both games once they are together.
//   (1) A steps on Littleroot Town's trigger at (11,1) with B far away (4,9). The scene is blocked as before, and B gets the
//       invitation for Littleroot Town; B's indicator waits for Go. After Go it shows an arrow and the zone. B walks near (11,5),
//       where A is on B's screen, so the indicator hides. A steps on the trigger again, the scene starts in both games, and the
//       invitation is cleared on both sides.
//   (2) The same block, with B's indicator set to "never": after Go there is still no indicator. A walks away and the invitation
//       is cleared on both sides, each with its notice.
//   (3) B's indicator set to "always" while A goes into the house: the zone is still Littleroot Town and the arrow points at the
//       door A went in by (the escape warp at SaveBlock1 +0x24, the tile in front of the door, that A's client sends).
// Invented setup (it does not exist in the game): VAR_LITTLEROOT_TOWN_STATE = 1 written in both games, as in shared-story-scenes.
// A game with its own one-time scene in PLACE.sharedScene: A is warped
// there (invented setup) while B stays in Littleroot Town; B is invited to that zone (SH.zone), walks near by the same warp, A walks
// away the way out of the scene's tiles (SH.away) and (3) runs from a fresh start in the town.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, setVar, goTo, warpVia } from '../lib/game.mjs';
import { VAR_LITTLEROOT_TOWN_STATE } from '../lib/boot.mjs';
import { sym, hex8, ZONE_LITTLEROOT, PLACE } from '../lib/addr.mjs';
import { msgRe, playerName } from '../lib/msg.mjs';

export const title = 'story invitation: the partner is invited, guided by the indicator, and the scene starts in both';

const partnerAvatarFollows = playerName(1), storyFlagsShared = playerName(2); // the partner's name in the ROM's language (note.player)
const SH = PLACE.sharedScene; // undefined on Emerald: Littleroot Town's trigger at (11,1)
const SCENE = SH ? null : sym('LittlerootTown_EventScript_GoSaveBirchTrigger');
const ZONE = SH?.zone ?? ZONE_LITTLEROOT, STEP = SH?.step ?? 'UP', BACK = SH ? SH.back : [11, 2], ARROW = SH?.arrow ?? 2;
const STATUS = A.sGlobalScriptContextStatus;
const tap = async (d, e, key, hold = 4, after = 0) => { await e.keys(KEY[key]); await d.step(hold); await e.keys(0); await d.step(after); };
const scenePtr = async (e) => Number(await e.lua('return coop.client.box:u32("SCENE_PTR")'));
// What the portal would draw: "in:Player 1:Littleroot Town:false|Player 1:Littleroot Town:2" (invite | hint), "-" for none
const view = (e) => e.lua(`local v = coop.client.view or {}; local i, h = v.invite, v.hint
  return (i and ((i.out and "out" or "in") .. ":" .. (i.who or "") .. ":" .. (i.zone or "") .. ":" .. tostring(i.go)) or "-") .. "|" ..
    (h and (h.who .. ":" .. h.zone .. ":" .. tostring(h.dir)) or "-")`);
async function route(d, who, steps) { let p; for (const [dir, n] of steps) p = await d.walk(who, dir, n); return p; }

// Both in Littleroot Town with the trigger armed, A at (11,2) under it, B at (4,9): 7 tiles from it, off A's screen
async function start(states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  await d.connect(); await d.step(30);
  if (SH) {
    // the log window starts before the walk: a game that runs may be stepped back on the way already (shared-story-scenes)
    d.sceneFrom = d.A.logs.length;
    await setVar(d.A, ...SH.var); await setVar(d.B, ...SH.var);
    await warpVia(d.A, ...SH.warp, { adv: (n) => d.step(n) }); await route(d, d.A, SH.path);
  } else {
    await setVar(d.A, VAR_LITTLEROOT_TOWN_STATE, 1); await setVar(d.B, VAR_LITTLEROOT_TOWN_STATE, 1);
    await route(d, d.A, [['DOWN', 1], ['RIGHT', 7], ['UP', 8]]);
  }
  await d.step(60);
  return d;
}

// A steps on (11,1) alone: blocked, and the invitation reaches B
async function blocked(d) {
  const fromA = d.sceneFrom ?? d.A.logs.length;
  await d.walk(d.A, STEP, 1);
  await d.until(async () => (await view(d.B)).startsWith('in:'), { max: 180 });
  return fromA;
}

export default async function (t, states) {
  // ---- (1) invited, guided, together
  let d = await start(states);
  try {
    const fromA = await blocked(d);
    const va = await view(d.A), vb = await view(d.B);
    t.check('A alone at the trigger: the scene is blocked as before and A waits for Player 2', (await pos(d.A)).x === BACK[0] && (await pos(d.A)).y === BACK[1]
      && d.A.hasLog(msgRe('note.together_on'), fromA) && va.startsWith(`out:${story-flags-shared}`), `A ${posStr(await pos(d.A))}; A ${va}`);
    t.check('B is invited to Littleroot Town, and in "invite" mode the indicator waits for Go', vb === `in:${partner-avatar-follows}:${ZONE}:false|-`, `B ${vb}`);
    const fromA2 = d.A.logs.length;
    await d.walk(d.A, STEP, 1); // the same moment again: no second invitation
    await d.step(60);
    t.check('one invitation per moment: a second try sends nothing new', !d.A.hasLog(/story invitation sent/, fromA2), d.A.logs.slice(fromA2).join(' / '));
    await d.B.lua('coop.client:invite_answer(true)');
    await d.step(10);
    const go = await view(d.B);
    t.check(`Go: B's indicator shows Player 1, the zone and the arrow (${ARROW}${ARROW === 2 ? ': up and to the right' : ''})`, go === `in:${partner-avatar-follows}:${ZONE}:true|${partner-avatar-follows}:${ZONE}:${ARROW}`, `B ${go}`);
    if (SH) { await warpVia(d.B, ...SH.warp, { adv: (n) => d.step(n) }); await route(d, d.B, SH.near); } // B a few tiles from A
    else await route(d, d.B, [['DOWN', 1], ['RIGHT', 7], ['UP', 5]]); // (11,5): A at (11,2) is on B's screen
    await d.step(10);
    const near = await view(d.B);
    t.check('B walks near: A is on the screen and the indicator hides, the invitation stays', near === `in:${partner-avatar-follows}:${ZONE}:true|-`, `B ${posStr(await pos(d.B))} ${near}`);
    const fromB = d.B.logs.length;
    await tap(d, d.A, STEP, 18, 0);
    // the scene's pointer: Emerald's symbol, or (SH) whatever A's game started, which B's must match
    const want = async () => SCENE ?? await scenePtr(d.A);
    const started = await d.until(async () => (await d.B.r8(STATUS)) !== 2 && (await scenePtr(d.B)) === (await want()) && (await want()) !== 0, { max: 150 });
    await d.step(10);
    const end = [await view(d.A), await view(d.B)], ptr = await want();
    t.check('together at the trigger: the scene starts in both games (the shared-scene start)', started >= 0 && ptr !== 0 && (await scenePtr(d.A)) === ptr
      && d.B.hasLog(new RegExp(`story lock-step: ${hex8(ptr)} starts in both games`), fromB), `B started after ${started} frames (0x${ptr.toString(16)})`);
    t.check('the scene started: the invitation is cleared on both sides', end[0] === '-|-' && end[1] === '-|-', `A ${end[0]}, B ${end[1]}`);
  } finally { await d.close(); }

  // ---- (2) "never", then A walks away
  d = await start(states);
  try {
    await d.B.lua('coop.client:set_hint_mode("never")');
    await blocked(d);
    await d.B.lua('coop.client:invite_answer(true)');
    await d.step(10);
    const never = await view(d.B);
    t.check('"never": after Go there is no indicator, only the invitation', never === `in:${partner-avatar-follows}:${ZONE}:true|-`, `B ${never}`);
    if (SH) { // Route 101's grass stops A 5 tiles north of the scene, inside the default 6: a smaller together_tiles (host rule, set up for the test) keeps "away" reachable
      const ok = await d.A.lua('return tostring((coop.client:set_rule("together_tiles", 3)))');
      const got = await d.until(async () => (await d.B.lua('return tostring(coop.client:_rules().together_tiles)')) === '3', { max: 300 });
      if (ok !== 'true' || got < 0) throw new Error(`rule together_tiles = 3: set ${ok}, reaches B ${got >= 0}`);
    }
    const fromA = d.A.logs.length, fromB = d.B.logs.length;
    await d.walk(d.A, SH?.away ?? 'DOWN', 8); // 8 tiles from the moment
    await d.step(20);
    const away = [await view(d.A), await view(d.B)];
    t.check('A walks away: cleared on both sides, each with its notice', away[0].startsWith('-|') && away[1] === '-|-'
      && d.A.hasLog(msgRe('note.invite_away_me'), fromA) && d.B.hasLog(msgRe('note.invite_away_them'), fromB),
      `A ${posStr(await pos(d.A))} ${away[0]}, B ${away[1]}`);

    // ---- (3) "always", A in the house: the arrow points at its door (SH: A is on the route, so both start again in the town)
    if (SH) { // B one tile west of the door, as on Emerald (the bench state puts B on the door's tile)
      await d.close(); d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot }); await d.connect(); await d.step(30);
      if ((await pos(d.B)).x === 5) await d.walk(d.B, 'LEFT', 1);
    }
    await d.B.lua('coop.client:set_hint_mode("always")');
    await goTo(d.A, 5, 9, { maxSteps: 20 });
    await d.A.keys(KEY.UP);
    await d.until(async () => (await pos(d.A))?.group !== 0, { max: 300 });
    await d.A.keys(0);
    await d.step(60);
    const sb1 = await d.A.r32(A.gSaveBlock1Ptr);
    const esc = [await d.A.r8(sb1 + 0x24), await d.A.r8(sb1 + 0x25), await d.A.r16(sb1 + 0x28), await d.A.r16(sb1 + 0x2a)];
    const anchor = await d.B.lua('local a = coop.client.remote and coop.client.remote.anchor; return a and (a.group .. ":" .. a.map .. " (" .. a.x .. "," .. a.y .. ")") or "-"');
    const house = await view(d.B);
    t.check('SaveBlock1 +0x24 is the escape warp: the tile in front of the door A went in by (0:9 (5,9))', esc.join(',') === '0,9,5,9', `A ${posStr(await pos(d.A))}; escape warp ${esc.join(',')}`);
    t.check('"always", A in the house: B sees Littleroot Town and an arrow to the door (B at (4,9), the door tile (5,9): to the right)',
      anchor === '0:9 (5,9)' && house === `-|${partner-avatar-follows}:${ZONE_LITTLEROOT}:4`, `anchor ${anchor}; B ${posStr(await pos(d.B))} ${house}`);
  } finally { await d.close(); }
}
