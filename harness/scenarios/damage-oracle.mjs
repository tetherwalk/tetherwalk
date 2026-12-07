// SPDX-License-Identifier: GPL-3.0-or-later

// damage-oracle: the damage oracle (patches/oracle.c, lua/lib/aiplus.lua) reads the game's
// own damage matrix, attacker x move x target, in singles and doubles, and changes nothing in the battle.
// (1) Singles: three wild battles on the grass spot, the RNG seeded before each walk. For attacker 0 (A's) against 1 and 1 (the
// wild one) against 0, the matrix is read as the battle stands and then in three invented variants written into gBattleMons
// (moves, stat stages, a pinch HP, abilities, burn, Foresight), each put back after.
// (2) Doubles: the pair battle against the route trainer, every battler against the other three, as it stands, with a spread-move
// set, and with battler 3 marked absent (the spread halving needs two foes present).
// Every computed cell is checked against a reference written here from pret's CalculateBaseDamage + AI_CalcDmg + TypeCalc (bench
// only), fed with gBattleMons and the ROM's own gBattleMoves and gTypeEffectiveness: the oracle's damage is the top roll and must be
// the reference's exactly, so the real hit (85..100 %) lies in the cell's min..max. A cell a held item, weather or a screen would
// change is counted as not modelled, not compared. Also checked: callback1 is the battle's again, the request block is zero
// (coop.ramcheck), gBattleMons and the globals the oracle borrows are unchanged, and the battle goes on to its end.
// The cycles one call costs (timer 2, 64-cycle ticks) are reported. COOP_DAMAGE_ORACLE_DUMP=<file.json> writes every compared cell
// (a private spike compares them with @smogon/calc).
// Invented memory setup: A's Pokémon (givePokemon), the variants' gBattleMons fields, the RNG seeds and battler 3's absent flag.
import { writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { Duo } from '../lib/duo.mjs';
import { KEY, ROOT } from '../lib/emu.mjs';
import { A, givePokemon, warpVia, walkIntoBattle, runFromBattle, inOverworld, BM } from '../lib/game.mjs';
import { sym, fn, K, PLACE, SPECIES, REC } from '../lib/addr.mjs';
import { route101Done } from './wild-pair-battle.mjs';
import { startBattle, strong, fightToEnd } from './pair-battle-switches.mjs';

export const title = 'damage oracle: the game\'s own damage matrix in singles and doubles matches the Gen 3 formula, and the battle goes on untouched';
export const unlocked = true;
export function skip() {
  if (!K.ORACLE) return `no damage oracle on ${REC.id} (vanilla Emerald and FireRed rev 0 only)`;
  return undefined;
}

// pret (bench only): struct BattlePokemon's fields, struct BattleMove (12 bytes in the ROM), the type chart's markers
const MON_BYTES = BM.bytes, BP = { atk: 2, def: 4, spe: 6, spa: 8, spd: 10, moves: BM.moves, stages: BM.stages, ability: 0x20, type1: 0x21, type2: 0x22,
  hp: BM.hp, level: 0x2A, maxHp: BM.maxHp, item: 0x2E, status1: 0x4C, status2: 0x50 };
const MOVE_BYTES = 12, TYPE_FORESIGHT = 0xFE, TYPE_ENDTABLE = 0xFF, TYPE_MYSTERY = 9, MOVE_TARGET_BOTH = 8, BATTLE_TYPE_DOUBLE = 1;
const STATUS1_BURN = 0x10, STATUS2_FORESIGHT = 0x20000000, EFFECT_EXPLOSION = 7, MOVE_STRUGGLE = 165;
const T = { NORMAL: 0, FIGHTING: 1, GROUND: 4, GHOST: 7, FIRE: 10, WATER: 11, GRASS: 12, ICE: 15, BUG: 6 };
const AB = { WONDER_GUARD: 25, LEVITATE: 26, HUGE_POWER: 37, THICK_FAT: 47, HUSTLE: 55, PLUS: 57, MINUS: 58, GUTS: 62, MARVEL_SCALE: 63,
  OVERGROW: 65, BLAZE: 66, TORRENT: 67, SWARM: 68, PURE_POWER: 74 };
const RATIO = [[10, 40], [10, 35], [10, 30], [10, 25], [10, 20], [10, 15], [10, 10], [15, 10], [20, 10], [25, 10], [30, 10], [35, 10], [40, 10]];
// moves (pret include/constants/moves.h, the same ids in both games)
const MV = { TACKLE: 33, BITE: 44, GROWL: 45, EMBER: 52, FLAMETHROWER: 53, SURF: 57, ICE_BEAM: 58, SEISMIC_TOSS: 69, RAZOR_LEAF: 75,
  THUNDERBOLT: 85, EARTHQUAKE: 89, EXPLOSION: 153, ROCK_SLIDE: 157, STRUGGLE: MOVE_STRUGGLE, SHADOW_BALL: 247, BRICK_BREAK: 280 };
const FRAME_CYCLES = 280896;
const SEEDS = [0x1234ABCD, 0x0BADF00D, 0x7E57C0DE];

const ORACLE_ADDR = K.ORACLE;
const SAVED = ['gBattleMoveDamage', 'gCurrentMove', 'gDynamicBasePower', 'gBattleMovePower', 'gLastUsedAbility', 'gCritMultiplier', 'gBattlerAttacker', 'gBattlerTarget'];
const SAVED_BYTES = { gBattleMoveDamage: 4, gCurrentMove: 2, gDynamicBasePower: 2, gBattleMovePower: 2 };

// ---- the reference (pret src/pokemon.c CalculateBaseDamage, src/battle_script_commands.c AI_CalcDmg, TypeCalc, ModulateDmgByType2)
function parseMon(buf, i) {
  const o = i * MON_BYTES, u16 = (k) => buf.readUInt16LE(o + k);
  return { species: u16(0), atk: u16(BP.atk), def: u16(BP.def), spe: u16(BP.spe), spa: u16(BP.spa), spd: u16(BP.spd),
    moves: [0, 1, 2, 3].map((s) => u16(BP.moves + s * 2)), stages: [...buf.subarray(o + BP.stages, o + BP.stages + 8)],
    ability: buf[o + BP.ability], type1: buf[o + BP.type1], type2: buf[o + BP.type2], hp: u16(BP.hp), level: buf[o + BP.level],
    maxHp: u16(BP.maxHp), item: u16(BP.item), status1: buf.readUInt32LE(o + BP.status1), status2: buf.readUInt32LE(o + BP.status2) };
}
const trunc = Math.trunc;
const stage = (v, s) => trunc((v * RATIO[s][0]) / RATIO[s][1]);
// the game's signed division by zero (a defense halved by Explosion and scaled to -6 can reach 0): measured on the ROM as a quotient
// of 0
const div = (a, b) => (b === 0 ? 0 : trunc(a / b));

function reference(ctx, a, t, moveId) {
  const m = ctx.move(moveId);
  if (m.power < 2) return { calc: false };
  const at = ctx.mons[a], df = ctx.mons[t];
  if (at.item || df.item) return { skip: 'held item' };
  if (ctx.side[t & 1] || ctx.weather) return { skip: 'screen or weather' };
  if (at.ability === AB.PLUS || at.ability === AB.MINUS) return { skip: 'Plus / Minus' };
  const type = m.type;
  let power = m.power, atk = at.atk, def = df.def, spa = at.spa, spd = df.spd;
  if (at.ability === AB.HUGE_POWER || at.ability === AB.PURE_POWER) atk *= 2;
  if (df.ability === AB.THICK_FAT && (type === T.FIRE || type === T.ICE)) spa = trunc(spa / 2);
  if (at.ability === AB.HUSTLE) atk = trunc((150 * atk) / 100);
  if (at.ability === AB.GUTS && at.status1) atk = trunc((150 * atk) / 100);
  if (df.ability === AB.MARVEL_SCALE && df.status1) def = trunc((150 * def) / 100);
  const pinch = at.hp <= trunc(at.maxHp / 3);
  for (const [ty, ab] of [[T.GRASS, AB.OVERGROW], [T.FIRE, AB.BLAZE], [T.WATER, AB.TORRENT], [T.BUG, AB.SWARM]]) {
    if (type === ty && at.ability === ab && pinch) power = trunc((150 * power) / 100);
  }
  if (m.effect === EFFECT_EXPLOSION) def = trunc(def / 2);
  const spread = ctx.double && m.target === MOVE_TARGET_BOTH && ctx.aliveDef(t) === 2;
  let dmg = 0;
  const lv = trunc((2 * at.level) / 5) + 2;
  if (type < TYPE_MYSTERY) {
    dmg = div(stage(atk, at.stages[1]) * power * lv, stage(def, df.stages[2]));
    dmg = trunc(dmg / 50);
    if ((at.status1 & STATUS1_BURN) && at.ability !== AB.GUTS) dmg = trunc(dmg / 2);
    if (spread) dmg = trunc(dmg / 2);
    if (dmg === 0) dmg = 1;
  }
  if (type === TYPE_MYSTERY) dmg = 0;
  if (type > TYPE_MYSTERY) {
    dmg = div(stage(spa, at.stages[4]) * power * lv, stage(spd, df.stages[5]));
    dmg = trunc(dmg / 50);
    if (spread) dmg = trunc(dmg / 2);
  }
  dmg += 2;
  // TypeCalc
  let flags = 0;
  if (moveId === MOVE_STRUGGLE) return { calc: true, dmg, flags, spread };
  if (at.type1 === type || at.type2 === type) dmg = trunc((dmg * 15) / 10);
  const mod = (mult) => {
    dmg = trunc((dmg * mult) / 10);
    if (dmg === 0 && mult !== 0) dmg = 1;
    if (mult === 0) flags = (flags | 8) & ~6;
    else if (mult === 5 && !(flags & 0x29)) flags = flags & 2 ? flags & ~2 : flags | 4;
    else if (mult === 20 && !(flags & 0x29)) flags = flags & 4 ? flags & ~4 : flags | 2;
  };
  if (df.ability === AB.LEVITATE && type === T.GROUND) flags |= 1 | 8;
  else {
    for (const [ty, dt, mult] of ctx.chart) {
      if (ty === TYPE_FORESIGHT) { if (df.status2 & STATUS2_FORESIGHT) break; continue; }
      if (ty !== type) continue;
      if (dt === df.type1) mod(mult);
      if (dt === df.type2 && df.type1 !== df.type2) mod(mult);
    }
  }
  // AttacksThisTurn is 2 for every move this scenario uses (none charges a turn)
  if (df.ability === AB.WONDER_GUARD && !(flags & 1) && (!(flags & 2) || (flags & 6) === 6) && m.power) flags |= 1;
  return { calc: true, dmg, flags, spread };
}

async function context(e) {
  const chart = [], raw = await e.rr(sym('gTypeEffectiveness'), 3 * 130);
  for (let i = 0; raw[i] !== TYPE_ENDTABLE; i += 3) chart.push([raw[i], raw[i + 1], raw[i + 2]]);
  const moves = new Map();
  const ctx = { chart, mons: [], side: [], weather: 0, double: false, absent: 0 };
  ctx.load = async () => {
    const buf = await e.rr(A.gBattleMons, 4 * MON_BYTES);
    ctx.mons = [0, 1, 2, 3].map((i) => parseMon(buf, i));
    ctx.side = [await e.r16(sym('gSideStatuses')), await e.r16(sym('gSideStatuses') + 2)];
    ctx.weather = await e.r16(sym('gBattleWeather'));
    ctx.double = ((await e.r32(sym('gBattleTypeFlags'))) & BATTLE_TYPE_DOUBLE) !== 0;
    ctx.absent = await e.r8(sym('gAbsentBattlerFlags'));
    for (const mon of ctx.mons) for (const id of mon.moves) if (!moves.has(id)) {
      const b = await e.rr(sym('gBattleMoves') + id * MOVE_BYTES, MOVE_BYTES);
      moves.set(id, { effect: b[0], power: b[1], type: b[2], target: b[6] });
    }
  };
  ctx.move = (id) => moves.get(id);
  // CountAliveMonsInBattle(BATTLE_ALIVE_DEF_SIDE): the battlers on the target's side not absent (GetBattlerSide = position & 1)
  ctx.aliveDef = (t) => [0, 1, 2, 3].filter((i) => (i & 1) === (t & 1) && !(ctx.absent & (1 << i))).length;
  return ctx;
}

// ---- the oracle, driven through lib/aiplus.lua one frame at a time
// lib/aiplus.lua is not one coop_main.lua loads (nothing in play asks the oracle), and an eval's require looks beside the eval file:
// it is loaded by path once; the data modules it requires are the ones the client already loaded for this ROM
const AIPLUS = join(ROOT, 'lua', 'lib', 'aiplus.lua');
const LUA_START = (jobs) => `local ai = package.loaded["lib.aiplus"] or dofile(${JSON.stringify(AIPLUS)})
package.loaded["lib.aiplus"] = ai
DAMAGE_ORACLE_ORACLE = DAMAGE_ORACLE_ORACLE or ai.new(ai.emu_mem())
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

const diff = (a, b) => Object.keys(a).filter((k) => a[k] !== b[k]).map((k) => `${k} ${a[k]}->${b[k]}`).join(', ');
async function readSaved(e) {
  const out = {};
  for (const n of SAVED) {
    const w = SAVED_BYTES[n] ?? 1;
    out[n] = w === 4 ? await e.r32(A[n]) : w === 2 ? await e.r16(A[n]) : await e.r8(A[n]);
  }
  return out;
}

// Reads one matrix: jobs [[attacker, target mask]...]. Returns { cells, ticks: [per call], frames, err, cb1Back, blockZero, monsSame, savedSame }
// The battle's own code also writes those globals while it is busy: the opponents' AI runs Cmd_if_can_faint's AI_CalcDmg when it
// chooses (measured under the first doubles matrix: gBattleMoveDamage, gCurrentMove, gCritMultiplier, gBattlerAttacker 1 and
// gBattlerTarget 0 moved on FireRed, two of them on Emerald). Wait until the opponents' choices are in (gBattleCommunication[b],
// as pair-battle-switches's pinTargets) and the globals hold still for 30 frames, so a difference after the oracle's frames is the oracle's.
const BATTLE_COMM = sym('gBattleCommunication'), CHOICE_IN = [K.STATE_WAIT_ACTION_CONFIRMED_STANDBY, K.STATE_WAIT_ACTION_CONFIRMED];
async function settle(d, e, foes) {
  for (let i = 0; i < 40; i++) {
    const a = await readSaved(e);
    await d.step(30);
    let chosen = true;
    for (const b of foes) if (!CHOICE_IN.includes(await e.r8(BATTLE_COMM + b))) chosen = false;
    if (chosen && !diff(a, await readSaved(e))) return true;
  }
  return false;
}

async function matrix(d, e, jobs, foes) {
  const still = await settle(d, e, foes);
  const cb1 = await e.r32(A.gMain), mons0 = await e.rr(A.gBattleMons, 4 * MON_BYTES), saved0 = await readSaved(e);
  const st = await e.lua(LUA_START(jobs));
  if (st !== 'ok') return { err: st };
  let res = 'wait', frames = 0;
  for (; frames < 60 && res === 'wait'; frames++) {
    res = await e.lua(LUA_STEP);
    if (res === 'wait') await d.step(1);
  }
  if (res === 'wait' || res.startsWith('ERR')) return { err: res === 'wait' ? 'no reply in 60 frames' : res };
  const cells = [], ticks = new Map();
  for (const row of res.split(';')) {
    const [att, t, s, move, dmg, flags, calc, min, max, tk] = row.split(':').map(Number);
    cells.push({ att, t, s, move, dmg, flags, calc: calc === 1, min, max });
    ticks.set(att, tk);
  }
  const block = await e.rr(ORACLE_ADDR, 0x40);
  return { cells, ticks: [...ticks.values()], frames, cb1Back: (await e.r32(A.gMain)) === cb1, blockZero: block.every((b) => b === 0),
    monsSame: Buffer.compare(mons0, await e.rr(A.gBattleMons, 4 * MON_BYTES)) === 0,
    savedDiff: diff(saved0, await readSaved(e)) || (still ? '' : 'the battle never held still'), cb1 };
}

// Compares a matrix with the reference: only the cells the jobs asked for (attacker, target in its mask)
function compare(ctx, m, jobs, tag, dump) {
  const out = { compared: 0, ok: 0, bad: [], skipped: {} };
  const masks = new Map(jobs);
  for (const c of m.cells) {
    if (!((masks.get(c.att) ?? 0) & (1 << c.t))) continue;
    const want = reference(ctx, c.att, c.t, c.move);
    if (!want.calc) {
      if (c.calc) out.bad.push(`${tag} ${c.att}>${c.t} move ${c.move}: computed, the reference says power < 2`);
      continue;
    }
    if (want.skip) { out.skipped[want.skip] = (out.skipped[want.skip] ?? 0) + 1; continue; }
    out.compared++;
    const top = Math.min(want.dmg, 0xFFFF), lo = top ? Math.max(1, trunc((top * 85) / 100)) : 0;
    if (c.calc && c.dmg === top && c.flags === want.flags && c.max === top && c.min === lo) out.ok++;
    else out.bad.push(`${tag} ${c.att}>${c.t} move ${c.move}: oracle ${c.calc ? '' : 'NOT computed '}${c.dmg} (${c.min}..${c.max}) flags ${c.flags}, reference ${top} flags ${want.flags}`);
    if (dump) {
      dump.push({ game: REC.id, tag, attacker: c.att, target: c.t, move: c.move, moveType: ctx.move(c.move).type, double: ctx.double, spread: want.spread,
        att: ctx.mons[c.att], def: ctx.mons[c.t], oracle: { dmg: c.dmg, min: c.min, max: c.max, flags: c.flags }, reference: { dmg: top, flags: want.flags } });
    }
  }
  return out;
}

// gBattleMons fields written for a variant: { battler: { moves, stages: { index: value }, ability, hpThird, status1, status2 } }
async function mutate(e, spec) {
  for (const [b, f] of Object.entries(spec)) {
    const base = A.gBattleMons + Number(b) * MON_BYTES;
    if (f.moves) for (let s = 0; s < 4; s++) await e.w16(base + BP.moves + s * 2, f.moves[s] ?? 0);
    for (const [i, v] of Object.entries(f.stages ?? {})) await e.w8(base + BP.stages + Number(i), v);
    if (f.ability !== undefined) await e.w8(base + BP.ability, f.ability);
    if (f.hpThird) await e.w16(base + BP.hp, Math.max(1, trunc((await e.r16(base + BP.maxHp)) / 3)));
    if (f.status1 !== undefined) await e.w32(base + BP.status1, f.status1);
    if (f.status2 !== undefined) await e.w32(base + BP.status2, f.status2);
  }
}

function tally(t, label, m, cmp, all) {
  const calls = m.ticks.filter((k) => k >= 0);
  all.calls.push(...calls);
  all.cells += m.cells.filter((c) => c.calc).length;
  all.compared += cmp.compared; all.ok += cmp.ok; all.bad.push(...cmp.bad);
  for (const [k, v] of Object.entries(cmp.skipped)) all.skipped[k] = (all.skipped[k] ?? 0) + v;
  t.check(`${label}: the oracle answered every attacker; callback1 is the battle's again and the request block is zero`,
    m.cb1Back && m.blockZero && calls.length === m.ticks.length, `${m.ticks.length} calls in ${m.frames} frames, ticks ${m.ticks.join('/')}, cb1Back ${m.cb1Back}, blockZero ${m.blockZero}`);
  t.check(`${label}: gBattleMons and the globals the oracle borrows are unchanged`, m.monsSame && !m.savedDiff, `mons ${m.monsSame}, globals ${m.savedDiff || 'same'}`);
  t.check(`${label}: every computed cell is the reference's top roll with its flags (${cmp.compared} compared)`, cmp.compared > 0 && cmp.bad.length === 0,
    cmp.bad.slice(0, 4).join(' | ') + (Object.keys(cmp.skipped).length ? ` skipped ${JSON.stringify(cmp.skipped)}` : ''));
}

