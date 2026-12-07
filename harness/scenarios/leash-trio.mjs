// SPDX-License-Identifier: GPL-3.0-or-later

// leash-trio: a trio (three emulator hosts in one room). Nobody gets more than N from anybody: every player
// checks the positions of both others, and a step is refused when it leaves the walker past N from either of them and further
// from that one. The middle player is never frozen while every pair is within N (it can always step toward someone).
import { KEY } from '../lib/emu.mjs';
import { posStr, pos } from '../lib/game.mjs';
import { DIR, BACK, at, find, gather, leashOn, hold, once, gap, hits, trioStart } from './leash-radius-stop.mjs';

export const title = 'L1: the leash in a trio: every pair within N, the middle player can always step toward someone';

const N = 3;

export default async function (t, states) {
  const d = await trioStart(states.littleroot);
  try {
    await d.connectRoom();
    const seated = await Promise.all(d.all.map((e) => e.lua('local c = coop.client; return tostring(c.trio) .. "," .. tostring(c.seat)')));
    t.check('a trio room with three seats', seated.every((s) => s.startsWith('true')), seated.join(' '));
    const line = await find(d.A, 'line', 7); // L .. L+6: C at L+1, B at L+2, A at L+4
    if (!t.check('a straight corridor of 7 tiles on the home town', line, posStr(await pos(d.A)))) return;
    const g = line.g, c0 = at(line, g, 1);
    t.note(`corridor from (${line.x},${line.y}) going ${DIR[g]}`);
    await gather(d, [[d.A, at(c0, g, 3)], [d.B, at(c0, g, 1)], [d.C, c0]]);
    const pairs = async () => [await gap(d.A, d.B), await gap(d.A, d.C), await gap(d.B, d.C)];
    const show = async () => `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}, C ${posStr(await pos(d.C))}, gaps AB/AC/BC ${(await pairs()).join('/')}`;
    const within = async () => (await pairs()).every((x) => x !== null && x <= N);
    await leashOn(d, N);
    // wait until every client has both others' positions
    const seen = await d.until(async () => (await Promise.all(d.all.map((e) => e.lua(`local c = coop.client; local n = 0
      for _, s in ipairs(require("lib.peers").present(c.peers, c.seat, true)) do if c.peers[s].remote then n = n + 1 end end return tostring(n)`)))).every((n) => n === '2'), { max: 600 });
    t.check('every client knows where both others stand', seen >= 0, await show());

    const ha = await hits(d.A);
    const p = await hold(d, d.A, g, 3);
    t.check(`A, at N from C and 2 from B, cannot step further out (C is the one past N)`, (await gap(d.A, d.C)) === N && (await hits(d.A)) > ha, `${await show()}, A hits ${await hits(d.A)}`);
    const hc = await hits(d.C);
    const away = await once(d, d.C, BACK[g]);
    t.check('C, at N from A, cannot step away from the group', !away.moved && (await hits(d.C)) > hc, await show());
    // the middle player: toward A and back toward C, both allowed
    const mid1 = await once(d, d.B, g);
    t.check('the middle player B steps toward A', mid1.moved && (await within()), await show());
    const mid2 = await once(d, d.B, BACK[g]);
    t.check('and back toward C', mid2.moved && (await within()), await show());
    const maskB = Number(await d.B.lua('return tostring(coop.client.leash_off)'));
    t.check('the middle player\'s mask holds neither way along the line', (maskB & (KEY[DIR[g]] | KEY[DIR[BACK[g]]])) === 0, `mask ${maskB}`);
    // A comes in one tile: now C may step away once (to N from A), and not twice
    const inA = await once(d, d.A, BACK[g]);
    t.check('A steps back in', inA.moved && (await gap(d.A, d.C)) === N - 1, await show());
    const c1 = await once(d, d.C, BACK[g]);
    t.check('then C steps away once (back at N from A)', c1.moved && (await gap(d.A, d.C)) === N, await show());
    const c2 = await once(d, d.C, BACK[g]);
    t.check('but not twice', !c2.moved && (await within()), await show());
    t.note(`final: ${await show()} (A ${posStr(p)} after the first press)`);
  } finally { await d.close(); }
}
