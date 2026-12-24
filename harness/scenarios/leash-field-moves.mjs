// SPDX-License-Identifier: GPL-3.0-or-later

// leash-field-moves: the leash with Surf, a map change without a door, "Go to my partner", Dive and an elevator, for the one who
// moves and for the one who stays.
// (1) Surf: both on open water; A surfs away and is held at N tiles; B, who stayed, can still come closer.
// (2) A leaves the water for the home town with no door (Fly, as the bench can): B comes off the water too, on foot and free.
// (3) B on land goes to its partner who is surfing: B arrives surfing and can move.
// (4) Dive (Emerald; FireRed has no Dive): A dives, B is taken down; underwater the leash still holds; A surfaces, B comes up.
// (5) An elevator (the department store; FireRed also Silph Co. and the Rocket Hideout): A walks in and B is taken in. (6) The floor, picked by the host or the guest, and either
// of them walking out first: both come out there. (7) The leash off: both in the car, one picks, the other leaves to that floor.
// Invented memory setup (it does not exist in the game): the warps that put the players in place, a Pokémon with Dive and the badge.
// Single sections: COOP_FIELD=1,2,3,4 (5, 6 and 7 are one ride and run together).
import { KEY } from '../lib/emu.mjs';
import { Duo } from '../lib/duo.mjs';
import { pos, posStr, givePokemon, setFlag, inOverworld } from '../lib/game.mjs';
import { A, PLACE, REC, SPECIES } from '../lib/addr.mjs';
import { install, leashOn, travel, freeNow } from './leash-radius-stop.mjs';
import { together, trail, N } from './leash-doors.mjs';
import { benchWarp } from './leash-map-change-no-warp.mjs';

export const title = 'L2: the leash with Surf, a move without a door, go to partner, Dive and an elevator';
export function skip() {
  return /^(bp(e|r|g)|rr)/.test(REC.id) ? undefined : 'the water and lift places are Emerald\'s and FireRed/LeafGreen\'s';
}

const EMERALD = () => REC.id.startsWith('bpe');
const NONE = 0xee; // VAR_RESULT before the lift's script writes it
const SURF = 0x08, UNDER = 0x10, DIVE = 291, BADGE7 = 0x86d;
// pret map data: open water (12 x 3 tiles), deep water with the underwater map below (Emerald), a department store's elevator
const PLACES = () => EMERALD()
  ? { water: { group: 0, map: 39, x: 19, y: 2 }, deep: { group: 0, map: 39, x: 62, y: 53, under: 50 } }
  : { water: { group: 3, map: 39, x: 7, y: 46 } };

// The lifts. floors: the floor maps from the bottom to the top (the lift's list goes the other way, so UP is one floor higher);
// a, b: the tiles below the first floor's door; panel, face: where the floor is asked for; mat: the tile above the car's exit;
// flag: what the story asks for first.
const consecutive = (group, first, n) => Array.from({ length: n }, (_, k) => ({ group, map: first + k }));
const ROCKET_LIFT_KEY = 0x2a5;
const LIFTS = () => EMERALD()
  ? [{ name: 'the department store', floors: consecutive(13, 16, 5), a: [2, 2], b: [3, 2], car: { group: 13, map: 22 }, panel: [1, 5], face: 'LEFT', mat: [1, 4] }]
  : [{ name: 'the department store', floors: consecutive(10, 0, 5), a: [6, 2], b: [7, 2], car: { group: 10, map: 6 }, panel: [0, 3], face: 'UP', mat: [2, 4] },
    { name: 'Silph Co.', floors: consecutive(1, 47, 11), a: [22, 4], b: [23, 4], car: { group: 1, map: 58 }, panel: [0, 3], face: 'UP', mat: [2, 4] },
    { name: 'the Rocket Hideout', floors: [45, 43, 42].map((map) => ({ group: 1, map })), a: [20, 24], b: [21, 24], car: { group: 1, map: 46 }, panel: [0, 3], face: 'UP', mat: [2, 4], flag: ROCKET_LIFT_KEY }];

