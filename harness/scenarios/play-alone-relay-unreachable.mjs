// SPDX-License-Identifier: GPL-3.0-or-later

// play-alone-relay-unreachable: "Play alone" when its relay cannot be reached. The portal then
// never calls host(), so the in-game stub used to stay out: `_cp_still()` was false for good and every "Save now" waited its 10 s
// (Coop.CP_SOLO_WAIT) and was refused. Now `Coop:checkpoints` with `solo` asks for the stub and the tick installs it by itself.
// Setup: the solo checkpoints on, no host(), no join(), no connection at all (the game is only ever in the overworld).
//   (1) A few seconds later the stub is in and the game counts as free: no socket, no room.
//   (2) Save now, standing: saved at once, none refused.
//   (3) Walking with a direction held, 4 presses: each saved well inside the wait, none refused.
export const title = '"Play alone" with no relay: the stub installs by itself and "Save now" saves (no 10 s wait, no refusal)';

import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { msgRe } from '../lib/msg.mjs';

const lua = (e, x) => e.lua(`return tostring(${x})`);
const newest = (e) => lua(e, 'coop.client.cp.idx.solo[1] and coop.client.cp.idx.solo[1].id or ""');
const press = (e) => lua(e, 'coop.cp_save_solo()');
const refused = (e, from) => e.logs.slice(from).filter((l) => /not saved: /.test(l)).length;
const noticed = (e, from) => { const re = msgRe('note.cp_no_save'); return e.logs.slice(from).filter((l) => re.test(l)).length; };

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const { A } = d;
  try {
    await checkpointsOn(A, { solo: true }); // as main.gd _play does for "Play alone"; host() is never called
    const from0 = A.logs.length;
    let ready = false, frames = 0;
    for (; frames < 240 && !ready; frames += 10) {
      await d.step(10);
      ready = (await lua(A, 'coop.client:_cp_still()')) === 'true';
    }
    const hasSock = await lua(A, 'coop.client.sock ~= nil');
    const inRoom = await lua(A, 'coop.client.in_room == true');
    t.check('(1) no relay: the stub installs by itself and the game is free', ready && hasSock === 'false' && inRoom === 'false',
      `free after ${frames} frames; socket ${hasSock}; in a room ${inRoom}`);

    let from = A.logs.length;
    const r2 = await press(A);
    const n2 = await newest(A);
    t.check('(2) standing: Save now writes the solo checkpoint at once, nothing refused', r2 === 'true' && n2 !== '' && refused(A, from) === 0,
      `answer ${r2}; newest ${n2 || 'none'}; refusals ${refused(A, from)}`);

    from = A.logs.length;
    let saves = 0, last = n2, waited = 0;
    for (let i = 0; i < 4; i++) {
      await A.keys(KEY[i % 2 ? 'LEFT' : 'RIGHT']);
      await d.step(6 + 4 * i);
      await press(A);
      for (let f = 0; f < 120 && (await newest(A)) === last; f += 2) { await d.step(2); waited += 2; }
      const n = await newest(A);
      if (n !== last) saves++;
      last = n;
    }
    await A.keys(0);
    await d.step(30);
    t.check('(3) walking, 4 presses: 4 checkpoints inside 2 s each, none refused or told', saves === 4 && refused(A, from) === 0 && noticed(A, from) === 0,
      `saved ${saves}/4; frames waited ${waited}; refusals ${refused(A, from)}; notices ${noticed(A, from)}; newest ${last}; log lines since start ${A.logs.length - from0}`);
  } finally {
    await d.close();
  }
}
