// SPDX-License-Identifier: GPL-3.0-or-later

// field-cut-far: a tree cut while the partner, on the same map, is too far to hold its object. The engine's removal does
// nothing there, so the partner's mod remembers the cut and removes the tree when it comes into view. A really cuts it (a
// badge, a Pokémon with Cut, the tree's own script); B then walks up from far off and on through the tree's tile.
// FireRed/LeafGreen: Cerulean City's tree (the only way south there). Emerald: the tree of Route 104.
export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, flag, setFlag, givePokemon, giveOwn, giveItem, warpVia, inOverworld } from '../lib/game.mjs';
import { FAMILY, REC, flagId } from '../lib/addr.mjs';
import { objects } from './npc-sync-walkers.mjs';

export const title = 'field obstacles: a tree cut out of the partner\'s view is gone when the partner gets there';

// lid: the tree's template; a: where A stands, facing `face`; away: A's steps off the tile B must pass; b: where B starts,
// out of the tree's view; path: B's legs [axis, value], the first ending in sight of the tree, the last past it
const CASES = {
  // (before the S.S. Ticket, Cerulean parks two people on the tiles beside the tree)
  frlg: { group: 3, map: 3, lid: 9, badge: 'FLAG_BADGE02_GET', story: ['FLAG_GOT_SS_TICKET'], a: [26, 31], face: 'DOWN', away: ['y', 29], b: [12, 31],
    path: [['x', 26], ['y', 33]] },
  emerald: { group: 0, map: 19, lid: 30, badge: 'FLAG_BADGE01_GET', a: [34, 22], face: 'RIGHT', away: ['x', 36], b: [23, 22],
    path: [['x', 31], ['x', 35]] },
};
const CUT = 15; // MOVE_CUT
const HM01 = REC.id === 'rr41' ? 339 : 0; // Radical Red's tree asks for the item in the bag too

export function skip() {
  return CASES[FAMILY] ? undefined : 'the trees of this run are Emerald\'s and FireRed / LeafGreen\'s';
}

// `who` steps until its x or y is `to` (or stops moving: a few tries, the first one may only turn); a step may overshoot
async function walkTo(d, who, axis, to) {
  let stuck = 0, p = await pos(who);
  for (let i = 0; i < 60 && p[axis] !== to && stuck < 4; i++) {
    const q = await d.walk(who, axis === 'x' ? (p.x < to ? 'RIGHT' : 'LEFT') : (p.y < to ? 'DOWN' : 'UP'), 1);
    stuck = q.x === p.x && q.y === p.y ? stuck + 1 : 0;
    p = q;
  }
  return p;
}

export default async function (t, states) {
  const C = CASES[FAMILY];
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(120);
    await setFlag(d.A, flagId(C.badge));
    if (HM01) { await giveOwn(d.A, { moves: [[CUT, 30]] }); await giveItem(d.A, HM01); } else await givePokemon(d.A, { moves: [[CUT, 30]] });
    for (const f of C.story ?? []) for (const e of [d.A, d.B]) await setFlag(e, flagId(f));
    const adv = (n) => d.step(n);
    await warpVia(d.A, C.group, C.map, C.a[0], C.a[1], { adv });
    await warpVia(d.B, C.group, C.map, C.b[0], C.b[1], { adv });
    await d.step(120);
    const loaded = async (e) => Boolean((await objects(e))[C.lid]);
    const tree = Number(await d.A.lua(`return tostring(coop.client.npcs.tpl[${C.lid}].flag)`));
    t.check('A holds the tree, B is too far to', (await loaded(d.A)) && !(await loaded(d.B)),
      `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);

    await d.A.keys(KEY[C.face]); await d.step(8); await d.A.keys(0); await d.step(16);
    for (let i = 0; i < 40 && (await loaded(d.A)); i++) { await d.A.keys(KEY.A); await d.step(4); await d.A.keys(0); await d.step(36); }
    for (let i = 0; i < 20 && (await d.A.r8(A.sGlobalScriptContextStatus)) !== 2; i++) await d.step(10);
    t.check('A cut the tree with the game\'s own Cut', !(await loaded(d.A)) && (await flag(d.A, tree)) === 1 && (await inOverworld(d.A)));
    await d.step(120);
    t.check('B still holds nothing of it, its flag unset', !(await loaded(d.B)) && (await flag(d.B, tree)) === 0,
      `fo_in ${await d.B.lua('return tostring(coop.client.npcs.stats.fo_in)')}`);

    const off = await walkTo(d, d.A, ...C.away);
    const [near, past] = C.path;
    const p = await walkTo(d, d.B, ...near);
    await d.step(60);
    t.check('B walked up to where the game loads the tree', p[near[0]] === near[1] && p.group === C.group && p.map === C.map,
      `A ${posStr(off)}, B ${posStr(p)}`);
    t.check('the tree is gone in B\'s game', !(await loaded(d.B)) && (await flag(d.B, tree)) === 1,
      (await loaded(d.B)) ? 'it stands' : `flag ${await flag(d.B, tree)}`);
    const q = await walkTo(d, d.B, ...past);
    t.check('B walks on through where it stood', q[past[0]] === past[1], posStr(q));
    t.check('B has its controls, no script left', (await d.B.r8(A.sGlobalScriptContextStatus)) === 2 && (await d.B.r8(A.sLockFieldControls)) === 0);
  } finally { await d.close(); }
}
