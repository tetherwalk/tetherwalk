// SPDX-License-Identifier: GPL-3.0-or-later

// clock-own-birch: where Professor Birch stands (VAR_BIRCH_STATE) is turned by each game's own clock, a day at a time, when a
// map is loaded. It is not story: shared, one player's days moved the other's Birch, and two games that caught up their days at
// different moments (one of them reloaded from a joint save) ended with different values.
// Pass = three days pass in the guest's game only: its own state moves by three and the host's stays; then two days pass for the
// host: it moves by two and the guest's stays.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { setVar, varGet, setFlag, goTo, pos, posStr } from '../lib/game.mjs';
import { A, FAMILY_BASE, HACK, PLACE, REC, inHome } from '../lib/addr.mjs';

export const title = 'each player\'s own clock turns their own Professor Birch';
export function skip() {
  if (HACK || FAMILY_BASE !== 'bpee') return `the daily clock and VAR_BIRCH_STATE are Emerald's; the active ROM is ${REC.id}`;
}

const DAYS = 0x40, BIRCH = 0x49, CLOCK_SET = 0x895; // var indices and FLAG_SYS_CLOCK_SET
const LOCAL_TIME_OFFSET = 0x98; // struct SaveBlock2 (pret)

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const { A: a, B: b } = d;
    // one map load: in through the home town's house door, or back out of it
    const load = async (e) => {
      const from = await pos(e);
      const moved = async () => { const q = await pos(e); return !!q && (q.group !== from.group || q.map !== from.map); };
      // the exit mat is at or next to the tile the door leaves the player on
      for (const dx of inHome(from) ? [0] : [0, 1, -1, 2]) {
        await goTo(e, inHome(from) ? PLACE.door[0] : from.x + dx, inHome(from) ? PLACE.door[1] : from.y, { maxSteps: 12 });
        await e.keys(inHome(from) ? KEY.UP : KEY.DOWN);
        const gone = await d.until(moved, { max: 400 });
        await e.keys(0);
        if (gone >= 0) break;
      }
      if (!(await moved())) throw new Error(`no map load from ${posStr(from)} (now ${posStr(await pos(e))}, partner ${posStr(await pos(e === a ? b : a))})`);
      await d.step(600);
    };
    // Ten days on the game's clock: its offset from the RTC (SaveBlock2 localTimeOffset.days) ten days back. The game's own update
    // then writes today's day number into VAR_DAYS; a day number ahead of it means "nothing to catch up"
    for (const e of [a, b]) {
      const off = (await e.r32(A.gSaveBlock2Ptr)) + LOCAL_TIME_OFFSET;
      await e.w16(off, ((await e.r16(off)) - 10) & 0xffff);
    }
    await setFlag(b, CLOCK_SET);
    await setVar(b, DAYS, 0);
    await load(b);
    const today = await varGet(b, DAYS);
    // off the doorstep, the host passes
    await goTo(b, PLACE.door[0], PLACE.door[1] + 2, { maxSteps: 12 });
    await goTo(b, PLACE.door[0] + 3, PLACE.door[1] + 2, { maxSteps: 12 });
    t.log?.(`doorstep: host ${posStr(await pos(a))}, guest ${posStr(await pos(b))}`);
    for (const e of [a, b]) { await setFlag(e, CLOCK_SET); await setVar(e, DAYS, 0x7fff); }
    await d.step(120);
    for (const e of [a, b]) await setVar(e, BIRCH, 0);
    await d.step(300);
    const state = async () => [await varGet(a, BIRCH), await varGet(b, BIRCH)];
    const travel = async (e, days) => { // `days` days since this game's last update, then a map load
      await setVar(e, DAYS, today - days);
      await load(e);
    };
    await travel(b, 3);
    let s = await state();
    t.check('three days pass for the guest: its Birch moves, the host\'s does not', today >= 3 && s[0] === 0 && s[1] === 3, `today ${today}; host ${s[0]}, guest ${s[1]}`);
    await travel(a, 2);
    s = await state();
    t.check('two days pass for the host: its Birch moves, the guest\'s does not', s[0] === 2 && s[1] === 3, `host ${s[0]}, guest ${s[1]}`);
  } finally { await d.close(); }
}
