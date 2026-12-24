// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-reorder-before-merge: the pair battle is over in both games, each waits for the party the other one fought with, and
// meanwhile both players swap their first two Pokemon, as the party menu does. The partner's copy goes to the Pokemon that fought,
// wherever it is now: nobody ends with one of them twice and the other one gone. Both party messages are held on their way out so
// that the wait stays open. Invented memory setup: each player's Pokemon, and the swap is written in memory (the 100 bytes of each).
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { giveOwn, givePokemon, inOverworld, MON, PLAYER_PARTY } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';
import { readMon } from './pair-trade.mjs';

export const title = 'a party reordered before the partner\'s copy arrives keeps every Pokemon, once each';

const SIGHT = PLACE.pair.sight?.walk ?? PLACE.trainer.sight;
const pairState = (e) => e.lua('return tostring(coop.client.pair.state)');
const ids = async (e) => { const [x, y] = [await readMon(e, 0), await readMon(e, 1)]; return [x, y].map((m) => `${m.species}/${m.ot.toString(16)}`); };
const exps = async (e) => [0, 1].reduce(async (p, i) => [...await p, Number(await e.lua(
  `return string.format("%d", require("lib.pair").mon_exp(coop.client.pair.mem.readRange(${PLAYER_PARTY + i * MON.bytes}, ${MON.bytes})))`))], []);

async function swap(e) {
  const both = Buffer.from(await e.rr(PLAYER_PARTY, 2 * MON.bytes));
  const turned = Buffer.concat([both.subarray(MON.bytes), both.subarray(0, MON.bytes)]);
  for (let i = 0; i < turned.length; i += 4) await e.w32(PLAYER_PARTY + i, turned.readUInt32LE(i));
}

export default async function (t, states) {
  t.note('invented setup: two level 50 Pokemon (HP 200, stats 300, only Surf) per player; A walks into the first trainer of the route pair');
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    if (PLACE.pair.sight) { await teleport(d, d.B, ...PLACE.pair.sight.b); await teleport(d, d.A, ...PLACE.pair.sight.at); }
    const [S1, S2, S3] = PLACE.gym?.species ?? [277, 280, 283];
    const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[57, 15]], ...PLACE.pair.strong };
    // the lead is the player's own and the second another trainer's, so the two are told apart by their trainer id
    for (const [e, lead] of [[d.A, S1], [d.B, S3]]) {
      await giveOwn(e, { ...strong, species: lead, slot: 0, count: 1 });
      await givePokemon(e, { ...strong, species: S2, slot: 1, count: 2 });
    }
    await d.step(30);
    const before = { A: await ids(d.A), B: await ids(d.B) };
    for (const [dir, n] of SIGHT) await d.walk(d.A, dir, n);
    const held = [d.net.trap(d.A, 'up', /"pm"/), d.net.trap(d.B, 'up', /"pm"/)];
    for (let i = 0; i < 60 && (await pairState(d.A)) === 'nil'; i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    const waits = async (e) => (await pairState(e)) === 'merge' && (await inOverworld(e));
    let waiting = false;
    for (let i = 0; i < (PLACE.pair.rounds ?? 900) && !waiting; i++) {
      waiting = (await waits(d.A)) && (await waits(d.B));
      if (waiting) break;
      // one that is back in the field is left alone: it would talk to the trainer again
      for (const e of [d.A, d.B]) if (!['nil', 'merge'].includes(await pairState(e)) || !(await inOverworld(e))) await e.keys(KEY.A);
      await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
    }
    t.check('both are back in the field, each still without the other one\'s party', waiting && held.every((h) => h.hit),
      `A ${await pairState(d.A)}, B ${await pairState(d.B)}; ${await d.diag()}`);
    const xp = { A: await exps(d.A), B: await exps(d.B) };
    await swap(d.A); await swap(d.B);
    d.net.heal(d.A, 'up'); d.net.heal(d.B, 'up');
    const done = await d.until(async () => (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil', { max: 900 });
    const taken = [];
    for (const [n, e] of [['A', d.A], ['B', d.B]]) {
      const after = await ids(e), now = await exps(e);
      const r = await e.lua('local r = coop.client.last_pair; return r and string.format("%s %s", tostring(r.taken), tostring(r.pm)) or "nil"');
      taken.push(Number(r.split(' ')[0]));
      t.check(`${n} keeps its two Pokemon, once each and in the new order`, done >= 0 && after[0] === before[n][1] && after[1] === before[n][0],
        `${before[n].join(' ')} -> ${after.join(' ')}; experience ${xp[n].join(' ')} -> ${now.join(' ')}; taken, received: ${r}`);
    }
    // without a copy taken the swap could not have gone wrong in any version: the case has to be the real one
    t.check('and a copy of the partner was really used', taken.some((n) => n > 0), `taken A ${taken[0]}, B ${taken[1]}`);
  } finally { await d.close(); }
}
