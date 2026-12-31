// SPDX-License-Identifier: GPL-3.0-or-later

// frlg-starters-pick: FireRed's starters in Oak's lab, the exclusive pick in the field. Oak's three balls are each
// player's own scripts (kind 3), so both choose at the same time, each in their own game; the ball's yes/no ("So, you want the
// <starter>?") is the claim: the first to confirm a ball has it, the partner's YES on it is refused with the native "no" sound
// (the stub's PICK_REFUSE) and they pick from the two left. After the pick both wait for each other where the rival walks to his
// ball (the park); the first one there sees "Waiting for <partner>'s choice..." The rival counters each player's own starter.
// Four runs: (1) the same ball on the same frame (the first yes/no opened keeps it); (2) partner-avatar-follows first: both on Charmander's yes/no, the host's YES
// first, the guest's later is refused; (3) story-flags-shared first: the same on Bulbasaur, the guest first; (4) both at once on two balls.
// Pass = both get control back within a bound, both get their outcome (distinct starters, VAR_STARTER_MON their own), no
// endless wait, the lab's flags and var equal in both games.
// Invented memory setup (it does not exist in the game): the new game's two players, VAR_MAP_SCENE_PALLET_TOWN_PROFESSOR_OAKS_LAB
// 1 and Oak shown in his lab (what Pallet's Oak scene leaves), warped through the house door to the lab's door.
// Only on a game with PLACE.lab (FireRed); Emerald's starters are starters-in-parallel. (the frlg-* scenarios: FireRed's story, numbered apart
// from the scenarios the Emerald branches add.)
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, inOverworld, warpVia, flag, setVar, varGet, partyMon, partnerObj, po } from '../lib/game.mjs';
import { PLACE, K, REC, sym } from '../lib/addr.mjs';
import { msgAny } from '../lib/msg.mjs';

export const title = 'FireRed lab: both pick at once in the field, the first to confirm a ball has it, both wait for each other before the rival';

export const LAB = PLACE.lab;
const BOUND = 2400; // frames a whole pick may take (both played, the park released): 40 s; beyond it the wait is endless

// the addresses of this emulator's game: its own where it runs another language (Duo.start romB)
const at = (e) => e.syms?.A ?? A;
export async function clearFlag(e, id) {
  const p = await e.r32(at(e).gSaveBlock1Ptr);
  const a = p + K.SB1_FLAGS + (id >> 3);
  await e.w8(a, (await e.r8(a)) & ~(1 << (id & 7)));
}
export const free = async (e) => (await inOverworld(e)) && (await e.r8(at(e).sGlobalScriptContextStatus)) === 2 && (await e.r8(at(e).sLockFieldControls)) === 0;
const lua = (e, x) => e.lua(`return tostring(${x})`);
// the ball whose yes/no is open in this game ("nil" = none), and the stub's refusal byte
export const confirming = (e) => lua(e, '(coop.client:_field_confirm())');
export const refusal = (e) => lua(e, 'coop.client.box:u8("PICK_REFUSE")').then(Number);
// any script yes/no open (the nickname's, after the pick)
const YESNO = sym('Task_HandleYesNoInput'); // FireRed's Task_YesNoMenu_HandleInput (pinned)
export async function yesno(e) {
  const b = await e.rr(at(e).gTasks, 16 * 0x28), task = e.syms ? e.syms.sym('Task_HandleYesNoInput') : YESNO;
  for (let i = 0; i < 16; i++) if ((b.readUInt32LE(i * 0x28) & ~1) === (task & ~1) && b[i * 0x28 + 4]) return true;
  return false;
}
const labVar = (e) => varGet(e, LAB.scene);

