// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-entry: the way into a pair battle without Emerald's parade of both parties (some 7 s; FireRed never had it). Wild and
// trainer battles: the parade's buffer, marked before the step, still holds the mark, and the battle is fought to the end with both
// parties in it. A partner of an earlier build (COOP_LUA_A or COOP_LUA_B = that build's lua/coop_main.lua) says nothing about
// leaving it out, so both parade as before: the buffer then holds the other one's Pokemon.
// Both also check that each player threw: at the first action menu, in both games, battlers 0 and 2 have their Pokemon's sprite and
// health box (on Radical Red the second player's trainer picture stayed on screen in a wild pair battle).
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, givePokemon, inOverworld } from '../lib/game.mjs';
import { K, FAMILY, PLACE, SPECIES, sym } from '../lib/addr.mjs';
import { startBattle, waitTurn, strong, GROWL } from './pair-battle-switches.mjs';
import { bothToRoute101, encounter } from './wild-pair-battle.mjs';

export const title = 'pair battle entry: no parade of both parties when both builds can leave it out';
export const unlocked = true;

const SWIFT = 129, WON = 1;
const MP_SIZE = K.MULTI_PARTNER_SIZE ?? 0x20, MARK = 0xA5;
const OLD = !!(process.env.COOP_LUA_A || process.env.COOP_LUA_B);
const PARADES = OLD && FAMILY !== 'frlg';

const mark = async (d) => {
  for (const e of [d.A, d.B]) for (let i = 0; i < 3 * MP_SIZE; i += 4) await e.w32(A.gMultiPartnerParty + i, 0xA5A5A5A5);
};
// the species of the buffer's three entries (the first halfword of each), or 'untouched'
const shown = async (e) => {
  const b = await e.rr(A.gMultiPartnerParty, 3 * MP_SIZE);
  return b.every((x) => x === MARK) ? 'untouched' : [0, 1, 2].map((i) => b.readUInt16LE(i * MP_SIZE)).join(',');
};

// struct Sprite (0x44 bytes): data[] at +0x2e, flags at +0x3e (bit 0 in use, bit 2 invisible). A Pokemon's battle sprite keeps its
// battler in data[0] and its species in data[2]; a trainer's picture does not
const SPRITE_IDS = sym('gBattlerSpriteIds'), BOX_IDS = sym('gHealthboxSpriteIds'), SPRITES = sym('gSprites');
const sprite = async (e, id) => e.rr(SPRITES + id * 0x44, 0x44);
// "battler:species,box" of the two players' battlers
const onField = async (e) => {
  const out = [];
  for (const b of [0, 2]) {
    const mon = await sprite(e, await e.r8(SPRITE_IDS + b)), box = await sprite(e, await e.r8(BOX_IDS + b));
    out.push(`${mon.readInt16LE(0x2e)}:${mon.readInt16LE(0x32)},${(box[0x3e] & 5) === 1 ? 'box' : 'no box'}`);
  }
  return out.join(' ');
};

async function fight(t, d, name, species) {
  const want = `0:${species[0]},box 2:${species[1]},box`, field = [await onField(d.A), await onField(d.B)];
  t.check(`${name}: both players threw, in both games`, field.every((f) => f === want), field.join(' | '));
  const got = [await shown(d.A), await shown(d.B)];
  if (PARADES) t.check(`${name}: an earlier build in the pair: both games parade`, got[0] === `${species[1]},0,0` && got[1] === `${species[0]},0,0`, got.join(' | '));
  else t.check(`${name}: no parade in either game`, got.every((s) => s === 'untouched'), got.join(' | '));
  const multi = (await d.A.r32(A.gBattleTypeFlags)) & K.BT_MULTI;
  t.check(`${name}: a link multi battle`, multi !== 0, `flags ${await d.A.r32(A.gBattleTypeFlags)}`);
  let outcome = 0;
  const over = async () => (await inOverworld(d.A)) && (await inOverworld(d.B));
  for (let i = 0; i < 900 && !(await over()); i++) {
    for (const e of [d.A, d.B]) await e.keys(KEY.A);
    await d.step(4);
    for (const e of [d.A, d.B]) await e.keys(0);
    await d.step(14);
    outcome = (await d.A.r8(A.gBattleOutcome)) || outcome;
  }
  t.check(`${name}: the battle is won and both are back in the field`, (await over()) && outcome === WON, `outcome ${outcome}, ${await d.diag()}`);
}

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  const mv = [[SWIFT, 20], [GROWL, 40]];
  const team = async (d) => {
    await givePokemon(d.A, strong(SPECIES.TREECKO, mv, { slot: 0, count: 1 }));
    await givePokemon(d.B, strong(SPECIES.MUDKIP, mv, { slot: 0, count: 1 }));
  };
  const species = [SPECIES.TREECKO, SPECIES.MUDKIP];

  let d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await team(d);
    await bothToRoute101(d);
    await mark(d);
    t.check('wild: an encounter', (await encounter(d, d.A)) >= 0, '');
    t.check('wild: at the first turn', await waitTurn(d), await d.diag());
    await fight(t, d, 'wild', species);
  } finally {
    await d.close();
  }

  d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    await team(d);
    await mark(d);
    t.check('trainer: at the first turn', await startBattle(d), await d.diag());
    await fight(t, d, 'trainer', species);
  } finally {
    await d.close();
  }
}
