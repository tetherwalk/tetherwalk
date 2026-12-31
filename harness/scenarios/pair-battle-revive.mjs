// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-revive: a Revive chosen from the bag in a shared trainer battle, or a Potion, on either player's Pokemon. Cases
// "<who> <what>", who = host (A, runs the battle) | guest (B): who uses the item.
//   mash      A pressed without stopping with the cursor on BAG and only a Revive in it (what a robot that only knows A does): the Revive
//             goes to the standing lead, "It won't have any effect", back to the bag, and round again. The screens must keep changing,
//             the Revive must not be spent, and B then FIGHT must get out of it.
//   cancel    the Revive, then B in the party screen and in the bag: back to the action menu, nothing spent, the battle is won
//   use       the Revive on the other player's fainted Pokemon: spent once, up and seen in both games, its player chooses again
//   bench     each player brings two: the Revive on the user's own fainted reserve
//   theirs    ... on the other player's fainted reserve, with its lead standing
//   down      ... on the other player's fainted reserve, with its lead fainted too: its player sends it out
//   potion    a Potion on the other player's standing lead
//   standing  the Revive on the other player's standing lead: refused, nothing spent
//   alone     mash in a battle without the mod's pair battle (the two games never connected)
// Invented memory setup (it does not exist in the game): level 50 Pokemon, the one to faint with 1 HP and poisoned (the first turn is
// Growl all round), a Revive in the bag's first slot, the opponents only with Growl. Single cases: COOP_CASE="host mash,guest use"
import { Duo } from '../lib/duo.mjs';
import { KEY, LOCAL } from '../lib/emu.mjs';
import { A, inOverworld, givePokemon, bagAt, PLAYER_PARTY, MON } from '../lib/game.mjs';
import { sym, K, PLACE, SPECIES } from '../lib/addr.mjs';
import { startBattle, chooseMove, strong, tap, actionMenu, enemyMoves, fightToEnd, pickInMenu, inMain, last, pairState, speciesAt, field, ACTION_CURSOR, PARTY_MENU, CB2_PARTY_MENU, ABSENT, GROWL, TACKLE } from './pair-battle-switches.mjs';

export const title = 'pair battle: a Revive from the bag, used, refused or cancelled, never stops the battle';

const CASES = (process.env.COOP_CASE ?? 'host mash,guest cancel,host use,guest use,guest theirs,host down,guest down,host bench,guest potion,host standing').split(',');
export const REVIVE = 24, POTION = K.ITEM_POTION ?? 13, POISON = 8, GMAIN_STATE = 0x438;
const BAG_RUN = sym('CB2_BagMenuRun'), FADE_ACTIVE = sym('gPaletteFade+0x7');
const cb2 = async (e) => (await e.r32(A.gMain + 4)) & ~1;
const HEALTHBOX = sym('gHealthboxSpriteIds'), BATTLER_SPRITE = sym('gBattlerSpriteIds'), SPRITES = sym('gSprites');
const hpMax = async (e, i) => (await e.rr(PLAYER_PARTY + i * MON.bytes + MON.hp + 2, 2)).readUInt16LE(0);
// struct Sprite: 0x44 bytes, flags at +0x3E (bit 0 in use, bit 2 invisible)
const drawn = async (e, ids, b) => ((await e.r16(SPRITES + (await e.r8(ids + b)) * 0x44 + 0x3E)) & 5) === 1;
const NAMES = new Map([[BAG_RUN & ~1, 'bag'], [CB2_PARTY_MENU & ~1, 'party'], [A.BattleMainCB2 & ~1, 'battle']]);
const screen = async (e) => NAMES.get(await cb2(e)) ?? 'other';
const bagOpen = async (e) => (await screen(e)) === 'bag' && !((await e.r8(FADE_ACTIVE)) & 0x80);
const hpAt = async (e, i) => (await e.rr(PLAYER_PARTY + i * MON.bytes + MON.hp, 2)).readUInt16LE(0);
const bagKey = async (e) => (await e.r32((await e.r32(A.gSaveBlock2Ptr)) + K.SB2_KEY)) & 0xffff;
const qtyOf = async (e, item = REVIVE) => ((await e.r16(await bagAt(e))) === item ? (await e.r16((await bagAt(e)) + 2)) ^ (await bagKey(e)) : 0);
export async function putItems(e, item, n) {
  const at = await bagAt(e), key = await bagKey(e);
  await e.w16(at, item); await e.w16(at + 2, n ^ key); await e.w16(at + 4, 0); await e.w16(at + 6, key);
}