const avatar = async (e) => e.r8(A.gPlayerAvatar);
const surfing = async (e) => ((await avatar(e)) & SURF) !== 0;
const under = async (e) => ((await avatar(e)) & UNDER) !== 0;
const free = async (e) => (await inOverworld(e)) && (await freeNow(e));
const onMap = async (e, p) => { const q = await pos(e); return q?.group === p.group && q?.map === p.map; };
const where = async (d) => `A ${posStr(await pos(d.A))} av ${await avatar(d.A)}, B ${posStr(await pos(d.B))} av ${await avatar(d.B)}`;

// e put at p with the leash off (a bench warp): the game itself decides whether it arrives surfing
async function put(d, e, p, x, y) {
  await benchWarp(e, p.group, p.map, x, y);
  const f = await d.until(async () => (await onMap(e, p)) && (await free(e)), { max: 900 });
  await d.step(60);
  return f >= 0;
}
async function step1(d, e, key) {
  const p = await pos(e);
  await e.keys(KEY[key]); await d.step(24); await e.keys(0); await d.step(24);
  const q = await pos(e);
  return q.x !== p.x || q.y !== p.y;
}
async function hold(d, e, key, frames = 300) { await e.keys(KEY[key]); await d.step(frames); await e.keys(0); await d.step(30); }
async function start(states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  await d.connect();
  await install(d.A, d.B);
  await d.step(60);
  return d;
}

async function water(t, states, want) {
  const d = await start(states), W = PLACES().water;
  try {
    const home = await pos(d.A);
    const ok = (await put(d, d.B, W, W.x, W.y)) && (await put(d, d.A, W, W.x + 1, W.y));
    t.check('both arrive surfing on open water', ok && (await surfing(d.A)) && (await surfing(d.B)), await where(d));
    await leashOn(d, N);
    if (want(1)) {
      const b0 = await pos(d.B), la = d.A.logs.length;
      await hold(d, d.A, 'RIGHT');
      const [pa, pb] = [await pos(d.A), await pos(d.B)];
      t.check(`(1) surfing away, A is held at ${N} tiles; B stays where it was`, pa.x - pb.x === N && pb.x === b0.x && (await surfing(d.A)), `${await where(d)}; A: ${trail(d.A, la)}`);
      const moved = await step1(d, d.B, 'RIGHT');
      t.check('(1) the one who stayed can surf toward the partner', moved, await where(d));
    }
    if (want(2)) {
      const lb = d.B.logs.length, [hx, hy] = PLACE.door;
      await benchWarp(d.A, home.group, home.map, hx, hy);
      await d.until(() => onMap(d.A, home), { max: 900 });
      const f = await together(d);
      await d.step(60);
      t.check('(2) A left the water for the home town with no door: B is taken there, on foot, both free', f >= 0 && !(await surfing(d.A)) && !(await surfing(d.B)) && (await onMap(d.B, home)),
        `after ${f}; ${await where(d)}; B: ${trail(d.B, lb)}`);
      t.check('(2) both can walk after it', (await step1(d, d.B, 'DOWN')) && (await step1(d, d.A, 'DOWN')), await where(d));
    }
    if (want(3)) {
      await leashOn(d, 0);
      const [hx, hy] = PLACE.door;
      const okb = (await put(d, d.B, home, hx, hy)) && (await put(d, d.A, W, W.x + 2, W.y));
      t.check('(3) setup: A surfing, B on foot in the home town', okb && (await surfing(d.A)) && !(await surfing(d.B)), await where(d));
      await leashOn(d, N);
      await d.step(60);
      const lb = d.B.logs.length;
      const r = await d.B.lua('return tostring(coop.client:go_partner())');
      const f = await together(d);
      await d.step(60);
      t.check('(3) "Go to my partner" from land: B arrives on the water, surfing and free', r === 'true' && f >= 0 && (await surfing(d.B)), `${r}, after ${f}; ${await where(d)}; B: ${trail(d.B, lb)}`);
      t.check('(3) B can surf after it', (await step1(d, d.B, 'RIGHT')) || (await step1(d, d.B, 'LEFT')), await where(d));
    }
  } finally { await d.close(); }
}

