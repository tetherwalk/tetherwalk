// SPDX-License-Identifier: GPL-3.0-or-later

// old-checkpoint-refused: checkpoints of another build that would give a broken game are refused in both
// games, cleanly and once. Each round: both apps reopen on this build, continue their game (the boot state), walk away and join.
//   (0) A pair on an older build (cd250b07) takes its first joint checkpoint. A's game with the START menu open and B's game in
//       the middle of a story scene (Littleroot Town's trigger, as shared-story-scenes) are kept aside, then both apps close.
//   (1) A's checkpoint file is replaced by the START menu game (not free in the overworld). The host's check before the load
//       refuses it: neither game changes, each player sees the refusal once, both walk on, and a new checkpoint follows.
//   (2) The new checkpoint is made one of a build without the fingerprint and B's file is replaced by the mid-scene game.
//       A's own check passes; B's game loads it, finds a script running, comes back as it was and refuses it: A's game is never
//       touched, each player sees the refusal once.
//   (3) The newest checkpoint is made one of another mailbox layout: refused unloaded in both, each player told once.
//   (4) B's app reopens and joins again: none of the refused checkpoints is offered or loaded again, nobody is told again.
// Invented setup (it does not exist in the game): the checkpoint files and index entries edited between runs, standing for the
// builds that would write them; VAR_LITTLEROOT_TOWN_STATE written in both games as in shared-story-scenes.
import { REC } from '../lib/addr.mjs';
import { copyFileSync } from 'node:fs';
import { join } from 'node:path';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr } from '../lib/game.mjs';
import { synced, lua } from './joint-save.mjs';
import { msgRe } from '../lib/msg.mjs';
import { PLACE, sym } from '../lib/addr.mjs';
import { oldLua, pairOn, reopen, bothUpdated, newest, quiet, idle, same, count, entriesOf, cps } from './old-checkpoint-loads.mjs';

export const title = 'checkpoints across builds: one that would give a broken game (a menu, a scene, another mailbox) is refused in both, once';

const tap = async (d, e, key, hold = 4, after = 0) => { await e.keys(KEY[key]); await d.step(hold); await e.keys(0); await d.step(after); };
const SH = PLACE.sharedScene;

// The Emerald setup of the mid-scene game: Littleroot Town's trigger (shared-story-scenes), B near A. old-checkpoint-refused-hacks passes its own for the hacks.
async function emeraldScene(d) {
  const { sceneStart } = await import('./shared-story-scenes.mjs'); // Emerald's story names: imported here so the hacks, which lack them, can import this file
  await sceneStart(d, true);
  await d.step(60);
  await tap(d, d.A, SH?.step ?? 'UP', 18, 0);
}

