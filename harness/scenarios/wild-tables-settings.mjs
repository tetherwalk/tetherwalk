// SPDX-License-Identifier: GPL-3.0-or-later

// wild-tables-settings: wild_even and wild_level proven by native wild encounters. (1) wild_even: the Pokemon met on the
// grass spot's route fit the vanilla slot shares with the option off and equal shares with it on (a log-likelihood ratio of
// 1000 to 1 either way, plus a chi-square fit at p > 0.001). (2) wild_level: every Pokemon met is its slot's level plus the
// setting, clamped to 1-100 (the control: 0 gives the route's own levels); (3) a static encounter keeps its own level.
// The host's game in a room, the partner staying in the home town (another map: every battle is A's own). Each sample reloads one state with the player in the grass and writes a fixed RNG seed,
// so a run repeats; the game then walks into its own encounter.
// Invented memory setup (it does not exist in the game): a party, the RNG seed, in (2) the route's table levels raised to 95
// to reach the upper clamp, and in (3) the party beside the legendary.
// (4) catch_mult: the same throws (same RNG seeds) of a Poke Ball at a wild Pokemon at 1 HP catch more with 150 and more
// again with 200; a catch rate the setting would take past 255 stays at 255 (invented: the enemy's species and HP).
// (4b) catch_min (a room rule): both games' catch-rate bytes are max(floor, original x catch_mult), at most 255, a 3-rate
// species can be caught more often with the floor at 255, and both off put the original bytes back.
// Single sections: COOP_WT=1,2,3,4
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, MON, BM, givePokemon, warpVia, setFlag, setVar, partyMon, inOverworld, holdFrames, runScript, bagAt } from '../lib/game.mjs';
import { route101Done } from './wild-pair-battle.mjs';
import { throwBall, menuOf } from './wild-pair-catch-one-rule.mjs';
import { bothAt } from './shared-hm-tm-key-items.mjs';
import { PLACE, REC, K, sym } from '../lib/addr.mjs';

export const unlocked = true;
export const title = 'wild_even, wild_level and catch_mult against native encounters; a static encounter keeps its level';

const want = (n) => !process.env.COOP_WT || process.env.COOP_WT.split(',').includes(String(n));
const lacks = (k) => REC.lacks.includes(k);
const SHARES = [20, 20, 10, 10, 10, 10, 5, 5, 4, 4, 1, 1];
const N_EVEN = 200, N_LEVEL = 24;
const clamp = (v) => Math.max(1, Math.min(100, v));
export const setRule = async (e, k, v) => {
  const lit = typeof v === 'string' ? `"${v}"` : String(v);
  const ok = await e.lua(`return tostring((coop.client:set_rule("${k}", ${lit}, true)))`);
  if (ok !== 'true') throw new Error(`rule ${k} = ${v}: ${ok}`);
  await e.frames(24);
};

// The land slots of the grass spot's map, one list per wild header table of this ROM: [{ at, min, max, species }]
export async function landTables(e) {
  const s = await e.lua(`local T, m = require("lib.tweaks"), coop.client.env.mem
    local heads, out = { T.WILD_HEADERS }, {}
    for _, h in ipairs(T.WILD_MORE) do heads[#heads + 1] = h end
    for _, h in ipairs(heads) do
      for _ = 1, 400 do
        if m.read8(h) == 0xFF then break end
        if m.read8(h) == ${PLACE.grass.group} and m.read8(h + 1) == ${PLACE.grass.map} then
          local info = m.read32(h + T.WILD_AT[1])
          if info >= require("lib.rom").START then
            local list, row = m.read32(info + 4), {}
            for i = 0, 11 do
              local a = list + i * 4
              row[#row + 1] = a .. ":" .. m.read8(a) .. ":" .. m.read8(a + 1) .. ":" .. (m.read8(a + 2) + 256 * m.read8(a + 3))
            end
            out[#out + 1] = table.concat(row, ",")
          end
        end
        h = h + T.WILD_BYTES
      end
    end
    return table.concat(out, ";")`);
  return parse(s);
}

