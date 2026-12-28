// SPDX-License-Identifier: GPL-3.0-or-later

// The way out of a pair battle, counted frame by frame in one game: from the last frame of the battle's own loop to the first one in
// the world, and how many of them were FireRed's link end screen (the VS screen with the outcome word, which a pair battle leaves out).
import { A } from './addr.mjs';

export const wayOutArm = (e) => e.lua(`_G.WAY_OUT = { out = 0, screen = 0 }
  local main, world = ${A.BattleMainCB2} & ~1, ${A.CB2_Overworld} & ~1
  local first, last = ${(A.CB2_InitEndLinkBattle ?? 0)} & ~1, ${(A.CB2_EndLinkBattle ?? 0)} & ~1
  local seen, done
  callbacks:add("frame", function()
    if done then return end
    local cb2 = emu:read32(${A.gMain} + 4) & ~1
    if cb2 == main then seen, WAY_OUT.out, WAY_OUT.screen = true, 0, 0 return end
    if not seen then return end
    if cb2 == world then done, WAY_OUT.done = true, true return end
    WAY_OUT.out = WAY_OUT.out + 1
    if first ~= 0 and (cb2 == first or cb2 == last) then WAY_OUT.screen = WAY_OUT.screen + 1 end
  end)
  return "ok"`);

// -> { done, out: frames between the battle and the world, screen: those spent on the link end screen }
export const wayOut = async (e) => {
  const [done, out, screen] = (await e.lua('return tostring(WAY_OUT.done) .. " " .. WAY_OUT.out .. " " .. WAY_OUT.screen')).split(' ');
  return { done: done === 'true', out: Number(out), screen: Number(screen) };
};
