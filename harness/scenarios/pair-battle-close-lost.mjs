// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-close-lost: the end of a pair battle, when the request to close the cable is lost. Each game asks for it by setting
// gLinkCallback, and a link block still queued for the partner overwrites it (the task that sends them does not look first): on a
// slow link the slave is often still answering when its battle ends, so it waited forever and the partner with it. The stub asks
// again. Here the request is wiped in both games, as that block would. Invented memory setup: each player's Pokemon (givePokemon).
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { givePokemon, inOverworld } from '../lib/game.mjs';
import { PLACE, sym } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';

export const title = 'a lost request to close the cable is made again at the end of a pair battle';
export const unlocked = true;

const SIGHT = PLACE.pair.sight?.walk ?? PLACE.trainer.sight;
const pairState = (e) => e.lua('return tostring(coop.client.pair.state)');
// wipes, once, the first close request this game makes
const wipe = (e, callback, ready) => e.lua(`local p, m = coop.client.pair, coop.client.env.mem
  local old = p.pump
  _G.CLOSE_WIPED = false
  p.pump = function(self, ...)
    if not CLOSE_WIPED and m.read32(${callback}) == ${ready} then m.write32(${callback}, 0); CLOSE_WIPED = true end
    return old(self, ...)
  end
  return "ok"`);

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  const callback = sym('gLinkCallback'), ready = sym('LinkCB_ReadyCloseLink') + 1;
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    if (PLACE.pair.sight) { await teleport(d, d.B, ...PLACE.pair.sight.b); await teleport(d, d.A, ...PLACE.pair.sight.at); }
    const [S1, , S3] = PLACE.gym?.species ?? [277, 280, 283];
    const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[57, 15]], slot: 0, count: 1, ...PLACE.pair.strong };
    await givePokemon(d.A, { ...strong, species: S1 });
    await givePokemon(d.B, { ...strong, species: S3 });
    await d.step(30);
    for (const e of [d.A, d.B]) await wipe(e, callback, ready);
    for (const [dir, n] of SIGHT) await d.walk(d.A, dir, n);
    for (let i = 0; i < 60 && (await pairState(d.A)) === 'nil'; i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    const free = async (e) => (await pairState(e)) === 'nil' && (await inOverworld(e));
    for (let i = 0; i < (PLACE.pair.rounds ?? 900) && !((await free(d.A)) && (await free(d.B))); i++) {
      for (const e of [d.A, d.B]) if (!(await free(e))) await e.keys(KEY.A);
      await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
    }
    const wiped = [await d.A.lua('return tostring(CLOSE_WIPED)'), await d.B.lua('return tostring(CLOSE_WIPED)')];
    t.check('the close request was wiped in both games', wiped[0] === 'true' && wiped[1] === 'true', wiped.join('/'));
    t.check('both games leave the battle and are back in the world', (await free(d.A)) && (await free(d.B)),
      `A ${await pairState(d.A)}, B ${await pairState(d.B)}; ${await d.diag()}`);
  } finally { await d.close(); }
}
