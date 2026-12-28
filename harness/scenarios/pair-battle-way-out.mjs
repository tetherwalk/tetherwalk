// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-way-out: how long the way out of a trainer's pair battle takes. FireRed and LeafGreen end a link battle on the VS screen
// again, with the outcome word and both teams' balls: five seconds that a battle alone does not have. In a pair battle the stub goes
// straight to that screen's last step (patches/games/frlg.c end_link); Emerald has no such screen. Invented memory setup: each
// player's Pokemon (givePokemon).
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { givePokemon, inOverworld } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';
import { wayOutArm, wayOut } from '../lib/way-out.mjs';

export const title = 'a pair battle goes back to the world with no end screen in between';
export const unlocked = true;

const SIGHT = PLACE.pair.sight?.walk ?? PLACE.trainer.sight;
const MOST = 60; // frames from the battle's last one to the world's first one: a second
const pairState = (e) => e.lua('return tostring(coop.client.pair.state)');

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    if (PLACE.pair.sight) { await teleport(d, d.B, ...PLACE.pair.sight.b); await teleport(d, d.A, ...PLACE.pair.sight.at); }
    const [S1, , S3] = PLACE.gym?.species ?? [277, 280, 283];
    const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[57, 15]], slot: 0, count: 1, ...PLACE.pair.strong };
    await givePokemon(d.A, { ...strong, species: S1 });
    await givePokemon(d.B, { ...strong, species: S3 });
    await d.step(30);
    for (const e of [d.A, d.B]) await wayOutArm(e);
    for (const [dir, n] of SIGHT) await d.walk(d.A, dir, n);
    for (let i = 0; i < 60 && (await pairState(d.A)) === 'nil'; i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    const free = async (e) => (await pairState(e)) === 'nil' && (await inOverworld(e));
    for (let i = 0; i < (PLACE.pair.rounds ?? 900) && !((await free(d.A)) && (await free(d.B))); i++) {
      for (const e of [d.A, d.B]) if (!(await free(e))) await e.keys(KEY.A);
      await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
    }
    t.check('both games leave the battle and are back in the world', (await free(d.A)) && (await free(d.B)),
      `A ${await pairState(d.A)}, B ${await pairState(d.B)}; ${await d.diag()}`);
    const w = [await wayOut(d.A), await wayOut(d.B)];
    t.check(`from the battle to the world in ${MOST} frames or fewer, in both games`, w.every((x) => x.done && x.out <= MOST),
      `A ${w[0].out} frames (${w[0].screen} on the end screen), B ${w[1].out} (${w[1].screen})`);
  } finally { await d.close(); }
}
