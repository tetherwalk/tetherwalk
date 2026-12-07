// SPDX-License-Identifier: GPL-3.0-or-later

// story-lockstep-house: the whole house sequence of a new game, together, in both story_follow
// modes. Every story moment runs as one scene in both games at once, or not at all:
//   the truck -> StepOffTruck -> Mom's scene in the house -> up the stairs (both go: nobody gets Mom's "go set the clock" alone)
//   -> the wall clock (both set their own clock at once, each in its own game: the per-player step barrier of the story sweep;
//      the first one done waits, "Waiting for <partner> to set the clock...", until the other is done; the RTC is set in both)
//   -> Mom comes up -> down the stairs -> the TV scene.
// "auto": A leads every moment but the clock; a story warp opens only with the partner on the screen, B's character walks to it
//   by itself. The clock case: A stays by the stairs and B sets it; A's game walks A to B's tile and facing
//   first, and both stand on that tile, facing the same way, through Mom's lines.
// "ask": nothing starts without the partner's Go: A's clock waits for B's Go (then B walks to A's tile), and B goes down the
//   stairs after A's Go.
// "drop": "auto", and B drops in the middle of the clock scene (its link cut, no reconnection). After the grace each game fades
//   out and goes back to just before the scene (A on its own tile by the stairs, the intro state 5, the same life: no return to
//   the last joint save; not one var or flag of the scene left behind) and says why in its own box; A then waits in the pause box.
//   B joins again: the pause ends and the clock replays together through the normal start (A walks to B's tile again), and the
//   rest of the house goes on as in "auto".
// Measured per scene: the start in both games (the same scene pointer, in the same order in both) and the objects every frame
// from each game's start (story-follow's trace).
// A game whose new game opens in the bedroom (PLACE.opening, a game) has no truck, no Mom's scene downstairs and no
// "go set the clock": its opening is the bedroom's coord trigger on intro state 0 (the decomp's LittlerootTown_BrendansHouse_2F
// IntroSkip_EventScript_SetIntroFlagsMale1: intro state 5, a scripted walk to the clock, the wall clock until it is set; then the
// rival comes up and asks for the starter region), one scene that holds the clock. There A takes the step (P) and B (O) is walked to
// A's tile first; the clock, the step barrier, the drop and the rest of the house are the same checks. After the drop the intro
// state is 0 again, so the replay is the trigger's own step.
import { Duo } from '../lib/duo.mjs';
import { join } from 'node:path';
import { KEY, LOCAL } from '../lib/emu.mjs';
import { pos, posStr } from '../lib/game.mjs';
import { state } from '../lib/boot.mjs';
import { traceLua, rows, held, view, hex, compare, perObject, objStr, cmpStr, tap } from './story-follow.mjs';
import { sym, fn, hex8, PLACE, REC } from '../lib/addr.mjs';
import { loadGame, mapRoots } from '../../tools/story-lib.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'story lock-step: the house sequence of a new game, one scene in both games at a time, auto, ask and a drop mid-scene';

