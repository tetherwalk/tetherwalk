// SPDX-License-Identifier: GPL-3.0-or-later

// What a walk by keys needs of its team, for any game on the vanilla engine: the move data read from the cartridge (by symbol)
// and the answer to "delete a move to make room", as a player who wants the harder-hitting attacks gives it. No game's own
// data here: where and how far each walk trains is in its legs (walk-league.mjs, with the `train` step of walk-field.mjs).
import { KEY } from './emu.mjs';
import { cb2, PLAYER_PARTY } from './game.mjs';
import { K, sym } from './addr.mjs';
import { movesOf } from './walk-field.mjs';
import { addMoves } from './walk-moves.mjs';

const MOVES = 355, BYTES = 12; // struct BattleMove: effect, power, type, accuracy, pp ...
export const HMS = [15, 19, 57, 70, 127, 148, 249, 291];
// two turns for one hit (or a turn lost after it), and attacks that do not do what their power says
const SLOW = [13, 19, 63, 76, 91, 130, 143, 291, 376];
// 206, 610: False Swipe and Hold Back never knock out; 252, 389: Fake Out and Sucker Punch fail when pressed again and again
const NEVER = [68, 117, 120, 138, 153, 173, 206, 243, 252, 264, 389, 610, 714];
let table = null;

// 532, 544: Heavy Slam and Heat Crash keep a power of 1 in the table and take it from the weights: a heavy one hits hard with them
const BY_WEIGHT = [532, 544];
const worthAsAttack = (id, power, accuracy) => (BY_WEIGHT.includes(id) && power === 1 ? 80 : NEVER.includes(id) || power < 2 ? 0 : power * ((accuracy || 100) / 100) * (SLOW.includes(id) ? 0.5 : 1));
// Pound, Tackle and Water Gun as every Gen 3 cartridge keeps them: id -> [power, type]
const KNOWN = [[1, 40, 0], [33, 0, 0], [55, 40, 11]];

// A CFRU hack moves the move table and makes it longer, and the symbol still names the old one. Read from the cartridge's image
// alone: of every table of that shape (rows of 12 bytes with those moves at their ids) the longest is the one the game reads.
// Byte 10 of its rows is the physical (0), special (1) or status (2) split.
export function romMoves(rom) {
  const row = (at) => rom.subarray(at, at + BYTES), sane = (r) => r.length === BYTES && r[4] > 0 && r[4] <= 64 && r[3] <= 100 && r[2] < 32;
  let best = 0, rows = 0;
  for (let at = 0; at + 56 * BYTES < rom.length; at += 4) {
    if (!KNOWN.every(([id, power, type]) => (!power || rom[at + id * BYTES + 1] === power) && rom[at + id * BYTES + 2] === type && sane(row(at + id * BYTES)))) continue;
    let n = 1;
    while (sane(row(at + n * BYTES))) n++;
    if (n > rows) { best = at; rows = n; }
  }
  if (rows < MOVES) throw new Error('no move table found in the cartridge');
  table = {};
  for (let id = 1; id < rows; id++) {
    const [effect, power, type, accuracy] = row(best + id * BYTES);
    const split = row(best + id * BYTES)[10];
    // Explosion and the one-hit knock-outs are no attack a player leans on
    // 237 is Sucker Punch here: it fails under Psychic Terrain and against a foe that is not attacking
    table[id] = [effect === 7 || effect === 38 || effect === 237 || split === 2 ? 0 : worthAsAttack(id, power, accuracy), type, split, row(best + id * BYTES)];
  }
  addMoves(table);
  return table;
}

// id -> [power as an attack is worth, type]; null where the game keeps no such table
export async function moveTable(e) {
  if (table) return table;
  let at;
  try { at = sym('gBattleMoves'); } catch { return null; }
  const b = await e.rr(at, MOVES * BYTES);
  table = {};
  for (let id = 1; id < MOVES; id++) {
    const [, power, type, accuracy] = b.subarray(id * BYTES);
    table[id] = [worthAsAttack(id, power, accuracy), type];
  }
  addMoves(table);
  return table;
}

