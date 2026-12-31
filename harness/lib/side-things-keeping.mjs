// SPDX-License-Identifier: GPL-3.0-or-later

// Keeping and changing of the side-content walk (harness/walk-people.mjs): FireRed's PC, its boxes and its item storage, each
// done by keys. The party, the box's first slot, the bag and the PC's slots are invented setup; the boxes and the party are
// compared byte by byte with what the game alone would leave.
import { KEY } from './emu.mjs';
import { sym, REC } from './addr.mjs';
import { BOX_MON } from './side-drive.mjs';
import { giveItem, giveOwn, bagAt, bagSlots, PLAYER_PARTY, PLAYER_PARTY_COUNT } from './game.mjs';
import { talk, choose, wait, tap, screen, menuCursor, takeItem, fillPocket, setPcItems } from './side-act.mjs';

const POTION = 13, ANTIDOTE = 14, SPEAROW = 21;
const range = (from, to, ...not) => Array.from({ length: to - from + 1 }, (_, i) => from + i).filter((x) => !not.includes(x));
const RR = REC.id === 'rr41';
const MON = 80, PARTY = 100, BOXES = 14, PER_BOX = 30; // a BoxPokemon is the first 80 bytes of a party slot (pret pokemon.h)
// Radical Red packs a boxed Pokemon into 58 bytes: the 28 of its header, item and species, experience, bonuses, friendship and Ball,
// the four moves in ten bits each, then the effort, the place met and the IVs; the moves' points are not kept
function pack(m) {
  if (!RR) return m;
  const out = Buffer.alloc(BOX_MON);
  m.copy(out, 0, 0, 28);
  m.copy(out, 28, 32, 43);
  let bits = 0n;
  for (let i = 0; i < 4; i++) bits |= BigInt(m.readUInt16LE(44 + 2 * i) & 0x3ff) << BigInt(10 * i);
  for (let i = 0; i < 5; i++) out[39 + i] = Number((bits >> BigInt(8 * i)) & 0xffn);
  m.copy(out, 44, 56, 62);
  m.copy(out, 50, 68, 76);
  return out;
}

// --- the boxes and the party as bytes ----------------------------------------------------------------------------------------
const boxAt = async (e) => (await e.r32(sym('gPokemonStoragePtr'))) + 4;
async function writeBytes(e, at, b) {
  let i = 0;
  for (; i + 4 <= b.length && at % 4 === 0; i += 4) await e.w32(at + i, b.readUInt32LE(i));
  for (; i < b.length; i++) await e.w8(at + i, b[i]);
}
async function raw(e) {
  const boxes = await e.rr(await boxAt(e), BOXES * PER_BOX * BOX_MON), party = [];
  for (let i = 0, n = await e.r8(PLAYER_PARTY_COUNT); i < n; i++) party.push(pack(await e.rr(PLAYER_PARTY + i * PARTY, MON)).toString('hex'));
  const slots = {};
  for (let i = 0; i < BOXES * PER_BOX; i++) {
    const m = boxes.subarray(i * BOX_MON, (i + 1) * BOX_MON);
    if (m.some((x) => x)) slots[i] = m.toString('hex');
  }
  return { party, slots };
}
function compare(who, want, got, problems) {
  if (want.party.length !== got.party.length || want.party.some((m, i) => m !== got.party[i]))
    problems.push(`${who}: party bytes differ (${got.party.length} mons, wanted ${want.party.length}; slots ${want.party.map((m, i) => (m === got.party[i] ? '' : i)).join('')})`);
  const at = [...new Set([...Object.keys(want.slots), ...Object.keys(got.slots)])].filter((i) => want.slots[i] !== got.slots[i]);
  if (at.length) problems.push(`${who}: ${at.length} box slots differ, first ${at.slice(0, 4).join(' ')} (${want.slots[at[0]] ?? 'empty'} / ${got.slots[at[0]] ?? 'empty'})`);
}

