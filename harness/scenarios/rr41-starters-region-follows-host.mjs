// SPDX-License-Identifier: GPL-3.0-or-later

// rr41-starters-region-follows-host: Radical Red, a pair game where each player answered a DIFFERENT region in the hack's start-of-game
// question ("the other region's starters", var 0x5123: 2 Johto, 3 Hoenn, 4 Sinnoh ...). The lab's three balls give the region's starters,
// so without a sync the two games offer different three. The rule (data: lua/data/hackcfg.lua `follow`, lib/coop/own.lua
// _own_follow_apply): until the guest's own game has started, the host's region is written into the guest's game; a started game keeps its own.
// The measurement: each game's region var before and after the room settles, then the species each player receives from the lab's balls.
// Invented memory setup (it does not exist in the game): the lab's var 1 and Oak shown, both warped to the lab's door (frlg-starters-pick);
// the region var of each game written to a different answer, as the question would leave it (CFRU's var array, PLACE.extVars).
//   COOP_ROM=<FireRed English rev0> COOP_PATCH=<"Radical Red v4.1.ups"> COOP_BENCH_UNLOCK=rr41 COOP_LOCAL=.local-rr41 node harness/run.mjs rr41-starters-region-follows-host
import { KEY } from '../lib/emu.mjs';
import { partyMon, varGet } from '../lib/game.mjs';
import { REC, PLACE } from '../lib/addr.mjs';
import { LAB, atTheLab, toBall, finishPicks, openBall, hostGives } from './frlg-starters-pick.mjs';

export const title = 'Radical Red: two players who answered different start regions are offered the same three starters (the host\'s region wins)';
export const unlocked = true;
export function skip() {
  if (REC.id !== 'rr41') return `Radical Red 4.1 only (COOP_BENCH_UNLOCK=rr41); the active ROM is ${REC.id}`;
  return undefined;
}

const REGION_VAR = 0x5123;
const HOENN = 3, JOHTO = 2;
// the species each region's three balls give, in the lab's ball order (Grass, Water, Fire): Johto Chikorita / Totodile / Cyndaquil, Hoenn Treecko / Mudkip / Torchic (the harness reads internal species ids: 277, 283, 280)
const BALLS = { [JOHTO]: [152, 158, 155], [HOENN]: [277, 283, 280] };
const rd = (e) => e.r16(PLACE.extVars + (REGION_VAR - 0x5000) * 2);
const wr = (e, v) => e.w16(PLACE.extVars + (REGION_VAR - 0x5000) * 2, v);

export default async function (t, states) {
  const d = await atTheLab(t, states);
  try {
    // each game answered another region: the host Hoenn, the guest Johto
    await wr(d.A, HOENN); await wr(d.B, JOHTO);
    t.note(`invented setup: region var written A ${await rd(d.A)} (Hoenn), B ${await rd(d.B)} (Johto), before any starter`);
    await d.step(120);
    const region = [await rd(d.A), await rd(d.B)];
    t.note(`measurement: region var after the room settled A ${region[0]}, B ${region[1]}`);
    t.check('both games hold the host\'s region (Hoenn) before the first pick', region[0] === HOENN && region[1] === HOENN, `A ${region[0]}, B ${region[1]}`);
    // player 1 (the host) takes ball 1, player 2 ball 0
    await toBall(d, d.A, 1); await toBall(d, d.B, 0, 'above');
    await openBall(d, d.A, 1); await d.A.press(KEY.A, 4, 10); await d.step(60);
    await hostGives(d);
    await openBall(d, d.B, 0); await d.B.press(KEY.A, 4, 10);
    const picked = await finishPicks(d);
    const sp = [(await partyMon(d.A, 0)).species, (await partyMon(d.B, 0)).species];
    const vs = [await varGet(d.A, LAB.starterVar), await varGet(d.B, LAB.starterVar)];
    t.note(`measurement: starters A ${sp[0]} (ball 1, VAR_STARTER_MON ${vs[0]}), B ${sp[1]} (ball 0, VAR_STARTER_MON ${vs[1]})`);
    t.check('both players got a starter of the host\'s region (Hoenn): A the middle ball, B the first, two different species',
      picked >= 0 && sp[0] === BALLS[HOENN][1] && sp[1] === BALLS[HOENN][0], `picked ${picked}; A ${sp[0]} want ${BALLS[HOENN][1]}; B ${sp[1]} want ${BALLS[HOENN][0]}`);
  } finally { await d.close(); }
}
