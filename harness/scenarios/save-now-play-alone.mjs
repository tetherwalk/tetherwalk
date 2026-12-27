// SPDX-License-Identifier: GPL-3.0-or-later

// save-now-play-alone: "Save now" of "Play alone" while the player walks. The portal's button
// runs `coop.cp_save_solo()` once; a game that is not free at that instant (a door's fade, a step onto a trigger, a menu) is not refused:
// the press waits for the next free frame and the player is told only when none comes within Coop.CP_SOLO_WAIT.
//   (1) Standing in the overworld: saved at once.
//   (2) Walking with a direction held: every press is saved, none refused.
//   (3) Walking through a door, pressed while the door's fade runs (the game not free): saved once the player is in control on
//       the other side, not refused.
//   (4) The game's START menu open, closed a second after the press: saved once the menu is closed, not refused.
//   (5) The START menu left open for longer than the wait: told once, nothing written, and the given-up press is not taken later.
// Setup as the portal's "Play alone": the solo checkpoints on and a room hosted with no partner (main.gd _play / _connect). B idles.
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { PLACE } from '../lib/addr.mjs';
import { pos, posStr, goTo, inOverworld } from '../lib/game.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = '"Save now" alone while walking: a press at a busy instant waits for the next free frame; told only when none comes';

const lua = (e, x) => e.lua(`return tostring(${x})`);
// "Save now" has an entry of its own (lib/checkpoint.lua hand): the rolling autosave stays as it was
const newest = (e) => lua(e, 'coop.client.cp.idx.hand[1] and coop.client.cp.idx.hand[1].id or ""');
const still = async (e) => (await lua(e, 'coop.client:_cp_still()')) === 'true';
const waiting = async (e) => (await lua(e, 'coop.client.cp_solo_want ~= nil')) === 'true';
// what the portal runs (main.gd _open_saves: save_solo_pressed); the wrapper tells a refusal itself (coop_main.lua)
const press = (e) => lua(e, 'coop.cp_save_solo()');
// a refusal: the client's log line (Coop:cp_refused) and, with no portal attached, the notice itself (note.cp_no_save)
const refused = (e, from) => e.logs.slice(from).filter((l) => /not saved: /.test(l)).length;
const noticed = (e, from) => { const re = msgRe('note.cp_no_save'); return e.logs.slice(from).filter((l) => re.test(l)).length; };

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const { A } = d;
  try {
    await checkpointsOn(A, { solo: true });
    await A.lua(`coop.host("127.0.0.1", ${d.ports.get(A)})`);
    await d.step(120);
    const wait = Number(await lua(A, 'require("lib.coop").CP_SOLO_WAIT or 600'));
    const room = await lua(A, 'coop.client.room');

    // ---- (1) standing
    let from = A.logs.length;
    const r1 = await press(A);
    const n1 = await newest(A);
    t.check('(1) standing in the overworld, alone: Save now writes the solo checkpoint at once', r1 === 'true' && n1 !== '' && refused(A, from) === 0,
      `room ${room}; answer ${r1}; newest ${n1 || 'none'}; refusals ${refused(A, from)}; wait ${wait} frames`);

    // ---- (2) walking with a direction held
    from = A.logs.length;
    let saves = 0, last = n1, held = 0;
    for (let i = 0; i < 8; i++) {
      await A.keys(KEY[i % 2 ? 'LEFT' : 'RIGHT']);
      await d.step(5 + 3 * i); // a press at another point of the step each time
      await press(A);
      for (let f = 0; f < wait && (await waiting(A)); f += 2) { await d.step(2); held += 2; }
      await d.step(20);
      const n = await newest(A);
      if (n !== last) saves++;
      last = n;
    }
    await A.keys(0);
    await d.step(30);
    t.check('(2) walking, 8 presses at different points of a step: 8 checkpoints, none refused', saves === 8 && refused(A, from) === 0,
      `saved ${saves}/8; frames waited ${held}; refusals ${refused(A, from)}; newest ${last}`);

    // ---- (3) through a door: pressed while the fade runs
    const door = PLACE.door;
    const at = await goTo(A, door[0], door[1], { maxSteps: 14 });
    await d.step(10);
    const outside = await pos(A);
    from = A.logs.length;
    let pressedBusy = false, answer = '', before = await newest(A);
    await A.keys(KEY.UP);
    for (let f = 0; f < 240 && !pressedBusy; f++) {
      await d.step(1);
      if (!(await still(A))) { answer = await press(A); pressedBusy = true; }
    }
    await A.keys(0);
    let landed = null;
    for (let f = 0; f < wait + 120; f += 2) {
      await d.step(2);
      if ((await newest(A)) !== before) { landed = await pos(A); break; }
    }
    const inside = await pos(A);
    const moved = inside && outside && (inside.group !== outside.group || inside.map !== outside.map);
    t.check('(3) through a door, pressed while the fade runs: saved once the player is free on the other side, not refused',
      pressedBusy && answer === 'true' && landed !== null && moved && (await inOverworld(A)) && refused(A, from) === 0,
      `door ${door} reached ${posStr(at)}; pressed at a busy frame ${pressedBusy}, answer ${answer}; saved at ${posStr(landed)}; from ${posStr(outside)} to ${posStr(inside)}; refusals ${refused(A, from)}`);
    await d.step(60);

    // ---- (4) the START menu open, closed a second after the press
    from = A.logs.length;
    before = await newest(A);
    await A.keys(KEY.START); await d.step(4); await A.keys(0); await d.step(40);
    const menuBusy = !(await still(A));
    const r4 = await press(A);
    await d.step(60);
    const during = await newest(A);
    await A.keys(KEY.B); await d.step(4); await A.keys(0);
    let after = during;
    for (let f = 0; f < 240 && after === before; f += 2) { await d.step(2); after = await newest(A); }
    t.check('(4) START menu open at the press, closed a second later: nothing while it is open, saved once it is closed, not refused',
      menuBusy && r4 === 'true' && during === before && after !== before && refused(A, from) === 0,
      `menu busy ${menuBusy}; answer ${r4}; while open ${during}; after closing ${after} (was ${before}); refusals ${refused(A, from)}`);
    await d.step(30);

    // ---- (5) the START menu left open past the wait
    from = A.logs.length;
    before = await newest(A);
    await A.keys(KEY.START); await d.step(4); await A.keys(0); await d.step(40);
    const r5 = await press(A);
    await d.step(wait + 60);
    const told = refused(A, from), shown = noticed(A, from), kept = await newest(A), gone = !(await waiting(A));
    await A.keys(KEY.B); await d.step(4); await A.keys(0); await d.step(120);
    const later = await newest(A);
    t.check('(5) START menu open for longer than the wait: told once, nothing written, and nothing taken after the menu closes',
      told === 1 && shown === 1 && kept === before && gone && later === before,
      `answer ${r5}; refused ${told}, notice shown ${shown}; newest ${before} -> ${kept} -> ${later}; still waiting ${!gone}`);
  } finally {
    await d.close();
  }
}
