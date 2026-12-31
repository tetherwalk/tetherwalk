// SPDX-License-Identifier: GPL-3.0-or-later

// field-cut-back: a cut tree (or a smashed rock) stays that way for whoever comes to the map while a player who has it so
// is there. It stands again only in the game of the one who left the map, so without telling it again the arriving player
// would face a tree the other no longer sees. A really cuts it (a badge, a Pokémon with the move, the object's own script),
// then:
//   - B comes to the map for the first time: it is gone;
//   - both leave: it stands again in both games;
//   - B saw it go, leaves and comes back while A stays: gone;
//   - A, who did it, leaves and comes back while B stays: gone.
// Trees: Cerulean City (FireRed/LeafGreen, Radical Red), Route 104 (Emerald). Rocks: Kindle Road, Route 115.
export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, flag, setFlag, setVar, givePokemon, giveOwn, giveItem, inOverworld, runFromBattle } from '../lib/game.mjs';
import { FAMILY, REC, flagId } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';
import { objects } from './npc-sync-walkers.mjs';

export const title = 'field obstacles: whoever comes to a map finds cut or smashed what the partner there has';

// lid: the object's template; a: where A stands, facing `face`; off: A's steps off its tile [axis, value, key]
const RR = REC.id === 'rr41';
const CUT = { what: 'tree', move: 15, hm: RR ? 339 : 0 }; // Radical Red's tree asks for the item in the bag too
const SMASH = { what: 'rock', move: 249, hm: RR ? 344 : 0 };
const CASES = {
  frlg: [
    // (before the S.S. Ticket, Cerulean parks two people on the tiles beside the tree)
    { ...CUT, group: 3, map: 3, lid: 9, badge: 'FLAG_BADGE02_GET', story: ['FLAG_GOT_SS_TICKET'], a: [26, 31], face: 'DOWN',
      off: ['y', 29, 'UP'] },
    { ...SMASH, group: 3, map: 45, lid: 14, badge: 'FLAG_BADGE06_GET', a: [7, 104], face: 'RIGHT', off: ['y', 106, 'DOWN'] },
  ],
  emerald: [
    { ...CUT, group: 0, map: 19, lid: 30, badge: 'FLAG_BADGE01_GET', a: [34, 22], face: 'RIGHT', off: ['x', 36, 'RIGHT'] },
    // (off to the east: a trainer below looks up the column to the west)
    { ...SMASH, group: 0, map: 30, lid: 15, badge: 'FLAG_BADGE03_GET', a: [28, 50], face: 'RIGHT', off: ['x', 31, 'RIGHT'] },
  ],
};
const VAR_REPEL = 0x20; // VAR_REPEL_STEP_COUNT: with a strong lead no wild Pokémon comes out of the rock

export function skip() {
  return CASES[FAMILY] ? undefined : 'the trees and rocks of this run are Emerald\'s and FireRed / LeafGreen\'s';
}

export default async function (t, states) {
  // Radical Red's Kindle Road rocks have no temporary flag (they are not told: the flag is the story's): its tree only
  for (const C of CASES[FAMILY].filter((c) => !RR || c.what === 'tree')) await one(t, states, C);
}

async function one(t, states, C) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(120);
    await setFlag(d.A, flagId(C.badge));
    const mon = { level: 100, exp: 1059860, hp: 300, stat: 300, moves: [[C.move, 30]] };
    if (C.hm) { await giveOwn(d.A, mon); await giveItem(d.A, C.hm); } else await givePokemon(d.A, mon);
    for (const f of C.story ?? []) for (const e of [d.A, d.B]) await setFlag(e, flagId(f));
    const home = await pos(d.A);
    const come = async (e) => { await teleport(d, e, C.group, C.map, C.a[0], C.a[1]); await d.step(90); };
    const leave = async (e) => { await teleport(d, e, home.group, home.map, home.x, home.y); await d.step(90); };
    const there = async (e) => Boolean((await objects(e))[C.lid]);
    const name = (s) => `${C.what}: ${s}`;
    let own;
    const state = async (e) => `${posStr(await pos(e))}, ${C.what} ${(await there(e)) ? 'stands' : 'gone'}, flag ${await flag(e, own)}`;
    const gone = async (s, e) => t.check(name(s), !(await there(e)) && (await flag(e, own)) === 1 && (await inOverworld(e))
      && (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await e.r8(A.sLockFieldControls)) === 0, await state(e));
    const stands = async (s, e) => t.check(name(s), (await there(e)) && (await flag(e, own)) === 0, await state(e));
    const cut = async () => {
      if (C.what === 'rock') await setVar(d.A, VAR_REPEL, 250);
      await d.A.keys(KEY[C.face]); await d.step(8); await d.A.keys(0); await d.step(16);
      for (let i = 0; i < 40 && (await there(d.A)); i++) { await d.A.keys(KEY.A); await d.step(4); await d.A.keys(0); await d.step(36); }
      await d.step(60);
      if (!(await inOverworld(d.A))) await runFromBattle(d.A);
      for (let i = 0; i < 20 && (await d.A.r8(A.sGlobalScriptContextStatus)) !== 2; i++) await d.step(10);
      await gone('A removed it with the game\'s own field move', d.A);
      const [axis, to, key] = C.off;
      for (let i = 0; i < 8 && (await pos(d.A))[axis] !== to; i++) await d.walk(d.A, key, 1);
      await d.step(90);
    };

    await come(d.A);
    own = Number(await d.A.lua(`return tostring(coop.client.npcs.tpl[${C.lid}].flag)`));
    await cut();
    await come(d.B);
    await gone('first arrival after it: gone in B\'s game', d.B);
    const at = [C.a[0] + (C.face === 'RIGHT' ? 1 : 0), C.a[1] + (C.face === 'DOWN' ? 1 : 0)];
    const q = await d.walk(d.B, C.face, 1);
    t.check(name('B walks on through where it stood'), q.x >= at[0] && q.y >= at[1], posStr(q)); // (a step may be two)
    await d.step(60);

    await leave(d.B); await leave(d.A);
    await come(d.A); await come(d.B);
    await stands('both left and came back: it stands for A', d.A);
    await stands('both left and came back: it stands for B', d.B);

    await cut();
    await gone('B was there: gone in B\'s game', d.B);
    await leave(d.B);
    await come(d.B);
    await gone('B left and came back while A stayed: gone in B\'s game', d.B);

    await leave(d.A);
    await come(d.A);
    await gone('A, who did it, left and came back while B stayed: gone in A\'s game', d.A);
    await gone('... and still gone in B\'s game', d.B);
  } finally { await d.close(); }
}
