// SPDX-License-Identifier: GPL-3.0-or-later

// The menus a player goes through to change what a team is made of: things sold to a clerk, Pokemon left in the PC's boxes.
// Every press is a key of the pad; what is read only tells which press comes next. No ROM or RAM address here.
import { KEY } from './emu.mjs';
import { bagCount, inOverworld, partyMon, PLAYER_PARTY_COUNT } from './game.mjs';
import { K, sym } from './addr.mjs';
import { around, movesOf, objectAt, onMap } from './walk-field.mjs';
import { choose, partyTo, useInField } from './walk-items.mjs';
import { HMS } from './walk-team.mjs';

const wait = function* (n) { for (let i = 0; i < n; i++) yield 0; };
const press = function* (k, n = 4) { yield k; yield* wait(n); };
const outside = async (e) => (await inOverworld(e)) && !(await e.r8(sym('sLockFieldControls')));
// A until the clerk or the machine answers: a press the game did not take is pressed again
async function* speak(e) {
  for (let i = 0; i < 20 && (await outside(e)); i++) yield* press(KEY.A, 8);
  yield* wait(20);
}
// B until the player stands free in the field again
async function* leave(e) {
  for (let i = 0; i < 40 && !(await outside(e)); i++) yield* press(KEY.B, 20);
}

// A step played at a counter or a machine: walked up to, then `play` (a generator of presses that calls `done` at its end)
const played = (id, spots, name, play, who) => ({
  menus: { id, play },
  until: (s, k, ctx) => (who !== undefined && k !== who) || (!!ctx.me[k].bought && s.free),
  want: (ctx, k, s) => {
    const key = ctx.at.by(name).key;
    return s.map === key ? { spots: spots(ctx, key, s), id } : onMap(key);
  },
});

// All of each of `items` in the bag sold to that shop's clerk: SELL, the bag's own list, the number (DOWN from one goes round to
// all of them), YES
export const selling = (name, items) => played('buyer', (ctx, key, s) => { const o = objectAt(ctx, s, name, 1); return around(ctx, key, o.x, o.y); }, name,
  async function* (e, done) {
    // the menus are gone through again while something is left: with the partner at the same counter a press may be lost
    for (let turn = 0; turn < 4; turn++) {
      const have = [];
      for (const item of items) if (await bagCount(e, item)) have.push(item);
      if (!have.length) break;
      yield* speak(e); // "May I help you?"
      // the clerk may be busy with the partner: the bag's keys would only walk this player off
      for (let i = 0; i < 60 && (await outside(e)); i++) { yield* wait(60); yield* speak(e); }
      if (await outside(e)) { console.log(`  ${e.name}: the clerk never answered`); break; }
      yield* press(KEY.DOWN, 6);
      yield* press(KEY.A, 80);
      for (const item of have) {
        const had = await bagCount(e, item);
        if (!(yield* choose(e, item))) { console.log(`  ${e.name}: item ${item} not found in the bag's list, turn ${turn + 1}`); continue; }
        yield* wait(30);
        if (had > 1) yield* press(KEY.DOWN, 6);
        yield* press(KEY.A, 50); // "I can pay ..."
        yield* press(KEY.A, 60); // YES
        yield* press(KEY.A, 40);
        console.log(`  ${e.name}: sold ${had - (await bagCount(e, item))} of ${had} of item ${item}`);
      }
      yield* leave(e);
    }
    done();
  });

// The species a full party can do without: none of `keep`, nor the only one that knows an HM's move; the lowest level of the rest
export function spare(team, keep) {
  const only = (m) => m.moves.some((id) => HMS.includes(id) && !team.some((o) => o !== m && o.moves.includes(id)));
  return team.filter((m) => !keep.includes(m.species) && !only(m)).sort((a, b) => a.level - b.level)[0]?.species ?? null;
}

// Those of `species` in the party of player `who` left in the PC's first box, at the machine on (x, y) of the center `name`.
// `keep`: what each run catches on its way is its own, so a party still full with none of `species` in it leaves the `spare` one:
// with six nothing is caught, and a walk met the Pokemon it had come for 186 times without a ball thrown
export const storing = (who, name, [x, y], species, keep = null) => played('pc', (ctx, key) => around(ctx, key, x, y), name,
  async function* (e, done) {
    const party = async () => { const team = []; for (let i = 0; i < await e.r8(PLAYER_PARTY_COUNT); i++) team.push({ ...await partyMon(e, i), moves: await movesOf(e, !!K.MON_PLAIN, i) }); return team; };
    const team = await party(), list = species.filter((id) => team.some((m) => m.species === id));
    if (!list.length && keep && team.length >= 6) list.push(spare(team, keep));
    if (!list.length || list[0] === null) console.log(`  ${e.name}: no Pokemon of species ${species} to store, ${team.length} in the party`);
    for (const wanted of list) {
      const count = await e.r8(PLAYER_PARTY_COUNT), slot = (await party()).findLastIndex((m) => m.species === wanted);
      if (slot < 0) continue;
      yield* speak(e); // "booted up the PC"
      for (let i = 0; i < 4; i++) yield* press(KEY.A, 20); // which PC: Bill's, the first; "accessed"; "Storage System opened"
      yield* press(KEY.DOWN, 8); // DEPOSIT
      yield* press(KEY.A, 40);
      for (let i = 0; i < slot; i++) yield* press(KEY.DOWN, 6);
      yield* press(KEY.A, 15);
      yield* press(KEY.A, 25); // Store
      yield* press(KEY.A, 40); // in the box shown
      yield* leave(e);
      console.log(`  ${e.name}: species ${wanted} stored, ${count} in the party before and ${await e.r8(PLAYER_PARTY_COUNT)} now`);
    }
    done();
  }, who);

