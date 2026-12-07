// SPDX-License-Identifier: GPL-3.0-or-later

// shared-hm-tm-key-items (.1): HM, gym leader TM and key item for both. A receives from the game (1) HM01 Cut from the Cutter in Rustboro
// City, (2) TM39 Rock Tomb from Roxanne and (3) the Old Rod (key item) from the fisherman in Dewford Town; B, who is
// next to them, receives the same in their bag, only once, and A does not get it twice. Roxanne's TM is not a story moment: B
// gets it over the network (CMD_GIFT, a native function of their game). The Cutter and the fisherman are story NPCs, one scene
// in both games or none: B is busy (its controls held) when A talks, so A's talk waits; once B is
// free the scene starts in both and each game's own script gives its own (no delivery).
// Invented memory setup (it does not exist in the game): both appear at each place with the test notice from Littleroot
// Town (one session per place) and, for the TM, Roxanne already defeated in both (the script gives the TM without a battle).
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, warpVia, setFlag, giveItem, bagCount, runScript, faceNpc } from '../lib/game.mjs';
import { PLACE, K } from '../lib/addr.mjs';

export const title = 'HM, gym leader TM and key item for both (once, no echo)';
export const unlocked = true;

// the three places and givers per ROM (PLACE.gifts): Emerald's Cutter, Roxanne and Dewford's fisherman
// The gifts other scenarios reuse: the first story NPC's (a shared scene with its received flag `got`: Emerald's
// Cutter, FireRed's SS Anne captain, a game's fisherman) and the first one sent as a delivery after a talk (a leader's TM with
// its trainer flag, or a gift for an item carried: Roxanne, Brock, a game's Key Stone man); undefined where the game has none
export const SCENE_GIFT = PLACE.gifts?.find((g) => g.scene);
export const SENT_GIFT = PLACE.gifts?.find((g) => !g.scene && !g.defeat);
// the invented setup a delivered gift needs, in both games before joining: its leader's trainer flag, the item its giver asks for
export const giftSetup = (g) => async (x) => { for (const e of [x.A, x.B]) { if (g.flag) await setFlag(e, g.flag); if (g.has) await giveItem(e, g.has.item); } };

// A new session with both on the map (group, map): A at `a` and B at `b`. Returns the connected Duo.
export async function bothAt(states, group, map, a, b, before) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  // Setup runs before joining: the join merge uses each game's snapshot, and with network delay an older snapshot arriving
  // late would put a toggle flag (object hide flags) back to the host's value.
  try {
    if (before) await before(d);
    await d.connect();
    await warpVia(d.A, group, map, a[0], a[1], { adv: (n) => d.step(n) });
    await warpVia(d.B, group, map, b[0], b[1], { adv: (n) => d.step(n) });
    await d.step(60);
  } catch (x) { await d.close(); throw x; } // no emulator left behind
  return d;
}
// The Cutter, the fisherman and the Beldum Ball are story moments: with B busy (its controls held, as in a menu) A's talk is
// stopped and waits for B. releaseB presses A in A's game until its talk is stopped (the fisherman wanders: he is not always in
// front), says whether A waited (stopped, nothing started), then frees B.
export const holdB = (d) => d.B.w8(A.sLockFieldControls, 1);
export async function releaseB(d, fromA) {
  let asked = -1;
  for (let i = 0; i < 60 && asked < 0; i++) {
    await tap(d, d.A, 'A');
    asked = await d.until(async () => d.A.hasLog(/story lock-step: 0x[0-9A-F]+ stopped/, fromA), { max: 20 });
  }
  await d.step(60);
  const waited = asked >= 0 && !d.A.hasLog(/starts in both games/, fromA) && (await d.A.r8(A.sGlobalScriptContextStatus)) === 2;
  await d.B.w8(A.sLockFieldControls, 0);
  return waited;
}
const tap = async (d, e, key) => { await e.keys(KEY[key]); await d.step(4); await e.keys(0); await d.step(16); };

