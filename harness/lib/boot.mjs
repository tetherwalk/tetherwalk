// SPDX-License-Identifier: GPL-3.0-or-later

// Deterministic boot: a new game with scripted inputs up to the home town with control (Emerald: Littleroot Town; FireRed:
// Pallet Town, outside the player's house), and the states that the scenarios use. The state names are Emerald's:
// "littleroot" is the home town and "route102" the trainer spot of the active ROM (lib/addr.mjs PLACE). The inputs live here (in the repo); the saved states, in .local/states/ (git-ignored).
import { copyFileSync, existsSync, mkdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { Emu, KEY, LOCAL } from './emu.mjs';
import { freshStates } from './fresh-states.mjs';
import { pos, posStr, walk, goTo, cb2, inOverworld, warpVia, flag } from './game.mjs';
import { romSym, romSymOr, sym, fn, PLACE, REC, K, dataFile, inHome, flagId } from './addr.mjs';

export const STATES = join(LOCAL, 'states');
export const state = (n) => join(STATES, `${n}.ss0`);

export const VAR_LITTLEROOT_TOWN_STATE = 0x50; // 0x4050 - 0x4000

const say = (m) => console.log(`  [boot] ${m}`);
const mapOf = (p) => `${p.group}:${p.map}`;

// Presses B until the player can move (dialogue boxes and scenes are skipped with B)
async function untilControl(e, { max = 60, dir = 'LEFT', group } = {}) {
  for (let i = 0; i < max; i++) {
    await e.press(KEY.B, 6, 40);
    const a = await pos(e);
    if (!a || !(await inOverworld(e)) || (group !== undefined && a.group !== group)) continue;
    const b = await walk(e, dir, 1);
    if (b.x !== a.x || b.y !== a.y) return b;
  }
  throw new Error(`player control is not regained: ${posStr(await pos(e))}`);
}

// The title screen's callback2 (pret MainCB2): lua/lib no longer spells it, so it is read from the active ROM's intro.lua, where
// tools/port-syms.mjs keeps it relocated (the "-- MainCB2#1" token). The Thumb bit is kept, as callbacks are stored.
export function titleCb2In(intro) {
  const m = intro.match(/\[0x([0-9A-Fa-f]{8})\] = true, -- MainCB2#1/);
  if (!m) throw new Error('MainCB2#1 is not in the intro.lua of this ROM');
  return parseInt(m[1], 16);
}

// From the reset to the move (truck) and to Littleroot Town outside the house. Saves: intro, littleroot.
export async function bootNewGame(e) {
  mkdirSync(STATES, { recursive: true });
  // title (its callback2, MainCB2 in pret; lib/screen.lua CB2_Title) and 'New Game'. Both callbacks are the active ROM's.
  const title = titleCb2In(readFileSync(dataFile('intro.lua'), 'utf8')), naming = romSym('CB2_NamingScreen');
  if ((await e.until(async () => (await cb2(e)) === title, { max: 6000, step: 60 })) < 0) throw new Error('the title menu is not reached');
  await e.frames(120);
  await e.press(KEY.START, 4, 60);
  await e.press(KEY.A, 4, 120);
  // Prof. Birch's speech, boy, name: A held until the name screen is reached (CB2_NamingScreen)
  let n = 0;
  for (; n < 120 && (await cb2(e)) !== naming; n++) await e.press(KEY.A, 4, 40);
  if (n >= 120) throw new Error('the name screen is not reached');
  await e.press(KEY.A, 4, 20); await e.press(KEY.RIGHT, 4, 10); await e.press(KEY.A, 4, 20); // 'AB'
  await e.press(KEY.START, 4, 20); await e.press(KEY.A, 4, 20);
  // the rest of the intro (confirmations) until inside the moving truck (map 25:40) with control
  for (let i = 0; i < 400; i++) {
    await e.press(KEY.A, 4, 30);
    const p = await pos(e);
    if (p && p.group === 25 && (await inOverworld(e))) break;
  }
  const p0 = await pos(e);
  if (!p0 || p0.group !== 25) throw new Error(`the intro does not reach the truck: ${posStr(p0)}`);
  say(`intro done: ${posStr(p0)}`);
  await e.frames(120);
  await e.save(state('intro'));
  return truckToTown(e);
}

// From the moving truck (map 25:40, with control) to Littleroot Town outside the house: Emerald's, and every build of its maps
// (a rebuilt game may keep the truck, the house and the clock). Saves: littleroot.
async function truckToTown(e) {
  // leave the truck (cutscene) and enter the house: B skips the dialogues
  for (let i = 0; i < 12; i++) { await e.frames(60); await e.press(KEY.B, 6, 40); } // the truck cutscene takes a while
  for (const [d, k] of [['RIGHT', 2], ['UP', 1], ['RIGHT', 1], ['RIGHT', 1]]) await walk(e, d, k);
  await e.frames(120);
  await untilControl(e, { group: 1 });
  if ((await pos(e)).group !== 1) throw new Error(`not inside the house: ${posStr(await pos(e))}`);
  say(`at home: ${posStr(await pos(e))}`);

  // upstairs, set the clock (Mom does not let you out otherwise), go down and leave
  for (let i = 0; i < 30; i++) await e.press(KEY.B, 6, 40);
  await goTo(e, 8, 2, { maxSteps: 40 });
  await e.frames(120);
  await goTo(e, 5, 2, { maxSteps: 10 });
  await walk(e, 'UP', 1);
  for (let i = 0; i < 40; i++) await e.press(KEY.A, 6, 60);
  await e.press(KEY.UP, 6, 20);
  await e.press(KEY.A, 6, 90);
  // a translated dialogue is longer, so the Yes/No "is this the right time?" can still be open (its cursor starts on No): UP and
  // A on it until the clock screen closes
  // (a build whose data have no address for one of the two callbacks yet checks the other: CB2_WallClock only)
  const clock = [romSymOr('CB2_StartWallClock'), romSymOr('CB2_WallClock')].filter((v) => v !== null);
  for (let i = 0; i < 20 && clock.includes(((await cb2(e)) & ~1) | 1); i++) { await e.press(KEY.UP, 6, 20); await e.press(KEY.A, 6, 90); }
  for (let i = 0; i < 30; i++) await e.press(KEY.B, 6, 50);
  await goTo(e, 7, 2, { maxSteps: 12 });
  await walk(e, 'UP', 1);
  await e.frames(100);
  for (let i = 0; i < 40; i++) await e.press(KEY.B, 6, 40);
  await goTo(e, 8, 8, { maxSteps: 25 });
  await walk(e, 'DOWN', 2);
  await e.frames(240);
  await untilControl(e, { max: 20 });
  const p1 = await pos(e);
  if (p1.group !== 0 || p1.map !== 9) throw new Error(`did not get out to Littleroot Town: ${posStr(p1)}`);
  say(`Littleroot Town: ${posStr(p1)}`);
  await e.save(state('littleroot'));
  return e;
}

// FireRed: from power-on, A for 4 frames every 30 through the intro, Oak's speech and both naming screens
// (START is left out: pressed during Oak's questions it loops the naming scene) until the overworld, in the house's 2F.
// Then the stairs (10,2) to 1F, the door mat (4,8) and out to Pallet Town, in front of the door. Saves: intro, littleroot.
export async function bootFireRed(e, { intro, afterStairs } = {}) {
  mkdirSync(STATES, { recursive: true });
  const ow = fn('CB2_Overworld');
  let n = 0;
  for (; n < 600 && (await cb2(e)) !== ow; n++) await e.press(KEY.A, 4, 26);
  if (n >= 600) throw new Error('the intro does not reach the overworld');
  if (intro) await intro();
  else for (let i = 0; i < 4; i++) await e.press(KEY.B, 4, 30);
  await e.frames(120);
  const p0 = await pos(e);
  say(`intro done: ${posStr(p0)}`);
  await e.save(state('intro'));
  // the stairs (10,2): reached from the east (the bed and the table are in the way), then a press on them warps to 1F
  await goTo(e, 11, 6, { maxSteps: 12 });
  await goTo(e, 11, 2, { maxSteps: 12 });
  for (let i = 0; i < 6 && (await pos(e)).map === 1; i++) await walk(e, 'LEFT', 1);
  await e.frames(60);
  if (afterStairs) await afterStairs();
  if ((await pos(e)).map !== 0) throw new Error(`the stairs do not lead to 1F: ${posStr(await pos(e))}`);
  // 1F: the door mat is (4,8) (MB_SOUTH_ARROW_WARP; (5,8) has a warp event but a plain floor tile): DOWN held on it warps out
  await goTo(e, 10, 5, { maxSteps: 8 });
  await goTo(e, 4, 8, { maxSteps: 20 });
  for (let i = 0; i < 6 && (await pos(e)).group === PLACE.house; i++) await walk(e, 'DOWN', 1);
  await e.frames(120);
  await untilControl(e, { max: 20, dir: 'DOWN', group: PLACE.home.group });
  await goTo(e, PLACE.door[0], PLACE.door[1], { maxSteps: 12 });
  const p1 = await pos(e);
  if (p1.group !== PLACE.home.group || p1.map !== PLACE.home.map || p1.x !== PLACE.door[0] || p1.y !== PLACE.door[1]) {
    throw new Error(`did not get out to the home town's door: ${posStr(p1)}`);
  }
  say(`home town: ${posStr(p1)}`);
  await e.save(state('littleroot'));
  return e;
}
// The in-game save made by a scripted boot is kept beside the state (savFile('littleroot')), for a Continue.
export const savFile = (n) => join(STATES, `${n}.sav`);
const SAVE_STATUS_OK = 1; // gSaveAttemptStatus after a save that wrote (pret include/save.h SAVE_STATUS_OK)
export const rrFlag = async (e, id) => id < 0x900 ? flag(e, id) : ((await e.r8(PLACE.extFlags + ((id - 0x900) >> 3))) >> (id & 7)) & 1;
export async function bootRadicalRed(e) {
  const off = [...Object.entries(K).filter(([n]) => /^RR_FLAG_(MIN_GRINDING|EASY|HARDCORE|RESTRICTED|RESTRICT_PLAYER|RANDOM_\w+)$/.test(n)),
    ...PLACE.cheatFlags.map((f) => [`cheat flag 0x${f.toString(16)}`, f])];
  const ow = fn('CB2_Overworld');
  const free = async () => (await cb2(e)) === ow && (await e.r8(sym('sGlobalScriptContextStatus'))) === 2 && (await e.r8(sym('sLockFieldControls'))) === 0;
  // A every 30 frames until free for 20 checks in a row (on `map` when given); the frames it took
  const untilFree = async (what, map) => {
    let run = 0, f = 0;
    for (; f < 20000 && run < 20; f += 30) {
      run = (await free()) && (map === undefined || (await pos(e)).map === map) ? run + 1 : 0;
      if (run) await e.frames(30); else await e.press(KEY.A, 4, 26);
    }
    if (run < 20) throw new Error(`the Radical Red boot: ${what} does not end (${posStr(await pos(e))}, cb2 0x${(await cb2(e)).toString(16)})`);
    return f;
  };
  const modesClear = async () => {
    const on = [];
    for (const [n, f] of off) if (await rrFlag(e, f)) on.push(n);
    if (on.length) throw new Error(`the Radical Red boot: the default answers set ${on.join(', ')} (the mode, randomizer and cheats must stay off)`);
  };
  await bootFireRed(e, {
    intro: async () => {
      const f = await untilFree('the new-game questions');
      await modesClear();
      say(`the new-game questions answered by A, free after ${f} more frames; mode, randomizer and cheats: ${off.length} flags clear`);
    },
    // 1F's script on arrival (the first time) takes a few more A
    afterStairs: async () => { await untilFree('the script on 1F', 0); await modesClear(); },
  });
  // the in-game save at Pallet Town's door, as the other CFRU boot (START, the menu's SAVE, A through the questions until free): the flash file
  // is kept beside the state (savFile('littleroot')) for a Continue (rr41-basics)
  await e.press(KEY.START, 4, 30);
  const n = await e.r8(sym('sNumStartMenuActions'));
  const want = [...(await e.rr(sym('sCurrentStartMenuActions'), 9))].slice(0, n).indexOf(PLACE.menuSave);
  if (want < 0) throw new Error('the Radical Red boot: the start menu has no SAVE');
  for (let i = 0; i < 9 && (await e.r8(sym('sStartMenuCursorPos'))) !== want; i++) await e.press(KEY.DOWN, 4, 10);
  await e.press(KEY.A, 4, 60);
  await e.w8(sym('gSaveAttemptStatus'), 0);
  for (let f = 0, run = 0; f < 6000 && run < 8; f += 30) {
    run = (await free()) ? run + 1 : 0;
    if (run) await e.frames(30); else await e.press(KEY.A, 4, 26);
  }
  if (!(await free()) || (await e.r8(sym('gSaveAttemptStatus'))) !== SAVE_STATUS_OK) {
    throw new Error(`the Radical Red boot: the start menu's save did not finish (status ${await e.r8(sym('gSaveAttemptStatus'))})`);
  }
  await e.frames(60);
  // The status is spent, as after a power-on: a state that keeps it says "just saved alone" to every client that starts on it, and
  // no checkpoint older than that start (the same second counts) is loaded on a rejoin.
  await e.w8(sym('gSaveAttemptStatus'), 0);
  await e.save(state('littleroot'));
  await e.close();
  copyFileSync(e.sav, savFile('littleroot'));
  say(`saved in game: ${savFile('littleroot')}`);
  return e;
}
const BOOT = { bpee: bootNewGame, bpes: bootNewGame, bpef: bootNewGame, bped: bootNewGame, bpei: bootNewGame, bpre: bootFireRed, bpge: bootFireRed, bpre1: bootFireRed, bprs: bootFireRed, bprf: bootFireRed, bprd: bootFireRed, bpri: bootFireRed, bpgi: bootFireRed, bpgd: bootFireRed, bpgf: bootFireRed, bpgs: bootFireRed, bpge1: bootFireRed, rr41: bootRadicalRed }[REC.id];

// Guarantees the saved states in .local/states/: littleroot (new game up to Littleroot Town) and the derived ones.
// Returns the paths. An existing state is regenerated only when this file changed since it was made (fresh-states.mjs).
// Route 102 (map 0:17): Calvin is at (33,14) facing south and sees up to 3 tiles (33,15)-(33,17). Leave to the east, along
// the y=16 corridor, and walk left until entering his line of sight.
export const ROUTE102_CALVIN = PLACE.trainer; // the active ROM's trainer spot (FireRed: Route 3, east of Youngster Ben)
// Slateport City (0:1, the market square: a wanderer at (34,29), a looker at (26,29), people around (28..31,27)) and Route 110 (0:25,
// wanderers at (10,11) and (15,7)): busy maps of the design's inventory that a new game reaches by warp.
// Only the objects near the camera are alive, so the state stands where several of them are in view at once
// (per ROM: PLACE.busy; FireRed's is Viridian City between its two walkers)
export const BUSY_MAPS = PLACE.busy ?? [];
export async function ensureStates() {
  const old = freshStates(STATES, ['intro', 'littleroot', 'route102', ...BUSY_MAPS.map((b) => b.name)], new URL(import.meta.url));
  if (old.length) say(`the boot changed since these states were made, made again: ${old.join(', ')}`);
  if (!existsSync(state('littleroot'))) {
    say('creating states (new game by script)...');
    const e = await Emu.start({ name: 'boot' });
    try { await BOOT(e); } finally { await e.close(); }
  }
  if (!existsSync(state('route102'))) {
    const e = await Emu.start({ name: 'boot' });
    try {
      await e.load(state('littleroot'));
      await e.frames(30);
      const r = ROUTE102_CALVIN;
      say(`trainer spot: ${posStr(await warpVia(e, r.group, r.map, r.x, r.y))}`);
      await e.save(state('route102'));
    } finally { await e.close(); }
  }
  // busy maps for the NPC sync's long runs (npc-sync-busy-maps): the player stands next to one of the map's own walkers
  // (a template position from the ROM's map data, so the tile is walkable); the other walkers of the map load around it
  for (const b of BUSY_MAPS) {
    if (existsSync(state(b.name))) continue;
    const e = await Emu.start({ name: 'boot' });
    try {
      await e.load(state('littleroot'));
      await e.frames(30);
      let p = await warpVia(e, b.group, b.map, b.x, b.y);
      for (const k of ['DOWN', 'RIGHT', 'UP', 'LEFT']) { // off the walker's tile: the first direction that moves
        await e.keys(KEY[k]); await e.frames(18); await e.keys(0); await e.frames(14);
        const q = await pos(e);
        if (q.x !== p.x || q.y !== p.y) { p = q; break; }
      }
      if (!(await inOverworld(e))) throw new Error(`${b.name}: no control at the saved state`);
      say(`${b.name}: ${posStr(p)}`);
      await e.save(state(b.name));
    } finally { await e.close(); }
  }
  return { littleroot: state('littleroot'), route102: state('route102'), ...Object.fromEntries(BUSY_MAPS.map((b) => [b.name, state(b.name)])) };
}
