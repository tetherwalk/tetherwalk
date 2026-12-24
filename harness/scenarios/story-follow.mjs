// SPDX-License-Identifier: GPL-3.0-or-later

// story-follow: together, either player's story crossing takes both games, and the scene
// starts in both only once both have loaded.
//   (1) Littleroot Town with the intro state at 3 (invented setup, as story-invitation does: VAR_LITTLEROOT_INTRO_STATE = 3 written in both
//       games), so the house door (5,8) leads to a story scene: the house's ON_FRAME on that story var, Mom's EnterHouseMovingIn.
//       B far away (14,10): A walks into the door. The door is held (A stays outside), A gets the notice and B the invitation.
//   (2) B walks back next to A (4,9) and A walks into the door again: B's game follows through the same warp, each game holds
//       its arrival once loaded, and the host starts the scene in both. Measured: frames between the two starts, and each start
//       after its game's fade-in ended. The objects (positions and facing, every frame from each game's start) are compared.
//   (3) "ask" (story_follow = "ask"): together at the same door, A is held until B accepts; then both go in.
//   (4) The reference case, Mom's first scene on a new game: both in the moving truck. A steps on the truck's trigger (a shared
//       scene), walks out (a dynamic warp to Littleroot Town, whose arrival starts StepOffTruck): B follows, the step-off scene
//       starts in both once both loaded; it ends with both warped into the house (warpsilent), where both hold again and Mom's
//       scene (EnterHouseMovingIn) starts in both. Mom's movements are compared frame by frame. A game with no truck (PLACE.opening,
//       A game: the new game opens in the bedroom) checks its own opening scene instead (opening()).
// Box presses: only A presses (the default dialogue mode "either" advances the box in both games).
import { Duo, NET_SLACK } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A as SYM, pos, posStr, goTo, setVar } from '../lib/game.mjs';
import { state } from '../lib/boot.mjs';
import { sym, PLACE, ZONE_LITTLEROOT as ZONE } from '../lib/addr.mjs';
import { msgRe, msgFmt, playerName, msgAny } from '../lib/msg.mjs';

export const title = 'story follow: a story door takes both games, the scene starts once both loaded, Mom\'s scene compared';

const DOOR = [5, 9]; // in front of the house door (5,8)
const INTRO_STATE = 0x92; // VAR_LITTLEROOT_INTRO_STATE - 0x4000
const STEP_OFF = sym('LittlerootTown_EventScript_StepOffTruckMale'); // Littleroot Town's ON_FRAME scene after the truck (StepOffTruck)
const MOM = sym('LittlerootTown_BrendansHouse_1F_EventScript_EnterHouseMovingIn'); // the house's ON_FRAME scene for intro state 3 (EnterHouseMovingIn)
const TRACE = 900; // frames of objects recorded from each game's start of a held scene