// --- the PC's menus by keys ----------------------------------------------------------------------------------------------------
async function* upto(c, pred, { key = KEY.A, every = 12, max = 200 } = {}) {
  for (let i = 0; i < max; i++) {
    if (await pred(await screen(c.e))) return true;
    yield i % every === every - 1 ? key : 0;
  }
  c.notes.push(`${'AB'[c.k]}: a menu never came`);
  return false;
}
const free = (s) => s.free;
// A on texts until a menu of the PC's own stands there: told by DOWN moving its cursor (their tasks have no name in the index),
// then the cursor taken to `row`
async function* menuAt(c, row) {
  for (let i = 0; i < 16; i++) {
    const before = await menuCursor(c.e);
    yield* tap(KEY.DOWN, 6);
    if ((await menuCursor(c.e)) !== before) { yield* wait(4); yield* choose(c.e, row); return true; }
    yield* tap(KEY.A, 24);
  }
  c.notes.push(`${'AB'[c.k]}: a menu never came`);
  return false;
}
// A on the PC to "Which PC should be accessed?", then that row (0 the boxes, 1 the player's own)
async function* toPc(c, row) {
  if (!(yield* talk(c.e, c.dir))) { c.notes.push(`${'AB'[c.k]}: the first press did nothing`); if (!(yield* talk(c.e, c.dir))) return false; }
  if (!(yield* upto(c, (s) => s.multi))) return false;
  yield* wait(4);
  yield* choose(c.e, row);
  return true;
}
// from the PC's choice (or one of its menus) out to the field: B opens nothing anywhere
const out = (c) => upto(c, free, { key: KEY.B, every: 10, max: 500 });

// the storage system: row 0 WITHDRAW, 1 DEPOSIT, 2 MOVE
async function* storage(c, row) {
  if (!(yield* toPc(c, 0))) return false;
  if (!(yield* menuAt(c, row))) return false;
  if (!(yield* upto(c, (s) => !s.overworld, { key: 0 }))) return false;
  yield* wait(50);
  return true;
}
// B closes whatever is open until "Continue BOX operations?" stands there, its cursor on NO: then A
async function* closeBox(c) {
  for (let i = 0; i < 12; i++) {
    if ((await screen(c.e)).overworld) break;
    yield* tap(KEY.B, 22);
    if ((await menuCursor(c.e)) === 1) yield* tap(KEY.A, 40);
  }
  if (!(yield* upto(c, (s) => s.overworld, { key: 0 }))) return;
  yield* wait(50);
  yield* out(c);
}

// row: the storage menu's; keys: what is done inside. A No (the noYes way) leaves the box as it was
const box = (row, keys) => async function* act(c) {
  if (!(yield* storage(c, row))) return;
  yield* keys(c);
  yield* closeBox(c);
};
// DEPOSIT with one Pokemon: refused at the storage menu, which stays
const depositAlone = async function* act(c) {
  if (!(yield* toPc(c, 0)) || !(yield* menuAt(c, 1))) return;
  yield* wait(60);
  yield* out(c);
};
// MOVE, up to the PARTY POKEMON button, the only mon's RELEASE (the menu's fourth row): refused
function* releaseAlone() {
  yield* tap(KEY.UP, 14);
  yield* tap(KEY.UP, 14);
  yield* tap(KEY.A, 60);
  yield* tap(KEY.A, 16); // the mon's menu
  for (let i = 0; i < 3; i++) yield* tap(KEY.DOWN, 5);
  yield* tap(KEY.A, 60); // that's your last
  yield* tap(KEY.A, 30);
}
function* store(slot) { // deposit the party's `slot` into the box shown
  for (let i = 0; i < slot; i++) yield* tap(KEY.DOWN, 8);
  yield* tap(KEY.A, 12); // the mon's menu
  yield* tap(KEY.A, 24); // STORE: "Deposit in which BOX?"
  yield* tap(KEY.A, 40);
}
function* take() { // the box's first slot: WITHDRAW
  yield* tap(KEY.A, 12);
  yield* tap(KEY.A, 60);
}
function* moveRight() { // the box's first slot picked up and put down one to the right
  yield* tap(KEY.A, 12);
  yield* tap(KEY.A, 30); // MOVE
  yield* tap(KEY.RIGHT, 14);
  yield* tap(KEY.A, 12);
  yield* tap(KEY.A, 30); // PLACE
}
const release = (row) => async function* (c) { // the menu's RELEASE row, then yes or no
  const yes = (c.answers.length > 1 ? c.answers.shift() : c.answers[0]) ?? true;
  yield* tap(KEY.A, 12);
  for (let i = 0; i < row; i++) yield* tap(KEY.DOWN, 5);
  yield* tap(KEY.A, 30); // "Release this POKéMON?", the cursor on NO
  c.asked++;
  if (!yes) { yield* tap(KEY.B, 30); return; }
  yield* tap(KEY.UP, 6);
  yield* tap(KEY.A, 80); // was released
  yield* tap(KEY.A, 60); // bye-bye
  yield* tap(KEY.A, 40);
};

