// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-way-in: what the mod adds between the battle's black screen and its first slide, on FireRed's engine. The two games hand
// each other their teams over the cable, and the engine then asks for each battler's Pokemon over it: together over five seconds more
// than a battle alone (patches/games/frlg.c start_multi, intro_mons). Counted frame by frame, with what both must leave behind: the
// same two parties in both games and each battler's own Pokemon in the game that runs the battle. Invented memory setup: each player's
// two Pokemon (givePokemon).
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { givePokemon, BM } from '../lib/game.mjs';
import { A, FAMILY, PLACE, sym } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';

export const title = 'the teams of a pair battle are ready as soon as the names have slid in, and are the right ones in both games';
export const unlocked = true;
export const skip = () => PLACE.pairWhy ?? (FAMILY === 'frlg' ? undefined : 'Emerald starts the battle with its own multi battle screen: the steps measured here are FireRed\'s');

const SIGHT = PLACE.pair.sight?.walk ?? PLACE.trainer.sight;
// Frames. What is left on the names' screen, one thing after the other: 4-10 for the players' data, 31-40 for the six exchanges of teams
// (each waits for the partner's block, and a block opens with three empty frames of the engine's) and 28 for BattleInitAllSprites, the
// game's own loading of the Pokemon; the names' slide (45-47) fits inside. Measured 78-85, so 95; before the cuts 171-183. A network adds its
// one-way delay to each of the six exchanges (COOP_NET="delay/variation" in ms, the variation 0 to its maximum) and at most one stall (400 ms).
const [DELAY = 0, VARIATION = 0] = (process.env.COOP_NET ?? '0').split('/').map(Number);
const MOST_SCREEN = 95 + (DELAY ? Math.ceil((6 * (DELAY + VARIATION / 2) + 400) * 60 / 1000) : 0);
const MOST_MONS = 10; // the battlers' data: 2-4, no cable in it (138-143 before)
const PARTY = 6 * 100;
const pairState = (e) => e.lua('return tostring(coop.client.pair.state)');

// screen: frames of the last screen before the battle's own loop (start_multi); mons: from the loop's first frame to its slide
const arm = (e) => e.lua(`_G.WAY_IN = { screen = 0, mons = 0 }
  local loop, slide = ${A.BattleMainCB2} & ~1, ${sym('BattleIntroPrepareBackgroundSlide')} & ~1
  local last
  callbacks:add("frame", function()
    if WAY_IN.done then return end
    local cb2 = emu:read32(${A.gMain} + 4) & ~1
    if cb2 == loop then
      WAY_IN.loop = true
      if emu:read32(${sym('gBattleMainFunc')}) & ~1 == slide then WAY_IN.done = true else WAY_IN.mons = WAY_IN.mons + 1 end
    elseif cb2 == last then WAY_IN.screen = WAY_IN.screen + 1
    else last, WAY_IN.screen = cb2, 1 end
  end)
  return "ok"`);
const wayIn = async (e) => (await e.lua('return WAY_IN.screen .. " " .. WAY_IN.mons .. " " .. tostring(WAY_IN.loop) .. " " .. tostring(WAY_IN.done)')).split(' ');

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    if (PLACE.pair.sight) { await teleport(d, d.B, ...PLACE.pair.sight.b); await teleport(d, d.A, ...PLACE.pair.sight.at); }
    const [S1, S2, S3] = PLACE.gym?.species ?? [277, 280, 283];
    const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[57, 15]], ...PLACE.pair.strong };
    await givePokemon(d.A, { ...strong, species: S1, hp: 201, slot: 0, count: 2 });
    await givePokemon(d.A, { ...strong, species: S2, hp: 202, slot: 1, count: 2 });
    await givePokemon(d.B, { ...strong, species: S3, hp: 203, slot: 0, count: 2 });
    await givePokemon(d.B, { ...strong, species: S1, hp: 204, slot: 1, count: 2 });
    await d.step(30);
    for (const e of [d.A, d.B]) await arm(e);
    for (const [dir, n] of SIGHT) await d.walk(d.A, dir, n);
    const CHOOSE = sym('HandleInputChooseAction#1'), CTRL = sym('gBattlerControllerFuncs');
    const onMenu = async (e, b) => (await e.r32(A.gMain + 4) & ~1) === A.BattleMainCB2 && ((await e.r32(CTRL + 4 * b)) & ~1) === CHOOSE;
    let up = false;
    for (let i = 0; i < 400 && !up; i++) {
      const menus = [await onMenu(d.A, 0), await onMenu(d.B, 2)];
      up = menus[0] && menus[1];
      for (const [k, e] of [d.A, d.B].entries()) await e.keys(menus[k] ? 0 : KEY.A);
      await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
    }
    t.check('both games reach their menu', up, `A ${await pairState(d.A)}, B ${await pairState(d.B)}; ${await d.diag()}`);
    const [a, b] = [await wayIn(d.A), await wayIn(d.B)];
    t.check(`the teams are handed over in ${MOST_SCREEN} frames or fewer, in both games`,
      a[2] === 'true' && b[2] === 'true' && Number(a[0]) <= MOST_SCREEN && Number(b[0]) <= MOST_SCREEN, `A ${a[0]} frames, B ${b[0]}`);
    t.check(`the battle has every battler's Pokemon ${MOST_MONS} frames after it starts`, a[3] === 'true' && Number(a[1]) <= MOST_MONS, `${a[1]} frames`);
    const [pa, pb, ea, eb] = [await d.A.rr(A.gPlayerParty, PARTY), await d.B.rr(A.gPlayerParty, PARTY), await d.A.rr(A.gEnemyParty, PARTY), await d.B.rr(A.gEnemyParty, PARTY)];
    t.check('both games hold the same two teams and the same foes', pa.equals(pb) && ea.equals(eb));
    const idx = await d.A.rr(sym('gBattlerPartyIndexes'), 8), bad = [];
    for (let i = 0; i < 4; i++) {
      const slot = idx.readUInt16LE(2 * i), mon = (i & 1 ? ea : pa).subarray(slot * 100, slot * 100 + 100);
      const m = await d.A.rr(A.gBattleMons + i * BM.bytes, BM.bytes);
      // level, HP and max HP sit unencrypted in the party's struct Pokemon (0x54, 0x56, 0x58)
      if (!m.readUInt16LE(0) || m.readUInt16LE(BM.hp) !== mon.readUInt16LE(0x56) || m.readUInt16LE(BM.maxHp) !== mon.readUInt16LE(0x58)) {
        bad.push(`battler ${i} (slot ${slot}): species ${m.readUInt16LE(0)}, HP ${m.readUInt16LE(BM.hp)}/${m.readUInt16LE(BM.maxHp)}, party ${mon.readUInt16LE(0x56)}/${mon.readUInt16LE(0x58)}`);
      }
    }
    t.check('each battler is the Pokemon its party says', !bad.length, bad.join('; '));
    const lead = [await d.A.r16(A.gBattleMons), await d.A.r16(A.gBattleMons + 2 * BM.bytes)];
    t.check('A\'s lead and B\'s lead stand on their own places', lead[0] === S1 && lead[1] === S3, `species ${lead}`);
  } finally { await d.close(); }
}
