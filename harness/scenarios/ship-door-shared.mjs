// SPDX-License-Identifier: GPL-3.0-or-later

// ship-door-shared: Emerald's Abandoned Ship, a cabin door locked until its key is used. One player unlocks it while the partner
// stands in the same corridor: the partner walks through it too, without leaving the corridor first (the game itself draws the
// unlocked door only when the corridor is entered). Once with each player unlocking, the second time with the partner's controls held.
// Invented memory setup: both warped to the corridor; the key's flag is set in one game, as the door's own script does.
import { Duo } from '../lib/duo.mjs';
import { A, givePokemon, setFlag, flag, pos, posStr } from '../lib/game.mjs';
import { REC } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';

export const title = "Abandoned Ship: the cabin door one player unlocks is unlocked for the partner in the same corridor";
export const unlocked = true;
export const skip = () => (/^bpe/.test(REC.id) ? undefined : `Emerald only: the active ROM is ${REC.id}`);

const CORRIDOR = [24, 57], DOOR = 0xEF, X = 11, Y = 4;
const tile = (e) => e.lua(`local f = require("lib.follow"); local m = coop.client.env.mem
  return m.read16(m.read32(f.BACKUP_LAYOUT + 8) + ((${Y} + 7) * m.read32(f.BACKUP_LAYOUT) + ${X} + 7) * 2) & 0x3FF`);

async function run(t, states, opener) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const first = d[opener], other = opener === 'A' ? d.B : d.A, who = opener === 'A' ? 'B' : 'A';
  try {
    await d.connect();
    for (const e of [d.A, d.B]) await givePokemon(e, { level: 60, exp: 211060, hp: 700, stat: 700, moves: [[57, 15]], slot: 0, count: 1, species: 260 });
    await d.step(120);
    await teleport(d, first, ...CORRIDOR, X + 1, Y + 1);
    await teleport(d, other, ...CORRIDOR, X, Y + 1);
    const locked = await tile(other);
    // the second time the partner's controls are held by the mod, as while a story scene waits for the other player (invented: the hold
    // of a trio's reserve, switched on by hand)
    const held = opener === 'B';
    if (held) { await other.lua('coop.client._lend_holds = function() return true end'); await d.step(30); }
    await setFlag(first, DOOR);
    await d.step(300);
    t.check(`${opener} unlocks: the flag reaches ${who}, and the door is drawn unlocked there`, (await flag(other, DOOR)) === 1 && (await tile(other)) !== locked,
      `flag ${await flag(other, DOOR)}, tile ${locked} -> ${await tile(other)}`);
    if (held) {
      t.check(`${who}'s controls are still held after it`, (await other.r8(A.sLockFieldControls)) === 1 && (await other.r8(A.sGlobalScriptContextStatus)) === 2);
      await other.lua('coop.client._lend_holds = nil');
      await d.step(30);
    }
    await d.walk(other, 'UP', 1);
    await d.step(240);
    const p = await pos(other);
    t.check(`${who} goes through it`, !(p.group === CORRIDOR[0] && p.map === CORRIDOR[1]), posStr(p));
  } finally { await d.close(); }
}

export default async function (t, states) {
  for (const o of ['A', 'B']) await run(t, states, o);
}