// A game whose encounters do not come from those headers (none of the species met is in them): every 12-slot list in the ROM
// whose species are exactly the ones met
export async function scanTables(e, species) {
  const s = await e.lua(`local rom, m = require("lib.rom"), coop.client.env.mem
    local want, out, n = {}, {}, ${species.length}
    for _, x in ipairs({ ${species.join(',')} }) do want[x] = true end
    for at = rom.START, rom.END - 52, 4 do
      if want[m.read16(at + 2)] then
        local row, seen, got, i = {}, {}, 0, 0
        while i < 12 do
          local a = at + i * 4
          local sp = m.read16(a + 2)
          local lo, hi = m.read8(a), m.read8(a + 1)
          if not want[sp] or lo < 1 or hi < lo or hi > 100 then break end
          if not seen[sp] then seen[sp] = true; got = got + 1 end
          row[#row + 1] = a .. ":" .. lo .. ":" .. hi .. ":" .. sp
          i = i + 1
        end
        if i == 12 and got == n then out[#out + 1] = table.concat(row, ",") end
      end
    end
    return table.concat(out, ";")`);
  return parse(s);
}
const parse = (s) => s.split(';').filter(Boolean).map((t) => t.split(',').map((x) => {
  const [at, min, max, species] = x.split(':').map(Number);
  return { at, min, max, species };
}));

// The host in the grass of the spot, and a saved state there: sample(i) meets the i-th wild Pokemon from it
export async function grassSpot(states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const e = d.A, G = PLACE.grass, dir = mkdtempSync(join(tmpdir(), 'wild-tables-')), state = join(dir, 'grass.state');
  const level = A.gEnemyParty + MON.level;
  await givePokemon(e, { level: 5, hp: 100, stat: 50 });
  await d.connect(); // the mod goes into a game when it joins a room; the partner stays in the home town
  await route101Done(e);
  await warpVia(e, G.group, G.map, G.x, G.y, { adv: (n) => d.step(n) });
  await d.step(60);
  const save = () => e.save(state);
  await save();
  // a rule set on the field, then the state retaken (the last sample left the game in a battle)
  const apply = async (k, v) => { await e.load(state); await setRule(e, k, v); await save(); };
  const sample = async (i) => {
    await e.load(state);
    await e.w32(sym('gRngValue'), (Math.imul(i + 1, 0x9E3779B1) ^ 0x5EED) >>> 0);
    await e.w8(level, 0);
    for (let leg = 0, f = 0; f < 12000; leg++) {
      await d.B.frames(4); // the partner answers: a silent one is a lost connection after ten seconds, and this game waits
      await e.keys(leg % 2 ? KEY.LEFT : KEY.RIGHT);
      for (let used = 0; used < holdFrames(4); used += 8, f += 8) {
        await e.frames(8);
        if ((await e.r8(level)) !== 0) {
          await e.keys(0);
          await e.frames(8); // the rest of CreateMon
          const m = await partyMon(e, 0, A.gEnemyParty);
          return { species: m.species, level: m.level };
        }
      }
    }
    throw new Error(`sample ${i}: no wild encounter`);
  };
  return { d, e, state, apply, sample, close: async () => { rmSync(dir, { recursive: true, force: true }); await d.close(); } };
}

