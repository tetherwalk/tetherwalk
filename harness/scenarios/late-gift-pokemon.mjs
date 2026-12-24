// SPDX-License-Identifier: GPL-3.0-or-later

// late-gift-pokemon: a one-time gift belongs to each player. For each gift of the game (lib/gift-once.mjs: the gift Poké Ball
// and the NPCs' ones), A takes it with no partner connected; B joins afterwards, is sent nothing and takes their own from the
// same giver (paying for a sold one); asking again gives nothing.
// Invented memory setup (it does not exist in the game): the giver reached by a warp, the gift not taken, a Pokémon in each
// team, money.
import { Duo } from '../lib/duo.mjs';
import { pos, posStr, warpVia, flag, objActive } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { gifts, START_MONEY, count, money, got, prepare, take, pressAround, state, tail } from '../lib/gift-once.mjs';

export const title = 'one-time gifts: the one who joins later takes their own';
export const unlocked = true;

async function one(t, states, g) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const n = (s) => `${g.name}: ${s}`;
  try {
    for (const e of [d.A, d.B]) await prepare(e, g);
    await warpVia(d.A, g.group, g.map, g.a[0], g.a[1], { adv: (k) => d.step(k) });
    await d.step(60);
    const nA = await take(d, d.A, g);
    t.check(n('A, not connected, takes it'), nA === 2 && (await got(d.A, g)) && (await flag(d.A, g.done)) === 1 &&
      (await money(d.A)) === START_MONEY - (g.price ?? 0), `${await state(d.A, g)}; ${tail(d.A)}`);
    await d.connect();
    await warpVia(d.B, g.group, g.map, g.a[0], g.a[1], { adv: (k) => d.step(k) });
    await d.step(600); // the join's flags and any delivery
    t.check(n('B joins afterwards: nothing sent, the done flag clear'),
      (await count(d.B)) === 1 && (await flag(d.B, g.done)) === 0 && (await money(d.B)) === START_MONEY && (!g.lid || await objActive(d.B, g.lid)),
      `${await state(d.B, g)} at ${posStr(await pos(d.B))}; ${tail(d.B)}`);
    const nB = await take(d, d.B, g);
    t.check(n('B takes their own; A does not get another'),
      nB === 2 && (await got(d.B, g)) && (await count(d.A)) === 2 && (await flag(d.B, g.done)) === 1 && (await money(d.B)) === START_MONEY - (g.price ?? 0),
      `A ${await state(d.A, g)}; B ${await state(d.B, g)}; ${tail(d.B)}`);
    await pressAround(d, d.B);
    t.check(n('asking again gives nothing more'), (await count(d.B)) === 2 && (await count(d.A)) === 2 && (await money(d.B)) === START_MONEY - (g.price ?? 0),
      `A ${await count(d.A)}; B ${await state(d.B, g)}`);
  } catch (x) {
    t.check(n('runs without error'), false, x.stack ?? x.message);
  } finally { await d.close(); }
}

export default async function (t, states) {
  if (!gifts().length) { t.note(`no one-time gift place on this game: ${PLACE.giftMonWhy ?? 'none'}`); return; }
  for (const g of gifts()) await one(t, states, g);
}
