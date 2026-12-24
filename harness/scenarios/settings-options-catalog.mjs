// SPDX-License-Identifier: GPL-3.0-or-later

// settings-options-catalog: every option the settings screen OFFERS, through the portal's own call. harness/probes/settings-catalog.json (written by
// harness/probes/settings-catalog.gd from the portal's Settings with the game family's `lacks`) holds, for each offered key and each other value
// a player can pick, the exact Lua the portal sends: Portal.rules_call (`coop.client.pair.rules = {...}`) and Portal.options_call
// (`coop.client.options = {...}`). This scenario runs those strings as they are, on the real game, and checks the effect each one has.
// (1) rules: every alternative value of every rule, one at a time, host A in a room with guest B before the game starts. The portal's string
//     is run in A; the value is in force in A, a shared one reaches B, every ROM tweak site of the key holds the value's word in A, none is
//     refused, the Lua log has no error. Then the portal's call for the defaults puts everything back.
// (2) convenience: the portal's options table for repel, heal, PC from anywhere and candies; the rule each one drives is on in A and the save is
//     NOT flagged (convenience is not a cheat); free mode is in force.
// (3) cheats: the three cheats (rare candies, money, guaranteed fleeing) in turn: nothing happens (and the save is not flagged) with an
//     empty cheats table; with one set, the save is flagged, the cheat log in the save names the kind, the effect is in A (candies and Balls
//     topped up, money at 999,999, the flee rule), the other cheats stay off.
// Invented setup (not in the game): FLAG_SYS_POKEMON_GET cleared so every rule can still move, one level 50 Pokemon each.
// Run: the effects of the same mechanisms in play are convenience-features/cheat-mode-effects (convenience, cheats), settings-behaviour-probes/rules-change-battles/wild-exp-money-settings/items-dex-difficulty-settings/qol-challenge-settings (the rules). Radical Red: its record
// lacks some keys, so its catalog is smaller. Keys: COOP_P440=key,key narrows the run.
import { readFileSync, existsSync } from 'node:fs';
import { Duo } from '../lib/duo.mjs';
import { givePokemon } from '../lib/game.mjs';
import { strong, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { PLACE, REC, K } from '../lib/addr.mjs';

export const unlocked = true;
export const title = 'the portal\'s own calls for every offered option: rules, convenience, free mode and the three cheats, with the effect in force';

const CAT = JSON.parse(readFileSync(new URL('../probes/settings-catalog.json', import.meta.url), 'utf8'));
const FAM = CAT[REC.id];
const WANTED = (process.env.COOP_P440 ?? '').split(',').filter(Boolean);
const KEYS = FAM ? Object.keys(FAM.keys).filter((k) => WANTED.length === 0 || WANTED.includes(k)) : [];
export const skip = () => (KEYS.length === 0 ? `no catalog for ${REC.id} in harness/probes/settings-catalog.json` : undefined);

const POKEMON_GET = K.FLAG_SYS_POKEMON_GET ?? 0x860;
const FROM_A = PLACE.evolve.from, FROM_B = PLACE.evolveB.from;
const rulesOf = (e, keys) => e.lua(`local r, out = coop.client:_rules(), {}
  for _, k in ipairs({ ${keys.map((k) => `"${k}"`).join(', ')} }) do out[#out + 1] = k .. "=" .. tostring(r[k]) end
  return table.concat(out, " ")`);
const asMap = (s) => Object.fromEntries(s.split(' ').filter(Boolean).map((x) => x.split('=')));
const sharedKeys = (e, keys) => e.lua(`local rules, out = require("lib.rules"), {}
  for _, k in ipairs({ ${keys.map((k) => `"${k}"`).join(', ')} }) do if rules.is_shared(k) then out[#out + 1] = k end end return table.concat(out, ",")`).then((s) => s.split(',').filter(Boolean));
// every ROM tweak site that one of the keys decides: how many hold what the effective rules ask, and which do not (as profiles-applied-together-lg)
const siteReport = (e, keys) => e.lua(`local m, r, tw = coop.client.env.mem, coop.client:_rules(), require("lib.tweaks")
  local keys = {}; for _, k in ipairs({ ${keys.map((k) => `"${k}"`).join(', ')} }) do keys[k] = true end
  local n, bad = 0, {}
  for _, c in ipairs(tw.CODE) do
    local addr, orig, key, map, also = c[1], c[2], c[3], c[4], c[5]
    if keys[key] or (also and keys[also[1]]) then
      n = n + 1
      local want = also and also[2][r[also[1]]] or map[r[key]] or orig
      if m.read16(addr) ~= want then bad[#bad + 1] = string.format("%s@%x %x~=%x", key, addr, m.read16(addr), want) end
    end
  end
  for _, b in ipairs(tw.BYTES) do
    if keys[b[4]] then
      n = n + 1
      local want = r[b[4]] == b[5] and b[3] or b[2]
      if m.readRange(b[1], #b[2]) ~= want then bad[#bad + 1] = b[4] .. "@" .. string.format("%x", b[1]) end
    end
  end
  local refused = {}; for k in pairs(coop.client.tweaks.refused or {}) do refused[#refused + 1] = k end
  table.sort(refused)
  return n .. "|" .. table.concat(bad, ",") .. "|" .. table.concat(refused, ",")`).then((s) => { const [n, bad, refused] = s.split('|'); return { n: Number(n), bad: bad ? bad.split(',') : [], refused: refused ? refused.split(',') : [] }; });
const luaErrors = (e) => e.logs.filter((l) => /\b(error|traceback|attempt to|stack traceback)\b/i.test(l) && !/mailbox|late=|Jumped/.test(l));
const flagged = (e) => e.lua('return tostring(require("lib.cheats").on(coop.client.save))');
const logUsed = (e) => e.lua('return table.concat(coop.client:cheat_status().used, ",")');
const money = (e) => e.lua('return tostring(coop.client.save:money())');

async function newDuo(states) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  await d.connect();
  const mv = [[GROWL, 40], [TACKLE, 35]];
  await givePokemon(d.A, strong(FROM_A, mv));
  await givePokemon(d.B, strong(FROM_B, mv));
  for (const e of [d.A, d.B]) await e.lua(`coop.client.save:write_flag(${POKEMON_GET}, 0); return "ok"`);
  await d.step(40);
  return d;
}