// ---- (1) wild_even --------------------------------------------------------------------------------------------------
// The chance of each (species, level) under the given slot weights
function model(table, weights) {
  const p = new Map(), total = weights.reduce((a, b) => a + b, 0);
  table.forEach((s, i) => {
    for (let l = s.min; l <= s.max; l++) {
      const k = `${s.species}:${l}`;
      p.set(k, (p.get(k) ?? 0) + weights[i] / total / (s.max - s.min + 1));
    }
  });
  return p;
}
const llr = (seen, p, q) => seen.reduce((s, k) => s + Math.log((p.get(k) ?? 1e-9) / (q.get(k) ?? 1e-9)), 0);
// chi-square of the samples against p, and its 0.999 quantile (Wilson-Hilferty)
function fit(seen, p) {
  let x = 0;
  for (const [k, pk] of p) {
    const got = seen.filter((s) => s === k).length, exp = pk * seen.length;
    x += (got - exp) ** 2 / exp;
  }
  const df = p.size - 1, limit = df * (1 - 2 / (9 * df) + 3.09 * Math.sqrt(2 / (9 * df))) ** 3;
  return { x, limit, ok: x <= limit && seen.every((k) => p.has(k)) };
}
async function evenSection(t, states) {
  const g = await grassSpot(states);
  try {
    let tables = await landTables(g.e);
    const met = async () => {
      const out = [];
      for (let i = 0; i < N_EVEN; i++) { const s = await g.sample(i); out.push(`${s.species}:${s.level}`); }
      return out;
    };
    const off = await met();
    const species = [...new Set(off.map((k) => Number(k.split(':')[0])))];
    if (!species.every((x) => tables.some((tb) => tb.some((r) => r.species === x)))) {
      tables = await scanTables(g.e, species);
      t.note(`(1) the route's table is not in the wild headers: ${tables.length} list(s) in the ROM have exactly the species met`);
      if (!tables.length) throw new Error(`no table with species ${species.join(',')}`);
    }
    // the table the game is using now (a ROM with several, by time of day): the one the control fits best
    const best = tables.map((tb) => ({ v: model(tb, SHARES), q: model(tb, Array(12).fill(1)) }))
      .sort((a, b) => llr(off, b.v, a.v))[0];
    await g.apply('wild_even', true);
    const on = await met();
    const count = (s) => [...new Set(s)].sort().map((k) => `${k}x${s.filter((x) => x === k).length}`).join(' ');
    for (const [name, seen, own, other] of [['off (default), the vanilla shares', off, best.v, best.q], ['on, equal shares', on, best.q, best.v]]) {
      const r = llr(seen, own, other), f = fit(seen, own);
      t.check(`(1) wild_even ${name}: ${N_EVEN} encounters (species:level) fit them and not the others`, r > Math.log(1000) && f.ok,
        `log ratio ${r.toFixed(1)} (needs > ${Math.log(1000).toFixed(1)}), chi-square ${f.x.toFixed(1)} of ${f.limit.toFixed(1)}; ${count(seen)}`);
    }
  } finally { await g.close(); }
}

// ---- (2) wild_level -------------------------------------------------------------------------------------------------
async function levels(g, tables, v) {
  if (v !== null) await g.apply('wild_level', v);
  const seen = [], bad = [];
  for (let i = 0; i < N_LEVEL; i++) {
    const s = await g.sample(i);
    seen.push(s.level);
    const fits = tables.some((tb) => tb.some((r) => r.species === s.species && s.level >= clamp(r.min + (v ?? 0)) && s.level <= clamp(r.max + (v ?? 0))));
    if (!fits) bad.push(`${s.species}:${s.level}`);
  }
  return { bad, text: `levels ${[...new Set(seen)].sort((a, b) => a - b).join(',')}${bad.length ? `; outside: ${bad.join(' ')}` : ''}`, seen };
}
async function levelSection(t, states) {
  let g = await grassSpot(states);
  try {
    const tables = await landTables(g.e);
    const top = Math.max(...tables.flat().map((r) => r.max));
    const off = await levels(g, tables, null);
    t.check('(2) wild_level 0 (default): every wild Pokemon has its slot\'s level', off.bad.length === 0, off.text);
    const up = await levels(g, tables, 10);
    t.check('(2) wild_level +10: every one is 10 levels higher', up.bad.length === 0 && Math.min(...up.seen) > top, `${up.text}; the route's highest ${top}`);
    const down = await levels(g, tables, -5);
    t.check('(2) wild_level -5: every one is 5 levels lower, never under 1', down.bad.length === 0 && Math.min(...down.seen) === 1, down.text);
  } finally { await g.close(); }
  // the upper clamp, on a game where nothing has been changed yet (the mod keeps the originals at the first change)
  g = await grassSpot(states);
  try {
    const tables = await landTables(g.e);
    for (const r of tables.flat()) {
      await g.e.lua(`local rom = require("lib.rom")
        for i = 0, 1 do coop.client.tweaks.env.rom_write8(${r.at} - rom.START + i, 95) end return "ok"`);
      r.min = r.max = 95;
    }
    const top = await levels(g, tables, 10);
    t.check('(2) wild_level +10 on a table of level 95 (invented): 100, never more', top.bad.length === 0 && top.seen.every((l) => l === 100), top.text);
  } finally { await g.close(); }
}

