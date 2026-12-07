// SPDX-License-Identifier: GPL-3.0-or-later

// later-rival-battle: a later rival battle, on Route 110. The rival's original party (3 Pokémon) is split in order with the small
// rival: the first two for the rival (opponent 1, slots 0-1), the third for the small rival (opponent 2, slot 3), as a 2v2
// pair battle. The small rival shows their own picture (the small May, spare picture 92) and says nothing (no defeat text);
// each game draws its partner with the spare back picture (the partner's link entry says Ruby during the battle). The prize
// is the rival's, split as always (1200 / 2), the rival ends up defeated in both games and her script goes on (the Itemfinder).
// Invented memory setup (it does not exist in the game): as in first-rival-battle, plus the rival's scene on Route 110 not seen yet
// (VAR_ROUTE110_STATE 0, the rival shown) and the test warp below her; A then steps onto the scene's trigger.
import { KEY } from '../lib/emu.mjs';
import { A, MON, BM, pos, posStr, flag, flagSet, setVar, warpVia, bagCount } from '../lib/game.mjs';
import { clearFlag } from './starters-in-parallel.mjs';
import { rivalDuo, finish, money, last, levels, pairState } from './first-rival-battle.mjs';
import { readFileSync } from 'node:fs';
import { sym, K, dataFile, PLACE } from '../lib/addr.mjs';

export const title = 'a later rival battle (Route 110): her party split 3 = 2 + 1 with the small rival, who does not talk';

const MAY_110 = 530, TFLAG = 0x500, PRIZE = 1200, HIDE_RIVAL_110 = 0x397, ROUTE110_STATE = 0x69, PIC_SMALL_MAY = 92;
// the rival's party here (PLACE.rival110): Emerald's three, slots 0-1 for her and 3 for the small rival, prize 1200 by default
const R = { slots: [0, 1, 3], prize: PRIZE, ...PLACE.rival110 };
const ITEMFINDER = K.ITEM_DOWSING_MACHINE ?? 261; // 1.9.2 renamed it (ITEM_ITEMFINDER is ITEM_DOWSING_MACHINE, 712)
// the partner's art (lib/art.lua from the data's sprites.lua): a game whose data carry no sheets or are not approved (an expansion hack: pair-characters is
// pending) draws the partner as the player's own character and the small rival with the trainer's own picture, so the link
// entry never says Ruby and no spare picture is set; that is what these two checks then hold
const SPRITES = readFileSync(dataFile('sprites.lua'), 'utf8');
const ART = !/\bsheets = \{\s*\}/.test(SPRITES) && !/\bapproved = false\b/.test(SPRITES); // approved = false: the art is ready but off
const LINK_PLAYERS = sym('gLinkPlayers'), LINK_PLAYER_BYTES = 0x1c, RUBY = 2, EMERALD = 3;
// the partner's link version byte in each game (A is multiplayer id 0, B is 1)
const partnerVersion = (d) => Promise.all([d.A.r8(LINK_PLAYERS + LINK_PLAYER_BYTES), d.B.r8(LINK_PLAYERS)]);
const box = (e, f) => e.lua(`return tostring(coop.client.box:${f})`).then(Number);

