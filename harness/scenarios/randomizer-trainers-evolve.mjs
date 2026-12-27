// SPDX-License-Identifier: GPL-3.0-or-later

// randomizer-trainers-evolve: rnd_evolved in both games, on Route 102. (1) off: the originals, the same in both games. (2) "level" and
// "30": the same parties in both games, "30" changes a gym leader's team (the leader with most changed Pokémon is picked from what the
// game holds, so no trainer id is written here). (3) That leader is battled for real (trainerbattle run by the game's own script
// engine in A): the opponents' party in the battle is the evolved team, in both games. (4) off again: the originals.
// The battle is started by the bench, not by walking to a gym: invented setup.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, giveOwn, partyMon } from '../lib/game.mjs';
import { K, PLACE } from '../lib/addr.mjs';
import { rule, setStarted, absentWhy } from './randomizer-scaled-wild.mjs';
import { waitTurn, strong, pairState, GROWL, TACKLE } from './pair-battle-switches.mjs';

export const title = 'randomizer evolved trainers: the same evolved leader team in both games, and it is the one in the real battle';
export const unlocked = true;
export const skip = () => absentWhy(['rnd_evolved']); // rr41: its teams, levels and evolution table are its own (data/<id>/tweaks.lua rnd absent)

const SEED = 123, POKEMON_GET = K.FLAG_SYS_POKEMON_GET ?? 0x860;
// the mod's reserved end of EWRAM: after the mailbox (FireRed's ends at ..FF08) and before the damage oracle's block (..FFC0)
const SCRIPT = 0x0203FF10, TEXT = SCRIPT + 0x20;
const u16 = (v) => [v & 255, v >> 8], u32 = (v) => [v & 255, (v >> 8) & 255, (v >> 16) & 255, v >>> 24];

// { teams: { trainer: [species...] }, person: { trainer: "leader:1" } } as the game holds them now
const trainers = async (e) => JSON.parse(await e.lua(`local rnd = require("lib.randomizer"); local m = coop.client.env.mem
  local addrs, grp = rnd.trainer_addrs(m)
  local teams, order = {}, {}
  for i, a in ipairs(addrs) do
    local id = grp[i]
    if not teams[id] then teams[id] = {}; order[#order + 1] = id end
    teams[id][#teams[id] + 1] = m.read8(a) | m.read8(a + 1) << 8
  end
  local out, person = {}, {}
  for _, id in ipairs(order) do out[#out + 1] = '"' .. id .. '":[' .. table.concat(teams[id], ",") .. ']' end
  local cats = package.loaded["data.trainer_cats"]
  for id, who in pairs(type(cats) == "table" and cats.person or {}) do person[#person + 1] = '"' .. id .. '":"' .. who .. '"' end
  return '{"teams":{' .. table.concat(out, ",") .. '},"person":{' .. table.concat(person, ",") .. '}}'`));

const changedIn = (a, b, id) => a.teams[id].filter((s, i) => s !== b.teams[id][i]).length;

export default async function (t, states) {
  t.note('invented setup: FLAG_SYS_POKEMON_GET cleared by hand while the rules are chosen; the leader battle is started by a script the bench writes');
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    for (const e of [d.A, d.B]) await setStarted(e, 0);
    await d.step(40);
    const both = async () => [await trainers(d.A), await trainers(d.B)];
    const set = async (v) => { await rule(d, 'rnd_evolved', v); await d.step(40); return both(); };
    const same = ([a, b]) => JSON.stringify(a.teams) === JSON.stringify(b.teams);

    const off = await both();
    await rule(d, 'rnd_seed', SEED);
    const level = await set('level');
    const full = await set('30');
    const ids = Object.keys(off[0].teams);
    const count = (snap) => ids.reduce((n, id) => n + changedIn(off[0], snap, id), 0);
    t.check('(1) the same parties in both games with rnd_evolved off, level and 30', same(off) && same(level) && same(full));
    t.check('(2) "level" evolves some trainer Pokémon and "30" more of them', count(level[0]) > 0 && count(full[0]) > count(level[0]),
      `changed: level ${count(level[0])}, 30 ${count(full[0])}`);
    const leader = Object.keys(off[0].person).filter((id) => off[0].person[id].startsWith('leader') && off[0].teams[id])
      .sort((a, b) => changedIn(off[0], full[0], b) - changedIn(off[0], full[0], a))[0];
    const team = full[0].teams[leader];
    t.check('(2) a gym leader\'s team evolved', leader !== undefined && changedIn(off[0], full[0], leader) > 0,
      `trainer ${leader}: ${off[0].teams[leader]} -> ${team}`);

    // (3) the real battle
    for (const e of [d.A, d.B]) await setStarted(e, 1);
    await giveOwn(d.A, strong(PLACE.evolve.from, [[GROWL, 40], [TACKLE, 35]]));
    await giveOwn(d.B, strong(PLACE.evolveB.from, [[GROWL, 40], [TACKLE, 35]]));
    await d.step(40);
    const script = [0x5C, 0, ...u16(Number(leader)), ...u16(0), ...u32(TEXT), ...u32(TEXT), 0x02]; // trainerbattle single, end
    await d.A.w8(TEXT, 0xFF);
    for (let i = 0; i < script.length; i++) await d.A.w8(SCRIPT + i, script[i]);
    const ctx = A.sGlobalScriptContext;
    await d.A.w8(A.sLockFieldControls, 1);
    await d.A.w8(ctx, 0); await d.A.w8(ctx + 1, 1); await d.A.w32(ctx + 4, 0); await d.A.w32(ctx + 8, SCRIPT);
    await d.A.w8(A.sGlobalScriptContextStatus, 0);
    for (let i = 0; i < 90 && (await pairState(d.A)) !== 'battle'; i++) { await d.A.press(KEY.A, 4, 4); await d.step(26); }
    const turn = await waitTurn(d);
    const enemy = async (e) => {
      const out = [];
      for (let i = 0; i < team.length; i++) out.push((await partyMon(e, i, A.gEnemyParty)).species);
      return out.join();
    };
    // the pair battle deals the party out to the two opponents (1st, 3rd, 5th / 2nd, 4th): the same Pokémon in another order
    const sorted = (list) => list.split(',').sort().join();
    const [ea, eb] = [await enemy(d.A), await enemy(d.B)];
    t.check('(3) the battle comes up and the opponents\' party is the evolved team in both games', turn && sorted(ea) === sorted(team.join()) && eb === ea,
      `turn ${turn}, team ${team}, A ${ea}, B ${eb}; states ${await pairState(d.A)}/${await pairState(d.B)}, main ${(await d.A.r32(A.gMain + 4)).toString(16)}/${(await d.B.r32(A.gMain + 4)).toString(16)}`);
  } finally {
    await d.close();
  }

  // (4) off again, in a fresh pair of games
  const d2 = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d2.connect();
    for (const e of [d2.A, d2.B]) await setStarted(e, 0);
    await d2.step(40);
    const before = [await trainers(d2.A), await trainers(d2.B)];
    await rule(d2, 'rnd_seed', SEED);
    await rule(d2, 'rnd_evolved', '30'); await d2.step(40);
    await rule(d2, 'rnd_evolved', 'off'); await d2.step(40);
    const back = [await trainers(d2.A), await trainers(d2.B)];
    t.check('(4) off again: the originals in both games', back.every((s, i) => JSON.stringify(s.teams) === JSON.stringify(before[i].teams)));
  } finally {
    await d2.close();
  }
}