export default async function (t, states) {
  const keys = KEYS;
  const ruleAlts = [], optAlts = [];
  for (const k of keys) for (const a of FAM.keys[k].alts) {
    if (Object.keys(a.rules).length) ruleAlts.push({ key: k, ...a });
    if (Object.keys(a.convenience).length || Object.keys(a.cheats).length || a.free_mode !== undefined) optAlts.push({ key: k, ...a });
  }
  t.note(`${REC.id}: ${keys.length} offered keys, ${ruleAlts.length} rule values and ${optAlts.length} option values from harness/probes/settings-catalog.json (the portal's calls); invented setup: FLAG_SYS_POKEMON_GET cleared`);
  const d = await newDuo(states);
  try {
    // (1) rules
    const defaults = {};
    const bad = [];
    let nsites = 0, nshared = 0, nvalues = 0;
    for (const a of ruleAlts) {
      const want = a.rules, ks = Object.keys(want);
      const before = asMap(await rulesOf(d.A, ks));
      for (const k of ks) defaults[k] ??= before[k];
      await d.A.lua(a.rules_call);
      await d.step(40);
      const gotA = asMap(await rulesOf(d.A, ks));
      const wrongA = ks.filter((k) => gotA[k] !== String(want[k]));
      const shared = await sharedKeys(d.A, ks);
      let wrongB = [];
      if (shared.length) {
        await d.until(async () => { const g = asMap(await rulesOf(d.B, shared)); return shared.every((k) => g[k] === String(want[k])); }, { max: 400 });
        const gotB = asMap(await rulesOf(d.B, shared));
        wrongB = shared.filter((k) => gotB[k] !== String(want[k]));
      }
      const sites = await siteReport(d.A, ks);
      nsites += sites.n; nshared += shared.length; nvalues++;
      if (wrongA.length || wrongB.length || sites.bad.length || sites.refused.length) bad.push({ key: a.key, value: a.value, wrongA, wrongB, sites: sites.bad, refused: sites.refused });
      await d.A.lua('coop.client.pair.rules = {}'); // the portal's call for the defaults
      await d.step(25);
    }
    const errs = luaErrors(d.A).length + luaErrors(d.B).length;
    t.check(`(1) the portal's rules_call for each of ${nvalues} values: in force in A, the shared ones in B (${nshared} checks), ${nsites} ROM tweak sites hold the value's word, none refused, no Lua error`,
      bad.length === 0 && errs === 0, JSON.stringify({ bad: bad.slice(0, 8), more: Math.max(0, bad.length - 8), errs, log: luaErrors(d.A).concat(luaErrors(d.B)).slice(0, 3) }));
    const dk = Object.keys(defaults);
    const now = asMap(await rulesOf(d.A, dk));
    const moved = dk.filter((k) => now[k] !== defaults[k]);
    t.check('(1) the portal\'s call for the defaults puts every rule back', moved.length === 0, `${dk.length} keys touched, not back: ${moved.slice(0, 8).map((k) => `${k}=${now[k]} (was ${defaults[k]})`).join(', ')}`);

    // (2) convenience and free mode
    const CONV = { repel: 'conv_repel', heal: 'conv_heal', pc: 'conv_pc', candies: 'conv_candies' };
    const none = 'coop.client.options = { convenience = {  }, cheats = {  }, free_mode = false }';
    for (const a of optAlts.filter((x) => Object.keys(x.convenience).length || x.free_mode !== undefined)) {
      const ck = Object.keys(a.convenience);
      const wantRules = ck.map((k) => CONV[k]).concat(a.free_mode ? ['free_mode'] : []);
      await d.A.lua(a.options_call);
      await d.step(60);
      const got = asMap(await rulesOf(d.A, wantRules));
      const fl = await flagged(d.A);
      t.check(`(2) options ${JSON.stringify({ convenience: a.convenience, free_mode: a.free_mode })}: ${wantRules.join(', ')} on in A, the save is not flagged`,
        wantRules.every((k) => got[k] === 'true') && fl === 'false', JSON.stringify({ got, flagged: fl }));
      await d.A.lua(none);
      await d.step(60);
      const off = asMap(await rulesOf(d.A, wantRules));
      t.check(`(2) the empty table puts ${wantRules.join(', ')} back off`, wantRules.every((k) => off[k] === 'false'), JSON.stringify(off));
    }

    // (3) cheats
    const CH = { rare_candies: 'cheat_candies', flee: 'cheat_flee', money: 'money' };
    await d.A.lua('coop.client.options = { convenience = {  }, cheats = {  }, free_mode = false }');
    await d.step(60);
    t.check('(3) an empty cheats table: cheat mode is off, the save is not flagged, nothing used', (await flagged(d.A)) === 'false' && (await logUsed(d.A)) === '', `flagged ${await flagged(d.A)}, used "${await logUsed(d.A)}"`);
    const m0 = await money(d.A);
    for (const a of optAlts.filter((x) => Object.keys(x.cheats).length)) {
      const ck = Object.keys(a.cheats)[0];
      await d.A.lua(a.options_call);
      await d.step(150);
      const fl = await flagged(d.A);
      const used = await logUsed(d.A);
      if (ck === 'money') {
        t.check('(3) cheat money through the portal: the save is flagged, the log names money, the money is 999,999', fl === 'true' && /money/.test(used) && (await money(d.A)) === '999999', `flagged ${fl}, used "${used}", money ${m0} -> ${await money(d.A)}`);
      } else {
        const rk = CH[ck];
        const got = asMap(await rulesOf(d.A, [rk]));
        t.check(`(3) cheat ${ck} through the portal: the save is flagged, ${rk} is on, the log names ${ck === 'rare_candies' ? 'candies' : ck}`,
          fl === 'true' && got[rk] === 'true' && used.includes(ck === 'rare_candies' ? 'candies' : ck), JSON.stringify({ flagged: fl, got, used }));
      }
    }
    await d.step(200);
    const cheated = optAlts.some((x) => Object.keys(x.cheats).length); // COOP_P440 may leave no cheat in the run: then B stays clean
    const fb = await flagged(d.B);
    t.check(cheated ? '(3) the cheat mark reaches B\'s save too' : '(3) no cheat in this run: B\'s save is not flagged', fb === String(cheated), `B ${fb}`);
  } finally { await d.close(); }
}
