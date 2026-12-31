// SPDX-License-Identifier: GPL-3.0-or-later

// league-whiteout-cut: one player's whole team faints in the League while the line is down. The game puts the League back to its start for
// them alone; at the reconnection the partner, still behind the shut rooms, must get that reset and be brought out, and the League starts
// over with both. Once for each player losing: A with B on in the third room, B with A waiting on the way to it (Emerald's corridor).
// "left behind": the story of both past the first room, one inside it and the other further in, as a game started again after the loss
// comes back: with no way on from there, that player is taken to the partner.
// Invented memory setup: both warped into place in a new game with a Pokémon each and two members beaten, the League's heal place written as the last one
// used, and the lost battle not played: the loser's HP is written to 0 in the field, the state such a battle leaves.
// COOP_LEAGUE_CUT=A (or B, left): only those.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, flag, giveOwn, pos, posStr, setFlag, setVar, varGet } from '../lib/game.mjs';
import { PLACE, REC } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';
import { look } from '../lib/bot.mjs';
import { faintAll, team, healed } from './all-fainted-no-battle.mjs';
import { strong } from './pair-battle-switches.mjs';

export const title = 'a whiteout in the League with the line down: it starts over with both after the reconnection';
export const unlocked = true;

// per game: the first member's room and the tile its door leaves the player on, the third member's, the wait on the way to it, the tile below the
// door into the first room, the heal place and its tile, the members' flags and the League's variable
const FRLG = { group: 1, first: 75, entry: [6, 12], third: [77, 5, 9], way: [77, 5, 9], outside: [13, 0, 4, 2], heal: [3, 9, 11, 7], flags: [0x4B8, 0x4B9, 0x4BA, 0x4BB], state: 0x68 };
const PLACES = {
  bpre: FRLG,
  rr41: FRLG,
  bpee: { group: 16, first: 0, entry: [6, 13], third: [2, 5, 9], way: [6, 5, 3], outside: [16, 9, 5, 3], heal: [0, 8, 18, 6], flags: [0x4FB, 0x4FC, 0x4FD, 0x4FE], state: 0x9C },
};
const LAST_HEAL = 0x1C; // SaveBlock1.lastHealLocation: { s8 group, s8 map, s8 warpId, pad, s16 x, s16 y }

export const skip = () => (PLACES[REC.id] ? null : 'the League rooms are not set up for this game');

const together = (a, b) => !!a && !!b && a.group === b.group && a.map === b.map;

export default async function (t, states) {
  for (const k of (process.env.COOP_LEAGUE_CUT ?? 'A,B,left').split(',')) await once(t, states, PLACES[REC.id], k);
}