// The same table as the cartridge has it, for a plan of a whole turn (walk-plan.mjs): id -> { power, type, acc, prio, target,
// effect, special, status }. What fails when leaned on, or knocks out its own user, counts as no attack
const SUCKER_PUNCH = 237, FAILS = [7, 38, SUCKER_PUNCH, 242]; // Explosion, one-hit moves, Sucker Punch, Last Resort
export function planMoves(rom) {
  const t = romMoves(rom), out = {};
  for (const [id, [, type, split, raw]] of Object.entries(t)) {
    const fails = FAILS.includes(raw[0]) || NEVER.includes(+id);
    // (`blast`: what an explosion does, the defence counted by half, for a battle that is told to expect a foe's)
    out[id] = { ...(raw[0] === 7 ? { blast: 2 * raw[1] } : {}), ...(raw[0] === SUCKER_PUNCH ? { sure: raw[1] } : {}), power: fails ? 0 : raw[1] * (SLOW.includes(+id) ? 0.5 : 1), type, acc: raw[3], effect: raw[0], target: raw[6], prio: (raw[7] << 24) >> 24, special: split === 1, status: split === 2, touch: !!(raw[8] & 1) };
  }
  return out;
}

// Species id -> weight in the Pokedex's tenths of a kilo, found by their shape: the entries (36 bytes, height and weight 7/69,
// 10/130, 20/1000 for the first three) and the longest table of species to national numbers (1, 2, 3 ...)
export function romWeights(rom) {
  const u = (o) => rom.readUInt16LE(o), dex = [], nat = [];
  for (let o = 0; o + 4000 < rom.length; o += 2) {
    if (u(o) === 7 && u(o + 2) === 69 && u(o + 36) === 10 && u(o + 38) === 130 && u(o + 72) === 20 && u(o + 74) === 1000) dex.push(o);
    if (u(o) === 1 && u(o + 2) === 2 && u(o + 4) === 3 && u(o + 6) === 4 && u(o + 400) === 201 && u(o + 500) === 251) nat.push(o);
  }
  const d = dex.at(-1), n = nat.at(-1);
  return (species) => { const no = species ? u(n + 2 * (species - 1)) : 0; return no > 0 && no < 1100 ? u(d + 36 * (no - 1) + 2) : 0; };
}

const worth = (t, id, types) => (HMS.includes(id) ? Infinity : (t[id]?.[0] ?? 0) * (types.includes(t[id]?.[1]) ? 1.5 : 1));

// The slot (0..3) whose move makes way for `fresh`, or null when `fresh` is no better than any of them
export function forgetSlot(t, moves, fresh, types) {
  const have = moves.map((id) => (HMS.includes(id) ? Infinity : worth(t, id, types)));
  const low = Math.min(...have), new_ = (t[fresh]?.[0] ?? 0) * (types.includes(t[fresh]?.[1]) ? 1.5 : 1);
  return new_ > low ? have.indexOf(low) : null;
}

// The slot a machine taught from the bag goes over: a move the walk does not fight with, else the weakest. Never an HM's move:
// the game refuses to delete one, and asks again for ever
export function giveUpSlot(t, moves, keep) {
  const may = moves.map((id, i) => ({ id, i })).filter((m) => !HMS.includes(m.id));
  // (the least of them by what it is worth as an attack: two TMs taught one after the other both went into the first slot)
  const spare = may.filter((m) => !keep.includes(m.id)), worth = (m) => t?.[m.id]?.[0] ?? 0;
  return (spare.length ? spare : may).sort((x, y) => worth(x) - worth(y))[0]?.i ?? 0;
}

// a nickname as the walks decode the message that carries it (letters, digits, space, '.', ',')
const nick = (b) => {
  let s = '';
  for (const c of b) {
    if (c === 0xff) break;
    s += c >= 0xbb && c <= 0xd4 ? String.fromCharCode(65 + c - 0xbb) : c >= 0xd5 && c <= 0xee ? String.fromCharCode(97 + c - 0xd5)
      : c >= 0xa1 && c <= 0xaa ? String(c - 0xa1) : c === 0 ? ' ' : c === 0xad ? '.' : c === 0xb8 ? ',' : '';
  }
  return s;
};

