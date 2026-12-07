// SPDX-License-Identifier: GPL-3.0-or-later

// rr41-randomizer: Radical Red's own randomizer on two new games with the same RR_FLAG_RANDOM_*
// flags. By design, the game's own randomizer is used and ours stays off, so the portal must make
// sure two players get the same result. The measurement: two runs ("games") that differ only in the player's trainer ID and in the
// frames spent before the lab (so the game's RNG state differs), both with the species, learnset and ability randomizer flags set
// (the scaled flag is the same in both). In each run A takes ball 0 and B ball 2, and both play the first rival battle. Recorded
// per run: each host's starter, the rival's first Pokemon on each host. The measured answer: the result follows the trainer ID and not the timing, so the portal must make both players share the ID
// (a third game with game 1's trainer ID and game 2's timing separates the two causes; otherwise the result is not a function of the flags alone and the portal cannot rely on the flags: a question for the orchestrator).
// The first wild species of a route is not measured: the slot an encounter rolls depends on the RNG, so two games would differ
// even with an identical randomizer (see the notes).
// Invented memory setup: as frlg-story-after-starters (1) (the lab's var 1, Oak shown, both warped to the lab's door), the randomizer flags set in
// CFRU's flag array (PLACE.extFlags) of both hosts before the picks, and SaveBlock2's trainer ID rewritten.
//   COOP_ROM=<FireRed English rev0> COOP_PATCH=<"Radical Red v4.1.ups"> COOP_BENCH_UNLOCK=rr41 COOP_LOCAL=.local-rr41 node harness/run.mjs rr41-randomizer
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, flag, varGet, partyMon } from '../lib/game.mjs';
import { PLACE, sym, K, REC } from '../lib/addr.mjs';
import { LAB, atTheLab, both, toBall, finishPicks, free, yesno, stepTo, awaitConfirm } from './frlg-starters-pick.mjs';

export const title = 'Radical Red: two new games with the same randomizer flags and different trainer IDs and timing: starters and the rival\'s team';
export const unlocked = true;
export function skip() {
  if (REC.id !== 'rr41') return `Pokémon Radical Red 4.1 only (COOP_BENCH_UNLOCK=rr41); the active ROM is ${REC.id}`;
  return undefined;
}

const FLAGS = [0x940, 0x941, 0x942]; // species, learnsets, abilities (K.RR_FLAG_RANDOM_*); the scaled flag 0x93A is set in both runs too
const setExt = async (e, id) => { const at = PLACE.extFlags + ((id - 0x900) >> 3); await e.w8(at, (await e.r8(at)) | (1 << (id & 7))); };
const ENEMY = sym('gEnemyParty');
const BATTLE_MAIN = sym('BattleMainCB2') | 1;
const BOUND = 3000; // the rival's team is read when its battle starts; the battle itself need not end
const labVar = (e) => varGet(e, LAB.scene);

async function playBoth(d, done, seen) {
  for (let used = 0; used < BOUND; used += 18) {
    const ok = [];
    for (const e of [d.A, d.B]) ok.push((await free(e)) && (await done(e)));
    if (ok[0] && ok[1]) return used;
    const keys = [];
    for (const [k, e] of [d.A, d.B].entries()) {
      await seen(e, k);
      keys.push(ok[k] ? 0 : (await yesno(e)) ? KEY.B : KEY.A);
    }
    await d.A.keys(keys[0]); await d.B.keys(keys[1]); await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
  }
  return -1;
}

// One new game: returns { starters: [A, B], rival: [A, B] } or null with the reason in `why`
async function game(t, states, tid, wait, label) {
  const d = await atTheLab(t, states);
  try {
    for (const e of [d.A, d.B]) {
      const sb2 = await e.r32(A.gSaveBlock2Ptr);
      for (let i = 0; i < 4; i++) await e.w8(sb2 + 0xA + i, (tid >>> (8 * i)) & 0xFF); // u8[4], not word-aligned: a 32-bit write lands on +0x8
      await setExt(e, 0x93A);
      for (const f of FLAGS) await setExt(e, f);
    }
    await d.step(wait);
    await toBall(d, d.A, 0); await toBall(d, d.B, 2);
    await both(d, KEY.A, 4);
    await awaitConfirm(d, [[d.A, 0], [d.B, 2]]);
    await d.step(30);
    await both(d, KEY.A, 40);
    const picked = await finishPicks(d);
    const starters = [(await partyMon(d.A, 0)).species, (await partyMon(d.B, 0)).species];
    t.check(`${label}: both picked and are free`, picked >= 0, `${picked} frames; starters A ${starters[0]}, B ${starters[1]}`);
    await stepTo(d.A, LAB.rival[0], LAB.rival[1] - 1);
    await stepTo(d.B, LAB.rival[0] + 1, LAB.rival[1] - 1);
    await d.A.keys(KEY.DOWN); await d.B.keys(KEY.DOWN); await d.step(20); await d.A.keys(0); await d.B.keys(0);
    const rival = [0, 0];
    const used = await playBoth(d, async (e) => (await labVar(e)) === LAB.beaten && (await flag(e, LAB.beatenFlag)) === 1,
      async (e, k) => { if ((await e.r32(A.gMain + 4)) === BATTLE_MAIN && !rival[k]) rival[k] = (await partyMon(e, 0, ENEMY)).species; });
    t.check(`${label}: the rival battle started on both hosts (its team is read there)`, rival[0] > 0 && rival[1] > 0, `${used} frames; rival A ${rival[0]}, B ${rival[1]}; A ${posStr(await pos(d.A))}`);
    return { starters, rival };
  } finally { await d.close(); }
}

export default async function (t, states) {
  t.note('invented setup: as frlg-story-after-starters (1), with RR_FLAG_RANDOM_SPECIES/_SCALED/_LEARNSETS/_ABILITIES set on both hosts and SaveBlock2 trainer ID rewritten');
  const g1 = await game(t, states, 0x11112222, 0, 'game 1');
  const g2 = await game(t, states, 0x7654ABCD, 777, 'game 2');
  const g3 = await game(t, states, 0x11112222, 777, 'game 3');
  const line = (g) => `starters ${g.starters.join('/')} rival ${g.rival.join('/')}`;
  t.note(`measurement: game 1 ${line(g1)}; game 2 ${line(g2)}; game 3 (game 1's trainer ID, game 2's timing) ${line(g3)}`);
  t.check('only the timing differs (game 1 vs 3): the starters and the rival are the same', g1.starters.join() === g3.starters.join() && g1.rival.join() === g3.rival.join(), `${line(g1)} vs ${line(g3)}`);
  // The measured answer: the result follows the trainer ID, not the timing. Games 1 and 2 differ in both and give other
  // starters and another rival team; games 1 and 3 share the ID and agree. So the portal must give both players the same ID.
  const idMatters = g1.starters.join() !== g2.starters.join() || g1.rival.join() !== g2.rival.join();
  t.check('a different trainer ID gives other starters or another rival team (the randomizer is not a function of the flags alone)', idMatters, `${line(g1)} vs ${line(g2)}`);
}
