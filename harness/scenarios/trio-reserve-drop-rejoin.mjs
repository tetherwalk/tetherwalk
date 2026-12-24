// SPDX-License-Identifier: GPL-3.0-or-later

// trio-reserve-drop-rejoin: the reserve's connection drops while a choice waits for it, the fighters "Go on without them" and
// finish the battle, then the reserve rejoins. The word that closed its choice never reached it, so it must not keep that choice:
// nobody's controls are held and all three walk. Setup and helpers: trio-reserve-replaces-fighter, case (3).
export const unlocked = true;
import { KEY } from '../lib/emu.mjs';
import { A as SYM, pos, posStr, flag, inOverworld } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { lua, pairState, box, hold, present, gone, request, TANK, STRONG, WEAK, start, toBattle, fight, settle, reservePlayer } from './trio-reserve-replaces-fighter.mjs';

export const title = 'The reserve drops while it chooses, the others go on without it; after its rejoin nobody is held and all three walk';

export default async function (t, states) {
  const d = await start(states, { a: WEAK, b: TANK, c: STRONG });
  try {
    const { A, B, C } = d;
    if ((await toBattle(t, d, 1)) < 0) return;
    const pl = reservePlayer(C);
    let dropped = false;
    const back = await fight(d, [A, B], async () => {
      if (dropped) return;
      const r = await request(C);
      if (!r || r.kind !== 'action') { if (r) await pl.serve(); return; }
      dropped = true;
      await C.lua('coop.client._may_reconnect = function() return false end; return "ok"');
      d.net.cut(C);
      const away = await d.until(async () => (await hold(A)) === 2 && (await hold(B)) === 2, { max: 600 });
      t.check('the reserve drops mid-choice: the fighters see the battle waiting for seat 2', away >= 0, `${away} frames; hold ${await hold(A)}/${await hold(B)}`);
      const went = await lua(B, 'coop.client:reserve_go_on(2)');
      const over = await d.until(async () => await gone(A), { max: 600 });
      t.check('the other fighter\'s "Go on without them" hands its Pokemon to the beaten fighter', went === 'true' && over >= 0, `go on ${went}; ${over} frames`);
    });
    t.check('the two go on and win the battle', dropped && back && (await flag(A, T.flag)) === 1, `dropped ${dropped}, back ${back}; flag ${await flag(A, T.flag)}`);
    await settle(d, [A, B]);
    await C.lua('coop.client._may_reconnect = nil; return "ok"');
    const again = await d.until(async () => (await present(A, 2)) === 'true' && (await present(B, 2)) === 'true'
      && (await present(C, 0)) === 'true' && (await present(C, 1)) === 'true', { max: 2400 });
    t.check('the reserve rejoins: the three are in the room', again >= 0, `${again} frames`);
    await d.step(600);
    const asked = await request(C);
    t.check('the reserve keeps no choice and its controls are free', asked === null && (await lua(C, 'coop.client.rc_req == nil')) === 'true'
      && (await C.r8(SYM.sLockFieldControls)) === 0, `request ${asked?.kind ?? 'none'}; lock ${await C.r8(SYM.sLockFieldControls)}`);
    // FireRed's trainer still has a line to say after the fight: press the fighters through it (B answers no question with yes)
    for (let i = 0; i < 100; i++) {
      const held = [];
      for (const e of [A, B]) if ((await e.r8(SYM.sLockFieldControls)) !== 0) held.push(e);
      if (!held.length) break;
      for (const e of held) await e.press(KEY.B, 4, 14);
    }
    // all three walk a tile (whichever side is free of the others' sprites)
    for (const e of d.all) {
      const from = await pos(e);
      let to = from;
      for (const dir of ['DOWN', 'UP', 'LEFT', 'RIGHT']) {
        to = await d.walk(e, dir, 1);
        if (to.x !== from.x || to.y !== from.y) break;
        for (let i = 0; i < 3 && (await e.r8(SYM.sGlobalScriptContextStatus)) !== 2; i++) await e.press(KEY.B, 4, 4);
      }
      t.check(`${e.name} walks`, (await inOverworld(e)) && (to.x !== from.x || to.y !== from.y),
        `${posStr(from)} -> ${posStr(to)}; lock ${await e.r8(SYM.sLockFieldControls)}; pair ${await pairState(e)}; RC_B ${await box(e, 'RC_B')}`);
    }
  } finally { await d.close(); }
}
const T = PLACE.trainer;
