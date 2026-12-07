// SPDX-License-Identifier: GPL-3.0-or-later

// partner-ghost-single-object (partner ghost): at most ONE partner object (local_id 0xF1) on screen, on each side, ever. The partner must never show up twice
// on the guest's screen (one copy moving, one frozen). The client remembered the partner's object slot in Lua only: whenever the
// stub was lost for a frame without a map change (the game resets callback1 after a battle or a loaded save and keeps its
// objects) it forgot the slot, saw "no object" and spawned again. The game's own duplicate check only compares the map ids
// stored in the object, so the spawn is either refused (the first object stays, untracked and frozen, and the client fails to
// spawn every frame) or, with other map ids, accepted (two objects). Every sample counts the slots of gObjectEvents that hold an
// active object with local_id 0xF1; the count is also watched every 4 frames in the stretches where things change.
export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, inOverworld, partnerObj, po } from '../lib/game.mjs';
import { sym, PLACE, inHouse } from '../lib/addr.mjs';

export const title = 'partner ghost: never two partner objects (after menus, doors, a reconnect)';

const symOr = (n) => { try { return sym(n); } catch { return null; } }; // A game's start menu is its own: null there, its first entry is the bag
const START_ACTIONS = symOr('sCurrentStartMenuActions'), START_COUNT = symOr('sNumStartMenuActions'), START_CURSOR = symOr('sStartMenuCursorPos'), MENU_ACTION_BAG = 2;

// How many active partner objects (local_id 0xF1) this emulator's gObjectEvents holds
export async function partnerCount(e) {
  const b = await e.rr(A.gObjectEvents, 16 * 0x24);
  let n = 0;
  for (let i = 0; i < 16; i++) if ((b[i * 0x24] & 1) && b[i * 0x24 + 8] === 0xf1) n++;
  return n;
}