async function dive(t, states) {
  const d = await start(states), W = PLACES().deep, U = { group: W.group, map: W.under };
  try {
    for (const e of d.all) await setFlag(e, BADGE7);
    await givePokemon(d.A, { species: SPECIES.MUDKIP, level: 40, exp: 60000, hp: 100, stat: 100, moves: [[DIVE, 10]] });
    await givePokemon(d.B, { species: SPECIES.TREECKO });
    const ok = (await put(d, d.B, W, W.x, W.y)) && (await put(d, d.A, W, W.x + 1, W.y));
    t.check('(4) both surf on deep water', ok && (await surfing(d.A)) && (await surfing(d.B)), await where(d));
    await leashOn(d, N);
    await d.step(60);
    let lb = d.B.logs.length;
    const down = await d.until(async () => { if (await onMap(d.A, U)) return true; await d.A.press(KEY.A, 4, 4); await d.step(10); return false; }, { max: 300 });
    let f = await together(d);
    await d.step(60);
    t.check('(4) A dives: B is taken underwater, both free', down >= 0 && f >= 0 && (await onMap(d.B, U)) && (await under(d.A)) && (await under(d.B)),
      `dive ${down}, together ${f}; ${await where(d)}; B: ${trail(d.B, lb)}`);
    const b0 = await pos(d.B);
    await hold(d, d.A, 'RIGHT');
    const pa = await pos(d.A);
    t.check(`(4) underwater the leash still holds: A at most ${N} tiles from B`, pa.x - b0.x <= N && pa.x > b0.x - 1, await where(d));
    await hold(d, d.A, 'LEFT', 100);
    lb = d.B.logs.length;
    // B asks once, then only A: a second B while the question is up would answer it with no
    let up = -1;
    for (let k = 0; k < 4 && up < 0; k++) {
      await d.A.press(KEY.B, 4, 4);
      up = await d.until(async () => { if (await onMap(d.A, W)) return true; await d.A.press(KEY.A, 4, 4); await d.step(20); return false; }, { max: 300 });
    }
    f = await together(d);
    await d.step(60);
    t.check('(4) A surfaces: B comes up too, both surfing and free', up >= 0 && f >= 0 && (await onMap(d.B, W)) && (await surfing(d.A)) && (await surfing(d.B)),
      `up ${up}, together ${f}; ${await where(d)}; B: ${trail(d.B, lb)}`);
    t.check('(4) both can surf after it', (await step1(d, d.B, 'LEFT')) || (await step1(d, d.B, 'RIGHT')), await where(d));
  } finally { await d.close(); }
}

// e talks to the lift (attendant or panel) and picks the floor one above (way UP) or below (DOWN) the current one. The list is up
// once the script has written the default floor into VAR_RESULT: an attendant greets first and waits for a press, a panel does not.
async function choose(d, L, e, other, way) {
  await travel(d, other, 3, 3);
  const at = await travel(d, e, ...L.panel);
  await e.keys(KEY[L.face]); await d.step(16); await e.keys(0); await d.step(16);
  await e.w16(A.gSpecialVar_Result, NONE);
  let open = false;
  for (let i = 0; i < 4 && !open; i++) {
    await e.press(KEY.A, 4, 4); await d.step(150);
    open = (await e.r16(A.gSpecialVar_Result)) !== NONE;
  }
  await d.step(30);
  await e.press(KEY[way], 4, 4); await d.step(20);
  await e.press(KEY.A, 4, 4); await d.step(240);
  const done = await d.until(() => free(e), { max: 900 });
  return at && open && done >= 0;
}
// e goes above the car's exit mat (a warp tile, so no walk ends on it) and holds DOWN until it is out
async function walkOut(d, L, e) {
  await travel(d, e, ...L.mat);
  await e.keys(KEY.DOWN);
  await d.until(async () => !(await onMap(e, L.car)), { max: 600 });
  await e.keys(0);
}
// e leaves the car; true once both stand on map m, free
async function leave(d, L, e, m) {
  await travel(d, e === d.A ? d.B : d.A, 3, 3); // the other is off the way out
  await walkOut(d, L, e);
  await together(d);
  await d.until(async () => (await onMap(d.A, m)) && (await onMap(d.B, m)) && (await free(d.A)) && (await free(d.B)), { max: 900 });
  await d.step(60);
  return (await onMap(d.A, m)) && (await onMap(d.B, m)) && (await free(d.A)) && (await free(d.B));
}
// e walks back into the door it came out of (where SaveBlock1's dynamicWarp put it); true once e is in the car
async function walkIn(d, L, e) {
  const [x, y] = (await e.lua(`local s = coop.client.save:sb1(); local m = coop.client.env.mem
    return m.read16(s + 0x18) .. "," .. m.read16(s + 0x1A)`)).split(',').map(Number);
  await travel(d, e, x, y + 1);
  await e.keys(KEY.UP);
  const inside = await d.until(() => onMap(e, L.car), { max: 600 });
  await e.keys(0);
  return inside >= 0;
}
// e walks in and the other is taken in by the leash
async function enter(d, L, e) {
  const inside = await walkIn(d, L, e);
  const f = await together(d);
  await d.step(60);
  return inside && f >= 0 && (await onMap(d.A, L.car)) && (await onMap(d.B, L.car));
}