// --- the player's PC: ITEM STORAGE, then WITHDRAW or DEPOSIT, the first item, one of it --------------------------------------
const itemPc = (deposit) => async function* act(c) {
  if (!(yield* toPc(c, 1))) return;
  if (!(yield* menuAt(c, 0))) return; // ITEM STORAGE
  yield* wait(20);
  if (!(yield* menuAt(c, deposit ? 1 : 0))) return;
  if (!(yield* upto(c, (s) => !s.overworld, { key: 0 }))) return;
  yield* wait(40);
  yield* tap(KEY.A, 24); // the item
  if (!deposit) yield* tap(KEY.A, 24); // WITHDRAW
  yield* tap(KEY.A, 30); // how many
  yield* tap(KEY.A, 30); // done
  if (!(yield* upto(c, (s) => s.overworld, { key: KEY.B, every: 10 }))) return;
  yield* wait(20);
  yield* out(c);
};

// --- things ------------------------------------------------------------------------------------------------------------------------
const PC = { map: 'ViridianCity_PokemonCenter_1F', at: [11, 1], spots: [{ x: 11, y: 2, dir: 'UP' }, { x: 11, y: 2, dir: 'UP' }], leg: 'home', flags: {} };

// a box operation: `before` invents the party and the box; `expect` is what the game alone makes of those bytes
function boxed(o) {
  const kept = new Map();
  return {
    ...PC, invented: 'party and first box slot set', cutAt: 90, ...o,
    async setup({ e, k }) {
      // Radical Red's run has caught others along the way (a slot is written bytewise there: an empty box is its first slots)
      if (RR) for (let i = 0; i < 12; i++) await writeBytes(e, (await boxAt(e)) + i * BOX_MON, Buffer.alloc(BOX_MON));
      if (o.inBox) { // a mon of its own in the first slot, made in a spare party slot
        const n = Math.min(5, await e.r8(PLAYER_PARTY_COUNT)), at = PLAYER_PARTY + n * PARTY; // room for the one taken out
        await giveOwn(e, { species: SPEAROW, level: 7 + k, slot: n });
        await writeBytes(e, await boxAt(e), pack(await e.rr(at, MON)));
        await writeBytes(e, at, Buffer.alloc(PARTY));
        await e.w8(PLAYER_PARTY_COUNT, n);
      }
      if (o.alone) { await writeBytes(e, PLAYER_PARTY + PARTY, Buffer.alloc(PARTY * 5)); await e.w8(PLAYER_PARTY_COUNT, 1); }
      kept.set(k, await raw(e));
    },
    async check({ e, k, problems }) {
      const want = structuredClone(kept.get(k));
      o.expect?.(want);
      compare('AB'[k], want, await raw(e), problems);
    },
  };
}
const deposit = (w) => { const [m] = w.party.splice(1, 1); w.slots[0] = m; };
const withdraw = (w) => { w.party.push(w.slots[0]); delete w.slots[0]; };

