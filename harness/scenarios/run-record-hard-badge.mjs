// SPDX-License-Identifier: GPL-3.0-or-later

// run-record-hard-badge: the run record "RUN1" and the Hard badge (id "extreme"; on Radical Red only with Extreme+) (lua/lib/runrec.lua).
// The record lives in the save home (+0xC0) of each game; the first battle of a pair writes the rules in force into it, later battles
// compare, a manual load of a checkpoint counts into it, the credits mark it done; the badge is read from it and goes on the status line
// (x.run) of both hosts.
//   (1) Extreme kept to the end: the first battle (the route pair, a real battle-start edge) records Extreme in both games; the game clear
//       gives the badge "extreme" on both hosts. An auto-reconnect load (B's app closes and opens again, both load the newest autosave)
//       does not void it; a manual load of a slot (cp_load) does: loads = 1 and no badge, on both.
//   (2) Lowered: Hard on a hack that has no AI flag above 7 (Radical Red) is recorded as Extreme; a game
//       that started on Extreme and has the AI lowered (with the partner's yes, the rule-lock) before its next battle start earns "extreme*".
// Invented setup (the bench states are past the starter): the record is erased and the "starter" flag cleared for one look so it is made
// as a new game's is (born_fresh), then the flag is put back; (2)'s first battle is written by the same function the battle-start edge
// calls (runrec.battle) and its second one is a real battle; the game clear flag is set by the bench.
// Single sections: COOP_P312=1,2
//   COOP_ROM=<base> [COOP_PATCH=<hack>] COOP_BENCH_UNLOCK=<id> COOP_LOCAL=.local-<id> node harness/run.mjs run-record-hard-badge
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { Emu, LUA_MAIN } from '../lib/emu.mjs';
import { inOverworld, giveOwn } from '../lib/game.mjs';
import { startBattle, strong, fightToEnd, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { PLACE, REC } from '../lib/addr.mjs';

export const title = 'the run record: first battle, Hard badge (id extreme; on Radical Red only with Extreme+) at the game clear, lowered, manual load voids, auto-reconnect load does not';
export const unlocked = true;
export function skip() {
  if (REC.engine === 'expansion') return `${REC.id} runs the expansion engine, whose trainer table is not the Gen 3 one (ai_level is lacked there)`;
  return undefined;
}

// The badge belongs to the game's top real level: Original on Radical Red (one AI table for every trainer), Hard everywhere else
const RR41 = REC.id === 'rr41';
// Radical Red's top real level is Original, so no level earns the badge; its
// run record stores Original/Extreme as 2. The badge there is earned by a run that played Extreme+ in its pair battles the whole way (the record's
// plus key; Extreme in this scenario switches Extreme+ on, ai_plus defaults true): section (1) therefore ends with "extreme" on both hosts. Lowered
// or Original-only runs (2a, 2b) earn none. Elsewhere the top real level is recorded as 4 and earns the badge.
const TOP = RR41 ? 2 : 4;
const BADGE = 'extreme';
const BADGE_STAR = RR41 ? null : 'extreme*';
const creditsSeen = async (d) => (await ledger(d.A)).credits === true && (await ledger(d.B)).credits === true;
const want = (n) => !process.env.COOP_P312 || process.env.COOP_P312.split(',').includes(String(n));
const lua = (e, x) => e.lua(`return tostring(${x})`);

// A started game's Challenge rules change only with the partner's yes (the rule-lock, as qol-challenge-settings and ai-level-flags)
async function rule(d, k, v) {
  let ok = await d.A.lua(`return tostring((coop.client:set_rule("${k}", "${v}")))`);
  if (ok === 'false' && await d.until(async () => Number(await d.B.lua('return tostring(#coop.client.reqs)')) > 0, { max: 300 }) >= 0) {
    await d.B.lua('return tostring((coop.client:answer_request(coop.client.reqs[1].id, true)))');
    ok = (await d.until(async () => (await d.A.lua(`return tostring(coop.client:_rules().${k})`)) === v, { max: 300 })) >= 0 ? 'true' : 'false';
  }
  const got = await d.until(async () => (await d.B.lua(`return tostring(coop.client:_rules().${k})`)) === v, { max: 300 });
  if (ok !== 'true' || got < 0) throw new Error(`rule ${k} = ${v}: set ${ok}, reaches B ${got >= 0}`);
}

// the record as the game itself reads it (lib/achieve.lua's ledger), and the badge on the status line (x.run)
export const ledger = async (e) => JSON.parse(await e.lua('return require("lib.json").encode(require("lib.achieve").ledger(coop.client.save.mem) or {})'));
const shown = async (e) => JSON.parse(await e.lua('return require("lib.json").encode(coop.client.x.run or {})'));
const badges = async (d) => [(await shown(d.A)).badge ?? null, (await shown(d.B)).badge ?? null];

// A new game's record: erased, the starter flag cleared for one look, then put back
const RESET = `local c = coop.client; local s = c.save; local rr = require("lib.runrec"); local K = require("data.symbols").const
local a = s:home() + rr.OFF
for i = 0, rr.SIZE - 4, 4 do s.mem.write32(a + i, 0) end
local CLEAR = require("data.flags").named.FLAG_SYS_GAME_CLEAR
s:write_flag(K.FLAG_SYS_POKEMON_GET, 0); s:write_flag(CLEAR, 0)
c.run_in_battle = nil; c.x.run_key = nil; c.x.run = nil
c:_run_tick()
s:write_flag(K.FLAG_SYS_POKEMON_GET, 1)
return "ok"`;
export const reset = async (d) => { for (const e of [d.A, d.B]) await e.lua(RESET); };
export const clear = (e) => e.lua('coop.client.save:write_flag(require("data.flags").named.FLAG_SYS_GAME_CLEAR, 1); return "ok"');
const seeded = (e) => e.lua('local c = coop.client; return tostring(require("lib.runrec").battle(c.save, c:_rules(), false))');
const quiet = async (d) => (await lua(d.A, 'coop.client.cp_expect')) === 'nil' && (await lua(d.B, 'coop.client.cp_expect')) === 'nil'
  && (await lua(d.A, 'coop.client.cp_out')) === 'nil' && (await lua(d.A, 'coop.client.cp_load_now')) === 'nil' && (await lua(d.B, 'coop.client.cp_load_now')) === 'nil'
  && (await inOverworld(d.A)) && (await inOverworld(d.B));
// each player's own strong level 50 Pokémon (as ai-level-flags (2)): Radical Red's route pair needs them to be fought
export const strongOnes = async (d) => {
  await giveOwn(d.A, strong(PLACE.evolve.from, [[GROWL, 40], [TACKLE, 35]]));
  await giveOwn(d.B, strong(PLACE.evolveB.from, [[GROWL, 40], [TACKLE, 35]]));
};
const newest = (e) => e.lua('local c = coop.client; local d = c.cp and c.cp_pair and c.cp.idx.pairs[c.cp_pair]; return d and d.auto[1] and d.auto[1].id or ""');

export default async function (t, states) {
  if (want(1)) {
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      const code = await d.connect();
      await d.step(60);
      await reset(d);
      const fresh = [await ledger(d.A), await ledger(d.B)];
      t.check('(1) a new game: the record exists in both games, born fresh, no battle yet, no badge',
        fresh.every((L) => L.born_fresh === true && !L.first_battle && L.loads === 0), JSON.stringify(fresh));
      await rule(d, 'ai_level', 'extreme');
      await strongOnes(d);
      const turn = await startBattle(d);
      const first = await d.until(async () => (await ledger(d.A)).first_battle === true && (await ledger(d.B)).first_battle === true, { max: 600 });
      const [la, lb] = [await ledger(d.A), await ledger(d.B)];
      t.check('(1) the first battle of the pair writes the rules in force into both records: Extreme', turn && first >= 0 && la.ai === TOP && lb.ai === TOP && !la.level_lowered,
        `turn ${turn}; ${first} frames; A ai ${la.ai} B ai ${lb.ai}`);
      await fightToEnd(d, { max: 1500 });
      t.check('(1) no badge before the credits', (await badges(d)).every((b) => b === null), JSON.stringify(await badges(d)));
      await clear(d.A); await clear(d.B);
      const got = await d.until(async () => (await creditsSeen(d)) && (await badges(d)).every((b) => b === BADGE), { max: 300 });
      t.check('(1) Extreme kept to the game clear' + (RR41 ? ' with Extreme+ in the pair battles' : '') + ': the badge "extreme" on both hosts', got >= 0, `${got} frames; ${JSON.stringify(await badges(d))}; ${JSON.stringify(await ledger(d.A))}; cheats ${await lua(d.A, 'require("lib.cheats").on(coop.client.save)')}; run_err ${await lua(d.A, 'coop.client.run_err')}`);

      // a fresh autosave that holds the credits, then B's app closes and opens again: both load it by themselves (an auto load)
      await d.until(async () => (await quiet(d)) && (await lua(d.A, 'coop.client:_cp_calm()')) === 'true', { max: 1200 });
      const before = await newest(d.A);
      await d.A.lua('coop.client:_cp_take({}); return "ok"');
      const made = await d.until(async () => { const n = await newest(d.A); return n !== before && n === (await newest(d.B)); }, { max: 900 });
      const id = await newest(d.A);
      const oldB = d.B;
      d.net.cut(oldB); await oldB.close();
      const nb = await Emu.start({ name: 'B', scripts: [LUA_MAIN], sav: oldB.sav });
      d.B = nb;
      await nb.lua('require("lib.partner").APART = false; return "ok"');
      d.ports.set(nb, await d.net.portFor(nb));
      await d.step(120);
      await checkpointsOn(nb, { keep: true });
      await nb.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(nb)})`);
      const back = await d.until(async () => (await inOverworld(nb)) && (await newest(nb)) === id && (await quiet(d)), { max: 2400 });
      await d.step(120);
      const rl = [await ledger(d.A), await ledger(nb)];
      t.check('(1) an auto-reconnect load does not void the badge: still "extreme" on both, no manual load counted',
        made >= 0 && back >= 0 && (await badges(d)).every((b) => b === BADGE) && rl.every((L) => L.loads === 0),
        `autosave ${made}, rejoin ${back} frames; ${JSON.stringify(await badges(d))}; loads ${rl.map((L) => L.loads)}`);

      // a manual load (cp_load of a slot) voids it
      await d.until(() => quiet(d), { max: 600 });
      const ok = await lua(d.A, 'coop.cp_save(1)');
      const slot = await d.until(async () => {
        const g = (e) => e.lua('local c = coop.client; local d = c.cp and c.cp_pair and c.cp.idx.pairs[c.cp_pair]; return d and d.slots["1"] and d.slots["1"].id or ""');
        const a = await g(d.A); return a !== '' && a === (await g(d.B));
      }, { max: 900 });
      const sid = await d.A.lua('local c = coop.client; return c.cp.idx.pairs[c.cp_pair].slots["1"].id');
      await d.until(() => quiet(d), { max: 600 });
      const loaded = await lua(d.A, `coop.cp_load("${sid}")`);
      const voided = await d.until(async () => (await quiet(d)) && (await ledger(d.A)).loads === 1 && (await ledger(d.B)).loads === 1, { max: 1800 });
      await d.step(60);
      const ml = [await ledger(d.A), await ledger(d.B)];
      t.check('(1) a manual load of a slot voids it: loads = 1 and no badge, on both hosts',
        ok === 'true' && slot >= 0 && loaded === 'true' && voided >= 0 && (await badges(d)).every((b) => b === null) && ml.every((L) => L.ai === TOP),
        `cp_save ${ok}; cp_load ${loaded}; ${voided} frames; loads ${ml.map((L) => L.loads)}; ${JSON.stringify(await badges(d))}`);
    } finally { await d.close(); }
  }

  if (want(2)) {
    // ---- (2a) the top real level (Hard; Original on Radical Red) is recorded as Extreme
    const h = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await h.connect();
      await h.step(60);
      await reset(h);
      await rule(h, 'ai_level', RR41 ? 'original' : 'hard');
      await seeded(h.A); await seeded(h.B);
      const L = [await ledger(h.A), await ledger(h.B)];
      const want = TOP;
      t.check(`(2) ${RR41 ? 'Original' : 'Hard'} is recorded as Extreme (the game's top real level)`, L.every((x) => x.ai === want && x.first_battle === true),
        `ai ${L.map((x) => x.ai)} (want ${want})`);
    } finally { await h.close(); }

    // ---- (2b) started on Extreme, lowered before the next battle: "extreme*"
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      await d.step(60);
      await reset(d);
      await rule(d, 'ai_level', 'extreme');
      await seeded(d.A); await seeded(d.B);
      await rule(d, 'ai_level', RR41 ? 'easy' : 'original'); // below the top real level of the game
      await strongOnes(d);
      const turn = await startBattle(d);
      const low = await d.until(async () => (await ledger(d.A)).level_lowered === true && (await ledger(d.B)).level_lowered === true, { max: 600 });
      await fightToEnd(d, { max: 1500 });
      await clear(d.A); await clear(d.B);
      const got = await d.until(async () => (await creditsSeen(d)) && (await badges(d)).every((b) => b === BADGE_STAR), { max: 300 });
      t.check('(2) started on Extreme and lowered at the next battle: the badge "extreme*" on both hosts, level_lowered in both records',
        turn && low >= 0 && got >= 0, `turn ${turn}; lowered ${low}; ${got} frames; ${JSON.stringify(await badges(d))}`);
    } finally { await d.close(); }
  }
}
