// SPDX-License-Identifier: GPL-3.0-or-later

// bought-again-pokemon: a Pokemon sold as often as one pays (the Celadon Game Corner's counter) is the buyer's alone
// (lib/guide.lua sold_again). With the partner far A buys the first of the list twice: A has two more and has paid twice, B
// has nothing more, neither in the party nor in the boxes, and keeps its money and coins. Then B beside A, A buys once more:
// where the two games open the counter together (Radical Red's, story lock-step) each has what it paid for and no other;
// elsewhere B has nothing more. The one-time gifts, sold ones too, are shared-gift-pokemon's. Invented memory setup (it does
// not exist in the game): a Pokemon each, money, coins and the Coin Case.
import { Duo } from '../lib/duo.mjs';
import { warpVia, givePokemon, giveItem, setRule } from '../lib/game.mjs';
import { A, K, REC, sym } from '../lib/addr.mjs';
import { KEY } from '../lib/emu.mjs';
import { count, money, setMoney, free, tail } from '../lib/gift-once.mjs';

export const title = 'a Pokemon bought again and again is the buyer\'s alone';
export const unlocked = true;

// The counter of each game: where its clerk is talked to from (B stands by). Coins on FireRed, money on Radical Red
const COUNTERS = {
  bpre: { group: 10, map: 15, a: [4, 4], b: [6, 4], face: 'UP' },
  rr41: { group: 10, map: 15, a: [2, 4], b: [4, 5], face: 'UP' },
};
const FLAG_COIN_CASE = 0x243, COIN_CASE = 260;
const sb1 = (e) => e.r32(A.gSaveBlock1Ptr);
const key = async (e) => e.r32((await e.r32(A.gSaveBlock2Ptr)) + K.SB2_KEY);
const coins = async (e) => ((await e.r16((await sb1(e)) + K.SB1_MONEY + 4)) ^ (await key(e))) & 0xffff;
const setCoins = async (e, v) => e.w16((await sb1(e)) + K.SB1_MONEY + 4, (v ^ (await key(e))) & 0xffff);
const boxed = async (e) => Number(await e.lua(`local m, n = coop.client.env.mem, 0
  local base = m.read32(${sym('gPokemonStoragePtr')}) + 4
  for i = 0, 14 * 30 - 1 do if m.read8(base + i * 80 + 19) & 2 ~= 0 then n = n + 1 end end
  return n`));
const state = async (e) => `team ${await count(e)}, boxes ${await boxed(e)}, money ${await money(e)}, coins ${await coins(e)}`;

const yesno = async (e) => {
  const b = await e.rr(A.gTasks, 16 * 0x28), task = sym('Task_HandleYesNoInput') & ~1;
  for (let i = 0; i < 16; i++) if ((b.readUInt32LE(i * 0x28) & ~1) === task && b[i * 0x28 + 4]) return true;
  return false;
};
// A faces the clerk and buys the first of the list: A on every question of whichever game is held, B (no) to the nickname
async function buy(d, face) {
  const games = [d.A, d.B], had = [await count(d.A), await count(d.B)];
  await d.A.keys(KEY[face]); await d.step(4); await d.A.keys(0); await d.step(16);
  await d.A.press(KEY.A, 4, 4);
  for (let i = 0, idle = 0; i < 300 && idle < 8; i++) {
    let busy = false;
    for (const [k, e] of games.entries()) {
      if (await free(e)) continue;
      busy = true;
      await e.press((await count(e)) > had[k] && (await yesno(e)) ? KEY.B : KEY.A, 4, 4);
    }
    idle = busy ? 0 : idle + 1;
    await d.step(20);
  }
  await d.step(600);
}
const bill = async (e) => [await count(e), await money(e), await coins(e)];
const paid = (before, after) => after[1] < before[1] || after[2] < before[2];
const deliveries = (e, from) => e.logs.slice(from).filter((l) => /partner delivery: type/.test(l));
const said = (e, from) => e.logs.slice(from).filter((l) => /delivery|bought/.test(l)).join(' / ');

export default async function (t, states) {
  const at = COUNTERS[REC.id];
  if (!at) { t.note(`no counter written down for ${REC.id}`); return; }
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    for (const e of [d.A, d.B]) {
      await givePokemon(e, {});
      await setMoney(e, 900000);
      await setCoins(e, 5000);
      await giveItem(e, COIN_CASE, 1, 'key');
      await e.lua(`coop.client.env.mem.write8(${await sb1(e)} + ${K.SB1_FLAGS} + ${FLAG_COIN_CASE >> 3},
        coop.client.env.mem.read8(${await sb1(e)} + ${K.SB1_FLAGS} + ${FLAG_COIN_CASE >> 3}) | ${1 << (FLAG_COIN_CASE & 7)})`);
    }
    await d.connect();
    await setRule(d, 'free_mode', true); // alone at the counter: Radical Red's is a story script
    await warpVia(d.A, at.group, at.map, at.a[0], at.a[1], { adv: (k) => d.step(k) });
    await d.step(120);
    const b0 = await state(d.B), from = d.B.logs.length, fromA = d.A.logs.length;
    for (let i = 1; i <= 2; i++) {
      const before = await bill(d.A);
      await buy(d, at.face);
      const after = await bill(d.A);
      t.check(`partner far, purchase ${i}: A has it and has paid`, after[0] === before[0] + 1 && paid(before, after),
        `A ${await state(d.A)}; ${tail(d.A)}`);
    }
    const b1 = await state(d.B);
    t.check('partner far: B is given nothing, party, boxes, money and coins as they were', b1 === b0 && deliveries(d.B, from).length === 0,
      `B before: ${b0}; after: ${b1}; ${deliveries(d.B, from).join(' / ') || 'no delivery'}; A: ${said(d.A, fromA)}`);

    await warpVia(d.B, at.group, at.map, at.b[0], at.b[1], { adv: (k) => d.step(k) });
    await d.step(120);
    const a2 = await bill(d.A), b2 = await bill(d.B), next = d.B.logs.length;
    await buy(d, at.face);
    const a3 = await bill(d.A), b3 = await bill(d.B), own = paid(b2, b3) ? 1 : 0;
    t.check('partner beside: each has what it paid for and no other', a3[0] === a2[0] + 1 && paid(a2, a3) &&
      b3[0] === b2[0] + own && deliveries(d.B, next).length === 0,
    `A team ${a2[0]} -> ${a3[0]}; B team ${b2[0]} -> ${b3[0]}, B paid ${own === 1}; ${said(d.B, next) || 'no delivery'}; B: ${tail(d.B)}`);
  } catch (x) {
    t.check('runs without error', false, x.stack ?? x.message);
  } finally { await d.close(); }
}