const INTRO = 0x92; // VAR_LITTLEROOT_INTRO_STATE - 0x4000
// The house's scene pointers. Emerald: pret's labels. A bedroom opening (PLACE.opening): read off the image's map events
// (tools/story-lib.mjs), the 2F coord trigger at the opening step's tile on intro state 0 (the clock's scene) and the 1F ON_FRAME
// entry on intro state 6 (the TV), the house of the bench's player (Brendan, 1:0 and 1:1)
let house = null;
export function houseScenes() {
  if (house) return house;
  if (!PLACE.opening) {
    return (house = {
      stepOff: sym('LittlerootTown_EventScript_StepOffTruckMale'), // Littleroot Town, after the truck
      mom: sym('LittlerootTown_BrendansHouse_1F_EventScript_EnterHouseMovingIn'), // 1F, intro state 3: EnterHouseMovingIn
      setClock: sym('LittlerootTown_BrendansHouse_1F_EventScript_GoUpstairsToSetClock'), // 1F, intro state 5: Mom's "go set the clock"
      clock: sym('LittlerootTown_BrendansHouse_2F_EventScript_WallClock'), // 2F: the wall clock
      tv: sym('LittlerootTown_BrendansHouse_1F_EventScript_PetalburgGymReport'), // 1F, intro state 6: the TV
      scenes: 5,
    });
  }
  const g = loadGame(REC.id);
  const roots = (m) => mapRoots(g, g.maps.find((x) => x.g === 1 && x.m === m));
  const [tx, ty] = PLACE.opening.trigger, v = 0x4000 + INTRO;
  const clock = roots(1).find((r) => r.src === 'trigger' && r.tx === tx && r.ty === ty && r.var === v && r.val === 0)?.addr;
  const tv = roots(0).find((r) => r.src === 'frame' && r.var === v && r.val === 6)?.addr;
  if (!clock || !tv) throw new Error(`${REC.id}: the house's opening trigger at (${tx},${ty}) or its TV scene is not in the image's map events`);
  return (house = { clock, tv, scenes: 2 });
}
// the story's vars and flags as hex, and which words/bytes differ (what a going back leaves behind)
const HEXDUMP = (e, what) => e.lua(`return (coop.client.save:${what}_raw():gsub(".", function(c) return string.format("%02x", c:byte()) end))`);
const diffHex = (a, b, w) => { const o = []; for (let i = 0; i < a.length; i += 2 * w) if (a.slice(i, i + 2 * w) !== b.slice(i, i + 2 * w)) o.push(`${i / (2 * w)}:${a.slice(i, i + 2 * w)}->${b.slice(i, i + 2 * w)}`); return o; };
const CLOCK_STAY = 1200; // frames the second player stays in its clock screen after the first one set theirs
const TRACE = 6000; // frames of objects per scene (the clock's screen is long)
const trace = traceLua.replace(/#t\.rows >= \d+/, `#t.rows >= ${TRACE}`);

// The lock-step starts this game made, in order (its log)
const starts = (e) => e.logs.map((l) => /story lock-step: 0x([0-9A-F]{8}) starts in both games/.exec(l)).filter(Boolean)
  .map((m) => parseInt(m[1], 16));
const varOf = (e, idx) => e.lua(`return coop.client.save:var(${idx})`).then(Number);
const story = (e) => e.logs.filter((l) => !l.startsWith("@@") && /story|lock-step|follow/.test(l)).slice(-10).join(' / ');
const free = async (e) => (await e.lua(`return emu:read8(${sym('sLockFieldControls')}) .. "," .. emu:read8(${sym('sGlobalScriptContextStatus')})`)) === '0,2';
// The player's tile and facing ("x,y,dir"; dir 1 down, 2 up, 3 left, 4 right), "-" outside the overworld
const me = (e) => e.lua('local p = coop.client.save:position(); return p and (p.x .. "," .. p.y .. "," .. p.dir) or "-"');
// Whether gStringVar4 (the text a field message prints) starts with the message `lua` (a Lua expression over T(key), the mod's
// string table in the ROM's language, e.g. 'T("rollback.1")'), so the check is the same on every ROM
const says = async (e, lua) => (await e.lua(`local T = require("lib.strings").get; local w = require("lib.trade").text(${lua})
  return emu:readRange(${sym('gStringVar4')}, #w) == w`)) === 'true';
// Whether the game's script is still in the message that follows a going back (lib/coop.lua _rb_frame: lockall ... message;
// waitmessage; waitbuttonpress; releaseall; end, written in the mailbox's FOLLOW area)
const inMessage = async (e) => (await e.lua(`local mb = require("lib.mailbox"); local b = mb.ADDR + mb.OFF.FOLLOW
  local p = emu:read32(${sym('sGlobalScriptContext+0x8')})
  return tostring(emu:read8(${sym('sGlobalScriptContextStatus')}) ~= 2 and p >= b and p < b + mb.FOLLOW_BYTES)`)) === 'true';
// 's pause box: the game waits there for the partner (pair-battle-drop)
const paused = async (e) => (await e.lua('return tostring(coop.client.trade.s and coop.client.trade.s.role)')) === 'W';

// Both advance until both are free (no script, controls free), A tapping `key` every 40 frames (the "either" dialogue mode
// advances a box in both games). accept: a pending "ask" of either player is answered Go.
async function settle(d, { key = 'B', max = 2400, accept = false } = {}) {
  for (let f = 0; f < max; f += 44) {
    if (accept) for (const e of [d.A, d.B]) if ((await view(e)).startsWith('in:')) await e.lua('coop.client:invite_answer(true)');
    if (await free(d.A) && await free(d.B)) return true;
    await tap(d, d.A, key, 4, 40);
  }
  return false;
}

// Walks `e` to (tx, ty) with both emulators running, one tile at a time on the game's own collision (lib/follow.lua's path,
// around the objects and the `avoid` tiles: warps and triggers on the way); stops on a map change
async function goTo(d, e, tx, ty, avoid = [], maxSteps = 30) {
  const DIR = ['', 'DOWN', 'UP', 'LEFT', 'RIGHT'];
  let p = await pos(e);
  const map0 = `${p.group}:${p.map}`;
  for (let i = 0; i < maxSteps && (p.x !== tx || p.y !== ty); i++) {
    const dirs = await e.lua(`local f = require("lib.follow"); local c = coop.client; local p = c.save:position()
      local b = { ${avoid.map((k) => `["${k}"] = true`).join(', ')} }
      for i = 0, 15 do local o = c.save:object(i); if o.active and i ~= c.save:player_object_id() then b[o.x .. "," .. o.y] = true end end
      local d = f.path(c.env.mem, p.x, p.y, ${tx}, ${ty}, b, 60)
      return d and table.concat(d, ",") or "-"`);
    if (dirs === '-' || dirs === '') break;
    await e.keys(KEY[DIR[Number(dirs.split(',')[0])]]); await d.step(6); await e.keys(0); await d.step(18); // one step, no more
    const q = await pos(e);
    if (!q || `${q.group}:${q.map}` !== map0) return q;
    p = q;
  }
  return p;
}

// The scene `p` started in both games (A pressing `press` every 44 frames meanwhile: the scene before it)
async function scene(d, t, label, p, { max = 1200, press = null } = {}) {
  let ok = -1;
  for (let f = 0; f <= max && ok < 0; f += 44) {
    if ((await held(d.A))?.p === p && (await held(d.B))?.p === p) ok = f;
    else if (press) await tap(d, d.A, press, 4, 40);
    else await d.step(44);
  }
  if (ok < 0) {
    t.check(`${label}: ${hex(p)} starts in both games`, false, `A ${JSON.stringify(await held(d.A))} B ${JSON.stringify(await held(d.B))}; ${await d.diag()}; A: ${story(d.A)}; B: ${story(d.B)}`);
    return false;
  }
  t.check(`${label}: ${hex(p)} starts in both games`, true);
  return true;
}
// objs: the objects that must match (default: every object but the players, who stand where each one stood)
// One object's changes in a trace: "frame row"
const changes = (rows, id) => rows.map((r) => (r.split(' ').find((o) => o.startsWith(`${id}:`)) || '-').replace(/^\d+:/, ''))
  .map((v, i, a) => (i === 0 || v !== a[i - 1] ? `${i} ${v}` : null)).filter(Boolean).join(' | ');
async function same(d, t, label, p, objs = null) {
  const ra = await rows(d.A, p), rb = await rows(d.B, p);
  const per = perObject(ra, rb);
  const ids = objs ?? Object.keys(per).map(Number).filter((id) => id !== 255);
  t.check(`${label}: the scene's objects move the same in both games (${ids.map((o) => `#${o}`).join(', ')})`,
    ra.length > 0 && ids.length > 0 && ids.every((o) => per[o]?.order), `per object ${objStr(per)}; all objects ${cmpStr(compare(ra, rb))}`
      + ids.filter((o) => !per[o]?.order).map((o) => `; #${o} changes (frame row) A [${changes(ra, o)}] B [${changes(rb, o)}], lengths ${ra.length}/${rb.length}`).join(''));
}

// hook(d, code): called once both are downstairs (rejoin-after-crossing goes on from there instead of the TV scene)
export async function run(t, mode, hook = null) {
  const ask = mode === 'ask', drop = mode === 'drop';
  const L = `[${mode}]`;
  const { stepOff: STEP_OFF, mom: MOM, setClock: SET_CLOCK, clock: CLOCK, tv: TV, scenes: SCENES } = houseScenes();
  const OPEN = PLACE.opening;
  const d = await Duo.start({ stateA: state('intro'), stateB: state('intro') });
  try {
    const code = await d.connect();
    await d.A.lua(trace); await d.B.lua(trace);
    if (ask) await d.A.lua('coop.client:set_rule("story_follow", "ask")');
    await d.step(30);
    if (!OPEN) {
    // ---- the truck and StepOffTruck (A walks out; B's game walks after it)
    for (let i = 0; i < 12; i++) { await d.step(60); await tap(d, d.A, 'B', 6, 40); await tap(d, d.B, 'B', 6, 0); }
    for (const [dir, n] of [['RIGHT', 2], ['UP', 1], ['RIGHT', 1], ['RIGHT', 1]]) {
      await d.walk(d.A, dir, n);
      if (ask) for (const e of [d.A, d.B]) if ((await view(e)).startsWith('in:')) await e.lua('coop.client:invite_answer(true)');
    }
    for (let i = 0; i < 10 && (await pos(d.A))?.group !== 0; i++) { // the truck's exit (east), again after a Go or a scene
      for (const e of [d.A, d.B]) if ((await view(e)).startsWith('in:')) await e.lua('coop.client:invite_answer(true)');
      if (await free(d.A)) await d.walk(d.A, 'RIGHT', 1); else await tap(d, d.A, 'B', 4, 40);
    }
    const out = await d.until(async () => (await pos(d.A))?.group === 0 && (await pos(d.B))?.group === 0, { max: 600 });
    t.check(`${L} out of the truck: both in Littleroot Town`, out >= 0, `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}; A: ${story(d.A)}; B: ${story(d.B)}`);
    await scene(d, t, `${L} StepOffTruck`, STEP_OFF);
    // ---- the step-off scene warps both into the house: Mom's scene
    const inHouse = await scene(d, t, `${L} Mom's scene`, MOM, { max: 3000, press: 'A' });
    if (!inHouse) return;
    await settle(d, { accept: ask });
    await same(d, t, `${L} Mom's scene`, MOM, [1, 255]);
    // ---- up the stairs: B comes on the screen, A goes up, B's character walks up after it
    const F1 = ['8,2', '8,8', '8,9']; // 1F: the stairs, Mom's trigger, the door
    await goTo(d, d.B, 7, 4, F1);
    await goTo(d, d.A, 8, 3, F1);
    const fromB = d.B.logs.length;
    await d.A.keys(KEY.UP); await d.step(40); await d.A.keys(0); await d.step(20);
    if (ask) {
      const pa = await pos(d.A), vb = await view(d.B);
      t.check(`${L} the stairs wait for B's Go`, pa.group === 1 && pa.map === 0 && vb.startsWith('in:'), `A ${posStr(pa)}; B ${vb}`);
      d.net.blackhole(d.B, 'up');
      await d.B.lua('coop.client:invite_answer(true)'); await d.step(60);
      d.net.heal(d.B, 'up');
      await d.until(async () => (await d.A.lua('local o = coop.client.invite_out; return tostring(o ~= nil and o.ok == true)')) === 'true', { max: 600 });
      await d.step(20);
      await d.A.keys(KEY.UP); await d.step(40); await d.A.keys(0);
    }
    const up = await d.until(async () => (await pos(d.A))?.map === 1 && (await pos(d.B))?.map === 1, { max: 900 });
    t.check(`${L} up the stairs: B's character walks to the stairs and both are upstairs`, up >= 0
      && d.B.hasLog(/story follow: following the partner to 1:1 \(\d+ steps\)/, fromB), `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}; B: ${story(d.B)}`);
    await settle(d, { accept: ask });
    const v5 = [await varOf(d.A, INTRO), await varOf(d.B, INTRO)];
    t.check(`${L} upstairs: the intro state is 5 in both, and nobody got Mom's "go set the clock" alone`, v5[0] === 5 && v5[1] === 5
      && !starts(d.A).includes(SET_CLOCK) && !starts(d.B).includes(SET_CLOCK), `intro state ${v5}`);
    }
    // ---- the clock: the presser P (auto: B; ask: A) presses on it while the other, O, stands by the stairs;
    // O's game walks O to P's tile and facing first; then both games run the scene, each with its own clock screen
    // A bedroom opening: P is A (its step starts the scene), O is B (walked to A's tile, the trigger's, facing the step's way)
    const F2 = ['7,1']; // 2F: the stairs
    const P = ask || OPEN ? d.A : d.B, O = ask || OPEN ? d.B : d.A;
    const PN = ask || OPEN ? 'A' : 'B', ON = ask || OPEN ? 'B' : 'A';
    const DIRS = { DOWN: 1, UP: 2, LEFT: 3, RIGHT: 4 };
    // where P stands as the scene starts (Emerald: before the clock; a bedroom opening: the trigger's tile, facing the step's way)
    const AT = OPEN ? `${OPEN.trigger.join(',')},${DIRS[OPEN.walk[OPEN.walk.length - 1][0]]}` : '5,2,2';
    // a bedroom opening's scene walks the player at once, so the first look may fall in that walk: both on the same tile and facing
    const AT_TEXT = OPEN ? 'both on the same tile and facing' : 'both on 5,2 facing up';
    const atOk = (at) => (OPEN ? at[0] === at[1] && at[0] !== '-' : at[0] === AT && at[1] === AT);
    const before = OPEN ? 0 : 5; // the intro state before the scene
    const home = await me(O); // O's own tile and facing (Emerald: by the stairs; a bedroom opening: where the new game put B)
    const homeP = await me(P);
    const pressClock = async () => {
      await goTo(d, P, 5, 2, F2);
      await d.walk(P, 'UP', 1); // faces the clock
      await tap(d, P, 'A', 6, 60);
    };
    const press = OPEN ? async () => {
      const [tx, ty] = OPEN.trigger, T = `${tx},${ty}`;
      if (!(await me(P)).startsWith(`${T},`)) {
        const [x, y] = homeP.split(',').map(Number);
        await goTo(d, P, x, y, [T]);
        for (const [dir, n] of OPEN.walk) await d.walk(P, dir, n);
        return;
      }
      // after a going back P stands on the trigger's tile (where the scene started): off it to a free tile beside it, then onto it
      // again. Not back to its own tile: the partner's character stands there (both games put the players on the same tile), and the
      // way there is shut
      for (const [dx, dy, dir] of [[0, -1, 'DOWN'], [0, 1, 'UP'], [1, 0, 'LEFT'], [-1, 0, 'RIGHT']]) {
        const q = await goTo(d, P, tx + dx, ty + dy, [], 4);
        if (q && q.x === tx + dx && q.y === ty + dy) { await d.walk(P, dir, 1); return; }
      }
    } : pressClock;
    let fromO = O.logs.length;
    const PRE = drop ? [await HEXDUMP(d.A, 'vars'), await HEXDUMP(d.A, 'flags')] : null; // before the scene, for the going back's residue
    await press();
    if (ask) {
      await d.step(120);
      const ha = await held(d.A), vb = await view(d.B);
      t.check(`${L} the clock waits for B's Go (nothing starts in either game)`, ha?.p !== CLOCK && vb.startsWith('in:'),
        `A's last scene ${JSON.stringify(ha)}; B ${vb}`);
      await d.B.lua('coop.client:invite_answer(true)');
    }
    if (!await scene(d, t, `${L} the clock`, CLOCK)) return;
    const walked = async (label) => {
      const at = [await me(d.A), await me(d.B)];
      t.check(`${L} ${label}: ${ON} at ${home} walks to ${PN}'s tile and facing first; ${AT_TEXT} as it starts`,
        O.hasLog(/story lock-step: to the partner's tile first \(\d+ steps\)/, fromO) && atOk(at),
        `A ${at[0]}, B ${at[1]}; ${ON}: ${story(O)}`);
    };
    await walked('the clock');
    if (drop) {
      // ---- B drops in the middle of the scene (its box shown in both games, nobody presses): B's link cut, no reconnection
      const life = await d.A.lua('return tostring(coop.client.life)');
      const nA = starts(d.A).length;
      await d.step(60);
      // the intro state the going back keeps: the one before the scene (Emerald's clock scene writes it only once the clock is set;
      // a bedroom opening's writes 5 at its first command, in both games: B's copy of that write is held in A while the scene is
      // shared and goes back with the scene)
      const vKept = before;
      const fromA = d.A.logs.length, fromB = d.B.logs.length;
      d.net.cut(d.B); await d.B.lua('coop.client.link = nil');
      const back = await d.until(async () => d.A.hasLog(new RegExp(`shared scene ${hex8(CLOCK)}: the partner is gone, back to before it`), fromA), { max: 1500 });
      const told = await d.until(async () => (await says(d.A, 'T("rollback.1")')) && (await d.A.r8(sym('sTextPrinters+0x1b'))) !== 0, { max: 300 });
      await d.step(20);
      {
        const vd = diffHex(PRE[0], await HEXDUMP(d.A, 'vars'), 2), fd = diffHex(PRE[1], await HEXDUMP(d.A, 'flags'), 1);
        t.check(`${L} the going back restores every var and flag the scene wrote (0 vars and 0 flag bytes differ)`, vd.length === 0 && fd.length === 0, `vars ${vd.join(' ')}; flag bytes ${fd.join(' ')}`);
      }
      await d.A.shot(join(LOCAL, 'shots', 'story-lockstep-house-A-rollback.png'));
      const at = await me(d.A), v = await varOf(d.A, INTRO);
      const homeA = d.A === O ? home : AT; // P goes back to where its scene started, O to its own tile
      const same = (await d.A.lua('return tostring(coop.client.life) .. "," .. tostring(coop.client.must_reload)')) === `${life},false`;
      t.check(`${L} B drops in the clock scene: after the grace A's game goes back to before the scene (A on its own tile and facing, intro state ${vKept}, the same life) and says why in its own box`,
        back >= 500 && told >= 0 && at === homeA && v === vKept && same,
        `back after ${back} frames, told ${told}; A at ${at} (before: ${homeA}); intro state ${v}; life and no reload: ${same}; A: ${story(d.A)}`);
      const bBack = await d.until(async () => d.B.hasLog(new RegExp(`shared scene ${hex8(CLOCK)}: the partner is gone, back to before it`), fromB), { max: 600 });
      // each player presses through its own message (two pages and the button wait), then the gate: A's game waits in the
      // pause box ("Waiting for your partner..."); nothing starts while B is away
      const WAITING = 'T("trade.waiting")';
      // Each is pressed until its own message is through: A until its pause box shows, B until its game's script has left the
      // message (coop.lua _rb_frame's script in the mailbox's FOLLOW area). B's message does not start when A's does (each game
      // goes back after its own grace, counted from when it lost the partner), so at 80/30 the presses fell at other points of
      // B's text and B could be left on the message's waitbuttonpress when A's pause box showed
      let gate = -1, bIn = true, bSeen = false, nB = 0;
      for (let i = 0; i < 20 && (gate < 0 || bIn); i++) {
        if (gate < 0) await tap(d, d.A, 'A', 6, 0);
        if (bIn) { await tap(d, d.B, 'A', 6, 40); nB++; } else await d.step(46);
        if (gate < 0 && (await paused(d.A)) && (await says(d.A, WAITING))) gate = i + 1;
        const now = await inMessage(d.B);
        bSeen ||= now || (await says(d.B, 'T("rollback.1")'));
        bIn = !bSeen || now;
      }
      await d.step(300);
      const still = (await paused(d.A)) && (await says(d.A, WAITING)) && starts(d.A).length === nA;
      t.check(`${L} the gate: A's game waits for B in the pause box and starts nothing; B's game went back too`,
        gate >= 0 && !bIn && still && bBack >= 0 && (await me(d.B)) === (d.B === P ? AT : home),
        `pause box after ${gate} presses (B through its message: ${!bIn}, ${nB} presses), still there 300 frames later: ${still}; A's starts ${nA} -> ${starts(d.A).length}; B back ${bBack}, at ${await me(d.B)}, its pause box ${await says(d.B, WAITING)}`);
      // ---- B joins again: the pause ends, and the clock replays together through the normal start
      await d.B.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(d.B)})`);
      const again = await d.until(async () => (await d.A.lua('return tostring(coop.client.partner_present)')) === 'true'
        && (await d.B.lua('return tostring(coop.client.partner_present)')) === 'true' && !(await paused(d.A)) && !(await paused(d.B))
        && (await free(d.A)) && (await free(d.B)), { max: 1800 });
      const why = (e) => e.lua(`local c = coop.client; local m = c.env.mem
        return table.concat({ "present " .. tostring(c.partner_present), "synced " .. tostring(c.synced), "lock " .. m.read8(${sym('sLockFieldControls')}),
          "ctx " .. m.read8(${sym('sGlobalScriptContextStatus')}), "trade " .. tostring(c.trade.s and c.trade.s.role), "ls " .. tostring(c.ls_in and c.ls_in.state) .. "/" .. tostring(c.ls_out and c.ls_out.state),
          "rb " .. tostring(c.rbf ~= nil) .. "/" .. tostring(c.rb_msg ~= nil), "pending " .. tostring(c.pending ~= nil), "holding " .. tostring(c.holding),
          string.format("ptr %08X", m.read32(${sym('sGlobalScriptContext+0x8')})),
          string.format("printer %d %08X", m.read8(${sym('sTextPrinters+0x1b')}), m.read32(${sym('sTextPrinters')})) }, " ")`);
      t.check(`${L} B is back: the pause ends in both`, again >= 0, `after ${again} frames; A [${await why(d.A)}] B [${await why(d.B)}]; A: ${d.A.logs.slice(-12).join(' / ')}; B: ${d.B.logs.slice(-12).join(' / ')}`);
      fromO = O.logs.length;
      for (const e of [d.A, d.B]) await e.lua('coop.client.held_start = nil'); // scene() waits for the new start
      // the replay through the normal start: P presses on the clock (Emerald), or takes the trigger's step again (a bedroom opening:
      // the intro state is 0 again)
      await press();
      if (!await scene(d, t, `${L} the clock again`, CLOCK)) return;
      await walked('the clock again');
    }
    // the box, then the clock's screen in both games. P sets its clock first: A (the time), then YES on "Is this the correct time?"
    // (UP, A), until it closes; O stays in its own clock screen CLOCK_STAY frames meanwhile, then sets it the same way.
    const field = fn('CB2_Overworld');
    const inUi = async (e) => (await e.r32(sym('gMain') + 4)) !== field;
    const rtc = async (e) => (await e.rr((await e.r32(sym('gSaveBlock2Ptr'))) + (PLACE.sb2Time ?? 0x98), 6)).toString('hex'); // localTimeOffset
    const rtc0 = [await rtc(d.A), await rtc(d.B)];
    for (let i = 0; i < 12 && !(await inUi(P) && await inUi(O)); i++) await tap(d, P, 'A', 6, 60);
    const both = await inUi(P) && await inUi(O);
    const setClock = async (e) => {
      for (let i = 0; i < 20 && await inUi(e); i++) { await tap(d, e, 'A', 6, 60); if (await inUi(e)) { await tap(d, e, 'UP', 6, 20); await tap(d, e, 'A', 6, 90); } }
    };
    const fromP = P.logs.length;
    await setClock(P);
    await d.step(CLOCK_STAY);
    const pWaits = !await inUi(P) && await inUi(O) && !await free(P) && (await varOf(P, INTRO)) === 5
      && P.hasLog(msgRe('story.wait_clock'), fromP);
    t.check(`${L} the clock opens in both games; ${PN} sets it first and waits ("Waiting for ... to set the clock...") while ${ON} stays in its clock ${CLOCK_STAY} frames`,
      both && pWaits, `both ${both}; ${PN} in clock ${await inUi(P)}, ${ON} in clock ${await inUi(O)}, ${PN} free ${await free(P)}; ${PN}: ${story(P)}`);
    await setClock(O);
    // Mom comes up and talks (A taps B: either player's press advances both): both on the same tile and facing at every look
    const looks = [], apart = [];
    for (let f = 0; f < 2400 && !(await free(d.A) && await free(d.B)); f += 44) {
      const a = await me(d.A), b = await me(d.B);
      if (a !== '-' && b !== '-') { looks.push(a); if (a !== b) apart.push(`${a}|${b}`); }
      if (OPEN) { await tap(d, d.A, 'A', 4, 0); await tap(d, d.B, 'A', 4, 36); } else await tap(d, d.A, 'B', 4, 40);
    }
    t.check(`${L} ${OPEN ? "the rival's lines and the starter region" : "Mom's lines"} after the clock: both players on the same tile, facing the same way, at every look`,
      looks.length >= 5 && apart.length === 0, `${looks.length} looks (${[...new Set(looks)].join(' ')}); apart: ${apart.join(' ') || 'never'}`);
    await settle(d, { accept: ask });
    const v6 = [await varOf(d.A, INTRO), await varOf(d.B, INTRO)];
    const rtc1 = [await rtc(d.A), await rtc(d.B)];
    const stepDone = /story step 1 of scene \d+: both done/;
    t.check(`${L} the clock: both games went on together once both clocks were set; intro state 6 in both`,
      P.hasLog(stepDone) && O.hasLog(stepDone) && v6[0] === 6 && v6[1] === 6, `intro state ${v6}; A: ${story(d.A)}; B: ${story(d.B)}`);
    t.check(`${L} the RTC is set in both games (gSaveBlock2Ptr->localTimeOffset changed in A and in B)`,
      rtc1[0] !== rtc0[0] && rtc1[1] !== rtc0[1], `A ${rtc0[0]} -> ${rtc1[0]}, B ${rtc0[1]} -> ${rtc1[1]}`);
    await same(d, t, `${L} the clock and ${OPEN ? 'the rival' : 'Mom'} coming up`, CLOCK);
    // ---- down the stairs: auto, A leads; ask, B leads after A's Go
    const lead = ask ? d.B : d.A, other = ask ? d.A : d.B;
    await goTo(d, other, 4, 3, F2);
    await goTo(d, lead, 7, 2, F2);
    const fromOther = other.logs.length;
    await lead.keys(KEY.UP); await d.step(40); await lead.keys(0); await d.step(20);
    if (ask) {
      const pl = await pos(lead), vo = await view(other);
      t.check(`${L} B goes down the stairs only after A's Go`, pl.map === 1 && vo.startsWith('in:'), `B ${posStr(pl)}; A ${vo}`);
      await other.lua('coop.client:invite_answer(true)');
      // the Go travels to B ("accepted: go on"); B presses again only once it has arrived (a fixed wait is too short under latency)
      await d.until(async () => (await lead.lua('local o = coop.client.invite_out; return tostring(o ~= nil and o.ok == true)')) === 'true', { max: 600 });
      await d.step(20);
      await lead.keys(KEY.UP); await d.step(40); await lead.keys(0);
    }
    const down = await d.until(async () => (await pos(d.A))?.map === 0 && (await pos(d.B))?.map === 0, { max: 900 });
    t.check(`${L} down the stairs: the other walks after the leader, both downstairs`, down >= 0
      && other.hasLog(/story follow: following the partner to 1:0/, fromOther), `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}; A: ${story(d.A)}; B: ${story(d.B)}`);
    if (hook) return await hook(d, code);
    if (await scene(d, t, `${L} the TV`, TV)) {
      await settle(d, { accept: ask, max: 3000 });
      await same(d, t, `${L} the TV`, TV, [1, 255]);
    }
    const sa = starts(d.A).map(hex), sb = starts(d.B).map(hex);
    t.check(`${L} the same scenes, in the same order, in both games`, sa.join() === sb.join() && sa.length >= SCENES,
      `A ${sa.join(' ')} | B ${sb.join(' ')}`);
  } finally { await d.close(); }
}

export default async function (t) {
  for (const mode of (process.env.STORY_LOCKSTEP_HOUSE_MODES ?? 'auto,ask,drop').split(',')) await run(t, mode);
}
