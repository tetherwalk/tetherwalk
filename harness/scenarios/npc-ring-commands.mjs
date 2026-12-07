// SPDX-License-Identifier: GPL-3.0-or-later

// npc-ring-commands: the stub's NPC ring at the Thumb level. Lua writes entries into the mailbox ring by hand
// (lib/npcs.lua ring_push, no partner, no network) and the stub applies them in the real game, on one of Littleroot Town's walkers:
// (1) TYPE: the object takes a FACE movement type (and stops walking by itself);
// (2) PLACE then STEP in one burst apply in order: the object ends one step past the placed tile, facing the step;
// (3) FACE turns it; (4) every entry bumped NPC_APPLIED and the ring drained (tail = head);
// (5) a STEP into the player's tile is held one tile short (NPC_HELD up, entry stays in the ring, the object does not move);
// (6) once the player has moved two tiles away the held step applies (a native step onto the tile the player left);
// (7) a held step is dropped by NPC_FLUSH (ring empty, flag cleared, the object never moved, nothing applied);
// (8) an entry for a local id the map does not hold, and one of an unknown kind, are dropped and counted (NPC_DROPPED), without
//     stalling the entry between them.
// No invented setup: the walkers are the map's own; the entries are the ones lib/npcs.lua writes.
import { Duo } from '../lib/duo.mjs';
import { A, pos } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';

export const title = 'NPC sync: the stub NPC ring (TYPE, PLACE, STEP, FACE in order; the hold short of the player; FLUSH; drops)';

const DX = { 1: 0, 2: 0, 3: -1, 4: 1 }, DY = { 1: 1, 2: -1, 3: 0, 4: 0 };
const KEYS = { 1: 'DOWN', 2: 'UP', 3: 'LEFT', 4: 'RIGHT' };
const OPP = { 1: 2, 2: 1, 3: 4, 4: 3 };
const MAP_OFFSET = 7;

const objects = async (e) => {
  const b = await e.rr(A.gObjectEvents, 16 * 0x24), out = [];
  for (let i = 0; i < 16; i++) {
    const o = b.subarray(i * 0x24, (i + 1) * 0x24);
    if (o[0] & 1) out.push({ slot: i, lid: o[8], x: o.readInt16LE(0x10) - MAP_OFFSET, y: o.readInt16LE(0x12) - MAP_OFFSET, d: o[0x18] & 0xF, type: o[6] });
  }
  return out;
};
const box16 = (e, name) => e.lua(`return tostring(coop.client.box:u16("${name}"))`).then(Number);
const box8 = (e, name) => e.lua(`return tostring(coop.client.box:u8("${name}"))`).then(Number);
const used = (e) => e.lua('return tostring(require("lib.npcs").ring_used(coop.client.box))').then(Number);
const walkable = async (e, x, y) => (await e.lua(`return tostring(require("lib.follow").walkable(coop.client.env.mem, ${x}, ${y}))`)) === 'true';
// one ring entry, as lib/npcs.lua writes it
const push = (e, lid, kind, { arg = 0, flags = 0, x = 0, y = 0 } = {}) =>
  e.lua(`local mb = require("lib.mailbox"); return tostring(require("lib.npcs").ring_push(coop.client.box, ${lid}, { kind = ${typeof kind === 'number' ? kind : `mb.NPC.${kind}`}, arg = ${arg}, flags = ${flags}, x = ${x}, y = ${y} }))`);
