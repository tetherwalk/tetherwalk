// SPDX-License-Identifier: GPL-3.0-or-later

// reset-without-saving: one player resets without saving. Both saved together in the Cutter's house (joint save 1, from B's start
// menu); then A gets HM01 from the Cutter (one scene in both games: B's own script gives B theirs) and walks a tile. B resets the console and picks
// CONTINUE: B's game is back at joint save 1, so A's game goes back too ("Back to the last save you made with your
// partner.", then the title screen, CONTINUE). Both end at joint save 1: no HM01 in either bag, A where it saved. When A talks
// to the Cutter again, each gets HM01 exactly once.
import { KEY } from '../lib/emu.mjs';
import { pos, posStr, bagCount, runScript, cb2, inOverworld, faceNpc } from '../lib/game.mjs';
import { bothAt, SCENE_GIFT } from './shared-hm-tm-key-items.mjs';
import { step, last, UI } from './pair-trade.mjs';
import { synced, joint, lua, tap, saveFromMenu } from './joint-save.mjs';
import { fn, titleCb2 } from '../lib/addr.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'one player resets without saving: both go back to their last joint save; nothing duplicated or lost';
export const unlocked = true;

const CUTTER = SCENE_GIFT, HM01 = CUTTER?.item; // HM01 from a story NPC (shared-hm-tm-key-items's: the Cutter, the SS Anne captain; a game's fisherman)
export const skip = () => (CUTTER ? undefined : 'this game has no story NPC gift (harness/lib/addr.mjs PLACE.gifts)');
const TITLE_CB2 = titleCb2; // the title screen (per ROM: lua/data/<id>/intro.lua)

// From a reset: the title screen, START, then A on CONTINUE (the first option with a save), until the overworld
export async function continueGame(d, e) {
  const at = await d.until(async () => (await cb2(e)) === TITLE_CB2, { max: 6000 });
  if (at < 0) return -1;
  await d.step(120);
  await tap(d, e, KEY.START, 4, 60);
  for (let i = 0; i < 5; i++) {
    await tap(d, e, KEY.A, 4, 120);
    const ok = await d.until(() => inOverworld(e), { max: 600 });
    if (ok >= 0) { await d.step(600); return at + ok; } // FireRed is in the overworld before the loaded position is: let it settle
  }
  return -1;
}

export default async function (t, states) {
  const d = await bothAt(states, CUTTER.group, CUTTER.map, CUTTER.a, CUTTER.b); // the giver's house; he is at the tile A faces
  try {
    await d.until(() => synced(d), { max: 600 });
    const saved = await saveFromMenu(d, d.B);
    const a0 = await pos(d.A);
    t.check('joint save 1 from B\'s start menu, A at the Cutter', saved.frames >= 0 && (await joint(d.A)) === 1 && (await joint(d.B)) === 1,
      `${saved.frames} frames; joint save A ${await joint(d.A)}, B ${await joint(d.B)}; A ${posStr(a0)}`);

    const f = d.A.logs.length;
    await faceNpc(d, d.A); // the Cutter wanders: talk when he is next to A
    await runScript(d, d.A, { also: d.B, wait: () => d.A.hasLog(/starts in both games/, f) }); // the Cutter is a shared scene: its menus wait for both answers
    await d.until(async () => (await bagCount(d.B, HM01)) === 1, { max: 600 });
    // the scene put B's sprite on the free tile beside A (lock-step: both on the asker's tile): A walks to whichever side is free
    let a1 = a0;
    for (const dir of ['LEFT', 'RIGHT', 'DOWN']) { a1 = await d.walk(d.A, dir, 1); if (a1.x !== a0.x || a1.y !== a0.y) break; }
    t.check('after the save A gets HM01 (B too) and walks a tile', (await bagCount(d.A, HM01)) === 1 && (await bagCount(d.B, HM01)) === 1 && (a1.x !== a0.x || a1.y !== a0.y),
      `HM01 A ${await bagCount(d.A, HM01)}, B ${await bagCount(d.B, HM01)}; A ${posStr(a1)}`);

    // B resets without saving and loads joint save 1
    const fromA = d.A.logs.length;
    await d.B.reset();
    const bBack = await continueGame(d, d.B);
    const told = await d.until(async () => (await step(d.A))?.ui === UI.SAY && (await lua(d.A, 'coop.client.must_reload')) === 'true', { max: 1200 });
    t.check('B resets and picks CONTINUE; A\'s game says it goes back to the last joint save',
      bBack >= 0 && told >= 0 && d.A.hasLog(msgRe('note.cp_peer_back'), fromA),
      `B back ${bBack}, A told ${told}; A ${await lua(d.A, 'coop.client.trade.s and coop.client.trade.s.role')}`);
    // A on the text until the game resets (the text may still be printing)
    for (let i = 0; i < 30 && (await inOverworld(d.A)); i++) {
      if ((await step(d.A))?.ui === UI.SAY) await tap(d, d.A, KEY.A);
      await d.step(20);
    }
    const aBack = await continueGame(d, d.A);
    const both = await d.until(async () => (await synced(d)) && (await lua(d.A, 'coop.client.trade.s')) === 'nil' &&
      (await lua(d.B, 'coop.client.trade.s')) === 'nil', { max: 1800 });
    await d.until(async () => (await joint(d.A)) === 1 && (await joint(d.B)) === 1 && (await synced(d)), { max: 1800 }); // FireRed: the partner's own load can still be running
    await d.step(300); // nothing may come late
    const a2 = await pos(d.A);
    t.check('A resets to the title and picks CONTINUE: both together again at joint save 1',
      aBack >= 0 && both >= 0 && (await joint(d.A)) === 1 && (await joint(d.B)) === 1 && (await lua(d.A, 'coop.client.must_reload')) === 'false',
      `A back ${aBack}, together ${both}; joint save A ${await joint(d.A)}, B ${await joint(d.B)}; A ${await last(d.A)}, B ${await last(d.B)}`);
    t.check('both games are as they were saved: no HM01 in either bag, A where it saved',
      (await bagCount(d.A, HM01)) === 0 && (await bagCount(d.B, HM01)) === 0 && a2.x === a0.x && a2.y === a0.y && a2.map === a0.map,
      `HM01 A ${await bagCount(d.A, HM01)}, B ${await bagCount(d.B, HM01)}; A ${posStr(a2)} (saved at ${posStr(a0)})`);

    // nothing lost: the Cutter gives HM01 again, once to each
    const fromB = d.B.logs.length;
    const f2 = d.A.logs.length;
    await faceNpc(d, d.A); // the Cutter wanders: talk when he is next to A
    await runScript(d, d.A, { also: d.B, wait: () => d.A.hasLog(/starts in both games/, f2) }); // the Cutter is a shared scene: its menus wait for both answers
    const got = await d.until(async () => (await bagCount(d.B, HM01)) === 1, { max: 600 });
    await d.step(300);
    const recv = d.B.logs.slice(fromB).filter((l) => /partner delivery/.test(l));
    t.check('A talks to the Cutter again: HM01 exactly once in each bag',
      got >= 0 && (await bagCount(d.A, HM01)) === 1 && (await bagCount(d.B, HM01)) === 1 && recv.length === 0,
      `HM01 A ${await bagCount(d.A, HM01)}, B ${await bagCount(d.B, HM01)}; B: ${recv.join(' / ') || 'nothing'}`);
  } finally { await d.close(); }
}
