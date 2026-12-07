// SPDX-License-Identifier: GPL-3.0-or-later

export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { pos, posStr } from '../lib/game.mjs';
import { step, last, UI } from './pair-trade.mjs';
import { synced, lua } from './joint-save.mjs';
import { msgAny, msgRe } from '../lib/msg.mjs';

export const title = 'a connection drops mid-walk: both wait in a native-looking box and go on when it comes back by itself; leaving is not a pause';

const role = async (e) => lua(e, 'coop.client.trade.s and coop.client.trade.s.role');
// waiting: the pause session holds our script open (TR_ACTIVE) and has shown its text: either still in the SHOW step or past it,
// in the wait for "go" with the text left in the box. The SHOW step alone ends as soon as the text is printed, which takes a game's
// text speed: on an expansion hack both games were never in it at the same frame (A's SHOW ended before B's connection noticed the drop)
const shown = async (e) => (await step(e))?.ui === UI.SHOW ||
  (await lua(e, 'coop.client.trade.s and coop.client.trade.s.y and coop.client.trade.s.y.wait and coop.client.trade.s.y.wait.go')) === 'true';
const waiting = async (e) => (await role(e)) === 'W' && (await lua(e, 'coop.client.trade.s.kind')) === 'pause' &&
  (await lua(e, 'coop.client.box:u8("TR_ACTIVE")')) === '1' && (await shown(e));

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const ok = await d.until(() => synced(d), { max: 600 });
    t.check('both together and at the same point', ok >= 0, `${ok} frames`);

    // (1) A walks left; B's connection drops on the way
    const p0 = await pos(d.A);
    await d.A.keys(KEY.LEFT);
    await d.step(10);
    await d.B.lua('collectgarbage("stop"); return "ok"'); // the dropped socket is still uncollected when the new one connects
    d.net.cut(d.B);
    const paused = await d.until(async () => (await waiting(d.A)) && (await waiting(d.B)), { max: 300 });
    const p1 = await pos(d.A);
    await d.step(120);
    const p2 = await pos(d.A);
    await d.A.keys(0);
    t.check('(1) B drops mid-walk: both games show "Waiting for your partner..." in our script and A no longer moves (LEFT held)',
      paused >= 0 && p1.x === p2.x && p1.y === p2.y, `${paused} frames; A ${posStr(p0)} -> ${posStr(p1)} -> ${posStr(p2)}; A ${await role(d.A)}, B ${await role(d.B)}`);
    const fromB = d.B.logs.length;
    const back = await d.until(async () => (await synced(d)) && (await role(d.A)) === 'nil' && (await role(d.B)) === 'nil', { max: 1800 });
    t.check('(1) B\'s client goes back to the room by itself and both resume',
      back >= 0 && (await last(d.A)).startsWith('W pause resumed') && (await last(d.B)).startsWith('W pause resumed') && d.B.hasLog(msgAny(['note.room_ready', 'note.room_wait']), fromB),
      `${back} frames; A ${await last(d.A)}, B ${await last(d.B)}`);
    // a second drop while both stand: the reconnect, made on a frame like the first one, gets the lowest free fd again, which is
    // the number the first reconnect's socket had (the first connection was made inside a bench eval and has another one)
    d.net.cut(d.B);
    const pause2 = await d.until(async () => (await role(d.A)) === 'W', { max: 600 });
    const back2 = pause2 < 0 ? -1 : await d.until(async () => (await synced(d)) && (await role(d.A)) === 'nil' && (await role(d.B)) === 'nil', { max: 1800 });
    t.check('(1) a second drop: B comes back by itself again and both resume', back2 >= 0, `pause ${pause2}, back ${back2} frames; A ${await last(d.A)}, B ${await last(d.B)}`);
    const fromA1 = d.A.logs.length, fromB1 = d.B.logs.length;
    await d.B.lua('collectgarbage("restart"); collectgarbage("collect"); collectgarbage("collect"); return "ok"');
    await d.step(360);
    const gone = d.A.logs.slice(fromA1).find((l) => msgRe('note.partner_gone').test(l));
    const lost = d.B.logs.slice(fromB1).find((l) => /disconnected \(lost\)/.test(l));
    t.check('(1) B\'s heap is collected after the reconnects and the live connection holds (no further drop in 360 frames)',
      !gone && !lost && (await lua(d.B, 'coop.client.in_room')) === 'true' && (await lua(d.A, 'coop.client.partner_present')) === 'true',
      `A: ${gone ?? 'no "partner left"'}; B: ${lost ?? 'no drop'}; B in room ${await lua(d.B, 'coop.client.in_room')}`);
    const p3 = await d.walk(d.A, 'LEFT', 1);
    const seen = await d.until(async () => (await lua(d.A, 'coop.client.obj_id')) !== 'nil', { max: 600 });
    t.check('(1) A walks again and sees B again', p3.x < p2.x && seen >= 0, `A ${posStr(p2)} -> ${posStr(p3)}; B's avatar ${seen}`);

    // (2) B leaves on purpose
    await d.B.lua('coop.leave()');
    await d.step(120);
    const p4 = await d.walk(d.A, 'RIGHT', 1);
    t.check('(2) B leaves the room: no pause, A goes on alone', (await role(d.A)) === 'nil' && p4.x === p3.x + 1 &&
      (await lua(d.A, 'coop.client.seen')) === 'nil', `A ${posStr(p3)} -> ${posStr(p4)}; A ${await role(d.A)}`);
  } finally { await d.close(); }
}
