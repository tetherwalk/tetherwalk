// SPDX-License-Identifier: GPL-3.0-or-later

// rejoin-in-battle (rejoin in a battle): A is in a battle and its connection drops; when A is back B's game must draw A's avatar again at
// once, still on the spot where A fights (before: A's position only left the overworld tick, so a peer in a battle sent nothing
// and B's notice "partner is back" came with no avatar until the battle ended). The busy state is not touched.
import { Duo } from '../lib/duo.mjs';
import { givePokemon, warpVia, walkIntoBattle, inOverworld, pos, posStr } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { route101Done } from './wild-pair-battle.mjs';
import { lua } from './joint-save.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'a partner who reconnects while in a battle reappears on the other map at once, where it fights';
export const unlocked = true;

const ghost = async (e) => (await lua(e, 'coop.client.obj_id')) !== 'nil';

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(60);
    await givePokemon(d.A);
    await route101Done(d.A); await route101Done(d.B);
    const G = PLACE.grass;
    await warpVia(d.A, G.group, G.map, G.x, G.y, { adv: (n) => d.step(n) });
    await warpVia(d.B, G.group, G.map, G.x, G.y - 1, { adv: (n) => d.step(n) }); // B beside it, on a tile without grass
    await d.step(60);
    const seen0 = (await d.until(async () => ghost(d.B), { max: 600 })) >= 0;
    const fought = await walkIntoBattle(d.A);
    await d.step(30);
    const spot = await d.A.lua('local p = coop.client.last_ow_pos; return p.x .. "," .. p.y');
    const bOver = await inOverworld(d.B);
    t.note(`A in battle ${fought}, B in the overworld ${bOver}, B sees A before: ${seen0}`);
    if (!t.check('A is in a battle and B on its map', fought && !(await inOverworld(d.A)) && bOver, `battle ${fought}`)) return;
    const mark = d.B.logs.length;
    d.net.cut(d.A);
    const gone = await d.until(async () => !(await ghost(d.B)), { max: 900 });
    t.check('B saw A and, A dropped, stops drawing A', seen0 && gone >= 0, `${gone} frames`);
    const back = await d.until(async () => (await lua(d.B, 'coop.client.partner_present')) === 'true' && (await lua(d.A, 'coop.client.in_room')) === 'true', { max: 1800 });
    t.check('A reconnects (still in its battle)', back >= 0 && !(await inOverworld(d.A)), `${back} frames`);
    const shown = await d.until(async () => ghost(d.B), { max: 300 });
    t.check('B draws A again within 300 frames, A still in its battle', shown >= 0 && !(await inOverworld(d.A)), `${shown} frames; B sees A ${await ghost(d.B)}`);
    const at = await d.B.lua('local r = coop.client.remote; return r and (r.x .. "," .. r.y) or "none"');
    t.check('and A stands where its battle started (the last overworld spot)', at === spot, `B has A at ${at}, A fought from ${spot}`);
  } finally { await d.close(); }
}
