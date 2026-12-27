// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-text-pace: how long a page of battle text stays up in a pair battle. A link battle's text passes its pages by itself and
// ignores the keys: 2 seconds a page on FireRed and LeafGreen, under 1 on Emerald. The mod's rule (lua/lib/pair.lua _page_tick): every
// game counts Emerald's 50 frames, and a new press of A or B passes the page at once, in the game of whoever pressed. Measured frame
// by frame in both games over a whole battle of the route pair:
// (1) nobody presses outside the menus: every page 50 frames in both games;
// (2) only A presses: A's pages are shorter and B's are still 50. A runs the battle and gets ahead of B, who still sees every page: the
//     battle ends the same in both, with the same experience and nothing lost on the cable.
// Invented memory setup (it does not exist in the game): two level 50 Pokemon with Tackle that knock out an opponent in one hit (no
// level-up). Single sections: COOP_P=1,2
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, givePokemon, inOverworld, PLAYER_PARTY, MON } from '../lib/game.mjs';
import { startBattle, turnSelect, chooseMove, strong, tap, last, pairState, TACKLE } from './pair-battle-switches.mjs';
import { sym, PLACE, SPECIES } from '../lib/addr.mjs';

export const title = 'pair battle: a page of text stays under a second, and A or B passes it in one\'s own game';

const PAGE = 50; // Emerald's own length: TextPrinterWaitAutoMode lets go when its count reaches 49
// the length of every page (the message box waiting: TextPrinter.active +0x1B, state +0x1C 1 to 3), inside the battle's own screen
const PROBE = `PAGES = {}; local P, run = ${sym('sTextPrinters')}, 0
callbacks:add("frame", function()
  local st = emu:read8(P + 0x1C)
  if emu:read32(${A.gMain} + 4) & ~1 == ${A.BattleMainCB2} and emu:read8(P + 0x1B) == 1 and st >= 1 and st <= 3 then run = run + 1
  elseif run > 0 then PAGES[#PAGES + 1] = run; run = 0 end
end) return "ok"`;
const pages = async (e) => (await e.lua('return table.concat(PAGES, " ")')).split(' ').filter(Boolean).map(Number);
const overflow = (e) => e.lua('return string.format("%d", coop.client.box:u8("VL_OVERFLOW"))');

export default async function (t, states) {
  const want = (n) => !process.env.COOP_P || process.env.COOP_P.split(',').includes(String(n));
  for (const [n, who] of [[1, 'nobody'], [2, 'A']]) {
    if (!want(n)) continue;
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      const move = [[PLACE.finishMove ?? TACKLE, 35]];
      await givePokemon(d.A, strong(SPECIES.TREECKO, move));
      await givePokemon(d.B, strong(SPECIES.MUDKIP, move));
      const exp0 = [await d.A.rr(PLAYER_PARTY, MON.bytes), await d.B.rr(PLAYER_PARTY, MON.bytes)];
      const menu = await startBattle(d);
      for (const e of [d.A, d.B]) await e.lua(PROBE);
      const f0 = d.A.frame;
      let turns = 0, over = 0;
      const out = async () => (await inOverworld(d.A)) && (await inOverworld(d.B));
      for (let i = 0; i < 700 && !(await out()); i++) {
        if (await turnSelect(d)) {
          turns++;
          await d.step(90);
          await chooseMove(d, d.A, 0, 0); await chooseMove(d, d.B, 2, 0);
          await d.until(async () => !(await turnSelect(d)), { max: 900 });
        }
        if (who === 'A') await tap(d, d.A, KEY.A, 14); else await d.step(18);
        over = Math.max(over, Number(await overflow(d.A)), Number(await overflow(d.B)));
      }
      const frames = d.A.frame - f0, a = await pages(d.A), b = await pages(d.B);
      await d.until(async () => (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil', { max: 1200 });
      const res = [await last(d.A), await last(d.B)], ok = (x) => x.length > 0 && x.every((v) => Math.abs(v - PAGE) <= 1);
      const text = `A [${a.join(' ')}], B [${b.join(' ')}] frames; ${turns} turns, ${frames} frames from the first menu to the field`;
      if (n === 1) t.check(`(1) nobody presses: every page of text stays ${PAGE} frames in both games`, menu && ok(a) && ok(b) && a.length === b.length, text);
      else t.check(`(2) only A presses: A's pages pass on the press, B's still stay ${PAGE} frames and none is missing`,
        menu && a.length > 0 && Math.max(...a) <= 22 && ok(b) && a.length === b.length, text);
      const exp1 = [await d.A.rr(PLAYER_PARTY, MON.bytes), await d.B.rr(PLAYER_PARTY, MON.bytes)];
      const gained = exp0.map((x, k) => !x.equals(exp1[k]));
      t.check(`(${n}) the battle is won in both games, each Pokemon has its experience and nothing was lost on the cable`,
        res.join() === '1,1' && gained.every(Boolean) && over === 0, `result A ${res[0]}, B ${res[1]}; changed ${gained}; cable overflow ${over}`);
    } finally { await d.close(); }
  }
}
