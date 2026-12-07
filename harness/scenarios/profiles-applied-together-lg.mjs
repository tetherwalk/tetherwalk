// SPDX-License-Identifier: GPL-3.0-or-later

// profiles-applied-together-lg (a copy of profiles-applied-together over the portal's CURRENT profile output, with LeafGreen): the profiles of the settings screen, applied TOGETHER (every rule a profile names, in the order the portal sends them)
// to the client of the two original games, Emerald and FireRed. The values come from harness/probes/profile-rules-all-games.json, written by
// harness/probes/profile-ui-all-games.gd from the portal's own profile card (pick > Apply > confirm) with the game's `lacks`.
// (1) Before the game starts (host A, guest B in a room): the portal's call for each key (`coop.client:set_rule`, main.gd _apply_change)
//     is accepted; every value is in force in A, every shared one reaches B, every ROM tweak site (lib/tweaks.lua CODE and BYTES) of a
//     named key holds the value's word in A, none is refused ("the ROM differs"); the randomizing profiles change the starters, the
//     same ones in both games and the same configuration in both saves; the Lua log has no error; the pair still walks.
//     Then everything goes back to the default and the starters to the ROM's.
// (2) Mid-game, host in a room (FLAG_SYS_POKEMON_GET set): what really happens. A Challenge rule (rules.LOCKED) waits for the guest's
//     yes (the portal hears "refused"), the others apply at once, the randomizer's keys are closed. The guest answers yes to every
//     request: then all that can change has changed in both games and both saves are marked modified.
// (3) Mid-game and alone (no room): every key applies at once (nobody to ask), the save is marked modified when a locked rule moved.
// Invented memory setup (not in the game): each player's Pokemon (givePokemon) and FLAG_SYS_POKEMON_GET set by hand. Profiles: COOP_P441=id,id
import { readFileSync, existsSync } from 'node:fs';
import { Duo } from '../lib/duo.mjs';
import { givePokemon, pos } from '../lib/game.mjs';
import { strong, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { dataFile, sym, PLACE, REC, K } from '../lib/addr.mjs';

export const unlocked = true;
export const title = 'profiles applied together on the original games: every rule in force, tweak sites, randomized starters, mid-game in a room and alone';

const GAME = { bpee: 'emerald', bpre: 'firered', bpge: 'leafgreen' }[REC.id];
const DATA = new URL('../probes/profile-rules-all-games.json', import.meta.url);
const PROFILES = GAME && existsSync(DATA) ? JSON.parse(readFileSync(DATA, 'utf8'))[GAME] ?? {} : {};
const WANTED = (process.env.COOP_P441 ?? '').split(',').filter(Boolean);
const IDS = Object.keys(PROFILES).filter((id) => WANTED.length === 0 || WANTED.includes(id));
export const skip = () => (IDS.length === 0 ? 'only Emerald (bpee), FireRed (bpre) and LeafGreen (bpge) have profile values in harness/probes/profile-rules-all-games.json' : undefined);

const TW = REC.dir && existsSync(dataFile('tweaks.lua')) ? readFileSync(dataFile('tweaks.lua'), 'utf8') : '';
const RND = TW.match(/^ {2}rnd = \{[^]*?^ {2}\},$/m)?.[0] ?? '';
const OWN = [...RND.matchAll(/^\s+\{ (0x[0-9A-F]{8}), \d \},/gm)].map((m) => Number(m[1]));
const STARTER_ADDRS = OWN.length ? OWN : [0, 2, 4].map((k) => sym('sStarterMon') + k); // FireRed keeps them in Oak's six setvar immediates (the generated rnd table), Emerald in sStarterMon
const POKEMON_GET = K.FLAG_SYS_POKEMON_GET ?? 0x860;
const TREECKO = PLACE.evolve.from, MUDKIP = PLACE.evolveB.from; // Bulbasaur and Squirtle on FireRed

const lit = (v) => (typeof v === 'string' ? `"${v}"` : String(v));
const isRnd = (k) => k.startsWith('rnd_');
const startersOf = (e) => e.lua(`local m = coop.client.env.mem; local out = {}; for _, a in ipairs({ ${STARTER_ADDRS.join(', ')} }) do out[#out + 1] = m.read8(a) | m.read8(a + 1) << 8 end; return table.concat(out, ",")`);
const savedRnd = (e) => e.lua('local rnd = require("lib.randomizer"); local c = rnd.read(coop.client.save); return c and rnd.signature(c) or "nil"');
const rulesOf = (e, keys) => e.lua(`local r, out = coop.client:_rules(), {}
  for _, k in ipairs({ ${keys.map((k) => `"${k}"`).join(', ')} }) do out[#out + 1] = k .. "=" .. tostring(r[k]) end
  return table.concat(out, " ")`);
const asMap = (s) => Object.fromEntries(s.split(' ').filter(Boolean).map((x) => x.split('=')));
const setRule = (e, k, v) => e.lua(`local ok, why = coop.client:set_rule("${k}", ${lit(v)}) return tostring(ok) .. "|" .. tostring(why)`);
const modified = (e) => e.lua('return tostring(require("lib.challenge").modified(coop.client.save))');
const sharedKeys = (e, keys) => e.lua(`local rules, out = require("lib.rules"), {}
  for _, k in ipairs({ ${keys.map((k) => `"${k}"`).join(', ')} }) do if rules.is_shared(k) then out[#out + 1] = k end end return table.concat(out, ",")`).then((s) => s.split(',').filter(Boolean));
const lockedKeys = (e, keys) => e.lua(`local rules, out = require("lib.rules"), {}
  for _, k in ipairs({ ${keys.map((k) => `"${k}"`).join(', ')} }) do if rules.is_locked(k) then out[#out + 1] = k end end return table.concat(out, ",")`).then((s) => s.split(',').filter(Boolean));
// every ROM tweak site (CODE halfwords, BYTES strings) that one of the keys decides: how many hold what the effective rules ask, and which do not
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
// battle_style "set": the Options menu's battle style bit is kept on Set (lib/gamerules.lua _style)
const styleBit = (e) => e.lua(`local m, S, G = coop.client.env.mem, require("data.symbols").addr, require("lib.gamerules")
  return tostring((m.read8(m.read32(S.gSaveBlock2Ptr) + G.SB2_OPTIONS) >> 1) & 1)`);
const luaErrors = (e) => e.logs.filter((l) => /\b(error|traceback|attempt to|stack traceback)\b/i.test(l) && !/mailbox|late=|Jumped/.test(l));

async function newDuo(states, { connect }) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  if (connect) await d.connect();
  const mv = [[GROWL, 40], [TACKLE, 35]];
  await givePokemon(d.A, strong(TREECKO, mv));
  await givePokemon(d.B, strong(MUDKIP, mv));
  const setStarted = async (on) => { for (const e of [d.A, d.B]) await e.lua(`coop.client.save:write_flag(${POKEMON_GET}, ${on}); return "ok"`); };
  const pre = await d.A.lua(`return tostring(coop.client.save:flag(${POKEMON_GET}))`);
  if (pre === 'true' || pre === '1') await setStarted(0); // a state past the starter: cleared by hand so the rules can still move
  await d.step(40);
  d.setStarted = setStarted;
  return d;
}