// Both new games in the lab, connected; the "choose one" scene played in both (A to every box) until both are free by the balls
export async function atTheLab(t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  await d.connect();
  await enterLab(t, d);
  return d;
}
export async function enterLab(t, d) {
  for (const e of [d.A, d.B]) {
    await setVar(e, LAB.scene, 1);
    await clearFlag(e, LAB.oak);
  }
  await warpVia(d.B, LAB.group, LAB.map, LAB.entry[0], LAB.entry[1], { adv: (n) => d.step(n) });
  await warpVia(d.A, LAB.group, LAB.map, LAB.entry[0], LAB.entry[1], { adv: (n) => d.step(n) });
  let used = -1;
  for (let i = 0; i < 160; i++) {
    if ((await free(d.A)) && (await free(d.B)) && (await labVar(d.A)) === 2 && (await labVar(d.B)) === 2) { used = i; break; }
    await both(d, KEY.A, 14);
  }
  t.check('the lab\'s "choose one" scene plays in both games; both are free by the balls with the choice open (var 2)', used >= 0,
    `${used} presses; A ${posStr(await pos(d.A))} var ${await labVar(d.A)}, B ${posStr(await pos(d.B))} var ${await labVar(d.B)}`);
}

// Both press the same key on the same frame
export async function both(d, key, wait = 30) {
  await d.A.keys(key); await d.B.keys(key); await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(wait);
}
// `e` steps to (x, y) of this map, rows first, one tile at a time (a press toward a new direction may only turn: tried again)
export async function stepTo(e, x, y, max = 30) {
  for (let i = 0; i < max; i++) {
    const p = await pos(e);
    if (p.x === x && p.y === y) return p;
    const dir = p.y < y ? 'DOWN' : p.y > y ? 'UP' : p.x < x ? 'RIGHT' : 'LEFT';
    await e.keys(KEY[dir]); await e.frames(17); await e.keys(0); await e.frames(3);
  }
  return pos(e);
}
// `e` steps through the way points; throws where it stops
export async function route(e, pts) {
  for (const [x, y] of pts) {
    const p = await stepTo(e, x, y);
    if (p.x !== x || p.y !== y) throw new Error(`does not reach (${x},${y}): ${posStr(p)}; partner ghost ${po(await partnerObj(e))}`);
  }
}
// `e` walks to ball i and faces it. The balls stand on a table: below it (`side` "below", from the lab's middle by row 6, so a
// partner's ghost by another ball is not in the way) the player faces up; above it ("above", round the table's left end) down.
// Two players at one ball stand on both sides: the partner's ghost takes the tile the other would use.
export async function toBall(d, e, i, side = 'below') {
  const [x, y] = LAB.balls[i];
  const p = await pos(e);
  if (side === 'below') await route(e, p.y <= y ? [[p.x, y], [p.x, y + 1], [x, y + 1], [x, y]] : [[x, p.y], [x, y]]);
  else await route(e, p.y >= y - 1 ? [[LAB.around[0], p.y], [LAB.around[0], y - 2], [x, y - 2]] : [[x, y - 2]]);
  // stepTo holds a direction 17 frames, which can start one more step: the last one ends first (a turn mid-step is ignored);
  // the ball's tile blocks, so the press only turns
  await d.step(24);
  await e.press(side === 'below' ? KEY.UP : KEY.DOWN, 6, 10);
  await d.step(6);
}
// a game's script state, for a failure's detail
export async function st(e) {
  const h = (v) => '0x' + (v >>> 0).toString(16);
  return `free ${await free(e)} status ${await e.r8(at(e).sGlobalScriptContextStatus)} lock ${await e.r8(at(e).sLockFieldControls)} ` +
    `cb2 ${h(await e.r32(at(e).gMain + 4))} ptr ${h(await e.r32(at(e).sGlobalScriptContext + 8))} yes/no ${await yesno(e)}`;
}
// Waits until each [game, ball] has that ball's yes/no open. Oak's question has a page break (\p) before it, which waits for A:
// a game whose yes/no is not open yet gets one A after 300 quiet frames (never while a yes/no is open: that A would be YES).
// Returns the frames used or -1.
export async function awaitConfirm(d, pairs) {
  let used = 0;
  for (let round = 0; round < 8; round++) {
    const n = await d.until(async () => {
      for (const [e, w] of pairs) if ((await confirming(e)) !== String(w)) return false;
      return true;
    }, { max: 300 });
    if (n >= 0) return used + n;
    used += 300;
    const press = [];
    for (const [e, w] of pairs) if ((await confirming(e)) !== String(w) && !(await yesno(e))) press.push(e);
    for (const e of press) await e.keys(KEY.A);
    await d.step(4);
    for (const e of press) await e.keys(0);
    await d.step(10);
    used += 14;
  }
  return -1;
}
// `e` talks to the ball in front and waits for its yes/no
export async function openBall(d, e, i) {
  await e.press(KEY.A, 4, 4);
  const n = await awaitConfirm(d, [[e, i]]);
  if (n < 0) throw new Error(`ball ${i}'s yes/no does not open in ${e.name}: ${await confirming(e)}; ${posStr(await pos(e))} ${await st(e)}`);
  await d.step(30); // the claim is granted (or not) by the host: a round trip
}
// NO in `e`'s yes/no, then A to Oak's "think it over" until free
export async function sayNo(d, e) {
  await e.press(KEY.B, 4, 10);
  for (let i = 0; i < 20 && !(await free(e)); i++) { await e.press(KEY.A, 4, 4); await d.step(14); }
}

