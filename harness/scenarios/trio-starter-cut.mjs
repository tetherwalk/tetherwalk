// SPDX-License-Identifier: GPL-3.0-or-later

// trio-starter-cut: the starter choice of a room of three, and the second player's connection is cut while its balls are on the
// screen (Emerald, Birch's bag; the scene and the picks are trio-scenes-starter's).
// A, the host, has taken Torchic. B's connection dies before it chooses, and B presses A and YES on Torchic, the ball A has. A cut
// lasts a few seconds and the choice is one per ball, so B is refused it as before the cut; it takes Mudkip once it is back, and C
// takes the ball left over. If B could take A's ball, no ball would be "the one the other two left" and C's YES would wait for ever:
// the choice has no way out.
// FireRed, Oak's lab: the same cut with B standing at A's ball (Charmander), before it talks to it: the ball's yes/no opens for nobody
// whose partners are away, or B's YES on it is refused; B then takes Bulbasaur and C the ball left over.
import { KEY } from '../lib/emu.mjs';
import { A, flag, setVar, varGet, partyMon, warpVia } from '../lib/game.mjs';
import { PLACE, SPECIES, K } from '../lib/addr.mjs';
import { start, card, claims, choosing, playBag } from './trio-scenes-starter.mjs';

export const title = 'trio: the second player\'s connection cut in the starter choice: nobody takes a ball twice, and the third player is not left waiting';

export function skip() {
  if (!PLACE.lab && (PLACE.starterScreen || PLACE.startersWhy || PLACE.opening)) return 'the choice at Birch\'s bag (Emerald) or in Oak\'s lab (FireRed)';
  return undefined;
}

const lua = (e, x) => e.lua(`return tostring(${x})`);