const K = (e, name) => e.lua(`return tostring(require("data.symbols").const.${name})`).then(Number);

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot, checkpoints: false });
  try {
    const e = d.A;
    await e.lua('coop.client:install()'); // the stub only: no room, no partner, nothing else writes the ring
    await d.step(90);
    const mt = { 1: await K(e, 'MT_FACE_DOWN') };
    const walk = { 1: await K(e, 'WALK_DOWN'), 2: await K(e, 'WALK_UP'), 3: await K(e, 'WALK_LEFT'), 4: await K(e, 'WALK_RIGHT') };
    const me = await pos(e);
    const objs = await objects(e);
    // Littleroot's walkers are local ids 1-3; a game whose start map numbers them otherwise names one (PLACE.walker, a game)
    const lid = [PLACE.walker, 1, 2, 3].filter((l) => l != null).find((l) => objs.some((o) => o.lid === l));
    t.check('the stub is active with an empty ring and a walker is on the map', lid !== undefined && (await used(e)) === 0 && (await box8(e, 'NPC_FLUSH')) === 0,
      `walker lid ${lid}; map ${me.group}:${me.map}; player (${me.x},${me.y})`);
    if (lid === undefined) return;
    const mine = () => objects(e).then((os) => os.find((o) => o.lid === lid));
    const occupied = async (except) => new Set((await objects(e)).filter((o) => o.lid !== except).map((o) => `${o.x},${o.y}`));
    const applied0 = await box16(e, 'NPC_APPLIED'), dropped0 = await box16(e, 'NPC_DROPPED');

    // (1) TYPE: the walker stops deciding for itself
    await push(e, lid, 'TYPE', { arg: mt[1] });
    await d.step(6);
    const o1 = await mine();
    await d.step(300);
    const o1b = await mine();
    t.check('(1) TYPE: the object takes the FACE_DOWN movement type and stands still for 300 frames', o1.type === mt[1] && o1b.x === o1.x && o1b.y === o1.y,
      `type 0x${o1.type.toString(16)}; (${o1.x},${o1.y}) -> (${o1b.x},${o1b.y})`);

    const occ = await occupied(lid);
    let plan = null;
    for (const d1 of [1, 2, 3, 4]) {
      const t1 = { x: o1b.x + DX[d1], y: o1b.y + DY[d1] };
      if (!(await walkable(e, t1.x, t1.y)) || occ.has(`${t1.x},${t1.y}`)) continue;
      for (const d2 of [1, 2, 3, 4]) {
        const t2 = { x: t1.x + DX[d2], y: t1.y + DY[d2] };
        const isMe = (q) => q.x === me.x && q.y === me.y;
        if ((t2.x !== o1b.x || t2.y !== o1b.y) && (await walkable(e, t2.x, t2.y)) && !occ.has(`${t2.x},${t2.y}`) && !isMe(t1) && !isMe(t2)) { plan = { t1, t2, d2 }; break; }
      }
      if (plan) break;
    }
    t.check('a free two-tile path next to the walker exists for the bench', plan !== null, JSON.stringify(plan));
    if (!plan) return;
    await push(e, lid, 'PLACE', { x: plan.t1.x + MAP_OFFSET, y: plan.t1.y + MAP_OFFSET, arg: 3 });
    await push(e, lid, 'STEP', { arg: walk[plan.d2], flags: plan.d2 });
    await d.step(40);
    const o2 = await mine();
    t.check('(2) PLACE then STEP apply in order: the object ends one step past the placed tile, facing the step',
      o2.x === plan.t2.x && o2.y === plan.t2.y && o2.d === plan.d2,
      `placed (${plan.t1.x},${plan.t1.y}), step ${KEYS[plan.d2]}, expected (${plan.t2.x},${plan.t2.y}) d=${plan.d2}; now (${o2.x},${o2.y}) d=${o2.d}`);

    // (3) FACE
    const turn = o2.d === 2 ? 4 : 2;
    await push(e, lid, 'FACE', { arg: turn });
    await d.step(10);
    const o3 = await mine();
    t.check('(3) FACE turns the object without moving it', o3.d === turn && o3.x === o2.x && o3.y === o2.y, `d ${o2.d} -> ${o3.d}; (${o3.x},${o3.y})`);
    const applied1 = await box16(e, 'NPC_APPLIED');
    t.check('(4) every entry was applied and counted, the ring is drained, nothing dropped',
      applied1 - applied0 === 4 && (await used(e)) === 0 && (await box16(e, 'NPC_DROPPED')) === dropped0,
      `applied +${applied1 - applied0} (TYPE, PLACE, STEP, FACE), ring used ${await used(e)}, dropped ${(await box16(e, 'NPC_DROPPED')) - dropped0}`);

    // (5)-(6) the walker on N = P + dd steps toward P (direction opp); then the player walks away (direction opp) two tiles
    const occ2 = await occupied(lid);
    let hold = null;
    for (const dd of [1, 2, 3, 4]) {
      const opp = OPP[dd];
      const n = { x: me.x + DX[dd], y: me.y + DY[dd] };
      const p1 = { x: me.x + DX[opp], y: me.y + DY[opp] }, p2 = { x: me.x + 2 * DX[opp], y: me.y + 2 * DY[opp] };
      if ((await walkable(e, n.x, n.y)) && (await walkable(e, p1.x, p1.y)) && (await walkable(e, p2.x, p2.y)) && ![n, p1, p2].some((q) => occ2.has(`${q.x},${q.y}`))) {
        hold = { dd, opp, n, p2 };
        break;
      }
    }
    t.check('a free line of floor around the player exists for the bench (walker, player, two tiles beyond)', hold !== null, JSON.stringify(hold));
    if (!hold) return;
    await push(e, lid, 'PLACE', { x: hold.n.x + MAP_OFFSET, y: hold.n.y + MAP_OFFSET, arg: 0 });
    await d.step(6);
    const h0 = await box16(e, 'NPC_HELD'), a0 = await box16(e, 'NPC_APPLIED');
    await push(e, lid, 'STEP', { arg: walk[hold.opp], flags: hold.opp });
    await d.step(60);
    const o5 = await mine();
    const h5 = await box16(e, 'NPC_HELD');
    t.check('(5) the step into the player\'s tile is held: NPC_HELD up, the entry stays in the ring, the object stays one tile short',
      h5 > h0 && (await used(e)) === 1 && o5.x === hold.n.x && o5.y === hold.n.y && (await box16(e, 'NPC_APPLIED')) === a0,
      `held ${h0} -> ${h5}; ring ${await used(e)}; object (${o5.x},${o5.y}) next to player (${me.x},${me.y})`);
    await d.walk(e, KEYS[hold.opp], 2);
    const me2 = await pos(e);
    await d.step(40);
    const o6 = await mine();
    t.check('(6) after the player moved two tiles away the held step applies: the object stands on the tile the player left',
      me2.x === hold.p2.x && me2.y === hold.p2.y && o6.x === me.x && o6.y === me.y && (await used(e)) === 0,
      `player (${me.x},${me.y}) -> (${me2.x},${me2.y}); object (${o6.x},${o6.y}); ring ${await used(e)}`);

    // (7) the same held step, dropped by NPC_FLUSH: the object is placed next to the player again, in the line of the walk
    const back = { x: me2.x + DX[hold.dd], y: me2.y + DY[hold.dd] };
    await push(e, lid, 'PLACE', { x: back.x + MAP_OFFSET, y: back.y + MAP_OFFSET, arg: 0 });
    await d.step(6);
    const h1 = await box16(e, 'NPC_HELD'), a1 = await box16(e, 'NPC_APPLIED');
    await push(e, lid, 'STEP', { arg: walk[hold.opp], flags: hold.opp });
    await d.step(30);
    const heldNow = (await box16(e, 'NPC_HELD')) > h1 && (await used(e)) === 1;
    await e.lua('coop.client.box:set_u8("NPC_FLUSH", 1)');
    await d.step(10);
    const o7 = await mine();
    t.check('(7) NPC_FLUSH drops the held step: ring empty, flag cleared, the object never moved, nothing more was applied',
      heldNow && (await used(e)) === 0 && (await box8(e, 'NPC_FLUSH')) === 0 && o7.x === back.x && o7.y === back.y && (await box16(e, 'NPC_APPLIED')) === a1,
      `held first: ${heldNow}; ring ${await used(e)}; flush ${await box8(e, 'NPC_FLUSH')}; object (${o7.x},${o7.y}) expected (${back.x},${back.y}); applied +${(await box16(e, 'NPC_APPLIED')) - a1}`);

    // (8) drops
    const dr0 = await box16(e, 'NPC_DROPPED'), ap0 = await box16(e, 'NPC_APPLIED');
    await push(e, 0x7E, 'FACE', { arg: 1 });       // no such object
    await push(e, lid, 'FACE', { arg: 3 });        // between them: still applied
    await push(e, lid, 9, { arg: 0 });             // unknown kind
    await d.step(20);
    const o8 = await mine();
    t.check('(8) an unknown object and an unknown kind are dropped and counted, the entry between them still applies',
      (await box16(e, 'NPC_DROPPED')) - dr0 === 2 && (await box16(e, 'NPC_APPLIED')) - ap0 === 1 && o8.d === 3 && (await used(e)) === 0,
      `dropped +${(await box16(e, 'NPC_DROPPED')) - dr0}, applied +${(await box16(e, 'NPC_APPLIED')) - ap0}, d=${o8.d}, ring ${await used(e)}`);
  } finally { await d.close(); }
}
