// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-items: items in the pair battle. B (the link slave) uses a Potion from their bag on their Pokémon: it is
// spent from THEIR bag (not A's) and the effect reaches the game that runs the battle (A), so the turn goes on with the HP
// healed; the battle ends well and the Pokémon returns with what happened to it. on turn 2 B uses an X Attack (raises
// the Attack of their Pokémon in A's game too) and A's Treecko holds the Amulet Coin (doubles only A's half).
// Invented memory setup (it does not exist in the game): one level 50 Pokémon per player (B's with 50 of 200 HP),
// 3 Potions in each one's items pocket, an X Attack in B's and the Amulet Coin on A's Treecko (COOP_COIN=B: on B's Mudkip, whose
// game does not run the battle and has to find the coin in its own party).
import { join } from 'node:path';
import { Duo } from '../lib/duo.mjs';
import { KEY, LOCAL } from '../lib/emu.mjs';
import { A, inOverworld, givePokemon, PLAYER_PARTY, BM, bagAt } from '../lib/game.mjs';
import { sym, K, PLACE, SPECIES } from '../lib/addr.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'items in the pair battle (Potion from the bag of whoever uses it, effect in both battles)';
// runs on a record that is not playable yet too, under the bench-only unlock (harness/run.mjs)
export const unlocked = true;

// the route pair of the "route102" state (PLACE.pair: Calvin + Rick on Emerald, Ben + Colton on FireRed); the items pocket
// is the first of the bag (SaveBlock1 + SB1_BAG), its quantities XOR the low half of SaveBlock2's key (per ROM: K)
// the item ids: pret's unless the data carry them (1.9.2 renumbered the items, K.ITEM_POTION)
const POTION = K.ITEM_POTION ?? 13, X_ATTACK = K.ITEM_X_ATTACK ?? 75, AMULET_COIN = K.ITEM_AMULET_COIN, SB2_KEY = K.SB2_KEY;
const TURN_SELECT = sym('HandleTurnActionSelectionState'), MAIN_FUNC = sym('gBattleMainFunc');
const COIN_B = process.env.COOP_COIN === 'B';
const shot = (e, n) => e.shot(join(LOCAL, 'shots', `pair-battle-items-${n}.png`));
const pairState = (e) => e.lua('return tostring(coop.client.pair.state)');

async function bagSlot(e, slot, id, qty) {
  const at = (await bagAt(e)) + slot * 4, key = (await e.r32((await e.r32(A.gSaveBlock2Ptr)) + SB2_KEY)) & 0xffff;
  if (id !== undefined) { await e.w16(at, id); await e.w16(at + 2, qty ^ key); }
  return { id: await e.r16(at), qty: (await e.r16(at + 2)) ^ key };
}
const bm = async (e, b) => { const x = await e.rr(A.gBattleMons + b * BM.bytes, BM.bytes); return { sp: x.readUInt16LE(0), hp: x.readUInt16LE(BM.hp), max: x.readUInt16LE(BM.maxHp) }; };