// Plays both games past the pick with A (B on the nickname's yes/no) until both are free with the lab's var at `picked`.
// Returns the frames used, or -1 past BOUND.
export async function finishPicks(d, sample = null) {
  for (let used = 0; used < BOUND; used += 18) {
    const done = [];
    for (const e of [d.A, d.B]) done.push((await free(e)) && (await labVar(e)) === LAB.picked);
    if (done[0] && done[1]) return used;
    const keys = [];
    for (const [k, e] of [d.A, d.B].entries()) {
      keys.push(done[k] ? 0 : (await yesno(e)) && (await confirming(e)) === 'nil' ? KEY.B : KEY.A);
    }
    await d.A.keys(keys[0]); await d.B.keys(keys[1]); await d.step(4); await d.A.keys(0); await d.B.keys(0);
    // a step of the rival takes 16 frames: sampled every 5, a tile he stands on is always seen
    if (sample) for (let k = 0; k < 3; k++) { await d.step(5); await sample(); } else await d.step(14);
  }
  return -1;
}

// What both games ended with: their starters (distinct, the expected ones), VAR_STARTER_MON (each their own), the park and the
// lab's flags and var equal
export async function outcome(t, d, from, [ia, ib], label, sample = null) {
  const used = await finishPicks(d, sample);
  const logs = (e, k) => e.logs.slice(from[k]).filter((l) => msgAny(['note.wait_partner', 'note.wait_accept'], ['field pick']).test(l)).join(' | ');
  t.check(`${label}: both get control back within ${BOUND / 60} s with the choice closed (var ${LAB.picked})`, used >= 0,
    `${used} frames; A ${posStr(await pos(d.A))} var ${await labVar(d.A)} ${await st(d.A)}; B ${posStr(await pos(d.B))} var ${await labVar(d.B)} ${await st(d.B)}`);
  const sa = (await partyMon(d.A, 0)).species, sb = (await partyMon(d.B, 0)).species;
  const va = await varGet(d.A, LAB.starterVar), vb = await varGet(d.B, LAB.starterVar);
  t.check(`${label}: A has ${LAB.names[ia]}, B ${LAB.names[ib]}, each VAR_STARTER_MON their own (${ia}, ${ib}: the rival counters each)`,
    sa === LAB.species[ia] && sb === LAB.species[ib] && va === ia && vb === ib, `A ${sa} var ${va}; B ${sb} var ${vb}`);
  const went = d.A.hasLog(/field pick: both picked/, from[0]) && d.B.hasLog(/field pick: both picked/, from[1]);
  const parked = d.A.hasLog(/field pick: parked/, from[0]) || d.B.hasLog(/field pick: parked/, from[1]);
  t.check(`${label}: the first one past the pick waits at the rival's walk; both go on together (the park)`, went && parked,
    `A ${logs(d.A, 0)}; B ${logs(d.B, 1)}`);
  await d.step(120); // the flags travel every 20 frames
  const lab = async (e) => {
    const b = [];
    for (let id = 0x28; id <= 0x2D; id++) b.push(await flag(e, id));
    return `${b.join('')} var ${await labVar(e)} got ${await flag(e, 0x291)}`;
  };
  const fa = await lab(d.A), fb = await lab(d.B);
  t.check(`${label}: the lab's flags (balls, Oak, rival) and var are equal in both games`, fa === fb, `A ${fa}; B ${fb}`);
}

