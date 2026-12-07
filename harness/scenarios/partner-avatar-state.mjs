// SPDX-License-Identifier: GPL-3.0-or-later

// partner-avatar-state: the partner's avatar shows the right state.
// A's gPlayerAvatar.flags are staged (surfing 0x08, a bike 0x02, the dive 0x10 where the game has dive sheets): the bench has no
// reachable water or bike in a freshly started game. The check is on B's side: the graphics info the partner's ghost uses (the
// pointer of its spare graphics id) is the info of the matching kind of A's character, within 10 frames (net 0), and the normal one
// again when A is back on foot. Frames after the flags change are counted one by one.
export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { A, K } from '../lib/addr.mjs';
import { REC } from '../lib/addr.mjs';

export const title = 'the partner\'s avatar shows the right state: bike, surf, dive graphics';

// the kinds of the data tables, per variant, first found first (the same list art.lua uses, written again here on purpose)
const KINDS = { normal: ['normal'], surf: ['surfing', 'surfrun', 'surf'], mach: ['machbike', 'bike'], acro: ['acrobike', 'bike'], under: ['underwater'] };
const FLAGS = { normal: 0, surf: 0x08, mach: 0x02, acro: 0x04, under: 0x10 };

// B's view: the ghost's graphics id, its info pointer now, and the original info of each kind of the ghost's character
const view = (e) => e.lua(`
  local s = require("data.sprites"); local c = coop.client
  if not c.obj_id then return "none" end
  local gfx = c.save:object(c.obj_id).gfx
  local cur = emu:read32(s.GFX_INFO_PTRS + gfx * 4)
  local out = { gfx, cur }
  for _, ch in ipairs(s.chars) do
    if ch.spare[1] == gfx then
      for _, g in ipairs(ch.gfx) do out[#out + 1] = g[4][1] .. "=" .. g[2] end
    end
  end
  return table.concat(out, ",")`).then((s) => {
  if (s === 'none') return null;
  const [gfx, cur, ...kinds] = s.split(',');
  return { gfx: Number(gfx), cur: Number(cur), info: Object.fromEntries(kinds.map((k) => k.split('=')).map(([n, v]) => [n, Number(v)])) };
});

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(120);
    const applied = (await d.B.lua('return tostring(require("lib.art").applied)')) === 'true';
    if (!applied) { t.note(`the small art is not in place on ${REC.id} (not approved or no sheets): the partner keeps its normal graphics, nothing to show`); return; }
    const base = await view(d.B);
    t.check('B has a ghost for A with the spare graphics id and the normal info', !!base && base.info.normal === base.cur, base ? `gfx ${base.gfx}, info 0x${base.cur.toString(16)}` : 'no ghost');
    if (!base) return;
    const limit = process.env.COOP_NET ? 40 : 10;
    const flagsAt = A.gPlayerAvatar;
    const run = [['surf', 'surf'], ['mach', 'bike'], ['acro', 'bike'], ['under', 'dive']];
    for (const [variant, name] of run) {
      const kinds = KINDS[variant].filter((k) => k in base.info);
      if (!kinds.length) { t.note(`${name} (${variant}): no ${KINDS[variant].join('/')} sheet on ${REC.id}: the ghost stays normal (nothing to show)`); continue; }
      const want = base.info[kinds[0]];
      await d.A.w8(flagsAt, FLAGS[variant]);
      let n = -1;
      for (let i = 1; i <= 120; i++) { await d.step(1); if ((await view(d.B))?.cur === want) { n = i; break; } }
      t.check(`${name}: B's ghost has the ${kinds[0]} info within ${limit} frames`, n > 0 && n <= limit, `${n} frames (info 0x${want.toString(16)})`);
      await d.A.w8(flagsAt, 0);
      let m = -1;
      for (let i = 1; i <= 120; i++) { await d.step(1); if ((await view(d.B))?.cur === base.info.normal) { m = i; break; } }
      t.check(`${name}: back on foot, the ghost has the normal info within ${limit} frames`, m > 0 && m <= limit, `${m} frames`);
    }
  } finally { await d.close(); }
}
