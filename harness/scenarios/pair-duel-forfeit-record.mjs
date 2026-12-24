// SPDX-License-Identifier: GPL-3.0-or-later

// pair-duel-forfeit-record: the duel between the two players is left with RUN, once by the guest and then by the host. Both games
// name the same winner (the one who stayed), the record counts it, parties, money and bag are as before, both walk and the second
// duel starts after the first. Invented memory setup: as final-duel-link-battle, one strong Pokemon each.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { givePokemon, inOverworld } from '../lib/game.mjs';
import { PLACE, sym } from '../lib/addr.mjs';
import { champions, snap, onlyFirst, STRONG } from './final-duel-link-battle.mjs';
import { walks } from './duel-reset.mjs';

export const title = 'a duel left with RUN: one winner, one loser, the record, nothing kept, and another duel after it';
export const unlocked = true;

const record = (e) => e.lua('return string.format("%d %d", require("lib.duel").read(coop.client.save))'); // played wins
const result = (e) => e.lua('local r = coop.client.last_pair; return r and tostring(r.outcome) or "nil"');
const busy = (e) => e.lua('return tostring(coop.client.pair:busy())');

export default async function (t, states) {
  if (!PLACE.duel) { t.note('not on this game yet: no duel place'); return; }
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const { A, B } = d;
    await champions(d);
    await givePokemon(A, { ...STRONG, species: PLACE.duel.strongB, slot: 0 });
    await givePokemon(B, { ...STRONG, species: PLACE.duel.strongB, slot: 0 });
    await onlyFirst(A); await onlyFirst(B);
    await d.step(300);
    const MENU = sym('HandleInputChooseAction#1'), CTRL = sym('gBattlerControllerFuncs');
    const atMenu = async (e, battler) => ((await e.r32(CTRL + 4 * battler)) & ~1) === MENU;
    const tap = async (e, k) => { await e.keys(k); await d.step(6); await e.keys(0); await d.step(14); };

    // who runs; the guest asks for the duel both times (the host lets it in)
    for (const [round, runner] of [['first', 'B'], ['second', 'A']]) {
      const before = { A: await snap(A), B: await snap(B) };
      await A.lua('coop.client:duel_allow(1) return "ok"');
      const asked = await B.lua('return tostring(coop.duel(1))');
      const [loser, winner] = runner === 'B' ? [B, A] : [A, B];
      const own = (e) => (e === A ? 0 : 1);
      const ready = await d.until(async () => !(await inOverworld(A)) && !(await inOverworld(B)) && (await atMenu(loser, own(loser))) && (await atMenu(winner, own(winner))), { max: 9000 });
      t.check(`${round} duel: it starts and both are at the action menu`, asked === 'true' && ready >= 0, `asked ${asked}; ${ready} frames`);
      if (ready < 0) return;
      await d.step(30);
      await tap(loser, KEY.RIGHT); await tap(loser, KEY.DOWN); await tap(loser, KEY.A); // RUN
      let back = false;
      for (let i = 0; i < 600 && !back; i++) {
        back = (await inOverworld(A)) && (await inOverworld(B));
        for (const e of [A, B]) await e.keys((await inOverworld(e)) ? 0 : KEY.A);
        await d.step(4);
        await A.keys(0); await B.keys(0);
        await d.step(14);
      }
      const over = await d.until(async () => (await busy(A)) === 'false' && (await busy(B)) === 'false', { max: 900 });
      t.check(`${round} duel: ${runner} runs and both are back in the world`, back && over >= 0, `back ${back}; ${await d.diag()}`);
      const w = await result(winner), l = await result(loser);
      t.check(`${round} duel: the one who stayed won, the one who ran lost`, w === '1' && l === '2', `winner outcome ${w}, runner outcome ${l} (1 won, 2 lost)`);
      const after = { A: await snap(A), B: await snap(B) };
      for (const k of ['A', 'B']) {
        const s0 = before[k], s1 = after[k];
        t.check(`${round} duel: nothing changes in ${k} (party with HP and PP, money, bag)`, s1.party === s0.party && s1.n === s0.n && s1.money === s0.money && s1.bag === s0.bag,
          `money ${s0.money}->${s1.money}, party ${s1.party === s0.party ? 'same' : 'differs'}, bag ${s1.bag === s0.bag ? 'same' : 'differs'}`);
      }
      await d.step(300);
    }
    const rA = await record(A), rB = await record(B);
    t.check('the records: two duels played each, one won each', rA === '2 1' && rB === '2 1', `A ${rA}, B ${rB} (played wins)`);
    t.check('A walks', await walks(d, A), await d.diag());
    t.check('B walks', await walks(d, B), await d.diag());
  } finally { await d.close(); }
}
