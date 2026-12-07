// SPDX-License-Identifier: GPL-3.0-or-later

// ghost-door-entry: the door a ghost walks into. A walks into its house door; B, on the same map, sees
// the door open and close (the game's own FieldAnimateDoorOpen / Close through the stub, CMD_DOOR) instead of the ghost vanishing in front
// of a shut door. Seen as the background tile maps in VRAM (the door's metatile is redrawn there by the game's door animation) changing within 10 frames of the partner leaving the map, and the control: they do not change in A's
// game before it walks (and B's stay put while nobody walks).
export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { PLACE } from '../lib/addr.mjs';
import { pos, goTo } from '../lib/game.mjs';

export const title = 'the door a ghost walks into: B sees the door open and close in its own game';

// The background tile maps (the last two screen blocks): the door's metatile is redrawn there at the first frame of the game's door
// animation (DrawDoorMetatileAt). The tile data in front of them animate on their own (flowers, water), the maps change only on a scroll or a redraw.
const MAPS = 0x0600E000, MAPS_BYTES = 0x2000;
const sum = async (e) => { const b = await e.rr(MAPS, MAPS_BYTES); let h = 0; for (const x of b) h = (h * 31 + x) >>> 0; return h; };
const luaNum = (e, s) => e.lua(`return tostring(${s})`).then(Number);

export default async function (t, states) {
  const st = ['littleroot', 'pallet'].find((s) => states[s]) ?? Object.keys(states)[0];
  const d = await Duo.start({ stateA: states[st], stateB: states[st] });
  try {
    await d.connect(); await d.step(240);
    const hasFx = await d.B.lua('local a = require("data.symbols").addr; return tostring(a.FieldAnimateDoorOpen ~= nil and a.FieldAnimateDoorClose ~= nil)');
    if (hasFx !== 'true') { t.note('this ROM\'s data do not name the door animation: nothing to check'); return; }
    const door = PLACE.door;
    await goTo(d.A, door[0], door[1], { maxSteps: 14 });
    await d.step(60);
    const idle = await sum(d.B);
    await d.step(60);
    t.check('control: B\'s background tile maps do not change while nobody walks', (await sum(d.B)) === idle);
    const outside = await pos(d.A);
    await d.A.keys(KEY.UP);
    let left = -1, changed = -1, base = idle;
    for (let f = 0; f < 240 && changed < 0; f++) {
      await d.step(1);
      const r = await d.B.lua('local r = coop.client.remote; return r and (r.group .. ":" .. r.map) or "-"');
      if (left < 0 && r !== `${outside.group}:${outside.map}` && r !== '-') left = f;
      if (left >= 0 && (await sum(d.B)) !== base) changed = f;
    }
    await d.A.keys(0);
    t.check('the partner left the map through the door', left >= 0, `at ${left}`);
    t.check('B\'s background tile maps changed within 10 frames of the partner leaving (the door opens)', changed >= 0 && changed - left <= 10, `left at ${left}, changed at ${changed}`);
    t.check('B asked for the door animation', (await luaNum(d.B, 'coop.client.door_n or 0')) >= 1);
    await d.step(150);
    const after = await sum(d.B);
    t.check('the door is closed again afterwards (the background tile maps are as before the door opened)', after === idle);
  } finally { await d.close(); }
}