// Where the engine applies the item in the battle script (1.9.2, K.BS_ITEM_PARTY_INDEX: lib/pair.lua sends the slot), the Potion
// heals when the turn runs, not when B's bag closes: the healing is looked for during A's turn instead
const IN_SCRIPT = K.BS_ITEM_PARTY_INDEX !== undefined;
const ACTION_CURSOR = sym('gActionSelectionCursor'); // gActionSelectionCursor[4] (pret, symbols): in B their battler is 2
// gBattlerControllerFuncs[2] in B = HandleInputChooseAction of the player controller: B's menu already accepts keys.
// With a slow network it arrives after A's choice; a key before that is lost (B chose FIGHT instead of the BAG).
const CTRL_FUNCS = sym('gBattlerControllerFuncs'), CHOOSE_ACTION = sym('HandleInputChooseAction#1');
const menuB = async (d) => ((await d.B.r32(CTRL_FUNCS + 8)) & ~1) === CHOOSE_ACTION;
// The bag is opened by the master (it sends the choose-item command over the cable): wait for B to have it open and
// accepting keys, as Task_BagMenu_HandleInput checks: setup finished (gMain.callback2 = CB2_BagMenuRun; the
// task exists 6 frames before the fade starts) and no fade (gPaletteFade.active, bit 7 of byte 7).
const BAG_RUN = sym('CB2_BagMenuRun'), FADE_ACTIVE = sym('gPaletteFade+0x7');
const bagOpen = async (e) => ((await e.r32(A.gMain + 4)) & ~1) === BAG_RUN && !((await e.r8(FADE_ACTIVE)) & 0x80);
async function openBag(d) {
  const menu = await d.until(() => menuB(d), { max: 3600 });
  if ((await d.B.r8(ACTION_CURSOR + 2)) !== 1) await tap(d, d.B, KEY.RIGHT);
  await tap(d, d.B, KEY.A);
  const bag = await d.until(() => bagOpen(d.B), { max: 1800 });
  return `B menu ${menu} and bag ${bag} frames later`;
}
// The second item (the X Attack): DOWN once. Where the data name the bag's state (expansion records: gBagPosition, pret's
// struct BagPosition with the pocket at +5 and cursorPosition[] at +8) DOWN is pressed until the list cursor is on it:
// A game's bag takes keys about a second after CB2_BagMenuRun with no fade, and a DOWN before that was lost (B used
// another Potion). Elsewhere one press, as before.
const BAG_POS = A.gBagPosition;
async function downToSecond(d) {
  if (BAG_POS === undefined) return tap(d, d.B, KEY.DOWN, 20);
  const cursor = async () => d.B.r16(BAG_POS + 8 + (await d.B.r8(BAG_POS + 5)) * 2);
  for (let i = 0; i < 12 && (await cursor()) === 0; i++) await tap(d, d.B, KEY.DOWN, 20);
}
async function tap(d, e, key, wait = 20) { await e.keys(key); await d.step(4); await e.keys(0); await d.step(wait); }

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  // a game whose battle menu has no BAG has nothing for this scenario to test
  if (PLACE.battleBagWhy) { t.note(`not on this game: ${PLACE.battleBagWhy}`); return; }
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[57, 15]], ...PLACE.pair.strong }; // a stronger pair's own
    await givePokemon(d.A, { ...strong, species: SPECIES.TREECKO, item: COIN_B ? 0 : AMULET_COIN });
    await givePokemon(d.B, { ...strong, species: SPECIES.MUDKIP, item: COIN_B ? AMULET_COIN : 0 });
    await d.B.w16(PLAYER_PARTY + 86, 50);
    await bagSlot(d.A, 0, POTION, 3); await bagSlot(d.B, 0, POTION, 3); await bagSlot(d.B, 1, X_ATTACK, 1);
    const money = (e) => e.lua('return tostring(coop.client.save:money())').then(Number);
    const m0 = [await money(d.A), await money(d.B)];
    t.note('invented setup: A with a Treecko and B with a level 50 Mudkip (B\'s with 50/200 HP); 3 Potions in each one\'s bag and an X Attack in B\'s; the Amulet Coin on ' + (COIN_B ? 'B\'s' : 'A\'s'));
    for (const [dir, n] of PLACE.trainer.sight) await d.walk(d.A, dir, n);
    for (let i = 0; i < 60 && (await pairState(d.A)) !== 'battle'; i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    const sel = await d.until(async () => ((await d.A.r32(MAIN_FUNC)) & ~1) === TURN_SELECT, { max: 3600 });
    await d.step(60);
    t.check('both in the pair battle, at the first turn selection', sel >= 0 && (await pairState(d.B)) === 'battle');
    const before = await bm(d.A, 2);
    // B: BAG (right, A), the Potion (A), USE (A), their Pokémon (A), and A until back in the battle
    const inMain = async (e) => (await e.r32(A.gMain + 4)) === (A.BattleMainCB2 | 1);
    const wait1 = await openBag(d); await shot(d.B, '1-bag');
    await tap(d, d.B, KEY.A, 40); await shot(d.B, '2-menu');
    await tap(d, d.B, KEY.A, 150); await shot(d.B, '3-party');
    await tap(d, d.B, KEY.A, 150); await shot(d.B, '4-used');
    for (let i = 0; i < 10 && !(await inMain(d.B)); i++) await tap(d, d.B, KEY.A, 60);
    await d.until(() => inMain(d.B), { max: 600 });
    await d.step(60); await shot(d.B, '5-back');
    const bagB = await bagSlot(d.B, 0), bagA = await bagSlot(d.A, 0);
    t.check('the Potion leaves B\'s bag (3 -> 2) and not A\'s (3)', bagB.qty === 2 && bagA.qty === 3, `B ${JSON.stringify(bagB)}, A ${JSON.stringify(bagA)}`);
    const after = await bm(d.A, 2);
    const iu = await d.B.lua('return tostring(coop.client.pair.items_sent)') + '/' + await d.A.lua('return tostring(coop.client.pair.items_recv)');
    const healNote = `A sees ${before.sp}:${before.hp}/${before.max} -> ${after.sp}:${after.hp}/${after.max}; items sent/received ${iu}; ${wait1}`;
    if (!IN_SCRIPT) t.check('the game running the battle (A) sees B\'s Mudkip healed: 50 -> 70 HP in gBattleMons[2], before A chooses', after.hp === before.hp + 20 && before.hp === 50, healNote);
    // turn 2: A chooses their turn 1 attack and, back at the selection, B uses the X Attack (BAG, down, A, USE)
    let left = false, healed = -1;
    for (let i = 0; i < 600; i++) {
      const ts = ((await d.A.r32(MAIN_FUNC)) & ~1) === TURN_SELECT;
      if (!ts) left = true;
      if (healed < 0 && (await bm(d.A, 2)).hp === before.hp + 20) healed = i;
      if (left && ts) break;
      await tap(d, d.A, KEY.A, 14);
    }
    if (IN_SCRIPT) t.check('the game running the battle (A) heals B\'s Mudkip when the turn runs: 50 -> 70 HP in gBattleMons[2] (the slot B chose, from "iu")',
      before.hp === 50 && healed >= 0, `${healNote}; healed at press ${healed}`);
    await d.step(60);
    const atk = async (e) => (await e.rr(A.gBattleMons + 2 * BM.bytes + BM.stages, 8))[1];
    const stagesHex = async (e) => { const x = await e.rr(A.gBattleMons, 4 * BM.bytes); return [0, 1, 2, 3].map((i) => x.subarray(i * BM.bytes + BM.stages, i * BM.bytes + BM.stages + 8).toString('hex')).join(' '); };
    t.note(`stages before: A ${await stagesHex(d.A)} B ${await stagesHex(d.B)}`);
    const atk0 = await atk(d.A);
    // with a slow network B's menu arrives after A's choice: wait for the menu and the bag
    const wait2 = await openBag(d); await downToSecond(d); await tap(d, d.B, KEY.A, 40); await shot(d.B, '6-x-attack');
    await tap(d, d.B, KEY.A, 150);
    for (let i = 0; i < 10 && !(await inMain(d.B)); i++) await tap(d, d.B, KEY.A, 60);
    await d.until(() => inMain(d.B), { max: 600 });
    await d.step(60);
    const xB = await bagSlot(d.B, 1), atkA = await atk(d.A), atkB = await atk(d.B);
    const xNote = `turn 2 ${left}; ${wait2}; X Attack ${JSON.stringify(xB)}; Attack stage in A ${atk0} -> ${atkA}, in B ${atkB}; stages A ${await stagesHex(d.A)} B ${await stagesHex(d.B)}`;
    if (!IN_SCRIPT) t.check('B\'s X Attack: it leaves their bag and their Mudkip\'s Attack goes up a stage in the game running the battle (A) too',
      // one stage up from where it was (6 on Emerald; on FireRed, Ben's Ekans's Intimidate lowered it first)
      // PLACE.xStages: Gen 7+ X items (CFRU) raise two stages
      left && xB.qty === 0 && atk0 >= 1 && atkA === atk0 + (PLACE.xStages ?? 1), xNote);
    // both press A until back in the world (IN_SCRIPT: the X Attack's stages and B's HP as the game running the battle has them,
    // while it is still in the battle)
    let atkMax = atkA, lastHp = -1;
    for (let i = 0; i < 700; i++) {
      const owA = await inOverworld(d.A), owB = await inOverworld(d.B);
      if ((IN_SCRIPT || PLACE.hpFromA) && (await d.A.r32(A.gMain + 4)) === (A.BattleMainCB2 | 1)) { atkMax = Math.max(atkMax, await atk(d.A)); lastHp = (await bm(d.A, 2)).hp; }
      if (owA && owB && (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil') break;
      if (!owA) await d.A.keys(KEY.A);
      // B: with the action cursor on BAG (it stayed there) first to FIGHT; outside the battle screen (bag), back.
      // With a slow network a press can land on another screen: without this B opened the bag again and spent another Potion.
      if (!owB) {
        const main = await inMain(d.B), cur = await d.B.r8(ACTION_CURSOR + 2);
        await d.B.keys(!main ? KEY.B : cur === 1 ? KEY.LEFT : KEY.A);
      }
      await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
    }
    if (IN_SCRIPT) t.check('B\'s X Attack: it leaves their bag and their Mudkip\'s Attack goes up when the turn runs in the game running the battle (A; 1.9.2 at Gen 7+ gives +2 stages)',
      left && xB.qty === 0 && atk0 >= 1 && atkMax > atk0, `${xNote}; highest Attack stage in A during the turn ${atkMax}`);
    const r = await d.B.lua('local r = coop.client.last_pair; return r and string.format("%d", r.outcome) or "nil"');
    const bagB2 = await bagSlot(d.B, 0);
    const hpB = (await d.B.rr(PLAYER_PARTY, 100)).readUInt16LE(86);
    if (IN_SCRIPT) t.check('they win and B\'s Mudkip returns with the HP the game running the battle left it with (healed by the Potion, then the fight)',
      r === '1' && healed >= 0 && hpB === lastHp && bagB2.qty === 2, `result ${r}, HP ${hpB} (A's last ${lastHp}), B's Potions ${bagB2.qty}; ${r === "1" ? "" : await d.diag()}`);
    // PLACE.hpFromA: the opponents hit back after the Potion, so B's HP is the one the game running the battle left
    else if (PLACE.hpFromA) t.check('they win and B\'s Mudkip returns with the HP the game running the battle left it with (healed by the Potion, then the fight)',
      r === '1' && lastHp >= 0 && hpB === lastHp && bagB2.qty === 2, `result ${r}, HP ${hpB} (A's last ${lastHp}), B's Potions ${bagB2.qty}; ${r === "1" ? "" : await d.diag()}`);
    else t.check('they win and B\'s Mudkip returns with the HP healed (not the 50 from before the Potion)', r === '1' && (PLACE.foesHurt ? hpB > 0 && hpB !== 50 : hpB > 50) && bagB2.qty === 2, `result ${r}, HP ${hpB}, B's Potions ${bagB2.qty}; ${r === "1" ? "" : await d.diag()}`);
    const m1 = [await money(d.A), await money(d.B)];
    const share = PLACE.pair.share;
    const [wantA, wantB] = COIN_B ? [share, 2 * share] : [2 * share, share];
    t.check(`Amulet Coin: who holds it (${COIN_B ? 'B' : 'A'}) gets double their half: A ${wantA}, B ${wantB}`, m1[0] - m0[0] === wantA && m1[1] - m0[1] === wantB,
      `A ${m0[0]} -> ${m1[0]}, B ${m0[1]} -> ${m1[1]}`);
    const used = msgRe('note.partner_used'), told = d.A.logs.filter((l) => used.test(l));
    t.check('A is told each of the two items B used, B is not', told.length === 2 && !d.B.hasLog(used), told.join(' | ') || 'no notice');
  } finally { await d.close(); }
}
