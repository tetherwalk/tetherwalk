// SPDX-License-Identifier: GPL-3.0-or-later

// rr41-rival-ai: Radical Red's per-rival AI. Each opponent of a pair battle keeps its own trainer's AI flags and the engine's doubles AI. CFRU
// replaced every caller of FireRed's BattleAI_SetupAIData with its own (tools/games/rr41.mjs cfruAiSetup), so FireRed's hook
// never ran there and both opponents were set up as gTrainerBattleOpponent_A; the stub's ai_setup sits on CFRU's function
// (patches/games/frlg.c, GAME_CFRU_AI_SETUP) and shows each opponent its own trainer while it runs. CFRU's doubles AI
// (ChooseMoveOrAction_Doubles) needs no flag: it runs in any double battle.
// Radical Red's GetAIFlags does not read the trainers' table in a trainer battle (measured: 7 for every trainer, 5 for its
// trainer ids 917-921), so balance-leader-ai's method (a marker bit in each trainer's table flags) shows nothing there. The proof uses
// the trainer id instead: once the battle runs, the master's mailbox shows trainer A as one of those ids (PLACE.pair.aiProbe,
// invented, restored before the battle ends), so trainer A's opponent must run with the probe's flags and trainer B's with its own.
// Both opponents set their AI up in the same frame (the last one is what a frame's end shows), so once the per-frame recorder in
// the master has seen one opponent its half is made to faint (HP 0 for its battler and its half of gEnemyParty, invented) and the
// other one is seen alone from the next turn on. Each half belongs to the trainer whose party size matches the half (Ben 2
// Pokémon, Colton 3); CFRU puts trainer A's half (slots 0-2) on battler 1.
// Checks: both opponents recorded; trainer A's runs with the probe's flags and trainer B's with others; the battle ends clean.
//   COOP_ROM=<FireRed English rev0> COOP_PATCH=<"Radical Red v4.1.ups"> COOP_BENCH_UNLOCK=rr41 COOP_LOCAL=.local-rr41 node harness/run.mjs rr41-rival-ai
import { Duo } from '../lib/duo.mjs';
import { A, BM, giveOwn } from '../lib/game.mjs';
import { sym, PLACE, K, REC } from '../lib/addr.mjs';
import { startBattle, strong, fightToEnd, last, GROWL, TACKLE } from './pair-battle-switches.mjs';

export const title = 'Radical Red: each opponent of a pair battle runs its own trainer\'s AI flags (CFRU\'s own AI setup)';
export const unlocked = true;
export function skip() {
  if (REC.id !== 'rr41') return `Pokémon Radical Red 4.1 only (COOP_BENCH_UNLOCK=rr41); the active ROM is ${REC.id}`;
  return undefined;
}

const MV = [[GROWL, 40], [TACKLE, 35]];
// struct BattleResources: ai at +0x14; struct AI_ThinkingStruct: aiFlags at +0x0c; struct Trainer (40 bytes): partySize at +32
// (pret's FireRed layout, which CFRU keeps)
const RES_AI = 0x14, AI_FLAGS = 0x0c, TRAINER_BYTES = K.TRAINER_SIZE ?? 0x28, TRAINER_SIZE = 32;
const hex = (v) => `0x${(v >>> 0).toString(16)}`;
const S = (name) => (skip() ? 0 : sym(name));
const TRAINERS = S('gTrainers'), RESOURCES = S('gBattleResources'), ATTACKER = S('gBattlerAttacker'), INDEXES = S('gBattlerPartyIndexes');
const partySize = async (e, id) => e.r8(TRAINERS + id * TRAINER_BYTES + TRAINER_SIZE);
const shown = (e, name) => e.lua(`return tostring(coop.client.box:u16("${name}"))`).then(Number);
const show = (e, name, v) => e.lua(`coop.client.box:set_u16("${name}", ${v}); return "ok"`);

// Every frame in the master (A): "battler:flags" each time CFRU's AI battler (gBankAttacker, set from gActiveBattler by its setup)
// or the flags in force change, while `rr41-rival-ai.on`.
const recLua = () => `
if not p150 then
  p150 = { log = {} }
  callbacks:add("frame", function()
    if not p150.on then return end
    local r = emu:read32(${RESOURCES})
    if r < 0x02000000 or r >= 0x02040000 then return end
    local ai = emu:read32(r + ${RES_AI})
    if ai < 0x02000000 or ai >= 0x02040000 then return end
    local f = emu:read32(ai + ${AI_FLAGS})
    if f == 0 then return end
    local b = emu:read8(${ATTACKER})
    if b ~= 1 and b ~= 3 then return end
    local s = string.format("%d:%x", b, f)
    if s ~= p150.last and #p150.log < 400 then p150.log[#p150.log + 1] = s; p150.last = s end
  end)
end
p150.log, p150.last, p150.on = {}, nil, false
return "ok"`;
const recording = (e, on) => e.lua(`rr41-rival-ai.on = ${on}; return "ok"`);
async function recorded(e) {
  const s = await e.lua('return table.concat(p150.log, "|")');
  return s === '' ? [] : s.split('|').map((x) => x.split(':')).map(([b, f]) => ({ b: Number(b), flags: parseInt(f, 16) >>> 0 }));
}