const marks = (d) => [d.A.logs.length, d.B.logs.length];

// The shared starter. The host picks first, the guest waits in the native box, the rival
// takes the third ball in both games; VAR_COOP_RIVAL (R+1) carries the line and the rival's 30 compares are rewritten in memory
export const isThird = (e) => lua(e, 'require("data.symbols").picks[1].rival').then((v) => v === 'third');
export async function thirdChecks(t, d, ia, ib, label) {
  const want = 3 - ia - ib, line = ((want + 1) % 3) + 1; // R+1 for the rival's ball
  const ra = await varGet(d.A, K.VAR_COOP_RIVAL - 0x4000), rb = await varGet(d.B, K.VAR_COOP_RIVAL - 0x4000);
  t.check(`${label}: the rival takes the third ball (${LAB.names[want]}) in both games: VAR_COOP_RIVAL ${line} in both`, ra === line && rb === line, `A ${ra}; B ${rb}`);
  const pa = await lua(d.A, 'coop.client.rival:patched()'), pb = await lua(d.B, 'coop.client.rival:patched()');
  t.check(`${label}: the rival's 30 compares are rewritten in both games`, pa === '30' && pb === '30', `A ${pa}; B ${pb}`);
  const ha = await flag(d.A, 0x28 + want), hb = await flag(d.B, 0x28 + want);
  // FireRed's hide flags 0x28+; Radical Red hides the balls with flags of its own (CFRU's), so there the two games are only compared
  if (REC.id === 'rr41') t.check(`${label}: the third ball is in the same state in both games (Radical Red's hide flags are not FireRed's)`, ha === hb, `A ${ha}; B ${hb}`);
  else t.check(`${label}: the third ball is gone in both games (the rival took it)`, ha === 1 && hb === 1, `A ${ha}; B ${hb}`);
}
// The host plays on with A (B on the nickname's yes/no) until the guest knows its starter (the host's `sc`); returns the rounds used or -1
export async function hostGives(d) {
  for (let i = 0; i < 80; i++) {
    if ((await lua(d.B, 'coop.client.peer_sc and coop.client.peer_sc.p')) !== 'nil') return i;
    await d.A.keys((await yesno(d.A)) ? KEY.B : KEY.A); await d.step(4); await d.A.keys(0); await d.step(20);
  }
  return -1;
}
// The rival (local id 8) and the player in a game's object table: current and previous tiles (map tile + MAP_OFFSET), his facing
const RIVAL_LID = 8;
export async function rivalObjs(e) {
  const p = await pos(e);
  const b = await e.rr(at(e).gObjectEvents, 16 * 0x24);
  const tiles = (o) => ({ x: o.readInt16LE(0x10), y: o.readInt16LE(0x12), px: o.readInt16LE(0x14), py: o.readInt16LE(0x16), face: o[0x18] & 15 });
  const me = tiles(b.subarray((await e.r8(at(e).gPlayerAvatar + 5)) * 0x24));
  for (let i = 0; i < 16; i++) {
    const o = b.subarray(i * 0x24, (i + 1) * 0x24);
    if ((o[0] & 1) && o[8] === RIVAL_LID && o[9] === p.map && o[10] === p.group) return { me, rv: tiles(o) };
  }
  return { me, rv: null };
}
// The rival's walk to his ball when the guest has Bulbasaur and he takes Squirtle: in the vanilla list (down, 4 x right along row 5) he
// walks through the tile below Bulbasaur's ball, where the player stands (script movements ignore collisions); the own list goes round by row 6.
// He ends where the vanilla list ends: the tile below Squirtle's ball (9,5), facing up (facing 2).
const RIVAL_END = { x: 9 + 7, y: 5 + 7, face: 2 };
async function walkAroundCase(t, states) {
  const d = await atTheLab(t, states);
  try {
    const from = marks(d);
    const seen = { A: [], B: [] };
    const sample = async () => {
      for (const [k, e] of [['A', d.A], ['B', d.B]]) { const o = await rivalObjs(e); if (o.rv) seen[k].push(o); }
    };
    await toBall(d, d.A, 2); await toBall(d, d.B, 0);
    await openBall(d, d.A, 2);
    await d.A.press(KEY.A, 4, 10); await d.step(60);
    await hostGives(d);
    await openBall(d, d.B, 0);
    await d.B.press(KEY.A, 4, 10);
    await outcome(t, d, from, [2, 0], '(4)', sample);
    await thirdChecks(t, d, 2, 0, '(4)');
    await d.step(60); await sample();
    const on = (o, x, y) => (o.rv.x === x && o.rv.y === y) || (o.rv.px === x && o.rv.py === y);
    const hit = seen.B.filter((o) => on(o, o.me.x, o.me.y));
    const moved = new Set(seen.B.map((o) => `${o.rv.x},${o.rv.y}`));
    t.check('(4) Bulbasaur / Squirtle: the rival\'s walk is seen in the guest\'s game (he moves over several tiles)', moved.size >= 5,
      `${seen.B.length} samples, tiles ${[...moved].join(' ')}`);
    t.check('(4) Bulbasaur / Squirtle: the rival never stands on the guest\'s tile during his walk (he walks round by row 6)', hit.length === 0,
      `${hit.length} samples on the player's tile ${hit[0] ? `(${hit[0].me.x - 7},${hit[0].me.y - 7})` : ''}; tiles ${[...moved].join(' ')}`);
    const last = seen.B[seen.B.length - 1].rv, lastA = seen.A[seen.A.length - 1].rv;
    if (REC.id === 'rr41') { // Radical Red's rival has its own walks: only that both games end the walk in the same place and facing
      t.note(`(4) the rival's walk ends: guest (${last.x - 7},${last.y - 7}) facing ${last.face}; host (${lastA.x - 7},${lastA.y - 7}) facing ${lastA.face} (not compared: lib/rivalline.lua's walk-around is FireRed's list)`);
    } else {
      t.check('(4) Bulbasaur / Squirtle: the rival ends on the tile below Squirtle\'s ball, facing up, as in vanilla (guest)',
        last.x === RIVAL_END.x && last.y === RIVAL_END.y && last.face === RIVAL_END.face, `tile (${last.x - 7},${last.y - 7}) facing ${last.face}`);
      t.check('(4) the host\'s game (Charmander) keeps the vanilla walk and ends on the same tile and facing',
        lastA.x === RIVAL_END.x && lastA.y === RIVAL_END.y && lastA.face === RIVAL_END.face, `tile (${lastA.x - 7},${lastA.y - 7}) facing ${lastA.face}`);
    }
  } finally { await d.close(); }
}
async function thirdCases(t, states) {
  // ---- (1) story-flags-shared waits: the guest's talk to a ball opens no yes/no; the log says it waits for the host; the guest is free again
  let d = await atTheLab(t, states);
  try {
    const from = marks(d);
    await toBall(d, d.B, 0, 'above');
    await d.B.press(KEY.A, 4, 4);
    await d.step(90);
    for (let i = 0; i < 20 && !(await free(d.B)); i++) { await d.B.press(KEY.A, 4, 4); await d.step(14); }
    const c = await confirming(d.B), w = d.B.hasLog(/field pick: waiting for the host/, from[1]), f = await free(d.B);
    t.check('(1) story-flags-shared waits: the guest\'s first talk to a ball opens no yes/no, the log says it waits for the host, and the guest is free again',
      c === 'nil' && w && f, `yes/no ${c}; waiting log ${w}; free ${f}; ${await st(d.B)}`);
  } finally { await d.close(); }

  // ---- (2) partner-avatar-follows first (Charmander); then story-flags-shared's talk to Charmander is refused or the ball is gone; story-flags-shared takes Bulbasaur; the rival, Squirtle
  d = await atTheLab(t, states);
  try {
    const from = marks(d);
    await toBall(d, d.A, 2); await toBall(d, d.B, 2, 'above');
    await openBall(d, d.A, 2);
    await d.A.press(KEY.A, 4, 10); await d.step(60);
    const gave = await hostGives(d);
    t.check('(2) the host\'s starter reaches the guest while the host\'s give script still runs (its `sc`)', gave >= 0, `${gave} rounds`);
    await d.B.press(KEY.A, 4, 4); await d.step(60);
    const cb = await confirming(d.B), rb = await refusal(d.B);
    t.check('(2) partner-avatar-follows first: the host takes Charmander; the guest\'s talk to it is refused or has nothing to take',
      (cb === '2' && rb === 2) || cb === 'nil', `B yes/no ${cb} refuse ${rb}`);
    if (cb !== 'nil') await sayNo(d, d.B);
    else for (let i = 0; i < 20 && !(await free(d.B)); i++) { await d.B.press(KEY.A, 4, 4); await d.step(14); }
    await toBall(d, d.B, 0, 'above'); await openBall(d, d.B, 0);
    await d.B.press(KEY.A, 4, 10);
    await outcome(t, d, from, [2, 0], '(2)');
    await thirdChecks(t, d, 2, 0, '(2)');
  } finally { await d.close(); }

  // ---- (3) the host takes Bulbasaur, the guest Squirtle; the rival, Charmander (the other line)
  d = await atTheLab(t, states);
  try {
    const from = marks(d);
    await toBall(d, d.A, 0); await toBall(d, d.B, 1, 'above');
    await openBall(d, d.A, 0);
    await d.A.press(KEY.A, 4, 10); await d.step(60);
    await hostGives(d);
    await openBall(d, d.B, 1);
    await d.B.press(KEY.A, 4, 10);
    await outcome(t, d, from, [0, 1], '(3)');
    await thirdChecks(t, d, 0, 1, '(3)');
  } finally { await d.close(); }

  // ---- (4) the host takes Charmander, the guest Bulbasaur, both standing below their balls; the rival, Squirtle: the walk round the guest
  await walkAroundCase(t, states);
}

