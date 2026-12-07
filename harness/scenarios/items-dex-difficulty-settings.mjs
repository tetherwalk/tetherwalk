// SPDX-License-Identifier: GPL-3.0-or-later

// items-dex-difficulty-settings: items, Pokédex and difficulty settings in both games. The same pair
// battle against Calvin and Rick on Route 102 (Poochyena 5, Wurmple 4 and 4): (1) the defaults: the original levels, the ROM as
// it is and no National Pokédex; (2) trainer level +5, reusable TMs, forgettable HMs, HMs from the bag, the National Pokédex and
// the evasion clause: in both games the levels 10, 9, 9 in battle, the code and data the rules change, the stub's flag and the
// Pokédex enabled; (3) levels scaled to the party's highest (50) plus 5, with the one-hit KO clause and opponents that only know
// Horn Drill: in both games every opponent at 55 (so Horn Drill could hit a level 50), and both teams end the won battle at full HP.
// Invented memory setup (it does not exist in the game): each player's Pokémon (givePokemon) and, in (3), the opponents' move.
// Single sections: COOP_P66=1,2,3
import { Duo } from '../lib/duo.mjs';
import { A, MON, givePokemon, PLAYER_PARTY } from '../lib/game.mjs';
import { startBattle, enemyMoves, fightToEnd, last, strong, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { sym, site, PLACE, K, dataFile } from '../lib/addr.mjs';
import { readFileSync, existsSync } from 'node:fs';
import { REC } from '../lib/addr.mjs';
// SaveBlock2.pokedex.nationalMagic: the generated SB2_DEX_MAGIC (decoded from EnableNationalPokedex: Emerald and an expansion hack +0x1A,
// A game +0x1E), else Emerald +0x1A or another offset where lua/data/<rom>/tweaks.lua says so
const DEX_MAGIC = K.SB2_DEX_MAGIC ?? (REC.dir && existsSync(dataFile('tweaks.lua')) ? Number(readFileSync(dataFile('tweaks.lua'), 'utf8').match(/dex = { magic = (0x[0-9A-F]+) }/)?.[1] ?? 0x1a) : 0x1a);

export const unlocked = true;
export const title = 'items, Pokédex and difficulty settings: trainer level, scaled levels, TMs and HMs, National Pokédex, clauses';

// the record's lacks, read from lua/data/roms.lua (the harness's REC does not carry them, as in wild-exp-money-settings): a check of a setting the
// game cannot offer is a note with the record's reason, never a pass
const LACKS = (() => {
  const row = readFileSync(new URL('../../lua/data/roms.lua', import.meta.url), 'utf8').split('\n').find((l) => l.includes(`id = "${REC.id}"`)) ?? '';
  const m = /lacks = \{([^}]*)\}/.exec(row);
  return m ? [...m[1].matchAll(/"(\w+)"/g)].map((x) => x[1]) : [];
})();
const lacks = (...keys) => keys.filter((k) => LACKS.includes(k));
const na = (keys) => `not applicable, ${REC.id} lacks ${keys.join(', ')} (lua/data/roms.lua; the reasons in tools/games/${REC.id}.mjs tweaksOff)`;
// the move that does nothing (Growl, or PLACE's where Growl hurts: a game's Tail Whip) and the one that finishes (Tackle, or
// PLACE.finishMove where the route pair brings a Pokemon no Normal move touches)
const HARMLESS = PLACE.harmlessMove ?? GROWL, FINISH = PLACE.finishMove ?? TACKLE;
const TREECKO = PLACE.evolve.from, MUDKIP = PLACE.evolveB.from, HORN_DRILL = 32, WON = '1'; // Treecko and Mudkip; Bulbasaur and Squirtle on FireRed
// the party's highest level: 50, or the bench's strong Pokemon where the route pair is stronger (PLACE.pair.strong)
const HIGH = PLACE.pair.strong?.level ?? 50;
// the opponents' levels of the route pair as the ROM has them (highest first, as enemyLevels reads them), then +5, then all at 55
const LV0 = PLACE.pair.party.split(',').map(Number).sort((a, b) => b - a).join(','), LV5 = LV0.split(',').map((v) => Number(v) + 5).join(','), LV55 = LV0.split(',').map(() => HIGH + 5).join(',');

