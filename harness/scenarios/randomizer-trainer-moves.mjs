// SPDX-License-Identifier: GPL-3.0-or-later

// randomizer-trainer-moves: a trainer whose party has hand-written moves (gym leaders, the Cerulean rival) and whose species the
// randomizer replaced gets the new species' own moves by level, as the engine gives any other trainer. (1) off: the hand-written
// moves. (2) rnd_trainers "total": in every such party the replaced Pokémon have the default moves of their species and level (computed
// here from the ROM's learnsets, on its own), the others keep theirs, and both games agree. (3) The same read in real battles
// (trainerbattle run by the game's own script engine in A): a gym leader in a pair battle, a second trainer fought alone, and a
// trainer without hand-written moves as the control. (4) off again: the hand-written moves are back.
// The battles are started by the bench, not by walking to the trainers: invented setup.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, giveOwn } from '../lib/game.mjs';
import { K, PLACE, FAMILY, REC, sym } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';
import { rule, setStarted, absentWhy } from './randomizer-scaled-wild.mjs';
import { pairState, strong, turnSelect, GROWL, TACKLE } from './pair-battle-switches.mjs';

export const title = 'randomizer: a replaced Pokémon of a trainer with hand-written moves gets its own moves by level';
export const unlocked = true;
export const skip = () => absentWhy(['rnd_trainers']) ?? (TARGETS ? undefined : 'no trainer ids listed for this game');

const SEED = 123;
// trainer ids (pret's opponents.h): a gym leader and a second party with hand-written moves, and a control without them
const TARGETS = {
  // Misty; the rival in Cerulean City; the rival on the S.S. Anne
  frlg: { pair: [415, 'Misty'], solo: [332, 'the Cerulean rival'], control: [426, 'the S.S. Anne rival'] },
  // Roxanne; Wattson; Youngster Calvin
  emerald: { pair: [265, 'Roxanne'], solo: [267, 'Wattson'], control: [318, 'Calvin'] },
  // Radical Red fields some bosses (Misty 415, the Cerulean rival 332) from tables of its own, which the randomizer does not
  // reach; these are fielded from gTrainers
  rr41: { pair: [336, 'trainer 336'], solo: [171, 'trainer 171'], control: [89, 'trainer 89'] },
}[REC.id === 'rr41' ? REC.id : FAMILY];
// the mod's reserved end of EWRAM (randomizer-trainers-evolve)
const SCRIPT = 0x0203FF10, TEXT = SCRIPT + 0x20;
const u16 = (v) => [v & 255, v >> 8], u32 = (v) => [v & 255, (v >> 8) & 255, (v >> 16) & 255, v >>> 24];

// { trainer id: { custom, mons: [[species, level, moves or null]...] } } as the game's ROM holds them now
const parties = async (e) => JSON.parse(await e.lua(`local rnd = require("lib.randomizer"); local m = coop.client.env.mem
  local trainers = require("lib.tweaks").TRAINERS
  local addrs, grp = rnd.trainer_addrs(m)
  local out, order = {}, {}
  for i, a in ipairs(addrs) do
    local id = grp[i]
    local flags = m.read8(trainers + id * 40)
    if not out[id] then out[id] = { flags = flags, mons = {} }; order[#order + 1] = id end
    local moves = "null"
    if flags & 1 == 1 then
      local at = a + ((flags & 2) ~= 0 and 4 or 2)
      moves = string.format("[%d,%d,%d,%d]", m.read16(at), m.read16(at + 2), m.read16(at + 4), m.read16(at + 6))
    end
    table.insert(out[id].mons, string.format("[%d,%d,%s]", m.read16(a), m.read8(a - 2), moves))
  end
  local list = {}
  for _, id in ipairs(order) do
    list[#list + 1] = string.format('"%d":{"custom":%s,"mons":[%s]}', id, tostring(out[id].flags & 1 == 1), table.concat(out[id].mons, ","))
  end
  return "{" .. table.concat(list, ",") .. "}"`));