const tap = async (d, e, key, hold = 4, after = 16) => { await e.keys(key); await d.step(hold); await e.keys(0); await d.step(after); };

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const max = { A: 0, B: 0 };
  // advances n frames sampling the count every 4 frames; keeps the worst seen on each side
  const watch = async (n) => {
    for (let i = 0; i < n; i += 4) {
      await d.step(4);
      max.A = Math.max(max.A, await partnerCount(d.A));
      max.B = Math.max(max.B, await partnerCount(d.B));
    }
  };
  const counts = async () => `A ${await partnerCount(d.A)}, B ${await partnerCount(d.B)} (worst so far A ${max.A}, B ${max.B})`;
  const one = async (label, want = { A: 1, B: 1 }) => {
    await watch(8);
    const [a, b] = [await partnerCount(d.A), await partnerCount(d.B)];
    t.check(label, a === want.A && b === want.B && max.A <= 1 && max.B <= 1, await counts());
  };
  try {
    await d.connect();
    await watch(120);
    await one('both together outside: one partner object on each side');

    // 1) a menu screen (the bag): a CB2 change and a return to the field, the map does not change
    for (const [name, e] of [['B', d.B], ['A', d.A]]) {
      await tap(d, e, KEY.START, 4, 30);
      const n = START_CURSOR ? await e.r8(START_COUNT) : 0;
      const want = START_CURSOR ? [...(await e.rr(START_ACTIONS, 9))].slice(0, n).indexOf(MENU_ACTION_BAG) : -1;
      for (let i = 0; i < 9 && want >= 0 && (await e.r8(START_CURSOR)) !== want; i++) await tap(d, e, KEY.DOWN, 4, 10);
      await tap(d, e, KEY.A, 4, 10);
      await watch(120); // the bag screen
      await tap(d, e, KEY.B, 4, 10);
      await watch(120); // back in the field (the start menu open again)
      await tap(d, e, KEY.B, 4, 10);
      await watch(120);
      if (!START_CURSOR) for (let i = 0; i < 4; i++) await tap(d, e, KEY.B, 8, 30); // A game's own menu closes on a longer B
      t.check(`${name} opened the bag and closed it: back in the overworld, free`, (want >= 0 || !START_CURSOR) && (await inOverworld(e)), `bag action at ${want} of ${n}`);
      await one(`after ${name}'s bag screen: still one partner object on each side`);
    }

    // 2) doors: B goes into their house and A follows, then both leave (the partner object is made again each time)
    const enter = async (e) => {
      const p = await pos(e);
      const dx = PLACE.door[0];
      if (p.x !== dx) await d.walk(e, p.x < dx ? 'RIGHT' : 'LEFT', Math.abs(p.x - dx));
      await e.keys(KEY.UP);
      await d.until(async () => inHouse(await pos(e)), { max: 300 });
      await e.keys(0);
      await watch(120);
    };
    const leave = async (e) => {
      let g = 0;
      while (inHouse(await pos(e)) && g++ < 10) await d.walk(e, 'DOWN', 1);
      await watch(120);
    };
    for (let round = 1; round <= 2; round++) {
      await enter(d.B);
      await one(`round ${round}: B inside, A outside: A has no partner object, B none`, { A: 0, B: 0 });
      await enter(d.A);
      t.note(`round ${round}: A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);
      await one(`round ${round}: both inside the house: one partner object on each side`);
      // the bag screen inside the house too (mother and everything around)
      await tap(d, d.A, KEY.START, 4, 30);
      const n = START_CURSOR ? await d.A.r8(START_COUNT) : 0;
      const want = START_CURSOR ? [...(await d.A.rr(START_ACTIONS, 9))].slice(0, n).indexOf(MENU_ACTION_BAG) : -1;
      for (let i = 0; i < 9 && want >= 0 && (await d.A.r8(START_CURSOR)) !== want; i++) await tap(d, d.A, KEY.DOWN, 4, 10);
      await tap(d, d.A, KEY.A, 4, 10);
      await watch(120);
      await tap(d, d.A, KEY.B, 4, 10);
      await watch(120);
      await tap(d, d.A, KEY.B, 4, 10);
      await watch(60);
      if (!START_CURSOR) { for (let i = 0; i < 4; i++) await tap(d, d.A, KEY.B, 8, 30); await watch(240); }
      await one(`round ${round}: after the bag screen inside the house: one partner object on each side`);
      await leave(d.B);
      await leave(d.A);
      t.note(`round ${round}: A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);
      await one(`round ${round}: both outside again: one partner object on each side`);
    }

    // 3) the game keeps the object while the stub is lost for a frame (callback1 reset by a battle, a loaded save...): the client
    // must take that object again, not make a second one nor leave the first frozen
    for (const [name, e, other] of [['B', d.B, d.A], ['A', d.A, d.B]]) {
      await e.w32(A.gMain, A.CB1_Overworld | 1);
      await watch(40);
      const fails = Number(await e.lua('return tostring(coop.client.spawn_failures)'));
      const tracked = await e.lua('return tostring(coop.client.obj_id)');
      await one(`${name}'s callback1 reset: still one partner object on each side`);
      const po0 = await partnerObj(e);
      await d.walk(other, 'LEFT', 1);
      await watch(40);
      const [pOther, po1] = [await pos(other), await partnerObj(e)];
      t.check(`${name}'s callback1 reset: the object is tracked and follows the partner (no failed spawns)`,
        tracked !== 'nil' && fails === 0 && po1 && po1.x === pOther.x && po1.y === pOther.y,
        `slot ${tracked}, failed spawns ${fails}, partner ${posStr(pOther)}, object ${po(po1)} (before ${po(po0)})`);
      await d.walk(other, 'RIGHT', 1);
    }

    // 3b) the partner changes character (the host picks theirs after the intro): the object is made again, one at a time
    for (const g of [1, 0, 1]) {
      const sb2 = await d.A.r32(A.gSaveBlock2Ptr);
      await d.A.w8(sb2 + 8, g);
      await watch(60);
      await one(`A's character set to ${g}: one partner object on each side`);
    }

    // 4) a dropped connection and the way back: the partner leaves and comes back, one object each time
    await d.B.lua('coop.client:disconnect("bench: dropped")');
    await watch(60);
    t.check('while B is disconnected A has no partner object', (await partnerCount(d.A)) === 0, await counts());
    await d.until(async () => (await d.A.lua('return tostring(coop.client.partner_present)')) === 'true' &&
      (await d.B.lua('return tostring(coop.client.partner_present)')) === 'true', { max: 900 });
    await watch(120);
    await one('after the reconnect: one partner object on each side');
  } finally { await d.close(); }
}
