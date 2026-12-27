// SPDX-License-Identifier: GPL-3.0-or-later

// starters-partner-reset: both save together by Birch's bag, open it and one resets in the middle while the other, who has its starter and
// won its first battle, waits for them ("Waiting for Player 2's choice…"); then the one who reset picks CONTINUE.
// (1) the guest resets on the starters' screen, the host waits; (2) the host resets inside its first battle, the guest waits.
// Pass = the one who waited is told and goes back to the save as well, both together and free, nobody with a starter; then the bag opens the
// choice in both games again. Same invented setup as starters-in-parallel. Single runs: COOP_SPR=1,2
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { PLACE } from '../lib/addr.mjs';
import { A as ADDR, inOverworld, setVar, varGet, warpVia } from '../lib/game.mjs';
import { msgAny } from '../lib/msg.mjs';
import { FLAG, VAR, clearFlag, playThrough } from './starters-in-parallel.mjs';
import { saveFromMenu, joint, lua } from './joint-save.mjs';
import { step, UI } from './pair-trade.mjs';
import { playOn } from './trio-save-cut-reset.mjs';

export const title = 'a player resets by Birch\'s bag while the partner waits for them: both go back to the save and choose again';
export const unlocked = true;

const LIFE = 'coop.client.life';
const picking = async (e) => (await lua(e, 'coop.client.pick ~= nil')) === 'true';

async function run(t, states, name, who, inBattle) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    const gone = d[who], stays = who === 'A' ? d.B : d.A;
    await d.connect();
    for (const e of d.all) {
      for (const f of [FLAG.POKEMON_GET, FLAG.BAG, FLAG.BIRCH_BATTLE, FLAG.ZIGZAGOON]) await clearFlag(e, f);
      await setVar(e, VAR.ROUTE101, 2);
      await checkpointsOn(e);
    }
    await warpVia(d.B, 0, 16, 8, 14, { adv: (n) => d.step(n) });
    await warpVia(d.A, 0, 16, 7, 15, { adv: (n) => d.step(n) });
    await d.step(60);
    const party = await Promise.all(d.all.map((e) => e.r8(ADDR.gPlayerPartyCount)));
    const first = await saveFromMenu(d, d.A);
    const nums = await Promise.all(d.all.map(joint));
    t.check(`${name}: a joint save before the bag (precondition)`, first.frames >= 0 && nums.join() === '1,1', `${first.frames} frames; joint ${nums}`);
    const before = await Promise.all(d.all.map((e) => lua(e, LIFE)));
    const bag = async () => {
      await d.A.press(KEY.UP, 2, 10); await d.step(10); await d.A.press(KEY.A, 4, 4);
      return d.until(async () => (await picking(d.A)) && (await picking(d.B)), { max: 900 });
    };
    const open = await bag();
    await d.step(60);
    // each its own ball: the guest one to the side, so that nobody's confirm is refused
    await d.B.press(KEY.RIGHT, 4, 30); await d.step(30);
    if (inBattle) {
      for (let k = 0; k < 60 && (await inOverworld(gone) || (await picking(gone))); k++) { await gone.press(KEY.A, 4, 0); await d.step(20); }
      await d.step(300);
    }
    const from = stays.logs.length, re = msgAny(['story.wait_choice', 'story.wait_battle']);
    const waits = () => stays.logs.slice(from).some((l) => re.test(l));
    await playThrough(d, stays, { max: 1500, stop: waits });
    const ok0 = waits(), there = inBattle ? !(await inOverworld(gone)) && !(await picking(gone)) : await picking(gone);
    await gone.reset();
    t.check(`${name}: ${stays.name} has its starter and waits, ${gone.name} resets (precondition)`, open >= 0 && ok0 && there, `bag ${open}; waits ${ok0}; ${gone.name} ${inBattle ? 'in its battle' : 'choosing'} ${there}`);

    // who waited plays on with B until our box says it goes back
    let n = 0;
    for (; n < 700 && !((await lua(stays, 'coop.client.must_reload')) === 'true' && (await step(stays))?.ui === UI.SAY); n++) {
      await stays.keys(n % 2 ? 0 : KEY.B);
      await gone.keys((await inOverworld(gone)) ? 0 : n % 6 === 0 ? KEY.START : n % 6 === 3 ? KEY.A : 0);
      await d.step(4); for (const e of d.all) await e.keys(0); await d.step(12);
    }
    t.check(`${name}: ${stays.name} is told to go back to the save, in a box of its own`, n < 700, `after ${n * 16} frames`);
    const { ok, times } = await playOn(d, gone, async () => (await inOverworld(gone)) && (await lua(gone, LIFE)) !== before[d.all.indexOf(gone)]);
    const after = await Promise.all(d.all.map((e) => lua(e, LIFE)));
    const now = await Promise.all(d.all.map((e) => e.r8(ADDR.gPlayerPartyCount)));
    t.check(`${name}: the two are together and free, each back at the save, nobody with a starter`, ok && after.every((l, i) => l !== before[i]) && now.join() === party.join(),
      `returns A/B ${times.join('/')}; new game ${after.map((l, i) => l !== before[i]).join('/')}; party ${now} (before ${party}); Route 101 ${await varGet(d.A, VAR.ROUTE101)},${await varGet(d.B, VAR.ROUTE101)}`);
    const again = await bag();
    t.check(`${name}: the bag opens the choice in both games again`, again >= 0, `${again} frames`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  if (PLACE.starterScreen || PLACE.fossils) { t.note('not on this game: no Birch\'s bag'); return; }
  const want = (w) => !process.env.COOP_SPR || process.env.COOP_SPR.split(',').includes(w);
  if (want('1')) await run(t, states, '(1) the guest resets on the starters\' screen', 'B', false);
  if (want('2')) await run(t, states, '(2) the host resets inside its first battle', 'A', true);
}
