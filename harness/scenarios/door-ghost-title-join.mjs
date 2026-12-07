// SPDX-License-Identifier: GPL-3.0-or-later

// door-ghost-title-join (door ghost): the two-device case. The portal joins the room as soon as the ROM loads, so the host is in the room
// while its game is still on the title screen. The guest then saw, inside the player's house, a frozen copy of the host's
// character on the door mat that blocked the way out, plus Dad at the table and the Swablu doll upstairs, none of them in the
// host's game. Here A (host) joins from its title screen, B (guest) from Littleroot, then A's game is loaded. Both walk into
// the house and out again several ways: together (B right behind A, entering while A is mid-warp), one after the other, and
// leaving one after the other. Every 4 frames: at most one partner object (local id 0xF1) on each side. On the same map: the
// game's own objects are the same in both games (no one only one player sees) and exactly one partner object on each side.
// B always walks out through the door mat.
import { Duo } from '../lib/duo.mjs';
import { KEY, LOCAL } from '../lib/emu.mjs';
import { join } from 'node:path';
import { A, pos, posStr, flag, inOverworld } from '../lib/game.mjs';
import { partnerCount } from './partner-ghost-single-object.mjs';
import { PLACE } from '../lib/addr.mjs';

export const title = 'door ghost: the host joins from its title screen; in and out of the house, one partner and the same people in both games';

const PARTNER = 0xf1;
// FLAG_HIDE_LITTLEROOT_TOWN_BRENDANS_HOUSE_BRENDAN (the rival on the 1F door mat), FLAG_HIDE_PLAYERS_HOUSE_DAD (Dad at the
// table), FLAG_HIDE_LITTLEROOT_TOWN_BRENDANS_HOUSE_2F_SWABLU_DOLL: set by the game's new-game script (pret, reference only)
// A game whose house is not Emerald's gives its own (PLACE.doorGhost: the tile in front of the door, the mat inside, the house's map
// and the hide flags its home state holds set; a game)
const G = PLACE.doorGhost ?? { door: { x: 5, y: 9 }, mat: { x: 8, y: 8 }, house: null, hide: { rival: 0x2e9, dad: 0x2de, swablu: 0x32f } };
const HIDE = G.hide, DOOR = G.door, MAT = G.mat;

// The game's own active objects (not the player, not the partner): "localId:gfx@x,y" sorted
async function natives(e) {
  const b = await e.rr(A.gObjectEvents, 16 * 0x24);
  const me = await e.r8(A.gPlayerAvatar + 5);
  const out = [];
  for (let i = 0; i < 16; i++) {
    const o = i * 0x24;
    if (!(b[o] & 1) || i === me || b[o + 8] === PARTNER) continue;
    out.push(`${b[o + 8]}:${b[o + 5]}@${b.readInt16LE(o + 0x10) - 7},${b.readInt16LE(o + 0x12) - 7}`);
  }
  return out.sort();
}
const ids = (list) => list.map((s) => s.split('@')[0]).join(' ');

