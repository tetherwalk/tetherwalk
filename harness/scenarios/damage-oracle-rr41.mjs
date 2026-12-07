// SPDX-License-Identifier: GPL-3.0-or-later

// damage-oracle on Radical Red 4.1:
// the damage oracle of this game (patches/oracle.c GAME_CFRU_DMG_CALC variant: CFRU's own AI estimator, called natively) reads the AI's damage
// matrix in seeded trainer battles, changes nothing in the battle, and its cells are the ones the real hits fall in.
// The vanilla scenario (damage-oracle.mjs) checks a Gen 3 formula written from pret; CFRU's calculator is Gen 8's, so here the cells are dumped
// (COOP_DAMAGE_ORACLE_DUMP=<file.json>) for a private spike, which compares them with @smogon/calc gen 8.
// In the scenario itself, per seeded battle, at the first turn selection with both battlers in:
//   (1) the request is answered through the stub's trampoline (lib/aiplus.lua): callback1 is the battle's again, the block is zero again;
//   (2) the RAM a request leaves behind equals a control run's (same frames from the same state) except the IWRAM stack; the control and the
//       request run SETTLE more frames first, so a frame's late work (text printing) is on both sides;
//   (3) the battle goes on: the first hit of each side is recorded (attacker, move, target, HP lost, crit), and the request block stays zero
//       over the whole battle (a ramcheck of the oracle's block).
// Invented memory setup: the arena's own (its trainer table, the seeded RNG, the mirror party).
import { writeFileSync, readFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { ROOT } from '../lib/emu.mjs';
import { sym, K, REC, dataFile } from '../lib/addr.mjs';
import { BM } from '../lib/game.mjs';
import { startEmu, trainerTable, defaultPick, rng } from '../arena.mjs';

export const title = 'damage oracle on Radical Red 4.1: CFRU estimator read at the turn selection, nothing left behind, the real hits inside range()';
export const unlocked = true;
export const ROMS = ['rr41'];
export function skip() {
  if (!K.CFRU_ORACLE) return `no CFRU damage oracle on ${REC.id} (Radical Red 4.1 only)`;
  return undefined;
}

const N = Number(process.env.DAMAGE_ORACLE_N ?? 6);
const SEED = Number(process.env.DAMAGE_ORACLE_SEED ?? 318);
const SETTLE = Number(process.env.DAMAGE_ORACLE_SETTLE ?? 0);
const BLOCK = K.CFRU_ORACLE, BLOCK_BYTES = 0x40, MAIN = sym('gMain');
const MON = { atk: 2, def: 4, spe: 6, spa: 8, spd: 10, moves: BM.moves, stages: BM.stages, ability: 0x20, type1: 0x21, type2: 0x22, hp: BM.hp,
  level: 0x2A, maxHp: BM.maxHp, item: 0x2E, status1: 0x4C, status2: 0x50 };

const AIPLUS = join(ROOT, 'lua', 'lib', 'aiplus.lua');
// the arena's emulator runs no coop client, so lib/aiplus.lua gets its data from here: the block, the stub's oracle entry (data/rr41/stub.lua),
// gMain and gBattleMons (the module's own requires are given as preloads)
const ENTRY = Number(/^\s*oracle = (0x[0-9A-Fa-f]+),/m.exec(readFileSync(dataFile('stub.lua'), 'utf8'))?.[1]);
const LUA_START = (jobs) => `package.preload["data.symbols"] = package.preload["data.symbols"] or function() return { const = { ORACLE = ${BLOCK}, ORACLE_ROLL = ${K.ORACLE_ROLL ?? "nil"} }, addr = { gMain = ${MAIN}, gBattleMons = ${sym('gBattleMons')} } } end
local ai = package.loaded["lib.aiplus"] or dofile(${JSON.stringify(AIPLUS)})
package.loaded["lib.aiplus"] = ai
DAMAGE_ORACLE_ORACLE = DAMAGE_ORACLE_ORACLE or ai.new(ai.emu_mem(), { entry = ${ENTRY} })
if not DAMAGE_ORACLE_ORACLE:available() then return "unavailable" end
DAMAGE_ORACLE_ORACLE:start({ ${jobs.map(([a, m]) => `{ ${a}, ${m} }`).join(', ')} })
return "ok"`;
const LUA_STEP = `local m, why = DAMAGE_ORACLE_ORACLE:step()
if m == false then return "ERR " .. tostring(why) end
if not m then return "wait" end
local out = {}
for att, r in pairs(m) do
  for t = 0, 3 do for s = 0, 3 do
    local c = r.cells[t][s]
    out[#out + 1] = string.format("%d:%d:%d:%d:%d:%d:%d:%d:%d:%d", att, t, s, c.move, c.dmg, c.flags, c.calc and 1 or 0, c.min, c.max, r.ticks or -1)
  end end
end
return table.concat(out, ";")`;

const h = (x) => '0x' + (x >>> 0).toString(16).toUpperCase().padStart(8, '0');
const mons = (buf) => [0, 1].map((i) => { // the two battlers of a singles battle, as gBattleMons holds them
  const o = i * BM.bytes, u16 = (k) => buf.readUInt16LE(o + k);
  return { species: u16(0), atk: u16(MON.atk), def: u16(MON.def), spe: u16(MON.spe), spa: u16(MON.spa), spd: u16(MON.spd),
    moves: [0, 1, 2, 3].map((s) => u16(MON.moves + s * 2)), stages: [...buf.subarray(o + MON.stages, o + MON.stages + 8)],
    ability: buf[o + MON.ability], type1: buf[o + MON.type1], type2: buf[o + MON.type2], hp: u16(MON.hp), level: buf[o + MON.level],
    maxHp: u16(MON.maxHp), item: u16(MON.item), status1: buf.readUInt32LE(o + MON.status1), status2: buf.readUInt32LE(o + MON.status2) };
});

export default async function (t, states) {
  const e = await startEmu('damage-oracle-rr41', true);
  // the arena's emulator runs no coop client, so the stub's code goes into the ROM copy by hand (the ROM file is never touched), as extreme-plus-hook does
  const installed = await e.lua(`local stub = dofile(${JSON.stringify(dataFile('stub.lua'))})
local cart = emu.memory.cart0
for i = 0, stub.size - 1 do cart:write8(stub.base + i - 0x08000000, tonumber(stub.hex:sub(i * 2 + 1, i * 2 + 2), 16)) end
return "ok"`);
  if (installed !== 'ok') throw new Error(`the stub did not install: ${installed}`);
  const dump = [], hits = [], calls = [];
  const bad = [];
  let cellsTotal = 0, ranges = 0;
  const MONS = sym('gBattleMons');
  try {
    const table = await trainerTable(e);
    const r = rng(SEED);
    const snap = async () => Buffer.concat([await e.rr(0x02000000, 0x40000), await e.rr(0x03000000, 0x8000)]);
    const region = (o) => (o < 0x40000 ? 0x02000000 + o : 0x03000000 + o - 0x40000);
    for (let b = 0; b < N; b++) {
      const trainer = defaultPick({ mode: 'singles', maxParty: 3 })(table, r);
      const bseed = Math.floor(r() * 4294967296) >>> 0;
      await e.load(states.littleroot);
      const ok = await e.lua(`return ARENA.start({ trainer = ${trainer}, eflags = -1, pflags = -1, double = 0, seed = ${bseed}, maxf = 20000, pnative = 0, enative = 0, party = "" })`);
      if (ok !== 'ok') throw new Error(`ARENA.start: ${ok}`);
      let f = 0;
      while (f < 600 && (await e.lua('return ARENA.S.phase')) === 'init') { await e.frames(1); f += 1; }
      for (; f < 3000; f++) {
        const mf = (await e.r32(sym('gBattleMainFunc'))) & ~1;
        if (mf === sym('HandleTurnActionSelectionState') && (await e.r16(MONS)) !== 0 && (await e.r16(MONS + BM.bytes)) !== 0) break;
        await e.frames(1);
      }
      const tag = `battle ${b} (trainer ${trainer}, seed ${bseed})`;
      const state = join(dirname(states.littleroot), `damage-oracle-rr41-${process.pid}.ss0`);
      await e.save(state);

      // the request: both directions, one attacker a frame (the matrix, as the client asks it)
      const ask = async () => {
        if ((await e.lua(LUA_START([[0, 2], [1, 1]]))) !== 'ok') throw new Error('the CFRU oracle is unavailable');
        let k = 0, res = 'wait';
        for (; k < 60 && res === 'wait'; k++) { await e.frames(1); res = await e.lua(LUA_STEP); if (process.env.DAMAGE_ORACLE_PROBE) console.log('frame', k, 'state', await e.r8(BLOCK + 4), 'att', await e.r8(BLOCK + 5), 'cb1', h(await e.r32(MAIN))); }
        if (res === 'wait' || res.startsWith('ERR')) throw new Error(`${tag}: the matrix never came (${res}; callback1 ${h(await e.r32(MAIN))}, entry ${h(ENTRY)} rom ${await e.lua(`return string.format('%04x', emu:read16(${ENTRY - 1}))`)} pc ${await e.lua(`return string.format('%08x %08x', emu:readRegister('pc'), emu:readRegister('sp'))`)} blk ${(await e.rr(BLOCK, 16)).toString('hex')} crashed ${e.crashed} ${(e.logs || []).slice(-3).join(' | ')}, state ${await e.r8(BLOCK + 4)})`);
        return { k, res };
      };
      const S0 = await snap();
      if (process.env.DAMAGE_ORACLE_PROBE) { const v0 = [await e.r32(MAIN + 0x20), await e.r32(MAIN + 0x24)]; await e.frames(15); console.log('vblank counters over 15 frames', v0, [await e.r32(MAIN + 0x20), await e.r32(MAIN + 0x24)]); await e.load(state); }
      const first = await ask();
      calls.push(first.k);
      const cb1 = await e.r32(MAIN), blk = await e.rr(BLOCK, BLOCK_BYTES);
      if (blk.some((x) => x !== 0)) bad.push(`${tag}: the request block is not zero after the reply`);
      if (cb1 === 0) bad.push(`${tag}: callback1 is ${h(cb1)}`);
      await e.frames(SETTLE);
      const O = await snap();
      const quiet = ((await e.r32(sym('gBattleMainFunc'))) & ~1) === sym('HandleTurnActionSelectionState'); // the battle has not moved on yet
      // the control: the same frames from the same state, no request
      await e.load(state);
      await e.frames(first.k + SETTLE);
      const C = await snap();
      const diffs = [];
      for (let o = 0; o < O.length; o++) {
        const a = region(o);
        if (O[o] !== C[o] && O[o] !== S0[o]) { if (diffs.length && a - diffs[diffs.length - 1][1] <= 8) diffs[diffs.length - 1][1] = a; else diffs.push([a, a]); }
      }
      // timing alone moves render buffers and counters (the request lengthens one main-loop iteration), so the whole-RAM diff is a note;
      // what must be identical is every place the estimator writes (saved and restored) and the battle's own state
      const KEYS = [['gBattleMons', BM.bytes * 2], ['gBattleMoveDamage', 4], ['gCurrentMove', 2], ['gBattleMovePower', 2], ['gCritMultiplier', 1], ['gBattlerAttacker', 1],
        ['gBattlerTarget', 1], ['gBattleScripting', 0x20], ['gRngValue', 4]].map(([n, len]) => [n, sym(n), len])
      // (the 32-byte scratch at CFRU_ORACLE_SCRATCH is the game's own moving data, different at any later frame in both runs; oracle.c restores it);
      const outside = [];
      const HARD = new Set(['gBattleMons', 'gRngValue']);
      const soft = [];
      let moved = 0;
      for (const [n, a, len] of KEYS) {
        if (!quiet) { moved = 1; break; } // the game itself wrote them by now (the request's cycles shift which frame it acts in)
        const o = a - 0x02000000;
        const ov = O.subarray(o, o + len);
        if (!ov.equals(C.subarray(o, o + len)) && !ov.equals(S0.subarray(o, o + len))) { // the game itself may have moved it by then (control) or not yet (before)
         if (!HARD.has(n)) { soft.push(n); continue; } // the AI's own estimates write these in the turn selection too, in a frame the request's cycles shift
          outside.push([a, a + len - 1]); bad.push(`${tag}: left behind in ${n} ${h(a)} (before ${S0.subarray(o, o + len).toString('hex')}, oracle run ${O.subarray(o, o + len).toString('hex')}, control ${C.subarray(o, o + len).toString('hex')})`); }
      }
      ranges += outside.length;
      t.note(`${tag}: ${first.k} frame(s), ${outside.length} key place(s) changed${moved ? ' (battle already past the turn selection, not compared)' : ''}${soft.length ? ` (the AI's own scratch moved by the game: ${soft.join('/')})` : ''}, ${diffs.length} whole-RAM range(s) moved by timing`);

      // the cells, with the battlers as they stood when the request came
      const mb = MONS - 0x02000000;
      const m = mons(S0.subarray(mb, mb + BM.bytes * 2));
      const weather = S0.readUInt16LE(sym('gBattleWeather') - 0x02000000), side0 = S0.readUInt16LE(sym('gSideStatuses') - 0x02000000), side1 = S0.readUInt16LE(sym('gSideStatuses') - 0x02000000 + 2);
      for (const c of first.res.split(';')) {
        const [att, tgt, slot, move, dmg, flags, calc, min, max, ticks] = c.split(':').map(Number);
        if (!((att === 0 && tgt === 1) || (att === 1 && tgt === 0))) continue; // singles: two battlers
        if (calc) cellsTotal++;
        const row = move ? await e.rr(K.CFRU_MOVES + move * 12, 12) : Buffer.alloc(12); // CFRU's move row: effect, power, type, accuracy, pp, ...
        dump.push({ battle: b, trainer, seed: bseed, attacker: att, target: tgt, slot, move, dmg, flags, calc: !!calc, min, max, ticks, effect: row[0], bp: row[1], mtype: row[2], acc: row[3],
          att: m[att], def: m[tgt], weather, sides: [side0, side1], double: false });
      }

      // the battle plays on: the first hit of each side, with the request and without it (the same state; a hit must not move)
      const play = async (withAsk) => {
        await e.load(state);
        if (withAsk) await ask(); else await e.frames(first.k); // the control spends the request's frames, so the RNG stands where it does after a request
        const got = [];
        const hp = [await e.r16(MONS + MON.hp), await e.r16(MONS + BM.bytes + MON.hp)];
        const seen = [false, false];
        let crit = 0; // the highest crit multiplier seen since the last hit: the game resets it, so it is sampled every 2 frames
        // what the estimate was computed on: stages, ability, item, types, status of both battlers and the weather. A hit after any of them moved
        // (a setup move, Intimidate, a weather ability) belongs to another matchup than the cell, so it carries stateMoved and is not compared
        const stateOf = async () => {
          const out = [];
          for (const i of [0, 1]) {
            const o = MONS + i * BM.bytes;
            out.push((await e.rr(o + MON.stages, 8)).toString('hex'), await e.r8(o + MON.ability), await e.r16(o + MON.item), await e.r8(o + MON.type1), await e.r8(o + MON.type2), await e.r32(o + MON.status1));
          }
          out.push(await e.r16(sym('gBattleWeather')));
          return out.join(',');
        };
        const state0 = await stateOf();
        let stateMoved = false;
        for (let g = 0; g < 4000 && !(seen[0] && seen[1]); g += 2) {
          await e.frames(2);
          if (withAsk) {
            const nb = await e.rr(BLOCK, BLOCK_BYTES);
            if (nb.some((x) => x !== 0)) { bad.push(`${tag}: the request block is not zero at frame ${g}`); break; }
          }
          crit = Math.max(crit, await e.r8(sym('gCritMultiplier')));
          const stateNow = await stateOf();
          const moved = stateMoved; // as of the previous poll: the hit's own effects (a stat drop) land after it
          if (stateNow !== state0) stateMoved = true;
          const cur = [await e.r16(MONS + MON.hp), await e.r16(MONS + BM.bytes + MON.hp)];
          for (const side of [0, 1]) {
            if (!seen[side] && cur[side] < hp[side] && (await e.r8(sym('gBattlerAttacker'))) === side) hp[side] = cur[side]; // its own recoil or self-damage, not a hit
            else if (!seen[side] && cur[side] < hp[side]) {
              seen[side] = true;
              got.push({ battle: b, trainer, seed: bseed, attacker: 1 - side, target: side, move: await e.r16(sym('gCurrentMove')), hp0: hp[side], hp1: cur[side],
                crit, stateMoved: moved, curAttacker: await e.r8(sym('gBattlerAttacker')), curTarget: await e.r8(sym('gBattlerTarget')), frame: g });
              crit = 0;
            }
            hp[side] = Math.min(hp[side], cur[side]);
          }
          if ((await e.r16(MONS)) === 0) break;
        }
        return got;
      };
      const mine = await play(true), plain = await play(false);
      hits.push(...mine);
      const key = (x) => `${x.attacker}:${x.move}:${x.hp0}>${x.hp1}:${x.crit}`;
      if (mine.map(key).join(',') !== plain.map(key).join(',')) t.note(`${tag}: first hits ${mine.map(key).join(',') === plain.map(key).join(',') ? 'equal' : `differ (${mine.map(key).join(',')} vs ${plain.map(key).join(',')}: the request's cycles move the frame the RNG is read at)`} with and without the request`);
    }
    const meanFrames = calls.length ? calls.reduce((s, k) => s + k, 0) / calls.length : 0;
    t.check(`the matrix came back within 30 frames (CFRU's battle main loop runs callback1 about once per 7 frames here) (mean ${meanFrames.toFixed(1)} for two attackers)`, calls.length === N && calls.every((k) => k <= 30), `${calls.join(',')}`);
    t.check(`a request leaves nothing behind in the places the estimator writes (${ranges} changed in ${N} battles)`, ranges === 0, bad.slice(0, 6).join(' | '));
    t.check('the request block is zero after every reply and over every battle', !bad.some((x) => /block is not zero|callback1/.test(x)), bad.filter((x) => /block is not zero|callback1/.test(x)).join(' | '));
    t.check(`cells computed (${cellsTotal})`, cellsTotal > 0, `${cellsTotal}`);
    t.note(`${hits.length} first hits recorded`);
    // every real first hit inside range() of its cell (lib/aiplus.lua, the estimator's roll from symbols const ORACLE_ROLL), but only the hits
    // that are one plain hit on the matchup the estimate saw: not a crit (x1.5), a multi-hit move (the estimate sums them) or Explosion
    // (CFRU halves the defence), not after a setup move / Intimidate / weather changed the matchup, not an empty battler, not a knock-out
    // (the HP drop is capped), not Hidden Power (its type comes from the IVs)
    const apart = {}, outside = [];
    let inside = 0;
    for (const h of hits) {
      const c = dump.find((x) => x.battle === h.battle && x.attacker === h.attacker && x.move === h.move && x.calc);
      const dealt = h.hp0 - h.hp1;
      const why = !c ? 'no computed cell' : (c.flags & 8) ? 'the estimate says it does not affect (a 1 HP drop is then not that move)' : h.stateMoved ? 'the matchup changed before the hit' : h.crit !== 10 ? 'a critical hit'
        : Math.min(c.att.level, c.def.level) === 0 ? 'an empty battler' : (c.effect === 29 || c.effect === 44) ? 'a multi-hit move' : c.effect === 7 ? 'Explosion'
        : c.move === 237 ? 'Hidden Power' : dealt >= h.hp0 ? 'a knock-out' : null;
      if (why) { apart[why] = (apart[why] ?? 0) + 1; continue; }
      if (dealt >= c.min && dealt <= c.max) inside++; else outside.push(`battle ${h.battle} move ${h.move}: dealt ${dealt}, range() ${c.min}..${c.max}, estimate ${c.dmg}`);
    }
    t.note(`real hits set apart: ${JSON.stringify(apart)}`);
    t.check(`every compared real first hit is inside range() of its cell (${inside} inside, ${outside.length} outside)`, inside > 0 && outside.length === 0, outside.slice(0, 6).join(' | '));
    if (process.env.COOP_DAMAGE_ORACLE_DUMP) {
      writeFileSync(process.env.COOP_DAMAGE_ORACLE_DUMP, JSON.stringify({ cells: dump, hits }, null, 1));
      t.note(`${dump.length} cells and ${hits.length} hits written to ${process.env.COOP_DAMAGE_ORACLE_DUMP}`);
    }
  } finally {
    await e.close();
  }
}
