// SPDX-License-Identifier: GPL-3.0-or-later

// randomizer-basics: the randomizer in both games, on Route 102 before the first Pokémon.
// (1) the defaults: no table changed, no original kept, the starters, wild and trainer species exactly as in the ROM file;
// (2) a seed of the players' own (123) and every option on: each table (wild, starters, trainers, abilities, types, level-up
// moves, TM compatibility, evolutions, stats, items) byte-identical in both games and different from the original, the
// configuration in both saves; (3) the game started (FLAG_SYS_POKEMON_GET): a change by the host and a request by the guest
// are refused, nothing moves, and the save decides even when the portal's table is replaced; (4) not started again and every
// option off: every table back to the original; (5) on again: the same tables as (2) (from the kept originals) and the pair
// battle against Calvin and Rick: in both games the same opponents, the ones the randomized trainer table holds.
// Invented memory setup (it does not exist in the game): each player's Pokémon (givePokemon) and FLAG_SYS_POKEMON_GET set and
// cleared by hand in (3) and (4).
import { readFileSync, existsSync } from 'node:fs';
import { Duo } from '../lib/duo.mjs';
import { ROM } from '../lib/emu.mjs';
import { gameImage } from '../lib/patch.mjs';
import { A, givePokemon } from '../lib/game.mjs';
import { startBattle, strong, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { sym, dataFile, PLACE, REC, K } from '../lib/addr.mjs';
import { msg } from '../lib/msg.mjs';

export const title = 'randomizer: the same tables in both games from one seed, nothing at the defaults, fixed once the game has started';

const TREECKO = PLACE.evolve.from, MUDKIP = PLACE.evolveB.from, SEED = 123, POKEMON_GET = K.FLAG_SYS_POKEMON_GET ?? 0x860; // Bulbasaur and Squirtle on FireRed
// Where the starters are and how many trainers there are: Emerald's sStarterMon (three u16) and 855 trainers; FireRed keeps the
// species in the six setvar immediates of Oak's balls and has 743 trainers (lua/data/bpre/tweaks.lua, generated). An expansion hack
// keeps sStarterMon, 855 trainers of 36 bytes with 32-byte TrainerMon rows (the species at +20) and has no table for three options
// (rnd.packed.absent: level-up moves, TM compatibility, items): those are left out of the checks
const TW = REC.dir && existsSync(dataFile('tweaks.lua')) ? readFileSync(dataFile('tweaks.lua'), 'utf8') : '';
const RND = TW.match(/^ {2}rnd = \{[^]*?^ {2}\},$/m)?.[0] ?? '';
const OWN = [...RND.matchAll(/^\s+\{ (0x[0-9A-F]{8}), \d \},/gm)].map((m) => Number(m[1]));
export const STARTER_ADDRS = OWN.length ? OWN : [0, 2, 4].map((k) => sym('sStarterMon') + k);
export const TRAINERS = Number(RND.match(/trainers = (\d+),/)?.[1] ?? 855);
const PK = RND.match(/trainer = \{ bytes = (\d+), n = (\d+), party = (\d+), class = \d+, mon = (\d+), species = (\d+) \}/);
// struct Trainer: size, partySize, party; a TrainerMon's stride (Emerald: 8, or 16 with custom moves: bit 0 of partyFlags) and species
export const TL = PK ? { bytes: +PK[1], n: +PK[2], party: +PK[3], stride: () => +PK[4], species: +PK[5] }
  : { bytes: 40, n: 32, party: 36, stride: (flags) => (flags & 1 ? 16 : 8), species: 4 };
// a party pool (K.TRAINER_POOL_AT, a game: struct Trainer +33): the battle picks partySize Pokemon out of poolSize at random,
// and the randomizer changes every one of the pool (lib/randomizer.lua trainer_addrs)
const poolOf = (size, pool) => (K.TRAINER_POOL_AT !== undefined && pool > size && pool <= 16 ? pool : size);
const ABSENT = new Set([...(RND.match(/absent = \{\n((?: +rnd_\w+ = ".*",\n)*)/)?.[1] ?? '').matchAll(/(rnd_\w+) = /g)].map((m) => m[1]));
const ON = { rnd_wild: 'total', rnd_starters: 'types', rnd_trainers: 'total', rnd_abilities: 'family', rnd_types: 'total',
  rnd_moves: 'type', rnd_tms: 'random', rnd_evos: 'random', rnd_stats: 'shuffle', rnd_items: 'hidden' };
const KEYS = Object.keys(ON).filter((k) => !ABSENT.has(k));
const OURS = /^ {4}ours = true,/m.test(RND);
const ownFlags = (e) => e.lua(`local o = require("data.symbols").own_rnd; local out = {}
  for _, f in ipairs(o and o.flags or {}) do out[#out + 1] = tostring(coop.client.save:flag(f)) end; return table.concat(out, ",")`);
const OFF = Object.fromEntries(KEYS.map((k) => [k, 'off']));

async function rule(d, k, v) {
  const lit = typeof v === 'string' ? `"${v}"` : String(v);
  const ok = await d.A.lua(`return tostring((coop.client:set_rule("${k}", ${lit})))`);
  const got = await d.until(async () => (await d.B.lua(`return tostring(coop.client:_rules().${k})`)) === String(v), { max: 300 });
  if (ok !== 'true' || got < 0) throw new Error(`rule ${k} = ${v}: set ${ok}, reaches B ${got >= 0}`);
}

// One game: every randomizer table as "count:FNV-1a of its values" and whether its original was ever kept (lib/tweaks.lua)
const digests = async (e) => JSON.parse(await e.lua(`local tw = require("lib.tweaks"); local m = coop.client.env.mem
  local out = {}
  for _, d in ipairs(tw.DATA) do
    if d[1]:find("^rnd_") then
      local l, h = d[5](m), 2166136261
      for _, a in ipairs(l) do h = ((h ~ (d[4] == 2 and m.read8(a) | m.read8(a + 1) << 8 or m.read8(a))) * 16777619) & 0xFFFFFFFF end
      out[#out + 1] = string.format('"%s":"%d:%08x:%d"', d[1], #l, h, m.read8(tw.BACKUP + 0x1F00 + d[3] // 0x100) == 1 and 1 or 0)
    end
  end
  return "{" .. table.concat(out, ",") .. "}"`));
const table = (s) => s.slice(0, s.lastIndexOf(':')); // without the "kept" mark
const kept = (s) => s.endsWith(':1');

// Which trainer of the pair fills which half of the enemy party: on CFRU's engine (the gated games) slots 0-2 are trainer B's and 3-5
// trainer A's, each with the battler it stands on (patches/games/frlg.c build_enemy_party, FR_HALF)
const bySlot = (a, b) => (OURS ? [b, a] : [a, b]);

// The species of the route pair (PLACE.pair: Calvin + Rick, Ben + Colton) as the ROM file has them, in the enemy party's slot order
function opponentsOf(rom) {
  const out = [];
  for (const id of bySlot(PLACE.pair.a, PLACE.pair.b)) {
    const t = A.gTrainers + id * TL.bytes - 0x08000000, size = poolOf(rom[t + TL.n], rom[t + (K.TRAINER_POOL_AT ?? 0)]), party = rom.readUInt32LE(t + TL.party) - 0x08000000, stride = TL.stride(rom[t]);
    for (let k = 0; k < size; k++) out.push(rom.readUInt16LE(party + k * stride + TL.species));
  }
  return out.join(',');
}

// The same three tables from the ROM file (the walks of lib/randomizer.lua)
function fileDigests() {
  const rom = gameImage(ROM); // with $COOP_PATCH, the hack's patched image (in memory)
  const o = (a) => a - 0x08000000, inr = (a) => a >= 0x08000000 && a < 0x08000000 + rom.length;
  const u8 = (a) => rom[o(a)], u16 = (a) => rom.readUInt16LE(o(a)), u32 = (a) => rom.readUInt32LE(o(a));
  const fnv = (vals) => { let h = 2166136261; for (const v of vals) h = Math.imul(h ^ v, 16777619) >>> 0; return `${vals.length}:${h.toString(16).padStart(8, '0')}`; };
  const starters = STARTER_ADDRS.map((a) => u16(a));
  const wild = [], seen = new Set();
  const WB = K.WILD_HEADER_BYTES ?? 20, WAT = [4, 8, 12, K.WILD_FISH_AT ?? 16]; // the entry's size and its four tables
  const more = (TW.match(/^ {2}wild_more = \{([^}]*)\}/m)?.[1] ?? '').match(/0x[0-9A-Fa-f]{8}/g)?.map(Number) ?? [];
  for (const head of [sym('gWildMonHeaders'), ...more]) {
    for (let h = head; u8(h) !== 0xff; h += WB) {
      for (let k = 1; k <= 4; k++) {
        const info = u32(h + WAT[k - 1]), list = inr(info) ? u32(info + 4) : 0;
        if (inr(list) && !seen.has(list)) { seen.add(list); for (let i = 0; i < [12, 5, 5, 10][k - 1]; i++) wild.push(u16(list + i * 4 + 2)); }
      }
    }
  }
  const trainers = [], parties = new Set();
  for (let i = 0; i < TRAINERS; i++) {
    const t = A.gTrainers + i * TL.bytes, n = u8(t + TL.n), party = u32(t + TL.party);
    if (n >= 1 && n <= 6 && inr(party) && !parties.has(party)) {
      parties.add(party);
      const size = poolOf(n, u8(t + (K.TRAINER_POOL_AT ?? 0)));
      for (let k = 0; k < size; k++) trainers.push(u16(party + k * TL.stride(u8(t)) + TL.species));
    }
  }
  return { rnd_starters: fnv(starters), rnd_wild: fnv(wild), rnd_trainers: fnv(trainers), origStarters: starters.join(','), origOpp: opponentsOf(rom) };
}

// byte by byte: FireRed's species sit at odd addresses and the bus aligns a halfword read
const starters = (e) => e.lua(`local m = coop.client.env.mem; local out = {}; for _, a in ipairs({ ${STARTER_ADDRS.join(', ')} }) do out[#out + 1] = m.read8(a) | m.read8(a + 1) << 8 end; return table.concat(out, ",")`);
const saved = (e) => e.lua('local rnd = require("lib.randomizer"); local c = rnd.read(coop.client.save); return c and rnd.signature(c) or "nil"');
const setStarted = (e, on) => e.lua(`coop.client.save:write_flag(${POKEMON_GET}, ${on}); return "ok"`);
// In battle: the opponents' species (decrypted) and the species the in-memory trainer table holds for the pair battle's two
// trainers (the mailbox's PB_OPP_A/B: in the battle the game's own ids are 0 and 1, patches/coop.c)
// (lib/mon.lua: the species field of this game's layout, 11 bits on 1.9.2)
const opponents = (e) => e.lua(`local mon_ = require("lib.mon"); local m = coop.client.env.mem; local got, want = {}, {}
  for i = 0, 5 do
    local mon = m.readRange(${A.gEnemyParty} + i * 100, 100)
    if mon_.has(mon) then got[#got + 1] = tostring(mon_.species(mon)) end
  end
  local ids = { coop.client.box:u16("PB_OPP_A"), coop.client.box:u16("PB_OPP_B") }
  if ${OURS} then ids = { ids[2], ids[1] } end -- slot order (bySlot)
  for _, id in ipairs(ids) do
    local t = ${A.gTrainers} + id * ${TL.bytes}
    local party, stride = m.read32(t + ${TL.party}), ${PK ? PK[4] : 'm.read8(t) & 1 == 1 and 16 or 8'}
    local n, pool = m.read8(t + ${TL.n}), ${K.TRAINER_POOL_AT !== undefined ? `m.read8(t + ${K.TRAINER_POOL_AT})` : 0}
    if pool > n and pool <= 16 then n = pool end
    for k = 0, n - 1 do want[#want + 1] = tostring(m.read16(party + k * stride + ${TL.species})) end
  end
  return table.concat(got, ",") .. "|" .. table.concat(want, ",") .. "|" .. ids[1] .. "," .. ids[2]`);

export const unlocked = true;

export default async function (t, states) {
  t.note('invented setup: A with a level 50 Treecko and B with a level 50 Mudkip; FLAG_SYS_POKEMON_GET set and cleared by hand in (3) and (4)');
  // a packed game whose data carry no tweaks rnd (lib/randomizer.lua EFFECTS false: the settings change nothing in the ROM and
  // coop.off_here() says so): nothing here applies
  if (K.MON_PACKED && !RND) { t.note('the randomizer does not change this game\'s ROM yet: its data carry no tweaks rnd (lib/randomizer.lua EFFECTS false)'); return; }
  if (ABSENT.size) t.note(`not on this game yet (rnd.packed.absent): ${[...ABSENT].join(', ')}; set in the rules, left out of the checks`);
  const file = fileDigests();
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const mv = [[GROWL, 40], [TACKLE, 35]];
    await givePokemon(d.A, strong(TREECKO, mv));
    await givePokemon(d.B, strong(MUDKIP, mv));
    // a hack whose first state is past its starter has the game started
    // already: the flag is cleared by hand first, as (4) does, so the rules can still change
    const pre = [await d.A.lua(`return tostring(coop.client.save:flag(${POKEMON_GET}))`), await d.B.lua(`return tostring(coop.client.save:flag(${POKEMON_GET}))`)];
    if (pre.every((f) => f === '1')) { t.note('the state has the game started (the starter given): FLAG_SYS_POKEMON_GET cleared by hand before (1)'); await setStarted(d.A, 0); await setStarted(d.B, 0); }
    await d.step(40);
    const flag0 = [await d.A.lua(`return tostring(coop.client.save:flag(${POKEMON_GET}))`), await d.B.lua(`return tostring(coop.client.save:flag(${POKEMON_GET}))`)];

    // (1) the defaults
    const def = [await digests(d.A), await digests(d.B)];
    const untouched = (g) => KEYS.every((k) => !kept(g[k])) && ['rnd_starters', 'rnd_wild', 'rnd_trainers'].every((k) => table(g[k]) === file[k]);
    t.check('(1) defaults: in both games no randomizer table was ever kept or changed; starters, wild and trainer species as in the ROM file; nothing in the saves',
      flag0.every((f) => f === '0') && def.every(untouched) && (await saved(d.A)) === (await saved(d.B)) && !(await saved(d.A)).includes('total'),
      `flag ${flag0}; file ${JSON.stringify(file)}; A ${JSON.stringify(def[0])}; B ${JSON.stringify(def[1])}; saves ${await saved(d.A)} / ${await saved(d.B)}`);

    // (2) a seed and every option
    let own = '';
    if (OURS) {
      await d.A.lua('local o = require("data.symbols").own_rnd; coop.client.save:write_flag(o.flags[1], 1); return "ok"'); // the hack's own on in A
      await d.step(24);
      const before = [await ownFlags(d.A), await ownFlags(d.B)];
      await rule(d, 'rnd_ours', 'on');
      await d.step(24);
      own = `hack's own flags before ours ${before.join(' / ')}, after ${await ownFlags(d.A)} / ${await ownFlags(d.B)}`;
      t.check('(2a) ours on: the hack\'s own randomizer (on in A, the host\'s taken by B) is turned off in both games: one randomizer at a time',
        before.every((f) => f.startsWith('1')) && [await ownFlags(d.A), await ownFlags(d.B)].every((f) => !f.includes('1')), own);
    }
    await rule(d, 'rnd_seed', SEED);
    for (const [k, v] of Object.entries(ON)) await rule(d, k, v);
    await d.step(40);
    const on = [await digests(d.A), await digests(d.B)];
    const st = [await starters(d.A), await starters(d.B)];
    const sv = [await saved(d.A), await saved(d.B)];
    const diff = KEYS.filter((k) => table(on[0][k]) !== table(on[1][k]) || table(on[0][k]) === table(def[0][k]) || !kept(on[0][k]));
    t.check('(2) seed 123, every option: every table byte-identical in both games and changed; the same new starters; the configuration in both saves',
      diff.length === 0 && st[0] === st[1] && st[0] !== file.origStarters && sv[0] === sv[1] && sv[0].startsWith(`${SEED},`),
      `differing or unchanged: ${diff.join(' ') || 'none'}; starters A ${st[0]}, B ${st[1]}; saves A ${sv[0]}, B ${sv[1]}; A ${JSON.stringify(on[0])}; B ${JSON.stringify(on[1])}`);

    // (3) the game started: fixed
    await setStarted(d.A, 1); await setStarted(d.B, 1);
    await d.step(24);
    const hostSet = await d.A.lua('local ok, why = coop.client:set_rule("rnd_wild", "off"); return tostring(ok) .. "|" .. tostring(why)');
    const refusedA = await d.A.lua('local r = coop.client.refused; return r and (r.k .. "=" .. tostring(r.v)) or "nil"');
    const seedSet = await d.A.lua('return tostring((coop.client:set_rule("rnd_seed", 7)))');
    const guestAsk = await d.B.lua('local ok, why = coop.client:request_rule("rnd_items", "off"); return tostring(ok) .. "|" .. tostring(why)');
    await d.A.lua('coop.client.pair.rules = {}; return "ok"'); // the portal's table replaced: the save still decides
    await d.step(40);
    const fixed = [await digests(d.A), await digests(d.B)];
    const inForce = [await d.A.lua('return coop.client:_rules().rnd_wild .. "," .. coop.client:_rules().rnd_seed'),
      await d.B.lua('return coop.client:_rules().rnd_wild .. "," .. coop.client:_rules().rnd_seed')];
    const same = (a, b) => KEYS.every((k) => table(a[k]) === table(b[k]));
    t.check('(3) started: the host\'s change and the guest\'s request are refused, the tables stay in both games, the save decides with the portal\'s table gone',
      hostSet.startsWith(`false|${msg('note.rnd_fixed')}`) && seedSet === 'false' && guestAsk.startsWith(`false|${msg('note.rnd_fixed')}`)
        && refusedA === 'rnd_wild=total' && same(fixed[0], on[0]) && same(fixed[1], on[1]) && inForce.every((x) => x === `total,${SEED}`),
      `host ${hostSet}; seed ${seedSet}; guest ${guestAsk}; refused ${refusedA}; in force A ${inForce[0]}, B ${inForce[1]}`);

    // (4) a new game (not started) with every option off: the originals back
    await setStarted(d.A, 0); await setStarted(d.B, 0);
    await d.step(24);
    for (const [k, v] of Object.entries(OFF)) await rule(d, k, v);
    await d.step(40);
    const back = [await digests(d.A), await digests(d.B)];
    t.check('(4) not started, every option off: every table back to the original in both games, nothing in the saves',
      same(back[0], def[0]) && same(back[1], def[1]) && (await starters(d.A)) === file.origStarters && !(await saved(d.A)).includes('total'),
      `A ${JSON.stringify(back[0])}; B ${JSON.stringify(back[1])}`);

    // (5) on again: the same tables, and the pair battle against Calvin and Rick (the seed again: (3) replaced the portal's table,
    // rnd_ours with it)
    if (OURS) await rule(d, 'rnd_ours', 'on');
    await rule(d, 'rnd_seed', SEED);
    for (const [k, v] of Object.entries(ON)) await rule(d, k, v);
    await d.step(40);
    const again = [await digests(d.A), await digests(d.B)];
    const turn = await startBattle(d);
    const opp = [await opponents(d.A), await opponents(d.B)];
    const [got, want] = opp[0].split('|');
    // with party pools the battle's Pokemon are partySize of the table's pool, in the order the pick gives
    const fromTable = K.TRAINER_POOL_AT !== undefined ? got.split(',').every((s) => want.split(',').includes(s)) : got === want;
    t.check('(5) on again: the same tables as (2) in both games; Calvin and Rick bring the same Pokémon in both, the ones of the randomized table',
      same(again[0], on[0]) && same(again[1], on[1]) && !!turn && opp.every((o) => o.split('|')[0] === got && o.split('|')[1] === want)
        && fromTable && want !== file.origOpp,
      `not as in (2): ${KEYS.filter((k) => table(again[0][k]) !== table(on[0][k]) || table(again[1][k]) !== table(on[1][k]))
        .map((k) => `${k} ${again[0][k]}/${again[1][k]} vs ${on[0][k]}`).join(' ') || 'none'}; `
        + `opponents (in battle | the table's | trainer ids) A ${opp[0]}, B ${opp[1]}${turn ? '' : '; ' + await d.diag()}`);
  } finally { await d.close(); }
}
