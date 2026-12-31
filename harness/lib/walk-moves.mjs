// SPDX-License-Identifier: GPL-3.0-or-later

// Which move the walkthrough's player presses. The battle turns some down (no PP left, Disable, Torment, Taunt, a Choice item): it
// says why and opens the same list again, and a player picks another one. The guest's copy of the battle does not keep the PP up to
// date, so the numbers in memory are not enough: what the battle answered is.
const REFUSED = /no +PP|is +disabled|can'?t +use|only +allows|allows +only/i;

// What the battle offers when it asks for a move, read from the request itself (`b` = gBattleBufferA of that battler, after its 4-byte
// head): the moves with PP left, the Pokémon's species and its types. The game that joined fills gBattleMons in no pair battle, so
// there the request is the only place that has them.
export const REQUEST = { head: 4, bytes: 20 };
export function offered(b) {
  const moves = [0, 1, 2, 3].map((n) => ({ n, id: b.readUInt16LE(2 * n), pp: b[8 + n] })).filter((m) => m.id && m.pp > 0);
  return { moves, species: b.readUInt16LE(16), types: [b[18], b[19]] };
}

export class MoveMemory {
  constructor() { this.reset(); }

  // a new battle (or none)
  reset() { this.refused = new Set(); this.pressed = null; this.closed = false; this.said = ''; }

  // the list is not on screen this tick; `text` = the battle's message now. FireRed's list writes the move's type over the refusal as
  // it opens, so the refusal is read while it is said; the message that was there at the press is not about this move
  away(text = '') {
    if (this.pressed === null) return;
    this.closed = true;
    if (text !== this.said && REFUSED.test(text)) { this.refused.add(this.pressed); this.pressed = null; this.closed = false; }
  }

  // the list is open with `moves` ([{n, id, pp}]); `text` = the battle's last message. The moves worth pressing.
  open(moves, text) {
    if (this.pressed !== null && this.closed) {
      if (REFUSED.test(text)) this.refused.add(this.pressed);
      this.pressed = null; this.closed = false;
    }
    const left = moves.filter((m) => !this.refused.has(m.id));
    if (left.length) return left;
    this.refused.clear(); // a Disable wears off: all of them again
    return moves;
  }

  press(id, text = '') { this.pressed = id; this.closed = false; this.said = text; }
}

// Attacks the walk presses: id -> [power, type]
export const POWER = { 1: [40, 1], 10: [40, 0], 22: [35, 12], 24: [60, 1], 33: [35, 0], 44: [60, 17], 52: [40, 10], 55: [40, 11], 64: [35, 2], 71: [20, 12],
  72: [40, 12], 75: [55, 12], 98: [40, 0], 145: [20, 11], 189: [20, 4], 341: [55, 4], 345: [60, 12], 34: [85, 0], 15: [50, 0],
  // the moves of Emerald's late walk (lib/walk-league.mjs)
  53: [95, 10], 57: [95, 11], 58: [95, 15], 70: [80, 0], 127: [80, 11], 85: [95, 13], 94: [90, 14], 242: [80, 17], 247: [80, 7], 280: [75, 1], 309: [100, 8], 332: [60, 2], 337: [80, 16] };
// Generation 3's type numbers (9 is unused, 8 is Steel). attack type -> { weak to it, resist it, immune }
const CHART = {
  0: { half: [5, 8], none: [7] },
  1: { twice: [0, 5, 8, 15, 17], half: [2, 3, 6, 14], none: [7] },
  2: { twice: [1, 6, 12], half: [5, 8, 13] },
  4: { twice: [3, 5, 8, 10, 13], half: [6, 12], none: [2] },
  7: { twice: [7, 14], half: [8, 17], none: [0] },
  8: { twice: [5, 15], half: [8, 10, 11, 13] },
  13: { twice: [2, 11], half: [12, 13, 16], none: [4] },
  14: { twice: [1, 3], half: [8, 14], none: [17] },
  15: { twice: [2, 4, 12, 16], half: [8, 10, 11, 15] },
  16: { twice: [16], half: [8] },
  10: { twice: [6, 8, 12, 15], half: [5, 10, 11, 16] },
  11: { twice: [4, 5, 10], half: [11, 12, 16] },
  12: { twice: [4, 5, 11], half: [2, 3, 6, 8, 10, 12, 16] },
  15: { twice: [2, 4, 12, 16], half: [8, 10, 11, 15] },
  17: { twice: [7, 14], half: [1, 8, 17] },
};

// the rest of the attacking types, for moves read from the cartridge
Object.assign(CHART, {
  3: { twice: [12], half: [3, 4, 5, 7], none: [8] },
  5: { twice: [2, 6, 10, 15], half: [1, 4, 8] },
  6: { twice: [12, 14, 17], half: [1, 2, 3, 7, 8, 10] },
  7: { twice: [7, 14], half: [8, 17], none: [0] },
  8: { twice: [5, 15], half: [8, 10, 11, 13] },
  13: { twice: [2, 11], half: [12, 13, 16], none: [4] },
  14: { twice: [1, 3], half: [8, 14], none: [17] },
  16: { twice: [16], half: [8] },
  23: { twice: [1, 16, 17], half: [3, 8, 10] }, // Fairy, of the hacks that have it
});
// and what the older types do to a Fairy
for (const [type, how] of [[3, 'twice'], [8, 'twice'], [1, 'half'], [6, 'half'], [17, 'half'], [16, 'none']]) (CHART[type][how] ??= []).push(23);