export default async function (t, states) {
  const d = await rivalDuo(states);
  try {
    for (const e of [d.A, d.B]) { await clearFlag(e, HIDE_RIVAL_110); await setVar(e, ROUTE110_STATE, 0); }
    await warpVia(d.B, 0, 25, 33, 57, { adv: (n) => d.step(n) });
    const fromA = d.A.logs.length;
    await warpVia(d.A, 0, 25, 34, 57, { adv: (n) => d.step(n) });
    t.note('invented setup: as in first-rival-battle, the rival\'s Route 110 scene not seen yet; A at (34,57) steps onto the trigger at (34,56), B at (33,57)');
    // room under the money cap where the bench save sits near it (PLACE.moneyRoom: a game's holds 999900)
    if (PLACE.moneyRoom) for (const e of [d.A, d.B]) await e.lua(`coop.client.save:set_money(${PLACE.moneyRoom})`);
    const m0 = [await money(d.A), await money(d.B)];
    await d.walk(d.A, 'UP', 1);
    let pic = 0, textB = -1, lone = 0;
    for (let i = 0; i < 80 && (await pairState(d.A)) !== 'battle'; i++) {
      if (!d.A.hasLog(/trainer battle/, fromA)) { await d.A.press(KEY.A, 4, 4); await d.step(14); } else await d.step(10);
    }
    t.check('the rival battles as a pair: her party split with the small rival',
      d.A.hasLog(new RegExp(`trainer battle ${MAY_110}: pair battle with 0 \\(the rival's party split`), fromA),
      `${posStr(await pos(d.A))} ${d.A.logs.slice(fromA).filter((l) => /trainer battle/.test(l)).join(' | ')}`);
    await d.until(async () => (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle', { max: 1200 });
    lone = await box(d.B, 'u8("PB_LONE")'); textB = await box(d.B, 'u32("PB_TEXT_B")'); pic = await box(d.B, 'u8("PB_PIC_B")');
    const e = await d.A.rr(A.gEnemyParty, 600), lv = levels(e);
    t.check(`${R.slots.length} Pokémon in order: ${R.slots.filter((i) => i < 3).length} for the rival (slots ${R.slots.filter((i) => i < 3).join(', ')}), ${R.slots.filter((i) => i >= 3).length} for the small rival (slots ${R.slots.filter((i) => i >= 3).join(', ')})`,
      lv.every((l, i) => (l > 0) === R.slots.includes(i)), `levels ${lv.join(' ')}`);
    // invented setup (R.weaken, a game): her six Pokémon come at the players' level with held items and innates, so a Tackle
    // battle outlasts the bench's presses; every opponent Pokémon is left with 1 HP once the battle is on (the master's battlers too)
    if (R.weaken) {
      for (const x of [d.A, d.B]) for (const i of R.slots) await x.w16(A.gEnemyParty + i * MON.bytes + MON.hp, 1);
      for (const b of [1, 3]) await d.A.w16(A.gBattleMons + b * BM.bytes + BM.hp, 1);
      t.note('invented setup: every opponent Pokémon left with 1 HP once the battle is on (R.weaken)');
    }
    if (ART) {
      const ruby = await d.until(async () => (await partnerVersion(d)).every((v) => v === RUBY), { max: 600 });
      t.check('each game draws its partner with the spare back picture: the partner\'s link entry says Ruby', ruby >= 0,
        `A, B: ${(await partnerVersion(d)).join(', ')}`);
    } else {
      await d.step(120);
      // the battle's own link exchange fills the entry (1.9.2 reads 0 there in the battle): only Ruby or Sapphire draws the spare picture
      t.check('no partner art on this game: the partner\'s link entry never says Ruby (the partner keeps this game\'s own back picture)',
        (await partnerVersion(d)).every((v) => v !== RUBY), `A, B: ${(await partnerVersion(d)).join(', ')}`);
    }
    const PIC = ART ? PIC_SMALL_MAY : 0; // 0: no picture set by the mod, the trainer's own
    t.check(`the small rival: ${ART ? 'their own picture (the small May, spare 92)' : 'the trainer\'s own picture (no spare one on this game)'}, no defeat text, in both games`,
      lone === 2 && textB === 0 && pic === PIC && (await box(d.A, 'u32("PB_TEXT_B")')) === 0, `B: lone ${lone}, text ${textB}, picture ${pic}`);
    const n = await finish(d);
    await d.step(60);
    const rA = await last(d.A), rB = await last(d.B);
    t.check('they win and the rival ends up defeated in both games', rA.startsWith('1 ') && rB.startsWith('1 ') &&
      (await flag(d.A, TFLAG + MAY_110)) === 1 && (await flagSet(d, d.B, TFLAG + MAY_110)) === 1,
      `A ${rA}, B ${rB} (${n} presses)${rA.startsWith('1 ') ? '' : '; ' + await d.diag()}`);
    const vOut = await partnerVersion(d);
    t.check('after the battle the partner\'s link entry says Emerald again', vOut.every((v) => v === EMERALD), `A, B: ${vOut.join(', ')}`);
    const m1 = [await money(d.A), await money(d.B)];
    t.check(`prize: the rival's ${R.prize} / 2 = ${R.prize / 2} for each`, m1[0] - m0[0] === R.prize / 2 && m1[1] - m0[1] === R.prize / 2, `A ${m0[0]} -> ${m1[0]}, B ${m0[1]} -> ${m1[1]}`);
    const iA = await bagCount(d.A, R.itemfinder ?? ITEMFINDER), iB = await bagCount(d.B, R.itemfinder ?? ITEMFINDER);
    t.check('her script goes on: the Itemfinder', iA === 1, `A ${iA}, B ${iB}`);
  } finally { await d.close(); }
}
