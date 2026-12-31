// SPDX-License-Identifier: GPL-3.0-or-later

// trainer-walker-approach: a trainer that walks up and down (Andrew on Emerald's Route 103, the one of FireRed's 3:44)
// spots one player and comes to him, whichever player that is. The guest's copy of a walker is driven by the host's: replayed over the game's own approach,
// those steps never let it end, and the guest stayed locked until another battle started. After the battle both players
// are free and both games have him on the same tile again.
import { Duo } from '../lib/duo.mjs';
import { Bot, look, tap } from '../lib/bot.mjs';
import { A, giveOwn, givePokemon } from '../lib/game.mjs';
import { REC } from '../lib/addr.mjs';
import { STRONG, teleport } from '../lib/story-case.mjs';

export const title = 'NPC sync: a walking trainer that spots the host or the guest reaches that player';
// The walker (map and local id), the tile the player stands on, the one next to it and where the other player waits.
const CASE = {
  // he walks between rows 7 and 9 of column 50 and sees three tiles down
  bpee: { map: [0, 18], lid: 6, seen: [50, 12], next: '50,11', other: [53, 12] },
  // he walks rows 2 to 7 of column 36 and sees two tiles
  bpre: { map: [3, 44], lid: 8, seen: [36, 9], next: '36,8', other: [40, 9] },
}[REC.id === 'rr41' ? 'bpre' : REC.id]; // Radical Red keeps that map and its walker
export const skip = () => (CASE ? undefined : `no walking trainer named for ${REC.id}`);

async function walker(e) {
  const b = await e.rr(A.gObjectEvents, 16 * 0x24);
  for (let i = 0; i < 16; i++) {
    const o = i * 0x24;
    if ((b[o] & 1) && b[o + 8] === CASE.lid) return `${b.readInt16LE(o + 0x10) - 7},${b.readInt16LE(o + 0x12) - 7}`;
  }
  return 'none';
}

// Presses what the screen asks on both games until both are free for a while (the battle and its words).
async function finish(d) {
  const bots = [d.A, d.B].map((e) => new Bot(e, { screens: true }));
  let still = 0;
  for (let i = 0; i < 2500 && still < 20; i++) {
    const s = [await look(d.A), await look(d.B)];
    still = s[0].free && s[1].free ? still + 1 : 0;
    await tap(d, [[d.A, s[0].free ? 0 : bots[0].next(s[0])], [d.B, s[1].free ? 0 : bots[1].next(s[1])]]);
  }
  return still >= 20;
}

export default async function (t, states) {
  for (const who of ['guest', 'host']) {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      for (const e of [d.A, d.B]) {
        for (let i = 0; i < 3; i++) await givePokemon(e, { ...STRONG, slot: i, count: 3 });
        await giveOwn(e, { ...STRONG, count: 3 });
      }
      const [seen, other] = who === 'host' ? [d.A, d.B] : [d.B, d.A];
      await teleport(d, other, ...CASE.map, ...CASE.other);
      await teleport(d, seen, ...CASE.map, ...CASE.seen);
      for (let i = 0; i < 12; i++) await d.step(90); // nothing pressed: the approach is the game's alone
      const at = await walker(seen);
      t.check(`${who} spotted: the trainer has come to the tile next to the player`, at === CASE.next, `he stands at (${at})`);
      const free = await finish(d);
      await d.step(600);
      let a, b;
      for (let i = 0; i < 40; i++) { // a walker between two tiles: read again
        [a, b] = [await walker(d.A), await walker(d.B)];
        if (a === b) break;
        await d.step(8);
      }
      t.check(`${who} spotted, after the battle: both are free and the trainer is in the same place in both games`,
        free && a === b && a !== 'none', `free ${free}; A (${a}) B (${b})`);
    } finally { await d.close(); }
  }
}