export default async function (t, states) {
  const probe = PLACE.pair.aiProbe;
  t.note(`invented setup: one own level 50 Pokémon each (Growl, Tackle); during the battle the master shows trainer A as trainer ${probe.id} (restored before the end); the first opponent seen is made to faint with its half`);
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    await giveOwn(d.A, strong(PLACE.evolve.from, MV)); await giveOwn(d.B, strong(PLACE.evolveB.from, MV));
    const ids = [PLACE.pair.a, PLACE.pair.b];
    const sizes = [await partySize(d.A, ids[0]), await partySize(d.A, ids[1])];
    await d.A.lua(recLua());
    const turn = await startBattle(d);
    const was = await shown(d.A, 'PB_SHOW_A');
    // the trainer behind each half of gEnemyParty: the trainer whose party size matches the half's count of Pokémon
    const count = async (h) => { let n = 0; for (let s = 0; s < 3; s++) if ((await d.A.rr(A.gEnemyParty + (h * 3 + s) * 100 + 32, 2)).readUInt16LE(0)) n++; return n; };
    const halves = [await count(0), await count(1)];
    const ownerOf = (h) => (sizes[0] !== sizes[1] ? (halves[h] === sizes[0] ? 0 : halves[h] === sizes[1] ? 1 : -1) : -1);
    const idx = await d.A.rr(INDEXES, 8);
    const halfOf = { 1: idx.readUInt16LE(2) < 3 ? 0 : 1, 3: idx.readUInt16LE(6) < 3 ? 0 : 1 };
    const trainerOf = { 1: ownerOf(halfOf[1]), 3: ownerOf(halfOf[3]) };
    await show(d.A, 'PB_SHOW_A', probe.id);
    await recording(d.A, true);
    let gone = null, rec = [], restored = false;
    const restore = async () => {
      if (restored) return;
      await recording(d.A, false);
      rec = await recorded(d.A);
      await show(d.A, 'PB_SHOW_A', was);
      restored = true;
    };
    const each = async () => {
      if (restored) return;
      const now = await recorded(d.A);
      if (!now.length) return;
      if (gone === null) {
        gone = now[now.length - 1].b;
        // invented: the opponent seen first faints at the end of this turn with no replacement (its half's HP 0)
        await d.A.w16(A.gBattleMons + gone * BM.bytes + BM.hp, 0);
        for (let s = 0; s < 3; s++) await d.A.w16(A.gEnemyParty + (halfOf[gone] * 3 + s) * 100 + 86, 0);
        return;
      }
      // the other opponent seen alone: the trainer shown goes back before the battle can end
      if (now.some((r) => r.b !== gone)) await restore();
    };
    const presses = await fightToEnd(d, { max: 3000, each });
    await restore();
    const res = [await last(d.A), await last(d.B)];
    const seen = { 1: new Set(), 3: new Set() };
    for (const r of rec) seen[r.b].add(r.flags);
    const wantA = (b) => trainerOf[b] === 0;
    const ok = trainerOf[1] >= 0 && trainerOf[3] >= 0 && trainerOf[1] !== trainerOf[3]
      && [1, 3].every((b) => seen[b].size > 0 && [...seen[b]].every((v) => (v === probe.flags) === wantA(b)));
    t.check(`each opponent runs its own trainer's AI flags (trainer A shown as ${probe.id}: its opponent ${hex(probe.flags)}, ${PLACE.pair.names.split(' + ')[1]}'s another)`,
      turn && ok,
      `in force: battler 1 (trainer ${'AB'[trainerOf[1]] ?? '?'}) ${[...seen[1]].map(hex).join(',') || 'none'}, battler 3 (trainer ${'AB'[trainerOf[3]] ?? '?'}) ${[...seen[3]].map(hex).join(',') || 'none'}; party sizes ${sizes}, halves ${halves}, battler halves 1:${halfOf[1]} 3:${halfOf[3]}; first seen ${gone}; shown A ${was} restored ${restored}`);
    t.check('the battle ends clean (both won, back in the world)', presses < 3000 && res[0] === '1' && res[1] === '1', `results ${res}; ${presses} presses`);
    t.note(`the flags in force, frame by frame: ${rec.map((r) => `${r.b}:${hex(r.flags)}`).join(' ')}`);
  } finally { await d.close(); }
}
