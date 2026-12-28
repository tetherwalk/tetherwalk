// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-heal-bag: either player heals from the BAG in a pair battle and the battle goes on. pair-battle-items has the joined
// player (battler 2) use the items; here it is the player whose game runs the battle (battler 0) too, whose own item sends a
// GETMONDATA down the cable from its own game with its battler still in the bag (pokemon.c).
// Each case: "<battle> <who> <item> <turn> <order> <target>": trainer | wild; host (A, runs the battle) | guest (B); potion |
// antidote; 1 | 2 (the turn the item is used); first (the healer chooses before the other) | last; field | bench |
// partner (which Pokemon: the healer's in battle, the healer's other one, the other player's in battle).
// The text pages of the turn are passed with A (COOP_TEXT=B: with B; none: nobody presses).
// COOP_FF=4: both players ask for that speed in the battle, and the bench runs the extra frames as the portal does.
// Invented memory setup (it does not exist in the game): two level 50 Pokemon each, the healer's hurt or poisoned, the item in the bag's
// first slot; the opponents only with Growl, so nothing but the item changes the HP. Single cases: COOP_CASE="trainer host potion 1 first field"
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, inOverworld, givePokemon, bagAt, PLAYER_PARTY, MON, BM } from '../lib/game.mjs';
import { sym, K, PLACE, SPECIES } from '../lib/addr.mjs';
import { startBattle, chooseMove, strong, tap, turnSelect, actionMenu, enemyMoves, fightToEnd, inMain, last, pairState, speciesAt, waitTurn, ACTION_CURSOR, PARTY_MENU, CB2_PARTY_MENU, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { bothToRoute101, encounter } from './wild-pair-battle.mjs';

export const title = 'pair battle: the player whose game runs the battle, and the other one, heal from the bag and the battle goes on';

const CASES = process.env.COOP_CASE ? process.env.COOP_CASE.split(',') : [
  'trainer host potion 1 first field',
  'trainer host antidote 2 last field',
  'wild host potion 1 last field',
  'wild guest potion 1 first field',
];
const ITEM = { potion: K.ITEM_POTION ?? 13, antidote: 14 };
const BAG_RUN = sym('CB2_BagMenuRun'), FADE_ACTIVE = sym('gPaletteFade+0x7');
const EXEC = sym('gBattleControllerExecFlags'), CTRL = sym('gBattlerControllerFuncs'), BUF_A = A.gBattleBufferA ?? sym('gBattleBufferA');
const bagOpen = async (e) => ((await e.r32(A.gMain + 4)) & ~1) === BAG_RUN && !((await e.r8(FADE_ACTIVE)) & 0x80);
const hpOf = async (e, i) => (await e.rr(PLAYER_PARTY + i * MON.bytes + MON.hp, 2)).readUInt16LE(0);
const statusOf = async (e, i) => e.r32(PLAYER_PARTY + i * MON.bytes + (MON.status ?? 80));
async function putItem(e, id, qty) {
  const at = await bagAt(e), key = (await e.r32((await e.r32(A.gSaveBlock2Ptr)) + K.SB2_KEY)) & 0xffff;
  await e.w16(at, id); await e.w16(at + 2, qty ^ key); await e.w16(at + 4, 0); await e.w16(at + 6, key);
}
const qtyOf = async (e) => (await e.r16((await bagAt(e)) + 2)) ^ ((await e.r32((await e.r32(A.gSaveBlock2Ptr)) + K.SB2_KEY)) & 0xffff);
// the blocks still unread in the ring of the receiving task (link_recv_task in patches/coop_battle_sync.h): "kind:battler:first byte" each
async function ring(e) {
  const task = sym('gTasks') + (await e.r8(sym('sLinkReceiveTaskId'))) * 0x28 + 8, buf = await e.r32(sym('gLinkBattleRecvBuffer'));
  const end = await e.r16(task + 28), out = [];
  let at = await e.r16(task + 30);
  for (let i = 0; i < 6 && at !== end; i++) {
    if (at > end && at === (await e.r16(task + 24))) at = 0;
    const h = await e.rr(buf + at, 12), size = h.readUInt16LE(4);
    out.push(`${h[0]}:${h[1]}:${h[8]}`);
    at += ((size + 3) & ~3) + 8;
  }
  return out.join(' ') || 'empty';
}
// what a locked battle looks like: the exec flags, each battler's controller, the command in its buffer and the unread blocks
async function state(e) {
  const f = [], c = [];
  for (let b = 0; b < 4; b++) { f.push((await e.r32(CTRL + 4 * b)).toString(16)); c.push(await e.r8(BUF_A + b * 0x200)); }
  return `exec ${(await e.r32(EXEC)).toString(16)} ctrl ${f.join('/')} cmd ${c.join('/')} ring ${await ring(e)} pair ${await pairState(e)} cb2 ${(await e.r32(A.gMain + 4)).toString(16)}`;
}

async function useItem(d, e, b, target) {
  if ((await d.until(() => actionMenu(e, b), { max: 3600 })) < 0) return 'no menu';
  const c = await e.r8(ACTION_CURSOR + b);
  if (c & 2) await tap(d, e, KEY.UP);
  if (!(c & 1)) await tap(d, e, KEY.RIGHT);
  await tap(d, e, KEY.A);
  if ((await d.until(() => bagOpen(e), { max: 1800 })) < 0) return 'no bag';
  await d.step(60);
  await tap(d, e, KEY.A, 40); // the item
  await tap(d, e, KEY.A, 20); // USE
  if ((await d.until(async () => (await e.r32(A.gMain + 4)) === CB2_PARTY_MENU, { max: 600 })) < 0) return 'no party screen';
  await d.step(90);
  for (let i = 0; i < 8 && (await speciesAt(e, await e.r8(PARTY_MENU + 9))) !== target; i++) await tap(d, e, KEY[PLACE.partyNext ?? 'DOWN']);
  if ((await speciesAt(e, await e.r8(PARTY_MENU + 9))) !== target) return 'no target';
  await tap(d, e, KEY.A, 100);
  for (let i = 0; i < 12 && !(await inMain(e)); i++) await tap(d, e, KEY.A, 60);
  return (await inMain(e)) ? 'used' : 'not back';
}

const SPEED = `local v = coop.client:x_view(); if not v or not v.ff then return "1" end
  return tostring(math.min(coop.client.x.o.ff, v.fm or 8))`; // as in pair-battle-fast-forward
async function fastForward(d, n) {
  for (const e of [d.A, d.B]) await e.lua(`coop.extras({hp=true, ff=${n}}); return "ok"`);
  const step = d.step.bind(d);
  d.fast = 0; // the extra frames run
  d.step = async (k) => {
    await step(k);
    const x = Math.min(...(await Promise.all([d.A, d.B].map((e) => e.lua(SPEED)))).map(Number));
    if (x > 1) { d.fast += k * (x - 1); await step(k * (x - 1)); }
  };
}

async function play(t, states, name) {
  const [battle, who, item, turn, order, target] = name.split(' ');
  const from = battle === 'wild' ? states.littleroot : states.route102;
  const d = await Duo.start({ stateA: from, stateB: from });
  try {
    await d.connect();
    const moves = [[GROWL, 40], [TACKLE, 35]];
    await givePokemon(d.A, strong(SPECIES.TREECKO, moves)); await givePokemon(d.A, strong(SPECIES.GROVYLE, moves, { slot: 1 }));
    await givePokemon(d.B, strong(SPECIES.MUDKIP, moves)); await givePokemon(d.B, strong(SPECIES.MARSHTOMP, moves, { slot: 1 }));
    const h = who === 'host' ? d.A : d.B, o = who === 'host' ? d.B : d.A, hb = who === 'host' ? 0 : 2, ob = 2 - hb;
    const slot = target === 'bench' ? 1 : 0, at = PLAYER_PARTY + slot * MON.bytes;
    const owner = target === 'partner' ? o : h, of = owner === d.A ? 0 : 1, tb = of * 2; // whose Pokemon, and its battler
    const now = slot + of * 3; // its place in the battle's party of six
    const species = [[SPECIES.TREECKO, SPECIES.GROVYLE], [SPECIES.MUDKIP, SPECIES.MARSHTOMP]][of][slot];
    await owner.w16(at + MON.hp, 50);
    if (item === 'antidote') await owner.w32(at + (MON.status ?? 80), 8); // poisoned
    await putItem(h, ITEM[item], 3);
    if (battle === 'wild') {
      await bothToRoute101(d);
      const legs = await encounter(d, d.A);
      if (legs < 0) { t.check(`(${name}) a wild pair battle starts`, false, 'no encounter'); return; }
      await waitTurn(d);
    } else await startBattle(d);
    if (item === 'antidote') await h.w32(PLAYER_PARTY + now * MON.bytes + (MON.status ?? 80), 8);
    await enemyMoves(d, GROWL);
    if (process.env.COOP_FF) await fastForward(d, Number(process.env.COOP_FF));
    if (turn === '2') {
      await chooseMove(d, d.A, 0, 0); await chooseMove(d, d.B, 2, 0);
      for (let i = 0; i < 400 && (await turnSelect(d)); i++) await d.step(4);
      for (let i = 0; i < 400 && !(await turnSelect(d)); i++) { await tap(d, d.A, KEY.B, 10); }
      await d.step(90);
      await enemyMoves(d, GROWL);
    }
    let r;
    if (order === 'last') { await chooseMove(d, o, ob, 0); r = await useItem(d, h, hb, species); }
    else { r = await useItem(d, h, hb, species); await d.until(() => actionMenu(o, ob), { max: 600 }); await chooseMove(d, o, ob, 0); }
    // from here the turn has to run and the next choice has to come, in both games; 90 seconds of game are plenty
    const key = process.env.COOP_TEXT === 'none' ? 0 : process.env.COOP_TEXT === 'B' ? KEY.B : KEY.A;
    let left = false, f = 0;
    for (; f < 5400; f += 18) {
      const ts = await turnSelect(d);
      if (!ts) left = true;
      if (left && ts && (await actionMenu(d.A, 0)) && (await actionMenu(d.B, 2))) break;
      if ((await pairState(d.A)) !== 'battle' || (await pairState(d.B)) !== 'battle') break;
      if (key && !(await actionMenu(h, hb))) await h.keys(key);
      await d.step(4); await h.keys(0); await d.step(14);
    }
    const next = left && f < 5400 && (await pairState(d.A)) === 'battle';
    const where = `item: ${r}; ${f} frames${d.fast === undefined ? '' : ` and ${d.fast} extra at speed`}; HP ${await hpOf(h, now)}, status ${await statusOf(h, now)}, left in the bag ${await qtyOf(h)}; A ${await state(d.A)}; B ${await state(d.B)}`;
    t.check(`(${name}) the turn runs and both players choose again`, r === 'used' && next, where);
    if (!next) { t.note((await d.diag()).slice(0, 1500)); return; }
    const hb0 = await d.A.r16(A.gBattleMons + tb * BM.bytes + BM.hp);
    t.check(`(${name}) the item is spent once and its effect is in the game that runs the battle`,
      (await qtyOf(h)) === 2 && (item === 'potion' ? (target !== 'bench' ? hb0 : await hpOf(d.A, now)) === 70 : (await statusOf(h, now)) === 0), where);
    await fightToEnd(d);
    t.check(`(${name}) the battle is won in both games`, (await last(d.A)) === '1' && (await last(d.B)) === '1' && (await inOverworld(d.A)) && (await inOverworld(d.B)), `A ${await last(d.A)}, B ${await last(d.B)}`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  for (const c of CASES) await play(t, states, c.trim());
}
