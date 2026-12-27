// SPDX-License-Identifier: GPL-3.0-or-later

// One cut and return for the room-cut-* scenarios: B's network goes away for OUTAGE frames (every retry refused), then comes back
// and B's client returns to its seat by itself. Also what "free in the world" means, and the transport note.
import { inOverworld, A } from './game.mjs';

export const OUTAGE = 600; // ten seconds of game
const STABLE = 360; // both must stay together this long: a little over the client's retry period, so a flap shows

const lua = (e, x) => e.lua(`return tostring(${x})`);
export const paused = async (e) => (await lua(e, 'coop.client.trade.s and coop.client.trade.s.role')) === 'W';
export const free = async (e) => (await inOverworld(e)) && (await e.r8(A.sGlobalScriptContextStatus)) !== 0 && (await e.r8(A.sLockFieldControls)) === 0;
// in the world, or waiting for the partner in our pause box
export const freeOrPaused = async (e) => (await free(e)) || (await paused(e));
export const together = async (d) => (await lua(d.A, 'coop.client.partner_present')) === 'true' && (await lua(d.B, 'coop.client.partner_present')) === 'true';

export const transport = (t, d) => t.note(d.tls ? 'the room is reached over TLS (server/tls.mjs, certificate checked), through a plain bridge on the loopback' : 'the room is reached without TLS (COOP_TLS unset)');

// frames until A knows B is gone, or -1
export const gone = (d) => d.until(async () => (await lua(d.A, 'coop.client.partner_present')) !== 'true', { max: 1200 });

export async function cut(d) {
  d.cutAt = d.B.frame;
  d.tlsBefore = d.tls?.stats.handshakes ?? 0;
  d.net.down(d.B);
}
// the outage lasts OUTAGE frames of B's from the cut, then the network is back
export async function restore(d) {
  const left = OUTAGE - (d.B.frame - d.cutAt);
  if (left > 0) await d.step(left);
  d.net.up(d.B);
}
// Both see each other again and stay so: the frames it took, or -1. Over TLS the return is a new handshake.
export async function back(d, { max = 1800 } = {}) {
  const n = await d.until(async () => (await together(d)) && !(await paused(d.A)) && !(await paused(d.B)), { max });
  let held = 0;
  if (n >= 0) while (held < STABLE && await together(d)) { await d.step(30); held += 30; }
  return n >= 0 && held >= STABLE && (!d.tls || d.tls.stats.handshakes > d.tlsBefore) ? n : -1;
}
