// SPDX-License-Identifier: GPL-3.0-or-later

// shared-gift-pokemon (.1): a one-time gift with both connected. For each gift of the game (lib/gift-once.mjs: the gift Poké
// Ball and the NPCs' ones), A takes it (buys a sold one): B is sent their own once, another one (another personality) whose
// original trainer is B, with their done flag set and their money untouched; A does not get two; asking afterwards gives B
// nothing. COOP_GIFT_ROOM=party: B's party is full, the gift goes to B's PC. COOP_GIFT_ROOM=all: party and boxes are full,
// nothing changes in B's game, B is told, the done flag stays clear and B takes it from the giver once there is room.
// Invented memory setup (it does not exist in the game): as late-gift-pokemon, B with another trainer id and name (both start
// from the same save), and for the room cases filler Pokémon.
import { Duo } from '../lib/duo.mjs';
import { pos, posStr, warpVia, flag, objActive, givePokemon, giveItem, setRule, partyMon, trainer, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { PLACE, sym } from '../lib/addr.mjs';
import { gifts, START_MONEY, count, money, got, prepare, take, pressAround, state, tail } from '../lib/gift-once.mjs';
import { otherTrainer, fillPc } from './pair-trade.mjs';
import { stepTo } from './frlg-starters-pick.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'one-time gifts with both connected: each their own, also with no room';
export const unlocked = true;

const ROOM = process.env.COOP_GIFT_ROOM ?? '';
const boxed = async (e) => Number(await e.lua(`local m, n = coop.client.env.mem, 0
  local base = m.read32(${sym('gPokemonStoragePtr')}) + 4
  for i = 0, 14 * 30 - 1 do if m.read8(base + i * 80 + 19) & 2 ~= 0 then n = n + 1 end end
  return n`));

// A steps aside and B takes A's place beside the giver (a warp only starts from the save's own map)
const swap = async (d, g) => {
  await stepTo(d.A, g.away[0], g.away[1]); await d.step(60); await stepTo(d.B, g.a[0], g.a[1]);
  const p = await pos(d.B);
  if (p.x !== g.a[0] || p.y !== g.a[1]) throw new Error(`B does not reach the giver: ${posStr(p)}; A at ${posStr(await pos(d.A))}`);
};

async function one(t, states, g) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const n = (s) => `${g.name}${ROOM ? ` [${ROOM} full]` : ''}: ${s}`;
  try {
    for (const e of [d.A, d.B]) await prepare(e, g);
    await otherTrainer(d.B);
    await d.connect();
    const RULE = !ROOM && !g.egg; // the first-encounter rule with gifts: a ball each
    if (RULE) {
      for (const e of [d.A, d.B]) await giveItem(e, 4, 5, 'balls');
      await setRule(d, 'first_encounter', true);
      await setRule(d, 'gifts_count', true);
    }
    const seen = async (e, x) => String(await e.lua(`return tostring(require("lib.challenge").area_seen(coop.client.save, ${x}))`)).includes('true');
    const home = await d.B.r8(sym('gMapHeader') + 0x14); // the start area: no game may spend it
    await warpVia(d.B, g.group, g.map, g.b[0], g.b[1], { adv: (k) => d.step(k) });
    await warpVia(d.A, g.group, g.map, g.a[0], g.a[1], { adv: (k) => d.step(k) });
    await d.step(120);
    if (ROOM) for (let s = 1; s < 6; s++) await givePokemon(d.B, { slot: s });
    if (ROOM === 'all') await fillPc(d.B);
    const before = ROOM ? 6 : 1, boxes = await boxed(d.B), tA = await trainer(d.A), tB = await trainer(d.B);
    const from = d.B.logs.length;
    const gift = await d.A.r8(sym('gMapHeader') + 0x14), unspent = RULE && !(await seen(d.A, gift)) && !(await seen(d.B, gift));
    const nA = await take(d, d.A, g);
    await d.until(async () => d.B.logs.slice(from).some((l) => /partner delivery: type/.test(l)), { max: 900 });
    await d.step(300);
    const recv = d.B.logs.slice(from).filter((l) => /partner delivery: type/.test(l));
    const after = await boxed(d.B), done = await flag(d.B, g.done);
    const detail = `A ${await state(d.A, g)}; B ${await state(d.B, g)}, boxes ${boxes}->${after}; ${recv.join(' / ') || 'no delivery'}`;
    t.check(n('A takes it, once'), nA === 2 && (await got(d.A, g)) && (await flag(d.A, g.done)) === 1 && (await money(d.A)) === START_MONEY - (g.price ?? 0), detail);
    if (!ROOM) {
      const mA = await partyMon(d.A, 1), mB = await partyMon(d.B, 1);
      t.check(n('B gets their own in the party, done flag set, money untouched'),
        (await count(d.B)) === 2 && (await got(d.B, g)) && done === 1 && (await money(d.B)) === START_MONEY && recv.length === 1, detail);
      if (RULE) {
        const spent = [await seen(d.A, gift), await seen(d.B, gift)], other = home !== gift && ((await seen(d.A, home)) || (await seen(d.B, home)));
        t.check(n('each game spends the gift\'s area, once, and no other'), unspent && spent[0] && spent[1] && !other,
          `gift area ${gift}: unspent before ${unspent}, spent A ${spent[0]} B ${spent[1]}; start area ${home} spent ${other}`);
      }
      t.check(n('each is their own Pokémon (trainer and personality)'), mA.ot === tA.id && mB.ot === tB.id && mA.pid !== mB.pid,
        `A ot ${mA.ot.toString(16)} pid ${mA.pid.toString(16)}; B ot ${mB.ot.toString(16)} pid ${mB.pid.toString(16)}`);
    } else if (ROOM === 'party') {
      t.check(n('B\'s goes to the PC: party as it was, one more in the boxes, done flag set, money untouched'),
        (await count(d.B)) === before && after === boxes + 1 && done === 1 && (await money(d.B)) === START_MONEY && recv.length === 1, detail);
    } else {
      t.check(n('nothing changes in B\'s game, done flag clear, delivery refused'),
        (await count(d.B)) === before && after === boxes && boxes === 420 && done === 0 && (await money(d.B)) === START_MONEY && /-> 2$/.test(recv[0] ?? ''), detail);
      t.check(n('B is told there was no room'), d.B.logs.slice(from).some((l) => msgRe('note.gift_none').test(l)), tail(d.B));
      // room made: B takes it from the giver (the slots too: the game looks for an empty one, not at the count)
      await d.B.lua(`for i = ${sym('gPlayerParty')} + 100, ${sym('gPlayerParty')} + 599 do coop.client.env.mem.write8(i, 0) end`);
      await d.B.w8(sym('gPlayerPartyCount'), 1);
      await swap(d, g);
      await d.step(120);
      const nB = await take(d, d.B, g);
      t.check(n('with room again B takes it from the giver; A gets nothing'), nB === 2 && (await got(d.B, g)) && (await flag(d.B, g.done)) === 1 && (await count(d.A)) === 2,
        `A ${await state(d.A, g)}; B ${await state(d.B, g)} at ${posStr(await pos(d.B))}; ${tail(d.B)}`);
      return;
    }
    if (g.lid) t.check(n('the object also disappears for B'), !(await objActive(d.B, g.lid)), tail(d.B));
    const nB0 = await count(d.B), m0 = await money(d.B);
    await swap(d, g);
    await d.step(120);
    await d.B.keys(0); await take(d, d.B, g); await pressAround(d, d.B);
    t.check(n('B asking the giver afterwards gets nothing more'), (await count(d.B)) === nB0 && (await boxed(d.B)) === after && (await money(d.B)) === m0 && (await count(d.A)) === 2,
      `A ${await count(d.A)}; B ${await state(d.B, g)}, boxes ${await boxed(d.B)}`);
  } catch (x) {
    t.check(n('runs without error'), false, x.stack ?? x.message);
  } finally { await d.close(); }
}

export default async function (t, states) {
  if (!gifts().length) { t.note(`no one-time gift place on this game: ${PLACE.giftMonWhy ?? 'none'}`); return; }
  for (const g of gifts()) await one(t, states, g);
}
