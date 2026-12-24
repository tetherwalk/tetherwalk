// SPDX-License-Identifier: GPL-3.0-or-later

// partner-follower-drawn: the partner's follower is drawn on this side. B's game
// has a CFRU follower out (gFollowerState: in progress + its object slot); the pos message carries its graphics id (`f`) and A's stub
// spawns a second ghost object (local id 0xF3) one tile behind B's ghost along the way B faces. In A's live game:
//   (0) B has just arrived on this map: no follower is drawn before the first step, as the game keeps B's own hidden until then;
//   (1) B steps: A holds an object of local id 0xF3 with the follower's graphics id;
//   (2) it stands one tile behind B's ghost (opposite the way B faces);
//   (3) B walks and turns: it keeps one tile behind, along B's new way;
//   (4) B puts the follower away: the object is gone;
//   (5) the object table never overflows (at most 16 slots in use; the stub keeps the leash's and the slot cap's reserve).
// Invented setup: nobody follows in B (the follower state is written by hand, as in npc-sync-skips-followers) and the object of B's follower slot is an NPC
// of the map whose graphics id is set to FOLLOWER_GFX (below 256: the stub's spawn reads the lower byte only). Both players are
// teleported next to the NPC (warpVia). The follower state's address comes from the game's data (data.cfru follower_state). rr41 only.
import { Duo, NET_SLACK } from '../lib/duo.mjs';
import { A, pos, warpVia, setVar, walk } from '../lib/game.mjs';
import { PLACE, K, REC } from '../lib/addr.mjs';

export const title = 'Follower sync: the partner\'s follower is drawn one tile behind his ghost, follows his steps and goes when he puts it away';
export const skip = () => (REC.id === 'rr41' ? undefined : 'only Radical Red has the CFRU follower');

const { lid: LID, x: NX, y: NY, group: GROUP, map: MAP } = PLACE.talk;
const WAIT = 90 + NET_SLACK;
const REPEL_VAR = K.VAR_REPEL_STEP_COUNT - 0x4000;
const FOLLOWER_GFX = 201;
const AHEAD = { 1: [0, 1], 2: [0, -1], 3: [-1, 0], 4: [1, 0] };
const follow = (e, on, slot) => e.lua(`local s = require("data.cfru").follower_state; local m = coop.client.env.mem
  m.write8(s, ${on ? 1 : 0}); m.write8(s + 1, ${slot}); return "ok"`);
async function objects(e) {
  const b = await e.rr(A.gObjectEvents, 16 * 0x24), out = [];
  for (let i = 0; i < 16; i++) {
    const o = b.subarray(i * 0x24, (i + 1) * 0x24);
    out.push({ i, on: !!(o[0] & 1), gfx: o[5], lid: o[8], x: o.readInt16LE(0x10), y: o.readInt16LE(0x12), dir: o[0x18] & 0xF, hi: o[0x23] });
  }
  return out;
}
const find = (os, lid) => os.find((o) => o.on && o.lid === lid);
async function slotOf(e) {
  const p = await pos(e);
  const b = await e.rr(A.gObjectEvents, 16 * 0x24);
  for (let i = 0; i < 16; i++) {
    const o = b.subarray(i * 0x24, (i + 1) * 0x24);
    if ((o[0] & 1) && o[8] === LID && o[9] === p.map && o[10] === p.group) return i;
  }
  return -1;
}
const rel = (f, g) => `(${f.x - g.x},${f.y - g.y})`;

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await d.step(60);
    await warpVia(d.B, GROUP, MAP, NX + 1, NY - 1, { adv: (n) => d.step(n) });
    await warpVia(d.A, GROUP, MAP, NX - 3, NY + 3, { adv: (n) => d.step(n) });
    for (const e of [d.A, d.B]) await setVar(e, REPEL_VAR, 250);
    await d.step(WAIT);
    const slot = await slotOf(d.B);
    t.check('setup: B\'s NPC object is there', slot >= 0, `slot ${slot}`);
    if (slot < 0) return;
    t.check('no follower yet: A holds no 0xF3 object', !find(await objects(d.A), 0xF3));
    const base = A.gObjectEvents + slot * 0x24;
    await d.B.w8(base + 5, FOLLOWER_GFX); await d.B.w8(base + 0x23, 0);
    await follow(d.B, true, slot);
    await d.step(WAIT);
    t.check('(0) B has not stepped on this map: no follower is drawn yet', !find(await objects(d.A), 0xF3));
    await walk(d.B, 'DOWN', 1); await d.step(WAIT);
    let os = await objects(d.A), f = find(os, 0xF3), g = find(os, 0xF1);
    t.check('(1) B stepped: A holds the follower object with its graphics id', !!f && f.gfx === FOLLOWER_GFX, f ? `gfx ${f.gfx}` : 'no object');
    const bd = async () => find(await objects(d.B), 0xFF)?.dir ?? 1;
    const behind = async (label) => {
      const os2 = await objects(d.A), f2 = find(os2, 0xF3), g2 = find(os2, 0xF1), dir = await bd();
      const a = AHEAD[dir] ?? AHEAD[1];
      const ok = !!f2 && !!g2 && f2.x === g2.x - a[0] && f2.y === g2.y - a[1];
      t.check(label, ok, f2 && g2 ? `follower - ghost = ${rel(f2, g2)}, B faces ${dir}` : 'object missing');
    };
    if (f && g) await behind('(2) it stands one tile behind B\'s ghost');
    await walk(d.B, 'RIGHT', 2); await d.step(WAIT);
    await behind('(3) B walked right: it stays one tile behind');
    await walk(d.B, 'DOWN', 2); await d.step(WAIT);
    await behind('(3) B turned and walked down: it stays one tile behind');
    const used = (await objects(d.A)).filter((o) => o.on).length;
    t.check('(5) slots in use <= 16', used <= 16, `${used} in use with the follower out`);
    await follow(d.B, false, slot);
    await d.step(WAIT);
    t.check('(4) B put the follower away: the object is gone', !find(await objects(d.A), 0xF3));
    t.check('the partner\'s ghost stays', !!find(await objects(d.A), 0xF1));
  } finally { await d.close(); }
}
