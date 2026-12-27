// SPDX-License-Identifier: GPL-3.0-or-later

// trio-reserve-drop-after-return: three players, a trio pair battle just lost. The reserve (C) already has its two Pokémon back,
// but the order of the battle is still open (no fighter told its result yet) when a fighter's connection drops: (1) the first
// fighter's, (2) the second one's. C must not stay held: its order closes, it whites out with its own party and walks; the one
// who dropped comes back. (After a win the lend and the order close on the same frame.) Setup: trio-reserve-replaces-fighter.
import { A as SYM, inOverworld, pos, posStr, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { KEY } from '../lib/emu.mjs';
import { lua, present, WEAK, start, toBattle, fight, reservePlayer } from './trio-reserve-replaces-fighter.mjs';
import { walks } from './duel-reset.mjs';

export const title = 'a fighter drops just after the reserve got its two Pokémon back: the reserve is not left held';
export const unlocked = true;

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  for (const [n, name] of [[1, 'A'], [2, 'B']]) {
    const d = await start(states, { a: WEAK, b: WEAK, c: WEAK });
    try {
      const { A, B, C } = d, gone = d[name];
      if ((await toBattle(t, d, n)) < 0) return;
      // the moment is a few frames long: C's own client marks it, and the drop comes on that very frame
      await gone.lua('coop.client._may_reconnect = function() return false end; return "ok"');
      const reserve = reservePlayer(C);
      let cut = false;
      const owed = async () => (await lua(C, 'coop.client.lend ~= nil and coop.client.lend.state ~= "out" and coop.client.bp ~= nil')) === 'true';
      const step = d.step.bind(d);
      d.step = async (k = 1) => { // frame by frame once the battle is over in the first game, so that the moment is not stepped over
        for (let i = 0; i < k; i++) {
          await step(1);
          if (!cut && (await owed())) { cut = true; d.net.cut(gone); }
        }
      };
      await fight(d, [A, B], async () => { await reserve.serve(); return cut ? 'stop' : null; });
      d.step = step;
      t.check(`(${n}) ${name} drops while C's order is still open (precondition)`, cut, `cut ${cut}`);
      const letGo = async () => (await lua(C, 'coop.client.bp == nil and coop.client.lend == nil')) === 'true'
        && (await inOverworld(C)) && (await C.r8(SYM.sLockFieldControls)) === 0;
      let free = -1;
      for (let i = 0; i < 80 && free < 0; i++) { // B: the whiteout's text, an evolution's
        free = await d.until(letGo, { max: 30 });
        if (free >= 0) free += i * 38; else { await C.keys(KEY.B); await d.step(4); await C.keys(0); await d.step(4); }
      }
      const why = C.logs.filter((l) => /attempt to|error/i.test(l)).slice(-1)[0] ?? 'no error';
      t.check(`(${n}) C is let go`, free >= 0, `${free} frames; lend ${await lua(C, 'coop.client.lend and coop.client.lend.state')}, `
        + `order ${await lua(C, 'coop.client.bp ~= nil')}, lock ${await C.r8(SYM.sLockFieldControls)}; ${why}`);
      t.check(`(${n}) C has its own two and walks`, (await C.r8(PLAYER_PARTY_COUNT)) === 2 && (await walks(d, C)), posStr(await pos(C)));
      await gone.lua('coop.client._may_reconnect = nil; return "ok"');
      const seat = name === 'A' ? 0 : 1;
      const back = await d.until(async () => (await present(C, seat)) === 'true' && (await present(gone, 2)) === 'true', { max: 2400 });
      t.check(`(${n}) ${name} comes back to the room`, back >= 0, `${back} frames`);
    } finally { await d.close(); }
  }
}