// The engine's own rule for a new Pokémon's moves (pret GiveBoxMonInitialMoveset, reference only): the learnset in order up to
// its level, a known move skipped, the oldest dropped once four are held. pret's lists: u16, level in the top 7 bits, 0xFFFF
// ends it. CFRU's (Radical Red, its table named by the data): { u16 move, u8 level }, level 0xFF ends it, level 0 not given
const CFRU = REC.id === 'rr41';
const learnsets = new Map();
async function learnset(e, species) {
  const table = CFRU ? Number(await e.lua('return tostring(require("data.tweaks").rnd.cfru.learnsets)')) : sym('gLevelUpLearnsets');
  const raw = await e.rr(await e.r32(table + 4 * species), 128 * (CFRU ? 3 : 2)), list = [];
  for (let i = 0; i < 128; i++) {
    if (CFRU) {
      if (raw[3 * i + 2] === 0xFF) break;
      if (raw[3 * i + 2] > 0) list.push([raw[3 * i + 2], raw.readUInt16LE(3 * i)]);
    } else {
      const entry = raw.readUInt16LE(2 * i);
      if (entry === 0xFFFF) break;
      list.push([entry >> 9, entry & 0x1FF]);
    }
  }
  return list;
}
async function defaults(e, species, level) {
  if (!learnsets.has(species)) learnsets.set(species, await learnset(e, species));
  const moves = [];
  for (const [at, move] of learnsets.get(species)) {
    if (at > level) break;
    if (moves.includes(move)) continue;
    if (moves.length === 4) moves.shift();
    moves.push(move);
  }
  return [...moves, 0, 0, 0, 0].slice(0, 4);
}

// the Pokémon of gEnemyParty as { species, level, moves }
const enemy = async (e) => JSON.parse(await e.lua(`local mon = require("lib.mon"); local m = coop.client.env.mem
  local out = {}
  for i = 0, 5 do
    local s = m.readRange(${A.gEnemyParty} + i * 100, 100)
    if mon.has(s) then
      out[#out + 1] = string.format('{"species":%d,"level":%d,"moves":[%s]}', mon.species(s), s:byte(85), table.concat(mon.moves(s), ","))
    end
  end
  return "[" .. table.concat(out, ",") .. "]"`));
const show = (list) => list.map((p) => `${p.species} L${p.level} [${p.moves}]`).join('; ');

// the trainers checked battle by battle: invented setup, a fresh pair of games each
async function battle(t, states, [id, name], mode, original) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    for (const e of [d.A, d.B]) await setStarted(e, 0);
    await d.step(40);
    await rule(d, 'rnd_seed', SEED);
    await rule(d, 'rnd_trainers', 'total');
    await d.step(40);
    for (const e of [d.A, d.B]) await setStarted(e, 1);
    await giveOwn(d.A, strong(PLACE.evolve.from, [[GROWL, 40], [TACKLE, 35]]));
    await giveOwn(d.B, strong(PLACE.evolveB.from, [[GROWL, 40], [TACKLE, 35]]));
    if (mode === 'solo') {
      await d.A.lua('return tostring((coop.client:set_rule("free_mode", true)))');
      await teleport(d, d.B, PLACE.grass.group, PLACE.grass.map, PLACE.grass.x, PLACE.grass.y);
    }
    await d.step(40);
    const script = [0x5C, 0, ...u16(id), ...u16(0), ...u32(TEXT), ...u32(TEXT), 0x02]; // trainerbattle single, end
    await d.A.w8(TEXT, 0xFF);
    for (let i = 0; i < script.length; i++) await d.A.w8(SCRIPT + i, script[i]);
    const ctx = A.sGlobalScriptContext;
    await d.A.w8(A.sLockFieldControls, 1);
    await d.A.w8(ctx, 0); await d.A.w8(ctx + 1, 1); await d.A.w32(ctx + 4, 0); await d.A.w32(ctx + 8, SCRIPT);
    await d.A.w8(A.sGlobalScriptContextStatus, 0);
    let turn = false;
    for (let i = 0; i < 150 && !turn; i++) { await d.A.press(KEY.A, 4, 4); await d.step(26); turn = await turnSelect(d); }
    const pair = (await pairState(d.A)) === 'battle';
    const sides = mode === 'pair' ? [d.A, d.B] : [d.A];
    const teams = [];
    for (const e of sides) teams.push(await enemy(e));
    let fit = 0, total = 0;
    // a Pokémon the draw left as it was (its species and level as the party writes them) keeps what was written for it
    for (const p of teams[0]) {
      total++;
      const same = original.custom && original.mons.find(([species, level]) => species === p.species && level === p.level);
      if (String(p.moves) === String(same ? same[2] : await defaults(d.A, p.species, p.level))) fit++;
    }
    t.check(`(3) ${name}, ${mode === 'pair' ? 'pair battle' : 'fought alone'}: the battle comes up${original.custom ? ', and every replaced Pokémon has its own moves by level' : ' (control): default moves by level'}`,
      turn && pair === (mode === 'pair') && total > 0 && fit === total && teams.every((x) => JSON.stringify(x) === JSON.stringify(teams[0])),
      `turn ${turn}, pair ${pair}, hand-written ${original.custom ? original.mons.map((m) => `${m[0]} [${m[2]}]`).join('; ') : 'none'}; fit ${fit}/${total}: ${show(teams[0])}${mode === 'pair' ? ` | B ${show(teams[1] ?? [])}` : ''}`);
  } finally {
    await d.close();
  }
}

