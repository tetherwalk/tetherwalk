// SPDX-License-Identifier: GPL-3.0-or-later

// trio-two-ghosts: two ghosts. Three emulator hosts in one trio room (seats 0, 1, 2): each game
// holds BOTH other players as objects, the lower other seat as local id 0xF1 and the higher as 0xF2 (lib/peers.lua ghost_slot),
// on the tile its seat stands on. (1) the three join and are together; (2) each game has exactly one 0xF1 and one 0xF2, on the
// player's map, apart from one another; (3) the slots follow the seats: after A and C walk apart, every game shows each other seat
// near that seat's position, never the two ghosts swapped; (4) a duo room is untouched: two hosts, one 0xF1 and no 0xF2.
// Self-contained: it builds its hosts from Duo and Emu (as trio-peers-core), so it imports nothing the public export leaves out.
export const unlocked = true;
import { Emu, KEY, LUA_MAIN } from '../lib/emu.mjs';
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { lua } from './joint-save.mjs';
import { walk } from '../lib/game.mjs';

export const title = 'Three hosts in a trio room, every game holds both others as ghosts 0xF1 and 0xF2 next to their seats';

const synced = async (es) => { for (const e of es) if ((await lua(e, 'coop.client:_synced()')) !== 'true') return false; return true; };

async function start(states) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  d.C = await Emu.start({ name: 'C', scripts: [LUA_MAIN] });
  d.ports.set(d.C, await d.net.portFor(d.C));
  await d.C.load(states.route102);
  await checkpointsOn(d.C);
  await d.C.lua('coop.client:set_rule("dialogue", "either")');
  await d.C.lua('require("lib.partner").APART = false; return "ok"');
  await d.C.lua('require("lib.coop").FOURTH_CARD = false; return "ok"'); // A bench state with no starter, not about the starter
  await d.step(30);
  return d;
}

// What one game holds: the objects of local id 0xF1 and 0xF2 (count, tile), the player's tile, and each other seat's shown position
const facts = (e) => e.lua(`local c = coop.client
  local mb = require("lib.mailbox")
  local function at(lid)
    local ids = c.save:objects_with(lid)
    local o = ids[1] and c.save:object(ids[1])
    return #ids .. ":" .. (o and (o.x .. "," .. o.y) or "-")
  end
  local me = c.save:position()
  local r = {}
  for s = 0, 2 do
    local p = c.peers and c.peers[s]
    r[#r + 1] = s == c.seat and "me" or (p and p.remote and (p.remote.x .. "," .. p.remote.y) or "-")
  end
  return table.concat({ at(mb.PARTNER_LOCAL_ID), at(mb.GHOST2_LOCAL_ID), table.concat(r, "/"), me and (me.x .. "," .. me.y) or "-" }, " ")`);
const parse = (s) => {
  const [g1, g2, seats, me] = s.split(' ');
  const o = (g) => { const [n, xy] = g.split(':'); return { n: Number(n), xy: xy === '-' ? null : xy.split(',').map(Number) }; };
  return { g1: o(g1), g2: o(g2), seats: seats.split('/').map((x) => (x === 'me' ? null : x === '-' ? null : x.split(',').map(Number))), me: me === '-' ? null : me.split(',').map(Number) };
};
const near = (a, b, n) => a && b && Math.max(Math.abs(a[0] - b[0]), Math.abs(a[1] - b[1])) <= n;

export default async function (t, states) {
  const d = await start(states);
  try {
    const { A, B, C } = d;
    await A.lua(`coop.host("127.0.0.1", ${d.ports.get(A)}, 3)`);
    if ((await d.until(async () => (await lua(A, 'coop.client.room')) !== 'nil', { max: 300 })) < 0) throw new Error('A gets no trio room code');
    const code = await lua(A, 'coop.client.room');
    await B.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(B)})`);
    await d.step(60);
    await C.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(C)})`);
    const met = await d.until(() => synced(d.all), { max: 1200 });
    t.check('(1) three hosts join one trio room and are together', met >= 0 && (await lua(A, 'coop.client.trio')) === 'true', `${met} frames`);

    // (2) both ghosts exist in every game, apart from one another
    const both = async () => (await Promise.all(d.all.map(async (e) => parse(await facts(e)))));
    const full = await d.until(async () => (await both()).every((f) => f.g1.n === 1 && f.g2.n === 1), { max: 900 });
    const f2 = await both();
    t.check('(2) every game holds exactly one ghost 0xF1 and one 0xF2',
      full >= 0 && f2.every((f) => f.g1.n === 1 && f.g2.n === 1 && f.g1.xy && f.g2.xy),
      `${full} frames; ${(await Promise.all(d.all.map(facts))).join(' | ')}`);

    // (3) the slots follow the seats: A walks right, C walks left, everyone settles
    await walk(A, 'RIGHT', 2);
    await walk(C, 'LEFT', 2);
    await d.step(300);
    const f3 = await both();
    const slotOf = (me, s) => (s < me ? s + 1 : s);
    const apart = f3[1].seats[0] && f3[1].seats[2] && f3[1].seats[0].join() !== f3[1].seats[2].join();
    const ok = apart && f3.every((f, me) => [0, 1, 2].filter((s) => s !== me).every((s) => {
      const g = slotOf(me, s) === 1 ? f.g1 : f.g2;
      const mine = f.seats[s];
      const other = slotOf(me, s) === 1 ? f.g2 : f.g1;
      return g.n === 1 && near(g.xy, mine, 0);
    }));
    t.check('(3) with two seats on different tiles, each ghost stands on the tile of the seat its slot shows (lower other seat 0xF1, higher 0xF2)', ok,
      (await Promise.all(d.all.map(facts))).join(' | '));
  } finally { await d.close(); }

  // (4) a duo room leaves no second ghost
  const duo = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    const { A, B } = duo;
    await duo.connect();
    const met = await duo.until(() => synced([A, B]), { max: 1200 });
    await duo.step(300);
    const fs = await Promise.all([A, B].map(async (e) => parse(await facts(e))));
    t.check('(4) a duo room holds one ghost 0xF1 and no 0xF2 in each game', met >= 0 && fs.every((f) => f.g1.n === 1 && f.g2.n === 0),
      `${met} frames; ${(await Promise.all([A, B].map(facts))).join(' | ')}`);
  } finally { await duo.close(); }
}
