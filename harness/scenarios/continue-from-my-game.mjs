// SPDX-License-Identifier: GPL-3.0-or-later

// continue-from-my-game: "Continue from my game" (lua/lib/trade.lua, lua/lib/coop/continue.lua). Story mode "individual", side by side in a
// Pokémon Center, two Pokémon each: A is further on (first badge, HM01's scene, a key item's scene, a story var, two things it was given,
// more money, 60 Pokédex marks), B has 30 marks and Potions. A offers and B says no: nothing changes. B says yes: B gets that story, with
// HM01 and the key item once each; of the two things A was given, the one whose giver is gone comes with its item, and the one whose giver
// still stands there does not count as given; its team, boxes, money, Pokédex, trainer and Potions are as they were; both save together.
// A offers again: nothing left to bring. Out of the Center A is told at once and B is not asked. B then resets the console and CONTINUE brings that same game back.
// Invented memory setup (it does not exist in the game): both parties, A's story, the money and the marks.
import { bagCount, dexOwned, flag, giveItem, setDex, setFlag, setVar, trainer, varGet } from '../lib/game.mjs';
import { FAMILY, K, PLACE, sym } from '../lib/addr.mjs';
import { money, setMoney } from '../lib/gift-once.mjs';
import { drive, last, otherTrainer, step, talk, setParty, FILLER, SHINY, ZIG, ITEM, PARTY, PARTY_COUNT, BOXB, UI } from './pair-trade.mjs';
import { joint, lua, synced } from './joint-save.mjs';
import { continueAndSettle } from '../lib/continue-bench.mjs';
import { bothAt, SCENE_GIFT } from './shared-hm-tm-key-items.mjs';
import { teleport } from '../lib/story-case.mjs';

export const title = 'continue from my game: the partner takes the story and its items, and keeps team, boxes, money, Pokédex, bag and trainer';
export const unlocked = true;

const G = SCENE_GIFT, HM01 = G?.item, CUT = G?.got;
export const skip = () => (G?.got && !G.plain && !PLACE.pc ? undefined : 'this game has no HM01 scene with its received flag, or keeps its boxes elsewhere');
const ENTRY = 4; // Trade, Give a Pokémon, Give an item, Reunite, Continue from my game (no Final Duel here)
const CENTER = FAMILY === 'emerald' ? [2, 2] : [5, 4]; // Oldale Town / Viridian City, as pair-battle-from-center
// a thing whose giver is still there (Emerald's Powder Jar, FireRed's Exp. Share: flags of lib/coop/continue_marks.lua)
const LEFT = FAMILY === 'emerald' ? 0x151 : 0x256;
const STORAGE_PTR = sym('gPokemonStoragePtr');
const VAR = 0x50; // a story var of both games (0x4050), as lua/test/continue_test.lua

// What must be the same bytes on the receiver: the party, three boxes with something in them, and the trainer
async function own(e) {
  const box = (await e.r32(STORAGE_PTR)) + 4;
  const t = await trainer(e);
  return { count: await e.r8(PARTY_COUNT), party: Buffer.from(await e.rr(PARTY, 600)).toString('hex'),
    boxes: Buffer.from(await e.rr(box, 90 * BOXB)).toString('hex'), trainer: `${t.id}/${t.name}` };
}
const changed = (a, b) => Object.keys(a).filter((k) => a[k] !== b[k]).join(', ') || 'none';

