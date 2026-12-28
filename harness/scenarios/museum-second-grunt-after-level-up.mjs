// SPDX-License-Identifier: GPL-3.0-or-later

// museum-second-grunt-after-level-up: a story script that goes on to its next battle while a Pokémon that levelled up in the one
// before still has its evolution to come. The evolution waits for the end of the script, and the script waits for its next battle: the
// player stood still for ever. Every case is the sweep's own row of the scene (the same pre-state, placement and bot):
// (1) and (2) the Oceanic Museum in Slateport, whose two grunts are one pair battle: the script, which runs in A's game, asks for the
// second grunt and is let through. (1) A's Pokémon evolves; (2) A's gains a level that brings no evolution: a level gained is enough to
// look for one. B's level 100 one gains nothing in either. (3) Route 111's Winstrates: four trainers in one script, so the third one
// starts another pair battle with the first one's evolutions still to come, one for each player.
// On FireRed, LeafGreen and Radical Red the scene with several battles in one script is Three Island's bikers, one case for the three.
// In each case the script reaches its end in both games, and the evolution plays once, after the last battle.
// Invented memory setup (it does not exist in the game): the row's pre-state, two Pokémon each (first the one that levels up, or a
// level 100 one; behind it another level 100 one) and both players put in place by the bench. Single sections: COOP_LVL2=1,2,3
import { runCase, ORDERS, STRONG, LONG_SCENES } from '../lib/story-case.mjs';
import { REC, PLACE, FAMILY, K } from '../lib/addr.mjs';
import { A, giveOwn, partyMon, benchOptions, PLAYER_PARTY, MON } from '../lib/game.mjs';
import { tap, TICK } from '../lib/bot.mjs';
import { KEY } from '../lib/emu.mjs';
import { loadGame } from '../../tools/story-lib.mjs';
import { scan } from '../../tools/story-scan.mjs';
import { planRow } from '../../tools/story-pre.mjs';
import { rule } from './wild-exp-money-settings.mjs';

export const title = 'a script reaches its next battle with a level just gained: it goes on, and the evolution plays after the last one';

// One point of experience before a level: Dragonair's 100 (slow), with an evolution in the three games and strong enough to last a scene
// of several battles (the bot does not answer the forced switch of FireRed's), and Grovyle's 23 (medium slow), without. The HP is the level's real one: the level gained works the maximum out
// again, and what was lost of an invented one (Carvanha's Rough Skin takes a sixteenth of it) left it below zero
const GROWN = { moves: [[33, 35], [45, 40]], stat: 999 };
const DRAGONAIR = { ...GROWN, species: 148, level: 99, exp: 1249999, hp: 229 };
const GROVYLE = { ...GROWN, species: 278, level: 22, exp: 8824, hp: 54 };
const CASES = FAMILY === 'emerald' ? [
  { n: 1, name: 'the museum, A evolves', row: 'SlateportCity_OceanicMuseum_2F_EventScript_CaptStern', A: DRAGONAIR, evolves: ['A'] },
  { n: 2, name: 'the museum, A gains a level without an evolution', row: 'SlateportCity_OceanicMuseum_2F_EventScript_CaptStern', A: GROVYLE, evolves: [] },
  { n: 3, name: 'the Winstrates, both evolve', row: 'Route111_EventScript_Victor', A: DRAGONAIR, B: DRAGONAIR, evolves: ['A', 'B'] },
] : [
  { n: 1, name: 'the bikers, both evolve', row: 'ThreeIsland_EventScript_BattleBikersTriggerLeft', A: DRAGONAIR, B: DRAGONAIR, evolves: ['A', 'B'] },
];

// A line in the game's log each time an evolution scene opens, between the mod's own lines about the battles. The bot's B never reaches
// that scene: it would cancel the evolution
const WATCH = `local open
bench_scene = 0
callbacks:add("frame", function()
  local ev = coop.client.pair.evolving
  local now = ev == "in" or ev == "back" -- "back": the scene is on the screen, until the player is in the world again
  if now and not open then coop.client.env.log("bench: an evolution scene opens") end
  open = now
  bench_scene = ev == "back" and not coop.client.save:overworld() and emu:read32(${A.gMain + 4}) or 0
end)
callbacks:add("keysRead", function() if open then emu:clearKeys(2) end end)
return "ok"`;

