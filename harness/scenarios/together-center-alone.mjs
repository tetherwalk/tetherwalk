// SPDX-License-Identifier: GPL-3.0-or-later

// together-center-alone: "together" rule, a player alone in a Pokémon Center. With the partner on another map the player walks
// in, heals at the counter, takes the escalator up and down and leaves: nothing is refused and no key is held. Also: the list of
// center and mart maps whose own scripts together mode still holds, so that a new one is noticed.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { pos, posStr, warpVia, goTo, givePokemon, partyMon, cb2, PLAYER_PARTY } from '../lib/game.mjs';
import { fn, PLACE, REC, SPECIES, A } from '../lib/addr.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'together rule: a player alone walks a Pokémon Center, heals, goes up and down and leaves';
export const unlocked = true;

const FRLG = /^(bpr|bpg|rr)/.test(REC.id);
// Viridian City's center (Emerald: Oldale Town's): ground floor, Cable Club floor, and the town with the tile before the door
const [GROUP, FLOOR1, FLOOR2] = FRLG ? [5, 4, 5] : [2, 2, 3];
const TOWN = FRLG ? [3, 1, 26, 27] : [0, 10, 6, 17];
// every center, mart and League lobby of the base game, "group:map"
const MAPS = (FRLG
  ? '5:3 5:4 5:5 6:3 6:5 6:6 7:3 7:4 7:7 8:0 8:1 8:5 9:1 9:2 9:5 10:0 10:12 10:13 11:1 11:5 11:6 12:5 12:6 12:7 13:0 13:1 14:5 14:6 14:7 16:0 16:1 21:0 21:1 31:2 31:3 31:4 32:0 32:1 33:2 33:3 34:1 34:2 34:3 35:1 35:2 35:7 36:0 36:1 37:0 37:1 37:4'
  : '2:2 2:3 2:4 3:1 3:2 4:4 4:5 4:6 5:0 5:4 5:5 6:3 6:4 6:5 7:0 7:1 8:4 8:5 8:6 9:11 9:12 9:13 10:5 10:6 10:7 11:5 11:6 11:7 12:2 12:3 12:4 13:6 13:7 13:16 14:3 14:4 14:5 15:2 15:3 15:4 16:10 16:12 16:13 26:53 26:54 26:55').split(' ');
// the maps that do hold a story moment: Viridian's mart (Oak's parcel), One Island's center (Celio), Six Island's (the rival)
const STORY_MAPS = FRLG ? ['5:3', '32:0', '37:0'] : [];
const NOTICES = ['note.trainer_together', 'note.together_on'].map((k) => msgRe(k));
const MB_PC = 0x83;

const running = async (e) => (await e.r32(A.sGlobalScriptContextStatus)) !== 2;
const free = async (e) => !(await running(e)) && (await cb2(e)) === fn('CB2_Overworld');
const snap = async (e) => `${posStr(await pos(e))} script=${await running(e)} ${await e.lua(
  'local c = coop.client local b = c.box return string.format("gate=%d blocks=%d kind=%d arg=%08X keys_off=%d", b:u8("GATE_CLOSED"), b:u32("BLOCKED_COUNT"), b:u8("BLOCKED_KIND"), b:u32("BLOCKED_ARG"), c.keys_off or 0)')}`;

async function press(d, key, frames = 4, after = 12) {
  await d.A.keys(KEY[key]); await d.step(frames); await d.A.keys(0); await d.step(after);
}
/** Presses through whatever script or menu runs until the player is free again. */
async function finish(d, key = 'B', max = 400) {
  for (let i = 0; i < max && !(await free(d.A)); i++) await press(d, i % 6 === 5 ? 'A' : key, 4, 8);
  return free(d.A);
}
async function onto(d, key, map) {
  for (let i = 0; i < 6 && (await pos(d.A)).map !== map; i++) await press(d, key, 20, 60);
  await d.step(120);
  return (await pos(d.A)).map === map;
}

