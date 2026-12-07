// SPDX-License-Identifier: GPL-3.0-or-later

// own-view-state: the state "this player needs their own view" (lib/own_view.lua), sent
// as `ov` and shown in the status. A (the host, player 1) and B (the guest) in Littleroot Town together. B's state is checked on B
// (coop.client.ov, ov_view) and on A (what B sent: coop.client.ov_peer[1], ov_view().seats["1"]); player 1 itself never needs one.
//   (1) free together: off in both games
//   (2) B opens the Start menu: "busy" in B and in A's view of B; closed: off again
//   (3) B alone on Route 101 (another map than player 1's): "map"
//   (4) B's own battle there (a wild 1v1, A is not in it): "battle"; after it, "map" again
//   (5) A on B's map too: off. B's panel (coop.panel(true), what the portal calls): "panel", closed: off
// A one-frame lock does not show (the unit test, lua/test/own_view_test.lua, holds the rule and the 10-frame hysteresis).
import { Duo, NET_SLACK } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { inOverworld, givePokemon, warpVia, pos, posStr } from '../lib/game.mjs';
import { PLACE, SPECIES } from '../lib/addr.mjs';
import { encounter, route101Done, RUN_AT } from './wild-pair-battle.mjs';
import { strong, ACTION_CURSOR, GROWL, TACKLE } from './pair-battle-switches.mjs';

export const title = 'OV0: a seat needs its own view in a menu, apart (another map), in a battle of its own and with a panel open; off when free together';

const own = (e) => e.lua('local o = coop.client.ov; return tostring(o and o.cur)');
const seen = (e) => e.lua('local o = coop.client.ov_peer; return tostring(o and o[1])');
const viewMe = (e) => e.lua('local v = coop.client:ov_view(); return tostring(v and v.me)');
const viewSeat = (e) => e.lua('local v = coop.client:ov_view(); return tostring(v and v.seats and v.seats["1"])');

export default async function (t, states) {
  if (PLACE.wildWhy) { t.note(`not on this game yet: ${PLACE.wildWhy}`); return; }
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const slack = 60 + NET_SLACK;
    // B's reason is `want` ("nil" = none) in B, in what A holds of it and in the two status views, within `max` frames
    const settled = (want, max = 900) => d.until(async () =>
      (await own(d.B)) === want && (await seen(d.A)) === want && (await viewMe(d.B)) === want && (await viewSeat(d.A)) === want, { max });
    const detail = async () => `B ${await own(d.B)}, A sees ${await seen(d.A)}, B view ${await viewMe(d.B)}, A view ${await viewSeat(d.A)}; A itself ${await own(d.A)}`;
    const playerOneNever = async () => (await own(d.A)) === 'nil';

    await d.step(slack);
    t.check('(1) free together: off in both games, and player 1 itself has none', (await settled('nil', 300)) >= 0 && await playerOneNever(), await detail());

    // (2) the Start menu
    await d.B.keys(KEY.START); await d.step(4); await d.B.keys(0);
    let r = await settled('busy');
    t.check('(2) B opens the Start menu: "busy" in B, in A\'s view of B and in both status views', r >= 0 && await playerOneNever(), `${r} frames; ${await detail()}`);
    for (let i = 0; i < 6 && (await own(d.B)) !== 'nil'; i++) { await d.B.keys(KEY.B); await d.step(4); await d.B.keys(0); await d.step(40); }
    r = await settled('nil');
    t.check('(2) the menu closed: off again after the hysteresis', r >= 0, `${r} frames; ${await detail()}`);

    // (3) apart: B on Route 101, A stays
    await route101Done(d.A); await route101Done(d.B);
    await givePokemon(d.B, strong(SPECIES.MUDKIP, [[GROWL, 40], [TACKLE, 35]]));
    await warpVia(d.B, PLACE.grass.group, PLACE.grass.map, PLACE.grass.x, PLACE.grass.y, { adv: (n) => d.step(n) });
    await d.step(slack);
    r = await settled('map');
    t.check(`(3) B alone on ${PLACE.grass.name} (player 1 on another map): "map"`, r >= 0 && await playerOneNever(), `${r} frames; ${await detail()}`);

    // (4) B's own battle
    const legs = await encounter(d, d.B);
    r = await settled('battle');
    t.check('(4) B\'s own wild battle (A not in it): "battle" in B and in A\'s view of B', legs >= 0 && r >= 0 && !(await inOverworld(d.B)) && await playerOneNever(), `legs ${legs}; ${r} frames; ${await detail()}`);
    let k = 0;
    for (; k < 200 && !(await inOverworld(d.B)); k++) {
      await d.B.w8(ACTION_CURSOR, RUN_AT); await d.B.keys(KEY.A); await d.step(4); await d.B.keys(0); await d.step(20);
    }
    await d.step(60);
    r = await settled('map');
    t.check('(4) the battle over, B back in the world on the other map: "map" again', (await inOverworld(d.B)) && r >= 0, `rounds ${k}; ${r} frames; ${await detail()}`);

    // (5) player 1 arrives too, then a panel
    await warpVia(d.A, PLACE.grass.group, PLACE.grass.map, PLACE.grass.x, PLACE.grass.y, { adv: (n) => d.step(n) });
    await d.step(slack);
    r = await settled('nil');
    t.check('(5) player 1 joins B on the same map, both free: off', r >= 0, `${r} frames; B ${posStr(await pos(d.B))}, A ${posStr(await pos(d.A))}; ${await detail()}`);
    await d.B.lua('coop.panel(true); return "ok"');
    r = await settled('panel');
    t.check('(5) a portal panel open (coop.panel(true)): "panel"', r >= 0, `${r} frames; ${await detail()}`);
    await d.B.lua('coop.panel(false); return "ok"');
    r = await settled('nil');
    t.check('(5) the panel closed: off', r >= 0 && await playerOneNever(), `${r} frames; ${await detail()}`);
  } finally { await d.close(); }
}
