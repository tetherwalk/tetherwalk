// SPDX-License-Identifier: GPL-3.0-or-later

import { msgRe } from '../lib/msg.mjs';
import { lua, joint } from './joint-save.mjs';
import { both, show, fresh } from './start-over-in-slot.mjs';

export const title = '"Delete game" together on one device only: the partner\'s game is not started over without its player\'s pick; told once';

export function skip() { return undefined; }

const told = (e, from) => { const re = msgRe('note.peer_nosave'); return e.logs.slice(from).filter((l) => re.test(l)).length; };

export default async function (t, states) {
  const cases = [
    ['(a)', 'the guest deleted, the host picks CONTINUE', ['B'], 'continue', 'new', 'A'],
    ['(b)', 'the host deleted, the guest picks CONTINUE', ['A'], 'new', 'continue', 'B'],
    ['(c)', 'the guest deleted, the host picks NEW GAME', ['B'], 'new', 'new', null],
  ];
  for (const [tag, what, wipe, a, b, keeper] of cases) {
    const r = await both(t, states, tag, a, b, { wipe });
    try {
      const d = r.d, s = r.s;
      const n = { A: told(d.A, 0), B: told(d.B, 0) };
      const nf = { A: await fresh(d.A), B: await fresh(d.B) };
      const clean = s.loads === 0 && !s.busy && !s.crashed && r.held === 'nil';
      if (keeper) {
        const gone = keeper === 'A' ? 'B' : 'A';
        const kept = await joint(d[keeper]);
        t.check(`${tag} ${what}: the ${keeper === 'A' ? 'host' : 'guest'}'s game continues the old game (not dragged into the new one), told once; the other is in a new game`,
          clean && !nf[keeper] && kept === 1 && n[keeper] === 1 && n[gone] === 0 && nf[gone],
          `${show(s)}; ${keeper} joint ${kept}; told A ${n.A} B ${n.B}; fresh A ${nf.A} B ${nf.B}; held ${r.held}; pair ${await lua(d.A, 'coop.client.cp_pair')}`);
      } else {
        t.check(`${tag} ${what}: both in a new game (the host's own pick; told at most once, not when it had picked NEW GAME already), nothing old loads`,
          clean && nf.A && nf.B && n.A <= 1 && n.B === 0,
          `${show(s)}; told A ${n.A} B ${n.B}; fresh A ${nf.A} B ${nf.B}; held ${r.held}`);
      }
    } finally { await r.d.close(); }
  }
}
