// SPDX-License-Identifier: GPL-3.0-or-later

// difficulty-ladder's arm cache keys and the head-to-head party sizes, kept apart from the scenario so a plain node test can import them. The singles keys are the ones the first arms were cached under and never change.
export const BMODES = ['singles', 'doubles'];
export const ladderKey = (level, bmode, m = null) => `${bmode === 'doubles' ? 'L2' : 'L'}-${level}${m === null ? '' : `-m${m}`}`;
// the head-to-head arm with `hi` on the enemy side and `lo` on the player side: `HD-` in singles, `HD2-` in doubles
export const h2hKey = (hi, lo, bmode, m = null) => `${bmode === 'doubles' ? 'HD2' : 'HD'}-${hi}-over-${lo}${m === null ? '' : `-m${m}`}`;
// the smallest party the drawn trainers must have: a doubles battle needs two mons
export const minPartyOf = (bmode) => (bmode === 'doubles' ? 2 : 1);


// ---- the tuned steps of the difficulty retune
// A seat is a flag level plus the knob it runs on top: `<level>[+<knob><value>]`, the level one of LEVELS (very_easy .. extreme) and the
// knob s (blunder rate), h (flag mix), q (search mix), or d (the least-expected-damage replacement) or m (the
// half damage, half random replacement), both a gate rate 0..1 over Original's flags. A level alone is today's flags with no knob. Values to two decimals; no '@' or
// ':' (the text is a file name and an environment value).
export const SEAT_LEVELS = ['very_easy', 'easy', 'original', 'hard', 'extreme'];
export const KNOBS = { s: 2, h: 1, q: 1, d: 1, m: 1 };
// the replacement policy (lib/tune.lua) a gate-rate knob names
export const POLICY_OF = { d: 'damage', m: 'mix' };
export function parseSeat(text) {
  const m = /^([a-z_]+)(?:\+([shqdm])(\d+(?:\.\d+)?))?$/.exec(String(text).trim());
  if (!m || !SEAT_LEVELS.includes(m[1])) throw new Error(`tune seat "${text}": expected <level>[+<s|h|q|d|m><value>] with a level of ${SEAT_LEVELS.join(', ')}`);
  const seat = { level: m[1], s: 0, h: 0, q: 0, d: 0, m: 0 };
  if (m[2]) {
    const v = Number(m[3]);
    if (v > KNOBS[m[2]]) throw new Error(`tune seat "${text}": ${m[2]} goes up to ${KNOBS[m[2]]}`);
    if (Math.abs(v - Number(v.toFixed(2))) > 1e-9) throw new Error(`tune seat "${text}": two decimals at most`);
    seat[m[2]] = v;
  }
  return seat;
}
// the canonical text of a seat (a knob at 0 is no knob): the cache key's part
export function seatText(seat) {
  for (const k of Object.keys(KNOBS)) if (seat[k] > 0) return `${seat.level}+${k}${Number(seat[k].toFixed(2))}`;
  return seat.level;
}
// DIFFICULTY_LADDER_TUNE: `lo=<seat>,hi=<seat>`, the lower and the higher side of one step
export function parseTune(text) {
  const out = {};
  for (const part of String(text).split(',')) {
    const m = /^(lo|hi)=(.+)$/.exec(part.trim());
    if (!m || out[m[1]]) throw new Error(`DIFFICULTY_LADDER_TUNE "${text}": expected lo=<seat>,hi=<seat>`);
    out[m[1]] = parseSeat(m[2]);
  }
  if (!out.lo || !out.hi) throw new Error(`DIFFICULTY_LADDER_TUNE "${text}": expected lo=<seat>,hi=<seat>`);
  return out;
}
// the tuned head-to-head arm with `hi` on the enemy side: `HT-` in singles, `HT2-` in doubles (apart from the HD arms)
export const tuneKey = (hi, lo, bmode) => `${bmode === 'doubles' ? 'HT2' : 'HT'}-${seatText(hi)}-over-${seatText(lo)}`;
// A step whose higher seat runs the search (q > 0) cannot be played from the player side (the hook drives the enemy seat only): it is
// read in one orientation and the side bias taken out with the mirror arm (both seats the lower one). The neutral share of the higher
// seat is the logit difference of the two enemy-side rates, as extreme-plus-singles-strength read it.
export const logit = (p) => Math.log(p / (1 - p));
export const unlogit = (x) => 1 / (1 + Math.exp(-x));
export function mirrorShare(arm, mirror) {
  // arm, mirror: { k, d } = the enemy side's wins over decided battles
  const clamp = (k, d) => Math.min(Math.max((k + 0.5) / (d + 1), 1e-6), 1 - 1e-6); // half-count: a 0 or d never reads as +-infinity
  const pa = clamp(arm.k, arm.d), pm = clamp(mirror.k, mirror.d);
  const x = logit(pa) - logit(pm);
  const v = 1 / (arm.d * pa * (1 - pa)) + 1 / (mirror.d * pm * (1 - pm));
  const se = Math.sqrt(v);
  return { share: unlogit(x), ci: [unlogit(x - 1.96 * se), unlogit(x + 1.96 * se)], d: arm.d + mirror.d };
}
// the mirror arm of a search step: both seats the lower one, so the arena's side bias can be read alone
// (`vs`: the level the draw compares with, for a step read on the trainers it changes only: the mirror arm is then on those trainers)
export const mirrorKey = (lo, bmode, vs = null) => `${bmode === 'doubles' ? 'HTM2' : 'HTM'}-${seatText(lo)}${vs ? `-vs-${vs}` : ''}`;
// A seat as the arena plays it (the bench's seat semantics): a knob not engaged is today's flags of the level; a
// blunder (s) or a flag mix (0 < h < 1) starts from Original's flags; h = 1 is today's Hard; a search mix (q) starts from Hard's flags
// and runs the hook on the enemy seat. `levels` is ai-levels-per-engine's LEVELS (name -> (own) => flags). Returns { flags, tune, q, base } where
// tune is { s, h } for the Lua tuner or null, q the search mix or null, base the name of the level whose flags the seat starts from.
export function seatArena(seat, levels) {
  if (seat.q > 0) return { flags: levels.hard, tune: null, q: seat.q, base: 'hard' };
  if (seat.s > 0) return { flags: levels.original, tune: { s: seat.s, h: 0 }, q: null, base: 'original' };
  for (const k of Object.keys(POLICY_OF)) if (seat[k] > 0) return { flags: levels.original, tune: { s: seat[k], h: 0, policy: POLICY_OF[k] }, q: null, base: 'original' };
  if (seat.h >= 1) return { flags: levels.hard, tune: null, q: null, base: 'hard' };
  if (seat.h > 0) return { flags: levels.original, tune: { s: 0, h: seat.h }, q: null, base: 'original' };
  return { flags: levels[seat.level], tune: null, q: null, base: seat.level };
}
export const wilsonOf = (k, n, z = 1.96) => {
  if (!n) return [0, 1];
  const p = k / n, d = 1 + z * z / n, c = p + z * z / (2 * n), m = z * Math.sqrt(p * (1 - p) / n + z * z / (4 * n * n));
  return [Math.max(0, (c - m) / d), Math.min(1, (c + m) / d)];
};
// The higher seat's share of one step from its arms: `a` the arms with the higher seat on the enemy side, and `b` those with it
// on the player side (a head to head: pooled wins over decided battles), or `m` the mirror arms (a search step: the logit difference
// against the mirror). Every arm is { wins, losses } of the player side as arena() reports it.
export function stepShare({ a, b = [], m = [] }) {
  const sum = (arms, f) => arms.reduce((s, x) => s + f(x), 0);
  if (m.length) {
    const arm = { k: sum(a, (x) => x.losses), d: sum(a, (x) => x.wins + x.losses) };
    const mir = { k: sum(m, (x) => x.losses), d: sum(m, (x) => x.wins + x.losses) };
    return mirrorShare(arm, mir);
  }
  const k = sum(a, (x) => x.losses) + sum(b, (x) => x.wins), d = sum(a, (x) => x.wins + x.losses) + sum(b, (x) => x.wins + x.losses);
  return { share: d ? k / d : 0, ci: wilsonOf(k, d), d };
}
