// SPDX-License-Identifier: GPL-3.0-or-later

// trio-reserve-quits-mid-item: the reserve picks a Potion and quits at once, so the beaten fighter's game takes its battler back
// with the item on its way. That game had switched "in battle" off for the item's effect (lib/coop_reserve.lua): it must be on
// again, and the battle must end normally. Setup and helpers: trio-reserve-replaces-fighter, case (7).
export const unlocked = true;
import { A as SYM, pos, posStr, giveItem, flag, PLAYER_PARTY, MON } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { lua, pairState, box, gone, request, TANK, STRONG, WEAK, start, toBattle, fight, settle, reservePlayer } from './trio-reserve-replaces-fighter.mjs';

export const title = 'The reserve quits while its item is being used: the fighter\'s game stays in battle and the battle ends normally';

const T = PLACE.trainer, POTION = 13;
const inBattleBit = async (e) => (await lua(e, '(coop.client.env.mem.read8(require("data.symbols").addr.gMain + require("lib.tune").GMAIN_INBATTLE) & require("lib.tune").INBATTLE_BIT) ~= 0')) === 'true';

export default async function (t, states) {
  const d = await start(states, { a: WEAK, b: TANK, c: STRONG });
  try {
    const { A, B, C } = d;
    for (const slot of [0, 1]) await C.w16(PLAYER_PARTY + slot * MON.bytes + MON.hp, 100); // hurt: the Potion has something to heal
    if ((await toBattle(t, d, 1)) < 0) return;
    await giveItem(C, POTION, 2);
    // bench only: the item's verdict stays unread in the beaten fighter's game until the battler is taken back, so the quit lands
    // while the item is under way on any network; and what was under way then is noted
    await A.lua(`local box, u8 = coop.client.box, coop.client.box.u8
      box.u8 = function(self, k) if k == "RC_RES" and not GAVE_UP then return 0 end return u8(self, k) end
      local give = coop.client._rc_give_up
      coop.client._rc_give_up = function(self, why) GAVE_UP, GAVE_USED = true, self.rc and self.rc.used or false; return give(self, why) end
      return "ok"`);
    const pl = reservePlayer(C);
    let quit = false, sent = null, off = -1;
    const back = await fight(d, [A, B], async () => {
      if (quit) return;
      const r = await request(C);
      if (!r || r.kind !== 'action') { if (r) await pl.serve(); return; }
      quit = true;
      const slot = r.mons.find((m) => m.field).slot;
      sent = await C.lua(`return tostring(coop.reserve_choose({ a = "item", i = ${POTION}, p = ${slot} }))`);
      // the action is answered first, the item on the engine's next request: C leaves once that one is under way
      const under = await d.until(async () => (await lua(A, 'coop.client.rc.used')) === String(POTION), { max: 600, step: 2 });
      await C.lua('coop.leave(); return "ok"');
      const over = await d.until(async () => await gone(A), { max: 600, step: 2 });
      await d.step(20);
      off = (await pairState(A)) === 'battle' && !(await inBattleBit(A)) ? 1 : 0;
      t.check('the reserve quits with its item under way: the beaten fighter takes the battler back', sent === 'true' && under >= 0 && over >= 0 && (await lua(A, 'GAVE_USED')) === String(POTION),
        `choice ${sent}; ${over} frames; item under way ${await lua(A, 'GAVE_USED')}`);
      t.check('the fighter\'s game is in battle again (gMain.inBattle)', off === 0, `pair ${await pairState(A)}; inBattle ${await inBattleBit(A)}; RC_RES ${await box(A, 'RC_RES')}`);
    });
    t.check('the beaten fighter commands the reserve\'s Pokemon and the battle is won', quit && back && (await flag(A, T.flag)) === 1,
      `quit ${quit}, back ${back}; flag ${await flag(A, T.flag)}; outcome ${await A.r8(SYM.gBattleOutcome)}; A ${posStr(await pos(A))}`);
    const done = await settle(d, [A, B]);
    t.check('both fighters come out of the battle with a clean mailbox', done >= 0 && (await box(A, 'RC_B')) === 0 && (await box(A, 'RC_KIND')) === 0
      && (await box(A, 'RC_RES')) === 0 && !(await inBattleBit(A)) && !(await inBattleBit(B)), `${done} rounds; inBattle A ${await inBattleBit(A)} B ${await inBattleBit(B)}`);
  } finally { await d.close(); }
}
