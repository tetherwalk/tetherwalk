// SPDX-License-Identifier: GPL-3.0-or-later

import { lua, free } from './joint-save.mjs';
import { both, press, where, fresh, show, speechish } from './start-over-in-slot.mjs';

export const title = 'NEW GAME against CONTINUE on the same frame: the host\'s pick wins in both games, nobody stuck, no D21';

export function skip() { return undefined; }

export default async function (t, states) {
  for (const [tag, a, b] of [['(a)', 'new', 'continue'], ['(b)', 'continue', 'new']]) {
    const r = await both(t, states, tag, a, b);
    try {
      const d = r.d, s = r.s;
      const hostNew = a === 'new';
      for (let i = 0; i < 20 && hostNew; i++) await press(d, [d.A, d.B], 'A', 4, 26);
      const step = [await lua(d.A, 'coop.client.screen.gtask'), await lua(d.B, 'coop.client.screen.gtask')];
      const moved = hostNew ? [speechish(await where(d.A)) || (await fresh(d.A)), speechish(await where(d.B)) || (await fresh(d.B))] : [true, true];
      const walks = hostNew ? true : (await d.until(async () => (await free(d.A)) && (await free(d.B)), { max: 900 })) >= 0;
      const sameGame = (await fresh(d.A)) === (await fresh(d.B));
      t.check(`${tag} host ${a.toUpperCase()}, guest ${b.toUpperCase()} on the same frame: both in the host's game (${hostNew ? 'new' : 'old'}), nobody stuck, no D21`,
        sameGame && (hostNew ? moved[0] && moved[1] && (await fresh(d.A)) : walks && !(await fresh(d.A))) && s.differ === 0 && !s.busy && s.back === 0 && !s.crashed,
        `${show(s)}; same game ${sameGame}; steps ${step}; moved ${moved}; walks ${walks}`);
    } finally { await r.d.close(); }
  }
  // (c) only the guest presses (the host idle at its menu): the host follows it, both in the same game (the guest's pick stands when the
  // host makes none; it is no longer made by the guest alone but asked of the host and answered)
  for (const pick of ['new', 'continue']) {
    const r = await both(t, states, '(c)', null, pick);
    try {
      const d = r.d, s = r.s;
      const isNew = pick === 'new';
      for (let i = 0; i < 20 && isNew; i++) await press(d, [d.A, d.B], 'A', 4, 26);
      const walks = isNew ? true : (await d.until(async () => (await free(d.A)) && (await free(d.B)), { max: 900 })) >= 0;
      const sameGame = (await fresh(d.A)) === (await fresh(d.B));
      t.check(`(c) only the guest picks ${pick.toUpperCase()}: the host follows, both in the same game, nobody stuck, no D21`,
        sameGame && (await fresh(d.A)) === isNew && walks && s.differ === 0 && !s.busy && s.back === 0 && !s.crashed, `${show(s)}; same game ${sameGame}; walks ${walks}`);
    } finally { await r.d.close(); }
  }
}
