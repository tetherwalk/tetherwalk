// SPDX-License-Identifier: GPL-3.0-or-later

// ai-level-flags: ai_level and the Custom categories ai_cat_* reach each trainer's AI flags.
// lib/tweaks.lua writes the whole 32-bit aiFlags of every trainer of the table (gTrainers, +28) in the master's ROM copy from the level
// and the category of the trainer (lua/data/<id>/trainer_cats.lua); the originals are kept in free ROM and put back.
//   Emerald and FireRed: very_easy 0, easy (flags & 1), original, hard (flags | 7), extreme (flags | 0x107, HP_AWARE).
//   A game with its own calibrated table (lua/data/<id>/tune.lua, tuned = true: Emerald, FireRed, LeafGreen) keeps every trainer's own
//   flags at every level: lib/tune.lua plays the level during the battle, which (2) sees in force.
//   CFRU (Radical Red): the same but extreme is flags | 7 (nothing above 7), so Hard and Extreme are the same there.
//   Radical Red: its GetAIFlags answered 7 to every trainer battle before it read the table (rr41-rival-ai); while a level is not original
//   the bmi of that answer is nopped (tools/games/rr41.mjs tweaksLight add, key ai_table), so the table decides and its originals are 7.
// (1) the readback: one trainer of each category (the lowest id with a nonzero original, else the lowest) at every level, then Custom
//     with each category at another level, Custom with every category original, and back to original (the table as it was). Both
//     players' ROM copies hold the same table. Radical Red: the GetAIFlags site is the original halfword with every level original
//     and the nop while one is not.
// (2) in force (Radical Red): a pair battle against the route pair at Easy runs with the bad-move check only; on Radical
//     Red the same battle at Original is the baseline (flags 7, or 5 for the trainer ids 917-921).
// Invented memory setup: each player's own level 50 Pokémon (Growl, Tackle) for (2). The rule-lock's yes of the partner is given
// by the bench (answer_request), as qol-challenge-settings.
// Single sections: COOP_P311=1,2
//   COOP_ROM=<base> [COOP_PATCH=<hack>] COOP_BENCH_UNLOCK=<id> COOP_LOCAL=.local-<id> node harness/run.mjs ai-level-flags
import { Duo } from '../lib/duo.mjs';
import { A, giveOwn } from '../lib/game.mjs';
import { sym, PLACE, K, REC, dataFile } from '../lib/addr.mjs';
import { startBattle, strong, fightToEnd, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { readFileSync, existsSync } from 'node:fs';

export const title = 'ai_level and ai_cat_*: each trainer\'s AI flags by level and category (readback), and in force in a pair battle';
export const unlocked = true;
export function skip() {
  if (REC.engine === 'expansion') return `${REC.id} runs the expansion engine, whose trainer table is not the Gen 3 one (ai_level is lacked there)`;
  return undefined;
}

const CFRU = REC.id === 'rr41', RR = REC.id === 'rr41';
const want = (n) => !process.env.COOP_P311 || process.env.COOP_P311.split(',').includes(String(n));
const hex = (v) => `0x${(v >>> 0).toString(16)}`;
const CATS = ['route', 'gym', 'leader', 'rival', 'evil', 'elite', 'post'];
// the engine's table of levels (the same words as lib/tweaks.lua LEVEL_AI, restated here)
const LEVEL = {
  very_easy: () => 0, easy: (o) => o & 1, original: (o) => o, hard: (o) => o | 7, extreme: (o) => o | (CFRU ? 0x7 : 0x107),
};
// the game's own calibrated table (a hack without one falls back to Emerald's file, which never answers for it)
const TUNED = (() => {
  const f = dataFile('tune.lua').replace(/\\/g, '/');
  return (!REC.dir || f.includes(`/${REC.dir}/`)) && existsSync(f) && /^\s*tuned = true/m.test(readFileSync(f, 'utf8'));
})();
// the flags a category should hold: Radical Red's originals are 7 while the table decides (a level is not original)
const expectFor = (levels, cat, o) => {
  if (TUNED) return o >>> 0;
  const active = Object.values(levels).some((l) => l !== 'original');
  return LEVEL[levels[cat]](RR && active ? 7 : o) >>> 0;
};
const uniform = (lv) => Object.fromEntries(CATS.map((c) => [c, lv]));

const TRAINERS = skip() ? 0 : sym('gTrainers'), TRAINER_BYTES = K.TRAINER_SIZE ?? 0x28, TRAINER_AI = 28;
const COUNT = (() => {
  const f = dataFile('tweaks.lua');
  const m = existsSync(f) ? /counts = \{ trainers = (\d+)/.exec(readFileSync(f, 'utf8')) : null;
  return m ? Number(m[1]) : 855;
})();
// the trainer ids of each category (data/<id>/trainer_cats.lua: an id not listed is a route trainer)
const IDS = (() => {
  if (skip()) return {};
  const text = readFileSync(dataFile('trainer_cats.lua'), 'utf8');
  const cat = text.slice(text.indexOf('cat = {'), text.indexOf('person = {'));
  const listed = {};
  for (const m of cat.matchAll(/\[(\d+)\] = "(\w+)"/g)) (listed[m[2]] ??= []).push(Number(m[1]));
  const out = { ...listed };
  const all = new Set(Object.values(listed).flat());
  out.route = []; for (let i = 1; i < COUNT; i++) if (!all.has(i)) out.route.push(i);
  return out;
})();
// the GetAIFlags site of Radical Red (lua/data/rr41/tweaks.lua add, key ai_table): { address, original, nop }
const SITE = (() => {
  if (!RR) return null;
  const m = /\{ (0x[0-9A-F]+), (0x[0-9A-F]+), "ai_table", \{ on = (0x[0-9A-F]+) \}/.exec(readFileSync(dataFile('tweaks.lua'), 'utf8'));
  return m ? { at: Number(m[1]), orig: Number(m[2]), on: Number(m[3]) } : null;
})();

const flagsOf = (e, id) => e.r32(TRAINERS + id * TRAINER_BYTES + TRAINER_AI);
// A started game's Challenge rules change only with the partner's yes (the rule-lock, as qol-challenge-settings)
async function rule(d, k, v) {
  let ok = await d.A.lua(`return tostring((coop.client:set_rule("${k}", "${v}")))`);
  if (ok === 'false' && await d.until(async () => Number(await d.B.lua('return tostring(#coop.client.reqs)')) > 0, { max: 300 }) >= 0) {
    await d.B.lua('return tostring((coop.client:answer_request(coop.client.reqs[1].id, true)))');
    ok = (await d.until(async () => (await d.A.lua(`return tostring(coop.client:_rules().${k})`)) === v, { max: 300 })) >= 0 ? 'true' : 'false';
  }
  const got = await d.until(async () => (await d.B.lua(`return tostring(coop.client:_rules().${k})`)) === v, { max: 300 });
  if (ok !== 'true' || got < 0) throw new Error(`rule ${k} = ${v}: set ${ok}, reaches B ${got >= 0}`);
}

// Every frame in the master (A): "battler:flags" each time the AI's battler or the flags in force change, while `ai-level-flags.on`
const RES_AI = 0x14, AI_FLAGS = 0x0c;
const recLua = () => `
if not p311 then
  p311 = { log = {} }
  callbacks:add("frame", function()
    if not p311.on then return end
    local r = emu:read32(${sym('gBattleResources')})
    if r < 0x02000000 or r >= 0x02040000 then return end
    local ai = emu:read32(r + ${RES_AI})
    if ai < 0x02000000 or ai >= 0x02040000 then return end
    local f = emu:read32(ai + ${AI_FLAGS})
    if f == 0 then return end
    local b = emu:read8(${sym('gBattlerAttacker')})
    if b ~= 1 and b ~= 3 then return end
    local s = string.format("%d:%x", b, f)
    if s ~= p311.last and #p311.log < 400 then p311.log[#p311.log + 1] = s; p311.last = s end
  end)
end
p311.log, p311.last, p311.on = {}, nil, true
return "ok"`;
const recorded = async (e) => {
  const s = await e.lua('return table.concat(p311.log, "|")');
  return s === '' ? [] : s.split('|').map((x) => x.split(':')).map(([b, f]) => ({ b: Number(b), flags: parseInt(f, 16) >>> 0 }));
};

export default async function (t, states) {
  if (want(1)) { // ---- (1) the readback
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      await d.step(60);
      const pick = {};
      const orig = {};
      for (const c of CATS) {
        const ids = IDS[c] ?? [];
        let best = ids[0];
        for (const id of ids.slice(0, 200)) if ((await flagsOf(d.A, id)) !== 0) { best = id; break; }
        pick[c] = best;
        orig[c] = best === undefined ? undefined : await flagsOf(d.A, best);
      }
      t.note(`one trainer per category (the first with flags, else the lowest id): ${CATS.map((c) => `${c} ${pick[c]} (${hex(orig[c] ?? 0)})`).join(', ')}`);
      t.check('(1) every category has a trainer in this game\'s table', CATS.every((c) => pick[c] !== undefined && pick[c] < COUNT), JSON.stringify(pick));
      const site = SITE ? async () => d.A.r16(SITE.at) : null;
      const readAll = async (e) => Object.fromEntries(await Promise.all(CATS.map(async (c) => [c, await flagsOf(e, pick[c])])));
      const confirm = async (what, levels) => {
        const exp = Object.fromEntries(CATS.map((c) => [c, expectFor(levels, c, orig[c])]));
        const same = (got) => CATS.every((c) => got[c] === exp[c]);
        const took = await d.until(async () => same(await readAll(d.A)) && same(await readAll(d.B)), { max: 600 });
        const a = await readAll(d.A), b = await readAll(d.B);
        const show = (o) => CATS.map((c) => `${c} ${hex(o[c])}`).join(' ');
        t.check(`(1) ${what}: each category's trainer holds the flags of its level`, took >= 0 && same(a) && same(b),
          `after ${took} frames: A ${show(a)}; B ${show(b)}; wanted ${show(exp)}`);
        if (site) {
          const act = Object.values(levels).some((l) => l !== 'original');
          const have = await site();
          t.check(`(1) ${what}: Radical Red's GetAIFlags site is ${act ? 'the nop' : 'the original'}`, have === (act ? SITE.on : SITE.orig), `${hex(have)} (original ${hex(SITE.orig)}, nop ${hex(SITE.on)})`);
        }
      };
      await confirm('before any rule', uniform('original'));
      for (const lv of ['very_easy', 'easy', 'hard', 'extreme', 'original']) {
        await rule(d, 'ai_level', lv);
        await confirm(`ai_level ${lv}`, uniform(lv));
      }
      // Custom: each category at another level
      const mix = { route: 'very_easy', gym: 'easy', leader: 'hard', rival: 'extreme', evil: 'original', elite: 'hard', post: 'easy' };
      for (const c of CATS) await rule(d, `ai_cat_${c}`, mix[c]);
      await rule(d, 'ai_level', 'custom');
      await confirm('Custom with each category at another level', mix);
      // Custom with every category original writes nothing
      for (const c of CATS) await rule(d, `ai_cat_${c}`, 'original');
      await confirm('Custom with every category original', uniform('original'));
      // a Custom category changed alone
      await rule(d, 'ai_cat_leader', 'extreme');
      await confirm('Custom with the leaders at Extreme and the rest original', { ...uniform('original'), leader: 'extreme' });
      await rule(d, 'ai_level', 'original');
      await confirm('back to ai_level original (the originals put back)', uniform('original'));
    } finally { await d.close(); }
  }

  if (want(2)) { // ---- (2) in force, the route pair (on the Gen 3 originals too, at Hard and Easy)
    const run = async (level) => {
      const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
      try {
        await d.connect();
        if (level !== 'original') await rule(d, 'ai_level', level);
        await d.step(60);
        await giveOwn(d.A, strong(PLACE.evolve.from, [[GROWL, 40], [TACKLE, 35]])); await giveOwn(d.B, strong(PLACE.evolveB.from, [[GROWL, 40], [TACKLE, 35]]));
        await d.A.lua(recLua());
        const turn = await startBattle(d);
        let rec = [];
        class Stop extends Error {}
        try {
          await fightToEnd(d, { max: 400, each: async () => { rec = await recorded(d.A); if (new Set(rec.map((r) => r.b)).size >= 2) throw new Stop(); } });
        } catch (e) { if (!(e instanceof Stop)) throw e; }
        rec = await recorded(d.A);
        return { turn, rec, seen: [...new Set(rec.map((r) => r.flags))] };
      } finally { await d.close(); }
    };
    if (RR) {
      const base = await run('original');
      t.check('(2) Radical Red at Original: the flags in force are its own (7, or 5 for the trainer ids 917-921)', base.turn && base.seen.length > 0 && base.seen.every((f) => f === 7 || f === 5),
        `in force ${base.seen.map(hex).join(',') || 'none'}: ${base.rec.map((r) => `${r.b}:${hex(r.flags)}`).join(' ')}`);
    }
    if (!CFRU) { // Emerald, FireRed, LeafGreen: Hard is flags | 7 on every trainer, Easy keeps at most the bad-move check
      const hard = await run('hard');
      t.check(`(2) ${REC.id} at Hard: the opponents run with the basic and viability checks at least (the AI loop shifts the flags right as it runs each script, so 0x7 may be seen as 0x3 or 0x1; the readback in (1) proves the table)`,
        hard.turn && hard.seen.length > 0 && hard.seen.every((f) => [7, 3, 1].includes(f & 7)), `in force ${hard.seen.map(hex).join(',') || 'none'}: ${hard.rec.map((r) => `${r.b}:${hex(r.flags)}`).join(' ')}`);
      const ez = await run('easy');
      t.check(`(2) ${REC.id} at Easy: the opponents run with the bad-move check at most`, ez.turn && ez.seen.every((f) => (f & 6) === 0),
        `in force ${ez.seen.map(hex).join(',') || 'none'}`);
      return;
    }
    const easy = await run('easy');
    const ok = easy.turn && easy.seen.length > 0 && easy.seen.every((f) => (f & 6) === 0 && (f & 1) === 1);
    t.check(`(2) ${REC.id} at Easy: the opponents run with the bad-move check only`, ok,
      `in force ${easy.seen.map(hex).join(',') || 'none'}: ${easy.rec.map((r) => `${r.b}:${hex(r.flags)}`).join(' ')}`);
  }
}
