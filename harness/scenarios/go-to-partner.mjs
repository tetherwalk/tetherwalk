// SPDX-License-Identifier: GPL-3.0-or-later

// go-to-partner: a player left apart (here B's game ignores the pull, a bench stand-in for one-way terrain or a
// partner that could not follow) gets the status flag after LEASH_FAR frames stretched, which the portal's in-game Menu shows as
// "Go to my partner"; coop.go_partner() then warps B to A's tile, A's wait ends and the flag goes away. With the leash off the call is
// refused (false and a notice).
import { Duo } from '../lib/duo.mjs';
import { pos, posStr, setRule } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { leashOn, travel, install } from './leash-radius-stop.mjs';
import { together, same, trail, N } from './leash-doors.mjs';
import { benchWarp } from './leash-map-change-no-warp.mjs';

export const title = 'L2: stretched for a while, the status flag offers "Go to my partner"; the call warps to the partner';

const view = (e) => e.lua('local v = coop.client:leash_view() return v and (v.n .. "," .. tostring(v.far)) or "nil"');

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await install(d.A, d.B);
    const home = await pos(d.A);
    if (!(await travel(d, d.B, home.x + 1, home.y))) await travel(d, d.B, home.x - 1, home.y);
    await leashOn(d, N);
    t.check('the status flag is off while together', (await view(d.B)) === `${N},nil`, await view(d.B));
    await d.B.lua('coop.client._on_follow = function() end return "ok"');
    const G = PLACE.grass;
    const la = d.A.logs.length, lb = d.B.logs.length;
    await benchWarp(d.A, G.group, G.map, G.x, G.y);
    const far = await d.until(async () => (await view(d.B)) === `${N},true`, { max: 1200 });
    t.check('B left apart: after a while stretched the status flag is on (far)', far >= 0 && d.B.hasLog(/leash: stretched for a while/, lb)
      && d.B.logsSince(lb).some((l) => /^@@coop-status .*"leash":\{[^}]*"far":true/.test(l)), `after ${far} frames: ${await view(d.B)}; B: ${trail(d.B, lb)}`);
    const pa = await pos(d.A);
    t.check('A still waits for B on the route, and is not offered the button (it is the one waited for)', same(pa, G)
      && (await d.A.lua('return tostring(coop.client.wait ~= nil)')) === 'true' && (await view(d.A)) === `${N},nil`, `A ${posStr(pa)} ${await view(d.A)}; ${trail(d.A, la)}`);
    const ok = await d.B.lua('return tostring((coop.go_partner()))');
    const f = await together(d);
    const pb = await pos(d.B);
    t.check('coop.go_partner() takes B to A\'s tile; A\'s wait ends', ok === 'true' && f >= 0 && same(pb, pa) && pb.x === pa.x && pb.y === pa.y
      && d.B.hasLog(/go to my partner: following the partner to/, lb) && d.A.hasLog(/leash: the partner arrived/, la), `call ${ok}; after ${f} frames: A ${posStr(await pos(d.A))}, B ${posStr(pb)}; B: ${trail(d.B, lb)}`);
    const gone = await d.until(async () => (await view(d.B)) === `${N},nil`, { max: 120 });
    t.check('the flag goes away once together', gone >= 0, await view(d.B));
    await setRule(d, 'leash_tiles', 0);
    const off = await d.B.lua('local ok, why = coop.client:go_partner() return tostring(ok) .. "," .. tostring(why)');
    t.check('leash off: the call is refused, with its reason', off === 'false,the leash is off' && (await view(d.B)) === 'nil', off);
  } finally { await d.close(); }
}
