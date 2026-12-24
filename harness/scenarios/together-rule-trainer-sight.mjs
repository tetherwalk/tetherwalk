// SPDX-License-Identifier: GPL-3.0-or-later

// together-rule-trainer-sight: "together" rule. With the partner far away, an undefeated trainer does not see the player and a one-time story scene does
// not start: the player is stepped back off the trigger tile and can walk away; with the partner
// nearby, they do. A defeated trainer is never blocked.
import { join } from 'node:path';
import { Duo } from '../lib/duo.mjs';
import { LOCAL, KEY } from '../lib/emu.mjs';
import { A, pos, posStr, cb2, setFlag, setVar, warpVia, givePokemon } from '../lib/game.mjs';
import { fn, PLACE } from '../lib/addr.mjs';
import { msgAny } from '../lib/msg.mjs';

export const title = 'together rule (trainer and one-time scene, far and near)';
// runs on a record that is not playable yet too, under the bench-only unlock (harness/run.mjs)
export const unlocked = true;

// the active game's trainer and scene (lib/addr.mjs PLACE): Emerald's Calvin on Route 102 and Littleroot Town's (11,1);
// FireRed's Youngster Ben on Route 3 and Oak's trigger at Pallet Town's north exit (12,1)
const T = PLACE.trainer, SC = PLACE.scene;
const CALVIN_FLAG = T.flag;                // TRAINER_FLAGS_START (0x500) + the trainer's id; BLOCKED_ARG must be the same
const [SX, SY] = SC?.tile ?? [0, 0];
const OPP = { LEFT: 'RIGHT', RIGHT: 'LEFT', UP: 'DOWN', DOWN: 'UP' };
const AWAY = T.sight.map(([dir, n]) => [OPP[dir], n]).reverse(); // out of the line of sight, the way it came
const NOTICE_TRAINER = msgAny(['note.trainer_together', 'note.trainer_at']);
const NOTICE_SCENE = msgAny(['note.together_on', 'note.together_at']);

const box = async (e, n) => Number(await e.lua(`return coop.client.box:u32("${n}")`));
const boxb = async (e, n) => Number(await e.lua(`return coop.client.box:u8("${n}")`));
const scriptRunning = async (e) => (await e.r32(A.sGlobalScriptContextStatus)) !== 2; // 2 = script context shut down
// a game whose trainers only engage a player with a Pokémon (Radical Red, CFRU: the boot's new game has none): both hosts get one
const lead = async (d) => { if (PLACE.trainer.needsMon) for (const e of [d.A, d.B]) await givePokemon(e); };
const snap = async (e) => `${posStr(await pos(e))} gate=${await boxb(e, 'GATE_CLOSED')} blocks=${await box(e, 'BLOCKED_COUNT')} kind=${await boxb(e, 'BLOCKED_KIND')} arg=0x${(await box(e, 'BLOCKED_ARG')).toString(16)} script=${await scriptRunning(e) ? 'active' : 'off'}`;
const shot = (e, n) => e.shot(join(LOCAL, 'shots', `together-rule-trainer-sight-${n}.png`));

async function route(d, who, steps) { let p; for (const [dir, n] of steps) p = await d.walk(who, dir, n); return p; }

