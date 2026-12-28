// SPDX-License-Identifier: GPL-3.0-or-later

// randomizer-with-challenges: the randomizer and the challenge rules together in a pair (random wild Pokémon + permadeath,
// first encounter, dupes clause and Soul Link). (1) both games hold the same randomized wild tables, and not the game's own;
// (2) a pair wild battle shows both players the same two Pokémon, none of them one of the route's own; (3) B catches: B holds
// that randomized species, met on the route, nobody is buried and the area is spent for B only (the thrower; soul-link-pair-catch); (4) A's Pokémon from that route
// faints: it is buried, and so is the partner's linked one (Soul Link works on a randomized catch).
// Invented memory setup: FLAG_SYS_POKEMON_GET cleared while the settings are chosen; then as soul-link-pair-catch (1 Master Ball each, wild HP 1 and 999, Pokémon met on the route), A with a
// second Pokémon from elsewhere so its party is never empty; the faint is HP 0 written into the party.
import { Duo } from '../lib/duo.mjs';
import { A, BM, MON, givePokemon, PLAYER_PARTY } from '../lib/game.mjs';
import { chooseMove, waitTurn, pairState, strong, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { bothToRoute101, encounter } from './wild-pair-battle.mjs';
import { balls, armBall, throwBall, nickAndFinish, setHp, pinTurnRolls, menuOf } from './wild-pair-catch-one-rule.mjs';
import { SP, rule, setMet, section, state, fmt, areas } from './soul-link-pair-catch.mjs';
import { rule as hostRule, setStarted } from './randomizer-scaled-wild.mjs';
import { PLACE, SPECIES, FAMILY, REC } from '../lib/addr.mjs';

export const title = 'randomizer with challenge rules in a pair: same random world, same random encounter, catch and Soul Link';
export const unlocked = true;
// Radical Red has its own randomizer: the app hides the mod's (lib/randomizer.lua RND_HIDDEN_ON_HACKS)
export const skip = () => (REC.id === 'rr41' ? 'the mod\'s randomizer is not offered on Radical Red (it has its own)' : undefined);

const FR = FAMILY === 'frlg';
const RAZOR_LEAF = 75;
// the first route's own Pokémon: Pidgey and Rattata (FireRed, LeafGreen), Wurmple, Poochyena and Zigzagoon (Emerald)
const OWN = FR ? [16, 19] : [290, 286, 288];
const SEED = 612;
const RULES = ['permadeath', 'first_encounter', 'dupes_clause', 'soul_link'];

// every species slot of the wild tables, as this game's ROM holds them now
export const wildTables = (e) => e.lua(`local rnd = require("lib.randomizer"); local out = {}
  for _, a in ipairs((rnd.wild_addrs(coop.client.env.mem))) do out[#out + 1] = coop.client.env.mem.read16(a) end
  return table.concat(out, ",")`);
// the mod tells Pokémon apart by personality and trainer id, which the bench leaves 0: each gets its own. Equal words keep the
// data readable (their XOR is the key) and a multiple of 24 keeps the order of its parts.
const own = async (e, slot, n) => {
  const a = PLAYER_PARTY + slot * MON.bytes;
  if (MON.flat) { await e.w32(a, 24 * n); return; }
  await e.w32(a, 24 * n); await e.w32(a + 4, 24 * n);
};
const hurt = (e, slot) => e.w16(PLAYER_PARTY + slot * MON.bytes + MON.hp, 0);

export default async function (t, states) {
  if (PLACE.wildWhy) { t.note(`not on this game yet: ${PLACE.wildWhy}`); return; }
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    // the settings first: the randomizer's are fixed once a game has its first Pokémon
    const before = await wildTables(d.A);
    for (const e of d.all) await setStarted(e, 0);
    await hostRule(d, 'rnd_seed', SEED);
    await hostRule(d, 'rnd_wild', 'total');
    for (const k of RULES) await rule(d, k, true);
    for (const e of d.all) await setStarted(e, 1); // the game begins with these settings
    await d.step(120);
    await givePokemon(d.A, strong(SP[0], [[RAZOR_LEAF, 25], [GROWL, 40]], { slot: 0, count: 2 }));
    await givePokemon(d.A, strong(SP[1], [[GROWL, 40], [TACKLE, 35]], { slot: 1, count: 2 }));
    await givePokemon(d.B, strong(SP[2], [[GROWL, 40], [TACKLE, 35]]));
    await own(d.A, 0, 3); await own(d.A, 1, 7); await own(d.B, 0, 11);
    for (const e of d.all) await balls(e, 1);
    await armBall(d);
    const tables = [await wildTables(d.A), await wildTables(d.B)];
    const moved = tables[0].split(',').filter((s, i) => s !== before.split(',')[i]).length;
    t.check('(1) both games hold the same randomized wild tables, not the game\'s own', tables[0] === tables[1] && moved > 100,
      `${tables[0].split(',').length} slots, ${moved} changed, same ${tables[0] === tables[1]}`);

    await bothToRoute101(d);
    const sec = await section(d.A);
    await setMet(d.A, 0, sec); await setMet(d.A, 1, sec + 1); await setMet(d.B, 0, sec);
    const legs = await encounter(d, d.A);
    const turn = await waitTurn(d, { max: 3 * 3600 });
    if (process.env.RC_DEBUG) for (const e of d.all) console.log('enemy', e.name, await e.lua(`local mon = require("lib.mon"); local pair = require("lib.pair"); local m = coop.client.env.mem; local A = require("data.symbols").addr
      local out = {}; for i = 0, 2 do out[#out + 1] = mon.species(m.readRange(A.gEnemyParty + i * pair.MON_BYTES, pair.MON_BYTES)) end; return table.concat(out, " ")`));
    // each game's own copy of the wild side (the guest's battle structs stay empty; its enemy party is the host's)
    const wild = async (e) => JSON.parse(await e.lua(`local mon, pair = require("lib.mon"), require("lib.pair"); local out = {}
      for i = 0, 5 do local sp = mon.species(coop.client.env.mem.readRange(require("data.symbols").addr.gEnemyParty + i * pair.MON_BYTES, pair.MON_BYTES))
        if sp ~= 0 then out[#out + 1] = sp end end
      return require("lib.json").encode(out)`));
    await d.until(async () => (await wild(d.A)).length >= 2 && (await wild(d.B)).length >= 2, { max: 3600 });
    const seen = [await wild(d.A), await wild(d.B)];
    t.check('(2) a pair wild battle: both see the same two Pokémon, none of the route\'s own',
      legs >= 0 && turn && (await pairState(d.B)) === 'battle' && seen[0].length === 2 && String(seen[0]) === String(seen[1]) && seen[0].every((s) => !OWN.includes(s)),
      `A sees ${seen[0]}, B sees ${seen[1]}, the route's own are ${OWN}`);

    if (PLACE.grass.sturdy) await d.A.w16(A.gBattleMons + BM.bytes + BM.hp, 1); else await setHp(d.A, 1, 1);
    await setHp(d.A, 3, 999);
    await pinTurnRolls(d);
    await chooseMove(d, d.A, 0, 0);
    await d.until(() => menuOf(d.B, 2), { max: 3 * 3600 });
    await chooseMove(d, d.B, 2, 0);
    await waitTurn(d, { fresh: true, max: 3 * 3600 });
    await chooseMove(d, d.A, 0, 1);
    await throwBall(d);
    await nickAndFinish(d, d.B);
    await d.step(600);
    const sb = await state(d.B), sa = await state(d.A);
    const caught = sb[1];
    const at = [await areas(d.A, sec), await areas(d.B, sec)];
    t.check('(3) B holds the caught random Pokémon, met on the route; nobody is buried; the area is spent for B only, A\'s encounter is still to come; failed for neither',
      sb.length === 2 && seen[0].includes(caught.sp) && caught.met === sec && [...sa, ...sb].every((m) => !m.marked && m.hp > 0)
      && at[0] === 'false false' && at[1] === 'true false', `caught ${caught?.sp} of ${seen[0]}; A ${fmt(sa)}; B ${fmt(sb)}; areas ${at}`);

    await hurt(d.A, 0);
    const gone = await d.until(async () => (await state(d.B)).some((m) => m.marked || m.hp === 0) || (await state(d.B)).length < 2,
      { max: 3600 });
    await d.step(600);
    const a2 = await state(d.A), b2 = await state(d.B);
    const stillA = a2.filter((m) => !m.marked && m.hp > 0), stillB = b2.filter((m) => !m.marked && m.hp > 0);
    t.check('(4) A\'s Pokémon from the route faints: it is buried, and so is the partner\'s linked one',
      gone >= 0 && stillA.length === 1 && stillA[0].sp === SP[1] && stillB.length < 2, `${gone} frames; A ${fmt(a2)}; B ${fmt(b2)}`);
    const errs = [...d.A.logs, ...d.B.logs].filter((l) => /stack traceback|Lua error/i.test(l));
    t.check('no script error', errs.length === 0, errs.slice(0, 3).join(' | '));
  } finally { await d.close(); }
}