// The Pokémon behind the lead: one of its own, as every Pokémon of the bench has personality 0 and the client tells them apart by it.
// 24 keeps the order of the substructures; where they are encrypted, it is part of the key
async function second(e) {
  await giveOwn(e, { ...STRONG, slot: 1 });
  const at = PLAYER_PARTY + MON.bytes;
  await e.w32(at, 24);
  if (!PLACE.monPlain && !K.MON_PLAIN) for (let o = 32; o < 80; o += 4) await e.w32(at + o, ((await e.r32(at + o)) ^ 24) >>> 0);
}

// An evolution seen to its end holds few pictures for longer than the runner's window of a stuck screen: its callback, which has no name
// in the bench's index, joins the long scenes as soon as it shows
function letScenesPlay(d) {
  const step = d.step.bind(d);
  d.step = async (...n) => {
    const r = await step(...n);
    for (const e of [d.A, d.B]) { const cb = Number(await e.lua('return bench_scene or 0')); if (cb) LONG_SCENES.add(cb); }
    return r;
  };
}

// The evolution scenes still to end, in both games (A moves their messages on)
async function evolved(d) {
  const busy = (e) => e.lua('local p = coop.client.pair; return tostring(p:busy() or (p.owes ~= nil and p:owes()))');
  for (let i = 0; i < 400; i++) {
    const on = [];
    for (const e of [d.A, d.B]) if ((await busy(e)) === 'true') on.push(e);
    if (!on.length) return;
    const keys = [];
    for (const e of on) if (Number(await e.lua('return bench_scene'))) keys.push([e, KEY.A]);
    if (keys.length) await tap(d, keys); else await d.step(TICK);
  }
}

export default async function (t, states) {
  const g = loadGame(REC.id), rows = scan(g).rows;
  const wanted = process.env.COOP_LVL2?.split(',').map(Number);
  for (const c of CASES.filter((v) => !wanted || wanted.includes(v.n))) {
    const tag = `(${c.n}) ${c.name}`;
    const row = rows.find((r) => r.label === c.row);
    if (!row) throw new Error(`the row ${c.row} is not in the scan`);
    const seen = {};
    const out = await runCase({
      g, row, plan: planRow(g, row), order: ORDERS[0], netKey: '0', states,
      setup: async (d) => {
        await rule(d, 'exp_pair', 100);
        await benchOptions(d);
        for (const e of [d.A, d.B]) {
          await giveOwn(e, { ...STRONG, ...(c[e.name] ?? {}) });
          await second(e);
          await e.lua(WATCH);
        }
        letScenesPlay(d);
        seen.d = d; seen.from = { A: d.A.logs.length, B: d.B.logs.length };
      },
      check: async ({ d }) => {
        await evolved(d);
        for (const e of [d.A, d.B]) seen[e.name] = await partyMon(e, 0);
        return [];
      },
    });
    const lines = (n) => seen.d[n].logs.slice(seen.from[n]).filter((l) => /trainer battle \d|an evolution scene opens/.test(l)).map((l) => l.trim());
    const asked = [...lines('A'), ...lines('B')].filter((l) => /trainer battle \d/.test(l));
    t.check(`${tag}: the script reaches its end in both games`, out.status === 'pass', `${out.status} ${out.code} after ${out.frames} frames; ${asked.join(' | ')} ${out.detail ?? ''}`);
    if (out.status !== 'pass') continue;
    t.check(`${tag}: the script asked for its battles in one go`, asked.length >= 2, asked.join(' | '));
    for (const n of ['A', 'B']) {
      const l = lines(n), scenes = l.filter((v) => /evolution/.test(v)).length, want = c.evolves.includes(n) ? 1 : 0, mon = c[n];
      const after = !want || /evolution/.test(l.at(-1));
      const changed = !mon || (want ? seen[n].species !== mon.species : seen[n].species === mon.species);
      t.check(`${tag}: ${n} sees ${want ? 'one evolution, after the last battle' : 'no evolution'}`, scenes === want && after && changed,
        `scenes ${scenes}; species ${mon?.species ?? STRONG.species} -> ${seen[n].species}, level ${mon?.level ?? STRONG.level} -> ${seen[n].level}; ${l.join(' | ')}`);
      if (mon) t.check(`${tag}: ${n}'s Pokémon gained its level`, seen[n].level > mon.level, `level ${mon.level} -> ${seen[n].level}`);
    }
  }
}