// Every frame from the start of a held scene (coop.client.held_start): the objects (not the partner's avatar) as
// "localId:x,y,facing" sorted, one string per frame, per scene pointer.
export const traceLua = `
if not p59 then
  p59 = { traces = {} }
  callbacks:add("frame", function()
    local c = coop and coop.client
    local h = c and c.held_start
    if not h then return end
    local t = p59.traces[h.p]
    if not t or t.h ~= h then t = { h = h, rows = {} }; p59.traces[h.p] = t end
    if #t.rows >= ${TRACE} then return end
    local objs = {}
    for i = 0, 15 do
      local a = ${SYM.gObjectEvents} + i * 0x24
      if emu:read8(a) & 1 == 1 and emu:read8(a + 8) ~= 0xF1 then
        objs[#objs + 1] = string.format("%d:%d,%d,%d", emu:read8(a + 8), emu:read16(a + 0x10), emu:read16(a + 0x12), emu:read8(a + 0x18) & 0xF)
      end
    end
    table.sort(objs)
    t.rows[#t.rows + 1] = table.concat(objs, " ")
  end)
end
return "ok"`;
// The trace of scene p, fetched as runs ("count*row") a page at a time (a log line is cut after a few KB)
export const rows = async (e, p) => {
  await e.lua(`local t = p59.traces[${p}]; p59.rle = {}
    for _, r in ipairs(t and t.rows or {}) do
      local last = p59.rle[#p59.rle]
      if last and last.r == r then last.n = last.n + 1 else p59.rle[#p59.rle + 1] = { n = 1, r = r } end
    end
    return #p59.rle`);
  const out = [];
  for (let i = 1; ; i += 20) {
    const s = await e.lua(`local o = {}; for k = ${i}, math.min(${i + 19}, #p59.rle) do o[#o + 1] = p59.rle[k].n .. "*" .. p59.rle[k].r end
      return table.concat(o, "|")`);
    if (s === '') break;
    for (const run of s.split('|')) { const k = run.indexOf('*'); for (let n = Number(run.slice(0, k)); n > 0; n--) out.push(run.slice(k + 1)); }
  }
  return out;
};
export const held = async (e) => {
  const s = await e.lua('local h = coop.client.held_start; return h and (h.loaded .. "," .. h.start .. "," .. h.p) or "-"');
  if (s === '-') return null;
  const [loaded, start, p] = s.split(',').map(Number);
  return { loaded, start, p };
};
const frameOf = async (e) => Number(await e.lua('return coop.client.frame'));
export const view = (e) => e.lua(`local i = (coop.client.view or {}).invite
  return i and ((i.out and "out" or "in") .. ":" .. tostring(i.text or i.zone)) or "-"`);
export const hex = (p) => `0x${p.toString(16).toUpperCase()}`;

// Compares two traces frame by frame (each from its own game's start): identical frames, the same changes in the same order,
// and how many frames later B shows each change than A
export function compare(a, b) {
  const n = Math.min(a.length, b.length);
  let same = 0, first = -1;
  for (let i = 0; i < n; i++) { if (a[i] === b[i]) same++; else if (first < 0) first = i; }
  // The changes of each whole trace. Each trace runs from its own game's start of the scene to the same moment (both are read
  // together) or to TRACE frames, so the one that started later, or the one that lags, can lack a last change the other already
  // made: cutting both to the shorter length cut that change from one side only (story-lockstep-house's TV, Mom's last turn 11 frames from the
  // end). A change only one trace holds is excused when it falls in the other's last frames (within the lag seen on the changes
  // both hold) or past its end; any other difference is a different order.
  const changes = (t) => { const out = []; for (let i = 0; i < t.length; i++) if (i === 0 || t[i] !== t[i - 1]) out.push([i, t[i]]); return out; };
  const ca = changes(a), cb = changes(b);
  const k = Math.min(ca.length, cb.length);
  let order = true;
  const lags = [];
  for (let i = 0; i < k; i++) { if (ca[i][1] !== cb[i][1]) order = false; else lags.push(cb[i][0] - ca[i][0]); }
  const tol = lags.length ? Math.max(...lags.map(Math.abs)) : 0;
  const tail = (c, other) => c.slice(k).every(([i]) => i >= other.length - tol);
  if (!tail(ca, b) || !tail(cb, a)) order = false;
  return { n, same, first, changesA: ca.length, changesB: cb.length, order, lagMin: Math.min(...lags), lagMax: Math.max(...lags),
    diffA: first >= 0 ? a[first] : '', diffB: first >= 0 ? b[first] : '' };
}
// The same comparison per object (its own "x,y,facing" column, "-" while absent): wandering NPCs move on each game's own RNG,
// so the scene's actors are judged one by one
export function perObject(a, b) {
  const col = (t, id) => t.map((r) => (r.split(' ').find((o) => o.startsWith(`${id}:`)) || '-').replace(/^\d+:/, ''));
  const ids = new Set([...a, ...b].flatMap((r) => r.split(' ').filter(Boolean).map((o) => Number(o.split(':')[0]))));
  const out = {};
  for (const id of ids) out[id] = compare(col(a, id), col(b, id));
  return out;
}
export const objStr = (per) => Object.entries(per).map(([id, c]) => `#${id} ${c.same}/${c.n}${c.order ? '' : ' (different order)'}`).join(', ');
export const cmpStr = (c) =>`${c.same}/${c.n} frames identical; ${c.changesA} vs ${c.changesB} changes, ${c.order ? 'same' : 'different'} order; B's lag ${c.lagMin}..${c.lagMax} frames`
  + (c.first >= 0 ? `; first difference at frame ${c.first}: A "${c.diffA}" / B "${c.diffB}"` : '');

