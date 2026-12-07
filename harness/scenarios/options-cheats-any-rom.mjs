// SPDX-License-Identifier: GPL-3.0-or-later

// options-cheats-any-rom: the options and cheats that only Emerald's bench covered, on whichever ROM runs. Every rule
// is set through the client (the way the portal does) and the effect is read from the emulator's memory: (1) every code site of
// lib/tweaks.lua (Exp. Share, EVs, wild_even, egg_rate, Safari, nickname, auto-run, candy cap, ...): the rule's value writes the
// site's halfword and the default puts the ROM's own back; (2) the byte patches (trade evolutions, the evasion clause) and the data
// tables (catch rate, wild levels, trainer AI) against the ROM's originals; (3) the personal options written into the save (battle
// animations off, text auto) and a Repel renewed from the bag.
// Nothing here is invented but the bag's Repel; the lists come from lib/tweaks.lua, so a ROM with fewer sites checks fewer.
// Invented setup in (4): a level 50 starter for each player. (4) the catch clauses in a real wild battle (stub flag 2 = the Ball is refused): mono-type, the dupes and the partner's species clause.
// (5) held_restore after a wild battle. Single sections: COOP_P95=1,2,3,4,5
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { PLAYER_PARTY } from '../lib/game.mjs';
import { A, MON, giveItem, bagCount, warpVia, setDex, givePokemon } from '../lib/game.mjs';
import { tap, strong, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { route101Done, encounter, runBy } from './wild-pair-battle.mjs';
import { menuOf } from './wild-pair-catch-one-rule.mjs';
import { K, PLACE } from '../lib/addr.mjs';

export const unlocked = true;

export const title = 'options on every ROM: each code site, byte patch and data table of the tweaks, the personal options and the Repel renewal';

const lit = (type, v) => (type === 'string' ? `"${v}"` : String(v));
// consented: a Challenge key (rules.LOCKED: nickname) is locked once the game has started, which a game's home town already has
// (the starter comes before it); the rule-lock is qol-challenge-settings's (5), here both players say yes
async function rule(d, k, type, v) {
  const ok = await d.A.lua(`local ok, why = coop.client:set_rule("${k}", ${lit(type, v)}, true); return tostring(ok) .. (why and " " .. why or "")`);
  if (ok !== 'true') throw new Error(`rule ${k} = ${v}: ${ok}`);
  await d.step(90); // the rule must be in force before the next encounter: 24 steps were enough on every ROM but BPRI
}
const DEF = (k) => `return type(require("lib.rules").defaults.${k}) .. ":" .. tostring(require("lib.rules").defaults.${k})`;

// every (key, type, value) a code site reacts to, but the default
const LIST = `local def = require("lib.rules").defaults
local seen, out = {}, {}
for _, c in ipairs(require("lib.tweaks").CODE) do
  for v in pairs(c[4]) do
    local id = c[3] .. ":" .. type(v) .. ":" .. tostring(v)
    -- a key with no default is derived inside lib/tweaks.lua (Radical Red's ai_table, from ai_level): not a rule to set
    if v ~= def[c[3]] and def[c[3]] ~= nil and c[3] ~= "candy_cap" and not seen[id] then seen[id] = true; out[#out + 1] = id end
  end
end
table.sort(out)
return table.concat(out, "|")`;
// the sites of one key that do not hold what the value says (orig: the ROM's own halfword): "count:addr=have/want ..."
const wrong = (key, type, v, orig) => `local mem = coop.client.tweaks.env.mem
local bad, n = {}, 0
for _, c in ipairs(require("lib.tweaks").CODE) do
  if c[3] == "${key}" then
    local val = ${lit(type, v)}
    local want = ${orig ? 'c[2]' : '(c[4][val] or c[2])'}
    n = n + 1
    if mem.read16(c[1]) ~= want then bad[#bad + 1] = string.format("%08x=%x/%x", c[1], mem.read16(c[1]), want) end
  end
end
return n .. ":" .. table.concat(bad, " ")`;
const parse = (s, type) => (type === 'boolean' ? s === 'true' : type === 'number' ? Number(s) : s);
const split1 = (s) => { const i = s.indexOf(':'); return [s.slice(0, i), s.slice(i + 1)]; };

export default async function (t, states) {
  const want = (n) => !process.env.COOP_P95 || process.env.COOP_P95.split(',').includes(String(n));

  if (want(1)) {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      await d.step(40);
      const combos = (await d.A.lua(LIST)).split('|').filter(Boolean);
      const keys = new Set(combos.map((c) => c.split(':')[0]));
      const bad = [];
      let sites = 0;
      for (const c of combos) {
        const [key, type, ...rest] = c.split(':'), v = parse(rest.join(':'), type);
        const [dt, dv] = split1(await d.A.lua(DEF(key)));
        await rule(d, key, type, v);
        const [n, w] = split1(await d.A.lua(wrong(key, type, v, false)));
        sites += Number(n);
        if (w) bad.push(`${key}=${v}: ${w}`);
        await rule(d, key, dt, parse(dv, dt));
        const [, w2] = split1(await d.A.lua(wrong(key, type, v, true)));
        if (w2) bad.push(`${key} back at ${dv}: ${w2}`);
      }
      t.check('(1) every code site of the tweaks takes its rule\'s value and the default puts the ROM\'s own halfword back',
        (combos.length > 0 || !!PLACE.tweaksNone) && bad.length === 0, `${keys.size} rules [${[...keys].join(' ')}], ${combos.length} values, ${sites} site writes; ${bad.join('; ') || 'no mismatch'}`);
      // candy_cap is not a rule: Coop:_tune puts the level cap there while conv_candies is on
      await rule(d, 'level_cap', 'string', 'boss'); await rule(d, 'conv_candies', 'boolean', true);
      const cap = Number(await d.A.lua('return tostring(coop.client.box:u8("CAP"))'));
      const cmp = await d.A.lua(`local mem, out = coop.client.tweaks.env.mem, {}
for _, c in ipairs(require("lib.tweaks").CODE) do if c[3] == "candy_cap" then out[#out + 1] = string.format("%x", mem.read16(c[1])) end end
return table.concat(out, ",")`);
      const nCandy = Number(await d.A.lua('local n = 0; for _, c in ipairs(require("lib.tweaks").CODE) do if c[3] == "candy_cap" then n = n + 1 end end; return tostring(n)'));
      // what the sites hold for the cap and with it off: their values in lib/tweaks.lua (Emerald's cmp and bcs, an expansion hack's movs and nop)
      const [wantCmp, wantOff] = (await d.A.lua(`local on, off = {}, {}
for _, c in ipairs(require("lib.tweaks").CODE) do if c[3] == "candy_cap" then on[#on + 1] = string.format("%x", c[4][${cap}] or c[2]); off[#off + 1] = string.format("%x", c[2]) end end
return table.concat(on, ",") .. "|" .. table.concat(off, ",")`)).split('|');
      await rule(d, 'conv_candies', 'boolean', false);
      const off = await d.A.lua(`local mem, out = coop.client.tweaks.env.mem, {}
for _, c in ipairs(require("lib.tweaks").CODE) do if c[3] == "candy_cap" then out[#out + 1] = string.format("%x", mem.read16(c[1])) end end
return table.concat(out, ",")`);
      // a ROM whose data give the cap's sites no address (data/<rom>/names.lua false, with the phase that ports them) has nothing to check
      if (nCandy === 0) t.note('(1) Rare Candies of Convenience: no candy_cap site on this ROM (names.lua gives the reason and the phase)');
      else t.check('(1) Rare Candies of Convenience stop at the level cap (the compare site takes the cap) and the ROM own code is back with it off',
        cap > 0 && cmp === wantCmp && off === wantOff && wantCmp !== wantOff, `cap ${cap}: sites ${cmp} (want ${wantCmp}); off ${off} (want ${wantOff})`);
    } finally { await d.close(); }
  }

  if (want(2)) {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      await d.step(40);
      // BYTES: the patch is written over the original and removed
      const bytes = (on) => `local mem, bad, n = coop.client.tweaks.env.mem, 0, 0
for _, b in ipairs(require("lib.tweaks").BYTES) do
  n = n + 1
  local want = ${on} and b[3] or b[2]
  if mem.readRange(b[1], #want) ~= want then bad = bad + 1 end
end
return n .. "/" .. bad`;
      await rule(d, 'trade_evo', 'string', 'also'); await rule(d, 'clause_evasion', 'boolean', true);
      const on = await d.A.lua(bytes(true));
      await rule(d, 'trade_evo', 'string', 'trade'); await rule(d, 'clause_evasion', 'boolean', false);
      const off = await d.A.lua(bytes(false));
      const [n1, b1] = on.split('/').map(Number), [, b2] = off.split('/').map(Number);
      // a ROM whose data have no address for the tables they patch (gEvolutionTable, gBattleMoves: names.lua false) has none
      if (n1 === 0) t.note('(2) byte patches: none on this ROM (trade_evo and clause_evasion have no table address; names.lua gives the phase)');
      else t.check('(2) byte patches (trade evolutions as levels or stones, the evasion clause): written, then the ROM\'s bytes back',
        b1 === 0 && b2 === 0 && n1 >= 2, `${n1} patches; wrong with the rules on ${b1}, off ${b2}`);

      // DATA: every entry of the table against the original with the rule's formula ("entries/changed/wrong")
      const table = (key, type, v) => `local tws = require("lib.tweaks")
local tw, mem = coop.client.tweaks, coop.client.tweaks.env.mem
local d
for _, e in ipairs(tws.DATA) do if e[1] == "${key}" then d = e end end
if not d then return "0/0/0" end
local orig, grp = tw:_orig("${key}")
local list = tw:_addrs(d)
local gmax = {}
if grp then for i = 1, #list do gmax[grp[i]] = math.max(gmax[grp[i]] or 0, orig[i]) end end
local bad, moved, v = 0, 0, ${lit(type, v)}
-- a rule whose data entry has a value function (d[7]: trainer_ai gives { legacy } or { cats }) hands d[6] that value, not the raw rule
local val = v
if d[7] then val = d[7](setmetatable({ ["${key}"] = v }, { __index = function(_, k) if k == "ai_level" then return "original" end end }), nil, tw) end
for i, a in ipairs(list) do
  local have = d[4] == 2 and mem.read16(a) or mem.read8(a)
  local want = v == d[2] and orig[i] or d[6](orig[i], val, grp and gmax[grp[i]], i)
  if have ~= want then bad = bad + 1 end
  if have ~= orig[i] then moved = moved + 1 end
end
return #list .. "/" .. moved .. "/" .. bad`;
      for (const [key, type, v, dflt] of [['catch_mult', 'number', 150, 100], ['wild_level', 'number', 3, 0], ['trainer_ai', 'string', 'smart', 'original']]) {
        // a rule this game's data/<rom>/tweaks.lua refuses (off, with its reason) has no data entry: nothing to check
        if (!(await d.A.lua(`for _, e in ipairs(require("lib.tweaks").DATA) do if e[1] == "${key}" then return "yes" end end return "no"`)).includes('yes')) {
          t.note(`(2) data table ${key}: refused on this game (data/<rom>/tweaks.lua off)`); continue;
        }
        const before = await d.A.lua(table(key, type, dflt));
        // a game that lacks the rule has no table to check
        if (before === '0/0/0') { t.note(`(2) data table ${key}: none on this ROM (the game lacks the rule)`); continue; }
        await rule(d, key, type, v);
        const after = await d.A.lua(table(key, type, v));
        const [n, moved, bad] = after.split('/').map(Number);
        await rule(d, key, type, dflt);
        const back = await d.A.lua(table(key, type, dflt));
        t.check(`(2) data table ${key} = ${v}: every entry follows the rule's formula and the default restores the ROM's`,
          n > 20 && moved > 0 && bad === 0 && before.endsWith('/0/0') && back.endsWith('/0/0'),
          `${n} entries, ${moved} changed, ${bad} wrong; before ${before}, back ${back}`);
      }
    } finally { await d.close(); }
  }

  if (want(3)) {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      await d.step(40);
      const opt = async (e) => (await e.r8((await e.r32(A.gSaveBlock2Ptr)) + 0x15));
      const o0 = [await opt(d.A), await opt(d.B)];
      await d.A.lua('return tostring((coop.client:set_rule("own_battle_anim", "off")))');
      await d.A.lua('return tostring((coop.client:set_rule("own_text_auto", 3)))');
      await d.step(40);
      const o1 = [await opt(d.A), await opt(d.B)];
      const auto = await d.A.lua('return tostring(coop.client.screen.auto)'), autoB = await d.B.lua('return tostring(coop.client.screen.auto)');
      t.check('(3) battle animations off (battleSceneOff, SaveBlock2 options bit) and the text box that goes on by itself (3 s): only the player who chose them',
        (o1[0] & 4) === 4 && o1[1] === o0[1] && auto === '180' && autoB === 'nil', `options byte A ${o0[0]}->${o1[0]}, B ${o0[1]}->${o1[1]}; auto A ${auto}, B ${autoB}`);

      // the Repel renewal: a Repel with 3 steps left is renewed from the bag (the same kind)
      const REPEL = K.ITEM_REPEL ?? 86; // pret ITEM_REPEL (another engine's id from its data)
      const IDX = `${K.VAR_REPEL_STEP_COUNT} - require("lib.flagpolicy").VARS_START`;
      await giveItem(d.A, REPEL, 2, 'items'); // the Items pocket whichever id the game gives it
      await d.A.lua('return tostring((coop.client:set_rule("own_repel_renew", true)))');
      await d.A.lua(`coop.client.save:write_var(${IDX}, 100); return "ok"`);
      await d.step(30);
      await d.A.lua(`coop.client.save:write_var(${IDX}, 3); return "ok"`);
      const ok = await d.until(async () => Number(await d.A.lua(`return tostring(coop.client.save:var(${IDX}))`)) === 100, { max: 900 });
      const left = await bagCount(d.A, REPEL);
      t.check('(3) a Repel about to run out is renewed from the bag (steps back to 100, one Repel used)', ok >= 0 && left === 1, `renewed ${ok >= 0}, Repel left ${left}`);
    } finally { await d.close(); }
  }
  // the catch clauses read the Pokédex flags (lib/challenge.lua is off without them): a game with no Pokédex arrays yet notes it
  if (want(4) && PLACE.dexWhy) t.note(`(4) catch clauses not checked: the challenge rules need the Pokédex arrays (${PLACE.dexWhy})`);
  if (want(4) && !PLACE.dexWhy) {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      for (const g of [d.A, d.B]) await route101Done(g);
      for (const g of [d.A, d.B]) await givePokemon(g, strong(PLACE.evolve.from, [[GROWL, 40], [TACKLE, 35]])); // invented setup: a level 50 starter, so running leaves the party up
      await d.A.lua('return tostring((coop.client:set_rule("wild_pairs", 0)))');
      const G = PLACE.grass, e = d.A;
      await warpVia(e, G.group, G.map, G.x, G.y, { adv: (n) => d.step(n) });
      await d.step(60);
      const x = () => e.lua('return tostring(coop.client.box:u8("XFLAGS"))').then(Number);
      // one wild battle: the XFLAGS bit 2 once the action menu is up, then run away
      const wild = async () => {
        const leg = await encounter(d, e);
        let m = -1;
        for (let i = 0; i < 60 && m < 0; i++) { if (await menuOf(e, 0)) m = i; else await tap(d, e, KEY.A, 30); }
        const f = await x();
        const types = await e.lua(`local m = coop.client.tweaks.env.mem
local mon = m.readRange(${A.gEnemyParty}, 100)
local sp = require("lib.mon").species(mon)
local i = ${A.gSpeciesInfo ?? K.INFO_TABLE} + sp * ${K.INFO_BYTES ?? 28}
local T, base = require("lib.rules").TYPES, ${K.TYPE_BASE ?? 0}
return T[m.read8(i + 6) - base] .. "," .. T[m.read8(i + 7) - base]`);
        for (let i = 0; i < 20 && !(await menuOf(e, 0)); i++) await tap(d, e, KEY.B, 40);
        const run = await runBy(d, e, 0);
        return { leg, m, refused: (f & 4) === 4, types, run };
      };
      const ok = (r) => r.leg >= 0 && r.m >= 0 && r.run >= 0;
      const set = async (k, type, v) => { await rule(d, k, type, v); };
      let r = await wild();
      t.check('(4) clauses off: the wild Pokémon can be caught (no refusal flag)', ok(r) && !r.refused, JSON.stringify(r));
      // the check needs a wild Pokémon that is not Fire: where the grass also holds Fire ones (a game's Route 101 at 80/30
      // met one: types "fire,fire", rightly not refused) another battle, at most three more; vanilla's grass has none
      await set('mono_p1', 'string', 'fire'); r = await wild();
      for (let i = 0; i < 3 && ok(r) && r.types.split(',').includes('fire'); i++) r = await wild();
      await set('mono_p1', 'string', 'any');
      t.check('(4) mono-type Fire: a wild Pokémon that is not Fire cannot be caught', ok(r) && r.refused, JSON.stringify(r));
      await set('mono_p1', 'string', 'normal'); r = await wild(); await set('mono_p1', 'string', 'any');
      t.check('(4) mono-type Normal: a wild Pokémon with the Normal type can be caught, one without cannot', ok(r) && r.refused === !r.types.split(',').includes('normal'), JSON.stringify(r));
      await set('dupes_clause', 'boolean', true); r = await wild(); await set('dupes_clause', 'boolean', false);
      t.check('(4) dupes clause with an empty Pokédex: the Pokémon can be caught', ok(r) && !r.refused, JSON.stringify(r));
      // every species caught: the first 386 national numbers, or every bit of the game's Pokedex flags where the data size them
      // (K.DEX_BYTES: a game's Route 101 has species past 386)
      const ALL = K.DEX_BYTES ? K.DEX_BYTES * 8 : 386;
      await setDex(d.B, ALL); await set('species_clause', 'boolean', true); await d.step(120);
      r = await wild(); await set('species_clause', 'boolean', false);
      t.check('(4) species clause: a species the partner already caught cannot be caught', ok(r) && r.refused, JSON.stringify(r));
      await setDex(e, ALL); await set('dupes_clause', 'boolean', true); r = await wild(); await set('dupes_clause', 'boolean', false);
      t.check('(4) dupes clause: a species this player already caught cannot be caught', ok(r) && r.refused, JSON.stringify(r));
    } finally { await d.close(); }
  }
  if (want(5)) { // held_restore: a held item gone after a battle (here: taken off in the battle's memory) is on the Pokémon again
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      for (const g of [d.A, d.B]) await route101Done(g);
      const e = d.A, BERRY = K.ITEM_ORAN_BERRY ?? 139, M0 = PLAYER_PARTY; // Oran Berry; the Pokémon of givePokemon has personality 0 and no encryption
      await givePokemon(e, strong(PLACE.evolve.from, [[GROWL, 40], [TACKLE, 35]]));
      await givePokemon(d.B, strong(PLACE.evolve.from, [[GROWL, 40], [TACKLE, 35]]));
      // the held item: pret's Growth substructure halfword at +34 (the checksum at +28 follows it), or on a game's flat struct the low 10 bits of the word at +20
      const getItem = async () => (MON.flat ? (await e.r32(M0 + 20)) & 0x3FF : e.r16(M0 + 34));
      const setItem = async (v) => {
        if (MON.flat) { await e.w32(M0 + 20, ((await e.r32(M0 + 20)) & ~0x3FF) | v); return; }
        const old = await e.r16(M0 + 34);
        await e.w16(M0 + 34, v);
        await e.w16(M0 + 28, ((await e.r16(M0 + 28)) + v - old) & 0xffff);
      };
      await d.A.lua('return tostring((coop.client:set_rule("wild_pairs", 0)))');
      await setItem(BERRY);
      await rule(d, 'held_restore', 'boolean', true);
      await d.step(60); // the free ticks note the held item
      const G = PLACE.grass;
      await warpVia(e, G.group, G.map, G.x, G.y, { adv: (n) => d.step(n) });
      await d.step(60);
      const leg = await encounter(d, e);
      for (let i = 0; i < 60 && !(await menuOf(e, 0)); i++) await tap(d, e, KEY.A, 30);
      const inb = await getItem();
      await setItem(0);
      for (let i = 0; i < 20 && !(await menuOf(e, 0)); i++) await tap(d, e, KEY.B, 40);
      const run = await runBy(d, e, 0);
      const back = await d.until(async () => (await getItem()) === BERRY, { max: 600 });
      t.check('(5) held_restore: the item used up in a battle is back on the Pokémon in the world', leg >= 0 && run >= 0 && back >= 0, `encounter ${leg}, run ${run}, item back ${back >= 0}`);
    } finally { await d.close(); }
  }
}