async function heldMaps(d) {
  const ids = MAPS.map((s) => `{${s.replace(':', ',')}}`).join(',');
  const out = await d.A.lua(`
local F, P = require("lib.follow"), require("lib.flagpolicy")
local c = coop.client
local mem, var, flag = c.env.mem, c:_var_reader(), c:_flag_reader()
local r8 = mem.read8
local function r16(a) return r8(a) | (r8(a + 1) << 8) end
local function r32(a) return r16(a) | (r16(a + 2) << 16) end
local out = {}
for _, id in ipairs({ ${ids} }) do
  local h = F.header(mem, id[1], id[2])
  local ms, hit = h and r32(h + 8), false
  if ms and ms >= 0x08000000 and ms < 0x0A000000 then
    for i = 0, 15 do
      local t = r8(ms + i * 5)
      if t == 0 then break end
      local p = r32(ms + i * 5 + 1)
      if t == 2 or t == 4 then
        for j = 0, 31 do
          local v = r16(p + j * 8)
          if v == 0 then break end
          if not (t == 2 and P.own_var(v)) and ((t == 2 and v >= 0x4000 and v < 0x8000 and P.base_var(v - 0x4000))
              or F.story_write(mem, r32(p + j * 8 + 4), var, flag)) then hit = true end
        end
      elseif (t == 1 or t == 3 or t == 5) and F.story_write(mem, p, var, flag) then hit = true end
    end
  end
  if hit then out[#out + 1] = id[1] .. ":" .. id[2] end
end
return table.concat(out, " ")`);
  return out ? out.split(' ') : [];
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await givePokemon(d.A, { species: SPECIES.TORCHIC ?? 280, level: 50, exp: 117360, hp: 200, stat: 300, moves: [[57, 15]] });
    await d.A.w16(PLAYER_PARTY + 86, 5); // hurt, for the nurse to heal
    // out in the town first, as a player who walked there, then in through the door
    await warpVia(d.A, ...TOWN, { key: PLACE.doorKey ?? 'UP', adv: (n) => d.step(n) });
    await d.step(90);
    const from = d.A.logs.length, blocks = () => d.A.lua('return coop.client.box:u32("BLOCKED_COUNT")');
    const blocks0 = await blocks();
    t.check('walks in through the door with the gate closed', await onto(d, 'UP', FLOOR1) && /gate=1/.test(await snap(d.A)), await snap(d.A));
    t.check('the entrance leaves the player free', await finish(d), await snap(d.A));

    await goTo(d.A, 7, 4);
    t.check('walks to the counter', (await pos(d.A)).y === 4, await snap(d.A));
    await press(d, 'UP'); await press(d, 'A', 4, 30);
    t.check('the nurse answers', await running(d.A), await snap(d.A));
    const healed = await finish(d, 'A');
    const mon = await partyMon(d.A, 0);
    t.check('the nurse heals and lets go', healed && mon.hp === 200, `hp ${mon.hp} ${await snap(d.A)}`);

    const pc = (await d.A.lua(`
local F = require("lib.follow")
local c = coop.client
local h = F.header(c.env.mem, ${GROUP}, ${FLOOR1})
local w, ht = F.map_size(c.env.mem, h)
for y = 0, ht - 1 do for x = 0, w - 1 do if F.behavior(c.env.mem, h, x, y) == ${MB_PC} then return x .. "," .. y end end end
return ""`)).split(',').map(Number);
    await goTo(d.A, pc[0], pc[1] + 1);
    await press(d, 'UP'); await press(d, 'A', 4, 30);
    t.check('the PC starts', await running(d.A), `pc ${pc} ${await snap(d.A)}`);
    t.check('the PC lets go', await finish(d), await snap(d.A));

    await goTo(d.A, 2, 6);
    t.check('the escalator takes the player up', await onto(d, 'LEFT', FLOOR2), await snap(d.A));
    t.check('upstairs the player is free', await finish(d), await snap(d.A));
    const up = await pos(d.A);
    await press(d, 'RIGHT', 34, 30);
    t.check('walks on the upper floor', (await pos(d.A)).x > up.x, await snap(d.A));
    t.check('the escalator takes the player down', await onto(d, 'LEFT', FLOOR1), await snap(d.A));
    await finish(d);

    await press(d, 'RIGHT', 34, 30);
    await goTo(d.A, 7, 7);
    for (let i = 0; i < 6 && (await pos(d.A)).group === GROUP; i++) await press(d, 'DOWN', 20, 60);
    await d.step(120);
    t.check('leaves the center', (await pos(d.A)).group !== GROUP && (await finish(d)), await snap(d.A));

    const said = d.A.logs.slice(from).find((l) => NOTICES.some((r) => r.test(l)));
    t.check('nothing was refused and no notice showed', !said && (await blocks()) === blocks0, said ?? await snap(d.A));
    const held = await heldMaps(d);
    t.check('only the story maps hold anything', held.join(' ') === STORY_MAPS.join(' '), `held: ${held.join(' ') || 'none'}`);
  } finally { await d.close(); }
}
