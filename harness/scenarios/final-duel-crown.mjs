// final-duel-crown: whoever holds the Final Duel's crown wears it on their head, in both games: after a win, after it changes
// hands, after a map change, and not with the rule off. What is on the sprite is our drawing (lib/crownart.lua): its tiles in OBJ
// VRAM and its colours in the hardware palette; and no frame shows the game's icon it was made from. The crown is set in both
// saves (final-duel-link-battle plays the duel that gives it).
import { Duo } from '../lib/duo.mjs';
import { setFlag } from '../lib/game.mjs';
import { flagId, PLACE, REC } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';
import { champions } from './final-duel-link-battle.mjs';

export const title = 'the Final Duel crown: over the holder on both screens, through a change of holder and a map change';
export const unlocked = true;
// Radical Red's maps leave a single sprite palette free and the crown never takes the last one: none is drawn there
export const skip = () => (REC.id === 'rr41' ? 'no free sprite palette for the crown on Radical Red' : undefined);

const ME = 1, THEM = 2;

// Lua shared by the two probes: is the picture of tile `tile`, sprite palette `pal`, our drawing, in VRAM and on the screen's
// own palette RAM (not only in the game's buffers)?
const OURS = `local m, art = coop.client.env.mem, require("lib.crownart")
  local function ours(tile, pal)
    for i, v in ipairs(art.tiles()) do if m.read16(0x06010000 + tile * 32 + (i - 1) * 2) ~= v then return false end end
    for i, v in ipairs(art.palette()) do if i > 1 and m.read16(0x05000200 + pal * 32 + (i - 1) * 2) ~= v then return false end end
    return true
  end`;

// the live crown sprite and whom it is over: "count holder x y on picture", x and y from the character it follows
const crown = (e) => e.lua(`${OURS}
  local A = require("data.symbols").addr
  local n, over, at_x, at_y, on, pic = 0, -1, 0, 0, false, "none"
  for i = 0, 63 do
    local at = A.gSprites + i * 0x44
    if m.read8(at + 0x3E) & 1 == 1 and m.read16(at + 0x3C) == 0x4B5C then
      n, over = n + 1, m.read16(at + 0x2E)
      local s = A.gSprites + m.read8(A.gObjectEvents + over * 0x24 + 4) * 0x44
      at_x, at_y = m.read16(at + 0x20) - m.read16(s + 0x20), m.read16(at + 0x22) - m.read16(s + 0x22)
      on = m.read8(at + 0x3E) & 4 == 0
      pic = ours(m.read16(at + 4) & 0x3FF, m.read16(at + 4) >> 12) and "ours" or "other"
    end
  end
  local who = over == coop.client.save:player_object_id() and "player" or (over >= 0 and "ghost" or "none")
  return string.format("%d %s %d %d %s %s", n, who, (at_x + 0x8000) % 0x10000 - 0x8000, (at_y + 0x8000) % 0x10000 - 0x8000,
    tostring(on), pic)`);

// this frame as the hardware draws it: "bare" when an OAM entry of the crown's tiles is on screen without our picture, "on" with it
const drawn = (e) => e.lua(`${OURS}
  local A = require("data.symbols").addr
  for i = 0, 63 do
    local at = A.gSprites + i * 0x44
    if m.read8(at + 0x3E) & 1 == 1 and m.read16(at + 0x3C) == 0x4B5C then
      local tile = m.read16(at + 4) & 0x3FF
      for o = 0, 127 do
        local a0, a1, a2 = m.read16(0x07000000 + o * 8), m.read16(0x07000000 + o * 8 + 2), m.read16(0x07000000 + o * 8 + 4)
        local x, y = a1 & 0x1FF, a0 & 0xFF
        if a2 & 0x3FF == tile and a0 & 0x300 ~= 0x200 and (x < 240 or x > 512 - 32) and y < 160 then
          return ours(tile, a2 >> 12) and "on" or "bare"
        end
      end
    end
  end
  return "-"`);

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const installed = (e) => e.lua('return tostring(require("lib.loader").installed(coop.client.env))');
    await d.until(async () => (await installed(d.A)) === 'true' && (await installed(d.B)) === 'true', { max: 300 });
    await champions(d);
    const hold = async (a, b) => {
      for (const [e, c] of [[d.A, a], [d.B, b]]) await e.lua(`require("lib.duel").set_crown(coop.client.save, ${c}); return "ok"`);
      await d.step(180);
    };
    const dy = await d.A.lua('local c = require("lib.crownart"); return require("data.symbols").addr.AddItemIconObject and c.DY_FIRERED or c.DY_EMERALD');
    const want = async (label, a, b) => {
      const got = [await crown(d.A), await crown(d.B)];
      const ok = [a, b].every((w, i) => got[i] === (w === 'none' ? '0 none 0 0 false none' : `1 ${w} 0 ${dy} true ours`));
      t.check(label, ok, got.join(' | '));
      if (process.env.SHOTS) for (const [n, e] of [['a', d.A], ['b', d.B]]) await e.shot(`${process.env.SHOTS}/crown-${label.replace(/\W+/g, '-')}-${n}.png`);
    };
    await hold(0, 0);
    await want('nobody holds it: no crown', 'none', 'none');
    // the crown is made now: every frame as it appears
    for (const [e, c] of [[d.A, ME], [d.B, THEM]]) await e.lua(`require("lib.duel").set_crown(coop.client.save, ${c}); return "ok"`);
    const seen = [{}, {}];
    for (let i = 0; i < 60; i++) {
      await d.step(1);
      for (const [k, e] of [[0, d.A], [1, d.B]]) { const f = await drawn(e); seen[k][f] = (seen[k][f] || 0) + 1; }
    }
    t.check('as it appears, no frame draws the icon it was made from', seen.every((f) => f.on > 0 && !f.bare), JSON.stringify(seen));
    await d.step(120);
    await want('A won: over A in both games', 'player', 'ghost');
    await hold(THEM, ME);
    await want('A lost it: over B in both games', 'ghost', 'player');
    for (const [e, x] of [[d.A, 5], [d.B, 6]]) await teleport(d, e, PLACE.house, 0, x, 6);
    await d.step(300);
    await want('after a map change: made again', 'ghost', 'player');
    await d.A.lua('coop.client.pair.rules = { final_duel_crown = false }; return "ok"');
    await d.step(180);
    await want('the rule off: no crown', 'none', 'none');
  } finally {
    await d.close();
  }
}
