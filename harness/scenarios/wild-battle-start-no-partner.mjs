// SPDX-License-Identifier: GPL-3.0-or-later

// wild-battle-start-no-partner: a wild pair battle whose start never hears the partner's game.
// B's battle start waits for the partner's link players until the game's own timeout (Task_WaitForLinkPlayerConnection, 300 frames):
// the game closes the link and shows its link error screen, which resets the heap (CB2_LinkError: InitHeap) and leaves the battle's
// pointers set. Then the partner's heartbeats arrive without a session (it left the battle) and after 10 s Lua cancels the battle.
// The cut (pair_abort in patches/coop.c) must bring B back to the world instead of freeing the stale blocks (Free never returned:
// cb2 stayed pair_abort with VL_ACTIVE=0, PB_ABORT=2, the input-chaos rr41 seed 3 NOT_FREE).
// Run: node harness/run.mjs wild-battle-start-no-partner   (about 1 min)
import { Duo } from '../lib/duo.mjs';
import { A, givePokemon } from '../lib/game.mjs';
import { pairState, strong, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { bothToRoute101, encounter } from './wild-pair-battle.mjs';
import { SPECIES } from '../lib/addr.mjs';

export const title = 'pair battle cancelled after the game showed its link error screen';
export const unlocked = true;
const { TREECKO, MUDKIP } = SPECIES;

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await givePokemon(d.A, strong(TREECKO, [[GROWL, 40], [TACKLE, 35]]));
    await givePokemon(d.B, strong(MUDKIP, [[GROWL, 40], [TACKLE, 35]]));
    await bothToRoute101(d, d.B);
    const B = d.B, cb2 = async () => (await B.r32(A.gMain + 4)).toString(16);
    const st = () => B.lua('local b = coop.client.box local p = coop.client.pair return "PB_ABORT=" .. b:u8("PB_ABORT") .. " VL_ACTIVE=" .. b:u8("VL_ACTIVE") .. " pair=" .. tostring(p.state)');
    // B's game never hears the partner's cable
    await B.lua('coop.client.pair.on_vl = function() end');
    const legs = await encounter(d, B);
    console.log(`  encounter after ${legs} legs: cb2 ${await cb2()} ${await st()}`);
    // ... and the partner's game has left the battle: its heartbeats come without a session (Pair:on_pk counts 10 s of them)
    await B.lua('local p = coop.client.pair local f = p.on_pk p.on_pk = function(self, m, e) m.s = nil return f(self, m, e) end');
    let back = false;
    for (let i = 0; i < 20 && !back; i++) {
      await d.step(120);
      back = (await B.r32(A.gMain + 4)) === (A.CB2_Overworld | 1);
      console.log(`  +${(i + 1) * 120}: cb2 ${await cb2()} ${await st()} outcome ${await B.r8(A.gBattleOutcome)} A pair=${await pairState(d.A)}`);
    }
    t.check('B is back in the world after the cut', back);
    t.check('B left the pair battle', (await B.lua('return tostring(coop.client.pair.state)')) !== 'battle');
    await d.step(300);
    t.check('B is still in the world 5 s later', (await B.r32(A.gMain + 4)) === (A.CB2_Overworld | 1));
  } finally { await d.close(); }
}
