// SPDX-License-Identifier: GPL-3.0-or-later

// legendaries-rule (.1): one-of-a-kind legendaries according to the `legendaries` rule (docs/settings.md), with Regirock in the Desert Ruins.
// (1) "each" (the default): A beats their Regirock (native 1-on-1 battle); in B's game Regirock is still there, its
// flag stays at 0, and B battles and beats theirs. (2) "thrower" (host's rule, A): A beats Regirock; the flag reaches B,
// Regirock disappears in their game and B can no longer battle it.
// Beating and catching close the encounter with the same flag (FLAG_DEFEATED_REGIROCK): the bench beats it (no Poké Balls to throw).
// Invented memory setup (it does not exist in the game): both appear next to Regirock, each with a level
// 100 Pokémon (stats 999, only Surf) and the 8th badge set (so that a level 100 Pokémon from another trainer obeys).
import { KEY } from '../lib/emu.mjs';
import { pos, posStr, flag, flagSet, setFlag, givePokemon, setVar, objActive, runScript, inOverworld } from '../lib/game.mjs';
import { bothAt } from './shared-hm-tm-key-items.mjs';
import { PLACE, K } from '../lib/addr.mjs';

// the legendary per ROM (PLACE.legendary): Emerald's Regirock, FireRed's Zapdos
// (PLACE.legendaryWhy: why this game has no such place yet; the scenario returns with it)
const L = PLACE.legendary ?? {};
export const title = `one-of-a-kind legendary (${L.name ?? 'none here'}): "each" has each player battle it; "thrower" closes it for both`;
export const unlocked = true;

const DEFEATED = L.flag, REGI_LID = L.lid, BADGE8 = K.FLAG_BADGE08_GET;
// PLACE.legendary.lead: a game whose lead must differ (Radical Red's level cap makes a level 100 stranger disobey: measured, its Surf never ran)
const strong = { species: 283, level: 100, exp: 1059860, hp: 999, stat: 999, moves: [[57, 15]], ...PLACE.legendary?.lead };

async function prep(d) {
  // Repel: the cave floor of the Power Plant has wild encounters (a Magneton paired battle on the walk in, BPGD); the level 100 lead keeps them away
  for (const e of [d.A, d.B]) { await givePokemon(e, strong); await setFlag(e, BADGE8); await setVar(e, K.VAR_REPEL_STEP_COUNT - 0x4000, 250); }
}
const face = async (d, e, key) => { await e.keys(KEY[key]); await d.step(4); await e.keys(0); await d.step(16); };
// e talks to Regirock and presses A (Fight, Surf) until the battle and the script end; returns whether it got to battle
async function fight(d, e, dir, max = 600) {
  await face(d, e, dir);
  let battled = false;
  const n = await runScript(d, e, { max, key: async () => { if (!(await inOverworld(e))) battled = true; return KEY.A; } });
  return { battled, n };
}

export default async function (t, states) {
  if (PLACE.legendaryWhy) { t.note(`no one-of-a-kind legendary on this game yet: ${PLACE.legendaryWhy}`); return; }
  // (1) "each"
  let d = await bothAt(states, L.group, L.map, L.a, L.b, prep); // Emerald: Regirock at (8,7)
  try {
    t.note('invented setup: a level 100 Mudkip (stats 999, Surf) per player and the 8th badge set');
    t.check(`setup: both next to ${L.name}, which is in both games`, (await objActive(d.A, REGI_LID)) && (await objActive(d.B, REGI_LID)),
      `A ${posStr(await pos(d.A))} B ${posStr(await pos(d.B))}; rule ${await d.A.lua('return coop.client:_rules().legendaries')}`);
    const a = await fight(d, d.A, L.aFace);
    await d.step(300); // the shared story would have arrived by now (read every 20 frames)
    t.check(`(1) "each": A battles and beats ${L.name}; in B's game its flag stays at 0 and ${L.name} is still there`,
      a.battled && a.n >= 0 && (await flag(d.A, DEFEATED)) === 1 && !(await objActive(d.A, REGI_LID)) &&
      (await flag(d.B, DEFEATED)) === 0 && (await objActive(d.B, REGI_LID)),
      `A battled ${a.battled} (${a.n} presses), flag A ${await flag(d.A, DEFEATED)} B ${await flag(d.B, DEFEATED)}`);
    const b = await fight(d, d.B, L.bFace);
    t.check(`(1) "each": B battles and beats their own ${L.name}`, b.battled && b.n >= 0 && (await flag(d.B, DEFEATED)) === 1 && !(await objActive(d.B, REGI_LID)),
      `B battled ${b.battled} (${b.n} presses), flag B ${await flag(d.B, DEFEATED)}`);
  } finally { await d.close(); }

  // (2) "thrower": the rule is the host's (A); B adopts it from the "ru" message
  d = await bothAt(states, L.group, L.map, L.a, L.b, async (x) => {
    await prep(x);
    await x.A.lua('coop.client.pair.rules = { legendaries = "thrower" }');
  });
  try {
    const rule = await d.until(async () => (await d.B.lua('return coop.client:_rules().legendaries')) === 'thrower', { max: 300 });
    t.check('(2) the host\'s "thrower" rule reaches the guest', rule >= 0, await d.B.lua('return coop.client:_rules().legendaries'));
    const a = await fight(d, d.A, L.aFace);
    const set = await flagSet(d, d.B, DEFEATED);
    const gone = await d.until(async () => !(await objActive(d.B, REGI_LID)), { max: 300 });
    t.check(`(2) "thrower": A beats ${L.name}; the flag reaches B and ${L.name} disappears in their game`,
      a.battled && set === 1 && gone >= 0, `A battled ${a.battled}; flag B ${set}; ${d.B.logs.filter((l) => /removed/.test(l)).join(' / ') || 'no log'}`);
    const b = await fight(d, d.B, L.bFace, 10);
    t.check('(2) "thrower": B can no longer battle it (presses A where it was and nothing happens)', !b.battled && (await inOverworld(d.B)),
      `B battled ${b.battled}, script ${b.n}`);
  } finally { await d.close(); }
}
