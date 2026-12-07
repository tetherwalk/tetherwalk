// SPDX-License-Identifier: GPL-3.0-or-later

import { runCase, ORDERS } from '../lib/story-case.mjs';
import { REC } from '../lib/addr.mjs';
import { flagSet } from '../lib/game.mjs';
import { loadGame } from '../../tools/story-lib.mjs';
import { scan } from '../../tools/story-scan.mjs';
import { planRow } from '../../tools/story-pre.mjs';

export const title = 'a scripted sequence of pair trainers (Route 111 Winstrates): defeated together, never fought again';

const TFLAG = 0x500;
const PAIRS = [[292, 299]]; // Victor + Victoria (the next pair, Vivi + Vicky, is the script's second talk)
const talkLog = (id, re) => new RegExp(`trainer battle ${id}: ${re}`);

export default async function (t, states) {
  const g = loadGame(REC.id);
  const row = scan(g).rows.find((r) => r.label === 'Route111_EventScript_Victor');
  if (!row) throw new Error('the row Route111_EventScript_Victor is not in the scan');
  const seen = {};
  const out = await runCase({
    g, row, plan: planRow(g, row), order: ORDERS[0], netKey: '0', states,
    check: async ({ d, fromA, fromB }) => {
      const logs = [...d.A.logs.slice(fromA), ...d.B.logs.slice(fromB)].filter((l) => /trainer battle/.test(l));
      seen.logs = logs.join(' | ');
      for (const [first, second] of PAIRS) {
        seen[first] = {
          merged: logs.some((l) => talkLog(first, `pair battle with ${second}`).test(l)),
          again: logs.some((l) => talkLog(second, '(pair battle|the original)').test(l)),
          released: logs.some((l) => talkLog(second, 'none').test(l)),
          flags: [await flagSet(d, d.A, TFLAG + first), await flagSet(d, d.B, TFLAG + first), await flagSet(d, d.A, TFLAG + second), await flagSet(d, d.B, TFLAG + second)],
        };
      }
      return [];
    },
  });
  t.note(`the sweep case ended ${out.status} ${out.code} after ${out.frames} frames`);
  for (const [first, second] of PAIRS) {
    const s = seen[first];
    if (!s) { t.check(`pair ${first}+${second}: the case reached the check`, false, `${out.status} ${out.code} ${out.detail}`); continue; }
    t.check(`${first}: the battle goes as a pair battle with ${second}`, s.merged, seen.logs);
    t.check(`${first} and ${second} are defeated in both games`, s.flags.every((f) => f === 1), `A/B ${first}: ${s.flags.slice(0, 2)}, A/B ${second}: ${s.flags.slice(2)}`);
    t.check(`${second} is not battled again by the script (released without a battle)`, !s.again && s.released, `again ${s.again}, released ${s.released}`);
  }
}