export default async function (t, states) {
  if (!LAB) { t.note('not on this game: no PLACE.lab (Emerald\'s starters are starters-in-parallel)'); return; }
  const probe = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  let third = false;
  try { third = await isThird(probe.A); } finally { await probe.close(); }
  // COOP_FRLG_STARTERS_PICK_RULE=third|own forces a branch (the guards of the new rule against a build without it, and the old ones against the new)
  if (process.env.COOP_FRLG_STARTERS_PICK_RULE) third = process.env.COOP_FRLG_STARTERS_PICK_RULE === 'third';
  if (third) { t.note('rival = third: the host picks first, the guest waits, the rival takes the third ball'); await thirdCases(t, states); return; }
  t.note('invented setup: both new games with the lab\'s var 1 and Oak shown, warped to the lab\'s door; the scene plays itself');

  // ---- (1) the same ball (Squirtle), both yes/no opened together and YES on the same frame: the one whose yes/no reserved it
  // first keeps it (the claim is made when the yes/no opens, as Emerald's confirm screen), the other is refused and takes Bulbasaur
  let d = await atTheLab(t, states);
  try {
    const from = marks(d);
    await toBall(d, d.A, 1); await toBall(d, d.B, 1, 'above');
    await both(d, KEY.A, 4);
    const open1 = await awaitConfirm(d, [[d.A, 1], [d.B, 1]]);
    t.check('(1) both open the yes/no of Squirtle', open1 >= 0, `${open1} frames; A ${await confirming(d.A)} ${await st(d.A)}; B ${await confirming(d.B)} ${await st(d.B)}`);
    await d.step(30);
    await both(d, KEY.A, 40); // YES in both on the same frame
    const ca = await confirming(d.A), cb = await confirming(d.B), ra = await refusal(d.A), rb = await refusal(d.B);
    const aWon = ca === 'nil', loser = aWon ? d.B : d.A;
    t.check('(1) same ball on the same frame: one keeps Squirtle, the other\'s YES is refused (its yes/no stays open)',
      (ca === 'nil') !== (cb === 'nil') && (aWon ? cb === '1' && rb === 2 : ca === '1' && ra === 2),
      `A yes/no ${ca} refuse ${ra}; B yes/no ${cb} refuse ${rb}; the reservation: ${aWon ? 'host' : 'guest'}`);
    await sayNo(d, loser);
    await toBall(d, loser, 0, loser === d.B ? 'above' : 'below'); await openBall(d, loser, 0);
    await loser.press(KEY.A, 4, 10);
    await outcome(t, d, from, aWon ? [1, 0] : [0, 1], '(1)');
  } finally { await d.close(); }

  // ---- (2) partner-avatar-follows first: both on Charmander's yes/no; the host's YES first, the guest's 40 frames later is refused
  d = await atTheLab(t, states);
  try {
    const from = marks(d);
    await toBall(d, d.A, 2); await toBall(d, d.B, 2, 'above');
    await openBall(d, d.A, 2); await openBall(d, d.B, 2);
    await d.A.press(KEY.A, 4, 10); await d.step(40);
    await d.B.press(KEY.A, 4, 10); await d.step(20);
    const cb = await confirming(d.B), rb = await refusal(d.B);
    t.check('(2) partner-avatar-follows first: the host takes Charmander, the guest\'s later YES on it is refused', cb === '2' && rb === 2,
      `B yes/no ${cb} refuse ${rb}`);
    await sayNo(d, d.B);
    await toBall(d, d.B, 1, 'above'); await openBall(d, d.B, 1);
    await d.B.press(KEY.A, 4, 10);
    await outcome(t, d, from, [2, 1], '(2)');
  } finally { await d.close(); }

  // ---- (3) story-flags-shared first: both on Bulbasaur's yes/no, the guest's opened first; the guest's YES first, the host's later is refused
  d = await atTheLab(t, states);
  try {
    const from = marks(d);
    await toBall(d, d.A, 0, 'above'); await toBall(d, d.B, 0);
    await openBall(d, d.B, 0); await openBall(d, d.A, 0);
    await d.B.press(KEY.A, 4, 10); await d.step(40);
    await d.A.press(KEY.A, 4, 10); await d.step(20);
    const ca = await confirming(d.A), ra = await refusal(d.A);
    t.check('(3) story-flags-shared first: the guest takes Bulbasaur, the host\'s later YES on it is refused', ca === '0' && ra === 2,
      `A yes/no ${ca} refuse ${ra}`);
    await sayNo(d, d.A);
    await toBall(d, d.A, 2, 'above'); await openBall(d, d.A, 2);
    await d.A.press(KEY.A, 4, 10);
    await outcome(t, d, from, [2, 0], '(3)');
  } finally { await d.close(); }

  // ---- (4) both at once on two balls: Bulbasaur and Charmander confirmed on the same frame, both granted
  d = await atTheLab(t, states);
  try {
    const from = marks(d);
    await toBall(d, d.A, 0); await toBall(d, d.B, 2);
    await both(d, KEY.A, 4);
    const open4 = await awaitConfirm(d, [[d.A, 0], [d.B, 2]]);
    t.check('(4) both open the yes/no of their ball', open4 >= 0, `${open4} frames`);
    await d.step(30);
    await both(d, KEY.A, 40);
    const ca = await confirming(d.A), cb = await confirming(d.B);
    t.check('(4) both at once on two balls: both YES go through', ca === 'nil' && cb === 'nil', `A yes/no ${ca}; B yes/no ${cb}`);
    await outcome(t, d, from, [0, 2], '(4)');
  } finally { await d.close(); }
}
