// SPDX-License-Identifier: GPL-3.0-or-later

// no-held-items: the rule no_held_items (lua/lib/challenge.lua, C:_unhold). (1) With the rule off a held item stays. (2) With it on,
// what the party holds goes back to the bag through the game's own AddBagItem, each return is told once, and Mail stays. (3) A full
// pocket: the item stays held, the player is told, and it goes back once a slot is free. (4) A Pokémon that arrives in the party with
// an item, and (5) a wild one caught holding one, give it back. (6) A save made with the item still held and one made after it went
// back, both continued in a fresh game; on FireRed and LeafGreen nothing is moved while the Quest Log recap plays. Everywhere the
// items in the bag plus the items held are counted before and after.
// Invented memory setup (it does not exist in the game): both parties, the bag's filler, the arrival and the wild Pokémon's item.
import { copyFileSync } from 'node:fs';
import { join } from 'node:path';
import { Duo } from '../lib/duo.mjs';
import { A, MON, inOverworld, givePokemon, giveItem, partyMon, walkIntoBattle, warpVia, bagAll, bagAt, bagSlots, PLAYER_PARTY, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { sym, K, PLACE } from '../lib/addr.mjs';
import { rule, SP } from './soul-link-pair-catch.mjs';
import { route101Done } from './wild-pair-battle.mjs';
import { balls, armBall, menuOf, throwBall, enc } from './wild-pair-catch-one-rule.mjs';
import { free, lua, saveFromMenu, joint, synced, tap } from './joint-save.mjs';
import { KEY } from '../lib/emu.mjs';
import { recapOn } from '../lib/continue-bench.mjs';
import { continueGame } from './reset-without-saving.mjs';

export const title = 'no held items: what a Pokemon holds goes back to the bag, and no item is lost or made';
export const unlocked = true;

const POTION = K.ITEM_POTION ?? 13, ORAN = K.ITEM_ORAN_BERRY ?? 139, MAIL = K.ITEM_ORANGE_MAIL ?? 121, FILL = K.ITEM_ANTIDOTE ?? 14;
const IDS = [POTION, ORAN, MAIL, FILL];
const RETRY = 1800; // lib/challenge.lua HELD_RETRY

// The item of party slot i, or nothing: the Pokémon packed again (its personality too when given, for the bench's are all 0)
const setMon = (e, i, item, pid) => e.lua(`local m, mon, A = coop.client.env.mem, require("lib.mon"), require("data.symbols").addr
  local at = A.gPlayerParty + ${i} * mon.BYTES
  local raw = m.readRange(at, mon.BYTES)
  local pid, otid = string.unpack("<I4I4", raw)
  require("lib.pair").write_party_at(m, at, mon.pack(raw, ${pid ?? 'pid'}, ${pid === undefined ? 'otid' : 0x51}, mon.with_item(mon.subs(raw), ${item})))
  return "ok"`);

const count = (e) => e.r8(PLAYER_PARTY_COUNT);
const held = async (e) => { const o = []; for (let i = 0; i < await count(e); i++) o.push((await partyMon(e, i)).item); return o; };
// every item the bench watches: in the bag and held
async function tally(e) {
  const bag = await bagAll(e), party = await held(e);
  return Object.fromEntries(IDS.map((id) => [id, { bag: bag.filter((s) => s[1] === id).reduce((n, s) => n + s[2], 0), held: party.filter((x) => x === id).length }]));
}
const sum = (t) => IDS.map((id) => t[id].bag + t[id].held).join(',');
const show = (t) => IDS.map((id, k) => `${['potion', 'oran', 'mail', 'antidote'][k]} ${t[id].bag}+${t[id].held}`).join(' ');
const bytes = async (e) => (await e.rr(PLAYER_PARTY, await count(e) * MON.bytes)).toString('hex') + JSON.stringify(await bagAll(e));

// what the game told the player since `listen`, by the string table's key
const listen = (e) => e.lua(`_notes = {}
  local c = coop.client
  if not _heard then
    _heard = c.notify
    c.notify = function(self, text, ...) _notes[#_notes + 1] = text return _heard(self, text, ...) end
  end return "ok"`);
const told = async (e, key) => Number(await e.lua(`local want, n = require("lib.strings").get("${key}"), 0
  for _, x in ipairs(_notes) do if x == want then n = n + 1 end end return tostring(n)`));

async function team(e, items, base) {
  for (let i = 0; i < items.length; i++) {
    await givePokemon(e, { species: SP[i], level: i ? 20 : 100, exp: i ? 8000 : 1059860, hp: i ? 60 : 300, stat: i ? 40 : 300, moves: [[45, 40]], slot: i, count: i + 1 });
    await setMon(e, i, items[i], base + i);
  }
}

// A fresh emulator that holds only a .sav: CONTINUE, then B through FireRed/LeafGreen's recap (it can sit on a scene until a button
// is pressed). Returns 0, or -1 if the game is not there.
async function resume(d, e) {
  if ((await continueGame(d, e)) < 0) return -1;
  for (let i = 0; i < 40 && await recapOn(e); i++) await tap(d, e, KEY.B, 4, 120);
  await d.step(300);
  return (await recapOn(e)) ? -1 : 0;
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    const { A: a, B: b } = d;
    await d.connect();
    await d.until(() => synced(d), { max: 600 });
    await team(a, [POTION, ORAN, MAIL], 0x2001);
    await team(b, [POTION], 0x3001);
    for (const e of d.all) { await giveItem(e, FILL, 3); await listen(e); }
    t.note('invented setup: A holds a Potion, an Oran Berry and an Orange Mail on three Pokémon, B a Potion on one');
    // the ids the rule keeps are Mail in this game's own item table
    const names = [];
    for (let id = MAIL; id <= (K.ITEM_RETRO_MAIL ?? 132); id++) names.push((await a.rr(sym('gItems') + id * 44, 14)).includes(Buffer.from(enc('MAIL'))) || (await a.rr(sym('gItems') + id * 44, 14)).includes(Buffer.from(enc('Mail'))));
    t.check('the twelve ids the rule leaves alone are Mail in this game', names.length === 12 && names.every(Boolean), names.map(Number).join(''));

    // ---- (1) off
    const off = [await bytes(a), await bytes(b)];
    await d.step(900);
    t.check('(1) rule off: parties and bags are byte for byte what they were', (await bytes(a)) === off[0] && (await bytes(b)) === off[1],
      `A holds ${await held(a)}, B ${await held(b)}`);

    // ---- (2) on
    const start = [await tally(a), await tally(b)];
    await rule(d, 'no_held_items', true);
    await d.until(async () => (await held(a)).join() === `0,0,${MAIL}` && (await held(b)).join() === '0', { max: 1800 });
    await d.step(600);
    const got = [await tally(a), await tally(b)];
    t.check('(2) A: Potion and Oran Berry are in the bag, the Mail stays on its Pokémon', (await held(a)).join() === `0,0,${MAIL}` &&
      got[0][POTION].bag === start[0][POTION].bag + 1 && got[0][ORAN].bag === start[0][ORAN].bag + 1 && got[0][MAIL].bag === start[0][MAIL].bag, show(got[0]));
    t.check('(2) B: the Potion is in the bag', (await held(b)).join() === '0' && got[1][POTION].bag === start[1][POTION].bag + 1, show(got[1]));
    t.check('(2) nothing lost and nothing made', sum(got[0]) === sum(start[0]) && sum(got[1]) === sum(start[1]), `A ${sum(start[0])} -> ${sum(got[0])}, B ${sum(start[1])} -> ${sum(got[1])}`);
    const said = [await told(a, 'note.held_off'), await told(b, 'note.held_off')];
    t.check('(2) each return is told once, a full bag never', said[0] === 2 && said[1] === 1 && (await told(a, 'note.bag_full')) === 0 && (await told(b, 'note.bag_full')) === 0,
      `A ${said[0]} for two items, B ${said[1]} for one`);

    // ---- (3) a full pocket
    const pocket = (await bagAll(a)).find((s) => s[1] === POTION)[0];
    const oranPocket = (await bagAll(a)).find((s) => s[1] === ORAN)[0];
    await rule(d, 'no_held_items', false);
    const at = await bagAt(a, pocket), slots = bagSlots(pocket);
    const key = (await a.r32((await a.r32(A.gSaveBlock2Ptr)) + K.SB2_KEY)) & 0xffff;
    for (let i = 0; i < slots; i++) { await a.w16(at + i * 4, FILL); await a.w16(at + i * 4 + 2, (99 ^ key) & 0xffff); }
    await setMon(a, 0, POTION);
    await setMon(a, 1, ORAN);
    await listen(a);
    const before = await tally(a);
    await rule(d, 'no_held_items', true);
    await d.step(900);
    let now = await tally(a);
    const other = oranPocket !== pocket;
    t.check('(3) no room: the Potion stays held, the player is told', (await held(a))[0] === POTION && (await told(a, 'note.bag_full')) === 1,
      `${slots} slots of the ${pocket} pocket full; holds ${await held(a)}; told ${await told(a, 'note.bag_full')}`);
    if (other) t.check('(3) an item of another pocket still goes back', (await held(a))[1] === 0 && now[ORAN].bag === before[ORAN].bag + 1, `${oranPocket}: ${show(now)}`);
    else t.note(`the Oran Berry goes in the ${oranPocket} pocket too in this game: it stays held as well`);
    t.check('(3) nothing lost and nothing made with no room', sum(now) === sum(before), `${sum(before)} -> ${sum(now)}`);
    await d.step(RETRY);
    t.check('(3) offered again half a minute later, still no room', (await held(a))[0] === POTION && (await told(a, 'note.bag_full')) === 2 && sum(await tally(a)) === sum(before),
      `told ${await told(a, 'note.bag_full')}; ${show(await tally(a))}`);
    for (const i of [0, 1]) { await a.w16(at + i * 4, 0); await a.w16(at + i * 4 + 2, key); }
    const freed = await tally(a);
    await d.until(async () => (await held(a))[0] === 0 && (await held(a))[1] === 0, { max: RETRY + 600 });
    await d.step(300);
    now = await tally(a);
    t.check('(3) free slots: the Potion goes back', (await held(a))[0] === 0 && now[POTION].bag === freed[POTION].bag + 1 && sum(now) === sum(freed), show(now));

    // ---- (4) a Pokémon that arrives with an item, as a trade or a gift leaves it
    const b0 = await tally(b);
    await listen(b);
    await givePokemon(b, { species: SP[1], level: 20, exp: 8000, hp: 60, stat: 40, moves: [[45, 40]], slot: 1, count: 2, item: ORAN });
    await d.until(async () => (await held(b))[1] === 0, { max: 900 });
    await d.step(300);
    const b1 = await tally(b);
    t.check('(4) a Pokémon that arrives holding an item gives it back, told once', (await held(b)).join() === '0,0' && b1[ORAN].bag === b0[ORAN].bag + 1 &&
      (await told(b, 'note.held_off')) === 1, `${show(b0)} -> ${show(b1)}`);

    // ---- (5) a wild Pokémon caught holding one
    if (PLACE.wildWhy) t.note(`(5) no wild battle on this game yet: ${PLACE.wildWhy}`);
    else {
      await balls(a, 1);
      await armBall(d);
      for (const e of d.all) await route101Done(e);
      await warpVia(a, PLACE.grass.group, PLACE.grass.map, PLACE.grass.x, PLACE.grass.y, { adv: (n) => d.step(n) });
      await d.step(60);
      await a.lua(`local c, S, mon = coop.client, require("data.symbols").addr, require("lib.mon")
        _hold = true
        callbacks:add("frame", function()
          local m = c.env.mem
          if not _hold or m.read32(S.gMain + 4) == (S.BattleMainCB2 | 1) then return end
          local raw = m.readRange(S.gEnemyParty, mon.BYTES)
          if not mon.valid(raw) or mon.item(raw) == ${ORAN} then return end
          local pid, otid = string.unpack("<I4I4", raw)
          require("lib.pair").write_party_at(m, S.gEnemyParty, mon.pack(raw, pid, otid, mon.with_item(mon.subs(raw), ${ORAN})))
        end) return "ok"`);
      await listen(a);
      const had = await count(a), a0 = await tally(a);
      await walkIntoBattle(a);
      await d.until(async () => ((await a.r32(A.gMain + 4)) & ~1) === A.BattleMainCB2, { max: 3600 });
      await d.step(600);
      await d.until(() => menuOf(a, 0), { max: 3600 });
      await d.step(30);
      const foe = (await partyMon(a, 0, A.gEnemyParty)).item;
      t.check('(5) the wild Pokémon holds an item and nothing is taken in the battle', foe === ORAN && sum(await tally(a)) === sum(a0) && (await told(a, 'note.held_off')) === 0, `it holds ${foe}`);
      // one key right and one A before the throw, as nuzlocke-shiny-second
      await a.press(16, 4, 4); await d.step(30);
      await a.press(1, 4, 4); await d.step(60);
      await throwBall(d, a, 0);
      for (let i = 0; i < 600 && !((await inOverworld(a)) && (await a.r8(A.sLockFieldControls)) === 0); i++) { await a.press(2, 4, 4); await d.step(14); }
      await a.lua('_hold = false return "ok"');
      await d.until(async () => (await count(a)) === had + 1 && (await held(a))[had] === 0, { max: 1800 });
      await d.step(300);
      const a1 = await tally(a);
      t.check('(5) the caught Pokémon gives it back: one Oran Berry more in the bag, told once', (await count(a)) === had + 1 && (await held(a))[had] === 0 &&
        a1[ORAN].bag === a0[ORAN].bag + 1 && a1[POTION].bag === a0[POTION].bag && (await told(a, 'note.held_off')) === 1,
        `party ${had} -> ${await count(a)}; holds ${await held(a)}; ${show(a0)} -> ${show(a1)}; told ${await told(a, 'note.held_off')}`);
    }

    // ---- the Quest Log recap (FireRed and LeafGreen on CONTINUE), its own state byte set by hand
    const ql = A.gQuestLogState;
    const was = ql ? await b.r8(ql) : 0; // 1 is the log recording, ordinary play; 2 is the playback
    if (ql && was < 2) {
      await rule(d, 'no_held_items', true);
      await b.w8(ql, 2);
      await setMon(b, 0, POTION);
      await listen(b);
      await d.step(900);
      const during = await held(b);
      await b.w8(ql, was);
      await d.until(async () => (await held(b))[0] === 0, { max: 900 });
      t.check('nothing is moved while the recap plays, and it goes back after', during[0] === POTION && (await held(b))[0] === 0, `during ${during}, after ${await held(b)}`);
    }

    // ---- (6) across a save and a reload
    await rule(d, 'no_held_items', false);
    for (const e of d.all) await d.until(() => free(e), { max: 1200 });
    await setMon(b, 0, POTION);
    await listen(b);
    await d.step(900);
    t.check('(6) rule off again: the item given now stays held', (await held(b))[0] === POTION && (await told(b, 'note.held_off')) === 0, `B holds ${await held(b)}`);
    // both games save at once, so each pair of files is one joint save
    const all = async (x) => [await tally(x.A), await tally(x.B)];
    const every = (ts) => ts.map(sum).join(' / ');
    const whole = await all(d);
    const saveAs = async (name) => {
      const n = (await joint(b)) + 1; // the joint save's number counts up by one
      for (let i = 0; i < 3 && (await joint(b)) < n; i++) { if (i) await d.step(300); await saveFromMenu(d, b); }
      await d.step(600);
      const copy = { A: join(a.dir, name), B: join(b.dir, name) };
      copyFileSync(a.sav, copy.A);
      copyFileSync(b.sav, copy.B);
      return { copy, ok: (await joint(a)) === n && (await joint(b)) === n };
    };
    const first = await saveAs('held.sav');
    await rule(d, 'no_held_items', true);
    await d.until(async () => (await held(b))[0] === 0, { max: 1800 });
    await d.step(600);
    const after = await all(d);
    const second = await saveAs('returned.sav');
    t.check('(6) saved with the item held, then again after it went back', first.ok && second.ok && every(after) === every(whole), `${show(whole[1])} -> ${show(after[1])}`);
    for (const [label, copy, on] of [['the save made after it went back', second.copy, false], ['the save made with it held', first.copy, true]]) {
      const x = await Duo.start({ savA: copy.A, savB: copy.B, checkpoints: false });
      try {
        const back = [await resume(x, x.A), await resume(x, x.B)];
        await x.step(300);
        if (back.some((n) => n < 0)) { t.check(`(6) continued, ${label}`, false, `no game: ${back}`); continue; }
        const loaded = await all(x);
        t.check(`(6) continued, ${label}: every item is there, once`, every(loaded) === every(whole) && (await held(x.B))[0] === (on ? POTION : 0), `B ${show(loaded[1])}`);
        if (!on) continue;
        await x.connect();
        await x.until(() => synced(x), { max: 900 });
        await listen(x.B);
        await rule(x, 'no_held_items', true);
        await x.until(async () => (await held(x.B))[0] === 0, { max: 1800 });
        await x.step(900);
        const then = await all(x);
        t.check(`(6) continued, ${label}, rule on: it goes back once`, (await held(x.B))[0] === 0 && then[1][POTION].bag === loaded[1][POTION].bag + 1 &&
          every(then) === every(whole) && (await told(x.B, 'note.held_off')) === 1, `B ${show(loaded[1])} -> ${show(then[1])}; told ${await told(x.B, 'note.held_off')}`);
      } finally { await x.close(); }
    }
  } finally { await d.close(); }
}
