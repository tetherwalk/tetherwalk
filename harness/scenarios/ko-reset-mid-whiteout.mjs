// SPDX-License-Identifier: GPL-3.0-or-later

// ko-reset-mid-whiteout: both save together with 3000 money. B's party then faints in the field with 5000 money, so B's game
// runs the whiteout (lib/coop_ko.lua); in the middle of it B resets and picks CONTINUE. The loaded game has the save's own money
// and party: the old life's fainted-party rule writes nothing on it.
export const unlocked = true;
import { PLAYER_PARTY, MON, pos, posStr, givePokemon } from '../lib/game.mjs';
import { bothAt, SCENE_GIFT } from './shared-hm-tm-key-items.mjs';
import { synced, joint, lua, saveFromMenu } from './joint-save.mjs';
import { continueGame } from './reset-without-saving.mjs';

export const title = 'a reset during the fainted-party whiteout: the loaded game keeps the money and party of its save';

const SPOT = SCENE_GIFT;
export const skip = () => (SPOT ? undefined : 'this game has no story NPC gift spot (harness/lib/addr.mjs PLACE.gifts)');

export default async function (t, states) {
  const d = await bothAt(states, SPOT.group, SPOT.map, SPOT.a, SPOT.b);
  try {
    const { B } = d;
    if ((await lua(B, 'require("lib.names")("CB2_WhiteOut") ~= false and require("lib.names")("CB2_WhiteOut") ~= nil')) !== 'true') {
      t.note('this game\'s data has no whiteout routine (it heals where it stands): not applicable');
      return;
    }
    const money = () => lua(B, 'coop.client.save:money()').then(Number);
    const hp = () => B.r16(PLAYER_PARTY + MON.hp);
    const ko = () => lua(B, 'coop.client.ko and coop.client.ko.state');
    await d.until(() => synced(d), { max: 600 });
    await lua(B, 'coop.client.save:set_money(3000)');
    await givePokemon(B, { slot: 0, count: 1, hp: 20 });
    await d.step(60);
    const hp0 = await hp();
    const saved = await saveFromMenu(d, B);
    const p0 = await pos(B);
    t.check('joint save with 3000 money and a party that stands', saved.frames >= 0 && (await joint(B)) === 1 && (await money()) === 3000 && hp0 > 0,
      `${saved.frames} frames; joint save ${await joint(B)}; money ${await money()}; HP ${hp0}`);
    await d.step(120);

    await lua(B, 'coop.client.save:set_money(5000)');
    await B.w16(PLAYER_PARTY + MON.hp, 0);
    const white = await d.until(async () => (await ko()) === 'whiting', { max: 600, step: 2 });
    await d.step(20);
    t.check('B\'s party faints in the field: the whiteout is running', white >= 0 && (await ko()) === 'whiting', `${white} frames; ko ${await ko()}`);

    await B.reset();
    const at = await continueGame(d, B);
    await d.step(600); // past the whiteout's own length
    t.check('B resets mid whiteout and picks CONTINUE: in the world, no rule left from before', at >= 0 && (await ko()) === 'nil', `${at} frames; ko ${await ko()}`);
    t.check('the loaded game has its own save\'s money', (await money()) === 3000, `money ${await money()} (saved 3000, 5000 when it whited out)`);
    const p1 = await pos(B);
    t.check('and its party and place', (await hp()) === hp0 && p1.map === p0.map && p1.group === p0.group, `HP ${await hp()} (saved ${hp0}); ${posStr(p1)} (saved ${posStr(p0)})`);
  } finally { await d.close(); }
}
