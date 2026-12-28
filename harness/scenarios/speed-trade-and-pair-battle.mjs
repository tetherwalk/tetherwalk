// SPDX-License-Identifier: GPL-3.0-or-later

// speed-trade-and-pair-battle: fast-forward against the two things the players do together, with BOTH having chosen a factor.
// The bench does what the portal does with each client's verdict (portal.gd fast_factor): after every few frames of the pair each
// game runs the extra ones its own status line allows (x.ff, held down by x.fm), so the two games really live at different speeds.
// (1) a trade between the players, A at x4 and B at x2: side by side both walk at x2, neither runs a sped-up frame while a trade
//     is under way, both Pokémon arrive byte for byte, and both speeds come back afterwards;
// (2) a pair battle, both at x4: both asked, so it may run at x4 and no faster (one alone asking: pair-battle-fast-forward), it is
//     won by both, and both are at x4 again after it.
// Invented memory setup: the parties of the pair trade and of the pair battle.
// Single cases: COOP_SPEED=1,2
import { Duo } from '../lib/duo.mjs';
import { giveOwn, inOverworld } from '../lib/game.mjs';
import { fightToEnd, pairState, startBattle, strong, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { drive, talk, tradeDuo, readMon, openMon, sameMon, diffMon, SHINY, ZIG, FILLER } from './pair-trade.mjs';
import { SPECIES } from '../lib/addr.mjs';

export const unlocked = true;
export const title = 'fast-forward in a trade and in a pair battle: a trade never faster than x1 and exact, a battle no faster than both asked';

const CHUNK = 6;
const STATE = `local v = coop.client:x_view()
  local f = v and v.ff and math.min(coop.client.x.o.ff, v.fm or 8) or 1
  return ("%d %s %s"):format(f, tostring(coop.client.trade:trading() and true or false), tostring(coop.client.pair:busy() and true or false))`;
const state = async (e) => {
  const [f, trade, pair] = (await e.lua(STATE)).split(' ');
  return { f: Number(f), trade: trade === 'true', pair: pair === 'true' };
};
const choose = (e, n) => e.lua(`coop.extras({ff=${n}}); return "ok"`);

// The duo as the portal would run it; `seen` keeps, for each game, the factors it got inside and outside the joint activity
function portal(d, seen) {
  const fast = Object.create(d);
  fast.step = async (n) => {
    for (let left = n; left > 0; left -= CHUNK) {
      const k = Math.min(CHUNK, left);
      await d.step(k);
      for (const [e, s] of [[d.A, seen.A], [d.B, seen.B]]) {
        const { f, trade, pair } = await state(e);
        (trade || pair ? s.inside : await inOverworld(e) ? s.field : s.other).push(f);
        if (f > 1) { await d.solo(e, k * (f - 1)); s.extra += k * (f - 1); }
      }
    }
  };
  return fast;
}
const fresh = () => ({ field: [], inside: [], other: [], extra: 0 });
const count = (list) => Object.entries(list.reduce((m, f) => ({ ...m, [f]: (m[f] ?? 0) + 1 }), {})).map(([f, n]) => `x${f}:${n}`).join(' ') || 'none';
const said = (seen) => `A field ${count(seen.A.field)} | inside ${count(seen.A.inside)}; B field ${count(seen.B.field)} | inside ${count(seen.B.inside)}; extra frames A ${seen.A.extra} B ${seen.B.extra}`;

async function trade(t, states) {
  const d = await tradeDuo(states, [SHINY, FILLER(1)], [ZIG, FILLER(2)]);
  try {
    const sent = [await readMon(d.A, 0), await readMon(d.B, 0)];
    await choose(d.A, 4);
    await choose(d.B, 2);
    const before = { A: fresh(), B: fresh() };
    await portal(d, before).step(180);
    t.check('side by side, A at x4 and B at x2: both run at x2 and no faster', before.A.field.at(-1) === 2 && before.B.field.at(-1) === 2, said(before));

    const seen = { A: fresh(), B: fresh() };
    const fast = portal(d, seen);
    const started = await talk(fast);
    const used = await drive(fast, new Map([[d.A, { menu: 0, party: [0], ask: [true] }], [d.B, { ask: [true], party: [0] }]]));
    t.check('the trade runs to its end in both games with the speeds chosen', started && used >= 0, `start ${started}, ${used} frames; ${said(seen)}`);
    t.check('neither game ran a sped-up frame while its trade was under way',
      [seen.A, seen.B].every((s) => s.inside.length > 20 && s.inside.every((f) => f === 1)), said(seen));
    const got = [await readMon(d.A, 0), await readMon(d.B, 0)];
    t.check('B holds A\'s shiny Pokémon and A holds B\'s, byte for byte',
      sameMon(got[1], sent[0]) && sameMon(got[0], sent[1]) && got[0].pid === openMon(ZIG).pid, `A ${diffMon(got[0], sent[1])}; B ${diffMon(got[1], sent[0])}`);
    const after = { A: fresh(), B: fresh() };
    await portal(d, after).step(240);
    t.check('after the trade both run at x2 again', after.A.field.at(-1) === 2 && after.B.field.at(-1) === 2, said(after));
    const luaErr = [...d.A.logs, ...d.B.logs].filter((l) => /stack traceback|script error/i.test(l));
    t.check('no script error in either game', luaErr.length === 0, luaErr.slice(0, 3).join(' | ') || 'clean logs');
  } finally { await d.close(); }
}

async function pairBattle(t, states) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    await giveOwn(d.A, strong(SPECIES.TREECKO, [[GROWL, 40], [TACKLE, 35]]));
    await giveOwn(d.B, strong(SPECIES.MUDKIP, [[GROWL, 40], [TACKLE, 35]]));
    await choose(d.A, 4);
    await choose(d.B, 4);
    const seen = { A: fresh(), B: fresh() };
    const fast = portal(d, seen);
    const started = await startBattle(fast);
    const rounds = await fightToEnd(fast);
    const over = (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil' && (await inOverworld(d.A)) && (await inOverworld(d.B));
    t.check('both choose x4 and the pair battle is fought to its end', started && over, `menu ${started}, ${rounds} rounds, over ${over}; ${said(seen)}`);
    t.check('inside the pair battle both games ran at the x4 both asked for, and no faster',
      [seen.A, seen.B].every((s) => s.inside.length > 20 && s.inside.includes(4) && s.inside.every((f) => f <= 4)), said(seen));
    const after = { A: fresh(), B: fresh() };
    await portal(d, after).step(240);
    t.check('after the pair battle both are sped up again', after.A.field.at(-1) > 1 && after.B.field.at(-1) > 1, said(after));
    const luaErr = [...d.A.logs, ...d.B.logs].filter((l) => /stack traceback|script error/i.test(l));
    t.check('no script error in either game', luaErr.length === 0, luaErr.slice(0, 3).join(' | ') || 'clean logs');
  } finally { await d.close(); }
}

export default async function (t, states) {
  const only = (process.env.COOP_SPEED ?? '1,2').split(',').map(Number);
  if (only.includes(1)) await trade(t, states);
  if (only.includes(2)) await pairBattle(t, states);
}