async function once(t, states, L, who) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  const [e, o] = who === 'B' ? [d.B, d.A] : [d.A, d.B]; // the one who loses, and the partner
  const story = async (x) => `${(await Promise.all(L.flags.map((f) => flag(x, f)))).map(Number).join('')} ${await varGet(x, L.state)}`;
  const both = async () => `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}; League ${await story(d.A)} / ${await story(d.B)}`;
  const said = (from) => d.all.map((x, i) => x.logs.slice(from[i]).filter((l) => /League|put back|taken to|story synced/.test(l) && !/coop-(part|status)/.test(l)).slice(-4).join(' | ')).join(' / ');
  const present = async (x) => (await x.lua('return tostring(coop.client.partner_present)')) === 'true';
  const out = (p) => !!p && p.group !== L.group || (!!p && L.outside[0] === p.group && L.outside[1] === p.map);
  // A pressed on whoever is busy until both have been free a while
  const quiet = async (rounds = 400) => {
    let calm = 0;
    for (let i = 0; i < rounds && calm < 6; i++) {
      const busy = [];
      for (const x of d.all) if (!(await look(x)).free) busy.push(x);
      calm = busy.length ? 0 : calm + 1;
      for (const x of busy) await x.keys(KEY.A);
      await d.step(4); for (const x of busy) await x.keys(0); await d.step(14);
    }
    return calm >= 6;
  };
  const spot = who === 'B' ? L.way : L.third;
  const tag = who === 'left' ? 'left behind' : `${who} loses`;
  try {
    await d.connect();
    const S = PLACE.gym?.species ?? [277, 280, 283];
    for (const [i, x] of d.all.entries()) {
      await giveOwn(x, strong(S[i], [[129, 60], [129, 60]], { level: 60, exp: 211060, hp: 700, stat: 600 }));
      for (const f of L.flags.slice(0, 2)) await setFlag(x, f);
      await setVar(x, L.state, spot[0] === L.third[0] ? 3 : 2); // the third room's own scene already played
      const at = (await x.r32(A.gSaveBlock1Ptr)) + LAST_HEAL, [g, m, hx, hy] = L.heal;
      await x.w8(at, g); await x.w8(at + 1, m); await x.w8(at + 2, 0xFF); await x.w16(at + 4, hx); await x.w16(at + 6, hy);
    }
    await d.step(60);
    const from = d.all.map((x) => x.logs.length);
    if (who === 'left') {
      await teleport(d, o, L.group, ...spot, { again: false });
      await quiet();
      await teleport(d, e, L.group, L.first, ...L.entry, { again: false });
      const met = await d.until(async () => together(await pos(e), await pos(o)), { max: 2400 });
      const still = await quiet();
      t.check(`${tag}: taken on to the partner, both free, the story as it was`, met >= 0 && still && (await pos(o)).map === spot[0] && (await story(d.A)) === (await story(d.B)) && (await story(d.A)).startsWith('1100'),
        `${await both()}; ${said(from)}; ${await d.diag()}`);
      return;
    }
    for (const x of [o, e]) await teleport(d, x, L.group, ...spot, { again: false });
    await quiet();
    const before = await both();
    // the line goes as the whiteout begins: a player free in the field without the line only waits in the pause box
    await faintAll(e);
    await d.until(async () => (await e.lua('return tostring(coop.client.ko and coop.client.ko.state)')) === 'whiting', { max: 300, step: 1 });
    d.net.down(e);
    const woke = await d.until(async () => {
      if (!(await look(e)).free) { await e.keys(KEY.A); await d.step(4); await e.keys(0); }
      return out(await pos(e)) && healed(await team(e)) && (await story(e)) === '0000 0';
    }, { max: 6000 });
    await d.until(async () => !(await present(d.A)) && !(await present(d.B)), { max: 2400 });
    await d.step(120);
    t.check(`${tag}: alone, they wake outside with the League at its start, and the partner is still inside`, woke >= 0 && (await story(e)) === '0000 0' && (await story(o)).startsWith('1100') && !out(await pos(o)),
      `${before} -> ${await both()}; ${await d.diag()}`);
    d.net.up(e);
    const met = await d.until(async () => (await present(d.A)) && (await present(d.B)) && together(await pos(d.A), await pos(d.B)), { max: 4800 });
    const still = await quiet();
    t.check(`${tag}: after the reconnection both are outside, free, and the League is at its start in both`, met >= 0 && still && out(await pos(o)) && (await story(d.A)) === '0000 0' && (await story(d.B)) === '0000 0',
      `${await both()}; ${said(from)}; ${await d.diag()}`);

    for (const x of d.all) await teleport(d, x, ...L.outside);
    await d.step(60);
    for (const x of d.all) await x.keys(KEY.UP);
    await d.step(24);
    for (const x of d.all) await x.keys(0);
    const first = async () => { const a = await pos(d.A); return together(a, await pos(d.B)) && a.group === L.group && a.map === L.first; };
    await d.until(first, { max: 1200 });
    await d.step(300); await quiet();
    t.check(`${tag}: both walk into the first room and its scene runs`, (await first()) && (await story(d.A)) === '0000 1' && (await story(d.B)) === '0000 1', await both());
  } finally { await d.close(); }
}
