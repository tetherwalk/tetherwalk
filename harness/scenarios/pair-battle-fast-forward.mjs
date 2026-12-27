// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-fast-forward: a pair battle runs faster only while both players ask for it, at the slower of the two wishes, and goes
// back to x1 when one stops asking or nothing arrives from the other. The bench does what the portal does with the client's verdict
// (portal.gd fast_factor): after every few frames of the pair, each game runs the extra ones its status line allows.
// (1) one wish alone: x1 in both; (2) both: the slower wish, up and down; (3) a partner whose build does not say it can: x1;
// (4) the connection stalls: x1 in both, the battle goes on, and the speed comes back; (5) one game faster than the other for a
// whole turn, and the battle is won in both.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, givePokemon, inOverworld } from '../lib/game.mjs';
import { PLACE, SPECIES } from '../lib/addr.mjs';
import { startBattle, chooseMove, enemyMoves, pairState, strong, GROWL } from './pair-battle-switches.mjs';

export const title = 'fast-forward in a pair battle: only when both ask, the slower wish, x1 when one stops or goes silent';
export const unlocked = true;

const CHUNK = 6, WON = 1;
const SWIFT = 129; // never misses and hits both opponents
const SPEED = `local v = coop.client:x_view(); if not v or not v.ff then return "1" end
  return tostring(math.min(coop.client.x.o.ff, v.fm or 8))`;
const speed = async (e) => Number(await e.lua(SPEED));
const choose = (e, n) => e.lua(`coop.extras({hp=true, ff=${n}}); return "ok"`);

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const mv = [[GROWL, 40], [SWIFT, 20]];
    await givePokemon(d.A, strong(SPECIES.TREECKO, mv, { slot: 0 }));
    await givePokemon(d.B, strong(SPECIES.MUDKIP, mv, { slot: 0 }));
    // As the portal runs the two games: `force` overrides a game's verdict (a device slower than the other)
    let force = null;
    const run = async (n) => {
      for (let left = n; left > 0; left -= CHUNK) {
        const k = Math.min(CHUNK, left);
        await d.step(k);
        const [a, b] = force ?? [await speed(d.A), await speed(d.B)];
        const both = Math.min(a, b);
        if (both > 1) await d.step(k * (both - 1));
        if (a > both) await d.solo(d.A, k * (a - both));
        if (b > both) await d.solo(d.B, k * (b - both));
      }
    };
    const speeds = async (frames) => { await d.step(frames); return `x${await speed(d.A)} x${await speed(d.B)}`; };
    const expect = async (name, want, frames = 60) => { const got = await speeds(frames); t.check(name, got === want, got); };

    t.check('both are in the battle', await startBattle(d), '');
    await choose(d.A, 4);
    await expect('(1) only A asks: x1 in both', 'x1 x1');
    await choose(d.B, 2);
    await expect('(2) B asks for x2: both run x2', 'x2 x2');
    await choose(d.B, 4);
    await expect('(2) B asks for x4: both run x4', 'x4 x4');
    await choose(d.B, 1);
    await expect('(2) B stops: x1 in both', 'x1 x1');
    await choose(d.B, 8);
    await expect('(2) B asks for x8, A for x4: both run x4', 'x4 x4');

    await d.A.lua('coop.client.x.peer_pb = false; return "ok"');
    await expect('(3) a partner whose build does not do this: x1 in that game', 'x1 x4');
    await d.A.lua('coop.client.x.peer_pb = true; return "ok"');
    await expect('(3) and back', 'x4 x4');

    d.net.trap(d.B, 'up', /./);
    d.net.trap(d.B, 'down', /./);
    await expect('(4) nothing arrives either way: x1 in both within 3 s of x1 frames', 'x1 x1', 200);
    await d.step(300);
    const held = [await pairState(d.A), await pairState(d.B)];
    t.check('(4) 500 frames of silence do not call the battle off', held.every((s) => s === 'battle'), held.join(' '));
    d.net.heal(d.B);
    await expect('(4) the connection is back: the speed comes back', 'x4 x4', 120);

    // (5) a turn with A at x4 and B at x1 (a device that cannot keep up), then the rest as the client says
    await enemyMoves(d, GROWL);
    force = [4, 1];
    await chooseMove(d, d.A, 0, 1);
    await chooseMove(d, d.B, 2, 1);
    let outcome = 0, fastest = 0, frames = 0;
    const over = async () => (await inOverworld(d.A)) && (await inOverworld(d.B));
    await run(240);
    force = null;
    for (; frames < 3600 && !(await over()); frames += 36) {
      for (const e of [d.A, d.B]) await e.press(KEY.A, 4, 2);
      await run(30);
      outcome = (await d.A.r8(A.gBattleOutcome)) || outcome;
      fastest = Math.max(fastest, await speed(d.A));
    }
    t.check('(5) one game four times faster for a turn: the battle is won and both are back in the field', (await over()) && outcome === WON,
      `outcome ${outcome}, ${frames} frames, ${await d.diag()}`);
    t.check('(5) the rest of the battle ran at x4', fastest === 4, `x${fastest}`);
    t.check('(5) the battle was not called off', !d.A.hasLog(/pair battle cancelled|not responding/i, 0) && !d.B.hasLog(/pair battle cancelled|not responding/i, 0), '');
  } finally {
    await d.close();
  }
}
