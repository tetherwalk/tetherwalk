// SPDX-License-Identifier: GPL-3.0-or-later

// trio-final-duel: three champions in their home town, and two of them play the Final Duel by talking to each other: the host and the third (A, C), then
// the two guests (B, C), one inviting and the other accepting. The one left out walks about meanwhile.
// (1) a duel between B and C, invited by C; (2) one between A and C, invited by A. Pass (each) = the duel runs between those two and no other,
// both see the same winner, nothing of their parties, money or bag changes; the one left out never leaves the field, walks during the duel and keeps
// its party; the three are together and free afterwards.
// (3) the network of C dies at the first turn of a duel between B and C and comes back later: neither is left in the duel, nothing of theirs changes,
// and the three play on. (4) the network of the one who does NOT duel dies at the first turn: the duel goes on to its end.
// Invented memory setup (it does not exist in the game): the champion flag and the parties. Single sections: COOP_TFD=1,2,3,4
import { KEY } from '../lib/emu.mjs';
import { A as SYM, setFlag, givePokemon, inOverworld, pos, posStr, goTo } from '../lib/game.mjs';
import { PLACE, sym } from '../lib/addr.mjs';
import { start } from './trio-scenes-starter.mjs';
import { lua } from './joint-save.mjs';
import { teleport } from '../lib/story-case.mjs';
import { synced } from './trio-reserve-trainer-battle.mjs';
import { talk, drive, last, step, UI } from './pair-trade.mjs';
import { FLAG_SYS_GAME_CLEAR, STRONG, WEAK, snap, duelRuns, noHint } from './final-duel-link-battle.mjs';

export const title = 'trio: the Final Duel between two of three champions, with the third walking about and with a drop in the middle';
export const unlocked = true;

const DUEL = 3; // "Final Duel", the fourth entry of the menu
const busy = async (e) => (await lua(e, 'coop.client.pair:busy()')) === 'true';
const free = async (e) => (await inOverworld(e)) && (await e.r8(SYM.sLockFieldControls)) === 0 && !(await busy(e)) && !(await step(e));