export const newerSteel = () => { for (const type of [7, 17]) CHART[type].half = CHART[type].half.filter((t) => t !== 8); };

// Attacks a walk reads from its cartridge (id -> [power, type]), added to those above
export const addMoves = (table) => { for (const [id, v] of Object.entries(table)) if (v[0] && !POWER[id]) POWER[id] = v; };

// What an attack does to a foe of those types, relative to the others: power, own type, the foe's
export function strength(id, own, foe) {
  const [power, type] = POWER[id] ?? [0, 0], c = CHART[type];
  if (!power) return 0;
  let n = power * (own.includes(type) ? 1.5 : 1);
  for (const t of new Set(foe)) n *= c.none?.includes(t) ? 0 : c.twice?.includes(t) ? 2 : c.half?.includes(t) ? 0.5 : 1;
  return n;
}

// The move worth pressing against the foes still standing (their types): null when none of the moves is an attack known here, or
// none does anything to any of them
export function bestAttack(moves, own, foes) {
  let best = null, top = 0;
  for (const m of moves) {
    const n = foes.reduce((sum, foe) => sum + strength(m.id, own, foe), 0);
    if (n > top) { top = n; best = m; }
  }
  return best;
}

// The move and the foe worth aiming at, by the damage each would do: for a hack whose move table says which hit is special.
// Abilities that take a type whole (Levitate, Volt and Water Absorb, Lightning Rod, Flash Fire), Thick Fat and Wonder Guard
// and, by the numbers Radical Red gives them (past the 77 of the vanilla games), Dry Skin, Storm Drain, Sap Sipper, Motor Drive,
// Earth Eater and Well-Baked Body
const TAKEN = { 10: [13], 11: [11], 18: [10], 26: [4], 31: [13], 98: [11], 131: [11], 113: [12], 80: [13], 188: [4], 254: [10] };
const THICK_FAT = 47, WONDER_GUARD = 25;
// hit both foes: Acid, Surf, Blizzard, Razor Leaf, Rock Slide, Bubble, Icy Wind, Heat Wave, Air Cutter, Muddy Water, Swift
const SPREAD = [51, 57, 59, 75, 157, 145, 196, 257, 314, 330, 129];

export function effect(type, foe) {
  const c = CHART[type];
  if (!c || TAKEN[foe.ability]?.includes(type)) return 0;
  let n = foe.ability === THICK_FAT && (type === 10 || type === 15) ? 0.5 : 1;
  for (const t of new Set(foe.types)) n *= c.none?.includes(t) ? 0 : c.twice?.includes(t) ? 2 : c.half?.includes(t) ? 0.5 : 1;
  return foe.ability === WONDER_GUARD && n <= 1 ? 0 : n;
}

export function damage(id, me, foe, special) {
  const [power, type] = POWER[id] ?? [0, 0];
  if (!power) return 0;
  const hit = ((2 * me.level) / 5 + 2) * power * (special ? me.spa / (foe.spd || 1) : me.atk / (foe.def || 1));
  return (hit / 50 + 2) * (me.types.includes(type) ? 1.5 : 1) * effect(type, foe);
}

// `me`: { level, types, atk, spa }; `foes`: the standing ones, { b, hp, maxHp, types, ability, def, spd }; `special(id)`.
// The share of its HP each foe would lose, a knock-out worth more: { n: the move's slot, id, target: the foe's battler }, or null
export function aim(moves, me, foes, special) {
  let best = null, top = 0;
  for (const m of moves) {
    const hits = foes.map((foe) => {
      const n = damage(m.id, me, foe, special(m.id));
      return { b: foe.b, n: n ? Math.min(n, foe.hp) / (foe.maxHp || 1) + (n >= foe.hp ? 0.5 : 0) : 0 };
    });
    if (!hits.length) return null;
    const one = hits.reduce((a, b) => (b.n > a.n ? b : a));
    const n = SPREAD.includes(m.id) && hits.length > 1 ? hits.reduce((sum, h) => sum + h.n, 0) * 0.75 : one.n;
    if (n > top) { top = n; best = { n: m.n, id: m.id, target: one.b }; }
  }
  return best;
}

// Moves that hit several times in one turn: what one hit takes says little of the whole
const SEVERAL = [3, 4, 24, 31, 41, 42, 131, 140, 154, 155, 167, 198, 292, 331, 333, 350];
// Before a ball: the attack that takes the most from a wild Pokemon that is wanted and still leaves it standing, twice what the paper
// says allowed for (a critical hit, an item, a guess that falls short), as a player weakens it first. With a quarter of its HP left
// or less, or with no attack both safe and worth its turn, null: the ball
export function soften(moves, me, foe, special) {
  if (!foe?.hp || foe.hp * 4 <= foe.maxHp) return null;
  let best = null, top = foe.maxHp / 12;
  for (const m of moves) {
    if (!m.pp || SEVERAL.includes(m.id)) continue;
    const n = damage(m.id, me, foe, special(m.id));
    if (n > top && n * 2 < foe.hp) { top = n; best = { n: m.n, id: m.id, target: foe.b }; }
  }
  return best;
}
