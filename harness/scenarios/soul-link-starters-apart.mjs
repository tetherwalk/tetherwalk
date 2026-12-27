// SPDX-License-Identifier: GPL-3.0-or-later

// soul-link-starters-apart: Soul Link + first encounter. The starter's area has wild Pokémon too, so the starters are a pair of
// their own, not linked by that area. (1) Both have their starter and a Ball; A, alone, runs from the first wild Pokémon of the
// area: the area is failed for the pair and both starters stay alive and unmarked. (2) A save that lost them before this rule
// (both marked) gets them back. (3) A's starter faints in a wild battle: B's starter falls with it, B's other Pokémon does not.
// Emerald: the starters are chosen at Birch's bag as in starters-in-parallel, and the area is Route 101 itself.
// Invented memory setup (it does not exist in the game): 1 Master Ball each; the second Pokémon of B (met elsewhere), given
// before (3); in (2), the fallen marks and the save's "old marks looked at" bit; in (3), the wild battle's HP of A's starter set
// to 1. On FireRed also the starters (given: met in Pallet Town at level 5) and the encounter, in Route 1's grass with the map
// section of the header set to Pallet Town's (whose own wild Pokémon are only in the water).
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, MON, givePokemon, inOverworld, BM, PLAYER_PARTY } from '../lib/game.mjs';
import { PLACE, FAMILY, REC } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';
import { pairState, strong, ACTION_CURSOR, MOVE_CURSOR, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { encounter, RUN_AT } from './wild-pair-battle.mjs';
import { balls, setHp, menuOf } from './wild-pair-catch-one-rule.mjs';
import { atTheBalls, playThrough } from './starters-in-parallel.mjs';
import { rule, give, setMet, section, state, fmt } from './soul-link-pair-catch.mjs';

export const title = 'Soul Link: a failed first encounter in the starter\'s area leaves both starters; a fallen starter takes the partner\'s';
export const unlocked = true;
export const skip = () => (REC.id === 'rr41' ? 'not tried on Radical Red (its starters and boxes are another case)' : undefined);

const FR = FAMILY === 'frlg';
const START_SEC = FR ? 0x58 : 0x10; // MAPSEC_PALLET_TOWN, MAPSEC_ROUTE_101
const LEVEL = 5;

// a given Pokémon becomes a received starter: met level (origins, bits 0-6 of Misc +2), with its checksum
async function metAtLevel(e, slot) {
  const a = PLAYER_PARTY + slot * MON.bytes;
  await e.w16(a + 28, ((await e.r16(a + 28)) + LEVEL) & 0xffff);
  await e.w16(a + 70, (await e.r16(a + 70)) + LEVEL);
}
async function givenStarters(d) {
  for (const [e, sp] of [[d.A, 1], [d.B, 7]]) {
    await givePokemon(e, strong(sp, [[GROWL, 40], [TACKLE, 35]]));
    await setMet(e, 0, START_SEC);
    await metAtLevel(e, 0);
  }
}
// Birch's bag: A takes the default ball, B the one to its right, and each plays its first battle and the lab
async function chosenStarters(t, d) {
  await d.A.press(KEY.A, 4, 4); await d.step(60);
  await d.A.press(KEY.A, 4, 4); await d.step(30);
  await d.B.press(KEY.RIGHT, 4, 20); await d.step(10);
  await d.B.press(KEY.A, 4, 4); await d.step(60);
  await d.B.press(KEY.A, 4, 4); await d.step(30);
  const used = await playThrough(d, d.A, { max: 1500, also: d.B });
  await d.step(120);
  t.check('both take their starter at Birch\'s bag and are free after the first battle', used >= 0, `${used} presses`);
}

const bits = (e) => e.lua(`local c, M = coop.client.challenge, require("lib.challenge")
  local p, sec = c.peer_f, ${START_SEC}
  return string.format("seen %s failed %s partner %s flags %d", tostring(M.area_seen(c.save, sec)), tostring(M.area_failed(c.save, sec)),
    tostring(p ~= nil and (p:byte(sec // 8 + 1) >> (sec % 8)) & 1 == 1), c.save.mem.read8(c.save:home() + (M.STARTER_OFF or 0x60) + 2))`);

// A, in the grass, walks into a wild battle of its own
async function wildBattle(t, d, name) {
  const G = PLACE.grass;
  await teleport(d, d.A, G.group, G.map, G.x, G.y);
  await d.step(60);
  if (FR) await d.A.w8(A.gMapHeader + 0x14, START_SEC);
  const sec = await section(d.A);
  const legs = await encounter(d, d.A);
  t.check(name, legs >= 0 && sec === START_SEC && (await pairState(d.A)) === 'nil', `${legs} legs, section ${sec}, B pair ${await pairState(d.B)}`);
}
// A presses its way out of the battle; `act` picks the action of each turn
async function finish(d, act) {
  let n = 0;
  for (; n < 900 && !(await inOverworld(d.A)); n++) {
    await act();
    await d.A.keys(KEY.A); await d.step(4); await d.A.keys(0); await d.step(14);
  }
  await d.step(900); // the fallen area reaches the partner and each game buries while its player is free
  return n < 900;
}

export default async function (t, states) {
  if (PLACE.wildWhy) { t.note(`not on this game yet: ${PLACE.wildWhy}`); return; }
  const scene = !FR && !PLACE.startersWhy && !PLACE.starterScreen;
  if (!scene && !FR) { t.note('not on this game: no starter choice at Birch\'s bag'); return; }
  let d;
  if (scene) d = await atTheBalls(t, states);
  else { d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot }); await d.connect(); }
  try {
    if (scene) await chosenStarters(t, d);
    else {
      t.note('invented setup: the starters are given, met in Pallet Town at level 5');
      await givenStarters(d);
    }
    await d.step(60);
    await rule(d, 'soul_link', true);
    await rule(d, 'first_encounter', true);
    await d.step(120);
    for (const e of d.all) await balls(e, 1);
    const mine = { A: (await state(d.A))[0].sp, B: (await state(d.B))[0].sp };
    const alive = (p, sp) => p.length === 1 && p[0].sp === sp && !p[0].marked && p[0].hp > 0;
    const starters = async (name) => {
      const a = await state(d.A), b = await state(d.B);
      t.check(name, alive(a, mine.A) && alive(b, mine.B), `A ${fmt(a)}; B ${fmt(b)}; A ${await bits(d.A)}; B ${await bits(d.B)}`);
    };
    await starters('both have their starter, alive and unmarked');

    // (1) the failed encounter
    await wildBattle(t, d, '(1) A, alone, meets the first wild Pokémon of the starter\'s area');
    const ran = await finish(d, async () => { await d.A.w8(ACTION_CURSOR, RUN_AT); });
    t.check('(1) A runs from it', ran, await d.diag());
    await starters('(1) both starters are alive and unmarked on both sides');
    const at = { A: await bits(d.A), B: await bits(d.B) };
    t.check('(1) the area is used up for both: failed in A\'s save, told to B', /seen true failed true/.test(at.A) && /partner true/.test(at.B),
      JSON.stringify(at));

    // (2) a save that lost its starters before this rule
    for (const e of d.all) {
      await e.lua(`local c, M = coop.client.challenge, require("lib.challenge")
        local mon, at = require("lib.mon"), c.save:home() + (M.STARTER_OFF or 0x60) + 2
        c.mem.write8(at, c.mem.read8(at) & ~(M.STARTER_SETTLED or 2))
        mon.mark_at(c.mem, ${PLAYER_PARTY}) return "ok"`);
    }
    const lost2 = [await state(d.A), await state(d.B)];
    t.check('(2) both starters are marked before the look', lost2.every((p) => p[0].marked), lost2.map(fmt).join('; '));
    await d.step(600);
    await starters('(2) both marked as an old version left them: both get their starter back');

    // (3) a starter that really faints
    await give(d.B, FR ? 16 : 288, 1, 2, START_SEC + 1);
    await d.step(120);
    await wildBattle(t, d, '(3) A meets another wild Pokémon there');
    await d.until(() => inOverworld(d.A).then((ow) => !ow), { max: 120 });
    // the wild one outlasts A's move, which would end the battle first when the turn's rolls (they follow the frames the network
    // took) are unkind; written once, at the first action menu (a later write would fight the health bar's animation)
    let tough = false;
    const lost = await finish(d, async () => {
      await d.A.w8(ACTION_CURSOR, 0); await d.A.w8(MOVE_CURSOR, 0); // FIGHT, Growl or whatever the first move is
      if (await d.A.r16(A.gBattleMons + BM.hp)) await d.A.w16(A.gBattleMons + BM.hp, 1);
      if (!tough && await menuOf(d.A, 0)) { await setHp(d.A, 1, 999); tough = true; }
    });
    t.check('(3) A\'s starter faints and the battle ends', lost, await d.diag());
    const a = await state(d.A), b = await state(d.B);
    t.check('(3) A\'s starter is fallen', a.length === 1 && a[0].marked, fmt(a));
    t.check('(3) the partner\'s starter falls with it, not the partner\'s other Pokémon',
      b.length === 1 && b[0].sp !== mine.B && !b[0].marked && b[0].hp > 0, `B ${fmt(b)}; ${await bits(d.B)}`);
  } finally { await d.close(); }
}
