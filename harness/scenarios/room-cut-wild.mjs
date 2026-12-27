// SPDX-License-Identifier: GPL-3.0-or-later

// room-cut-wild: a wild pair battle in a room, B's network gone for ten seconds in the middle of it (after a turn). The battle is
// cancelled in both and each team is as before it; B returns by itself, and the next encounter is a pair battle that ends in both.
// Meant to run with COOP_TLS=1 (the room over TLS, as an online one) at COOP_NET 0, 80/30 and 150/60.
// Invented memory setup, as wild-pair-battle: one Pokemon per player (Growl and Tackle), the warp to the grass.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { inOverworld, givePokemon, PLAYER_PARTY, PLAYER_PARTY_COUNT, MON } from '../lib/game.mjs';
import { PLACE, SPECIES } from '../lib/addr.mjs';
import { chooseMove, waitTurn, pairState, strong, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { teleport } from '../lib/story-case.mjs';
import { bothToRoute101, encounter, runBy, last, money, RAN } from './wild-pair-battle.mjs';
import { cut, gone, restore, back, freeOrPaused, transport } from '../lib/roomcut.mjs';

export const title = 'room: a wild pair battle, ten seconds without B in the middle of it, the return and the next battle';
export const unlocked = true;

const snap = async (e) => ({ party: (await e.rr(PLAYER_PARTY, 6 * MON.bytes)).toString('hex'), count: await e.r8(PLAYER_PARTY_COUNT), money: await money(e) });
const differs = (a, b) => Object.keys(a).filter((k) => a[k] !== b[k]).join(', ') || 'same';
const over = async (d) => (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil' && (await freeOrPaused(d.A)) && (await freeOrPaused(d.B));
async function settle(d, max = 600) {
  for (let i = 0; i < max; i++) {
    if (await over(d)) return i;
    for (const e of [d.A, d.B]) if (!(await inOverworld(e))) await e.keys(KEY.A);
    await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
  }
  return -1;
}

export default async function (t, states) {
  if (PLACE.wildWhy) { t.note(`not on this game yet: ${PLACE.wildWhy}`); return; }
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    transport(t, d);
    await d.connect();
    const mv = [[GROWL, 40], [TACKLE, 35]];
    await givePokemon(d.A, strong(SPECIES.TREECKO, mv));
    await givePokemon(d.B, strong(SPECIES.MUDKIP, mv));
    await bothToRoute101(d, d.A);
    const s0 = [await snap(d.A), await snap(d.B)];
    const legs = await encounter(d, d.A), turn = await waitTurn(d, { max: 3 * 3600 });
    const both = legs >= 0 && turn && (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle';
    t.check('A\'s encounter is a pair battle in both games', both, both ? '' : await d.diag());
    await chooseMove(d, d.A, 0, 0);
    await chooseMove(d, d.B, 2, 0);
    const second = await waitTurn(d, { fresh: true, max: 3 * 3600 });
    t.check('one turn played: the next one is being chosen', second, second ? '' : await d.diag());

    await cut(d);
    const told = await gone(d);
    await restore(d);
    const ended = await settle(d);
    const s1 = [await snap(d.A), await snap(d.B)];
    t.check('cut: A hears of it and the battle is cancelled in both, both free', told >= 0 && ended >= 0, `A told after ${told} frames; ${ended} rounds; ${ended < 0 ? await d.diag() : ''}`);
    t.check('cut: each team and money are as before the battle', differs(s0[0], s1[0]) === 'same' && differs(s0[1], s1[1]) === 'same', `A ${differs(s0[0], s1[0])}; B ${differs(s0[1], s1[1])}`);
    const again = await back(d);
    t.check('return: B is back by itself and both stay together', again >= 0, `${again}; handshakes ${d.tls?.stats.handshakes ?? '-'}`);

    // both are still in the grass; A where the first encounter found it, so it goes back beside B first: the walk to the next one
    // would else take it past the together distance (rule together_tiles), and the encounter would be A's alone
    const G = PLACE.grass;
    await teleport(d, d.A, G.group, G.map, G.x, G.y);
    await d.step(60);
    const l2 = await encounter(d, d.A), t2 = await waitTurn(d, { max: 3 * 3600 });
    t.check('after the return the next encounter is a pair battle in both games', l2 >= 0 && t2 && (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle', t2 ? '' : await d.diag());
    const ran = await runBy(d, d.A, 0);
    t.check('and it ends in both (A runs): both free', ran >= 0 && (await last(d.A)) === RAN && (await last(d.B)) === RAN, `${ran}; A ${await last(d.A)}, B ${await last(d.B)}; ${ran < 0 ? await d.diag() : ''}`);
  } finally { await d.close(); }
}