// A rematch asks both for the format: a double, as the first (a single would need more than A to send out the next Pokémon).
// `x` invites `y`, who stands on its right. `low`: the one of the two with the lower seat, who runs the battle
// `cut`: whose network dies at the first turn, for 1500 frames
async function duel(t, d, label, x, y, low, out, tiles, cut = null) {
  const high = low === x ? y : x, three = d.all;
  // the three end a duel on the same tile, in front of a sign on FireRed: a late A of the last one may have opened it (B closes it).
  // FireRed and LeafGreen also have Pallet Town's sign lady: whoever walks past her the first time starts her scene, which all
  // three play (B advances it), so the same presses go between the rounds of walking
  const close = async () => {
    for (let i = 0; i < 8; i++) {
      for (const e of three) await e.keys(KEY.B);
      await d.step(4);
      for (const e of three) await e.keys(0);
      await d.step(30);
    }
  };
  // each to its tile, the one left out first; whoever finds another on its way gets there on a later round
  const placed = async () => (await Promise.all(tiles.map(async ([e, [px, py]]) => { const p = await pos(e); return p.x === px && p.y === py; }))).every(Boolean);
  for (let r = 0; r < 10 && !(r >= 2 && await placed()); r++) {
    await close();
    for (const [e, [px, py]] of tiles) {
      const p = await pos(e);
      if (p.x === px && p.y === py) continue;
      // below Pallet's sign the walk up bumps into it for ever (the one left out wanders there): that one is put back on the tile
      if (p.y > py + 4) await teleport(d, e, p.group, p.map, px, py); else await goTo(e, px, py, { maxSteps: 12 });
      await d.step(40);
    }
  }
  await d.until(async () => (await synced(d.all)) && (await Promise.all(three.map(free))).every(Boolean), { max: 900 });
  const v = { ...d, A: low, B: high, all: [low, high], step: (n) => d.step(n), until: (f, o) => d.until(f, o) };
  const before = { A: await snap(low), B: await snap(high) }, third = await snap(out);
  const battling = async () => !(await inOverworld(x)) || !(await inOverworld(y)) || (await busy(x)) || (await busy(y));
  const ok = await talk(d, x, 'RIGHT');
  await drive({ ...v, A: x, B: y }, new Map([[x, { menu: [DUEL, 1] }], [y, { ask: [true], menu: [1] }]]), { stop: battling });
  const began = await d.until(async () => (await busy(x)) && (await busy(y)), { max: 900 });
  t.check(`${label}: ${x.name} invites ${y.name} and the duel is between those two`, ok && began >= 0 && !(await busy(out)),
    `talk ${ok}; at ${(await Promise.all(three.map(pos))).map((q) => `${q.x},${q.y}`).join(" ")}; busy A/B/C ${await Promise.all(three.map(busy))}; ${x.name} ${await last(x)}; ${y.name} ${await last(y)}; ${out.name} ${await last(out)}`);
  if (began < 0) return;
  let walked = 0, left = false, was = await pos(out), k = 0;
  const plain = d.step.bind(d);
  // the one left out walks about while the others battle
  v.step = async (n) => {
    if (!(await inOverworld(out))) left = true;
    const p = await pos(out);
    if (p.x !== was.x || p.y !== was.y) walked += 1;
    was = p;
    if (walked < 40) await out.keys([KEY.DOWN, KEY.LEFT, KEY.RIGHT][Math.floor(k++ / 4) % 3]); // never up: FireRed's signs open when walked into. Under 128 steps: friendship moves by itself after those
    await plain(n);
    await out.keys(0);
  };
  if (!cut) await duelRuns(t, v, { format: 2, a: 1, b: 2, label }, before);
  else {
    if (await inOverworld(low)) await low.w32(sym('gBattleMainFunc'), 0); // what the last battle left there (this one has not reached its own yet)
    const turn = await d.until(async () => !(await inOverworld(low)) && ((await low.r32(sym('gBattleMainFunc'))) & ~1) === sym('HandleTurnActionSelectionState'), { max: 9000 });
    d.net.down(cut);
    if (cut === out) { // the first turn itself was already looked at in (1)
      let said = false;
      let over = -1; // tapped through, as duelRuns does
      for (let i = 0; i < 900 && over < 0; i++) {
        said ||= (await lua(out, 'coop.client.trade.s and coop.client.trade.s.kind')) === 'pause';
        const home = [await inOverworld(low), await inOverworld(high)];
        await low.keys(home[0] ? 0 : KEY.A); await high.keys(home[1] ? 0 : KEY.A);
        await d.step(4);
        await low.keys(0); await high.keys(0);
        await d.step(14);
        if (home[0] && home[1] && !(await busy(low)) && !(await busy(high))) over = i;
      }
      d.net.up(cut);
      const r = await Promise.all([low, high].map((e) => e.lua('local r = coop.client.last_pair; return r and string.format("%s %d %s", tostring(r.duel), r.outcome, tostring(r.aborted)) or "nil"')));
      t.check(`${label}: the network of ${out.name}, who does not duel, dies at the first turn: ${out.name} sees the pause and the duel goes on to its end`,
        turn >= 0 && over > 10 && said, `turn ${turn}, over ${over}, pause ${said}, results ${r}; main ${await Promise.all([low, high].map(async (e) => ((await e.r32(sym('gBattleMainFunc'))) & ~1).toString(16)))}; ${[low, high].map((e) => `${e.name}: ${e.logs.filter((l) => !l.startsWith('@@')).slice(-3).join(' / ')}`).join('; ')}`);
      for (const [e, w] of [[low, before.A], [high, before.B]]) t.check(`${label}: nothing changes in ${e.name}'s party`, (await snap(e)).party === w.party);
    } else {
      for (let i = 0; i < 150; i++) await v.step(10);
      const back = await d.until(async () => (await inOverworld(low)) && (await inOverworld(high)) && !(await busy(low)) && !(await busy(high)), { max: 3000 });
      d.net.up(cut);
      t.check(`${label}: ${cut.name}'s network dies at the first turn and neither is left in the duel`, turn >= 0 && back >= 0, `turn ${turn}, back ${back}`);
      for (const [e, w] of [[low, before.A], [high, before.B]]) {
        const now = await snap(e);
        t.check(`${label}: nothing changes in ${e.name} (party, money, bag)`, ['party', 'n', 'money', 'bag'].every((q) => now[q] === w[q]),
          ['party', 'n', 'money', 'bag'].filter((q) => now[q] !== w[q]).join(' ') || 'same');
      }
    }
  }
  const kept = (await snap(out)).party;
  t.check(`${label}: ${out.name} never leaves the field, walks meanwhile and keeps its party`, !left && (walked > 3 || cut === out) && kept === third.party, `left ${left}, party ${kept === third.party ? 'same' : 'differs'}, steps ${walked}, ${posStr(await pos(out))}`);
  const calm = await d.until(async () => (await synced(d.all)) && (await Promise.all(three.map(free))).every(Boolean), { max: 3600 });
  t.check(`${label}: the three are together and free afterwards`, calm >= 0, `${calm} frames; free ${await Promise.all(three.map(free))}`);
}

export default async function (t, states) {
  const H = PLACE.home;
  if (!H || !PLACE.duel) { t.note('no Final Duel place on this game'); return; }
  const d = await start(states.littleroot);
  try {
    const { A, B, C } = d, want = (w) => !process.env.COOP_TFD || process.env.COOP_TFD.split(',').includes(w);
    // the third starter's card comes first (trio-scenes-starter looks at it): answered, so that C is free
    if ((await d.until(async () => (await step(C))?.ui === UI.MENU, { max: 1800 })) >= 0) await drive({ A: C, B: C, all: d.all, step: (n) => d.step(n), until: (f, o) => d.until(f, o) }, new Map([[C, { menu: 0 }]]));
    for (const [e, S, [s0, s1]] of [[A, STRONG, PLACE.duel.strongA], [B, STRONG, PLACE.duel.strongA], [C, WEAK, PLACE.duel.weakB]]) {
      await noHint(e);
      await setFlag(e, FLAG_SYS_GAME_CLEAR);
      await givePokemon(e, { ...S, species: s0, slot: 0 }); await givePokemon(e, { ...S, species: s1, slot: 1 });
    }
    const p = await pos(A), at = (dx, dy) => [p.x + dx, p.y + 1 + dy]; // a row below the door
    if (want('1')) await duel(t, d, '(1) B and C', B, C, B, A, [[A, at(-1, 0)], [C, at(1, 0)], [B, at(0, 0)]]);
    if (want('2')) await duel(t, d, '(2) A and C', A, C, A, B, [[B, at(0, 1)], [C, at(1, 0)], [A, at(0, 0)]]);
    if (want('3')) await duel(t, d, '(3) B and C, C drops', B, C, B, A, [[A, at(-1, 0)], [C, at(1, 0)], [B, at(0, 0)]], C);
    if (want('4')) await duel(t, d, '(4) B and C, A drops', B, C, B, A, [[A, at(-1, 0)], [C, at(1, 0)], [B, at(0, 0)]], A);
  } finally { await d.close(); }
}
