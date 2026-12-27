// SPDX-License-Identifier: GPL-3.0-or-later

// wild-battle-both-at-once: both players walk in the same grass and each finds a wild Pokémon before hearing of the other's, so
// each game asks the other for a pair battle. Only one starts, the host's, in both games; it ends in both, both are free to walk,
// and the next one starts as ever.
// Invented setup (it does not exist in the game): each player's Pokémon. What the first one asks is held until the other has
// found one too (HELD frames at most), as a slow connection does; once A finds first, once B.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { givePokemon, pos, posStr, warpVia } from '../lib/game.mjs';
import { pairState, strong, waitTurn, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { encounter, route101Done, runBy } from './wild-pair-battle.mjs';
import { PLACE, SPECIES } from '../lib/addr.mjs';

export const title = 'wild: both players find a Pokémon at the same moment: one pair battle in both games, and both go on';
export const unlocked = true;
const { TREECKO, MUDKIP } = SPECIES;
const HELD = 420;
const FOUND = /wild encounter: pair battle/, CROSSED = /wild encounter at the same time as the partner/;

const asked = async (e) => (await e.lua('return tostring(coop.client.pb_request ~= nil)')) === 'true';

// Each player paces between two grass tiles of its own, one row apart (A the spot's row, B the one below), by where it stands:
// counted steps drift out of the grass, since a tap that only turns the player moves nobody
const WEST = PLACE.grass.x + 1;
const pace = async (e) => KEY[(await pos(e)).x <= WEST ? 'RIGHT' : 'LEFT'];

// `first` walks alone until its game asks for the pair battle, which stays on its way, and then the other walks until its game asks
// too. Returns whether both did
async function bothFind(d, first) {
  const other = first === d.A ? d.B : d.A;
  const step = async (e) => { await e.keys(await pace(e)); await d.step(16); await e.keys(0); return asked(e); };
  for (const e of [first, other]) d.net.trap(e, 'up', /"t":"pb"/);
  let one = false, two = false;
  for (let i = 0; i < 400 && !one; i++) one = await step(first);
  for (let i = 0; one && i < HELD / 16 && !two; i++) two = await step(other);
  for (const e of [first, other]) { d.net.trap(e, 'up', /(?!)/); d.net.heal(e, 'up'); }
  return one && two;
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await givePokemon(d.A, strong(TREECKO, [[GROWL, 40], [TACKLE, 35]]));
    await givePokemon(d.B, strong(MUDKIP, [[GROWL, 40], [TACKLE, 35]]));
    const G = PLACE.grass;
    for (const e of [d.A, d.B]) await route101Done(e);
    await warpVia(d.B, G.group, G.map, WEST, G.y + 1, { adv: (n) => d.step(n) });
    await warpVia(d.A, G.group, G.map, WEST, G.y, { adv: (n) => d.step(n) });
    await d.step(60);
    const crossings = { A: 0, B: 0 };
    for (let round = 1; round <= 12 && !(crossings.A && crossings.B); round++) {
      const who = crossings.A ? 'B' : 'A';
      const from = [d.A.logs.length, d.B.logs.length];
      const met = await bothFind(d, d[who]);
      const turn = await waitTurn(d, { fresh: true, max: 2400 });
      const st = [await pairState(d.A), await pairState(d.B)];
      const wild = d.A.hasLog(FOUND, from[0]) && d.B.hasLog(FOUND, from[1]), told = d.B.hasLog(CROSSED, from[1]);
      if (met && wild) crossings[who]++;
      const label = `(${round}, ${who} first) ${met && wild ? 'each finds one before hearing of the other' : 'only one finds one'}`;
      t.check(`${label}: one pair battle starts in both games`, turn && st[0] === 'battle' && st[1] === 'battle' && told === (met && wild),
        `pair A ${st[0]}, B ${st[1]}; guest told of the crossing ${told}${turn ? '' : `; ${await d.diag()}`}`);
      if (!turn) return;
      const rounds = await runBy(d, d.A, 0);
      t.check(`(${round}) it ends in both games`, rounds >= 0, `rounds ${rounds}; pair A ${await pairState(d.A)}, B ${await pairState(d.B)}`);
      if (rounds < 0) return;
    }
    t.check('each of them was the first to find one', crossings.A > 0 && crossings.B > 0, `A ${crossings.A}, B ${crossings.B}`);
    const legs = await encounter(d, d.B);
    const turn = await waitTurn(d, { fresh: true, max: 2400 });
    t.check('the next encounter, of one player alone, starts a pair battle as ever', legs >= 0 && turn && (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle',
      `legs ${legs}; A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);
  } finally { await d.close(); }
}
