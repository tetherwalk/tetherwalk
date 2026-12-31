// SPDX-License-Identifier: GPL-3.0-or-later
// WALK_GIRL=A or B: that player of a whole walk chooses the girl at the game's own boy/girl menu, by keys; everybody else is the boy.
import { KEY } from './emu.mjs';
import { sym } from './addr.mjs';

export const GIRL = process.env.WALK_GIRL ?? '';
if (!['', 'A', 'B'].includes(GIRL)) throw new Error(`WALK_GIRL is A or B, not "${GIRL}"`);

// Whether the new game's speech stands at the boy/girl menu (the only code of this file a sealed game runs)
export const GIRL_LUA = 'local s = coop.client.screen; local g = s.I and s.I.gender; return tostring(g ~= nil and s:speech_step() == g.choose)';

const GIVES_UP = 8; // presses: under "same" (an older partner's rule) the menu holds the partner's choice, and a person takes it
let tried = 0;

// The key of a new game's walker: `key`, but DOWN while the one who wants the girl still has the menu's cursor on the boy
export async function introKey(e, key) {
  if (e.name !== GIRL || (await e.lua(GIRL_LUA)) !== 'true') return key;
  return (await e.r8(sym('sMenu#3') + 2)) === 1 || tried++ >= GIVES_UP ? key : KEY.DOWN;
}
