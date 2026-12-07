// SPDX-License-Identifier: GPL-3.0-or-later

// rr41-wild-legendary: Radical Red's own one-off wild legendary under the `legendaries` rule. Victory Road
// 2F's Suicune (flag 0x10B9, object 16 of map 1.40, a `setwildbattle` of the hack) was a shared flag, so one player closing it closed it
// for both. The generator now lists the flag among flags.lua's `legend` (a private generator, G.wildLegend).
// The bench's lead disobeys in a wild legendary's battle, so nobody wins the fight here: the scenario proves the rule by the
// flag state and by the encounter being offered to the partner. A closes the encounter the way the script does (its flag, the object
// hidden) and B, facing their Suicune, either still gets the battle ("each") or no longer does ("thrower").
// Invented memory setup (it does not exist in the game): both appear next to the Suicune, A with 0x10B9 set from memory.
import { KEY } from '../lib/emu.mjs';
import { pos, posStr, flag, flagSet, setFlag, givePokemon, objActive, inOverworld } from '../lib/game.mjs';
import { bothAt } from './shared-hm-tm-key-items.mjs';
import { REC } from '../lib/addr.mjs';

export const title = 'Radical Red\'s own wild Suicune (Victory Road 2F): "each" leaves B their copy, "thrower" closes it for both';
export const unlocked = true;
export function skip() {
  if (REC.id !== 'rr41') return 'needs Radical Red 4.1 (the hack\'s own one-off wild encounter)';
  return undefined;
}

const SUICUNE_FLAG = 0x10B9, LID = 16, GROUP = 1, MAP = 40;
// the Suicune stands at (18,6): A below it facing up, B at its right facing left
const WHERE = { a: [18, 7], b: [19, 6], aFace: 'UP', bFace: 'LEFT' };
const lead = { species: 283, level: 100, exp: 1059860, hp: 999, stat: 999, moves: [[57, 15]] };

const face = async (d, e, key) => { await e.keys(KEY[key]); await d.step(4); await e.keys(0); await d.step(16); };
// e presses A at the Suicune; whether a battle began (the script is not followed to its end)
async function talk(d, e, dir) {
  await face(d, e, dir);
  for (let i = 0; i < 40; i++) {
    await e.keys(KEY.A); await d.step(4); await e.keys(0); await d.step(12);
    if (!(await inOverworld(e))) return true;
  }
  return false;
}

export default async function (t, states) {
  const prep = async (d) => { for (const e of [d.A, d.B]) await givePokemon(e, lead); };
  // (1) "each" (the default)
  let d = await bothAt(states, GROUP, MAP, WHERE.a, WHERE.b, prep);
  try {
    t.note('invented setup: a level 100 lead per player, both next to the Victory Road Suicune, A with its flag set from memory');
    t.check('setup: the Suicune is in both games', (await objActive(d.A, LID)) && (await objActive(d.B, LID)),
      `A ${posStr(await pos(d.A))} B ${posStr(await pos(d.B))}; rule ${await d.A.lua('return coop.client:_rules().legendaries')}`);
    await setFlag(d.A, SUICUNE_FLAG);
    await d.step(300); // the shared story would have arrived by now
    t.check('(1) "each": A\'s flag stays in A and B\'s flag is still 0, the Suicune still in B\'s game',
      (await flag(d.A, SUICUNE_FLAG)) === 1 && (await flag(d.B, SUICUNE_FLAG)) === 0 && (await objActive(d.B, LID)),
      `flag A ${await flag(d.A, SUICUNE_FLAG)} B ${await flag(d.B, SUICUNE_FLAG)}`);
    const b = await talk(d, d.B, WHERE.bFace);
    t.check('(1) "each": B talks to their Suicune and the battle starts', b, `B battled ${b}`);
  } finally { await d.close(); }

  // (2) "thrower": the rule is the host's (A); B adopts it from the "ru" message
  d = await bothAt(states, GROUP, MAP, WHERE.a, WHERE.b, async (x) => {
    await prep(x);
    await x.A.lua('coop.client.pair.rules = { legendaries = "thrower" }');
  });
  try {
    const rule = await d.until(async () => (await d.B.lua('return coop.client:_rules().legendaries')) === 'thrower', { max: 300 });
    t.check('(2) the host\'s "thrower" rule reaches the guest', rule >= 0, await d.B.lua('return coop.client:_rules().legendaries'));
    await setFlag(d.A, SUICUNE_FLAG);
    const set = await flagSet(d, d.B, SUICUNE_FLAG);
    const gone = await d.until(async () => !(await objActive(d.B, LID)), { max: 300 });
    t.check('(2) "thrower": A\'s flag reaches B and the Suicune disappears in their game', set === 1 && gone >= 0,
      `flag B ${set}; ${d.B.logs.filter((l) => /removed/.test(l)).join(' / ') || 'no log'}`);
    const b = await talk(d, d.B, WHERE.bFace);
    t.check('(2) "thrower": B can no longer battle it', !b && (await inOverworld(d.B)), `B battled ${b}`);
  } finally { await d.close(); }
}