export default async function (t, states) {
  const d = await Duo.start({ stateB: states.littleroot });
  const max = { A: 0, B: 0 };
  const watch = async (n) => {
    for (let i = 0; i < n; i += 4) {
      await d.step(4);
      max.A = Math.max(max.A, await partnerCount(d.A));
      max.B = Math.max(max.B, await partnerCount(d.B));
    }
  };
  // both on the same map: one partner object each, the same native objects in both games
  const census = async (label, shot) => {
    await watch(40);
    const [na, nb] = [await natives(d.A), await natives(d.B)];
    const [ca, cb] = [await partnerCount(d.A), await partnerCount(d.B)];
    if (shot) await d.B.shot(join(LOCAL, 'shots', `door-ghost-title-join-${shot}.png`));
    t.check(`${label}: one partner object on each side (never two)`, ca === 1 && cb === 1 && max.A <= 1 && max.B <= 1,
      `A ${ca}, B ${cb} (worst A ${max.A}, B ${max.B}); A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);
    t.check(`${label}: the same people in both games`, ids(na) === ids(nb), `A [${na.join(' ')}] B [${nb.join(' ')}]`);
  };
  const step = (e, dir) => d.walk(e, dir, 1);
  // to (x, y) outside, one step at a time (vertical first: the door is on the house's front row)
  const toTile = async (e, x, y) => {
    for (let i = 0; i < 12; i++) {
      const p = await pos(e);
      if (p.x === x && p.y === y) return true;
      await step(e, p.y !== y ? (p.y < y ? 'DOWN' : 'UP') : (p.x < x ? 'RIGHT' : 'LEFT'));
    }
    return false;
  };
  const toDoor = (e) => toTile(e, DOOR.x, DOOR.y);
  const behind = (e) => toTile(e, DOOR.x, DOOR.y + 1);
  const inside = async (e) => { const p = await pos(e); return G.house ? p?.group === G.house.group && p?.map === G.house.map : p?.group === 1; };
  // holds UP at the door until the house is loaded and the player is free
  const enter = async (e) => {
    await e.keys(KEY.UP);
    const f = await d.until(async () => (await inside(e)) && (await inOverworld(e)), { max: 300 });
    await e.keys(0);
    await watch(60);
    return f >= 0;
  };
  // from anywhere inside: onto the mat, then down through the door until outside
  const leave = async (e) => {
    for (let i = 0; i < 6 && (await inside(e)); i++) {
      const p = await pos(e);
      if (p.y < MAT.y && p.x !== MAT.x) await step(e, p.x < MAT.x ? 'RIGHT' : 'LEFT');
      else await step(e, 'DOWN');
    }
    await watch(60);
    return !(await inside(e));
  };
  try {
    // A boots to its title screen (the portal joins the room right after loading the ROM)
    await d.step(900);
    t.note(`A before its game is loaded: callback2 ${(await d.A.r32(A.gMain + 4)).toString(16)}, ${Object.keys(HIDE)[0]} hidden ${await flag(d.A, Object.values(HIDE)[0])}`);
    await d.connect();
    await watch(60);
    await d.A.load(states.littleroot); // A's game is loaded (CONTINUE, or the end of the intro)
    await d.until(async () => (await d.A.lua('return tostring(coop.client.obj_id ~= nil)')) === 'true' &&
      (await d.B.lua('return tostring(coop.client.obj_id ~= nil)')) === 'true', { max: 600 });
    await watch(120);
    const fl = {};
    for (const [k, id] of Object.entries(HIDE)) fl[k] = `${await flag(d.A, id)}/${await flag(d.B, id)}`;
    t.check('after the join: the people the new game hides stay hidden in both games (A/B)',
      Object.values(fl).every((v) => v === '1/1'), JSON.stringify(fl));
    await census('both outside after the join');

    // A below the door, facing it; B one tile behind A
    await behind(d.B);
    await toDoor(d.A);
    t.note(`start: A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);

    for (let round = 1; round <= 3; round++) {
      // 1) together: A goes in and B follows right behind, entering while A is mid-warp
      await d.A.keys(KEY.UP);
      await d.step(20);
      await d.B.keys(KEY.UP);
      const ok = (await d.until(async () => (await inside(d.A)) && (await inside(d.B)) &&
        (await inOverworld(d.A)) && (await inOverworld(d.B)), { max: 500 })) >= 0;
      await d.A.keys(0); await d.B.keys(0);
      t.check(`round ${round}: both went in together`, ok, `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);
      await census(`round ${round}: both inside after going in together`, round === 1 && 'inside');
      // 2) B leaves first, A right after
      t.check(`round ${round}: B walks out through the door`, await leave(d.B), `B ${posStr(await pos(d.B))}`);
      t.check(`round ${round}: A walks out after B`, await leave(d.A), `A ${posStr(await pos(d.A))}`);
      await census(`round ${round}: both outside again`);
      // 3) one after the other: B goes in alone, A follows a while later
      await toTile(d.A, DOOR.x + 1, DOOR.y + 1);
      await toDoor(d.B);
      t.check(`round ${round}: B goes in alone`, await enter(d.B), `B ${posStr(await pos(d.B))}`);
      await step(d.B, 'UP'); await step(d.B, 'LEFT');
      await toDoor(d.A);
      t.check(`round ${round}: A goes in after B`, await enter(d.A), `A ${posStr(await pos(d.A))}`);
      await census(`round ${round}: both inside, one after the other`);
      // 4) A leaves first, then B, who must get past the mat
      t.check(`round ${round}: A walks out first`, await leave(d.A), `A ${posStr(await pos(d.A))}`);
      t.check(`round ${round}: B walks out through the door after A`, await leave(d.B), `B ${posStr(await pos(d.B))}`);
      await census(`round ${round}: both outside, one after the other`);
      // back below the door, B behind A, for the next round
      await toTile(d.A, DOOR.x + 1, DOOR.y + 1);
      await behind(d.B);
      await toDoor(d.A);
    }
  } finally { await d.close(); }
}