async function waitMenu(d, e) {
  const CTRL = sym('gBattlerControllerFuncs'), CHOOSE = fn('HandleInputChooseAction#1');
  for (let i = 0; i < 150 && (await e.r32(CTRL)) !== CHOOSE; i++) { await e.press(KEY.A, 4, 4); await d.step(16); }
  return (await e.r32(CTRL)) === CHOOSE;
}

async function run(d, e, ctx, t, label, jobs, spec, all, dump) {
  const before = spec ? await e.rr(A.gBattleMons, 4 * MON_BYTES) : null;
  if (spec) await mutate(e, spec);
  await ctx.load();
  const m = await matrix(d, e, jobs, ctx.double ? [1, 3] : [1]);
  if (before) for (let i = 0; i < before.length; i += 4) await e.w32(A.gBattleMons + i, before.readUInt32LE(i));
  if (m.err) { t.check(`${label}: the oracle answered`, false, m.err); return; }
  tally(t, label, m, compare(ctx, m, jobs, label, dump), all);
}

export default async function (t, states) {
  const dump = process.env.COOP_DAMAGE_ORACLE_DUMP ? [] : null;
  const all = { calls: [], cells: 0, compared: 0, ok: 0, bad: [], skipped: {} };

  // ---- (1) singles: three seeded wild battles
  {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect(); await d.step(60);
      const { MARSHTOMP } = SPECIES;
      await givePokemon(d.A, { species: MARSHTOMP, level: 30, exp: 20000, hp: 90, stat: 60,
        moves: [[MV.SURF, 15], [MV.BRICK_BREAK, 15], [MV.SHADOW_BALL, 15], [MV.GROWL, 40]] });
      t.note('invented setup: A\'s lead is a level 30 Marshtomp (Surf, Brick Break, Shadow Ball, Growl); the RNG seeded before each walk; the variants\' gBattleMons fields');
      await route101Done(d.A); await route101Done(d.B);
      await warpVia(d.A, PLACE.grass.group, PLACE.grass.map, PLACE.grass.x, PLACE.grass.y, { adv: (n) => d.step(n) });
      const ctx = await context(d.A);
      for (const [n, seed] of SEEDS.entries()) {
        await d.A.w32(sym('gRngValue'), seed);
        const met = await walkIntoBattle(d.A, { maxLegs: 80 });
        const menu = met && (await waitMenu(d, d.A));
        const wild = menu ? (await d.A.r16(A.gBattleMons + MON_BYTES)) : 0;
        t.check(`(1) battle ${n + 1} (seed 0x${seed.toString(16)}): a wild battle, at the action menu`, menu && wild > 0, `met ${met}, menu ${menu}, wild species ${wild}`);
        if (!menu) break;
        const jobs = [[0, 0b10], [1, 0b01]];
        const L = `(1) battle ${n + 1}`;
        await run(d, d.A, ctx, t, `${L} as it stands`, jobs, null, all, dump);
        await run(d, d.A, ctx, t, `${L} stages and pinch`, jobs, {
          0: { moves: [MV.SURF, MV.TACKLE, MV.BITE, MV.SEISMIC_TOSS], stages: { 1: 8, 4: 5 }, hpThird: true, ability: AB.TORRENT },
          1: { stages: { 2: 5, 5: 7 }, moves: [MV.EMBER, MV.RAZOR_LEAF, MV.TACKLE, MV.GROWL], hpThird: true, ability: [AB.BLAZE, AB.OVERGROW, AB.SWARM][n] } }, all, dump);
        await run(d, d.A, ctx, t, `${L} abilities`, jobs, {
          0: { moves: [MV.EARTHQUAKE, MV.SHADOW_BALL, MV.BRICK_BREAK, MV.STRUGGLE], ability: AB.HUGE_POWER, status2: STATUS2_FORESIGHT },
          1: { moves: [MV.FLAMETHROWER, MV.ICE_BEAM, MV.EARTHQUAKE, MV.EXPLOSION], ability: [AB.LEVITATE, AB.WONDER_GUARD, AB.THICK_FAT][n], status1: STATUS1_BURN } }, all, dump);
        await run(d, d.A, ctx, t, `${L} burn, Guts, Hustle, Marvel Scale`, jobs, {
          0: { moves: [MV.TACKLE, MV.BRICK_BREAK, MV.THUNDERBOLT, MV.EXPLOSION], ability: [AB.GUTS, AB.HUSTLE, AB.GUTS][n], status1: STATUS1_BURN, stages: { 1: 12 } },
          1: { moves: [MV.TACKLE, MV.SHADOW_BALL, MV.BITE, MV.SURF], ability: AB.MARVEL_SCALE, status1: [STATUS1_BURN, 0, 0x8][n], stages: { 2: 0, 1: 0 } } }, all, dump);
        const ran = await runFromBattle(d.A);
        t.check(`${L}: the battle goes on and the player runs back to the field`, ran && (await inOverworld(d.A)), `ran ${ran}`);
        if (!ran) break;
        await d.step(30);
      }
    } finally { await d.close(); }
  }

  // ---- (2) doubles: the pair battle against the route trainer
  if (PLACE.pairWhy) t.note(`(2) doubles: no pair battle on this game yet: ${PLACE.pairWhy}`);
  else {
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      const { GROVYLE, MARSHTOMP } = SPECIES;
      await givePokemon(d.A, strong(GROVYLE, [[MV.GROWL, 40], [MV.TACKLE, 35], [MV.RAZOR_LEAF, 25], [MV.BITE, 25]]));
      await givePokemon(d.B, strong(MARSHTOMP, [[MV.GROWL, 40], [MV.TACKLE, 35], [MV.SURF, 15], [MV.EARTHQUAKE, 10]]));
      t.note('invented setup: A with a level 50 Grovyle, B with a level 50 Marshtomp; the variants\' gBattleMons fields and battler 3\'s absent flag');
      const ok = await startBattle(d);
      const ctx = await context(d.A);
      const dbl = ((await d.A.r32(sym('gBattleTypeFlags'))) & BATTLE_TYPE_DOUBLE) !== 0;
      t.check('(2) in the pair battle, a double battle, at the turn selection', ok && dbl, `started ${ok}, double ${dbl}`);
      if (ok) {
        const jobs = [0, 1, 2, 3].map((a) => [a, 0xF & ~(1 << a)]);
        await run(d, d.A, ctx, t, '(2) as it stands', jobs, null, all, dump);
        const spreadSet = { 0: { moves: [MV.SURF, MV.ROCK_SLIDE, MV.EARTHQUAKE, MV.EXPLOSION] }, 1: { moves: [MV.ROCK_SLIDE, MV.SURF, MV.SHADOW_BALL, MV.GROWL] } };
        await run(d, d.A, ctx, t, '(2) spread moves', jobs, spreadSet, all, dump);
        const ABSENT = sym('gAbsentBattlerFlags'), absent0 = await d.A.r8(ABSENT);
        await d.A.w8(ABSENT, absent0 | 0x8);
        await run(d, d.A, ctx, t, '(2) spread moves, battler 3 absent', jobs, spreadSet, all, dump);
        await d.A.w8(ABSENT, absent0);
        const n = await fightToEnd(d);
        t.check('(2) the pair battle goes on to its end, both back on the field', (await inOverworld(d.A)) && (await inOverworld(d.B)), `${n} rounds`);
      }
    } finally { await d.close(); }
  }

  // ---- the totals and the cost
  const calls = all.calls, mean = calls.length ? calls.reduce((s, k) => s + k, 0) / calls.length : 0;
  const cyc = (k) => k * 64;
  t.check(`every computed cell matched the reference (${all.ok} of ${all.compared}; not modelled ${JSON.stringify(all.skipped)})`, all.compared > 0 && all.ok === all.compared,
    all.bad.slice(0, 6).join(' | '));
  t.check('the cost of a call was measured (timer 2 was free every time)', calls.length > 0, `${calls.length} calls`);
  if (calls.length) {
    t.note(`cost per call (one attacker, up to 16 cells): ${cyc(Math.min(...calls))}..${cyc(Math.max(...calls))} cycles, mean ${Math.round(cyc(mean))} `
      + `(${((cyc(mean) / FRAME_CYCLES) * 100).toFixed(1)} % of a frame); ${all.cells} computed cells in ${calls.length} calls, about ${Math.round(cyc(calls.reduce((s, k) => s + k, 0)) / Math.max(1, all.cells))} cycles per cell`);
  }
  if (dump) { writeFileSync(process.env.COOP_DAMAGE_ORACLE_DUMP, JSON.stringify(dump, null, 1)); t.note(`${dump.length} cells written to ${process.env.COOP_DAMAGE_ORACLE_DUMP}`); }
}