// ---- (3) a static encounter keeps its level -------------------------------------------------------------------------
async function staticSection(t, states) {
  const L = PLACE.legendary;
  if (!L || PLACE.legendaryWhy) { t.note(`(3) no static encounter place on this game: ${PLACE.legendaryWhy ?? 'none named'}`); return; }
  const lead = { species: 283, level: 100, exp: 1059860, hp: 999, stat: 999, moves: [[57, 15]], ...L.lead };
  const met = async (v) => {
    const d = await bothAt(states, L.group, L.map, L.a, L.b, async (x) => {
      for (const e of [x.A, x.B]) {
        await givePokemon(e, lead);
        await setFlag(e, K.FLAG_BADGE08_GET);
        await setVar(e, K.VAR_REPEL_STEP_COUNT - 0x4000, 250);
      }
    });
    try {
      if (v) await d.A.lua(`return tostring((coop.client:set_rule("wild_level", ${v}, true)))`);
      await d.step(120);
      await d.A.w8(A.gEnemyParty + MON.level, 0);
      await d.A.keys(KEY[L.aFace]); await d.step(4); await d.A.keys(0); await d.step(16);
      let level = 0;
      await runScript(d, d.A, { max: 600, key: async () => {
        if (!level && !(await inOverworld(d.A))) level = await d.A.r8(A.gEnemyParty + MON.level);
        return level ? 0 : KEY.A;
      } }).catch(() => {});
      return { level, table: await d.A.lua('return tostring(coop.client:_rules().wild_level)') };
    } finally { await d.close(); }
  };
  const off = await met(0), on = await met(10);
  t.check(`(3) ${L.name}, a static encounter, keeps its own level with wild_level +10 in force`,
    off.level > 0 && on.level === off.level && on.table === '10', `level ${off.level} by default, ${on.level} with the setting at ${on.table}`);
}

