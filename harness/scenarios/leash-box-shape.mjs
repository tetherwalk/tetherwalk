// SPDX-License-Identifier: GPL-3.0-or-later

// leash-box-shape: with leash_shape = box, a partner (not player 1) may stand anywhere in the box around
// player 1 (|dx| <= 6, -3 <= dy <= 4, measured with Geo:rel), however far that is from N, and is held at its edge. The radius shape
// stays the default and holds at N exactly as before. The helpers leash-box-player-one to leash-box-doors share live here.
import { Duo } from '../lib/duo.mjs';
import { posStr, pos, setRule } from '../lib/game.mjs';
import { STEP, DIR, BACK, at, find, gather, leashOn, hold, once, gap, hits } from './leash-radius-stop.mjs';

export const title = 'OV5: the box leash holds a partner at the edge of the box around player 1 (radius stays the default)';

export const N = 2;
// how far player 1's box reaches along game direction g (1 south, 2 north, 3 west, 4 east)
export const LIM = (g) => (g === 1 ? 4 : g === 2 ? 3 : 6);

// the box shape on in every emulator of d (setRule waits for B; a trio's C too)
export async function boxOn(d) {
  await setRule(d, 'leash_shape', 'box');
  if (d.C && (await d.until(async () => (await d.C.lua('return tostring(coop.client:_rules().leash_shape)')) === 'box', { max: 300 })) < 0) {
    throw new Error('leash_shape = box does not reach C');
  }
  // the portal tells every seat's Lua the session is in One view (coop.one_view); the box needs it
  for (const e of [d.A, d.B, d.C]) if (e) await e.lua('coop.one_view(true)');
  await d.step(30);
}

// b's offset from a ("dx,dy"), Geo:rel from a's game
export async function offset(a, b) {
  const p = await pos(a), q = await pos(b);
  return a.lua(`local dx, dy = coop.client.geo:rel({ group = ${p.group}, map = ${p.map}, x = ${p.x}, y = ${p.y} },
    { group = ${q.group}, map = ${q.map}, x = ${q.x}, y = ${q.y} }) return dx and (tostring(dx) .. "," .. tostring(dy)) or "-"`);
}
// a corridor with the tile past the box's edge walkable too (8 tiles; 7 where the town has no longer one)
export async function findLine(e) { return (await find(e, 'line', 8)) ?? find(e, 'line', 7); }
export const vec = (g, k) => `${STEP[g][0] * k},${STEP[g][1] * k}`;

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const line = await findLine(d.A);
    if (!t.check('a straight corridor of 7 or 8 tiles on the home town', line, posStr(await pos(d.A)))) return;
    const g = line.g, lim = LIM(g);
    t.note(`corridor from (${line.x},${line.y}) going ${DIR[g]}; the box reaches ${lim} tiles that way`);
    await gather(d, [[d.A, line], [d.B, at(line, g, 1)]]);
    const show = async () => `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}, B is at ${await offset(d.A, d.B)}`;
    await leashOn(d, N);
    t.check('the default shape is the radius', (await d.B.lua('return tostring(coop.client:_rules().leash_shape)')) === 'radius');
    await hold(d, d.B, g, 8);
    t.check(`radius: B is held at exactly N = ${N} from A`, (await gap(d.A, d.B)) === N, await show());

    await boxOn(d);
    const h0 = await hits(d.B);
    await hold(d, d.B, g, 8);
    t.check(`box: B walks on past N and stops at the edge of the box (${vec(g, lim)})`, (await offset(d.A, d.B)) === vec(g, lim), await show());
    t.check('the leash refused B\'s press at the edge', (await hits(d.B)) > h0, `hits ${await hits(d.B)}`);
    const out = await once(d, d.B, g);
    t.check('B cannot step out of the box', !out.moved && (await offset(d.A, d.B)) === vec(g, lim), await show());
    const inn = await once(d, d.B, BACK[g]);
    t.check('B steps back in', inn.moved && (await offset(d.A, d.B)) === vec(g, lim - 1), await show());
    const again = await once(d, d.B, g);
    t.check('and out to the edge again', again.moved && (await offset(d.A, d.B)) === vec(g, lim), await show());
    const twice = await once(d, d.B, g);
    t.check('but not past it', !twice.moved, await show());
  } finally { await d.close(); }
}
