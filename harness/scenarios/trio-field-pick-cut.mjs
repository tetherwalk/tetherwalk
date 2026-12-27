// SPDX-License-Identifier: GPL-3.0-or-later

// trio-field-pick-cut: the picks of two things in the field with three players (trio-field-pick) and a connection that dies in them.
// Fossils: the host asks first and its connection dies with the yes/no open; it says YES. Dojo: the same to C, the third player.
// The others' yes/no waits until the room is whole; then they take the one they want.
// Pass = everybody gets the one they said YES to, once; the three are free with the choice closed, also in the game that was away.
import { PLACE } from '../lib/addr.mjs';
import { run, picks } from './trio-field-pick.mjs';

export const title = 'trio: a connection dies in a pick of two things (fossils, the dojo): nobody gets two and nobody is left waiting';

export default async function (t, states) {
  if (!PLACE.fossils || !PLACE.dojo) { t.note('not on this game: no pick of two things in the field'); return; }
  const { fossils: [F, f], dojo: [D, j] } = picks();
  await run(t, states.littleroot, F, f, { take: [0, 1, 0], at: [F.a[0], F.b[1], F.b[0]], cut: 0, label: 'A cut: ' });
  await run(t, states.littleroot, D, j, { take: [0, 1, 1], at: [D.a[0], D.b[1], D.a[1]], order: [2, 0, 1], cut: 2, label: 'C cut: ' });
}