export async function openBag(d, e, b) {
  if ((await d.until(() => actionMenu(e, b), { max: 3600 })) < 0) return false;
  const c = await e.r8(ACTION_CURSOR + b);
  if (c & 2) await tap(d, e, KEY.UP);
  if (!(c & 1)) await tap(d, e, KEY.RIGHT);
  await tap(d, e, KEY.A);
  if ((await d.until(() => bagOpen(e), { max: 1800 })) < 0) return false;
  await d.step(60);
  return true;
}
export async function openParty(d, e) {
  await tap(d, e, KEY.A, 40); await tap(d, e, KEY.A, 20); // the item, USE
  if ((await d.until(async () => (await screen(e)) === 'party', { max: 600 })) < 0) return false;
  await d.step(90);
  return true;
}
// A pressed for `frames`, as the walk does: which screens were seen, how often each came, the longest time on one same step
async function mash(d, e, frames) {
  const came = {}; let was = '', step = '', same = 0, longest = 0, at = '';
  for (let f = 0; f < frames; f += 8) {
    await e.keys(f % 16 ? 0 : KEY.A); await d.step(8);
    const now = await screen(e), s = `${now} ${await e.r8(A.gMain + GMAIN_STATE)}`;
    if (now !== was) came[now] = (came[now] ?? 0) + 1;
    same = s === step ? same + 8 : 0;
    if (same > longest) { longest = same; at = s; }
    was = now; step = s;
  }
  await e.keys(0);
  return { came, longest, at };
}
// B until the action menu is back
async function backOut(d, e, b) {
  for (let i = 0; i < 20 && !(await actionMenu(e, b) && (await inMain(e))); i++) await tap(d, e, KEY.B, 60);
  return (await actionMenu(e, b)) && (await inMain(e));
}

async function alone(t, states) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    const e = d.A;
    await givePokemon(e, strong(SPECIES.TREECKO, [[GROWL, 40], [TACKLE, 35]])); await e.w16(PLAYER_PARTY + MON.hp, 100);
    await putItems(e, REVIVE, 1);
    for (const [dir, n] of PLACE.trainer.sight) await d.walk(e, dir, n);
    for (let i = 0; i < 200 && !(await actionMenu(e, 0)); i++) await tap(d, e, KEY.A, 14);
    const bag = await openBag(d, e, 0), m = await mash(d, e, 3600), qty = await qtyOf(e), back = await backOut(d, e, 0);
    t.check('(alone) the same keys go round the same screens without the pair battle, and B gets out', bag && (m.came.party ?? 0) >= 3 && qty === 1 && back,
      `bag ${bag}, came ${JSON.stringify(m.came)}, longest on one step ${m.longest} (${m.at}), Revives left ${qty}, back ${back}`);
  } finally { await d.close(); }
}

