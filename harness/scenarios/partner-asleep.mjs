// SPDX-License-Identifier: GPL-3.0-or-later

// partner-asleep: a player's app goes to the background. (1) A is told at once, its status says "away", and it goes on playing;
// (2) B comes back and A is told; (3) more looks at a message inside 30 s say nothing again; (4) a game that comes back without
// saying so is back as soon as anything of it arrives.
// The paused app is B's client doing nothing (no frame, no receive) while B's emulator goes on: the simulated network times each
// connection by its own game's frames, so what a stopped emulator sent would never arrive.
export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { synced, lua } from './joint-save.mjs';
import { msgFmt, playerName } from '../lib/msg.mjs';

export const title = 'partner asleep: the app in the background is said at once, again when it is back, and not for every look';

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const together = async () => (await synced(d)) && (await lua(d.A, 'coop.client.partner_present')) === 'true' &&
    (await lua(d.B, 'coop.client.partner_present')) === 'true';
  const away = async () => (await lua(d.A, 'coop.client.partner_away')) === 'true';
  const said = (key) => d.A.logs.filter((l) => l.includes(msgFmt(key, playerName(2)))).length;
  const status = () => d.A.logs.filter((l) => l.includes('@@coop-status') && l.includes('"away":')).at(-1) ?? '';
  // what the app does: coop.away(true) as it pauses, after which the client neither runs nor reads; and the way back
  const pause = () => d.B.lua('coop.away(true) local c = coop.client c.on_frame = function() end c._on_received = function() end');
  const wake = (say = true) => d.B.lua(`local c = coop.client c.on_frame, c._on_received = nil, nil ${say ? 'coop.away(false)' : ''}`);
  try {
    await d.connect();
    t.check('both together', (await d.until(together, { max: 600 })) >= 0);

    await pause();
    const told = await d.until(async () => (await away()) && said('note.partner_away') === 1, { max: 300 });
    t.check('(1) B puts the game down: A is told, and B\'s client does nothing more', told >= 0, `${told} frames`);
    await d.step(60);
    t.check('(1) A\'s status line says away', /"away":true/.test(status()), status().slice(0, 200));
    await d.step(600);
    t.check('(1) and it stays so while B is paused, said once', (await away()) && said('note.partner_away') === 1);

    await wake();
    const back = await d.until(async () => !(await away()) && said('note.partner_resumed') === 1, { max: 600 });
    t.check('(2) B comes back: A is told', back >= 0 && /"away":false/.test(status()), `${back} frames`);

    let seen = 0;
    for (let i = 0; i < 4; i++) {
      await pause();
      if ((await d.until(away, { max: 150 })) >= 0) seen++;
      await wake();
      await d.until(async () => !(await away()), { max: 600 });
    }
    t.check('(3) four more looks inside 30 s: the status follows, nothing is said again',
      seen === 4 && said('note.partner_away') === 1 && said('note.partner_resumed') === 1,
      `${seen} seen, ${said('note.partner_away')} away, ${said('note.partner_resumed')} back`);

    await pause();
    t.check('(4) B puts it down again', (await d.until(away, { max: 300 })) >= 0);
    await wake(false);
    const woke = await d.until(async () => !(await away()), { max: 1800 });
    t.check('(4) B comes back without saying so: the next thing it sends ends it', woke >= 0 && (await together()), `${woke} frames`);
  } finally { await d.close(); }
}