export default async function (t, states) {
  // ---- trainer (Calvin, Route 102) with the partner far away (B in Littleroot Town: another map)
  let d = await Duo.start({ stateA: states.route102, stateB: states.littleroot });
  try {
    await d.connect(); await lead(d); await d.step(60);
    t.check('gate closed with the partner on another map', (await boxb(d.A, 'GATE_CLOSED')) === 1, await snap(d.A));
    const from = d.A.logs.length;
    await route(d, d.A, T.sight);                       // enters the trainer's line of sight
    await d.step(60);
    const s1 = await snap(d.A);
    await shot(d.A, 'calvin-far');
    t.check(`${T.name} does not see A: no script starts and A keeps control`, !(await scriptRunning(d.A)) && (await cb2(d.A)) === fn('CB2_Overworld'), s1);
    t.check(`BLOCKED_ARG = 0x500 + ${T.name}'s id (0x${CALVIN_FLAG.toString(16).toUpperCase()}) and kind trainer`, (await box(d.A, 'BLOCKED_ARG')) === CALVIN_FLAG && (await boxb(d.A, 'BLOCKED_KIND')) === 1, s1);
    const c1 = await box(d.A, 'BLOCKED_COUNT');
    t.check('BLOCKED_COUNT goes up with the block', c1 > 0, `BLOCKED_COUNT=${c1}`);
    t.check('notice in the log: can only be battled with the partner nearby', d.A.hasLog(NOTICE_TRAINER, from), d.A.logs.slice(from).find((l) => NOTICE_TRAINER.test(l)) ?? 'no notice');
    await d.step(900); // standing in his sight well past the time a notice may come again
    const said = () => d.A.logs.slice(from).filter((l) => NOTICE_TRAINER.test(l)).length;
    t.check('standing in his sight, the notice is said once', said() === 1, `said ${said()} times`);
    // leaves the line of sight and re-enters: another block
    await route(d, d.A, AWAY); await d.step(30);
    await route(d, d.A, T.sight); await d.step(30);
    const c2 = await box(d.A, 'BLOCKED_COUNT');
    t.check('on re-entering his line of sight BLOCKED_COUNT goes up again', c2 > c1, `${c1} -> ${c2}`);
    await d.step(200);
    t.check('and the notice is said again', said() === 2, `said ${said()} times`);
  } finally { await d.close(); }

  // ---- the same trainer with the partner nearby (B on the same route, 3 tiles away)
  d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect(); await lead(d); await d.step(60);
    t.check('gate open with the partner nearby', (await boxb(d.A, 'GATE_CLOSED')) === 0, await snap(d.A));
    await route(d, d.A, T.sight);
    await d.step(60);
    const s = await snap(d.A);
    await shot(d.A, 'calvin-near');
    t.check(`with B nearby ${T.name} does see A: his script starts and A is stopped`, (await scriptRunning(d.A)) && (await pos(d.A)).x === T.stopX && (await box(d.A, 'BLOCKED_COUNT')) === 0, s);
  } finally { await d.close(); }

  // ---- arriving on a map right in front of the trainer (a map change removes the patch for an instant: the gate cannot stay open)
  d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await lead(d); await d.step(60);
    const from = d.A.logs.length;
    await warpVia(d.A, T.group, T.map, ...T.arrive, { adv: (n) => d.step(n) });   // appears right in the trainer's line of sight
    await d.step(150);
    const s = await snap(d.A);
    await shot(d.A, 'calvin-arrival');
    t.check(`on arriving on the route in front of ${T.name} with B far away, ${T.name} does not see A (the patch returns on the first world frame)`, !(await scriptRunning(d.A)) && (await box(d.A, 'BLOCKED_COUNT')) > 0 && (await boxb(d.A, 'BLOCKED_KIND')) === 1, s);
    t.check('no "Patch not loaded" notices on the way', !d.A.hasLog(msgAny(['note.patch_fail', 'note.patch_overworld', 'note.patch_unsupported']), from));
    // without a room the game is the original: after coop.leave() the gate opens and Calvin sees A again
    await d.A.lua('coop.leave()');
    await d.step(30);
    await route(d, d.A, AWAY); await d.step(30);
    await route(d, d.A, T.sight); await d.step(60);
    const s2 = await snap(d.A);
    t.check(`after coop.leave() (no room) the gate opens and ${T.name} does see A: the game is the original`, (await boxb(d.A, 'GATE_CLOSED')) === 0 && (await scriptRunning(d.A)), s2);
  } finally { await d.close(); }

  // ---- talking to Calvin from the side (outside his line of sight), with the partner far and near
  for (const near of [false, true]) {
    d = await Duo.start({ stateA: states.route102, stateB: near ? states.route102 : states.littleroot });
    try {
      await d.connect(); await lead(d); await d.step(60);
      await route(d, d.A, T.talk);                                  // beside the trainer, facing him
      await d.step(60);
      const p = await pos(d.A);
      const c00 = await box(d.A, 'BLOCKED_COUNT');
      await d.step(60);
      const c0 = await box(d.A, 'BLOCKED_COUNT');
      await d.A.press(KEY.A, 4, 4);
      let seen = 0;
      for (let i = 0; i < 40; i++) { await d.step(2); if (await scriptRunning(d.A)) seen++; }
      await shot(d.A, near ? 'calvin-talk-near' : 'calvin-talk-far');
      const c1 = await box(d.A, 'BLOCKED_COUNT'), e1 = `${posStr(p)}; BLOCKED_COUNT at rest ${c00} -> ${c0}, after pressing A ${c1}; script active in ${seen}/40 samples`;
      if (near) {
        t.check(`talking to ${T.name} with B nearby: the battle script does start`, seen > 0 && c1 === c0, e1);
      } else {
        await d.step(60);
        const moved = await d.walk(d.A, 'DOWN', 1);
        t.check(`talking to ${T.name} with B far away: the script is cancelled and A has control again (with B nearby the same gesture does start the script)`, seen === 0 && !(await scriptRunning(d.A)) && moved.y === p.y + 1, `${e1}; then walks to ${posStr(moved)}`);
      }
    } finally { await d.close(); }
  }

  // ---- already defeated trainer: never blocked
  d = await Duo.start({ stateA: states.route102, stateB: states.littleroot });
  try {
    await setFlag(d.A, CALVIN_FLAG);
    await d.connect(); await lead(d); await d.step(60);
    await route(d, d.A, T.sight); await d.step(60);
    const s = await snap(d.A);
    t.check(`defeated ${T.name} (flag set) is not blocked even if B is far away`, (await box(d.A, 'BLOCKED_COUNT')) === 0 && !(await scriptRunning(d.A)), s);
    t.note('repeatable trainers (rematch through the PokeNav) are not reachable in a freshly started game: not checked');
  } finally { await d.close(); }

  // ---- one-time story scene (Littleroot Town, tile (11,1) with VAR_LITTLEROOT_TOWN_STATE = 1); a game with no scene the
  // bench can reach yet says why and in which phase (PLACE.sceneWhy)
  if (!SC) t.note(`the one-time scene part is not run on this game: ${PLACE.sceneWhy}`);
  for (const near of SC ? [false, true] : []) {
    d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect(); await lead(d); await d.step(30);
      if (SC.var) await setVar(d.A, ...SC.var);
      await route(d, d.A, SC.path);                                        // the tile below the scene tile
      if (near) await route(d, d.B, SC.near);                              // B 4 tiles from the scene tile
      await d.step(60);
      const pre = await snap(d.A);
      const from = d.A.logs.length;
      await d.walk(d.A, 'UP', 1);                                          // the scene tile
      // far: the scene must not start, so a fixed look after 90 frames. Near: the lock-step stops it once (kind 4), B walks to A's tile and the
      // shared scene starts 72-90 frames later, by where the 80/30 network's jitter falls: a fixed 90 raced it (red 3 of 8 at seed 1), so wait for it
      if (near) await d.until(() => scriptRunning(d.A), { max: 600, step: 2 }); else await d.step(90);
      const s = await snap(d.A);
      await shot(d.A, near ? 'scene-near' : 'scene-far');
      if (!near) {
        t.check(`with B far away the scene at (${SX},${SY}) does not start (story kind, gate closed) and A is stepped back to (${SX},${SY + 1})`,
          (await pos(d.A)).x === SX && (await pos(d.A)).y === SY + 1 && !(await scriptRunning(d.A)) && (await boxb(d.A, 'BLOCKED_KIND')) === 2
          && (await box(d.A, 'BLOCKED_COUNT')) > 0 && (await d.A.r8(A.sLockFieldControls)) === 0, `${pre} -> ${s}`);
        t.check('notice in the log: together story mode, only together with the partner', d.A.hasLog(NOTICE_SCENE, from), d.A.logs.slice(from).find((l) => NOTICE_SCENE.test(l)) ?? 'no notice');
        const blocks = await box(d.A, 'BLOCKED_COUNT');
        for (let i = 0; i < 2 && (await box(d.A, 'BLOCKED_COUNT')) === blocks; i++) { await d.walk(d.A, 'UP', 1); await d.step(90); } // the first may only turn
        const again = await pos(d.A);
        const away = await d.walk(d.A, 'DOWN', 2);
        t.check('A cannot cross the tile (stepped back again) and walks away the way it came', (await box(d.A, 'BLOCKED_COUNT')) > blocks && again.y === SY + 1 && away.y > SY + 1 && !(await scriptRunning(d.A)),
          `after the second try ${posStr(again)}, then ${posStr(away)}`);
      } else {
        // the story lock-step stops the scene once (kind 4) and starts it again as a shared scene: what must not happen is the together gate (kind 2)
        t.check(`with B nearby the scene at (${SX},${SY}) starts (script active, never held by the together gate)`, (await scriptRunning(d.A)) && (await boxb(d.A, 'BLOCKED_KIND')) !== 2, `${pre} -> ${s}`);
      }
    } finally { await d.close(); }
  }
}
