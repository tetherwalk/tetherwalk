// SPDX-License-Identifier: GPL-3.0-or-later

// story-flag-across-a-drop: B's connection drops while its story goes on, and comes back by itself. On the rejoin each game sends its
// whole story and merges the other's. What B had written meanwhile also went out as live writes, which A took as they came, and A's
// snapshot, made before them, was merged in B: each game ended with the other's old value, and nothing put them right. The same with a
// write made while the partner's snapshot is still on its way. B sets or clears one shared flag in every frame, through the drop and on.
// (1) back in the room at once: both games end with the same flags; (2) the same with B's network held for a while right after the
// rejoin, so that A's snapshot reaches it late; (3) a Leader's mark written with no badge stays in B's game alone, live and on a rejoin.
import { Duo } from '../lib/duo.mjs';
import { setStarted } from './randomizer-scaled-wild.mjs';
import { WRITER, HAVE } from './story-flag-while-moving.mjs';
import { lua } from './joint-save.mjs';

export const title = 'a story flag written around a dropped connection ends the same in both games';

export default async function (t, states) {
  t.note('invented setup: B\'s trainer flags are written by hand, one a frame, and its client looks at them in every frame');
  const d = await Duo.start({ stateA: states.route101 ?? states.littleroot, stateB: states.route101 ?? states.littleroot });
  try {
    await d.connect();
    for (const e of [d.A, d.B]) await setStarted(e, 1);
    await d.step(120);
    d.chunk = 1;
    await d.B.lua(WRITER);
    const ids = await d.B.lua('return table.concat(FLAG_WRITER.ids, ",")'), list = ids.split(',');
    const inRoom = async () => (await lua(d.B, 'coop.client.in_room and coop.client.partner_present')) === 'true';
    for (const [n, held] of [[1, 0], [2, 40]]) {
      await d.B.lua('FLAG_WRITER.on = true; return "ok"');
      await d.step(list.length + 20); // every flag moved at least once with both in the room
      d.net.cut(d.B);
      const out = await d.until(async () => !(await inRoom()), { max: 120 });
      const back = await d.until(inRoom, { max: 1800 });
      if (held) d.net.stall(d.B, held);
      await d.step(held + 20);
      await d.B.lua('FLAG_WRITER.on = false; return "ok"');
      await d.step(180);
      const [a, b] = [await d.A.lua(HAVE(ids)), await d.B.lua(HAVE(ids))];
      const off = list.filter((_, i) => a[i] !== b[i]).map((id) => Number(id).toString(16));
      t.check(`(${n}) ${held ? `A's snapshot is held ${held} frames` : 'B comes back by itself'}: both games have the same flags`,
        out >= 0 && back >= 0 && a.length === list.length && off.length === 0,
        `out after ${out}, back after ${back} frames; ${off.length} of ${list.length} differ: ${off.slice(0, 8)}`);
    }
    // the game marks a Leader a moment before its script gives the badge: alone the mark would close the Leader for good in A
    const alone = await d.B.lua(`local o, save = {}, coop.client.save
      for _, l in ipairs(FLAG_WRITER.leaders) do
        if save:flag(l[1]) == 0 and save:flag(l[2]) == 0 then save:write_flag(l[1], 1); o[#o + 1] = l[1] end
      end
      return table.concat(o, ",")`);
    const marks = async () => `${await d.A.lua(HAVE(alone))}/${await d.B.lua(HAVE(alone))}`;
    await d.step(120);
    const live = await marks();
    d.net.cut(d.B);
    const gone = await d.until(async () => !(await inRoom()), { max: 120 });
    const again = await d.until(inRoom, { max: 1800 });
    await d.step(180);
    const after = await marks(), n = alone.split(',').length, want = `${'0'.repeat(n)}/${'1'.repeat(n)}`;
    t.check("(3) a Leader's mark with no badge stays in B's game, live and on a rejoin",
      alone !== '' && gone >= 0 && again >= 0 && live === want && after === want, `A/B live ${live}, after the rejoin ${after}`);
  } finally {
    await d.close();
  }
}