async function elevator(t, states, L) {
  const d = await start(states), home = L.floors[0], last = L.floors.length - 1;
  try {
    if (L.flag) for (const e of d.all) await setFlag(e, L.flag);
    const ok = (await put(d, d.B, home, ...L.b)) && (await put(d, d.A, home, ...L.a));
    t.check(`(5) ${L.name}: both by the elevator door`, ok, await where(d));
    await leashOn(d, N);
    await d.step(30);
    let lb = d.B.logs.length;
    await d.A.keys(KEY.UP);
    const inA = await d.until(() => onMap(d.A, L.car), { max: 600 });
    await d.A.keys(0);
    const f = await together(d);
    await d.step(60);
    t.check(`(5) ${L.name}: A walks into the elevator: B is taken in`, inA >= 0 && f >= 0 && (await onMap(d.B, L.car)), `in ${inA}, together ${f}; ${await where(d)}; B: ${trail(d.B, lb)}`);
    // (6) the floor, for each role and for both ways out, up to the top of the lift and back down
    let k = 0, up = true;
    const next = () => { if (k === last) up = false; else if (k === 0) up = true; return { way: up ? 'UP' : 'DOWN', to: k + (up ? 1 : -1) }; };
    const rides = [[d.A, d.A, 'the host picks and walks out'], [d.A, d.B, 'the host picks, the guest walks out first'],
      [d.B, d.A, 'the guest picks, the host walks out first'], [d.B, d.B, 'the guest picks and walks out']];
    for (const [i, [who, out, name]] of rides.entries()) {
      const other = who === d.A ? d.B : d.A, { way, to } = next(), want = L.floors[to];
      if (i > 0) t.check(`(6) ${L.name}: both ride again`, await enter(d, L, out), await where(d));
      t.check(`(6) ${L.name}: ${name}: the floor list answers`, await choose(d, L, who, other, way), await where(d));
      lb = out.logs.length;
      const arrived = await leave(d, L, out, want);
      t.check(`(6) ${L.name}: ${name}: both come out on the chosen floor (${want.group}:${want.map})`, arrived, `${await where(d)}; ${trail(out, lb)}`);
      k = to;
    }
    // (7) the leash off: both walk in by themselves, one picks, the other leaves to that floor
    await enter(d, L, d.A);
    await leashOn(d, 0);
    const { way, to } = next(), want = L.floors[to];
    const picked = await choose(d, L, d.A, d.B, way);
    await travel(d, d.A, 3, 4);
    await walkOut(d, L, d.B);
    await d.step(120);
    t.check(`(7) ${L.name}: leash off: A picks, B leaves alone and comes out on that floor`, picked && (await onMap(d.B, want)) && (await onMap(d.A, L.car)), await where(d));
  } finally { await d.close(); }
}

export default async function (t, states) {
  const want = (n) => !process.env.COOP_FIELD || process.env.COOP_FIELD.split(',').includes(String(n));
  const rr = REC.id.startsWith('rr'); // Radical Red: the department store lift only
  if (!rr && (want(1) || want(2) || want(3))) await water(t, states, want);
  if (want(4) && EMERALD()) await dive(t, states);
  // COOP_LIFT=n runs one lift (0: the department store)
  const lifts = rr ? LIFTS().slice(0, 1) : LIFTS();
  const one = process.env.COOP_LIFT;
  if (want(5) || want(6) || want(7)) for (const [i, L] of lifts.entries()) if (one === undefined || one === String(i)) await elevator(t, states, L);
}
