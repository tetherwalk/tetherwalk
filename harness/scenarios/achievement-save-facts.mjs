// SPDX-License-Identifier: GPL-3.0-or-later

// achievement-save-facts: every achievement that is decided by what the save holds, on each game's own memory. The mod reads the
// save through addresses and ids that differ between the games, so a wrong one shows as an achievement that never unlocks (or
// unlocks on a new game). In a real room, with the achievements switched on:
//   (1) a new game unlocks nothing;
//   (2) the bench writes the facts into A's save (story flags, trainer flags, game stats, play time, a party of six, the Pokédex,
//       the bag) and every achievement they stand for unlocks;
//   (3) with one Pokémon left, the game-clear flag going from 0 to 1 unlocks the achievements of that moment;
//   (4) no other achievement unlocked along the way, and no script error.
// Not covered here (they need the run ledger or the pair's own counters): challenge and difficulty badges, pair wins, catches and
// hours, trades, gifts, duels and leaders beaten together (pair-achievements, run-record-challenge, run-record-hard-badge).
// Invented memory setup: every fact above, written by the bench.
import { Duo } from '../lib/duo.mjs';
import { A, PLAYER_PARTY_COUNT, setFlag, setVar, givePokemon, giveItem, dexBase, inOverworld } from '../lib/game.mjs';
import { K, REC, SPECIES } from '../lib/addr.mjs';

export const unlocked = true;
export const title = 'achievements from the save: a new game has none, each fact written into the save unlocks its own and no other';

const FAM = REC.id === 'rr41' ? 'rr41' : REC.id.startsWith('bpe') ? 'em' : 'fr';
const STAT = { STEPS: 5, TOTAL_BATTLES: 7, POKEMON_CAPTURES: 11, EVOLVED_POKEMON: 14, USED_POKECENTER: 15 };
const COUNTS = { [STAT.STEPS]: 20000, [STAT.TOTAL_BATTLES]: 500, [STAT.POKEMON_CAPTURES]: 100, [STAT.EVOLVED_POKEMON]: 10, [STAT.USED_POKECENTER]: 0 };
const DEX = { em: [25, 50, 100, 200], fr: [25, 50, 100], rr41: [50, 100, 250, 500] }[FAM];
const range = (a, b) => Array.from({ length: b - a + 1 }, (_, i) => a + i);

// what the facts of step (2) stand for
const HELD = [
  'story_starter', ...range(1, 8).map((n) => `story_badge_${n}`), 'story_running_shoes', 'story_rival_first',
  ...DEX.map((n) => `dex_owned_${n}`), 'col_full_party', 'col_level_100', 'col_shiny', 'col_legendary',
  'bat_first_win', 'bat_trainers_50', 'bat_battles_500', 'bat_catch_100', 'bat_evolve_10', 'bat_steps_20k', 'fun_play_10h',
  ...(FAM === 'em' ? ['story_hm_all', 'story_bike', 'col_both_bikes', 'col_feebas', 'col_johto_starter'] : []),
  ...(FAM === 'fr' ? ['story_hm_all', 'dex_kanto_complete', 'story_bike', 'fun_coin_case', 'story_ss_ticket', 'col_rods'] : []),
  ...(FAM === 'rr41' ? ['story_ss_ticket', 'col_rods'] : []),
];
// and what the game-clear moment of step (3) stands for
const AT_CLEAR = ['story_champion', 'fun_master_ball_kept', 'fun_one_mon_champion', 'fun_no_center_clear', 'coop_champion_pair',
  ...(FAM === 'rr41' ? [] : ['story_national_dex'])];