// The things of `pairs` ([item, species]) given to be held, from the bag, by player `who`, standing at that center's machine
export const holding = (who, name, [x, y], pairs) => played('pc', (ctx, key) => around(ctx, key, x, y), name,
  async function* (e, done) {
    for (const [item, species] of pairs) {
      const holds = async () => {
        for (let i = 0; i < await e.r8(PLAYER_PARTY_COUNT); i++) { const m = await partyMon(e, i); if (m.species === species && m.item === item) return true; }
        return false;
      };
      if (!(await bagCount(e, item)) || (await holds())) { console.log(`  ${e.name}: item ${item} is not in the bag, or species ${species} has it`); continue; }
      yield* useInField(e, { item, species, hold: true }, () => outside(e), (gone, got) => console.log(`  ${e.name}: item ${item} ${gone ? 'given to' : 'NOT taken by'} species ${species}${gone ? '' : ` (${got})`}`));
    }
    done();
  }, who);

// What to give, in order, so that `species` ends with `item`, held by `other` until now, and `other` with what `species` held: the bag's
// GIVE trades with whatever is held already, so `spare` (anything the bag has) goes to `other` first and comes back at the end.
// `party` is [{ species, item }]. Nothing where `species` has it already or `other` does not
export function exchange(party, item, species, other, spare) {
  const of = (x) => party.find((m) => m.species === x), was = of(species)?.item;
  if (was === undefined || was === item || of(other)?.item !== item) return [];
  return [[spare, other], [item, species], ...(was ? [[was, other]] : [])];
}

// Two of player `who`'s party change what they hold (`exchange`), beside that tile: a League room will do, no machine is asked for
export const exchanging = (who, name, [x, y], item, species, other, spare) => played('gear', (ctx, key) => around(ctx, key, x, y), name,
  async function* (e, done) {
    const party = [];
    for (let i = 0; i < await e.r8(PLAYER_PARTY_COUNT); i++) party.push(await partyMon(e, i));
    for (const [it, to] of exchange(party, item, species, other, spare)) {
      let given = false;
      if (await bagCount(e, it)) yield* useInField(e, { item: it, species: to, hold: true }, () => outside(e), (gone) => { given = gone; });
      console.log(`  ${e.name}: item ${it} ${given ? 'given to' : 'NOT taken by'} species ${to}`);
      if (!given) break;
    }
    done();
  }, who);

// `species` moved to the front of the party of player `who`, at that center's machine: the START menu's POKeMON, SWITCH in its menu
// (the second choice of one that can use nothing in the field), and the first place. The one in front gets the most of what a wild battle
// gives, and the others the Exp. Share's part. `place`: another place than the first; `species`: one or a list, the first met is moved.
// In a wild battle with the partner only the first three of a party take part, and one further down learns nothing from it
export const leading = (who, name, [x, y], species, place = 0) => played('pc', (ctx, key) => around(ctx, key, x, y), name,
  async function* (e, done) {
    const all = [species].flat(), count = await e.r8(PLAYER_PARTY_COUNT), is = async (n) => all.includes((await partyMon(e, n)).species);
    const has = async () => { for (let n = 0; n < count; n++) if (await is(n)) return true; return false; };
    const front = async () => place >= count || (await is(place)) || !(await has()), at = (n) => e.r8(sym('gPartyMenu') + n);
    for (let tries = 0; tries < 3 && !(await front()); tries++) {
      for (let i = 0; i < 4 && (await outside(e)); i++) yield* press(KEY.START, 8);
      for (let i = 0; i < 10; i++) { const cur = await e.r8(sym('sStartMenuCursorPos')); if (cur === 1) break; yield* press(cur < 1 ? KEY.DOWN : KEY.UP, 4); }
      yield* press(KEY.A, 60);
      yield* partyTo(e, async () => { const n = await at(9); return n < 6 && (await is(n)); }, async () => {
        for (let n = 0; n < 6; n++) if (await is(n)) return n;
        return 0;
      });
      yield* press(KEY.A, 20);
      for (let i = 0; i <= tries; i++) yield* press(KEY.DOWN, 6); // what it can use in the field stands above SWITCH: a place lower at each try
      yield* press(KEY.A, 20);
      // the party stands in two columns: 0 1 / 2 3 / 4 5
      for (let i = 0; i < 12 && (await at(10)) !== place; i++) {
        const cur = await at(10);
        yield* press((cur ^ place) & 1 ? (place & 1 ? KEY.RIGHT : KEY.LEFT) : cur > place ? KEY.UP : KEY.DOWN, 6);
      }
      yield* press(KEY.A, 80);
      yield* leave(e);
    }
    const there = place < count && (await is(place));
    console.log(`  ${e.name}: species ${species} ${place ? `${there ? 'stands' : 'does NOT stand'} in place ${place}` : `${there ? 'leads' : 'does NOT lead'} the party`}`);
    done();
  }, who);
