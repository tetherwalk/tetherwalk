// SPDX-License-Identifier: GPL-3.0-or-later

// trio-story-flag-across-a-drop: story-flag-across-a-drop with three players. The writer, a guest, sets or clears one shared flag in every
// frame while a connection is lost and comes back by itself. (1) the writer's own; (2) the third player's, who writes nothing: it has to
// take in what the other two agreed on meanwhile; (3) the writer's, with its network held for a while right after the rejoin, so that the
// other two snapshots reach it late. At the end the three games have the same flags.
import { setStarted } from './randomizer-scaled-wild.mjs';
import { WRITER, HAVE } from './story-flag-while-moving.mjs';
import { start } from './trio-wild-double-battle.mjs';
import { lua } from './joint-save.mjs';

export const title = 'trio: a story flag written around a dropped connection ends the same in the three games';

export default async function (t, states) {
  t.note('invented setup: B\'s trainer flags are written by hand, one a frame, and its client looks at them in every frame');
  const d = await start(states.littleroot);
  try {
    for (const e of d.all) await setStarted(e, 1);
    await d.step(120);
    d.chunk = 1;
    await d.B.lua(WRITER);
    const ids = await d.B.lua('return table.concat(FLAG_WRITER.ids, ",")'), list = ids.split(',');
    for (const [n, who, held] of [[1, 'B', 0], [2, 'C', 0], [3, 'B', 40]]) {
      const lost = d[who], seat = d.all.indexOf(lost);
      const inRoom = async () => (await lua(lost, 'coop.client.in_room')) === 'true'
        && (await lua(d.A, `coop.client.peers[${seat}] and coop.client.peers[${seat}].present`)) === 'true';
      await d.B.lua('FLAG_WRITER.on = true; return "ok"');
      await d.step(list.length + 20); // every flag moved at least once with the three in the room
      d.net.cut(lost);
      const out = await d.until(async () => !(await inRoom()), { max: 300 });
      const back = await d.until(inRoom, { max: 1800 });
      if (held) d.net.stall(lost, held);
      await d.step(held + 20);
      await d.B.lua('FLAG_WRITER.on = false; return "ok"');
      await d.step(240);
      const have = await Promise.all(d.all.map((e) => e.lua(HAVE(ids))));
      const off = list.filter((_, i) => new Set(have.map((h) => h[i])).size > 1).map((id) => Number(id).toString(16));
      t.check(`(${n}) ${who} drops and comes back${held ? `, the snapshots to it held ${held} frames` : ''}: the three games have the same flags`,
        out >= 0 && back >= 0 && have.every((h) => h.length === list.length) && off.length === 0,
        `out after ${out}, back after ${back} frames; ${off.length} of ${list.length} differ: ${off.slice(0, 8)}`);
    }
  } finally {
    await d.close();
  }
}