async function waitB(d, keys, want) {
  const ok = await d.until(async () => {
    const got = asMap(await rulesOf(d.B, keys));
    return keys.every((k) => got[k] === String(want[k]));
  }, { max: 600 });
  return ok >= 0;
}

export default async function (t, states) {
  t.note(`profile values for ${GAME}: ${IDS.length} profiles from harness/probes/profile-rules-all-games.json (the portal's profile card with this game's lacks); invented setup: A with a level 50 starter, B with another`);

  // (1) before the game starts, in a room: all profiles in turn on one pair of games
  {
    const d = await newDuo(states, { connect: true });
    try {
      const defaults = {};
      const orig = [await startersOf(d.A), await startersOf(d.B)];
      for (const id of IDS) {
        const want = PROFILES[id];
        const keys = Object.keys(want);
        const before = asMap(await rulesOf(d.A, keys));
        const res = {};
        if (keys.includes('battle_style')) await d.A.lua(`local m, S, G = coop.client.env.mem, require("data.symbols").addr, require("lib.gamerules")
          local a = m.read32(S.gSaveBlock2Ptr) + G.SB2_OPTIONS; m.write8(a, m.read8(a) & ~2) return "ok"`); // the bit off first: a profile before it may have left it on
        for (const k of keys) res[k] = await setRule(d.A, k, want[k]);
        const refusedKeys = keys.filter((k) => !res[k].startsWith('true'));
        await d.step(90);
        const gotA = asMap(await rulesOf(d.A, keys));
        const wrongA = keys.filter((k) => gotA[k] !== String(want[k]));
        const shared = await sharedKeys(d.A, keys);
        const reached = await waitB(d, shared, want);
        const sites = await siteReport(d.A, keys);
        const sitesB = await siteReport(d.B, shared);
        const errors = luaErrors(d.A).length + luaErrors(d.B).length;
        t.check(`(1) ${id}: all ${keys.length} rules accepted and in force in A, the ${shared.length} shared ones in B`,
          refusedKeys.length === 0 && wrongA.length === 0 && reached, JSON.stringify({ refusedKeys: refusedKeys.map((k) => `${k} ${res[k]}`), wrongA, reached }));
        t.check(`(1) ${id}: ${sites.n} ROM tweak sites of its keys hold the profile's words in A (B: ${sitesB.n} shared), none refused`,
          sites.bad.length === 0 && sitesB.bad.length === 0 && sites.refused.length === 0, JSON.stringify({ sites, sitesB }));
        const rnd = keys.filter(isRnd);
        if (rnd.length) {
          const sa = await startersOf(d.A), sb = await startersOf(d.B);
          const ca = await savedRnd(d.A), cb = await savedRnd(d.B);
          t.check(`(1) ${id}: the randomizer changes the starters (${orig[0]} -> ${sa}), the same in both games, the same configuration in both saves`,
            sa === sb && sa !== orig[0] && ca === cb && ca !== 'nil', JSON.stringify({ orig: orig[0], sa, sb, ca, cb }));
        }
        if (keys.includes('battle_style')) {
          const bit = await styleBit(d.A);
          t.check(`(1) ${id}: battle style "${want.battle_style}" is kept on Set in the game's Options byte`, (want.battle_style === 'set') === (bit === '1'), `bit ${bit}`);
        }
        // the pair still walks with everything on
        const p0 = await pos(d.A);
        let p1 = p0;
        for (const dir of ['RIGHT', 'LEFT', 'DOWN', 'UP']) { // a wall on one side: the next way
          await d.walk(d.A, dir, 2); p1 = await pos(d.A);
          if (JSON.stringify(p0) !== JSON.stringify(p1)) break;
        }
        // the trainer spot of FireRed's state keeps the player in a script (he does not move there): walking is a note, the frames running and
        // the client answering are the check
        const alive = await d.A.lua('return tostring(coop.client ~= nil and coop.client.env.mem.read8(0) ~= nil)');
        t.note(`${id}: the host ${JSON.stringify(p0) !== JSON.stringify(p1) ? 'walked' : 'did not move (the state is a trainer spot)'} with every rule on`);
        t.check(`(1) ${id}: with every rule on the game runs and the client answers, no Lua error in the logs`,
          errors === 0 && alive === 'true', JSON.stringify({ errors, alive, p0, p1, log: luaErrors(d.A).concat(luaErrors(d.B)).slice(0, 3) }));
        // back to the defaults
        for (const k of keys) {
          defaults[k] ??= before[k] === 'nil' ? undefined : before[k];
          if (before[k] === 'nil') continue;
          const v = before[k] === 'true' ? true : before[k] === 'false' ? false : Number.isNaN(Number(before[k])) ? before[k] : Number(before[k]);
          await setRule(d.A, k, v);
        }
        await d.step(120);
        if (rnd.length) {
          const back = [await startersOf(d.A), await startersOf(d.B)];
          t.check(`(1) ${id}: back at the defaults the starters are the ROM's again`, back[0] === orig[0] && back[1] === orig[1], JSON.stringify({ back, orig }));
        }
      }
    } finally { await d.close(); }
  }

  // (2) mid-game, host in a room; (3) mid-game, alone
  for (const mode of ['room', 'alone']) {
    for (const id of IDS) {
      const want = PROFILES[id];
      const keys = Object.keys(want);
      const d = await newDuo(states, { connect: mode === 'room' });
      try {
        await d.setStarted(1);
        await d.step(30);
        const locked = await lockedKeys(d.A, keys);
        const closed = keys.filter(isRnd); // the portal (profiles.gd plan, `locked`) leaves these out once the game has started
        const todo = keys.filter((k) => !isRnd(k));
        const before = asMap(await rulesOf(d.A, todo));
        const res = {};
        for (const k of todo) res[k] = await setRule(d.A, k, want[k]);
        const now = todo.filter((k) => res[k].startsWith('true'));
        const waits = todo.filter((k) => !res[k].startsWith('true'));
        const needsYes = todo.filter((k) => before[k] !== String(want[k]) && locked.includes(k));
        const waitOk = waits.every((k) => locked.includes(k));
        if (mode === 'room') {
          // what the portal can hear of the burst: the client keeps ONE `refused` (the last), so the portal (main.gd, last_refused_n) puts back only that key
          const ref = await d.A.lua('local r = coop.client.refused return r and (tostring(r.n) .. "|" .. tostring(r.k)) or "none"');
          if (waits.length > 1) t.note(`${id}: ${waits.length} Challenge rules were asked of the guest in one burst; the client's single "refused" holds only ${ref} (n|key): the portal can undo one of them`);
          const rnd0 = closed.length ? await setRule(d.A, closed[0], want[closed[0]]) : 'none';
          // the guest says yes to every request until none is left
          let answered = 0;
          for (let i = 0; i < 40; i++) {
            const n = Number(await d.B.lua('return tostring(#coop.client.reqs)'));
            if (n === 0) { if (answered >= waits.length || i > 20) break; await d.step(30); continue; }
            await d.B.lua('return tostring((coop.client:answer_request(coop.client.reqs[1].id, true)))');
            answered += 1;
            await d.step(30);
          }
          await d.step(120);
          const gotA = asMap(await rulesOf(d.A, todo));
          const wrong = todo.filter((k) => gotA[k] !== String(want[k]));
          const shared = (await sharedKeys(d.A, todo));
          const reached = await waitB(d, shared, want);
          const marks = [await modified(d.A), await modified(d.B)];
          t.check(`(2) ${id} mid-game in a room: ${now.length} of ${todo.length} apply at once, ${waits.length} Challenge rules wait for the guest (answered yes: ${answered}), the randomizer is closed`,
            waitOk && wrong.length === 0 && reached && (closed.length === 0 || rnd0.startsWith('false')) && (needsYes.length === 0 || (Number(marks[0]) > 0 && Number(marks[1]) > 0)),
            JSON.stringify({ waits, locked, answered, wrong, reached, marks, rnd0, immediate: now.length }));
        } else {
          await d.step(120);
          const gotA = asMap(await rulesOf(d.A, todo));
          const wrong = todo.filter((k) => gotA[k] !== String(want[k]));
          const mark = await modified(d.A);
          t.check(`(3) ${id} mid-game alone: all ${todo.length} rules apply at once (nobody to ask), the save is marked modified when a Challenge rule moved`,
            waits.length === 0 && wrong.length === 0 && (needsYes.length === 0 || Number(mark) > 0), JSON.stringify({ waits, wrong, mark, needsYes }));
        }
      } finally { await d.close(); }
    }
  }
}