// Taps a key in one game while both advance
export async function tap(d, e, key, hold = 4, after = 30) { await e.keys(KEY[key]); await d.step(hold); await e.keys(0); await d.step(after); }

// Waits for a held scene to start in both games; returns the measurements (frames in A's clock; D = A.frame - B.frame)
// want: the scene's pointer (every story scene starts in lock-step and is recorded: the one this check is about)
async function bothStart(d, t, label, max = 900, want = null) {
  const ok = await d.until(async () => {
    const a = await held(d.A), b = await held(d.B);
    return a && b && (!want || (a.p === want && b.p === want));
  }, { max });
  const D = (await frameOf(d.A)) - (await frameOf(d.B));
  const ha = await held(d.A), hb = await held(d.B);
  if (ok < 0 || !ha || !hb) {
    t.check(`${label}: the held scene starts in both games`, false, `A ${JSON.stringify(ha)} B ${JSON.stringify(hb)}; ${await d.diag()}`);
    return null;
  }
  const gap = hb.start + D - ha.start;
  const waitA = ha.start - ha.loaded, waitB = hb.start - hb.loaded;
  const loadGap = hb.loaded + D - ha.loaded;
  t.check(`${label}: the scene starts in both games, only after both loaded`, ha.p === hb.p && ha.start >= ha.loaded && hb.start >= hb.loaded
    && ha.start >= hb.loaded + D && Math.abs(gap) <= 30 + NET_SLACK,
    `scene ${hex(ha.p)}; B loaded ${loadGap} frames after A; starts: B ${gap} frames after A; each after its fade-in ended: A ${waitA}, B ${waitB} frames`);
  return { p: ha.p, gap, waitA, waitB, loadGap };
}

// Advances the scene with A's presses (one every `every` frames) for `frames`
async function play(d, frames, every = 40, key = 'A') {
  for (let f = 0; f < frames; f += every + 4) await tap(d, d.A, key, 4, every);
}

async function opening(d, t) {
  await d.step(60);
  for (const [dir, n] of PLACE.opening.walk) await d.walk(d.A, dir, n);
  const sc = await bothStart(d, t, '(4) the opening scene (no truck: the first step in the bedroom)', 900);
  if (!sc) return;
  const LOCK = sym('sLockFieldControls');
  const free = async (e) => (await e.r8(LOCK)) === 0 && (await pos(e))?.x === PLACE.opening.at[0] && (await pos(e))?.y === PLACE.opening.at[1];
  let run = 0;
  for (let i = 0; i < 120 && run < 4; i++) {
    if ((await free(d.A)) && (await free(d.B))) { run++; await d.step(30); } else { run = 0; await tap(d, d.A, 'A', 4, 26); await tap(d, d.B, 'A', 4, 26); }
  }
  const ta = await rows(d.A, sc.p), tb = await rows(d.B, sc.p);
  const per = perObject(ta, tb);
  const pa = await pos(d.A), pb = await pos(d.B);
  t.check('(4) the opening scene: the player (#255) moves the same in both games; both end free where the scene leaves them',
    per[255]?.order && run >= 4 && pa.group === pb.group && pa.map === pb.map && pa.x === pb.x && pa.y === pb.y,
    `scene ${hex(sc.p)}; per object ${objStr(per)}; A ${posStr(pa)}, B ${posStr(pb)}; free ${run >= 4} (lock A ${await d.A.r8(LOCK)} B ${await d.B.r8(LOCK)})`);
}

