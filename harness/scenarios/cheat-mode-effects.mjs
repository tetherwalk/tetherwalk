// SPDX-License-Identifier: GPL-3.0-or-later

// cheat-mode-effects: what cheat mode does, once enabled. Rare Candies and the three Balls never run out (the bag is topped up to 99),
// any item in any quantity, money (set, add, capped at 999,999), badges (given and taken away, the badge also reaches B), and
// guaranteed fleeing: with the lead Pokémon made far slower than the wild one the native formula cannot succeed on the first try
// (speed x 128 / enemy speed is 0), so without the cheat the first Run fails and with it the first Run always works.
// Invented memory setup (it does not exist in the game): a level 20 Pokémon through memory; in the battle the speeds are
// written into gBattleMons (pret, bench only).
export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { A, pos, flag, givePokemon, warpVia, walkIntoBattle, inOverworld, bagCount, BATTLE_MONS, BATTLE_MON_BYTES } from '../lib/game.mjs';
import { KEY } from '../lib/emu.mjs';
import { lua } from './joint-save.mjs';
import { route101Done } from './wild-pair-battle.mjs';
import { fn, flagId, PLACE, K } from '../lib/addr.mjs';

export const title = 'cheats: candies and balls topped up, items, money, badges, guaranteed fleeing (and nothing before enabling)';

const CANDY = K.ITEM_RARE_CANDY, POKE = K.ITEM_POKE_BALL, GREAT = K.ITEM_GREAT_BALL, ULTRA = K.ITEM_ULTRA_BALL, MASTER = K.ITEM_MASTER_BALL, BADGE1 = flagId('FLAG_BADGE01_GET');
const CHOOSE_ACTION_INPUT = fn('HandleInputChooseAction#1');
const SPEED = (i) => BATTLE_MONS + i * BATTLE_MON_BYTES + 6; // gBattleMons[i].speed

// The introduction and the texts between turns run on their own except for those that wait for A (the bench's Pokémon has no nickname:
// "Go!!"), so A is pressed until the player's controller waits in the action menu (HandleInputChooseAction, pret, reference only)
async function menuReady(d, e) {
  for (let i = 0; i < 150 && (await e.r32(A.gBattlerControllerFuncs)) !== CHOOSE_ACTION_INPUT; i++) { await e.press(KEY.A, 4, 4); await d.step(16); }
  return (await e.r32(A.gBattlerControllerFuncs)) === CHOOSE_ACTION_INPUT;
}

// One attempt to run (RUN: down, right, A; the cursor sticks at RUN, so it works wherever it starts). True if the battle ended; false
// if the action menu came back (a new turn: the Run failed)
async function tryRun(d, e) {
  if (!(await menuReady(d, e))) return false;
  await d.step(10);
  await e.press(KEY.DOWN, 4, 20); await e.press(KEY.RIGHT, 4, 20); await e.press(KEY.A, 4, 4);
  await d.step(60);
  for (let i = 0; i < 120; i++) {
    if (await inOverworld(e)) { await d.step(60); return true; }
    if ((await e.r32(A.gBattlerControllerFuncs)) === CHOOSE_ACTION_INPUT) return false;
    await e.press(KEY.A, 4, 4); await d.step(10);
  }
  return false;
}

