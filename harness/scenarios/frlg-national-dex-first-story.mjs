// SPDX-License-Identifier: GPL-3.0-or-later

// frlg-national-dex-first-story: FireRed and LeafGreen with the National Pokédex on from the start of a story (the setting
// national_dex) and the League not beaten. The game's scripts would read it as a finished first playthrough: the guard of the
// Indigo Plateau stands in front of the Elite Four's door, and Celio on One Island asks for the Ruby in the middle of Bill's
// trip. Alone, with the client loaded:
//   (1) the door: into the Center, up to the door and through it
//   (2) the way out of a game that was already shut: the setting off, out of the Center and in again, through the door
//   (3) a loss in the Elite Four: the respawn loads the Center by itself, and the door is open again
//   (4) Celio, with Bill about to leave: the trip's variable is as it was after talking to him
//   (5) the same story with the League beaten before the trip is over: the door
import { Emu, KEY, LUA_MAIN } from '../lib/emu.mjs';
import { pos, posStr, goTo, walk, warpVia, inOverworld, givePokemon } from '../lib/game.mjs';
import { REC, K, sym } from '../lib/addr.mjs';
import { luaErrors } from '../lib/invariants.mjs';

export const title = 'National Pokédex on in a first story: the Elite Four\'s door stays open and Bill\'s trip is not jumped over';
export const unlocked = true;
export const skip = () => (/^bp[rg]/.test(REC.id) ? undefined : 'FireRed and LeafGreen only: their scripts ask for the National Pokédex');

// map group and number (pret data/maps/map_groups.json)
const CENTER = { group: 13, map: 0 }, LORELEI = { group: 1, map: 75 }, ONE_ISLAND = { group: 32, map: 0 };
const CELIO_VAR = 0x4076, TRIP_VAR = 0x4071; // VAR_MAP_SCENE_ONE_ISLAND_POKEMON_CENTER_1F, VAR_MAP_SCENE_CINNABAR_ISLAND

const on = (p, m) => p.group === m.group && p.map === m.map;
const sb1 = (e) => e.r32(sym('gSaveBlock1Ptr'));
const rules = (e, t) => e.lua(`coop.client.pair.rules = require("lib.rules").merge(${t}); return "ok"`);
const free = async (e) => (await inOverworld(e)) && (await e.r8(sym('sGlobalScriptContextStatus'))) === 2 && (await e.r8(sym('sLockFieldControls'))) === 0;
const press = async (e, key) => { await e.keys(KEY[key]); await e.frames(4); await e.keys(0); await e.frames(20); };
// presses `key` until the player has had control for a second running
async function settle(e, key = 'B', max = 200) {
  for (let i = 0; i < max; i++) {
    let calm = 0;
    while (calm < 6 && (await free(e))) { await e.frames(10); calm++; }
    if (calm === 6) return true;
    await press(e, key);
  }
  return false;
}
const readVar = async (e, id) => e.r16((await sb1(e)) + K.SB1_VARS + (id - 0x4000) * 2);
const writeVar = async (e, id, v) => e.w16((await sb1(e)) + K.SB1_VARS + (id - 0x4000) * 2, v);

// from below the door: UP until the map changes or the player no longer moves
async function throughTheDoor(e) {
  await goTo(e, 4, 4, { maxSteps: 40 });
  for (let i = 0; i < 8 && on(await pos(e), CENTER); i++) { await walk(e, 'UP', 1); await e.frames(30); }
  await e.frames(120);
  return pos(e);
}

async function start(states) {
  const e = await Emu.start({ name: 'natdex', scripts: [LUA_MAIN] });
  await e.load(states.littleroot);
  await e.frames(30);
  // no room: the stub, whose tune applies the settings, is installed by hand
  await e.lua('coop.client:install(); return "ok"');
  await rules(e, '{ national_dex = true }');
  await e.frames(60);
  return e;
}

