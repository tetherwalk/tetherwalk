// SPDX-License-Identifier: GPL-3.0-or-later

// both-reopen-without-save: a pair closes BOTH apps without anyone having used START > SAVE, and comes back.
//   (1) A new pair takes its first joint checkpoint; both walk away from it.
//   (2) Both apps close. Both open again with a blank flash (no saved game on either device), host and join at the title screen,
//       and both players press START. FireRed, LeafGreen and Radical Red start NEW GAME by themselves (no main menu): both games
//       load the joint checkpoint and are back where it was.
// A game that shows its main menu without a save (Emerald) does not start by itself: (2) only checks that the menu stays.
import { Duo, checkpointsOn, savedOnDisk } from '../lib/duo.mjs';
import { Emu, KEY, LUA_MAIN } from '../lib/emu.mjs';
import { pos, posStr, inOverworld } from '../lib/game.mjs';
import { sym } from '../lib/addr.mjs';
import { synced, joint, lua } from './joint-save.mjs';

export const title = 'joint checkpoints: both apps closed with no in-game save, both back: the latest joint checkpoint is loaded';
export const unlocked = true;

const newest = (e) => lua(e, '(function() local c = coop.client; local d = c.cp and c.cp_pair and c.cp.idx.pairs[c.cp_pair]; return d and d.auto[1] and d.auto[1].id or "" end)()');
const where = async (e) => Number(await lua(e, 'coop.client.screen.stage or 0'));
const autoNew = async (e) => (await lua(e, '(coop.client.screen.I.menu or {}).auto == true')) === 'true';
const same = (p, q) => p && q && p.group === q.group && p.map === q.map && p.x === q.x && p.y === q.y;
const LOADS = /checkpoint: both games load (\S+)/;
const said = (e, from) => e.logs.slice(from).map(String).filter((l) => /checkpoint:/.test(l)).join(' / ') || '-';

async function reopen(d, old) {
  d.net.cut(old); // the app closes: its sockets die at once
  await old.close();
  const e = await Emu.start({ name: old.name, scripts: [LUA_MAIN] }); // no sav given: a blank flash, nothing saved on this device
  await e.lua('require("lib.partner").APART = false; return "ok"');
  d.ports.set(e, await d.net.portFor(e));
  return e;
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot, checkpoints: false });
  try {
    // Invented setup: Radical Red's bench state was made with an in-game save and still says so (gSaveAttemptStatus = 1). Left
    // there, each game counts it as a save made alone, newer than a checkpoint taken within the same second. Nobody saved here.
    for (const e of [d.A, d.B]) await e.w16(sym('gSaveAttemptStatus'), 0);
    await Promise.all([checkpointsOn(d.A), checkpointsOn(d.B)]);
    // ---- (1) the pair's first checkpoint, then both walk away from it
    await d.connect();
    await d.until(() => synced(d), { max: 600 });
    const first = await d.until(async () => (await newest(d.A)) !== '' && (await newest(d.A)) === (await newest(d.B)), { max: 900 });
    const id = await newest(d.A);
    const atA = await pos(d.A), atB = await pos(d.B);
    t.check('a new pair: the first checkpoint is taken in both games', first >= 0 && id !== '', `checkpoint ${id}; A ${posStr(atA)}, B ${posStr(atB)}`);
    await d.walk(d.A, 'LEFT', 2);
    await d.walk(d.B, 'DOWN', 2);
    const movedA = await pos(d.A), movedB = await pos(d.B);
    t.check('both walked away from the checkpoint, and nobody saved', !same(movedA, atA) && !same(movedB, atB) &&
      (await joint(d.A)) === 0 && (await joint(d.B)) === 0,
      `A ${posStr(movedA)}, B ${posStr(movedB)}; joint save A ${await joint(d.A)}, B ${await joint(d.B)}`);

    // ---- (2) both apps close and open again
    d.A = await reopen(d, d.A);
    d.B = await reopen(d, d.B);
    await d.step(120); // the boot screens
    await checkpointsOn(d.A, { keep: true, saved: false }); // as the portal says it: no saved game on the device
    await checkpointsOn(d.B, { keep: true, saved: false });
    const auto = await autoNew(d.A);
    const fromA = d.A.logs.length;
    await d.connect();
    await d.step(240);
    t.check('both joined again before entering the game, with no saved game on either device',
      !(await inOverworld(d.A)) && !(await inOverworld(d.B)) && !savedOnDisk(d.A.sav) && !savedOnDisk(d.B.sav),
      `screen stage A ${await where(d.A)}, B ${await where(d.B)}; checkpoint on file A ${await newest(d.A)}, B ${await newest(d.B)}`);
    const loaded = () => d.A.logs.slice(fromA).map(String).some((l) => LOADS.test(l));
    // both press START until their title screen is left (or, on a game that starts by itself, the load is ordered)
    for (let i = 0; i < 20 && !loaded(); i++) {
      const press = [];
      for (const e of [d.A, d.B]) if (!(await inOverworld(e)) && (await where(e)) < 4) press.push(e);
      for (const e of press) await e.keys(KEY.START);
      await d.step(6);
      for (const e of press) await e.keys(0);
      await d.step(84);
    }
    if (!auto) {
      await d.step(300);
      t.check('this game shows its main menu without a save: it does not start a new game by itself',
        (await where(d.A)) === 4 && (await where(d.B)) === 4 && !loaded(),
        `screen stage A ${await where(d.A)}, B ${await where(d.B)}; ${said(d.A, fromA)}`);
      return;
    }
    const back = await d.until(async () => (await inOverworld(d.A)) && (await inOverworld(d.B)), { max: 2400 });
    await d.step(120);
    const inA = await inOverworld(d.A), inB = await inOverworld(d.B);
    const pA = inA ? await pos(d.A) : null, pB = inB ? await pos(d.B) : null;
    t.check('both games load the joint checkpoint by themselves',
      loaded() && back >= 0 && (await newest(d.A)) === id && (await newest(d.B)) === id,
      `${back} frames; screen stage A ${await where(d.A)}, B ${await where(d.B)}; newest A ${await newest(d.A)}, B ${await newest(d.B)} (want ${id}); ${said(d.A, fromA)}`);
    t.check('both are back where the checkpoint was', same(pA, atA) && same(pB, atB),
      `A ${pA ? posStr(pA) : 'not in the game'} (checkpoint ${posStr(atA)}); B ${pB ? posStr(pB) : 'not in the game'} (checkpoint ${posStr(atB)})`);
  } finally { await d.close(); }
}
