// SPDX-License-Identifier: GPL-3.0-or-later

// server-goes-silent: the path to the server dies and nobody is told (a router that restarts, a phone between two networks): no close, no
// error, nothing arrives any more. The system may take a quarter of an hour to report it, so the client asks (a ping) and takes a
// server that does not answer as a lost connection: it goes back to the room by itself and both play on. (1) B's path dies while both
// walk. (2) A's (the host's) does. (3) A pause longer than the wait, with the connection alive, drops nothing.
export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { synced, lua } from './joint-save.mjs';

export const title = 'the server goes silent without closing: the client notices, goes back to the room by itself and both play on';

const together = async (d) => (await synced(d)) && (await lua(d.A, 'coop.client.partner_present')) === 'true' &&
  (await lua(d.B, 'coop.client.partner_present')) === 'true' && (await lua(d.A, 'coop.client.trade.s')) === 'nil' && (await lua(d.B, 'coop.client.trade.s')) === 'nil';
const drops = (e, from) => e.logs.slice(from).filter((l) => /disconnected \(/.test(l));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    t.check('both together', (await d.until(() => together(d), { max: 600 })) >= 0);
    for (const [n, e, o] of [[1, d.B, d.A], [2, d.A, d.B]]) {
      const from = e.logs.length, fromO = o.logs.length, t0 = Date.now();
      d.net.blackhole(e); // this connection only: the one the client makes next is a new path
      let lost = -1;
      for (let f = 0; lost < 0 && Date.now() - t0 < 90000; f += 60) { // the client's wait is on the clock too, and the bench runs faster than it
        await d.step(60);
        if (drops(e, from).length) lost = f + 60;
        else if (f > 1500) await sleep(100);
      }
      const why = drops(e, from)[0] ?? 'no drop';
      t.check(`(${n}) ${e.name}'s path dies: its client notices by itself`, lost >= 0 && /does not answer/.test(why), `${lost} frames, ${Date.now() - t0} ms; ${why}`);
      const back = await d.until(() => together(d), { max: 3000 });
      t.check(`(${n}) ${e.name} goes back to the room by itself and both are together; ${o.name}'s own connection never dropped`,
        back >= 0 && drops(o, fromO).length === 0, `${back} frames; ${drops(o, fromO)[0] ?? ''}`);
    }
    const at = d.all ? d.all.map((e) => e.logs.length) : [d.A.logs.length, d.B.logs.length];
    await sleep(12000);
    await d.step(1500);
    const dropped = [d.A, d.B].flatMap((e, i) => drops(e, at[i]));
    t.check('(3) a pause longer than the wait drops nothing', dropped.length === 0 && (await together(d)), dropped.join(' | '));
  } finally { await d.close(); }
}