export default async function (t, states) {
  // ---- (1) B far away: the story door is held, B is invited; (2) B comes: both go
  let d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(30);
    await d.A.lua(traceLua); await d.B.lua(traceLua);
    await setVar(d.A, INTRO_STATE, 3); await setVar(d.B, INTRO_STATE, 3);
    const far = await goTo(d.B, 14, 10, { maxSteps: 30 });
    let p = await goTo(d.A, ...DOOR, { maxSteps: 30 });
    if (p.x !== DOOR[0] || p.y !== DOOR[1]) throw new Error(`A does not reach the house door: ${posStr(p)}`);
    await d.step(20);
    const fromA = d.A.logs.length;
    await d.A.keys(KEY.UP); await d.step(60); await d.A.keys(0); await d.step(30);
    p = await pos(d.A);
    const vb = await view(d.B);
    t.check('(1) B away: A is held at the story door, with the notice; B is invited', p.group === 0 && p.map === 9 && p.y === 9
      && d.A.hasLog(msgAny(['note.together_on', 'note.together_at']), fromA) && vb.startsWith('in:'), `A ${posStr(p)}; B ${posStr(far)} ${vb}`);

    p = await goTo(d.B, 4, 9, { maxSteps: 30 });
    await d.step(30);
    const fromB = d.B.logs.length;
    await d.A.keys(KEY.UP);
    await d.until(async () => (await pos(d.A))?.group === 1, { max: 200 });
    await d.A.keys(0);
    const followed = await d.until(async () => { const q = await pos(d.B); return q?.group === 1 && q.map === 0; }, { max: 400 });
    const pa = await pos(d.A), pb = await pos(d.B);
    t.check('(2) together: A walks into the house and B\'s game follows through the same warp', followed >= 0
      && pa.group === 1 && pa.map === 0 && pb.x === pa.x && pb.y === pa.y && d.B.hasLog(/story follow: following the partner to 1:0/, fromB),
      `A ${posStr(pa)}, B ${posStr(pb)} (B at ${posStr(p)} before)`);
    const m = await bothStart(d, t, '(2) the house (Mom)');
    if (m) {
      await play(d, TRACE + 60);
      const ra = await rows(d.A, m.p), rb = await rows(d.B, m.p);
      const c = compare(ra, rb), per = perObject(ra, rb);
      t.check('(2) Mom (#1) and the player (#255) move the same in both games (from each start)', per[1]?.order && per[255]?.order
        && c.n >= TRACE - 10, `Mom ${cmpStr(per[1] || {})}; per object ${objStr(per)}; all objects ${cmpStr(c)}`);
      const va = await view(d.A), vb2 = await view(d.B);
      t.check('(2) the invitation of (1) ended with the crossing ("start", no "walked away")', va === '-' && vb2 === '-'
        && !d.A.hasLog(msgRe('note.invite_away_me'), fromA), `A ${va}, B ${vb2}`);
    }
  } finally { await d.close(); }

  // ---- (3) "ask": held at the door until B accepts
  d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(30);
    await d.A.lua(traceLua); await d.B.lua(traceLua);
    await setVar(d.A, INTRO_STATE, 3); await setVar(d.B, INTRO_STATE, 3);
    await d.A.lua('coop.client:set_rule("story_follow", "ask")');
    await d.step(30);
    const rule = await d.B.lua('return coop.client:_rules().story_follow');
    const p = await goTo(d.A, ...DOOR, { maxSteps: 30 });
    if (p.x !== DOOR[0] || p.y !== DOOR[1]) throw new Error(`A does not reach the house door: ${posStr(p)}`);
    await d.step(30);
    await d.A.keys(KEY.UP); await d.step(60); await d.A.keys(0); await d.step(20);
    const pa = await pos(d.A), va = await view(d.A), vb = await view(d.B);
    t.check('(3) "ask" (the host\'s, in force in both): together at the door, A is held and waits; B is asked', rule === 'ask'
      && pa.group === 0 && pa.y === 9 && va === `out:${msgFmt('note.wait_accept', playerName(2))}`
      && vb === `in:${msgFmt('note.invite_ask_zone', playerName(1), ZONE)}`, `B's rule ${rule}; A ${posStr(pa)} ${va}; B ${vb}`);
    await d.B.lua('coop.client:invite_answer(true)');
    await d.step(20);
    const fromA = d.A.logs.length;
    const open = await d.A.lua('return coop.client.keys_off');
    await d.A.keys(KEY.UP);
    await d.until(async () => (await pos(d.A))?.group === 1, { max: 200 });
    await d.A.keys(0);
    const followed = await d.until(async () => (await pos(d.B))?.group === 1, { max: 400 });
    t.check('(3) B accepts: the door opens and both go in', open === '0' && followed >= 0 && d.A.hasLog(msgRe('note.partner_accepted'), 0)
      && d.A.hasLog(/the partner's game follows/, fromA), `keys held after Go ${open}; A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);
    await bothStart(d, t, '(3) "ask"');
  } finally { await d.close(); }

  // ---- (4) the reference case: the truck, StepOffTruck, Mom's first scene in the house
  d = await Duo.start({ stateA: state('intro'), stateB: state('intro') });
  try {
    await d.connect();
    await d.A.lua(traceLua); await d.B.lua(traceLua);
    if (PLACE.opening) { await opening(d, t); return; }
    for (let i = 0; i < 12; i++) { await d.step(60); await tap(d, d.A, 'B', 6, 40); await tap(d, d.B, 'B', 6, 0); } // the truck ride
    const fromB = d.B.logs.length;
    for (const [dir, n] of [['RIGHT', 2], ['UP', 1], ['RIGHT', 1], ['RIGHT', 1]]) await d.walk(d.A, dir, n);
    const out = await d.until(async () => (await pos(d.A))?.group === 0 && (await pos(d.B))?.group === 0, { max: 400 });
    const pa = await pos(d.A), pb = await pos(d.B);
    t.check('(4) A walks out of the truck (its trigger shared on the way): B\'s game follows to Littleroot Town', out >= 0
      && pa.map === 9 && pb.map === 9 && pa.x === pb.x && pa.y === pb.y && d.B.hasLog(/story follow: following the partner to 0:9/, fromB),
      `A ${posStr(pa)}, B ${posStr(pb)}`);
    const truck = await bothStart(d, t, '(4) StepOffTruck', 900, STEP_OFF);
    if (!truck) return;
    // the step-off scene, with presses, until both are in the house and Mom's scene started in both
    let house = null;
    for (let i = 0; i < 40 && !house; i++) {
      await tap(d, d.A, 'A', 4, 40);
      const ha = await held(d.A), hb = await held(d.B);
      if (ha?.p === MOM && hb?.p === MOM) house = MOM;
    }
    const st = await d.A.lua('return coop.client.scene and coop.client.scene.state or "-"');
    const ta = await rows(d.A, truck.p), tb = await rows(d.B, truck.p);
    const tper = perObject(ta, tb);
    t.check('(4) StepOffTruck: the player and the scene\'s objects move the same in both games (wandering NPCs aside)',
      tper[255]?.order && Object.values(tper).filter((c) => c.order).length >= 2, `per object ${objStr(tper)}; all objects ${cmpStr(compare(ta, tb))}`);
    const mom = await bothStart(d, t, '(4) Mom\'s scene in the house (after the step-off scene\'s own warp)', 900, MOM);
    if (!mom) return;
    await play(d, TRACE + 60);
    const ma = await rows(d.A, mom.p), mb = await rows(d.B, mom.p);
    const c = compare(ma, mb), per = perObject(ma, mb);
    t.check('(4) Mom\'s scene: Mom (#1) and the player (#255) move the same in both games, frame by frame from each start',
      per[1]?.order && per[255]?.order && c.n >= TRACE - 10, `Mom ${cmpStr(per[1] || {})}; per object ${objStr(per)}; A's scene state ${st}`);
    t.note(`Mom's scene ${hex(mom.p)}: Mom ${cmpStr(per[1] || {})}; per object ${objStr(per)}; all objects ${cmpStr(c)}`);
  } finally { await d.close(); }
}