const fired = async (e) => {
  const s = await e.lua(`local x = coop.client.x; local out = {}
    for id in pairs(x.ach and x.ach.fired or {}) do out[#out + 1] = id end
    table.sort(out); return table.concat(out, " ")`);
  return s ? s.split(' ') : [];
};
const list = (l) => l.join(' ') || 'none';

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const e = d.A;
    for (const g of [d.A, d.B]) await g.lua('coop.extras({ ac = true }); return "ok"');
    await d.step(240);
    const family = await e.lua('return tostring(coop.client.x.ach and coop.client.x.ach.family)');
    t.check('setup: the achievements look at this game with its own family\'s catalogue', family === FAM && (await inOverworld(e)), `family ${family}`);
    const fresh = await fired(e);
    t.check('(1) a new game unlocks nothing', fresh.length === 0, list(fresh));

    // ---- (2) the facts
    const [rival, trainers, start, badge1] = await Promise.all([
      e.lua(`for id, r in pairs(require("data.pairs")) do if r[2] == 5 then return tostring(id) end end return "nil"`),
      e.lua(`local out = {}
        for id in pairs(require("data.pairs")) do out[#out + 1] = id end
        table.sort(out); return table.concat(out, " ", 1, math.min(#out, 60))`),
      e.lua('return tostring(require("data.symbols").const.TRAINER_FLAGS_START)'),
      e.lua('return tostring(require("data.symbols").const.BADGE1_FLAG)'),
    ]);
    const named = async (n) => setFlag(e, Number(await e.lua(`return tostring(require("data.flags").named.${n} or require("data.symbols").const.${n})`)));
    await named('FLAG_SYS_POKEMON_GET');
    await named('FLAG_SYS_B_DASH');
    for (let n = 0; n < 8; n++) await setFlag(e, Number(badge1) + n);
    for (const id of [rival, ...trainers.split(' ')]) await setFlag(e, Number(start) + Number(id));

    const sb1 = await e.r32(A.gSaveBlock1Ptr), sb2 = await e.r32(A.gSaveBlock2Ptr), key = await e.r32(sb2 + K.SB2_KEY);
    for (const [id, v] of Object.entries(COUNTS)) await e.w32(sb1 + K.SB1_GAME_STATS + Number(id) * 4, (v ^ key) >>> 0);
    await e.w16(sb2 + 0x0e, 10); // SaveBlock2.playTimeHours

    for (let slot = 0; slot < 6; slot++) await givePokemon(e, { slot, species: SPECIES.MUDKIP, level: slot ? 20 : 100 });
    await e.w8(PLAYER_PARTY_COUNT, 6);

    const dex = await dexBase(e), top = DEX.at(-1) + 8;
    const owned = async (n) => { const a = dex + K.SB2_DEX_OWNED + ((n - 1) >> 3); await e.w8(a, (await e.r8(a)) | (1 << ((n - 1) & 7))); };
    if (K.SB2_DEX_OWNED) {
      for (let n = 1; n <= top; n++) await owned(n);
      if (FAM === 'em') for (const n of [349 /* Feebas */, 152 /* Chikorita */, 377 /* Regirock */]) await owned(n);
      if (FAM === 'fr') for (let n = 1; n <= 150; n++) await owned(n);
    }

    const items = [];
    const give = async (id, pocket) => { if (!(await giveItem(e, id, 1, pocket))) items.push(id); };
    await give(K.ITEM_MASTER_BALL, 'balls');
    if (FAM !== 'rr41') {
      for (let i = K.ITEM_HM01; i <= K.ITEM_HM08; i++) await give(i, 'tms');
    }
    if (FAM === 'em') {
      await named('FLAG_RECEIVED_BIKE');
      const bikes = (await e.lua('return table.concat((require("data.symbols").gifts or {}).bikes or {}, " ")')).split(' ').map(Number);
      for (const b of bikes) await give(b, 'key');
    } else {
      if (FAM === 'fr') { await give(K.ITEM_BICYCLE, 'key'); await named('FLAG_GOT_COIN_CASE'); }
      for (const n of ['FLAG_GOT_SS_TICKET', 'FLAG_GOT_OLD_ROD', 'FLAG_GOT_GOOD_ROD', 'FLAG_GOT_SUPER_ROD']) await named(n);
    }
    await d.step(240);
    const held = await fired(e);
    const missing = HELD.filter((id) => !held.includes(id));
    t.check(`(2) every fact written into the save unlocks its achievement (${HELD.length} of them)`, missing.length === 0 && items.length === 0,
      `missing: ${list(missing)}${items.length ? `; no bag room for items ${items.join(' ')}` : ''}`);

    // ---- (3) the game clear, with one Pokémon
    await e.w8(PLAYER_PARTY_COUNT, 1);
    await d.step(120);
    await named('FLAG_SYS_GAME_CLEAR');
    // the National Pokedex is given after the Hall of Fame; before it the mod takes it back unless the room's rule gives it
    if (FAM !== 'rr41') {
      await e.w8(sb2 + K.SB2_DEX_MAGIC, K.NAT_MAGIC);
      await setVar(e, K.NAT_VAR - 0x4000, K.NAT_VALUE);
      await setFlag(e, K.NAT_FLAG);
    }
    await d.step(240);
    const after = await fired(e);
    const late = AT_CLEAR.filter((id) => !after.includes(id));
    t.check(`(3) the game-clear flag going 0 to 1 unlocks its ${AT_CLEAR.length}`, late.length === 0, `missing: ${list(late)}`);
    const extra = after.filter((id) => !HELD.includes(id) && !AT_CLEAR.includes(id));
    t.check('(4) nothing else unlocked', extra.length === 0, list(extra));
    const luaErr = [...d.A.logs, ...d.B.logs].filter((l) => /stack traceback|script error|x\.ach_err/i.test(l));
    const off = await e.lua('return tostring(coop.client.x.ach_err)');
    t.check('no script error, and the achievements stayed on', luaErr.length === 0 && off === 'nil', luaErr.slice(0, 3).join(' | ') || `ach_err ${off}`);
  } finally { await d.close(); }
}
