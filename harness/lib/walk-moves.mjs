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
const POWER = { 1: [40, 1], 10: [40, 0], 22: [35, 12], 24: [60, 1], 33: [35, 0], 44: [60, 17], 52: [40, 10], 55: [40, 11], 64: [35, 2], 71: [20, 12],
  72: [40, 12], 75: [55, 12], 98: [40, 0], 145: [20, 11], 341: [55, 4], 345: [60, 12] };
// Generation 3's type numbers (9 is unused, 8 is Steel). attack type -> { weak to it, resist it, immune }
const CHART = {
  0: { half: [5, 8], none: [7] },
  1: { twice: [0, 5, 8, 15, 17], half: [2, 3, 6, 14], none: [7] },
  2: { twice: [1, 6, 12], half: [5, 8, 13] },
  4: { twice: [3, 5, 8, 10, 13], half: [6, 12], none: [2] },
  10: { twice: [6, 8, 12, 15], half: [5, 10, 11, 16] },
  11: { twice: [4, 5, 10], half: [11, 12, 16] },
  12: { twice: [4, 5, 11], half: [2, 3, 6, 8, 10, 12, 16] },
  17: { twice: [7, 14], half: [1, 8, 17] },
};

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
