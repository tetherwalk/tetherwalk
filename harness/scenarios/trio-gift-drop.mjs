// SPDX-License-Identifier: GPL-3.0-or-later

// trio-gift-drop: a one-time gift (lib/gift-once.mjs) with three players and a connection that dies around it. A takes it; the network goes
// away (1) C's, as A's script begins; (2) A's, as the gift reaches A's party; (3) C's, as its own copy arrives (the receipt is lost).
// Pass = once they are together again each game holds it once, with its done flag set, and asking the giver afterwards gives nothing more.
// In (1), once A's game knows that C is away nothing is delivered (each gets their own from the giver): B asks for it, and that one reaches C.
// Single sections: COOP_TGD=1,2,3; COOP_GIFT=key[,key] plays only those gifts (by default the first of the game).
import { pos, posStr, warpVia, flag, partyMon } from '../lib/game.mjs';
import { gifts, count, free, got, prepare, take, pressAround, state, tail } from '../lib/gift-once.mjs';
import { stepTo } from './frlg-starters-pick.mjs';
import { start } from './trio-wild-double-battle.mjs';

export const unlocked = true;
export const title = 'trio: a connection that dies around a one-time gift: each of the three gets it once';

const synced = async (d) => (await Promise.all(d.all.map((e) => e.lua('return tostring(coop.client:_synced())')))).every((x) => String(x).includes('true'));
const arrived = (e, from) => e.logs.slice(from).filter((l) => /partner delivery: type/.test(l));

async function one(t, states, g, n, who, when) {
  const d = await start(states.littleroot), name = (s) => `(${n}) ${g.name}: ${s}`;
  try {
    const { A, B, C } = d, lost = d[who];
    for (const e of d.all) await prepare(e, g);
    await d.step(60);
    await warpVia(B, g.group, g.map, g.b[0], g.b[1], { adv: (k) => d.step(k) });
    const c = g.c ?? [g.b[0] + 1, g.b[1]];
    await warpVia(C, g.group, g.map, c[0], c[1], { adv: (k) => d.step(k) }); // the story waits for the three to be there
    await warpVia(A, g.group, g.map, g.a[0], g.a[1], { adv: (k) => d.step(k) });
    await d.step(120);
    const from = d.all.map((e) => e.logs.length);
    const now = { begins: async () => !(await free(A)), given: async () => (await count(A)) > 1, arrives: async () => arrived(C, from[2]).length > 0 }[when];
    const plain = d.step.bind(d);
    let cut = -1, f = 0;
    d.step = async (k) => {
      for (let i = 0; i < k; i++) { await plain(1); f++; if (cut < 0 && (await now())) { cut = f; d.net.down(lost); } }
    };
    const nA = await take(d, A, g);
    for (let i = 0; i < 90 && cut < 0; i++) await d.step(10);
    d.step = plain;
    t.check(name(`${who}'s network goes away as it ${when}, and A has the gift (precondition)`), cut >= 0 && nA === 2 && (await got(A, g)), `cut at frame ${cut}; A ${await state(A, g)} at ${posStr(await pos(A))} B ${posStr(await pos(B))}; ${tail(A)}`);
    await d.step(600); // 10 s away
    d.net.up(lost);
    const back = await d.until(() => synced(d), { max: 4500 }); // the tries to come back wait up to 60 s
    const shift = async () => { // A leaves the place beside the giver to B
      await stepTo(A, g.away[0], g.away[1]); await d.step(60); await stepTo(B, g.a[0], g.a[1]); await d.step(120);
      const p = await pos(B); return p.x === g.a[0] && p.y === g.a[1];
    };
    if (when === 'begins' && (await count(B)) > 1) t.note(`${g.name}: given in the frame its script begins, before anyone knew of the cut: delivered`);
    else if (when === 'begins') {
      t.check(name('nobody else has it yet, and the giver is still there for B'), (await count(B)) === 1 && (await count(C)) === 1 && (await shift()), `B ${await state(B, g)} at ${posStr(await pos(B))}; A at ${posStr(await pos(A))}`);
      await take(d, B, g);
    }
    const each = async () => { for (const e of d.all) if (!(await got(e, g))) return false; return true; };
    const had = await d.until(each, { max: 1200 });
    await d.step(300);
    const st = (await Promise.all(d.all.map((e) => state(e, g)))).join(' | ');
    const once = async () => { for (const e of d.all) if ((await count(e)) !== 2 || (await flag(e, g.done)) !== 1) return false; return true; };
    t.check(name('together again, each has it once and its done flag set'), back >= 0 && had >= 0 && (await once()),
      `back ${back}, all have it ${had}; A | B | C ${st}; deliveries ${d.all.map((e, i) => arrived(e, from[i]).length)}`);
    const pids = (await Promise.all(d.all.map((e) => partyMon(e, 1)))).map((m) => m.pid);
    t.check(name('three different Pokémon'), new Set(pids).size === 3, pids.map((p) => p.toString(16)).join(' '));
    const there = await shift();
    await take(d, B, g); await pressAround(d, B);
    t.check(name('B asking the giver afterwards gets nothing more'), there && (await once()),
      `A | B | C ${(await Promise.all(d.all.map((e) => state(e, g)))).join(' | ')} at ${posStr(await pos(B))}; ${tail(B)}`);
  } catch (x) {
    t.check(name('runs without error'), false, x.stack ?? x.message);
  } finally { await d.close(); }
}

export default async function (t, states) {
  const want = (n) => !process.env.COOP_TGD || process.env.COOP_TGD.split(',').includes(String(n));
  const list = process.env.COOP_GIFT ? gifts() : gifts().slice(0, 1);
  if (!list.length) { t.note('no one-time gift place on this game'); return; }
  for (const g of list) {
    if (want(1)) await one(t, states, g, 1, 'C', 'begins');
    if (want(2)) await one(t, states, g, 2, 'A', 'given');
    if (want(3)) await one(t, states, g, 3, 'C', 'arrives');
  }
}