// The party slot of the Pokemon that asks, which in a shared battle need not be the first (the guest's own stand after the
// host's): the one "X is trying to learn" named. Of two with that name, or with no name read, the one the game is giving
// experience to (gBattleStruct->expGetterMonId; all six slots are read, the guest's count does not reach its own)
async function learner(e, name) {
  const names = [];
  for (let slot = 0; slot < 6; slot++) names.push(nick(await e.rr(PLAYER_PARTY + 100 * slot + 8, 10)));
  const getter = await e.r8((await e.r32(sym('gBattleStruct'))) + (K.BS_EXP_GETTER_MON ?? 0x10));
  const same = names.flatMap((n, slot) => (n === name ? [slot] : []));
  return same.includes(getter) ? getter : same[0] ?? (getter < 6 ? getter : 0);
}

// The same question asked by the party menu (after a Rare Candy), in the words `learnKey` knows from the battles
export const menuAsk = (text) => {
  const m = /^ *(.+?) +wants +to +learn\b.*already +knows/s.exec(text);
  return m ? `${m[1]} is trying to learn: make room? ${text}` : text;
};

// The keys of a level-up's "delete a move?" (in battle or in an evolution): yes and the worst move's slot on the summary
// screen when the new attack is better, else B. Null where no such question is up. `text` = the battle's message now.
export async function learnKey(e, hack, me, text) {
  // The list of moves is any screen but the battle's once the question was asked: in a shared battle it can open long after
  // the yes, when the partner is through with its own question, or behind a fade that looks like it came and went
  // (`me.asked`: the screen the question stands on outside a battle, after a Rare Candy)
  const main = me.asked ?? (sym('BattleMainCB2') | 1);
  if (!me.forget && text === me.learned && (await cb2(e)) !== main) me.forget = { slot: 1, wait: 0, tries: 0 };
  const f = me.forget;
  if (f) {
    if ((await cb2(e)) !== main) { // the summary's list of moves, the first one marked
      f.seen = true;
      if (++f.wait < 12) return 0;
      if (f.slot > 0) { f.slot--; f.wait = 8; return KEY.DOWN; }
      if (f.wait < 20) return KEY.A; // (a call is 32 frames in the walks)
      // Still on the list: the game refuses to forget what the mark is on, an HM. Either a DOWN was lost on the way in and
      // the mark sits on a hidden move, or the Pokemon asking is not the one whose moves were read. One row further down and
      // A again, until the list closes; the last line there is the new move, which gives up learning it
      f.slot = 1; f.wait = 0; return 0;
    }
    if (!f.seen && ++f.tries < 40) return KEY.A; // yes, until the summary opens
    me.forget = null;
  }
  const named = /^ *(.+?) +is +trying +to +learn/.exec(text);
  if (named) me.asks = named[1];
  // turned down: B for as long as the question stands, or the A that skips text answers yes and opens the list of moves
  if (text === me.refused) return KEY.B;
  if (!/make +room/.test(text) || text === me.learned) return null;
  const t = await moveTable(e);
  if (!t) return KEY.B;
  // (Radical Red's walk finds who asks by itself: `me.learner`, a place and its types)
  const fresh = await e.r16(sym('gMoveToLearn')), who = hack ? me.learner?.slot ?? 0 : await learner(e, me.asks), moves = await movesOf(e, hack, who);
  me.asks = null;
  // (`me.learner.raise`: the move that makes this one stronger, which no table of powers tells from a useless one, and what it keeps)
  const raise = hack ? me.learner?.raise : null, room = raise?.move === fresh ? moves.findIndex((id) => !HMS.includes(id) && !raise.keep.includes(id)) : -1;
  const slot = moves.includes(fresh) ? null : room >= 0 ? room : forgetSlot(t, moves, fresh, (hack ? me.learner?.types : null) ?? me.types ?? []);
  if (slot === null) { console.log(`  ${e.name}: move ${fresh} turned down (knows ${moves.join(' ')})`); me.refused = text; return KEY.B; }
  me.learned = text;
  console.log(`  ${e.name}: move ${fresh} learned over ${moves[slot]} by keys`);
  me.forget = { slot, seen: false, wait: 0, tries: 0 };
  return KEY.A;
}