// Starts a wild battle in the ROM's grass spot (PLACE.grass) and makes the lead Pokémon the slowest thing alive
async function slowBattle(d, e) {
  const started = await walkIntoBattle(e, { maxLegs: 80 });
  if (!started || !(await menuReady(d, e))) return false;
  await d.step(10);
  await e.w16(SPEED(0), 1);
  await e.w16(SPEED(1), 200);
  return true;
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(60);
    await givePokemon(d.A, { level: 20, exp: 8000, hp: 60, stat: 40 });

    // ---- nothing before enabling
    await d.A.lua('coop.client:set_rule("cheat_candies", true)');
    const before = await lua(d.A, `tostring(coop.client:cheat_money(5000)) .. tostring(coop.client:cheat_give_item(${MASTER}, 1)) .. tostring(coop.client:cheat_badge(1, true))`);
    await d.step(120);
    t.check('before enabling cheat mode the settings and actions do nothing',
      before === 'falsefalsefalse' && (await bagCount(d.A, CANDY)) === 0 && (await bagCount(d.A, MASTER)) === 0 && (await flag(d.A, BADGE1)) === 0,
      `answers ${before}; candies ${await bagCount(d.A, CANDY)}`);

    await d.A.lua('coop.client:enable_cheat_mode("enable cheat mode", true)');
    await d.step(30);

    // ---- unlimited Rare Candies and Balls
    await lua(d.A, 'tostring(coop.client:set_rule("cheat_candies", true)) .. tostring(coop.client:set_rule("cheat_balls", true))');
    await d.until(async () => (await bagCount(d.A, CANDY)) >= 99 && (await bagCount(d.A, ULTRA)) >= 99, { max: 900 });
    t.check('Rare Candies and the three Balls are topped up to 99',
      (await bagCount(d.A, CANDY)) === 99 && (await bagCount(d.A, POKE)) === 99 && (await bagCount(d.A, GREAT)) === 99 && (await bagCount(d.A, ULTRA)) === 99,
      `candies ${await bagCount(d.A, CANDY)}, Poké ${await bagCount(d.A, POKE)}, Great ${await bagCount(d.A, GREAT)}, Ultra ${await bagCount(d.A, ULTRA)}`);
    const ra = await lua(d.A, `tostring(coop.client.save:item_count(${CANDY}))`);
    t.check('the stock reading used by the top-up matches the bag', Number(ra) === 99, `item_count ${ra}`);

    // ---- items, money, badges
    const give = await lua(d.A, `tostring(coop.client:cheat_give_item(${MASTER}, 3))`);
    await d.until(async () => (await bagCount(d.A, MASTER)) === 3, { max: 300 });
    t.check('any item in any quantity (3 Master Balls)', give === 'true' && (await bagCount(d.A, MASTER)) === 3, `Master Balls ${await bagCount(d.A, MASTER)}`);
    const m1 = await lua(d.A, 'coop.client:cheat_money(5000) and coop.client.save:money()');
    const m2 = await lua(d.A, 'coop.client:cheat_money(5000000, true) and coop.client.save:money()');
    t.check('money: set to 5,000, then adding a lot stops at 999,999', m1 === '5000' && m2 === '999999', `${m1}, ${m2}`);
    await d.A.lua('coop.client:cheat_badge(1, true)');
    await d.until(async () => (await flag(d.B, BADGE1)) === 1, { max: 600 });
    t.check('a badge given to A is in A and reaches B (it is a story flag)', (await flag(d.A, BADGE1)) === 1 && (await flag(d.B, BADGE1)) === 1, `A ${await flag(d.A, BADGE1)}, B ${await flag(d.B, BADGE1)}`);
    const st = await lua(d.A, 'table.concat(coop.client:cheat_status().used, ",")');
    t.check('the log marks every kind used so far', /candies/.test(st) && /balls/.test(st) && /items/.test(st) && /money/.test(st) && /badges/.test(st), st);

    // ---- guaranteed fleeing: the control first (the setting off)
    await route101Done(d.A); await route101Done(d.B); // Route 101's opening scene would hold A (story lock-step)
    await warpVia(d.A, PLACE.grass.group, PLACE.grass.map, PLACE.grass.x, PLACE.grass.y, { adv: (n) => d.step(n) }); // next to the grass
    await d.step(60);
    const b1 = await slowBattle(d, d.A);
    const ran1 = b1 ? await tryRun(d, d.A) : true;
    t.check('control, setting off: with a speed of 1 against 200 the first Run fails (the native formula)', b1 && !ran1, `battle ${b1}, ran ${ran1}`);
    // speed back to normal: the next attempt gets away and the setting goes on
    await d.A.w16(SPEED(0), 300);
    const out = await tryRun(d, d.A);
    await d.step(60);
    t.check('(and with a normal speed the battle can be left)', out, `ran ${out}`);
    await d.A.lua('coop.client:set_rule("cheat_flee", true)');
    await d.step(30);
    t.check('the setting reaches the stub outside battles (bit 2 of the rules byte)', (await lua(d.A, 'coop.client.box:u8("RULES")')) === '4', await lua(d.A, 'coop.client.box:u8("RULES")'));
    const b2 = await slowBattle(d, d.A);
    const ran2 = b2 ? await tryRun(d, d.A) : false;
    const outcome = await d.A.r8(A.gBattleOutcome);
    t.check('cheat_flee on: the same hopeless speeds, and the first Run gets away (outcome RAN)', b2 && ran2 && outcome === 4, `battle ${b2}, ran ${ran2}, outcome ${outcome}`);
    const here = await pos(d.A);
    t.check('A is back in the world', here !== null, JSON.stringify(here));
  } finally { await d.close(); }
}
