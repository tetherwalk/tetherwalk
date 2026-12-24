// SPDX-License-Identifier: GPL-3.0-or-later

// final-duel-asker-talks: the player who asks for the Final Duel stands beside a trainer and presses A right after asking. The answer
// takes a round trip, and the talk used to start in that time: the trainer's battle took the duel's place, so the two games never
// connected. Whoever asks stands still from the request to the answer, and gets the controls back when there is no duel: (1) and (2)
// the first press comes at once or 4 frames later, and the duel connects; (3) the partner's game never agreed, so it says no until the
// request gives up; (4) the partner leaves the room while the request waits.
// Worth running with COOP_NET=80/30 too: the slower the network, the longer that time.
// Invented memory setup: each player's Pokemon and where they stand.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, inOverworld, giveOwn, npcBeside } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';

export const title = 'who asks for the Final Duel stands still until the answer';
export const unlocked = true;

const T = PLACE.trainer, PAIR = PLACE.pair;
const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[57, 15]], ...PAIR?.strong };
const STEP = { LEFT: [-1, 0], RIGHT: [1, 0], UP: [0, -1], DOWN: [0, 1] };
const NO_SCRIPT = 2; // CONTEXT_SHUTDOWN
const UNMET = 700;   // frames from the battle's start without the two games connected (the game itself gives up after 300)
const GIVES_UP = 1200; // frames for ten refusals, one a second, and their round trips
const state = (e) => e.lua('return tostring(coop.client.pair.state)');
const asking = async (e) => (await e.lua('return tostring(coop.client.pb_request ~= nil)')) === 'true';
const talks = async (e) => (await e.r8(A.sGlobalScriptContextStatus)) !== NO_SCRIPT;
const locked = async (e) => (await e.r8(A.sLockFieldControls)) !== 0;
const spot = (e) => e.lua('local p = coop.client.save:position(); return p.x .. "," .. p.y');
const connected = (e) => e.r8(A.gReceivedRemoteLinkPlayers);

// A stands beside the trainer, facing them, and both players have a Pokemon that can fight
async function start(states) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  await d.connect();
  for (const e of [d.A, d.B]) await giveOwn(e, strong);
  let x = T.x, y = T.y;
  for (const [dir, n] of T.talk) { x += STEP[dir][0] * n; y += STEP[dir][1] * n; }
  await teleport(d, d.A, T.group, T.map, x, y);
  const n = await npcBeside(d.A);
  if (n) await d.A.press(KEY[n.dir], 4, 16);
  return { d, beside: !!n };
}

const ask = (d) => d.A.lua('local ok, why = coop.client:duel(1); return tostring(ok) .. " " .. tostring(why)');
// A's button, pressed again and again from frame `from` on
const tap = (d, f, from) => d.A.keys(f >= from && (f - from) % 18 < 4 ? KEY.A : 0);

async function agreed(states, from) {
  const { d, beside } = await start(states);
  const r = { beside, talked: -1, met: false };
  try {
    await d.B.lua('coop.client:duel_allow(1); return ""');
    r.asked = await ask(d);
    let battle = -1;
    for (let f = 0; f < 1500 && !(battle >= 0 && f - battle > UNMET) && !r.met; f++) {
      if (battle < 0 && (await state(d.A)) === 'battle' && (await state(d.B)) === 'battle') battle = f;
      if (r.talked < 0 && battle < 0 && await talks(d.A)) r.talked = f;
      await tap(d, f, from);
      await d.step(1);
      r.met = battle >= 0 && !!(await connected(d.A)) && !!(await connected(d.B));
    }
    r.battle = battle;
  } finally { await d.close(); }
  return r;
}

// The partner's game never agreed to a duel. `leaves`: the partner leaves the room while A waits
async function refused(states, leaves) {
  const { d, beside } = await start(states);
  const r = { beside, talked: -1, held: false, over: -1, free: false, walks: false };
  try {
    r.asked = await ask(d);
    await d.step(4);
    r.held = await locked(d.A);
    for (let f = 0; f < GIVES_UP; f++) {
      if (!(await asking(d.A))) { r.over = f; break; }
      if (r.talked < 0 && await talks(d.A)) r.talked = f;
      if (leaves && f === 90) await d.B.lua('coop.leave(); return ""');
      await tap(d, f, 0);
      await d.step(1);
    }
    await d.A.keys(0);
    await d.step(2);
    r.free = (await inOverworld(d.A)) && !(await locked(d.A)) && !(await talks(d.A)) && (await state(d.A)) === 'nil';
    // a step, not a talk: with the partner out of the room the gate keeps one-time trainers closed
    const from = await spot(d.A);
    for (const dir of ['UP', 'DOWN', 'LEFT', 'RIGHT']) if (!r.walks) { await d.A.press(KEY[dir], 20, 20); r.walks = (await spot(d.A)) !== from; }
  } finally { await d.close(); }
  return r;
}

export default async function (t, states) {
  if (PLACE.pairWhy || !T?.talk) { t.note(`not on this game yet: ${PLACE.pairWhy ?? 'no way to the trainer'}`); return; }
  for (const from of [0, 4]) {
    const r = await agreed(states, from);
    t.check(`A presses ${from} frames after asking: no talk, and the duel connects`, r.beside && r.talked < 0 && r.met, JSON.stringify(r));
  }
  for (const leaves of [false, true]) {
    const r = await refused(states, leaves);
    t.check(`${leaves ? 'the partner leaves' : 'the partner says no'}: A stood still until then`, r.beside && r.held && r.talked < 0 && r.over >= 0, JSON.stringify(r));
    t.check(`${leaves ? 'the partner leaves' : 'the partner says no'}: A is free again and walks`, r.free && r.walks, JSON.stringify(r));
  }
}