// The code sites of the rules checked here and the evasion clause's byte patches, as lib/tweaks.lua has them on this ROM (a site or
// table its data give no address is not there: names.lua says why and which phase ports it). Code: "key:have:original:on" each;
// evasion: "patches/on/original"
const CODE_LUA = `local mem, out = coop.client.env.mem, {}
for _, c in ipairs(require("lib.tweaks").CODE) do
  local on = c[4][true]
  if on and (c[3] == "tm_reusable" or c[3] == "hm_forget" or c[3] == "clause_ohko") then
    out[#out + 1] = string.format("%s:%x:%x:%x", c[3], mem.read16(c[1]), c[2], on)
  end
end
return table.concat(out, " ")`;
const EVASION_LUA = `local mem, n, on, orig = coop.client.env.mem, 0, 0, 0
for _, b in ipairs(require("lib.tweaks").BYTES) do
  if b[4] == "clause_evasion" then
    n = n + 1
    local have = mem.readRange(b[1], #b[2])
    if have == b[3] then on = on + 1 elseif have == b[2] then orig = orig + 1 end
  end
end
return n .. "/" .. on .. "/" .. orig`;
async function rule(d, k, v) {
  const lit = typeof v === 'string' ? `"${v}"` : String(v);
  const ok = await d.A.lua(`return tostring((coop.client:set_rule("${k}", ${lit})))`);
  const got = await d.until(async () => (await d.B.lua(`return tostring(coop.client:_rules().${k})`)) === String(v), { max: 300 });
  if (ok !== 'true' || got < 0) throw new Error(`rule ${k} = ${v}: set ${ok}, reaches B ${got >= 0}`);
}

// What one game shows: the code sites (on = the rule's value), Double Team's effect, the stub's flags, the National Pokédex
async function rom(e) {
  const code = (await e.lua(CODE_LUA)).split(' ').filter(Boolean).map((s) => { const [key, have, orig, on] = s.split(':'); return { key, have, orig, on }; });
  const [en, eon, eorig] = (await e.lua(EVASION_LUA)).split('/').map(Number);
  const sb2 = await e.r32(A.gSaveBlock2Ptr);
  const g = 'local g = require("lib.gamerules"); return tostring(coop.client.save:';
  const dex = PLACE.dexWhy ? '0/0/0' : `${await e.r8(sb2 + DEX_MAGIC)}/${await e.lua(g + 'var(g.VAR_NATIONAL))')}/${await e.lua(g + 'flag(g.FLAG_NATIONAL))')}`;
  return { code, evasion: { n: en, on: eon, orig: eorig }, xflags: Number(await e.lua('return tostring(coop.client.box:u8("XFLAGS"))')), dex };
}
//
const enemyLevels = async (e) => {
  const out = [];
  for (let i = 0; i < 6; i++) {
    const p = await e.rr(A.gEnemyParty + i * MON.bytes, MON.bytes);
    if (MON.flat ? p.readUInt16LE(MON.species) : p[19] & 2) out.push(p[MON.level]);
  }
  return out.sort((a, b) => b - a).join(',');
};
const hp = async (e) => { const p = await e.rr(PLAYER_PARTY, MON.bytes); return `${p.readUInt16LE(MON.hp)}/${p.readUInt16LE(MON.hp + 2)}`; };

// One pair battle on Route 102 with `rules`; per game: the ROM and save before it, the opponents' levels in it, the result and HP
async function battle(t, states, rules, { move = HARMLESS } = {}) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const mv = [[HARMLESS, 40], [FINISH, 35]];
    await givePokemon(d.A, strong(TREECKO, mv));
    await givePokemon(d.B, strong(MUDKIP, mv));
    for (const [k, v] of Object.entries(rules)) if (!LACKS.includes(k)) await rule(d, k, v); // a lacked setting: the host refuses it
    await d.step(40); // a few rounds of the client's tune (every 8 frames): the party's level, then the ROM
    const before = [await rom(d.A), await rom(d.B)];
    const turn = await startBattle(d);
    const lv = [await enemyLevels(d.A), await enemyLevels(d.B)];
    await enemyMoves(d, move);
    // again in every round: the opponent sent in after a faint has its own moves (Wurmple's Tackle hit A for 4 on an expansion hack, where
    // the pair did not always knock it out before its first turn)
    const n = await fightToEnd(d, { max: 3000, each: () => enemyMoves(d, move) });
    const r = { before, lv, res: [await last(d.A), await last(d.B)], hp: [await hp(d.A), await hp(d.B)], n, turn };
    if (r.res[0] !== WON) r.diag = await d.diag();
    return r;
  } finally { await d.close(); }
}
const show = (r) => `opponents' levels A ${r.lv[0]}, B ${r.lv[1]}; result A ${r.res[0]}, B ${r.res[1]} (${r.n} presses); HP A ${r.hp[0]}, B ${r.hp[1]}`
  + `; A ${JSON.stringify(r.before[0])}, B ${JSON.stringify(r.before[1])}${r.diag ? '; ' + r.diag : ''}`;
const won = (r) => r.res[0] === WON && r.res[1] === WON;
// Radical Red refuses all three coded rules (tm_reusable, hm_forget, clause_ohko: data/rr41/tweaks.lua off), so it has no code site here
const sited = (s) => s.code.length > 0 || REC.id === 'rr41';
const hex = (v) => v.toString(16);