async function lab(t, states) {
  const { LAB, clearFlag, toBall, openBall, yesno, confirming } = await import('./frlg-starters-pick.mjs');
  const labVar = (e) => varGet(e, LAB.scene);
  const free = async (e) => (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;
  const party = (e) => e.r8(A.gPlayerPartyCount);
  const d = await start(states.littleroot);
  const all = (keys) => Promise.all(d.all.map((e, i) => e.keys(keys[i])));
  // A in every game (B on the nickname's yes/no), until done(e) holds in the ones of `who` and they are free
  const play = async (who, done, max) => {
    for (let n = 0; n < max; n++) {
      const ok = await Promise.all(d.all.map(async (e) => !who.includes(e) || ((await free(e)) && (await done(e)))));
      if (ok.every(Boolean)) return n;
      await all(await Promise.all(d.all.map(async (e, i) => (ok[i] ? 0 : (await yesno(e)) && (await confirming(e)) === 'nil' ? KEY.B : KEY.A))));
      await d.step(4); await all([0, 0, 0]); await d.step(14);
    }
    return -1;
  };
  try {
    const { A: P, B, C } = d;
    const fourth = await card(t, d, 1, 'setup');
    for (const e of d.all) { await setVar(e, LAB.scene, 1); await clearFlag(e, LAB.oak); }
    for (const e of [B, C, P]) await warpVia(e, LAB.group, LAB.map, LAB.entry[0], LAB.entry[1], { adv: (n) => d.step(n) });
    const scene = await play(d.all, async (e) => (await labVar(e)) === 2, 200);
    await toBall(d, P, 2); await toBall(d, B, 2, 'above');
    await openBall(d, P, 2);
    await P.press(KEY.A, 4, 10);
    const knows = (e, s) => lua(e, `coop.client.peers[${s}].sc and coop.client.peers[${s}].sc.p`);
    for (let i = 0; i < 80 && (await knows(B, 0)) === 'nil'; i++) { await P.keys((await yesno(P)) ? KEY.B : KEY.A); await d.step(4); await P.keys(0); await d.step(20); }
    t.check('the three are at the balls and A, the host, takes Charmander (precondition)', scene >= 0 && (await knows(B, 0)) === '2', `${scene} presses; ${await claims(P)}`);

    d.net.cut(B);
    const lost = await d.until(async () => (await lua(B, 'coop.client:_partner_ok()')) === 'false', { max: 120 });
    await B.press(KEY.A, 4, 4); await d.step(60);
    const asked = await confirming(B), still = await lua(B, 'coop.client:_partner_ok()');
    if (asked !== 'nil') { await B.press(KEY.A, 4, 4); await d.step(60); }
    const twice = await party(B);
    t.check('B\'s connection is cut: Charmander, the ball A has, is not given to it', lost >= 0 && still === 'false' && twice === 0,
      `cut seen in ${lost} frames, still away ${still}; yes/no ${asked}; B's party ${twice}; ${await claims(B)}`);
    const back = await d.until(async () => (await lua(B, 'coop.client:_partner_ok()')) === 'true', { max: 1200 });
    if (twice === 0) {
      for (let i = 0; i < 20 && !(await free(B)); i++) { await B.press(KEY.B, 4, 4); await d.step(14); }
      await toBall(d, B, 0, 'above');
      await openBall(d, B, 0);
      await B.press(KEY.A, 4, 10);
    }
    for (let i = 0; i < 80 && (await knows(C, 1)) === 'nil'; i++) { await B.keys((await yesno(B)) ? KEY.B : KEY.A); await d.step(4); await B.keys(0); await d.step(20); }
    t.check('B is back and has its ball', back >= 0 && (await party(B)) === 1, `${back} frames; ${await claims(B)}`);
    await toBall(d, C, 1);
    let ask = '';
    try { await openBall(d, C, 1); } catch (e) { ask = String(e.message); }
    await C.press(KEY.A, 4, 10);
    const used = await play(d.all, async (e) => (await labVar(e)) === LAB.picked, 220);
    t.check('C, the third player, can take a ball, and the three get control back with the choice closed', used >= 0,
      `${used} presses; ${ask} ${(await Promise.all(d.all.map(claims))).join(' | ')}`);
    const mons = await Promise.all(d.all.map(async (e) => (await partyMon(e, 0)).species));
    t.check(`they have Charmander, Bulbasaur and the fourth (species ${fourth})`, mons.join() === [LAB.species[2], LAB.species[0], fourth].join(), `species ${mons}`);
    if (K.VAR_COOP_RIVAL !== undefined) {
      const lines = await Promise.all(d.all.map((e) => varGet(e, K.VAR_COOP_RIVAL - 0x4000)));
      t.check('the rival\'s line is the same in the three games, the ball nobody took', lines.every((l) => l === 3), `lines ${lines}`);
    }
  } finally { await d.close(); }
}

export default async function (t, states) {
  if (PLACE.lab) return lab(t, states);
  await known(t, states);
  await blind(t, states);
}

// The three at Birch's bag with the choice open: { d, fourth, take, open }
async function atTheBag(t, states) {
  const { FLAG, VAR, clearFlag } = await import('./starters-in-parallel.mjs');
  const d = await start(states.littleroot);
  const { A, B, C } = d; // the three games (the addresses of the same name are not used here)
  const fourth = await card(t, d, 2, 'setup');
  for (const e of d.all) {
    for (const f of [FLAG.BAG, FLAG.BIRCH_BATTLE, FLAG.ZIGZAGOON]) await clearFlag(e, f);
    await setVar(e, VAR.ROUTE101, 2);
  }
  await warpVia(B, 0, 16, 8, 14, { adv: (n) => d.step(n) });
  await warpVia(C, 0, 16, 6, 14, { adv: (n) => d.step(n) });
  await warpVia(A, 0, 16, 7, 15, { adv: (n) => d.step(n) });
  await d.step(60);
  await A.press(KEY.UP, 2, 10); await d.step(10);
  await A.press(KEY.A, 4, 4);
  const open = await d.until(async () => { for (const e of d.all) if ((await choosing(e)) < 0) return false; return true; }, { max: 900 });
  await d.step(30);
  // A on the ball under the cursor, then YES: true when the choice is over in that game
  const take = async (e) => { await e.press(KEY.A, 4, 4); await d.step(60); await e.press(KEY.A, 4, 4); await d.step(60); return (await choosing(e)) < 0 && !(await confirming(e)); };
  // the "Do you choose this one?" is still open: B closes it
  const confirming = async (e) => { await e.press(KEY.B, 4, 4); await d.step(40); return (await choosing(e)) >= 0; };
  return { d, fourth, take, open };
}

// A cut before anybody has a ball: A and B both take Torchic, neither knowing. Theirs to keep; the third player still has a ball.
async function blind(t, states) {
  const { FLAG, VAR } = await import('./starters-in-parallel.mjs');
  const { d, fourth, take } = await atTheBag(t, states);
  try {
    const { A, B, C } = d;
    d.net.cut(B);
    await d.until(async () => (await lua(B, 'coop.client:_partner_ok()')) === 'false', { max: 120 });
    const [b, a] = [await take(B), await take(A)];
    const back = await d.until(async () => (await lua(B, 'coop.client:_partner_ok()')) === 'true' && (await lua(C, 'coop.client:_trio_leftover()')) !== 'nil', { max: 1500 });
    t.check('blind: with the connection down A and B both take Torchic, and the third player is told which ball is left', a && b && back >= 0,
      `A ${a} B ${b}; ${back} frames; ${(await Promise.all(d.all.map(claims))).join(' | ')}`);
    await d.step(60);
    await C.press(KEY.LEFT, 4, 20); await d.step(10);
    let c = await take(C);
    for (let i = 0; i < 2 && !c; i++) { await C.press(KEY.RIGHT, 4, 20); await d.step(10); c = await take(C); }
    t.check('blind: C, the third player, can take a ball: nobody is left in the choice', c, (await Promise.all(d.all.map(claims))).join(' | '));
    if (!c) return;
    const used = await playBag(d, 2400);
    const mons = await Promise.all(d.all.map(async (e) => (await partyMon(e, 0)).species));
    t.check(`blind: the three play the scene to its end with Torchic, Torchic and the fourth (species ${fourth})`,
      used >= 0 && mons.join() === [SPECIES.TORCHIC, SPECIES.TORCHIC, fourth].join(), `${used} presses; species ${mons}`);
    const settled = await d.until(async () => { for (const e of d.all) if ((await flag(e, FLAG.SETTLED)) !== 1) return false; return true; }, { max: 1200 });
    const vs = await Promise.all(d.all.map((e) => varGet(e, VAR.STARTER)));
    t.check('blind: the rival has the same ball in the three games', settled >= 0 && vs.every((v) => v === vs[0]), `settled ${settled}; VAR_STARTER_MON ${vs}`);
  } finally { await d.close(); }
}

async function known(t, states) {
  const { FLAG, VAR } = await import('./starters-in-parallel.mjs');
  const { d, fourth, take, open } = await atTheBag(t, states);
  try {
    const { A, B, C } = d;
    const a = await take(A);
    t.check('the choice opens in the three games and A, the host, takes Torchic (precondition)', open >= 0 && a, `${open} frames; A ${await claims(A)}`);

    d.net.cut(B);
    const lost = await d.until(async () => (await lua(B, 'coop.client:_partner_ok()')) === 'false', { max: 120 });
    const twice = await take(B);
    const still = await lua(B, 'coop.client:_partner_ok()');
    t.check('B\'s connection is cut: Torchic, the ball A has, is still refused to it', lost >= 0 && still === 'false' && !twice,
      `cut seen in ${lost} frames, still away ${still}; B's choice over ${twice}; B: ${await claims(B)}`);

    const back = await d.until(async () => (await lua(B, 'coop.client:_partner_ok()')) === 'true', { max: 1200 });
    await d.step(60);
    let b = twice;
    if (!b) { await B.press(KEY.RIGHT, 4, 20); await d.step(10); b = await take(B); }
    t.check('B is back and has its ball', back >= 0 && b, `${back} frames; ${(await Promise.all(d.all.map(claims))).join(' | ')}`);

    // C tries the three balls from left to right: only the one left over can be its
    await d.step(60);
    await C.press(KEY.LEFT, 4, 20); await d.step(10);
    let c = await take(C);
    for (let i = 0; i < 2 && !c; i++) { await C.press(KEY.RIGHT, 4, 20); await d.step(10); c = await take(C); }
    t.check('C, the third player, can take a ball: nobody is left in the choice', c, (await Promise.all(d.all.map(claims))).join(' | '));
    if (!c) return;

    const used = await playBag(d, 2400);
    const mons = await Promise.all(d.all.map(async (e) => (await partyMon(e, 0)).species));
    t.check(`the three play the scene to its end with Torchic, Mudkip and the fourth (species ${fourth})`,
      used >= 0 && mons.join() === [SPECIES.TORCHIC, SPECIES.MUDKIP, fourth].join(), `${used} presses; species ${mons}`);
    const settled = await d.until(async () => { for (const e of d.all) if ((await flag(e, FLAG.SETTLED)) !== 1) return false; return true; }, { max: 1200 });
    const vs = await Promise.all(d.all.map((e) => varGet(e, VAR.STARTER)));
    t.check('the rival has the same ball in the three games, the one nobody took', settled >= 0 && vs.every((v) => v === 2), `settled ${settled}; VAR_STARTER_MON ${vs}`);
  } finally { await d.close(); }
}
export const unlocked = true;
