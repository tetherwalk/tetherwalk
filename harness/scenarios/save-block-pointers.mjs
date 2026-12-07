// SPDX-License-Identifier: GPL-3.0-or-later

// save-block-pointers: pointers to the save blocks. The game relocates SaveBlock1/2 (e.g. when a battle starts) and the client re-reads them
// on every read: syncing keeps working afterwards. coop.name() shows the player's name.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, flag, setFlag, playerName, pointers, givePokemon, walkIntoBattle, runFromBattle, warpVia } from '../lib/game.mjs';
import { route101Done } from './wild-pair-battle.mjs';
import { flagId, PLACE, inHouse } from '../lib/addr.mjs';

const [BADGE6, BADGE7] = [6, 7].map((n) => flagId(`FLAG_BADGE0${n}_GET`));

export const title = 'pointers to the save blocks (they move and syncing keeps working) and player name';
// runs on a record that is not playable yet too, under the bench-only unlock (harness/run.mjs)
export const unlocked = true;

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(60);
    const p0 = await d.A.lua('return coop.pointers()');
    t.check('coop.pointers() matches the real pointers in memory', p0.replace(/\s+/g, ' ') === (await pointers(d.A)).replace(/\s+/g, ' '), `${p0} | memory: ${await pointers(d.A)}`);
    const n = await d.A.lua('return coop.name()');
    t.check('coop.name() shows the player\'s name (the one on the game screen)', n === (await playerName(d.A)) && n.length > 0, `coop.name()="${n}", name in SaveBlock2 "${await playerName(d.A)}"`);
    // another name in B to tell them apart: B-E-T-A in the game's encoding
    const sb2 = await d.B.r32(A.gSaveBlock2Ptr);
    for (const [i, c] of [0xbc, 0xbf, 0xce, 0xbb, 0xff].entries()) await d.B.w8(sb2 + i, c);
    const nb = await d.B.lua('return coop.name()');
    t.check('with another name in B, coop.name() follows it (BETA)', nb === 'BETA', `coop.name()="${nb}"`);

    // a door warp (A goes into their house)
    let p = await pos(d.A);
    const DX = PLACE.door[0];
    if (p.x !== DX) await d.walk(d.A, p.x < DX ? 'RIGHT' : 'LEFT', Math.abs(p.x - DX));
    await d.walk(d.A, 'UP', 1);
    await d.until(async () => inHouse(await pos(d.A)), { max: 300 });
    await d.step(60);
    const p1 = await d.A.lua('return coop.pointers()');
    t.check('after entering the house coop.pointers() still matches memory', p1.replace(/\s+/g, ' ') === (await pointers(d.A)).replace(/\s+/g, ' '), `${p0} -> ${p1} (at ${posStr(await pos(d.A))})`);
    let g = 0;
    while (inHouse(await pos(d.A)) && g++ < 8) await d.walk(d.A, 'DOWN', 1);
    await d.step(60);

    // a battle: the blocks are relocated
    await givePokemon(d.A);
    await route101Done(d.A);                         // Route 101's opening scene would hold A (story lock-step)
    const G = PLACE.grass;
    await warpVia(d.A, G.group, G.map, G.x, G.y);       // Route 101 (FireRed: Route 1), next to the grass
    await d.step(30);
    let before = await pointers(d.A);
    t.check('the test is in the grass (A) with B in the home town', (await pos(d.A)).map === G.map && (await pos(d.B)).map === PLACE.home.map, `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);
    let started = false, during = before, battles = 1;
    if (PLACE.blocksStay) {
      started = await walkIntoBattle(d.A);
      during = await pointers(d.A);
      t.note(`the save blocks do not move on this game: ${PLACE.blocksStay}`);
      t.check('a wild battle starts and the SaveBlock1/2 pointers stay where they were (this game does not move them)', started && during === before, `before ${before} | in battle ${during}`);
    }
    for (; !PLACE.blocksStay; battles++) {
      started = await walkIntoBattle(d.A);
      during = await pointers(d.A);
      if (!started || during !== before || battles === 3 || !(await runFromBattle(d.A))) break;
      await d.step(60);
      before = await pointers(d.A);
    }
    if (!PLACE.blocksStay) t.check('a wild battle starts and the SaveBlock1/2 pointers move', started && during !== before, `before ${before} | in battle ${during}${battles > 1 ? ` (battle ${battles}: the ones before kept the offset)` : ''}`);
    const ok = await runFromBattle(d.A);
    await d.step(120);
    const after = await pointers(d.A);
    t.check('the battle is fled and A goes back to the world', ok, `pointers after the battle: ${after}`);
    const viaLua = await d.A.lua('return coop.pointers()');
    t.check('coop.pointers() still matches after the battle', viaLua.replace(/\s+/g, ' ') === after.replace(/\s+/g, ' '), viaLua);

    // syncing keeps working with the new pointers, in both directions
    await setFlag(d.A, BADGE6);
    await d.until(async () => (await flag(d.B, BADGE6)) === 1, { max: 240 });
    t.check('after the battle A sets a flag and B receives it', (await flag(d.B, BADGE6)) === 1, `flag ${BADGE6} in B = ${await flag(d.B, BADGE6)}`);
    await setFlag(d.B, BADGE7);
    await d.until(async () => (await flag(d.A, BADGE7)) === 1, { max: 240 });
    t.check('and the other way round (B -> A, with the pointers of A relocated)', (await flag(d.A, BADGE7)) === 1, `flag ${BADGE7} in A = ${await flag(d.A, BADGE7)}`);
  } finally { await d.close(); }
}
