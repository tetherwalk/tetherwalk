// SPDX-License-Identifier: GPL-3.0-or-later

// relay-orderly-close: the server closes B's connection the orderly way (a FIN, as a relay that is
// stopped or restarted, or a Local host phone whose app closes normally). mGBA's receive answers "again" at the end of the stream
// (stale errno), so B's client used to learn nothing until a send failed. Now B reports the lost connection within a few frames, goes
// back to the same room by itself, and both games walk on together. Control: nothing is reported while the connection is quiet.
export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { synced, lua } from './joint-save.mjs';

export const title = 'the server closes B\'s connection with a plain FIN: B notices at once and comes back by itself';

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const ok = await d.until(() => synced(d), { max: 600 });
    t.check('both together and at the same point', ok >= 0, `${ok} frames`);

    const quiet0 = d.B.logs.length;
    await d.step(300);
    t.check('a quiet connection is not reported as lost (300 frames)', !d.B.logs.slice(quiet0).some((l) => /disconnected \(lost\)/.test(l)),
      `B in room ${await lua(d.B, 'coop.client.in_room')}`);

    const from = d.B.logs.length;
    d.net.fin(d.B);
    const lost = await d.until(() => d.B.logs.slice(from).some((l) => /disconnected \(lost\)/.test(l)), { max: 120 });
    t.check('B reports the lost connection within 120 frames of the FIN', lost >= 0, `${lost} frames`);
    const back = await d.until(async () => (await synced(d)) && (await lua(d.B, 'coop.client.in_room')) === 'true' &&
      (await lua(d.A, 'coop.client.partner_present')) === 'true', { max: 1800 });
    t.check('B goes back to the room by itself and both are together again', back >= 0, `${back} frames`);
  } finally {
    await d.close();
  }
}