// A talks to whoever is in front (`face`) until the script ends; B receives `item`. `go`: instead of a talk, A's game runs the
// script at that address as an in-memory scene (a leader's own trainerbattle continue script: the battle just won)
async function giveBoth(t, d, item, what, face, scene, go, plain) {
  // a story NPC wanders: wait until it stands next to A, then turn toward it (the others stand still)
  const npc = scene ? await faceNpc(d, d.A) : null;
  const at = `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}${npc ? `, NPC ${npc.dir}` : ''}`;
  const n0 = [await bagCount(d.A, item), await bagCount(d.B, item)];
  const fromA = d.A.logs.length, fromB = d.B.logs.length;
  if (scene) await holdB(d);
  if (go) await d.A.lua(`local mb = require("lib.mailbox"); coop.client.box:send({ cmd = mb.CMD.SCENE, go = ${go} })`);
  else if (!scene) await tap(d, d.A, face);
  if (scene) t.check(`${what}: B is busy, so A's talk waits (nothing starts in either game)`, await releaseB(d, fromA),
    `${at}; A: ${d.A.logs.slice(fromA).filter((l) => !l.startsWith('@@')).slice(-6).join(' / ')}`);
  const presses = await runScript(d, d.A, { also: scene ? d.B : null, wait: scene ? () => d.A.hasLog(/starts in both games/, fromA) : null }); // a shared scene's menu waits for both answers
  const got = await d.until(async () => (await bagCount(d.B, item)) === 1, { max: 600 });
  await d.step(120); // in case there is an echo back to A
  const n1 = [await bagCount(d.A, item), await bagCount(d.B, item)];
  t.check(`${what}: A receives it from the game and B too, in their bag`, n0[0] === 0 && n0[1] === 0 && n1[0] === 1 && n1[1] === 1 && got >= 0,
    `${at}; before A ${n0[0]} B ${n0[1]}, after A ${n1[0]} B ${n1[1]} (script ${presses} presses, B at ${got} frames)`);
  const sent = d.A.logs.slice(fromA).filter((l) => /delivery/.test(l)), recv = d.B.logs.slice(fromB).filter((l) => /delivery/.test(l));
  if (scene) {
    t.check(`${what}: one scene in both games, each game's own script gives it (no delivery)`, sent.length === 0 && recv.length === 0
      // plain: an ordinary item (a game's Plain Gift Item) is each player's own, so no "gives its own" line names it (lua/lib/gifts.lua share)
      && d.A.hasLog(/starts in both games/, fromA) && (plain || d.A.logs.slice(fromA).some((l) => l.includes(`gives its own (type 1, ${item})`))),
      `A: ${sent.join(' / ') || 'no delivery'} | B: ${recv.join(' / ') || 'no delivery'}`);
    return;
  }
  t.check(`${what}: a single delivery (A sends it, B applies it with their native function, nothing comes back to A)`,
    sent.length === 1 && sent[0].includes(`delivery for both: type 1, ${item}`) && recv.length === 1 && recv[0].includes(`type 1, ${item} -> 0`),
    `A: ${sent.join(' / ') || 'nothing'} | B: ${recv.join(' / ') || 'nothing'}`);
}

export default async function (t, states) {
  // a gift this game has no place for (PLACE.giftsWhy: [what, why])
  for (const [what, why] of PLACE.giftsWhy ?? []) t.note(`${what}: not on this game: ${why}`);
  for (const [i, g0] of PLACE.gifts.entries()) {
    // g.defeat / g.trainer: names of symbols.lua constants (the leader's continue script and its trainer, whose flag is set)
    const g = g0.defeat ? { ...g0, go: K[g0.defeat], flag: K.TRAINER_FLAGS_START + K[g0.trainer] } : g0;
    if (g0.defeat && !(Number.isInteger(g.go) && Number.isInteger(g.flag))) { t.check(`(${i + 1}) ${g.what}: ${g0.defeat} and ${g0.trainer} are in symbols.lua`, false, 'run node a private generator'); continue; }
    // g.has: the item the giver asks the player to carry (given to both before joining)
    const before = g.flag || g.has ? giftSetup(g) : null;
    const d = await bothAt(states, g.group, g.map, g.a, g.b, before);
    if (g.flag) t.note(`invented setup: ${g.who} already defeated (the trainer flag set in both), without the TM yet${g.go ? '; A\'s game runs the leader\'s own defeat script as the battle\'s end would' : ''}`);
    if (g.has) t.note(`invented setup: both carry the ${g.has.name} the giver asks for`);
    try { await giveBoth(t, d, g.item, `(${i + 1}) ${g.what}`, g.face, !!g.scene, g.go, !!g.plain); } finally { await d.close(); }
  }
}