export default async function (t, states) {
  let e = await start(states);
  try {
    await givePokemon(e, { level: 5, hp: 1 });
    await warpVia(e, CENTER.group, CENTER.map, 4, 6);
    const dex = await e.lua('local f = require("data.flags").named; return tostring(coop.client.save:flag(require("data.symbols").const.NAT_FLAG)) .. " " .. tostring(coop.client.save:flag(f.FLAG_SYS_GAME_CLEAR))');
    t.check('the National Pokédex is on and the League not beaten', dex === '1 0', `flags ${dex}`);
    const p1 = await throughTheDoor(e);
    t.check('(1) the door of the Elite Four is open', on(p1, LORELEI), posStr(p1));
    if (!on(p1, LORELEI)) {
      await rules(e, '{}');
      await e.frames(30);
      await goTo(e, 11, 15, { maxSteps: 40 });
      for (let i = 0; i < 4 && on(await pos(e), CENTER); i++) { await walk(e, 'DOWN', 1); await e.frames(60); }
      await e.frames(120);
      const out = await pos(e);
      for (let i = 0; i < 4 && !on(await pos(e), CENTER); i++) { await walk(e, 'UP', 1); await e.frames(60); }
      await e.frames(120);
      const p2 = await throughTheDoor(e);
      t.check('(2) setting off, out of the Center and in again: the door is open', !on(out, CENTER) && on(p2, LORELEI), `${posStr(out)}, then ${posStr(p2)}`);
      await rules(e, '{ national_dex = true }');
    }
    // (3) lose to Lorelei: her room walks the player in, she is straight ahead
    if (on(await pos(e), LORELEI)) {
      await settle(e);
      await goTo(e, 6, 6, { maxSteps: 30 });
      await walk(e, 'UP', 1);
      for (let i = 0; i < 400 && !on(await pos(e), CENTER); i++) await press(e, 'A');
      const calm = await settle(e);
      const back = await pos(e);
      t.check('(3) the loss brings the player back to the Center', calm && on(back, CENTER), posStr(back));
      const p3 = await throughTheDoor(e);
      t.check('(3) and the door is open after the respawn', on(p3, LORELEI), posStr(p3));
    } else t.check('(3) the player reaches the Elite Four to lose', false, posStr(await pos(e)));
    const errs = luaErrors(e);
    t.check('no Lua error', errs.length === 0, errs.slice(0, 2).join(' | '));
  } finally { await e.close(); }

  e = await start(states);
  try {
    await writeVar(e, CELIO_VAR, 2); // the meteorite delivered: Bill leaves at the next step toward the door
    await writeVar(e, TRIP_VAR, 2);
    await warpVia(e, ONE_ISLAND.group, ONE_ISLAND.map, 13, 8); // Celio stands east of this tile
    await settle(e);
    await e.keys(KEY.RIGHT); await e.frames(8); await e.keys(0); await e.frames(20);
    const at = await pos(e);
    await press(e, 'A');
    const talked = !(await free(e));
    const calm = await settle(e, 'B');
    const v = await readVar(e, CELIO_VAR);
    t.check('(4) Celio is talked to', talked && calm, `at ${posStr(at)}, script ${talked}, control ${calm}`);
    t.check('(4) Bill can still leave: Celio does not open the Ruby quest before the League', v === 2, `variable ${v}`);
  } finally { await e.close(); }

  // (5) the League beaten with the trip not over: the untouched game has no National Pokédex to give yet
  e = await start(states);
  try {
    await writeVar(e, CELIO_VAR, 2);
    await writeVar(e, TRIP_VAR, 2);
    await e.lua('local f = require("data.flags").named; coop.client.save:write_flag(f.FLAG_SYS_GAME_CLEAR, 1); return "ok"');
    await e.frames(60);
    await warpVia(e, CENTER.group, CENTER.map, 4, 6);
    const p5 = await throughTheDoor(e);
    const trip = await readVar(e, TRIP_VAR);
    t.check('(5) the League beaten in the middle of the trip: the door stays open', on(p5, LORELEI) && trip === 2, `${posStr(p5)}, trip ${trip}`);
  } finally { await e.close(); }
}
