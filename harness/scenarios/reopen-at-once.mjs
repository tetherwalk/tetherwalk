// SPDX-License-Identifier: GPL-3.0-or-later

// reopen-at-once: B's app dies without a goodbye (its connection stays half open at the relay, as a phone or a crash leaves it) and is
// opened again at once. Its own old seat still counts as taken for some seconds, so the relay answers "room full" to the player whose
// seat it is.
//   (1) The new app joins with the seat the closed one had: it is told "full" at least once, asks again by itself and gets in.
//   (2) Nobody is told that the room is full, and A sees B again.
//   (3) A third app that never was in the room is told that it is full, once, and stops asking.
import { setTimeout as delay } from 'node:timers/promises';
import { Duo } from '../lib/duo.mjs';
import { Emu, LUA_MAIN } from '../lib/emu.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'an app closed and opened again at once gets its own seat back, and a stranger is told the room is full';
export const unlocked = true;

const FULL = 'local t = coop.client.told.full return t and t.n or 0';
const spare = async (d, name, state) => { // an app already open, so that nothing but the relay's patience is measured
  const e = await Emu.start({ name, scripts: [LUA_MAIN] });
  await e.load(state);
  d.ports.set(e, await d.net.portFor(e));
  return e;
};
const present = async (e) => (await e.lua('return tostring(coop.client.partner_present)')) === 'true';
// the relay's patience is real time, whatever the speed of the games
async function during(d, seconds, done) {
  const from = Date.now(), end = from + seconds * 1000;
  let full = 0;
  for (let n = 1; Date.now() < end; n++) {
    await d.step(20);
    await delay(Math.max(0, from + (n * 20000) / 60 - Date.now())); // the game waits in frames: no faster than a player's screen
    full = Math.max(full, Number(await d.last.lua(FULL)));
    if (await done()) return { ok: true, full, secs: seconds - (end - Date.now()) / 1000 };
  }
  return { ok: false, full, secs: seconds };
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const extra = [];
  try {
    const code = await d.connect();
    const old = d.B;
    const again = d.last = await spare(d, 'B2', states.littleroot);
    d.net.blackhole(old);
    d.net.orphan(old); // the relay hears nothing: neither data nor a close
    await old.close();
    d.B = again;
    await again.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(again)}, 1)`);
    const r = await during(d, 40, async () => (await present(d.A)) && (await present(again)));
    t.check('the old seat was still taken when the new app asked (precondition)', r.full >= 1, `told "full" ${r.full} times`);
    t.check('the app opened again at once is back in its room by itself', r.ok, `${r.secs.toFixed(1)} s; room ${await again.lua('return tostring(coop.client.room)')}`);
    const said = again.logs.map(String).filter((l) => msgRe('note.server_full').test(l));
    t.check('and is never told that its room is full', said.length === 0, said[0] ?? '-');

    const third = d.last = await spare(d, 'X', states.littleroot);
    extra.push(third);
    d.C = third; // the clock of every step runs it too
    await third.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(third)})`);
    const idle = 'return tostring(coop.client.link == nil and coop.client.reconnect_at == nil and not coop.client.joining)';
    const s = await during(d, 40, async () => (await third.lua(idle)) === 'true');
    const tries = Number(await third.lua('return require("lib.coop.common").M.FULL_TRIES'));
    t.check('a stranger is asked to wait, then told that the room is full, and stops', s.ok && s.full === tries, `${s.secs.toFixed(1)} s, ${s.full} of ${tries} tries`);
    t.check('and the two of the room are still together', (await present(d.A)) && (await present(again)));
  } finally {
    d.C = null;
    await d.close();
    await Promise.allSettled(extra.map((e) => e.close()));
  }
}