// ---- (4) catch_mult -------------------------------------------------------------------------------------------------
const POKE_BALL = 4, CAUGHT = 7, N_CATCH = 24;
const POLIWHIRL = 61, MARILL = 183; // catch rates 120 and 190
async function meet(g, species, file) {
  const { d, e } = g, mon = A.gBattleMons + BM.bytes; // battler 1, the wild one
  const at = await bagAt(e, PLACE.bag.balls), key = (await e.r32((await e.r32(A.gSaveBlock2Ptr)) + K.SB2_KEY)) & 0xffff;
  await e.w16(at, POKE_BALL); await e.w16(at + 2, 99 ^ key);
  for (let leg = 0; leg < 300 && (await inOverworld(e)); leg++) await d.walk(e, leg % 2 ? 'LEFT' : 'RIGHT', 4);
  for (let i = 0; i < 80 && !(await menuOf(e, 0)); i++) { // B passes the intro's messages
    await e.keys(KEY.B); await d.step(4); await e.keys(0); await d.step(60);
  }
  if (!(await menuOf(e, 0))) throw new Error('no wild battle menu');
  if (species) await e.w16(mon + BM.species, species); // 0: the one that was met
  await e.w16(mon + BM.hp, 1);
  await e.save(file);
}
async function throws(g, species, from = null) { // from: the saved battle of an earlier call, thrown at again
  const { d, e } = g;
  const file = from ?? `${g.state}.battle`;
  if (!from) await meet(g, species, file);
  let got = '';
  for (let i = 0; i < N_CATCH; i++) {
    await e.load(file);
    await e.w32(sym('gRngValue'), (Math.imul(i + 1, 0x9E3779B1) ^ 0x5EED) >>> 0);
    await throwBall(d, e, 0);
    let caught = false;
    for (let f = 0; f < 3000 && !caught; f += 68) {
      await e.keys(KEY.B); await e.frames(4); await e.keys(0); await e.frames(64); // B passes the messages and the dex page
      caught = (await e.r8(A.gBattleOutcome)) === CAUGHT;
      if (!caught && (await menuOf(e, 0))) break;
    }
    got += caught ? '1' : '0';
  }
  return got;
}
// rr41 reads the catch rate of the Pokemon that was met, not of the species written into the battle, and those of the first
// routes are always caught: there every species gets the rate to test (invented), on a game where nothing has been changed yet
// (the mod keeps the originals at the first change), and all the throws are at one saved battle. 80: about 8, 11 and 15 of 24
// are expected; at 25 the three settings are 2, 4 and 5 apart, which 24 throws cannot tell. The cap (190) and catch_min (3) go the same way
const SPECIES = (K.SPECIES_COUNT ?? 412) - 1;
const setRates = (g, rate) => g.e.lua(`local rom, w = require("lib.rom"), coop.client.tweaks.env
  for i = 1, ${SPECIES} do w.rom_write8(${A.gSpeciesInfo} - rom.START + i * ${K.INFO_BYTES ?? 0x1C} + 8, ${rate}) end return "ok"`);
// every setting of a call throws at the same saved battle with the same seeds, so the first (no setting) is the control and a throw it
// catches may never be lost with a setting on
const count = (x) => [...x].filter((c) => c === '1').length, share = (x) => `${count(x)}/${N_CATCH}`;
const more = (a, b) => count(b) > count(a) && [...a].every((c, i) => c === '0' || b[i] === '1');
async function catchByRate(t, states) {
  const at = async (rate, rules) => { // rules: [key, value], or null for the control
    const g = await grassSpot(states), out = [];
    try {
      await setRates(g, rate);
      for (const r of rules) {
        if (r) await g.apply(...r); else await g.e.load(g.state);
        out.push(await throws(g, 0, out.length ? `${g.state}.battle` : null));
        const met = await g.e.r16(A.gBattleMons + BM.bytes + BM.species);
        t.note(`(4) rr41, rate set ${rate}, ${r ? r.join(' ') : 'no setting'}: species ${met} at rate ${await g.e.r8(A.gSpeciesInfo + met * (K.INFO_BYTES ?? 0x1C) + 8)}, ${share(out.at(-1))}`);
      }
    } finally { await g.close(); }
    return out;
  };
  const [a, b, c] = await at(80, [null, ['catch_mult', 150], ['catch_mult', 200]]);
  t.check('(4) catch_mult 150 and 200: the same throws at rate 80 catch more than at 100, and more again at 200',
    more(a, b) && more(b, c), `caught 100: ${share(a)}, 150: ${share(b)}, 200: ${share(c)}`);
  const [d, e, f] = await at(190, [null, ['catch_mult', 150], ['catch_mult', 200]]);
  t.check('(4) catch_mult never passes 255: a rate-190 Pokemon (285 at 150, 380 at 200) gives the same throws at both, above 100\'s',
    e === f && more(d, f), `caught 100: ${share(d)}, 150: ${share(e)}, 200: ${share(f)}`);
  const [off, on] = await at(3, [null, ['catch_min', '255']]);
  t.check('(4b) catch_min 255: the same throws catch a 3-rate Pokemon more often than with it off', more(off, on), `caught off: ${share(off)}, 255: ${share(on)}`);
}
async function catchSection(t, states) {
  const g = await grassSpot(states);
  try {
    const run = async (v, species) => {
      if (v) await g.apply('catch_mult', v); else await g.e.load(g.state);
      return throws(g, species);
    };
    const n = count, say = share;
    const p100 = await run(null, POLIWHIRL), m100 = await run(null, MARILL);
    const p150 = await run(150, POLIWHIRL), m150 = await run(150, MARILL);
    const p200 = await run(200, POLIWHIRL), m200 = await run(200, MARILL);
    t.check('(4) catch_mult 150 and 200: the same throws at a rate-120 Pokemon catch more than at 100, and more again at 200',
      more(p100, p150) && more(p150, p200), `caught 100: ${say(p100)}, 150: ${say(p150)}, 200: ${say(p200)}`);
    t.check('(4) catch_mult never passes 255: a rate-190 Pokemon (285 at 150, 380 at 200) gives the same throws at both, above 100\'s',
      m150 === m200 && more(m100, m200) && n(m200) >= N_CATCH - 3, `caught 100: ${say(m100)}, 150: ${say(m150)}, 200: ${say(m200)}`);
  } finally { await g.close(); }
}

