// SPDX-License-Identifier: GPL-3.0-or-later

// trio-pick-drop-after-order: three players, a trainer's pick just decided: the reserve (C) lent its two Pokémon and the battle has
// not begun when a fighter's connection drops: (1) the second fighter's (B), (2) the first one's (A). No battle comes of that
// lend, so C is told at once and is not left held; its party is the one it had. Setup: trio-reserve-replaces-fighter.
import { PLAYER_PARTY_COUNT, posStr, pos } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { KEY } from '../lib/emu.mjs';
import { lua, present, STRONG, start } from './trio-reserve-replaces-fighter.mjs';

export const title = 'a fighter drops between the order and the battle: the reserve gets its two Pokémon back at once';
export const unlocked = true;

const T = PLACE.trainer;
const SOON = 180; // frames; without a word from the first fighter the reserve waits for LEND_GRACE (1200)

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  for (const [n, name] of [[1, 'B'], [2, 'A']]) {
    const d = await start(states, { a: STRONG, b: STRONG, c: STRONG });
    try {
      const { A, B, C } = d, gone = d[name];
      const picking = async (e) => (await lua(e, 'coop.client.bp ~= nil')) === 'true';
      for (const [dir, k] of T.sight) await d.walk(A, dir, k);
      for (let i = 0; i < 80 && !(await picking(A)); i++) { await A.press(KEY.A, 4, 4); await d.step(14); }
      const open = await d.until(async () => (await picking(A)) && (await picking(B)) && (await picking(C))
        && (await lua(A, '#coop.client:pick_view().hold')) === '3', { max: 900 });
      t.check(`(${n}) the card is open in the three games`, open >= 0, `${open} frames`);
      if (open < 0) return;
      await gone.lua('coop.client._may_reconnect = function() return false end; return "ok"');
      for (const e of [A, B, C]) { await lua(e, 'coop.client:pick_join()'); if (e !== C) await d.step(40); }
      let lent = -1;
      for (let i = 0; i < 240 && lent < 0; i++) { await d.step(1); if ((await lua(C, 'coop.client.lend ~= nil')) === 'true') lent = i + 1; }
      const fights = await lua(A, 'coop.client.pair.state');
      d.net.cut(gone);
      t.check(`(${n}) C has lent and no battle has begun when ${name} drops (precondition)`, lent >= 0 && fights !== 'battle',
        `${lent} frames; pair ${fights}`);
      const free = await d.until(async () => (await lua(C, 'coop.client.lend == nil')) === 'true', { max: 1500, step: 5 });
      t.check(`(${n}) C's lend ends within ${SOON} frames`, free >= 0 && free <= SOON, `${free} frames`);
      t.check(`(${n}) C keeps its party`, (await C.r8(PLAYER_PARTY_COUNT)) === 2, `${await C.r8(PLAYER_PARTY_COUNT)} Pokémon; ${posStr(await pos(C))}`);
      await gone.lua('coop.client._may_reconnect = nil; return "ok"');
      const seat = name === 'A' ? 0 : 1;
      const back = await d.until(async () => (await present(C, seat)) === 'true' && (await present(gone, 2)) === 'true', { max: 2400 });
      t.check(`(${n}) ${name} comes back to the room`, back >= 0, `${back} frames`);
      const errs = [A, B, C].flatMap((e) => e.logs.filter((l) => /attempt to/.test(l)));
      t.check(`(${n}) no errors in the three games`, errs.length === 0, errs.slice(-1)[0] ?? 'none');
    } finally { await d.close(); }
  }
}
