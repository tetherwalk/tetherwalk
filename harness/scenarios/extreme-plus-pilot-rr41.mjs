// SPDX-License-Identifier: GPL-3.0-or-later

// The Extreme+ go/no-go pilot on Radical Red 4.1 : Extreme+ against CFRU's native AI in seeded pair (doubles)
// trainer battles, the same seed and the same battle draws in both arms. Bench only: the Extreme+ hook (extreme-plus-hook's doubles team, the one
// extreme-plus-play-path drives through the play path on vanilla) is forced on for the measured seat (the enemy seat, the AI side) inside the arena; the
// play path itself is measured with COOP_XRR5_PLAY=1 below.
//   plus    the enemy seat's battlers 1 and 3 are decided by the hook (x3DoublesLua), the player seat is CFRU's native AI
//   native  no Lua at all: both seats are CFRU's native AI (the baseline)
// Both seats carry the native Extreme flags, as the extreme-plus-play-path gate does. N = COOP_XRRP_N (default 50), seed COOP_XRRP_SEED
// (default 4315); the arms run in two emulators at once. The number is the AI side's win-rate difference (plus minus native) in pp
// with a Newcombe-Wilson 95 % interval; the paired reading (battles that went the other way) is printed too: the arms face the same
// trainer, party and battle seed per index, but a different choice of moves changes the rest of a battle, so it is not a paired test.
import { writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { LOCAL } from '../lib/emu.mjs';
import { REC, K } from '../lib/addr.mjs';
import { arena } from '../arena.mjs';
import { EXTREME, x3DoublesLua, notesOf } from './extreme-plus-hook.mjs';
import { wilson } from './extreme-plus-singles-strength.mjs';
import { playLua } from './extreme-plus-play-path.mjs';

export const title = 'Extreme+ vs CFRU\'s native AI on Radical Red (bench only): the go/no-go pilot in pair battles';
export const unlocked = true;
export const ROMS = ['rr41'];
export function skip() {
  if (!K.CFRU_MOVE_REPLY || !K.CFRU_CMS_MEGA) return `no CFRU controller reply on ${REC.id} (Radical Red 4.1 only)`;
  if (!K.CFRU_ORACLE || !K.CFRU_NEW_BS) return `no damage oracle or CFRU battle struct on ${REC.id}`;
  return undefined;
}

// (X-RR4) COOP_EXTREME_PLUS_PLAY_PATH_GATE=1 turns the pilot into the shipping gate, read the way extreme-plus-play-path.mjs reads it: N = COOP_EXTREME_PLUS_PLAY_PATH_GATE_N (default 200), seed
// COOP_EXTREME_PLUS_PLAY_PATH_GATE_SEED (default 4315), and the pass rule (doubles only): Extreme+ at least GATE_PP over the native arm with no crash, timeout,
// stall or hook error. Without it the pilot's N / seed variables apply and no pass rule is checked.
const GATE = process.env.COOP_EXTREME_PLUS_PLAY_PATH_GATE === '1';
const GATE_PP = 15;
const N = Number(GATE ? process.env.COOP_EXTREME_PLUS_PLAY_PATH_GATE_N ?? 200 : process.env.COOP_XRRP_N ?? 50);
const SEED = Number(GATE ? process.env.COOP_EXTREME_PLUS_PLAY_PATH_GATE_SEED ?? 4315 : process.env.COOP_XRRP_SEED ?? 4315);
// COOP_XRR5_PLAY=1 measures the REAL play path instead of the arena's forced hook: the arena's own hook is replaced by a bare Coop that
// calls Coop:_aiplus_tick once a frame (extreme-plus-play-path.mjs playLua), fed what Pair holds in a pair battle of the master with the rules of a player who
// chose Extreme with Extreme+ on (rules.merge({ ai_level = "extreme" })): lib/aiplus_play.lua's gate (aiplus.capable() from rr41's data) decides
// whether the hook runs. The result file carries `play` and the note `pl_want` must be 1 in every battle (the gate said yes).
const PLAY = process.env.COOP_XRR5_PLAY === '1';
const MAXF = 120000;
const pct = (x) => `${(100 * x).toFixed(1)} %`;

// Newcombe's hybrid score interval for partner-avatar-follows - story-flags-shared (two independent proportions, Wilson limits)
export function newcombe(k1, n1, k2, n2) {
  const p1 = n1 ? k1 / n1 : 0, p2 = n2 ? k2 / n2 : 0;
  const [l1, u1] = wilson(k1, n1), [l2, u2] = wilson(k2, n2);
  return [p1 - p2 - Math.sqrt((p1 - l1) ** 2 + (u2 - p2) ** 2), p1 - p2 + Math.sqrt((u1 - p1) ** 2 + (p2 - l2) ** 2)];
}

export default async function (t, states) {
  const t0 = Date.now();
  const run = (name, lua) => arena({ state: states.littleroot, mode: 'doubles', n: N, seed: SEED, maxFrames: MAXF, maxParty: 4,
    enemy: { flags: EXTREME }, player: { flags: EXTREME }, lua, name: `extreme-plus-pilot-rr41-${name}` });
  const plusLua = PLAY ? playLua({ pair: '{ id = 0 }', rules: 'rules.merge({ ai_level = "extreme" })', gate: true }) : x3DoublesLua({});
  const [plus, nat] = await Promise.all([run(PLAY ? 'play' : 'plus', plusLua), run('native')]);
  const sum = (r) => {
    const ai = r.losses, decided = r.losses + r.wins; // the arena's rates are the player seat's: the AI side is the enemy
    return { n: r.n, ai, player: r.wins, drew: r.draws, timeout: r.timeouts, stall: r.stalls, crash: r.crashes, decided,
      rate: decided ? ai / decided : 0, ci: wilson(ai, decided), turns: r.turns.mean };
  };
  const sp = sum(plus), sn = sum(nat);
  const [lo, hi] = newcombe(sp.ai, sp.decided, sn.ai, sn.decided);
  const diff = (sp.rate - sn.rate) * 100;
  let gain = 0, loss = 0, same = 0;
  const m = Math.min(plus.results.length, nat.results.length);
  for (let i = 0; i < m; i++) {
    if (plus.results[i].trainer === nat.results[i].trainer) same++;
    const a = plus.results[i].res === 'lost', b = nat.results[i].res === 'lost';
    if (a && !b) gain++;
    if (!a && b) loss++;
  }
  const ns = plus.results.map((x) => notesOf(x.notes));
  const tot = (k) => ns.reduce((s, x) => s + (x[k] || 0), 0);
  const fbs = {};
  for (const x of ns) for (const [k, v] of Object.entries(x)) if (k.startsWith('x3fb_')) fbs[k.slice(5)] = (fbs[k.slice(5)] || 0) + v;
  const fb = Object.entries(fbs).map(([k, v]) => `${k} ${v}`).join(', ') || 'none';
  const line = (name, s) => `${name}: N=${s.n}, AI side won ${s.ai}, lost ${s.player}, drew ${s.drew}, timeout ${s.timeout}, stall ${s.stall}, ` +
    `crash ${s.crash}; AI win rate ${pct(s.rate)} [${pct(s.ci[0])}, ${pct(s.ci[1])}] over ${s.decided} decided; ${s.turns.toFixed(1)} turns mean`;
  t.note(`${REC.id}, doubles pilot, seed ${SEED}, ${((Date.now() - t0) / 1000).toFixed(0)} s`);
  t.note(line('Extreme+ hook (enemy seat) vs CFRU native', sp));
  t.note(line('CFRU native vs CFRU native (baseline)', sn));
  t.note(`DIFFERENCE ${diff >= 0 ? '+' : ''}${diff.toFixed(1)} pp, 95 % interval [${(lo * 100).toFixed(1)}, ${(hi * 100).toFixed(1)}] pp (Newcombe-Wilson)`);
  t.note(`same trainer at the same index in ${same} of ${m} battles; Extreme+ won where native lost ${gain}, the reverse ${loss}`);
  if (PLAY) {
    const want = ns.filter((x) => x.pl_want === 1).length, errs = ns.filter((x) => x.pl_err).length;
    t.note(`play path: the gate said yes in ${want} of ${ns.length} battles, the tick was active in ${ns.filter((x) => x.pl_on > 0).length}, play errors in ${errs}`);
    t.check('the play path decided in every battle (aiplus.capable() true on this game) with no play error', want === ns.length && errs === 0, `${want} of ${ns.length}, ${errs} errors`);
  }
  t.note(`hook: answered ${tot('x3ans')}, errors ${tot('x3err')}, fell back ${tot('x3fb')} (${fb}), refused ${fbs.asked || 0}`);
  for (const [k, r] of [['plus', plus], ['native', nat]]) for (const x of r.results) t.note(`${k} #${x.i} trainer ${x.trainer}: ${x.res} in ${x.turns} turns (${x.notes})`);
  writeFileSync(join(LOCAL, `extreme-plus-pilot-rr41-${PLAY ? 'play-' : ''}${GATE ? 'gate' : 'pilot'}-s${SEED}-n${N}.json`), JSON.stringify({ rom: REC.id, seed: SEED, n: N, plus: sp, native: sn, diffPp: diff,
    ci95Pp: [lo * 100, hi * 100], gain, loss, same, fb: fbs, answered: tot('x3ans'), errors: tot('x3err'),
    rows: { plus: plus.results.map((x) => ({ trainer: x.trainer, res: x.res, turns: x.turns, notes: x.notes })),
      native: nat.results.map((x) => ({ trainer: x.trainer, res: x.res, turns: x.turns, notes: x.notes })) } }));
  t.check(`${N} pair battles per arm ran, none crashed or timed out`, sp.n === N && sn.n === N && sp.crash + sn.crash + sp.timeout + sn.timeout === 0,
    `plus ${sp.n} (${sp.crash} crashed, ${sp.timeout} timed out, ${sp.stall} stalled), native ${sn.n} (${sn.crash}, ${sn.timeout}, ${sn.stall})`);
  t.check('the hook answered and raised no error, no refused reply', tot('x3ans') > 0 && tot('x3err') === 0 && (fbs.asked || 0) === 0,
    `${tot('x3ans')} answers, ${tot('x3err')} errors, ${fbs.asked || 0} refused`);
  if (GATE) {
    const clean = sp.crash + sn.crash + sp.timeout + sn.timeout + sp.stall + sn.stall + tot('x3err') === 0;
    t.note(`GATE ${diff >= GATE_PP && clean ? 'PASS' : 'FAIL'}: ${diff.toFixed(1)} pp against the +${GATE_PP} pp line, errors ${clean ? 'none' : 'present'}`);
    t.check(`gate: Extreme+ at least +${GATE_PP} pp over CFRU's native AI, with 0 crashes, timeouts, stalls and hook errors`, diff >= GATE_PP && clean,
      `${diff.toFixed(1)} pp [${(lo * 100).toFixed(1)}, ${(hi * 100).toFixed(1)}]`);
  }
  t.check('both arms drew the same trainers', same === m, `${same} of ${m}`);
}
