// SPDX-License-Identifier: GPL-3.0-or-later

import { runCase, ORDERS } from '../lib/story-case.mjs';
import { contestScreens } from '../lib/bot.mjs';
import { flag, varGet } from '../lib/game.mjs';
import { loadGame } from '../../tools/story-lib.mjs';
import { scan } from '../../tools/story-scan.mjs';
import { planRow } from '../../tools/story-pre.mjs';
import { REC } from '../lib/addr.mjs';
import { msgAny } from '../lib/msg.mjs';

export const title = "a contest's scene is each player's own (the Lilycove artist): the partner is never pulled in nor kept waiting";

const LABEL = 'LilycoveCity_ContestLobby_EventScript_TryDoContestArtist';
const PAINTING = 0xA0; // FLAG_COOL_PAINTING_MADE (VAR_CONTEST_CATEGORY 0)
const LOBBY_STATE = 0x4099; // VAR_LILYCOVE_CONTEST_LOBBY_STATE
const SHARED = msgAny(['trade.waiting', 'trade.away_here', 'trade.waiting_name'], ['story lock-step']);

export default async function (t, states) {
  if (!contestScreens().size) { t.note('this game has no contests'); return; }
  const g = loadGame(REC.id);
  const res = scan(g);
  const row = res.rows.find((r) => r.label === LABEL);
  if (!row) throw new Error(`the row ${LABEL} is not in the scan`);
  // as the sweep: the pre-state holds the lobby state off every value of the map's frame table (2 is the link artist's scene)
  row.busy = res.rows.filter((q) => q.src === 'frame' && q.mapKey === row.mapKey && q.var === row.var).map((q) => q.val);
  const seen = {};
  const out = await runCase({
    g, row, plan: planRow(g, row), order: ORDERS[0], netKey: '0', states,
    check: async ({ d, fromA, fromB, busy }) => {
      seen.busy = busy;
      seen.paint = [await flag(d.A, PAINTING), await flag(d.B, PAINTING)];
      seen.stateB = await varGet(d.B, LOBBY_STATE - 0x4000);
      seen.shared = [...d.A.logs.slice(fromA).map((l) => `A ${l}`), ...d.B.logs.slice(fromB).map((l) => `B ${l}`)].filter((l) => SHARED.test(l));
      return [];
    },
  });
  t.note(`the sweep case ended ${out.status} ${out.code} after ${out.frames} frames`);
  if (!seen.paint) { t.check('the case reached the check', false, `${out.status} ${out.code} ${out.detail}`); return; }
  t.check('(1) Player 1 plays the artist scene to the painting', out.status === 'pass' && seen.busy.A && seen.paint[0] === 1,
    `${out.status} ${out.code}; A busy ${seen.busy.A}, painting flag A ${seen.paint[0]}`);
  t.check('(2) Player 2 never loses control and gets no painting', !seen.busy.B && seen.paint[1] === 0,
    `B busy ${seen.busy.B}, painting flag B ${seen.paint[1]}`);
  t.check('(3) no lock-step request and no wait in either game', seen.shared.length === 0, seen.shared.slice(0, 4).join(' | '));
  t.check("(4) Player 2's lobby state stays off the artist's", seen.stateB !== 1, `B state ${seen.stateB}`);
}