export default async function (t, states) {
  const want = (n) => !process.env.COOP_P66 || process.env.COOP_P66.split(',').includes(String(n));
  t.note(`invented setup: A with a level 50 Treecko and B with a level 50 Mudkip (moves ${HARMLESS} and ${FINISH}); in (3) the opponents only with Horn Drill`);
  // the code rules this record has (an empty list where it lacks all three: a game)
  const CODE_KEYS = ['tm_reusable', 'hm_forget', 'clause_ohko'].filter((k) => !LACKS.includes(k));

  const showRom = (r) => r.before.map((s) => `${s.code.map((c) => `${c.key} ${c.have}`).join(', ')}; evasion ${s.evasion.on}/${s.evasion.n} on; xflags ${s.xflags} dex ${s.dex}`).join(' | ');
  if (want(1)) {
    const r = await battle(t, states, {});
    const orig = (s) => (sited(s) || !CODE_KEYS.length) && s.code.every((c) => c.have === c.orig) && s.evasion.orig === s.evasion.n && s.xflags === 0 && s.dex === '0/0/0';
    t.check('(1) defaults: in both games the original code and Double Team, no stub flag, no National Pokédex; opponents at the route pairs own levels; won',
      r.before.every(orig) && r.lv[0] === LV0 && r.lv[1] === LV0 && won(r), show(r));
  }

  if (want(2)) {
    const r = await battle(t, states, { trainer_level: 5, tm_reusable: true, hm_forget: true, hm_bag: true, national_dex: true, clause_evasion: true });
    const on = (s) => (sited(s) || !CODE_KEYS.length) && s.code.every((c) => c.have === (c.key === 'clause_ohko' ? c.orig : c.on)) && s.evasion.on === s.evasion.n
      && s.xflags === 2 && (PLACE.dexWhy || s.dex === `${K.NAT_MAGIC}/${K.NAT_VALUE}/1`);
    const gone = lacks('tm_reusable', 'hm_forget', 'clause_evasion');
    if (gone.length) t.note(`(2) ${gone.join(', ')}: ${na(gone)}; the rest of the check stands`);
    t.check(`(2) in both games: ${[!gone.includes('tm_reusable') && 'reusable TMs', !gone.includes('hm_forget') && 'forgettable HMs', !gone.includes('clause_evasion') && 'the evasion clause (Double Team as Splash)', 'HMs from the bag (stub flag 2) and the National Pokédex'].filter(Boolean).join(', ')} (the sites and patches this ROM has)`,
      r.before.every(on), showRom(r));
    if (PLACE.dexWhy) t.note(`(2) the National Pokédex is not checked: ${PLACE.dexWhy}`);
    if (r.before[0].evasion.n === 0 && !gone.includes('clause_evasion')) t.note('(2) the evasion clause has no byte patch on this ROM (no gBattleMoves address: names.lua gives the phase)');
    if (lacks('trainer_level').length) t.note(`(2) trainer level +5: ${na(['trainer_level'])}; opponents' levels A ${r.lv[0]}, B ${r.lv[1]}; result A ${r.res[0]}, B ${r.res[1]}`);
    else t.check('(2) trainer level +5: opponents 5 levels higher in both games; won', r.lv[0] === LV5 && r.lv[1] === LV5 && won(r), show(r));
  }

  const gone3 = lacks('trainer_level', 'level_scale', 'clause_ohko');
  if (want(3) && gone3.length === 3) t.note(`(3) scaled levels + 5 and the one-hit KO clause: ${na(gone3)}; not run`);
  else if (want(3)) {
    const r = await battle(t, states, { trainer_level: 5, level_scale: 'highest', clause_ohko: true }, { move: HORN_DRILL });
    t.check('(3) scaled to the party\'s highest (50) + 5: every opponent at the highest + 5 in both games', r.lv.every((l) => (REC.id === 'rr41' ? l.split(',').every((v) => v >= 54 && v <= 55) : l === LV55)), show(r));
    // Radical Red's route pairs mix levels inside one party (12, 11, 10): the scaled level is the formula's, 54 or 55 here
    if (REC.id === 'rr41') {
      // Radical Red has no one-hit KO move and runs CFRU's own tryKO: the data refuse the clause
      t.check('(3) one-hit KO clause refused on Radical Red: none of its code sites is written in either game; the pair wins',
        r.before.every((s) => s.code.every((c) => c.key !== 'clause_ohko')) && won(r), show(r));
    } else if (PLACE.ohkoWhy) {
      t.note(`(3) the one-hit KO clause is not checked: ${PLACE.ohkoWhy}`);
    } else {
      t.check('(3) one-hit KO clause: the opponents\' Horn Drill (over level 50 targets) never hits; the pair wins at full HP in both games',
        r.before.every((s) => s.code.some((c) => c.key === 'clause_ohko') && s.code.every((c) => c.key !== 'clause_ohko' || c.have === c.on)) && won(r) && r.hp[0] === '200/200' && r.hp[1] === '200/200', show(r));
    }
  }
}
