// SPDX-License-Identifier: GPL-3.0-or-later

// npc-placed-walker-route: people who walk a round (movement types 0x1D-0x34, a route of four legs counted in
// ObjectEvent.directionSequenceIndex) go on after the NPC sync puts them on another tile. The engine never checks the leg: one
// placed while on its fourth leg, away from the line that leads home, ran past the route, asked the map about direction 0 and the
// game hung for good (seen on Route 21, when a player came back from a battle and the swimmer was placed where the partner saw it).
// On one walker of the start map, for each of the 24 routes: the type goes in through the ring, the walker is on its fourth leg,
// and a placement puts it (1) at the end of its range, beside the line home, and (2) outside its range. After each one the game
// must go on (its own frame counter) and the leg must stay within the route.
// Invented setup: the walker's route, range (3 by 3) and leg are written by hand; the placement is the one lib/npcs.lua pushes.
import { Duo } from '../lib/duo.mjs';
import { A } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';

export const title = 'NPC sync: a walker with a route placed on another tile goes on walking and the game does not hang';

const ROUTES = ['URLD', 'RLDU', 'DURL', 'LDUR', 'ULRD', 'LRDU', 'DULR', 'RDUL', 'LUDR', 'UDRL', 'RLUD', 'DRLU', 'RUDL', 'UDLR', 'LRUD', 'DLRU',
  'ULDR', 'DRUL', 'LDRU', 'RULD', 'URDL', 'DLUR', 'LURD', 'RDLU'];
const FIRST = 0x1D, RANGE = 3;
const DIR = { D: [0, 1], U: [0, -1], L: [-1, 0], R: [1, 0] };

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot, checkpoints: false });
  try {
    const e = d.A;
    await e.lua('coop.client:install()'); // the stub only: no room, no partner, nothing else writes the ring
    await d.step(90);
    const objects = async () => {
      const b = await e.rr(A.gObjectEvents, 16 * 0x24), out = [];
      for (let i = 0; i < 16; i++) {
        const o = b.subarray(i * 0x24, (i + 1) * 0x24);
        if (o[0] & 1) out.push({ slot: i, lid: o[8], type: o[6], leg: o[0x21], hx: o.readInt16LE(0xC), hy: o.readInt16LE(0xE), x: o.readInt16LE(0x10), y: o.readInt16LE(0x12) });
      }
      return out;
    };
    const objs0 = await objects();
    const lid = [PLACE.walker, 1, 2, 3].filter((l) => l != null).find((l) => objs0.some((o) => o.lid === l));
    t.check('a walker is on the map', lid !== undefined, `local id ${lid}`);
    if (lid === undefined) return;
    const mine = () => objects().then((os) => os.find((o) => o.lid === lid));
    const push = (kind, { arg = 0, x = 0, y = 0 } = {}) =>
      e.lua(`local mb = require("lib.mailbox"); return tostring(require("lib.npcs").ring_push(coop.client.box, ${lid}, { kind = mb.NPC.${kind}, arg = ${arg}, x = ${x}, y = ${y} }))`);
    const home = await mine(), at = A.gObjectEvents + home.slot * 0x24;
    const write = (bytes) => e.lua(`local m = coop.client.env.mem; ${bytes.map(([o, v]) => `m.write8(${at + o}, ${v & 0xFF})`).join('; ')}; return "ok"`);
    const failed = { inside: [], outside: [] };
    let hung = null;
    for (let i = 0; i < ROUTES.length && !hung; i++) {
      const [dx, dy] = DIR[ROUTES[i][3]];
      for (const where of ['inside', 'outside']) {
        // at the end of the range in the fourth leg's direction, one tile beside the line home; outside: two tiles past the range
        const far = where === 'inside' ? RANGE : RANGE + 2;
        const x = home.hx + dx * far + (dx ? 0 : 1), y = home.hy + dy * far + (dy ? 0 : 1);
        await push('TYPE', { arg: FIRST + i });
        await d.step(2);
        await write([[0xC, home.hx], [0xD, home.hx >> 8], [0xE, home.hy], [0xF, home.hy >> 8], [0x19, RANGE | (RANGE << 4)], [0x21, 3]]);
        await push('PLACE', { x, y, arg: 0 });
        let worst = 0;
        for (let k = 0; k < 12; k++) { await d.step(8); worst = Math.max(worst, (await mine()).leg); }
        await push('FACE', { arg: 1 });
        await d.step(4);
        // the ring is drained by the game's own main loop: an entry left there is a game that no longer runs
        const stuck = (await e.lua('return tostring(require("lib.npcs").ring_used(coop.client.box))')) !== '0';
        const o = await mine();
        if (worst > 3 || stuck || o.type !== FIRST + i) failed[where].push(`${ROUTES[i]}: leg ${worst}${stuck ? ', the game hangs' : ''}`);
        if (stuck) { hung = `${ROUTES[i]} ${where}`; break; }
      }
    }
    t.check('placed at the end of its range beside the line home, every route goes on', !failed.inside.length && !hung, failed.inside.join('; ') || (hung ? `not tried after ${hung}` : '24 routes'));
    t.check('placed outside its range, every route goes on', !failed.outside.length && !hung, failed.outside.join('; ') || (hung ? `not tried after ${hung}` : '24 routes'));
  } finally { await d.close(); }
}