async function play(t, states, who, what) {
  const name = `${who} ${what}`;
  const two = ['bench', 'theirs', 'down'].includes(what), mine = what === 'bench'; // both bring two; the target is the user's own
  const falls = ['mash', 'cancel', 'use', 'down'].includes(what); // the other player's lead faints on the first turn (poison)
  const item = what === 'potion' ? POTION : REVIVE, refused = ['mash', 'cancel', 'standing'].includes(what);
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const moves = [[GROWL, 40], [TACKLE, 35]];
    await givePokemon(d.A, strong(SPECIES.TREECKO, moves)); await givePokemon(d.B, strong(SPECIES.MUDKIP, moves));
    if (two) { await givePokemon(d.A, strong(SPECIES.GROVYLE, moves, { slot: 1 })); await givePokemon(d.B, strong(SPECIES.MARSHTOMP, moves, { slot: 1 })); }
    const h = who === 'host' ? d.A : d.B, o = who === 'host' ? d.B : d.A, hb = who === 'host' ? 0 : 2, ob = 2 - hb;
    const owner = mine ? h : o, of = (mine ? hb : ob) / 2, slot = two ? 1 : 0, now = of * 3 + slot; // the target's place in the battle's party of six
    const species = [[SPECIES.TREECKO, SPECIES.GROVYLE], [SPECIES.MUDKIP, SPECIES.MARSHTOMP]][of][slot];
    if (falls) { await o.w16(PLAYER_PARTY + MON.hp, 1); await o.w32(PLAYER_PARTY + (MON.status ?? 80), POISON); }
    if (what === 'potion' || what === 'standing') await o.w16(PLAYER_PARTY + MON.hp, 100);
    await h.w16(PLAYER_PARTY + MON.hp, 100);
    await putItems(h, item, 2);
    await startBattle(d);
    await enemyMoves(d, GROWL);
    // a fainted Pokemon is not brought to a battle: the reserve faints here, in both games' copy of the party
    if (two) for (const e of [d.A, d.B]) await e.w16(PLAYER_PARTY + now * MON.bytes + MON.hp, 0);
    const picture = async () => `HP of it A ${await hpAt(d.A, now)} B ${await hpAt(d.B, now)}; ${what === 'potion' ? 'Potions' : 'Revives'} left ${await qtyOf(h, item)}; field A ${await field(d.A)} B ${await field(d.B)}; absent A ${await d.A.r8(ABSENT)} B ${await d.B.r8(ABSENT)}; screens A ${await screen(d.A)} B ${await screen(d.B)}`;
    if (falls) {
      await chooseMove(d, d.A, 0, 0); await chooseMove(d, d.B, 2, 0); // Growl; the poison takes it
      const fell = await d.until(async () => (await hpAt(d.A, of * 3)) === 0 && (await d.A.r8(ABSENT)) & (1 << ob), { max: 3600 });
      const menu = await d.until(async () => { if (await actionMenu(h, hb)) return true; await tap(d, d.A, KEY.B, 8); return false; }, { max: 3600 });
      if (fell < 0 || menu < 0) { t.check(`(${name}) one player is left alone`, false, await picture()); return; }
      await d.step(90); await enemyMoves(d, GROWL);
    }
    const before = await hpAt(h, now), bag = await openBag(d, h, hb);
    if (what === 'mash') {
      const m = await mash(d, h, 7200);
      t.check(`(${name}) the screens keep going round, nothing stops and nothing is spent`, bag && m.longest < 300 && (m.came.party ?? 0) >= 5 && (await qtyOf(h, item)) === 2,
        `came ${JSON.stringify(m.came)}, longest on one step ${m.longest} frames (${m.at}); ${await picture()}`);
    } else if (!bag || !(await openParty(d, h))) { t.check(`(${name}) the party screen opens for the item`, false, await picture()); return; }
    if (what !== 'mash' && what !== 'cancel') {
      for (let i = 0; i < 8 && (await speciesAt(h, await h.r8(PARTY_MENU + 9))) !== species; i++) await tap(d, h, KEY[PLACE.partyNext ?? 'DOWN']);
      const found = (await speciesAt(h, await h.r8(PARTY_MENU + 9))) === species;
      if (!found) { t.check(`(${name}) the target is in the party screen`, false, await picture()); await d.A.shot(`${LOCAL}/revive-${who}-${what}.png`); return; }
      await tap(d, h, KEY.A, 100);
    }
    if (refused) {
      const back = await backOut(d, h, hb);
      t.check(`(${name}) B goes back to the action menu with the Revives unspent`, back && (await qtyOf(h, item)) === 2 && (await hpAt(h, now)) === before, await picture());
      if (!back) { t.note((await d.diag()).slice(0, 1500)); return; }
    } else {
      for (let i = 0; i < 12 && !(await inMain(h)); i++) await tap(d, h, KEY.A, 60);
      const used = `back in the battle ${await inMain(h)}; at once: ${await picture()}`;
      if (!falls) await chooseMove(d, o, ob, 0);
      let left = false, f = 0, sent = ''; // the turn runs and the next choice comes to both
      for (; f < 5400; f += 18) {
        const a = await actionMenu(h, hb), b = await actionMenu(o, ob);
        if (!a) left = true;
        if (left && a && b && f > 300) break;
        if ((await pairState(d.A)) !== 'battle') break;
        if (what === 'down' && !sent && (await screen(o)) === 'party') { const r = await pickInMenu(d, o, species); sent = `the owner sends it out: found ${r.found}; `; }
        if (!a) await tap(d, h, KEY.B, 14); else await d.step(18);
      }
      await d.step(90);
      const goes = left && f < 5400 && (await pairState(d.A)) === 'battle';
      t.check(`(${name}) the turn runs and both players choose again`, goes, `${used}; ${sent}${f} frames later: ${await picture()}`);
      const seen = [];
      for (const e of [d.A, d.B]) seen.push(await drawn(e, BATTLER_SPRITE, ob), await drawn(e, HEALTHBOX, ob));
      t.check(`(${name}) the other player's Pokemon is seen with its box in both games`, seen.every(Boolean), `picture and box in A ${seen.slice(0, 2)}, in B ${seen.slice(2)}`);
      if (process.env.COOP_SHOT) for (const e of [d.A, d.B]) await e.shot(`${LOCAL}/revive-${who}-${what}-${e.name}.png`);
      const max = await hpMax(h, now), want = what === 'potion' ? Math.min(max, before + 20) : max >> 1;
      t.check(`(${name}) one is spent and the Pokemon has its HP in both games`, (await qtyOf(h, item)) === 1 && (await hpAt(d.A, now)) === want && (await hpAt(d.B, now)) === want, `HP before ${before}, wanted ${want}; ${await picture()}`);
      if (!goes) { t.note((await d.diag()).slice(0, 1500)); return; }
    }
    await fightToEnd(d);
    const own = await hpAt(owner, slot);
    // a player whose Pokemon all fainted goes to the last heal place after the battle (lib/coop_ko.lua): only the user's game is asked to be in the field
    t.check(`(${name}) the battle is won in both games`, (await last(d.A)) === '1' && (await last(d.B)) === '1' && (await inOverworld(h)), `A ${await last(d.A)}, B ${await last(d.B)}`);
    if (!refused) t.check(`(${name}) its owner keeps it so after the battle`, own > (what === 'potion' ? 100 : 0), `HP ${own}`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  if (PLACE.pairWhy || PLACE.battleBagWhy) { t.note(`not on this game: ${PLACE.pairWhy ?? PLACE.battleBagWhy}`); return; }
  for (const c of CASES) {
    const [who, what] = c.trim().split(' ');
    if (who === 'alone') await alone(t, states); else await play(t, states, who, what);
  }
}