// ---- (4b) catch_min --------------------------------------------------------------------------------------------------
const MEWTWO = 150; // catch rate 3
async function catchMinSection(t, states) {
  const g = await grassSpot(states);
  try {
    const ids = [MEWTWO, POLIWHIRL, MARILL];
    const rates = async (e) => Promise.all(ids.map((i) => e.r8(A.gSpeciesInfo + i * (K.INFO_BYTES ?? 0x1C) + 8)));
    const orig = await rates(g.e);
    const want = (floor, pct) => orig.map((r) => Math.min(255, Math.max(floor, Math.floor((r * pct) / 100))));
    for (const [floor, pct] of [[90, 100], [150, 100], [255, 100], [90, 200]]) {
      await g.apply('catch_mult', pct);
      await g.apply('catch_min', String(floor));
      await g.d.until(async () => `${await rates(g.d.B)}` === `${want(floor, pct)}`, { max: 400 }).catch(() => {});
      const a = await rates(g.e), b = await rates(g.d.B);
      t.check(`(4b) catch_min ${floor}, catch_mult ${pct}: both games hold the floored catch rates`,
        `${a}` === `${want(floor, pct)}` && `${b}` === `${a}`, `originals ${orig}, A ${a}, B ${b}`);
    }
    await g.apply('catch_mult', 100);
    await g.apply('catch_min', 'off');
    await g.d.until(async () => `${await rates(g.d.B)}` === `${orig}`, { max: 400 }).catch(() => {});
    t.check('(4b) both off: the original bytes in both games', `${await rates(g.e)}` === `${orig}` && `${await rates(g.d.B)}` === `${orig}`);
    if (REC.id !== 'rr41') { // rr41 reads the rate of the Pokemon met, not of the one written into the battle (see catchByRate)
      const n = count;
      await g.apply('catch_min', 'off');
      const off = await throws(g, MEWTWO);
      await g.apply('catch_min', '255');
      const on = await throws(g, MEWTWO);
      t.check('(4b) catch_min 255: the same throws catch a 3-rate Pokemon more often than with it off', n(on) > n(off),
        `caught off: ${n(off)}/${N_CATCH}, 255: ${n(on)}/${N_CATCH}`);
    }
  } finally { await g.close(); }
}

export default async function (t, states) {
  if (want(4)) await catchMinSection(t, states);
  if (want(4) && REC.id === 'rr41') await catchByRate(t, states);
  else if (want(4)) await catchSection(t, states);
  if (want(1)) await evenSection(t, states);
  if (lacks('wild_level')) t.note(`(2)(3) wild_level: not offered on ${REC.id} (lua/data/roms.lua lacks)`);
  else {
    if (want(2)) await levelSection(t, states);
    if (want(3)) await staticSection(t, states);
  }
}
