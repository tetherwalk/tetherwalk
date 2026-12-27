// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-partner-talks: A walks into a trainer's sight while B stands beside the same trainer and presses A to talk to them just
// after B's game took A's request. The two games still have to tell each other their Pokemon (a round trip, or as long as A takes to
// choose three of them), and B's talk used to start in that time and go on under the battle's start: its own trainer battle took the
// pair battle's place, so B fought alone and A's game ended on "Communication error". Both games must connect and end the battle.
// B keeps pressing A until the games connect, as a player reading the trainer's line does.
// Worth running with COOP_NET=80/30 too: the slower the network, the longer that time.
// Invented memory setup: each player's Pokemon and where they stand.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, MON, inOverworld, giveOwn, PLAYER_PARTY, PLAYER_PARTY_COUNT, npcBeside, pos } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';

export const title = 'the partner talks to the trainer just as the pair battle with them starts';
export const unlocked = true;

const T = PLACE.trainer, PAIR = PLACE.pair;
const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[57, 15]], ...PAIR?.strong };
const BATTLE_LINK_MULTI = 0x42; // BATTLE_TYPE_LINK | BATTLE_TYPE_MULTI
const UNMET = 700; // frames from the battle's start without the two games connected (the game itself gives up after 300)
// A's keys on the menu that chooses three Pokemon: one after another, then CONFIRM
const PICK = [KEY.A, KEY.A, KEY.DOWN, KEY.A, KEY.A, KEY.DOWN, KEY.A, KEY.A, KEY.A];
const STEP = { LEFT: [-1, 0], RIGHT: [1, 0], UP: [0, -1], DOWN: [0, 1] };
const state = (e) => e.lua('return tostring(coop.client.pair.state)');
const free = async (e) => (await inOverworld(e)) && (await e.r8(A.sLockFieldControls)) === 0 && (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await state(e)) === 'nil';

// mons: A's Pokemon (4: A chooses three of them, and B waits meanwhile). from: frames from B's yes to B's first press
async function run(states, { mons = 1, from = 0, fight = false } = {}) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  const r = { beside: false, talked: -1, met: false, link: false };
  try {
    await d.connect();
    for (const e of [d.A, d.B]) await giveOwn(e, strong);
    if (mons > 1) {
      const one = await d.A.rr(PLAYER_PARTY, MON.bytes);
      for (let k = 1; k < mons; k++) for (let i = 0; i < MON.bytes; i++) await d.A.w8(PLAYER_PARTY + k * MON.bytes + i, one[i]);
      await d.A.w8(PLAYER_PARTY_COUNT, mons);
    }
    let x = T.x, y = T.y;
    for (const [dir, n] of T.talk) { x += STEP[dir][0] * n; y += STEP[dir][1] * n; }
    await teleport(d, d.B, T.group, T.map, x, y);
    const n = await npcBeside(d.B);
    r.beside = !!n;
    if (!n) return r;
    await d.B.press(KEY[n.dir], 4, 16);
    // A walks until it stands in the trainer's line, however long that takes: on a slow network B's figure is still drawn where B
    // stood before, in A's way, when A sets off
    const [dir] = T.sight[0];
    let there = false;
    let yes = -1, battle = -1, menu = -1;
    for (let f = 0; f < 3000 && !(battle >= 0 && f - battle > UNMET); f++) {
      const sa = await state(d.A), sb = await state(d.B);
      if (yes < 0 && sb !== 'nil') yes = f;
      if (battle < 0 && sa === 'battle' && sb === 'battle') battle = f;
      if (menu < 0 && sa === 'menu_in') menu = f + 90; // the screen takes keys a little after it opens
      if (yes >= 0 && battle < 0 && r.talked < 0 && (await d.B.r8(A.sGlobalScriptContextStatus)) !== 2) r.talked = f - yes;
      const at = f - menu, pick = menu >= 0 && at >= 0 && at % 26 < 4 ? PICK[Math.floor(at / 26)] : undefined;
      if (!there) { const p = await pos(d.A); there = p.x === T.arrive[0] && p.y === T.arrive[1]; }
      await d.A.keys(there ? pick ?? (sa === 'nil' && f % 18 < 4 ? KEY.A : 0) : KEY[dir]);
      await d.B.keys(yes >= 0 && f - yes >= from && (f - yes - from) % 18 < 4 ? KEY.A : 0);
      await d.step(1);
      if (battle >= 0 && (await d.A.r8(A.gReceivedRemoteLinkPlayers)) && (await d.B.r8(A.gReceivedRemoteLinkPlayers))) { r.met = true; break; }
    }
    r.yesToBattle = battle >= 0 ? battle - yes : null;
    const flags = [await d.A.r32(A.gBattleTypeFlags), await d.B.r32(A.gBattleTypeFlags)];
    r.flags = flags.map((v) => `0x${v.toString(16)}`).join(' ');
    r.link = flags.every((v) => (v & BATTLE_LINK_MULTI) === BATTLE_LINK_MULTI);
    if (fight && r.met) {
      const end = async () => (await free(d.A)) && (await free(d.B));
      for (let i = 0; i < (PAIR.rounds ?? 900) && !(await end()); i++) {
        for (const e of [d.A, d.B]) if (!(await free(e))) await e.keys(KEY.A);
        await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
      }
      r.back = await end();
      r.last = await d.B.lua('local r = coop.client.last_pair; return r and tostring(r.outcome) or "nil"');
    }
  } finally { await d.close(); }
  return r;
}

export default async function (t, states) {
  if (PLACE.pairWhy || !T?.talk) { t.note(`not on this game yet: ${PLACE.pairWhy ?? 'no way to the trainer'}`); return; }
  for (const from of [0, 1, 4, 8]) {
    const r = await run(states, { from, fight: from === 0 }), all = JSON.stringify(r);
    t.check(`(control) B stands beside the trainer (first press ${from} frames after B's yes)`, r.beside, all);
    t.check('... no script of B starts before the battle, and both games connect', r.talked < 0 && r.met && r.link, all);
    if (from === 0) t.check('... the battle is won and both are back in the world', r.back === true && r.last === '1', all);
  }
  const slow = await run(states, { mons: 4, from: 30 }), all = JSON.stringify(slow);
  t.check('A chooses three of four Pokemon while B keeps pressing A: both games connect', slow.beside && slow.talked < 0 && slow.met && slow.link, all);
}
