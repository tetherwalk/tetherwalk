// SPDX-License-Identifier: GPL-3.0-or-later

// balance-leader-ai: the AI of a leader who battles the pair alone (2v2 with his full team, pairs.lua kind 4), turn by
// turn, against the game's own double battle. At every turn, once each opponent's choice is in (gBattleCommunication), the
// master (A) reads what the AI chose: the action (gChosenActionByBattler), the move (gBattleStruct chosenMovePositions into
// gBattleMons' moves), its target (gBattleStruct moveTarget) and the move's target kind (gBattleMoves), with the HP of the four
// battlers and gAbsentBattlerFlags; and the AI flags in force (gBattleResources->ai, struct AI_ThinkingStruct aiFlags +0x0C).
// On the second turn B's Pokémon is left at 1 HP, so the AI meets a fainted, then absent, target: B has no other Pokémon.
// Per battle: the flags; single-target moves at a fainted or absent battler; damaging single-target moves at its own ally; spread
// moves (both foes, or foes and ally); each opponent that faints is followed by a living one of its own half; a clean end (both
// won, back in the world, within the press limit).
// (0) the route pair (Calvin + Rick; Ben + Colton): the flags a plain trainer pair runs with, against the trainers' table
// (1) each lone leader of PLACE.aiLeaders (Emerald: Wattson, Flannery, Juan; FireRed: Koga) against the pair
// (2) Emerald: Tate & Liza, the game's own double battle, met by A alone with two Pokémon (the vanilla reference)
// (3), (4) Emerald, the route pair with trainer_ai "smart" and "random": the setting reaches the pair battle
// Emerald ("own flags + doubles"): the stub's ai_setup gives each opponent its own trainer's flags
// plus AI_SCRIPT_DOUBLE_BATTLE (0x80). A per-frame recorder in the master reads sBattler_AI and the flags in force, so every turn
// shows which battler ran with which flags; in (0) the second trainer's table flags are set to 0x3 so the two halves differ.
// Reference (pret, read only): BattleAI_SetupAIData (Emerald: a FRONTIER battle, which the pair battle is, runs CHECK_BAD_MOVE,
// CHECK_VIABILITY and TRY_TO_FAINT whatever the trainer's flags, then AI_SCRIPT_DOUBLE_BATTLE for any double battle; FireRed:
// each battler's own trainer's flags through the stub's ai_setup, and a random target on the players' side), and
// ChooseMoveOrAction_Doubles (Emerald scores every living target but itself).
// Invented memory setup (it does not exist in the game): each player's own level 50 Pokémon (Growl, Tackle), accuracy, Defense and
// Sp. Def +6, Attack +6 from the third turn, A's Pokémon healed every turn, the warps, B's 1 HP.
// The expansion engine: a record whose data locate BattleAI_SetupFlags runs its own variant at
// the end of this file: the stub's ai_setup (patches/games/expansion_ai.c) gives each opponent its shown trainer's flags at the
// battle's start, and a per-frame recorder reads both opponents' flags in force (struct AI_ThinkingStruct aiFlags[1] and [3]).
// (0) the route pair with the second trainer's table flags set to 0x3 (invented); (3), (4) trainer_ai "smart" and "random". Its
// tables (moves, choices) are another program's, so the turn-by-turn reading of the Gen 3 AI is not made there. Another
// expansion record whose data do not locate it skips. An expansion hack is pinned and runs the same variant.
// Single sections: COOP_P79=0,1,2,3,4; COOP_BALANCE_LEADER_AI_LEADERS=Wattson,Juan
export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, BM, giveOwn, inOverworld, pos } from '../lib/game.mjs';
import { sym, PLACE, K, REC } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';
import { look } from '../lib/bot.mjs';
import { startBattle, waitTurn, turnSelect, strong, pairState, fightToEnd, ACTION_CURSOR, MOVE_CURSOR, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { last } from './wild-pair-battle.mjs';

export const title = 'the AI of a lone leader against the pair, turn by turn: flags, targets, spread moves, replacements, clean end; the game\'s own double battle beside it';
// an expansion record with the stub's ai_setup (its data locate BattleAI_SetupFlags, the hack tool): the variant below
const XAI = REC.engine === 'expansion' && A.BattleAI_SetupFlags !== undefined;
export const skip = () => (REC.engine === 'expansion' && !XAI ? `${REC.id} runs the expansion engine, whose battle AI is another program; balance-leader-ai reads the Gen 3 AI (its data do not locate BattleAI_SetupFlags for the stub's ai_setup yet)` : null);

const MV = [[GROWL, 40], [TACKLE, 35]];
const MINE = PLACE.evolve.from, THEIRS = PLACE.evolveB.from;
// the expansion records do not carry the Gen 3 battle tables: there the scenario is skipped and these stay 0 (no lookup at import)
const S = (name) => (skip() || XAI ? 0 : sym(name));
const COMM = S('gBattleCommunication'), STRUCT = S('gBattleStruct'), ABSENT = S('gAbsentBattlerFlags');
const MOVES = S('gBattleMoves'), TRAINERS = S('gTrainers');
const ACTION = S('gChosenActionByBattler'), RESOURCES = S('gBattleResources'), INDEXES = S('gBattlerPartyIndexes');
// Emerald (every language): the stub's per-battler flags; FireRed keeps its own ai_setup
const EMERALD = /^BPE/.test(REC.gameCode) && !skip() && !XAI;
const AI_BATTLER = EMERALD ? sym('sBattler_AI') : 0;
const CHOICE_IN = [K.STATE_WAIT_ACTION_CONFIRMED_STANDBY, K.STATE_WAIT_ACTION_CONFIRMED];
// struct BattleStruct: moveTarget[4] at +0x0c, chosenMovePositions[4] at +0x80 (pokeemerald and pokefirered alike)
const MOVE_TARGET = K.BS_MOVE_TARGET ?? 0x0c, MOVE_POS = K.BS_CHOSEN_MOVE_POS ?? 0x80;
// struct BattleResources: ai at +0x14; struct AI_ThinkingStruct: aiFlags at +0x0c; struct Trainer (40 bytes): aiFlags at +28
const RES_AI = 0x14, AI_FLAGS = 0x0c, TRAINER_BYTES = K.TRAINER_SIZE ?? 0x28, TRAINER_AI = 28;
// struct BattleMove (12 bytes): power +1, target +6; MOVE_TARGET_BOTH 0x08, MOVE_TARGET_FOES_AND_ALLY 0x20
const MOVE_BYTES = 12, SELECTED = 0, BOTH = 0x08, FOES_AND_ALLY = 0x20;
// struct BattlePokemon: attack, defense, speed, spAttack, spDefense (u16 each) at +0x02, level at +0x2A (pokeemerald and pokefirered)
const STATS = K.BM_STATS ?? 0x02, LEVEL = K.BM_LEVEL ?? 0x2a;
const ACTIONS = ['move', 'item', 'switch'];
const hex = (v) => `0x${(v >>> 0).toString(16)}`;

async function moveInfo(e, move) {
  const b = await e.rr(MOVES + move * MOVE_BYTES, MOVE_BYTES);
  return { power: b[1], kind: b[6] };
}
const tableFlags = async (e, id) => e.r32(TRAINERS + id * TRAINER_BYTES + TRAINER_AI);
const box = (e, f) => e.lua(`return tostring(coop.client.box:${f})`).then(Number);
// invented: a trainer's table flags in the master's ROM copy (cart0, in memory; the .gba is not touched)
const setTableFlags = (e, id, v) => e.lua(`emu.memory.cart0:write32(${TRAINERS + id * TRAINER_BYTES + TRAINER_AI - 0x08000000}, ${v}); return "ok"`);

// Every frame in the master (A): "battler:flags" each time sBattler_AI or the flags in force change (0 = not set up yet), with the
// PC and the frame. The AI is set up and runs inside one frame, so the end of the frame holds the last battler set up; a turn shows
// one or both. A frame can end inside BattleAI_SetupAIData itself: sBattler_AI is already set and the Frontier branch has
// stored 0x7, but the doubles bit and the stub's ai_setup have not run yet (a window of about a dozen instructions). Such a record
// is gone one frame later (same battler, other flags): recorded() drops it from the check and keeps it apart, with its PC.
const recLua = () => `
if not p79 then
  p79 = { log = {} }
  callbacks:add("frame", function()
    local r = emu:read32(${RESOURCES})
    if r < 0x02000000 or r >= 0x02040000 then return end
    local ai = emu:read32(r + ${RES_AI})
    if ai < 0x02000000 or ai >= 0x02040000 then return end
    local f = emu:read32(ai + ${AI_FLAGS})
    if f == 0 then return end
    local s = string.format("%d:%x", emu:read8(${AI_BATTLER}), f)
    if s ~= p79.last and #p79.log < 4000 then p79.log[#p79.log + 1] = s .. string.format("@%s/%d", tostring(emu:readRegister("pc")), emu:currentFrame()); p79.last = s end
  end)
end
p79.log, p79.last = {}, nil
return "ok"`;
async function recorded(e) {
  const out = [];
  for (let i = 1; ; i += 40) {
    const s = await e.lua(`local o = {}; for k = ${i}, math.min(${i + 39}, #p79.log) do o[#o + 1] = p79.log[k] end; return table.concat(o, "|")`);
    if (s === '') break;
    out.push(...s.split('|'));
  }
  const all = out.map((x) => x.split(/[:@/]/)).map(([b, f, pc, fr]) => ({ b: Number(b), flags: parseInt(f, 16), pc: Number(pc), frame: Number(fr) }));
  const mid = (r, i) => { const n = all[i + 1]; return n !== undefined && n.b === r.b && n.flags !== r.flags && n.frame === r.frame + 1; };
  const rec = all.filter((r, i) => !mid(r, i));
  rec.mid = all.filter(mid);
  return rec;
}
// Each opponent's flags against what it should run: its own shown trainer's table flags plus 0x80 (want: { 1: v, 3: v })
function perBattler(rec, want) {
  const seen = { 1: new Set(), 3: new Set() };
  for (const r of rec) if (seen[r.b]) seen[r.b].add(r.flags);
  const ok = [1, 3].every((b) => seen[b].size > 0 && [...seen[b]].every((v) => v === want[b]));
  const mid = rec.mid?.length ? `; read mid-setup, not counted: ${rec.mid.map((r) => `${r.b}:${hex(r.flags)} at pc ${hex(r.pc)} f${r.frame}`).join(' ')}` : '';
  return { ok, text: [1, 3].map((b) => `battler ${b} ${[...seen[b]].map(hex).join(',') || 'none'} (want ${hex(want[b])})`).join(', ') + mid };
}
// the shown trainers of the battle (mailbox PB_SHOW_A, PB_SHOW_B): battler 1 is A's half, battler 3 B's
async function wantFlags(d) {
  const a = await box(d.A, 'u16("PB_SHOW_A")'), b = await box(d.A, 'u16("PB_SHOW_B")');
  return { a, b, want: { 1: ((await tableFlags(d.A, a)) | 0x80) >>> 0, 3: ((await tableFlags(d.A, b)) | 0x80) >>> 0 } };
}

// Called every round of the fight while A is in battle: one record per opponent and turn, once all of its choices are in
function watcher(d, { hurtB = true } = {}) {
  const st = { open: true, turn: 0, log: [], swaps: [], seen: null, hurt: false };
  const e = d.A;
  st.levelUps = []; let mine = null;
  st.each = async () => {
    if (!(await turnSelect(d))) { st.open = true; return; }
    const absent = await e.r8(ABSENT);
    const mons = await e.rr(A.gBattleMons, 4 * BM.bytes);
    const hp = [0, 1, 2, 3].map((b) => mons.readUInt16LE(b * BM.bytes + BM.hp));
    const idx = await e.rr(INDEXES, 8);
    const at = [0, 1, 2, 3].map((b) => idx.readUInt16LE(b * 2));
    // an opponent whose party index changed since the last turn: who came in, for a fainted or a switched one
    if (st.seen) for (const b of [1, 3]) if (at[b] !== st.seen.at[b] && !(absent & (1 << b)))
      st.swaps.push({ turn: st.turn + 1, b, from: st.seen.at[b], fromHp: st.seen.hp[b], to: at[b], toHp: hp[b], other: at[b ^ 2] });
    st.seen = { at, hp };
    if (!st.open) return;
    const opp = [1, 3].filter((b) => !(absent & (1 << b)));
    for (const b of opp) if (!CHOICE_IN.includes(await e.r8(COMM + b))) return;
    st.open = false; st.turn++;
    const ai = await e.r32((await e.r32(RESOURCES)) + RES_AI);
    const flags = await e.r32(ai + AI_FLAGS);
    const bs = await e.r32(STRUCT);
    for (const b of opp) {
      const act = await e.r8(ACTION + b), pos = await e.r8(bs + MOVE_POS + b), target = await e.r8(bs + MOVE_TARGET + b);
      const move = act === 0 ? mons.readUInt16LE(b * BM.bytes + BM.moves + 2 * (pos & 3)) : 0;
      const info = move ? await moveInfo(e, move) : { power: 0, kind: -1 };
      st.log.push({ turn: st.turn, b, act, pos, move, target, ...info, hp, absent, flags, species: mons.readUInt16LE(b * BM.bytes) });
    }
    // the players' moves land (accuracy +6, as pair-battle-switches's enemyMoves) and they last (Defense and Sp. Def +6: Juan's level 46 team
    // beats two plain level 50 Tacklers), and from the third turn on they hit hard (Attack +6: his Whiscash outlasts Tackle);
    // A's Pokémon back to full HP every turn (critical hits ignore the Defense stages); B's Pokémon at 1 HP once, on the second turn
    for (const b of [0, 2]) for (const s of st.turn >= 3 ? [1, 2, 5, 6] : [2, 5, 6]) await e.w8(A.gBattleMons + b * BM.bytes + BM.stages + s, 12);
    mine ??= [0, 2].map((b) => ({ lv: mons[b * BM.bytes + LEVEL], stats: mons.subarray(b * BM.bytes + STATS, b * BM.bytes + STATS + 10), max: mons.readUInt16LE(b * BM.bytes + BM.maxHp) }));
    for (const [i, b] of [[0, 0], [1, 2]]) {
      if (hp[b] === 0 || mons[b * BM.bytes + LEVEL] === mine[i].lv) continue;
      st.levelUps.push(`t${st.turn} battler ${b} level ${mine[i].lv}->${mons[b * BM.bytes + LEVEL]}, max HP ${mons.readUInt16LE(b * BM.bytes + BM.maxHp)}`);
      for (let k = 0; k < 10; k += 2) await e.w16(A.gBattleMons + b * BM.bytes + STATS + k, mine[i].stats.readUInt16LE(k));
      await e.w16(A.gBattleMons + b * BM.bytes + BM.maxHp, mine[i].max);
      await e.w8(A.gBattleMons + b * BM.bytes + LEVEL, mine[i].lv);
    }
    if (hp[0] > 0) await e.w16(A.gBattleMons + BM.hp, mine[0].max);
    if (hurtB && st.turn === 2 && !st.hurt && hp[2] > 1 && !(absent & 4)) { await e.w16(A.gBattleMons + 2 * BM.bytes + BM.hp, 1); st.hurt = true; }
  };
  return st;
}

// What a battle's records say
function judge(st) {
  const moves = st.log.filter((r) => r.act === 0 && r.move);
  const gone = (r, x) => r.hp[x] === 0 || (r.absent & (1 << x));
  const invalid = moves.filter((r) => r.kind === SELECTED && gone(r, r.target));
  const ally = moves.filter((r) => r.kind === SELECTED && r.power > 0 && r.target === (r.b ^ 2));
  const spread = moves.filter((r) => r.kind === BOTH || r.kind === FOES_AND_ALLY);
  const hitsAlly = spread.filter((r) => r.kind === FOES_AND_ALLY && !gone(r, r.b ^ 2));
  const afterB = moves.filter((r) => r.kind === SELECTED && r.turn > 2 && gone(r, 2));
  const switches = st.log.filter((r) => r.act === 2);
  const badSwap = st.swaps.filter((s) => s.toHp === 0 || s.to === s.other);
  const flags = [...new Set(st.log.map((r) => hex(r.flags)))];
  return { moves, invalid, ally, spread, hitsAlly, afterB, switches, badSwap, flags };
}
const brief = (r) => `t${r.turn} b${r.b} ${ACTIONS[r.act] ?? r.act}${r.move ? ` move ${r.move} (power ${r.power}, kind ${hex(r.kind)})` : ''} -> ${r.target} [hp ${r.hp.join('/')}]`;
const summary = (j, st) => `${st.turn} turns, ${j.moves.length} moves chosen; flags ${j.flags.join(',')}; at a fainted or absent target ${j.invalid.length}; `
  + `damaging at its ally ${j.ally.length}; spread ${j.spread.length} (${j.hitsAlly.length} also hitting a living ally); switches ${j.switches.length}; `
  + `replacements ${st.swaps.map((s) => `t${s.turn} b${s.b} ${s.from}(${s.fromHp} HP)->${s.to}(${s.toHp} HP)`).join(' ') || 'none'}`;

// after a battle the defeated trainer's script still holds the field for a moment: A in whoever is not free yet
async function settle(d) {
  for (let i = 0; i < 200; i++) {
    const fa = (await look(d.A)).free, fb = (await look(d.B)).free;
    if (fa && fb) return i;
    if (!fa) await d.A.keys(KEY.A);
    if (!fb) await d.B.keys(KEY.A);
    await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
  }
  return -1;
}
// (Juan's intro runs to five pages: up to 200 presses)
// A leader whose script is a shared story scene (L.lockStep, a game's Leader T, as in leader-alone-vs-pair) runs in both games: B answers its
// own lines too (both), so its game asks for the same pair battle
async function talkUp(d, e, both = false) {
  await e.press(KEY.UP, 4, 4); await d.step(20);
  for (let i = 0; i < 200 && (await inOverworld(e)) && (await pairState(e)) === 'nil'; i++) { await e.press(KEY.A, 4, 4); await bPress(d, both); await d.step(14); }
}
const bPress = async (d, both) => { if (both && (await pairState(d.B)) === 'nil') await d.B.press(KEY.A, 4, 4); };
// the fight from its first turn, the opponents with their own moves; the players' cursors on Tackle (on Growl while st.turn,
// the turn whose AI choices are in, is at most `growl`). pair-battle-switches's fightToEnd, plus A in the overworld while the leader's script
// still runs: Juan's badge and TM speech waits for A after the battle
async function pairFight(d, st, max = 3000, growl = -1) {
  let n = 0;
  for (; n < max; n++) {
    const owA = await inOverworld(d.A), owB = await inOverworld(d.B);
    if (owA && owB && (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil' && (await look(d.A)).free && (await look(d.B)).free) break;
    if (!owA && !owB) for (const e of [d.A, d.B]) for (const b of [0, 2]) { await e.w8(ACTION_CURSOR + b, 0); await e.w8(MOVE_CURSOR + b, st.turn <= growl ? 0 : 1); }
    if (!owA) await st.each();
    if (!owA || !(await look(d.A)).free) await d.A.keys(KEY.A);
    if (!owB || !(await look(d.B)).free) await d.B.keys(KEY.A);
    await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
  }
  await d.step(60);
  return { n, res: [await last(d.A), await last(d.B)] };
}
const clean = (f) => f.n < 3000 && f.res[0] === '1' && f.res[1] === '1';

export default async function (t, states) {
  const want = (n) => !process.env.COOP_P79 || process.env.COOP_P79.split(',').includes(String(n));
  const names = process.env.COOP_BALANCE_LEADER_AI_LEADERS?.split(',');
  if (XAI) return expansion(t, states, want);
  t.note('invented setup: one own level 50 Pokémon each (Growl, Tackle), accuracy, Defense and Sp. Def +6, Attack +6 from the third turn, A\'s Pokémon healed every turn; B\'s Pokémon left at 1 HP on the second turn; the opponents keep their own moves');

  if (want(0)) { // ---- (0) the route pair's flags
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      await giveOwn(d.A, strong(MINE, MV)); await giveOwn(d.B, strong(THEIRS, MV));
      if (EMERALD) { await setTableFlags(d.A, PLACE.pair.b, 0x3); await d.A.lua(recLua()); }
      await startBattle(d);
      const shown = EMERALD ? await wantFlags(d) : null;
      const st = watcher(d, { hurtB: false });
      const f = await pairFight(d, st);
      const j = judge(st);
      const table = [hex(await tableFlags(d.A, PLACE.pair.a)), hex(await tableFlags(d.A, PLACE.pair.b))];
      t.check(`(0) ${PLACE.pair.names} as a pair: the AI chose every turn and the battle ends clean (the trainers' table flags ${table.join(' and ')}, in force ${j.flags.join(',')})`,
        clean(f) && j.moves.length > 0 && j.invalid.length === 0 && j.ally.length === 0, `${summary(j, st)}; results ${f.res}; ${f.n} presses`);
      if (EMERALD) {
        const rec = await recorded(d.A), pb = perBattler(rec, shown.want);
        t.check(`(0) Emerald: each opponent runs its own trainer's flags plus 0x80 (the second trainer's table set to 0x3, invented, so the halves differ)`,
          pb.ok, `${pb.text}; shown ${shown.a} and ${shown.b}; ${rec.length} records`);
        t.note(`(0) the flags in force, frame by frame: ${rec.map((r) => `${r.b}:${hex(r.flags)}`).join(' ')}`);
      }
      t.note(`(0) ${PLACE.pair.names}: ${st.log.map(brief).join('; ')}`);
    } finally { await d.close(); }
  }

  if (want(1)) for (const L of PLACE.aiLeaders.filter((x) => !names || names.includes(x.name))) { // ---- (1) each lone leader
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      // L.mon: a stronger Pokémon where the leader outlevels Growl and Tackle (a game's Leader T, as in leader-alone-vs-pair)
      await giveOwn(d.A, strong(MINE, MV, L.mon)); await giveOwn(d.B, strong(THEIRS, MV, L.mon));
      await settle(d);
      if (EMERALD) await d.A.lua(recLua());
      await teleport(d, d.B, L.group, L.map, L.b[0], L.b[1]);
      await teleport(d, d.A, L.group, L.map, L.a[0], L.a[1]);
      const there = await pos(d.A);
      await talkUp(d, d.A, L.lockStep);
      const started = await d.until(async () => { await bPress(d, L.lockStep); return (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle'; }, { max: 1200 });
      const turn = await waitTurn(d, { max: 3 * 3600 });
      const shown = EMERALD ? await wantFlags(d) : null;
      const st = watcher(d);
      // Growl on the first two turns: both opponents choose at least twice whatever the damage rolls (Flannery's team fell to
      // Tackle in two turns at 80/30, 3 choices)
      const f = await pairFight(d, st, 3000, 2);
      const j = judge(st);
      const table = hex(await tableFlags(d.A, L.id));
      // Emerald: the doubles script is on (0x80) in every pair battle; FireRed's flags are shifted out by its chooser once it has
      // chosen (BattleAI_ChooseMoveOrAction: aiFlags >>= 1 until 0), so there the trainer's table flags are what ran
      const doubles = REC.gameCode === 'BPEE' ? j.flags.every((x) => Number(x) & 0x80) : true;
      t.check(`(1) ${L.name} alone against the two: the AI never aims a single-target move at a fainted or absent battler, never a damaging one at its ally, every fainted one is replaced by a living one, the battle ends clean (table flags ${table}, in force ${j.flags.join(',')})`,
        started >= 0 && turn && doubles && clean(f) && j.moves.length >= 4 && j.invalid.length === 0 && j.ally.length === 0 && j.badSwap.length === 0 && st.hurt,
        `${summary(j, st)}; B hurt ${st.hurt}; results ${f.res}; ${f.n} presses; started ${started}, turn ${turn}, A at ${JSON.stringify(there)}`);
      if (EMERALD) {
        const rec = await recorded(d.A), pb = perBattler(rec, shown.want);
        t.check(`(1) ${L.name}, Emerald: both opponents run the leader's own flags plus 0x80`, pb.ok && shown.a === L.id && shown.b === L.id,
          `${pb.text}; shown ${shown.a} and ${shown.b}; ${rec.length} records`);
      }
      t.note(`(1) ${L.name}: ${st.log.map(brief).join('; ')}`);
      if (st.levelUps.length) t.note(`(1) ${L.name}: the players' level-ups (their invented stats put back): ${st.levelUps.join('; ')}`);
      if (j.hitsAlly.length) t.note(`(1) ${L.name}: spread moves that also hit its living ally: ${j.hitsAlly.map(brief).join('; ')}`);
    } finally { await d.close(); }
  }

  for (const [n, v] of [[3, 'smart'], [4, 'random']]) if (want(n) && EMERALD) { // ---- (3), (4) trainer_ai reaches the pair battle
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      const set = await d.A.lua(`return tostring((coop.client:set_rule("trainer_ai", "${v}")))`);
      const both = await d.until(async () => (await d.B.lua('return coop.client:_rules().trainer_ai')) === v, { max: 300 });
      await d.step(30);
      await giveOwn(d.A, strong(MINE, MV)); await giveOwn(d.B, strong(THEIRS, MV));
      await d.A.lua(recLua());
      await startBattle(d);
      const shown = await wantFlags(d);
      const st = watcher(d, { hurtB: false });
      const f = await pairFight(d, st);
      const j = judge(st);
      const rec = await recorded(d.A), pb = perBattler(rec, shown.want);
      const expect = v === 'random' ? [0x80, 0x80] : [shown.want[1] | 0x7, shown.want[3] | 0x7];
      t.check(`(${n}) ${PLACE.pair.names} with trainer_ai "${v}": the setting reaches the pair battle, each opponent runs ${expect.map(hex).join(' and ')}, the battle ends clean`,
        set === 'true' && both >= 0 && pb.ok && shown.want[1] === expect[0] && shown.want[3] === expect[1] && clean(f) && j.moves.length > 0 && j.invalid.length === 0 && j.ally.length === 0,
        `set ${set}, B has it after ${both} frames; ${pb.text}; ${summary(j, st)}; results ${f.res}; ${f.n} presses`);
      t.note(`(${n}) the flags in force, frame by frame: ${rec.map((r) => `${r.b}:${hex(r.flags)}`).join(' ')}`);
    } finally { await d.close(); }
  }

  if (want(2) && PLACE.aiDouble) { // ---- (2) the game's own double battle, A alone with two Pokémon
    // Emerald: the doubles script (0x80) is on in its own double battle; a FireRed engine shifts its flags out as it chooses, as in (1)
    // (a game's Leader G: 0x3 in force, the same as its pair battles)
    const doubles2 = (j) => (/^BPE/.test(REC.gameCode) ? j.flags.every((x) => Number(x) & 0x80) : true);
    const V = PLACE.aiDouble;
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      await giveOwn(d.A, strong(MINE, MV));
      await giveOwn(d.A, { ...strong(THEIRS, MV), slot: 1, count: 2 });
      await d.A.lua('coop.leave()'); await d.step(30);
      await teleport(d, d.A, V.group, V.map, V.a[0], V.a[1]);
      await d.A.press(KEY.UP, 4, 4); await d.step(20);
      for (let i = 0; i < 60 && (await inOverworld(d.A)); i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
      // the intro of a double battle waits for A: press until the first turn
      let turn = -1;
      for (let i = 0; i < 300 && turn < 0; i++) if (await turnSelect(d)) turn = i; else { await d.A.press(KEY.A, 4, 4); await d.step(14); }
      const st = watcher(d);
      // A alone chooses for both of its battlers: FIGHT and Tackle on each, the first target the game offers
      let n = 0;
      for (; n < 3000 && !(await inOverworld(d.A)); n++) {
        for (const b of [0, 2]) { await d.A.w8(ACTION_CURSOR + b, 0); await d.A.w8(MOVE_CURSOR + b, 1); }
        await st.each();
        await d.A.keys(KEY.A); await d.step(4); await d.A.keys(0); await d.step(14);
      }
      await d.step(60);
      const j = judge(st);
      t.check(`(2) ${V.name}, the game's own double battle (A alone, two Pokémon): the same reading (table flags ${hex(await tableFlags(d.A, V.id))}, in force ${j.flags.join(',')})`,
        turn >= 0 && n < 3000 && j.moves.length >= 4 && doubles2(j) && j.invalid.length === 0 && j.ally.length === 0 && j.badSwap.length === 0,
        `${summary(j, st)}; bad replacements ${j.badSwap.length}; first turn ${turn}; ${n} presses`);
      t.note(`(2) ${V.name}: ${st.log.map(brief).join('; ')}`);
    } finally { await d.close(); }
  }
}

// ---- the expansion engine: each opponent's flags in force against its shown trainer's table flags
// struct AI_ThinkingStruct (1.9.4): aiFlags[4] at +0x18, by position (1 the left opponent, 3 the right one); struct Trainer: aiFlags
// at +0 (lua/data/<id>/tweaks.lua layout trainers.ai). What GetAiFlags adds for a trainer in a double battle: AI_FLAG_DOUBLE_BATTLE
// (0x80), and AI_FLAG_SMART_MON_CHOICES (1 << 17) with AI_FLAG_SMART_SWITCHING (1 << 14). Without the hook both would run the
// Frontier branch's 0x87 whatever the table says (the pair battle carries BATTLE_TYPE_BATTLE_TOWER).
const X_FLAGS = 0x18, X_TRAINER_AI = 0, X_DOUBLE = 0x80, X_SMART_SW = 1 << 14, X_SMART_MON = 1 << 17;
const xTable = async (e, id) => e.r32(sym('gTrainers') + id * K.TRAINER_SIZE + X_TRAINER_AI);
const xWant = (v) => ((v | X_DOUBLE) | (v & X_SMART_SW ? X_SMART_MON : 0)) >>> 0;
const xSetTable = (e, id, v) => e.lua(`emu.memory.cart0:write32(${sym('gTrainers') + id * K.TRAINER_SIZE + X_TRAINER_AI - 0x08000000}, ${v}); return "ok"`);
// every frame in the master (A): "left:right" each time the two opponents' flags in force change (nothing before the AI is set up)
const xRecLua = () => `
if not p79x then
  p79x = { log = {} }
  callbacks:add("frame", function()
    local r = emu:read32(${sym('gBattleResources')})
    if r < 0x02000000 or r >= 0x02040000 then return end
    local ai = emu:read32(r + ${RES_AI})
    if ai < 0x02000000 or ai >= 0x02040000 then return end
    local a, b = emu:read32(ai + ${X_FLAGS + 4}), emu:read32(ai + ${X_FLAGS + 12})
    if a == 0 and b == 0 then return end
    local s = string.format("%x:%x", a, b)
    if s ~= p79x.last and #p79x.log < 400 then p79x.log[#p79x.log + 1] = s; p79x.last = s end
  end)
end
p79x.log, p79x.last = {}, nil
return "ok"`;
async function xRecorded(e) {
  const s = await e.lua('return table.concat(p79x.log, "|")');
  return s === '' ? [] : s.split('|').map((x) => x.split(':').map((v) => parseInt(v, 16) >>> 0));
}
// the battle from its first turn to a clean end (pair-battle-switches's fightToEnd: FIGHT and Tackle for the players, the opponents' own choices)
async function xBattle(d, t, n, label, setup) {
  await giveOwn(d.A, strong(MINE, MV)); await giveOwn(d.B, strong(THEIRS, MV));
  if (setup) await setup();
  await d.A.lua(xRecLua());
  const turn = await startBattle(d);
  const a = await box(d.A, 'u16("PB_SHOW_A")'), b = await box(d.A, 'u16("PB_SHOW_B")');
  const want = [xWant(await xTable(d.A, a)), xWant(await xTable(d.A, b))];
  const presses = await fightToEnd(d, { max: 3000 });
  const res = [await last(d.A), await last(d.B)];
  const rec = await xRecorded(d.A);
  const ok = rec.length > 0 && rec.every(([l, r]) => l === want[0] && r === want[1]);
  t.check(`(${n}) ${label}: each opponent runs its own shown trainer's table flags plus the doubles flag (left ${hex(want[0])}, right ${hex(want[1])}) the whole battle, which ends clean`,
    turn && ok && presses < 3000 && res[0] === '1' && res[1] === '1',
    `in force ${rec.map(([l, r]) => `${hex(l)}/${hex(r)}`).join(' ') || 'none'}; shown ${a} and ${b}; results ${res}; ${presses} presses`);
  return { a, b, want, rec };
}
async function expansion(t, states, want) {
  t.note('invented setup: one own level 50 Pokémon each (Growl, Tackle); the opponents keep their own moves');
  if (want(0)) { // ---- (0) the route pair, the second trainer's table flags set to 0x3 (invented) so the halves differ
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      const table = [await xTable(d.A, PLACE.pair.a), await xTable(d.A, PLACE.pair.b)];
      const r = await xBattle(d, t, 0, `${PLACE.pair.names} as a pair (the second trainer's table flags set to 0x3, invented; the table's own ${table.map(hex).join(' and ')})`,
        () => xSetTable(d.A, PLACE.pair.b, 0x3));
      t.check('(0) the halves differ: the right opponent runs 0x83 (0x3 + the doubles flag), not the Frontier branch\'s 0x87',
        r.want[1] === 0x83 && r.a === PLACE.pair.a && r.b === PLACE.pair.b, `want ${r.want.map(hex)}; shown ${r.a} and ${r.b}`);
    } finally { await d.close(); }
  }
  if (want(1)) t.note(`(1) not on ${REC.id}: PLACE.aiLeaders lists no lone leader here; (0) checks the same hook on two different trainers`);
  for (const [n, v] of [[3, 'smart'], [4, 'random']]) if (want(n)) { // ---- (3), (4) trainer_ai reaches the pair battle
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      const set = await d.A.lua(`return tostring((coop.client:set_rule("trainer_ai", "${v}")))`);
      const both = await d.until(async () => (await d.B.lua('return coop.client:_rules().trainer_ai')) === v, { max: 300 });
      await d.step(30);
      const r = await xBattle(d, t, n, `${PLACE.pair.names} with trainer_ai "${v}"`);
      const low = r.want.map((x) => x & 0xFF);
      const expect = v === 'random' ? low.every((x) => x === X_DOUBLE) : low.every((x) => (x & 7) === 7);
      t.check(`(${n}) trainer_ai "${v}" reaches the pair battle: each opponent's low byte is ${v === 'random' ? '0x80 (no checks, the doubles flag)' : 'the checks 0x7 on, with the doubles flag'}`,
        set === 'true' && both >= 0 && expect, `set ${set}, B has it after ${both} frames; want ${r.want.map(hex)}`);
    } finally { await d.close(); }
  }
}