export default async function (t, states) {
  t.note('invented setup: FLAG_SYS_POKEMON_GET cleared by hand while the rules are chosen; each battle is started by a script the bench writes');
  let off;
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    for (const e of [d.A, d.B]) await setStarted(e, 0);
    await d.step(40);
    off = await parties(d.A);
    const custom = Object.keys(off).filter((id) => off[id].custom);
    const mons = custom.reduce((n, id) => n + off[id].mons.length, 0);
    t.check('(1) off: the game holds parties with hand-written moves', custom.length > 0 && off[TARGETS.pair[0]].custom && off[TARGETS.solo[0]].custom && !off[TARGETS.control[0]].custom,
      `${custom.length} parties, ${mons} Pokémon`);
    await rule(d, 'rnd_seed', SEED);
    await rule(d, 'rnd_trainers', 'total');
    await d.step(40);
    const [onA, onB] = [await parties(d.A), await parties(d.B)];
    let replaced = 0, fit = 0, kept = 0, same = 0;
    const bad = [];
    for (const id of custom) {
      for (const [i, [species, level, moves]] of onA[id].mons.entries()) {
        const before = off[id].mons[i];
        if (species === before[0]) {
          same++;
          if (String(moves) === String(before[2])) kept++;
        } else {
          replaced++;
          if (String(moves) === String(await defaults(d.A, species, level))) fit++;
          else if (bad.length < 3) bad.push(`trainer ${id}: species ${species} L${level} [${moves}], was ${before[0]}`);
        }
      }
    }
    t.check('(2) total: every replaced Pokémon of those parties has its default moves by level', replaced > 0 && fit === replaced, `${fit}/${replaced} replaced fit; ${bad.join('; ')}`);
    t.check('(2) total: a Pokémon whose species did not change keeps its hand-written moves', kept === same, `${kept}/${same}`);
    t.check('(2) total: the same parties and moves in both games', JSON.stringify(onA) === JSON.stringify(onB));
    await rule(d, 'rnd_trainers', 'off');
    await d.step(40);
    const [backA, backB] = [await parties(d.A), await parties(d.B)];
    t.check('(4) off again: the original parties and moves in both games', JSON.stringify(backA) === JSON.stringify(off) && JSON.stringify(backB) === JSON.stringify(off));
  } finally {
    await d.close();
  }
  await battle(t, states, TARGETS.pair, 'pair', off[TARGETS.pair[0]]);
  await battle(t, states, TARGETS.solo, 'solo', off[TARGETS.solo[0]]);
  await battle(t, states, TARGETS.control, 'pair', off[TARGETS.control[0]]);
}
