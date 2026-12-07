// SPDX-License-Identifier: GPL-3.0-or-later

import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, partyMon, varGet, flag } from '../lib/game.mjs';
import { REC, PLACE, sym, K } from '../lib/addr.mjs';
import { LAB, atTheLab, both, toBall, finishPicks, stepTo, awaitConfirm, openBall, hostGives, isThird } from './frlg-starters-pick.mjs';
import { enemySpecies, playBoth } from './frlg-story-after-starters.mjs';
import { varWatchLua, varWatchDump } from '../lib/varwatch.mjs';

export const title = 'Radical Red, default new games: both lab tables give the same three starters, the players take two, the rival the third in both games';
export const unlocked = true;
export function skip() {
  if (REC.id !== 'rr41') return `Radical Red 4.1 only (COOP_BENCH_UNLOCK=rr41); the active ROM is ${REC.id}`;
  return undefined;
}

// CFRU keeps vars 0x5000.. in their own EWRAM array (PLACE.extVars), two bytes each
const extVar = async (e, id) => e.r16(PLACE.extVars + (id - 0x5000) * 2);
const COOP_RIVAL_VAR = 0x40C2; // VAR_COOP_RIVAL: the mod's rival line, written only by lib/coop (a write by anything else means the hack uses it)
const REGION_VAR = 0x5123; // "the other region's starters" answer: 2 = Johto (the boot's default answer)

export default async function (t, states) {
  const third = process.env.COOP_RR41_RULE ? process.env.COOP_RR41_RULE === 'third' : await (async () => {
    const p = await atTheLab(t, states);
    try { return await isThird(p.A); } finally { await p.close(); }
  })();
  const d = await atTheLab(t, states);
  try {
    // two devices: each its own trainer ID (SaveBlock2 + 0xA, four bytes)
    for (const [e, tid] of [[d.A, 0x11112222], [d.B, 0x7654abcd]]) {
      const sb2 = await e.r32(A.gSaveBlock2Ptr);
      for (let i = 0; i < 4; i++) await e.w8(sb2 + 0xA + i, (tid >>> (8 * i)) & 0xff);
    }
    const watch = { id: COOP_RIVAL_VAR, sb1: A.gSaveBlock1Ptr, vars: K.SB1_VARS, ctx: A.sGlobalScriptContext };
    for (const e of [d.A, d.B]) await e.lua(varWatchLua(watch));
    const region = [await extVar(d.A, REGION_VAR), await extVar(d.B, REGION_VAR)];
    // player 1 (the host) takes ball 1, player 2 ball 0
    if (third) {
      await toBall(d, d.A, 1); await toBall(d, d.B, 0, 'above');
      await openBall(d, d.A, 1); await d.A.press(KEY.A, 4, 10); await d.step(60);
      await hostGives(d);
      await openBall(d, d.B, 0); await d.B.press(KEY.A, 4, 10);
    } else {
      await toBall(d, d.A, 1); await toBall(d, d.B, 0);
      await both(d, KEY.A, 4);
      await awaitConfirm(d, [[d.A, 1], [d.B, 0]]);
      await d.step(30);
      await both(d, KEY.A, 40);
    }
    const picked = await finishPicks(d);
    const sp = [(await partyMon(d.A, 0)).species, (await partyMon(d.B, 0)).species];
    const vs = [await varGet(d.A, LAB.starterVar), await varGet(d.B, LAB.starterVar)];
    t.note(`measurement: region var A ${region[0]} B ${region[1]}; starters A ${sp[0]} (ball 1, VAR_STARTER_MON ${vs[0]}), B ${sp[1]} (ball 0, VAR_STARTER_MON ${vs[1]})`);
    t.check('both players got a starter from the same lab table (Johto, the default): A the middle ball, B the first, two different species',
      picked >= 0 && region[0] === region[1] && sp[0] === LAB.species[1] && sp[1] === LAB.species[0],
      `picked ${picked}; region A ${region[0]}, B ${region[1]}; A ${sp[0]} want ${LAB.species[1]}; B ${sp[1]} want ${LAB.species[0]}`);
    // the first rival battle, each game its own
    await stepTo(d.A, LAB.rival[0], LAB.rival[1] - 1);
    await stepTo(d.B, LAB.rival[0] + 1, LAB.rival[1] - 1);
    await d.A.keys(KEY.DOWN); await d.B.keys(KEY.DOWN); await d.step(20); await d.A.keys(0); await d.B.keys(0);
    const rival = [0, 0], main = sym('BattleMainCB2') | 1;
    const used = await playBoth(d, async (e) => (await varGet(e, LAB.scene)) === LAB.beaten && (await flag(e, LAB.beatenFlag)) === 1,
      async (e, k) => { if ((await e.r32(A.gMain + 4)) === main) rival[k] = await enemySpecies(e); });
    t.note(`measurement: the rival's lead in the first battle: game A ${rival[0]}, game B ${rival[1]} (the third ball holds ${LAB.species[2]}; the table's counters ${LAB.counter.join('/')})`);
    t.check('the first battle ran in both games', used >= 0 && rival[0] > 0 && rival[1] > 0, `${used} frames; A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);
    t.check('the rival holds the SAME species in both games',
      rival[0] === rival[1], `A ${rival[0]}, B ${rival[1]}`);
    // the var must change only to the rival's line (1-3) by the mod, from nothing (0): any other value is a write by the hack's scripts
    for (const [k, e] of [['A', d.A], ['B', d.B]]) {
      const log = await e.lua(varWatchDump);
      t.note(`var 0x40C2 in game ${k} (frame, change, script pointer): ${String(log).replace(/\n/g, ' | ') || 'no change'}`);
      const vals = [...String(log).matchAll(/-> (\d+)/g)].map((m) => Number(m[1]));
      t.check(`game ${k}: VAR_COOP_RIVAL only ever holds 0 or the rival's line (1-3), set once`, vals.every((v) => v <= 3) && vals.length <= 2, String(log));
    }
  } finally { await d.close(); }
}