// `commit`: the build that takes the first checkpoint; `scene(d)`: puts B's game in the middle of a script (kept aside by (0))
export async function run(t, states, commit = 'cd250b07', scene = emeraldScene) {
  const refused = msgRe('note.cp_old_refused'), loadedMsg = msgRe('note.cp_loaded');
  const loaded = { test: (l) => loadedMsg.test(l) || /of another build migrated/.test(l) }; // a game that did load one
  // ---- (0) the old build's checkpoint, a START menu game and a mid-scene game
  const d = await pairOn(states, [oldLua(commit)]);
  try {
    await d.connect();
    await d.until(() => synced(d), { max: 600 });
    const first = await d.until(async () => (await newest(d.A)) !== '' && (await newest(d.A)) === (await newest(d.B)), { max: 1200 });
    const id0 = await newest(d.A);
    const aside = (e, n) => join(e.dir, n);
    await tap(d, d.A, 'START', 4, 40);
    const menu = await d.A.r8(A.sLockFieldControls);
    await d.A.lua(`return tostring(coop.client.env.state_save([==[${aside(d.A, 'menu.ss')}]==]))`);
    await tap(d, d.A, 'B', 4, 40);
    await scene(d);
    const inScene = await d.until(async () => !(await idle(d.B)), { max: 120 });
    await d.step(60);
    await d.B.lua(`return tostring(coop.client.env.state_save([==[${aside(d.B, 'scene.ss')}]==]))`);
    t.check('(0) the old build: a checkpoint in both, then A in the START menu and B in a story scene, kept aside',
      first >= 0 && id0 !== '' && menu !== 0 && inScene >= 0, `${first} frames, ${id0}; A's field lock in the menu ${menu}; B's scene after ${inScene} frames`);
    const menuSs = aside(d.A, 'menu.ss'), sceneSs = aside(d.B, 'scene.ss');

    // ---- (1) A's file: the START menu game. The host's check refuses it before anything loads.
    let r = await bothUpdated(d, states, { editA: (idx, dir) => copyFileSync(menuSs, join(dir, `${id0}.ss`)) });
    let done = await d.until(async () => count(d.A, refused, r.from.A) >= 1 && count(d.B, refused, r.from.B) >= 1 && (await quiet(d)), { max: 1800 });
    await d.step(120);
    let pA = await pos(d.A), pB = await pos(d.B);
    t.check('(1) a checkpoint whose game is in a menu: refused, each player told once',
      done >= 0 && count(d.A, refused, r.from.A) === 1 && count(d.B, refused, r.from.B) === 1 && !d.A.hasLog(loaded, r.from.A) && !d.B.hasLog(loaded, r.from.B),
      `${done} frames; told A ${count(d.A, refused, r.from.A)} B ${count(d.B, refused, r.from.B)}; loaded A ${d.A.hasLog(loaded, r.from.A)} B ${d.B.hasLog(loaded, r.from.B)}`);
    t.check('(1) neither game changed: both are where they had walked, and walk on',
      same(pA, r.walkedA) && same(pB, r.walkedB) && !d.A.crashed && !d.B.crashed && (await walks(d)),
      `A ${posStr(r.walkedA)} -> ${posStr(pA)}; B ${posStr(r.walkedB)} -> ${posStr(pB)}`);
    const id1w = await d.until(async () => {
      const a = await newest(d.A);
      return a !== '' && a !== id0 && a === (await newest(d.B)) && (await quiet(d));
    }, { max: 2400 });
    const id1 = await newest(d.A);
    t.check('(1) a new checkpoint of this build follows in both games', id1w >= 0, `${id1w} frames; A ${id1}, B ${await newest(d.B)}`);

    // ---- (2) the new checkpoint as one of a build without the fingerprint, B's file the mid-scene game. B's game refuses it.
    const legacy = (idx) => { for (const e of entriesOf(idx, id1)) delete e.fp; };
    r = await bothUpdated(d, states, { editA: legacy, editB: (idx, dir) => { legacy(idx); copyFileSync(sceneSs, join(dir, `${id1}.ss`)); } });
    done = await d.until(async () => count(d.A, refused, r.from.A) >= 1 && count(d.B, refused, r.from.B) >= 1 && (await quiet(d)), { max: 1800 });
    await d.step(120);
    pA = await pos(d.A); pB = await pos(d.B);
    t.check('(2) a checkpoint whose game is mid-scene in B: B\'s game refuses it, each player told once, A\'s game never loads it',
      done >= 0 && count(d.A, refused, r.from.A) === 1 && count(d.B, refused, r.from.B) === 1 && !d.A.hasLog(/of another build migrated/, r.from.A),
      `${done} frames; told A ${count(d.A, refused, r.from.A)} B ${count(d.B, refused, r.from.B)}; B: ${d.B.logs.slice(r.from.B).filter((l) => /could not load the save|refused/.test(l)).join(' | ').slice(0, 300)}`);
    t.check('(2) neither game changed: B came back as it was, both walk on',
      same(pA, r.walkedA) && same(pB, r.walkedB) && !d.A.crashed && !d.B.crashed && (await idle(d.B)) && (await walks(d)),
      `A ${posStr(r.walkedA)} -> ${posStr(pA)}; B ${posStr(r.walkedB)} -> ${posStr(pB)}`);
    const id2w = await d.until(async () => {
      const a = await newest(d.A);
      return a !== '' && a !== id1 && a !== id0 && a === (await newest(d.B)) && (await quiet(d));
    }, { max: 2400 });
    const id2 = await newest(d.A);

    // ---- (3) the newest checkpoint as one of another mailbox layout: refused unloaded
    const moved = (idx) => { for (const e of entriesOf(idx, id2)) if (e.fp) e.fp.m = '00000000'; };
    r = await bothUpdated(d, states, { editA: moved, editB: moved });
    done = await d.until(async () => count(d.A, refused, r.from.A) >= 1 && count(d.B, refused, r.from.B) >= 1 && (await quiet(d)), { max: 1800 });
    await d.step(120);
    pA = await pos(d.A); pB = await pos(d.B);
    t.check('(3) a checkpoint of another mailbox layout: refused unloaded in both, each player told once',
      id2w >= 0 && done >= 0 && count(d.A, refused, r.from.A) === 1 && count(d.B, refused, r.from.B) === 1 &&
      !d.A.hasLog(loaded, r.from.A) && !d.B.hasLog(loaded, r.from.B) && same(pA, r.walkedA) && same(pB, r.walkedB),
      `${id2} after ${id2w} frames; ${done} frames; told A ${count(d.A, refused, r.from.A)} B ${count(d.B, refused, r.from.B)}; A ${posStr(pA)} B ${posStr(pB)}`);

    // ---- (4) B joins again: nothing refused comes back
    const code = r.code;
    await d.until(() => quiet(d), { max: 900 });
    const fromA = d.A.logs.length;
    const nb = await reopen(d, 'B', { state: states.littleroot });
    await d.step(60);
    const fromB = nb.logs.length;
    await nb.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(nb)})`);
    const back = await d.until(async () => (await lua(d.A, 'coop.client.partner_present')) === 'true' && (await quiet(d)), { max: 1800 });
    await d.step(300);
    const again = new RegExp(`checkpoint: both games load (${id0}|${id1}|${id2})\\b`);
    const ca = await cps(d.A), cb = await cps(nb);
    const marked = (c) => [id0, id1, id2].every((i) => !c.auto.some((e) => e.id === i) || c.auto.find((e) => e.id === i).x === true);
    t.check('(4) B joins again: no refused checkpoint is offered or loaded again, nobody is told again',
      back >= 0 && count(d.A, refused, fromA) === 0 && count(nb, refused, fromB) === 0 && !d.A.hasLog(again, fromA) &&
      marked(ca) && marked(cb),
      `${back} frames; told A ${count(d.A, refused, fromA)} B ${count(nb, refused, fromB)}; loads ${d.A.logs.slice(fromA).filter((l) => /both games load/.test(l)).join(' | ')}; ` +
      `A ${ca.auto.map((e) => `${e.id}${e.x ? ' x' : ''}`).join(', ')} | B ${cb.auto.map((e) => `${e.id}${e.x ? ' x' : ''}`).join(', ')}`);
  } finally { await d.close(); }
}

// The pinned past build predates the Radical Red port (no checkpoints in its Lua): old-checkpoint-hacks and old-checkpoint-refused-hacks pin their own builds
export function skip() {
  return REC.id === 'rr41' ? `old-checkpoint-refused pins cd250b07, before the ${REC.id} port; old-checkpoint-hacks and old-checkpoint-refused-hacks cover it` : undefined;
}

// Plain FireRed pins no Littleroot trigger (shared-story-scenes is not ported to it): there B is put in the middle of a script by old-checkpoint-refused-hacks's talk scene
// (this build already carries the FireRed data). Emerald and its languages keep the Littleroot scene.
async function sceneForRecord() {
  try { sym('LittlerootTown_EventScript_GoSaveBirchTrigger'); return emeraldScene; } catch { return (await import('./old-checkpoint-refused-hacks.mjs')).talkScene; }
}

export default async (t, states) => run(t, states, 'cd250b07', await sceneForRecord());

// Both walk one tile (A left, B down; on a map with a wall there, the other way) and move
async function walks(d) {
  const a0 = await pos(d.A), b0 = await pos(d.B);
  let a1 = await d.walk(d.A, 'LEFT', 1), b1 = await d.walk(d.B, 'DOWN', 1);
  if (same(a1, a0)) a1 = await d.walk(d.A, 'RIGHT', 1);
  if (same(b1, b0)) b1 = await d.walk(d.B, 'UP', 1);
  return !same(a1, a0) && !same(b1, b0);
}