// every box slot filled with copies of the party's second mon: none of them is told apart, and unfill puts back zeroes
const boxRoom = {
  async fill({ e }) {
    const mon = pack(await e.rr(PLAYER_PARTY + PARTY, MON)), at = await boxAt(e);
    for (let i = 0; i < BOXES * PER_BOX; i++) await writeBytes(e, at + i * BOX_MON, mon);
  },
  async unfill({ e }) { await writeBytes(e, await boxAt(e), Buffer.alloc(BOXES * PER_BOX * BOX_MON)); },
};

const bagItem = async (e, id, n) => { await takeItem(e, id); if (n) await giveItem(e, id, n); };
async function onlyItem(e, id, n) { // the items' pocket holds that and nothing else, so it is the bag's first item
  const at = await bagAt(e, 'items'), key = (await e.rr(at + 4 * (bagSlots('items') - 1) + 2, 2)).readUInt16LE(0);
  for (let i = 0; i < bagSlots('items'); i++) { await e.w16(at + 4 * i, 0); await e.w16(at + 4 * i + 2, key); }
  await giveItem(e, id, n);
}
const FULL_PC = range(15, 72, 26, 52).slice(0, 30).map((id) => [id, 1]);

export const THINGS = [
  boxed({ id: 'box-deposit', ways: ['same', 'battle', 'full'], act: box(1, () => store(1)), gain: { party: -1, boxed: 1 }, expect: deposit, ...boxRoom }),
  boxed({ id: 'box-withdraw', ways: ['late10', 'cut'], inBox: true, act: box(0, () => take()), gain: { party: 1, boxed: -1 }, expect: withdraw }),
  boxed({ id: 'box-move', ways: ['menu'], inBox: true, act: box(2, () => moveRight()), gain: {}, expect: (w) => { w.slots[1] = w.slots[0]; delete w.slots[0]; } }),
  boxed({ id: 'box-release', ways: ['noYes', 'reopen'], inBox: true, act: box(0, release(3)), no: [false], gain: { boxed: -1 }, expect: (w) => { delete w.slots[0]; } }),
  boxed({ id: 'box-last', ways: ['turns'], alone: true, act: depositAlone, gain: {} }),
  boxed({ id: 'box-release-last', ways: ['late60'], alone: true, act: box(2, () => releaseAlone()), gain: {} }),
  { ...PC, id: 'pc-store', ways: ['turns', 'town'], act: itemPc(true), gain: { bag: { [POTION]: -1 }, pc: { [POTION]: 1 } },
    async setup({ e }) { await onlyItem(e, POTION, 2); await setPcItems(e, [[ANTIDOTE, 1]]); } },
  { ...PC, id: 'pc-store-full', ways: ['same'], act: itemPc(true), gain: {},
    async setup({ e }) { await onlyItem(e, POTION, 2); await setPcItems(e, FULL_PC); } },
  { ...PC, id: 'pc-take', ways: ['late60', 'same'], act: itemPc(false), gain: { bag: { [ANTIDOTE]: 1 }, pc: { [ANTIDOTE]: -1 } },
    async setup({ e }) { await bagItem(e, ANTIDOTE, 0); await setPcItems(e, [[ANTIDOTE, 3]]); } },
  // Radical Red's pocket holds hundreds of kinds: it is never full
  !RR && { ...PC, id: 'pc-take-full', ways: ['turns'], act: itemPc(false), gain: {},
    async setup({ e }) { await bagItem(e, ANTIDOTE, 0); await setPcItems(e, [[ANTIDOTE, 3]]); await fillPocket(e, 'items', range(15, 72, 26, 52)); } },
].filter(Boolean);