export default async function (t, states) {
  const d = await bothAt(states, CENTER[0], CENTER[1], [8, 5], [9, 5], async (x) => {
    await setParty(x.A, [SHINY, FILLER(1)]);
    await setParty(x.B, [ZIG, FILLER(2)]);
    await otherTrainer(x.B);
    const dex = Number(await lua(x.A, 'require("lib.coop.continue_marks").of().dex'));
    for (const e of [x.A, x.B]) await setFlag(e, dex);
    await setDex(x.A, 60);
    await setDex(x.B, 30);
    await setMoney(x.A, 45000);
    await setMoney(x.B, 1200);
    await giveItem(x.B, ITEM.POTION, 7);
    const box = (await x.B.r32(STORAGE_PTR)) + 4; // a box Pokémon: the party's first, its box part
    const mon = Buffer.from(await x.B.rr(PARTY, BOXB));
    for (let i = 0; i < BOXB; i += 4) await x.B.w32(box + 35 * BOXB + i, mon.readUInt32LE(i));
  });
  try {
    const named = async (...names) => { for (const n of names) { const id = Number(await lua(d.A, `require("lib.flagpolicy").named.${n} or -1`)); if (id >= 0) return id; } return -1; };
    await d.until(() => synced(d), { max: 600 });
    await d.A.lua('coop.client:set_rule("free_mode", true)');
    const on = await d.until(async () => (await lua(d.B, 'require("lib.flagpolicy").individual')) === 'true', { max: 300 });
    const badge = await named('FLAG_BADGE01_GET'), key = await named('FLAG_GOT_POKE_FLUTE', 'FLAG_RECEIVED_BIKE');
    const keyItem = (await named('FLAG_GOT_POKE_FLUTE')) >= 0 ? 350 : 259; // the Poke Flute; the Mach Bike
    const [GIVEN, GIFT] = (await lua(d.A, '(function() local g = require("lib.coop.continue_marks").of().give[1] return g[1] .. " " .. g[2] end)()')).split(' ').map(Number);
    const story = [badge, CUT, key, GIVEN];
    for (const id of [...story, LEFT]) await setFlag(d.A, id);
    await setVar(d.A, VAR, 3);
    await d.step(120);
    const flags = async (e) => (await Promise.all(story.map((id) => flag(e, id)))).join('');
    const state = async (e) => `flags ${await flags(e)} var ${await varGet(e, VAR)} money ${await money(e)} caught 31: ${await dexOwned(e, 31)} left ${await flag(e, LEFT)} HM01 ${await bagCount(e, HM01)}` +
      ` key ${await bagCount(e, keyItem)} gift ${await bagCount(e, GIFT)} potions ${await bagCount(e, ITEM.POTION)} joint ${await joint(e)}`;
    const a0 = await state(d.A), b0 = await state(d.B), mine = await own(d.B), theirs = await own(d.A);
    t.note(`invented setup: A ${a0}; B ${b0}`);
    t.check('setup: "individual", A further on and B with none of it', on >= 0 && (await flags(d.A)) === '1111' && (await flags(d.B)) === '0000', `${on} frames`);

    const offer = async (yes) => {
      const started = await talk(d);
      await d.until(async () => (await step(d.A))?.ui === UI.MENU, { max: 120 });
      const entries = await lua(d.A, 'coop.client.trade.s and coop.client.trade.s.y and coop.client.trade.s.y.arg');
      const frames = await drive(d, new Map([[d.A, { menu: ENTRY, ask: [true] }], [d.B, { ask: [yes] }]]));
      await d.step(120);
      return { started, entries, frames };
    };

    // ---- (1) B says no
    let r = await offer(false);
    t.check('(1) the menu has the entry (6 with Cancel); B says no: nothing changes in either game',
      r.started && r.entries === '6' && r.frames >= 0 && (await last(d.B)).startsWith('P continue no') && (await state(d.B)) === b0 && (await state(d.A)) === a0 &&
      changed(mine, await own(d.B)) === 'none', `entries ${r.entries}, ${r.frames} frames; A ${await last(d.A)}; B ${await last(d.B)}; B ${await state(d.B)}`);

    // ---- (2) B says yes
    const caught = await dexOwned(d.B, 31), still = await flag(d.B, LEFT);
    r = await offer(true);
    const b1 = await state(d.B);
    t.check('(2) B says yes: it has the story, HM01, the key item and the gift once each; its money, Pokédex and Potions; and the other gift is still to be given',
      r.frames >= 0 && (await last(d.A)).startsWith('I continue given') && (await last(d.B)).startsWith('P continue continued') &&
      b1 === `flags 1111 var 3 money 1200 caught 31: ${caught} left ${still} HM01 1 key 1 gift 1 potions 7 joint 1`,
      `${r.frames} frames; A ${await last(d.A)}; B ${await last(d.B)}; B ${b1}`);
    t.check('(2) B\'s party, boxes and trainer are the same bytes', changed(mine, await own(d.B)) === 'none', `changed: ${changed(mine, await own(d.B))}`);
    t.check('(2) A\'s game is as it was, but for the number of the joint save', (await state(d.A)) === a0.replace(/joint \d+$/, 'joint 1') &&
      changed(theirs, await own(d.A)) === 'none', `A ${await state(d.A)}; changed: ${changed(theirs, await own(d.A))}`);
    t.check('(2) the game B had before is in its list of checkpoints', (await lua(d.B, '#(coop.client.cp.idx.before or {})')) === '1');

    // ---- (3) nothing left to bring
    r = await offer(true);
    t.check('(3) offered again there is nothing to bring, and nothing changes', (await last(d.B)).startsWith('P continue same') && (await state(d.B)) === b1,
      `A ${await last(d.A)}; B ${await last(d.B)}; B ${await state(d.B)}`);

    // ---- (4) out of the Center the story is not offered: the giver may be half-way through a scene the receiver would never see
    const T = PLACE.trade;
    await teleport(d, d.A, T.group, T.map, ...T.a);
    await teleport(d, d.B, T.group, T.map, ...T.b);
    await d.step(60);
    await offer(true);
    t.check('(4) A is not in a Pokémon Center: A is told, B is not asked, and nothing changes',
      (await last(d.A)).startsWith('I continue place') && (await last(d.B)).startsWith('P continue same') && (await state(d.B)) === b1,
      `A ${await last(d.A)}; B ${await last(d.B)}; B ${await state(d.B)}`);

    // ---- (5) the console is reset: the save has it all
    await d.B.reset();
    const back = await continueAndSettle(d, d.B);
    t.check('(5) B resets the console: CONTINUE brings back that same game', back >= 0 && (await state(d.B)) === b1 && changed(mine, await own(d.B)) === 'none',
      `${back} frames; B ${await state(d.B)}; changed: ${changed(mine, await own(d.B))}`);
  } finally { await d.close(); }
}
