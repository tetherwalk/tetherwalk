// SPDX-License-Identifier: GPL-3.0-or-later

// npc-sync-skips-followers: the NPC sync skips follower objects. A follower keeps the local id and
// the map of its template, so on its own map it looks like one of the map's NPCs: the talk sync (lib/npcs.lua read_objects feeds
// on_talk, the snapshot and place_all) then took it for the NPC, and B's talk to its follower made A's game place and hold its own
// object of that local id on B's follower tile. In B's live game, on the map of npc-sync-talk's NPC (PLACE.talk):
//   (1) no follower: the map's NPC is in the objects the sync reads;
//   (2) the follower state names that object's slot (CFRU gFollowerState: in progress, object id): the sync no longer reads it;
//   (3) the follow ended: it is an NPC again (the skip lasts only while a follow is in progress);
//   (4) a talk to the NPC now (B's A press, follower state still marked) is not sent: A's game does not hold its object.
// Invented setup: the follower state is written by hand in B (nobody follows here: the CFRU follower talk script needs a real follower,
// so (4) cannot start a native talk and checks the held state in A after the notice would have gone), both players teleported next to the
// NPC (warpVia). The follower state's address comes from the game's data (data.cfru follower_state), not from here. CFRU games only.
import { Duo, NET_SLACK } from '../lib/duo.mjs';
import { A, pos, warpVia, setVar } from '../lib/game.mjs';
import { PLACE, K } from '../lib/addr.mjs';

export const title = 'NPC sync: a follower object is not read as an NPC (the talk sync skips it while the follow lasts)';

const { lid: LID, x: NX, y: NY, group: GROUP, map: MAP } = PLACE.talk;
const WAIT = 60 + NET_SLACK;
const REPEL_VAR = K.VAR_REPEL_STEP_COUNT - 0x4000;
const hasState = (e) => e.lua('local ok, d = pcall(require, "data.cfru"); return tostring(ok and type(d) == "table" and d.follower_state ~= nil)').then((s) => s === 'true');
// the sync's own read of the current map's objects (the same call its tick makes): is the NPC of local id LID in it?
const read = (e) => e.lua(`local o = require("lib.npcs").read_objects(coop.client.env.mem, ${GROUP}, ${MAP})
  return tostring(o[${LID}] ~= nil)`).then((s) => s === 'true');
const follow = (e, on, slot) => e.lua(`local s = require("data.cfru").follower_state; local m = coop.client.env.mem
  m.write8(s, ${on ? 1 : 0}); m.write8(s + 1, ${slot}); return "ok"`);
const busy = async (e) => (await e.lua(`return tostring(coop.client.npcs.busy[${LID}] ~= nil)`)) === 'true';
async function slotOf(e) {
  const p = await pos(e), b = await e.rr(A.gObjectEvents, 16 * 0x24);
  for (let i = 0; i < 16; i++) {
    const o = b.subarray(i * 0x24, (i + 1) * 0x24);
    if ((o[0] & 1) && o[8] === LID && o[9] === p.map && o[10] === p.group) return i;
  }
  return -1;
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await d.step(60);
    if (!(await hasState(d.B))) { t.note('this game has no CFRU follower state in its data: nothing to check'); return; }
    await warpVia(d.B, GROUP, MAP, NX + 1, NY, { adv: (n) => d.step(n) });
    await warpVia(d.A, GROUP, MAP, NX, NY + 1, { adv: (n) => d.step(n) });
    for (const e of [d.A, d.B]) await setVar(e, REPEL_VAR, 250);
    await d.step(WAIT);
    const slot = await slotOf(d.B);
    t.check('setup: B stands on the NPC\'s map and its object is there', slot >= 0, `slot ${slot}`);
    if (slot < 0) return;
    t.check('(1) no follower: the sync reads the map\'s NPC', await read(d.B));
    await follow(d.B, true, slot);
    t.check('(2) the follower state names its slot: the sync does not read it', !(await read(d.B)));
    await d.step(WAIT);
    t.check('(4) A\'s game does not hold its object of that local id while B has it as a follower', !(await busy(d.A)));
    await follow(d.B, false, slot);
    t.check('(3) the follow ended: the sync reads the NPC again', await read(d.B));
  } finally { await d.close(); }
}
