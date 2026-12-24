// SPDX-License-Identifier: GPL-3.0-or-later

// leave-room-texts: what a player reads when the partner is missing, with two real cores. (1) B's connection is cut: A is told
// the game waits, its pause box says how to go on alone. (2) B leaves on purpose: A is told to leave the room too (no "the game
// waits"), and the story gate is in fact closed while A stays in the room. (3) Both ways round, the one who left comes back with
// the same code. (4) "Leave room" from the pause box gives the controls back.
export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { pos, posStr } from '../lib/game.mjs';
import { synced, lua } from './joint-save.mjs';
import { msgRe, msgFmt, playerName } from '../lib/msg.mjs';

export const title = 'partner missing: left on purpose versus connection cut read differently, the same code takes them back';

const role = (e) => lua(e, 'coop.client.trade.s and coop.client.trade.s.role');
const present = (e) => lua(e, 'coop.client.partner_present');
const awayBox = (e) => e.lua('local m, t, s = require("lib.mailbox"), require("lib.trade"), require("lib.strings") ' +
  'local b = t.text(s.get("trade.away")) .. "\\255" return tostring(emu:readRange(m.ADDR + m.OFF.TR_TEXT, #b) == b)');

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const paused = () => d.until(async () => (await role(d.A)) === 'W' && (await awayBox(d.A)) === 'true', { max: 600 });
  const together = () => d.until(async () => (await synced(d)) && (await role(d.A)) === 'nil' && (await role(d.B)) === 'nil', { max: 1800 });
  const note = (e, from, key) => e.logs.slice(from).find((l) => msgRe(key).test(l));
  try {
    const code = await d.connect();
    t.check('both together and at the same point', (await together()) >= 0);

    // (1) the connection drops
    let from = d.A.logs.length;
    d.net.cut(d.B);
    const p = await paused();
    t.check('(1) B\'s connection is cut: A is told the game waits, and its pause box says how to play alone',
      p >= 0 && !!note(d.A, from, 'note.partner_gone') && !note(d.A, from, 'note.partner_quit'),
      `${p} frames; told "${note(d.A, from, 'note.partner_gone')}"; A ${await role(d.A)}`);
    t.check('(1) B comes back by itself', (await together()) >= 0);

    // (2) B (the guest) leaves on purpose
    from = d.A.logs.length;
    await d.B.lua('coop.leave()');
    await d.step(120);
    const told = d.A.logs.slice(from).find((l) => l.includes(msgFmt('note.partner_quit', playerName(2))));
    t.check('(2) B leaves the room: A reads "leave the room too", not "the game waits", and is not paused',
      !!told && !note(d.A, from, 'note.partner_gone') && (await role(d.A)) === 'nil', `told "${told}"; A ${await role(d.A)}`);
    t.check('(2) and it is true: with A still in the room the story gate is closed',
      (await lua(d.A, 'coop.client.real_gate')) === '1' && (await lua(d.A, 'coop.client.free')) !== 'true',
      `gate ${await lua(d.A, 'coop.client.real_gate')}, free ${await lua(d.A, 'coop.client.free')}`);

    // (3) the guest comes back with the same code; then the host leaves and comes back with it
    await d.B.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(d.B)})`);
    const back = await d.until(async () => (await present(d.A)) === 'true' && (await present(d.B)) === 'true', { max: 600 });
    t.check('(3) the guest joins again with the same code', back >= 0 && (await together()) >= 0, `${back} frames`);
    from = d.B.logs.length;
    await d.A.lua('coop.leave()');
    await d.step(120);
    const toldB = d.B.logs.slice(from).find((l) => l.includes(msgFmt('note.partner_quit', playerName(1))));
    await d.A.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(d.A)})`);
    const back2 = await d.until(async () => (await present(d.A)) === 'true' && (await present(d.B)) === 'true', { max: 600 });
    t.check('(3) the host leaves (B is told the same) and joins again with the same code',
      !!toldB && back2 >= 0 && (await together()) >= 0, `told "${toldB}"; ${back2} frames`);

    // (4) leave the room from the pause box
    d.net.cut(d.B);
    const p4 = await paused();
    await d.A.lua('coop.leave()');
    // the box closes once its text has finished printing (several seconds at a slow text speed)
    const gone = await d.until(async () => (await role(d.A)) === 'nil', { max: 900 });
    await d.step(60);
    const at = await pos(d.A);
    const to = await d.walk(d.A, 'LEFT', 1);
    t.check('(4) "Leave room" from the pause box: the box goes and A walks on alone',
      p4 >= 0 && gone >= 0 && to.x < at.x && (await lua(d.A, 'coop.client.real_gate')) === '0',
      `box gone after ${gone} frames; ${posStr(at)} -> ${posStr(to)}; A ${await role(d.A)}, gate ${await lua(d.A, 'coop.client.real_gate')}`);
  } finally { await d.close(); }
}
