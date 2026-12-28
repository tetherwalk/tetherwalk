// SPDX-License-Identifier: GPL-3.0-or-later

// route-guide: the route guide. (1) On the items map (PLACE.items.ball: Route 102 on Emerald,
// Viridian Forest on FireRed / LeafGreen) the guide A's client reads for the portal (coop.extras rg) lists what an independent
// reader of the ROM in memory (here, in JS) finds there: the item balls (objects whose script is the finditem one) and the hidden
// items (bg events of BG_EVENT_HIDDEN_ITEM) with their item, quantity and flag, and the wild tables by method (species, levels and
// each species' share from the engine's slot rates; a game with tables by the hour (tweaks.lua wild_more) is read at the game's hour,
// per method, as it looks them up). No spent field while the rule is off; the flags and vars are the same after
// the guide read them (it never writes). (2) A picks up the ball: its row flips to collected, the others stay. (3) With Challenge
// Mode's one encounter per area on, the grass spot (PLACE.grass) is fresh in the guide, and the first wild battle marks it spent.
// Counts, ids and flags only: never a name copied from a ROM (the guide's names are only checked to be there).
// Invented memory setup (it does not exist in the game): both next to the item (ground-items-per-player's bothAt), a strong lead Pokémon and Master Balls for A, the
// opening scene of Route 101 marked as done, the test warp; the rule set through the rule-lock (the partner's yes).
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, flag, runScript, warpVia, givePokemon, setVar, PLAYER_PARTY } from '../lib/game.mjs';
import { PLACE, K, dataFile } from '../lib/addr.mjs';
import { bothAt } from './shared-hm-tm-key-items.mjs';
import { strong, tap, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { route101Done, encounter, runBy } from './wild-pair-battle.mjs';
import { menuOf, balls } from './wild-pair-catch-one-rule.mjs';
import { readFileSync, existsSync } from 'node:fs';

export const title = 'route guide: the map\'s items and wild tables as the ROM has them, a pickup marked collected, the first encounter marks the area spent';
export const unlocked = true;
export const skip = () => (PLACE.items?.ball ? undefined : 'this game has no items map yet (harness/lib/addr.mjs PLACE.items)');

// the ROM's own addresses (lua/data/<id>/names.lua: false where a game has none) and constants (symbols.lua const)
const NAMES = Object.fromEntries([...readFileSync(dataFile('names.lua'), 'utf8').matchAll(/\["(\w+)"\] = (0x[0-9A-Fa-f]+)/g)].map((m) => [m[1], Number(m[2])]));
const MAP_GROUPS = NAMES.gMapGroups, WILD = NAMES.gWildMonHeaders;
// a game that keys its group words
const GROUPS_KEY = K.MAP_GROUPS_KEY ?? 0;
const HIDDEN_KIND = K.BG_EVENT_HIDDEN_ITEM, HIDDEN_START = K.FLAG_HIDDEN_ITEMS_START, PACKED = K.HIDDEN_ITEM_PACKED === 1;
// both families (pret include/constants/species.h NUM_SPECIES); a rebuilt game's data say its own (tweaks.lua rnd: an expansion hack's 1026)
const TWEAKS = existsSync(dataFile('tweaks.lua')) ? readFileSync(dataFile('tweaks.lua'), 'utf8') : '';
const NUM_SPECIES = Number(/rnd = \{[^\n]*\n\s+species = (\d+)/.exec(TWEAKS)?.[1] ?? /guide = \{[^}\n]*species = (\d+)/.exec(TWEAKS)?.[1] ?? 412); // Radical Red: tweaks.lua guide
// the engine's slot shares (pret src/wild_encounter.c ChooseWildMonIndex_*), in percent: written here again, not taken from lib/guide.lua
const SHARES = { land: [20, 20, 10, 10, 10, 10, 5, 5, 4, 4, 1, 1], water: [60, 30, 5, 4, 1], rock: [60, 30, 5, 4, 1], old: [70, 30], good: [60, 20, 20], super: [40, 40, 15, 4, 1] };
// method, the header's pointer (+4 land, +8 water, +12 rock smash, +16 fishing), first slot in its list
const FISH = K.WILD_FISH_AT ?? 16, WILD_BYTES = K.WILD_HEADER_BYTES ?? 20; // An expansion hack: 24-byte entries, the rods at +20
const METHODS = [['land', 4, 0], ['water', 8, 0], ['rock', 12, 0], ['old', FISH, 0], ['good', FISH, 2], ['super', FISH, 5]];
const VARS_BYTES = 0x200; // the vars (pret: 256 of them), from SB1_VARS
const MOVES = [[GROWL, 40], [TACKLE, 35]];

// Radical Red: two header tables by the hour, asked before gWildMonHeaders; wild_more[2] from hour `from` to `to`, else wild_more[1]
const WILD_MORE = /wild_more = \{ (0x[0-9A-Fa-f]+), (0x[0-9A-Fa-f]+) \}/.exec(TWEAKS)?.slice(1).map(Number);
const CLOCK = /wild_clock = \{ at = (0x[0-9A-Fa-f]+), from = (\d+), to = (\d+) \}/.exec(TWEAKS)?.slice(1).map(Number);
const inRom = (p) => p >= 0x08000000 && p < 0x0A000000;
// The map's content read from the ROM in memory, in JS: { items: [{ k, item, qty, flag }], wild: [{ m, rate, s: [{ s, lo, hi, p }] }] }
async function romMap(e, g, mp) {
  const u8 = (a) => e.r8(a), u32 = (a) => e.r32(a);
  const header = await u32((((await u32(MAP_GROUPS + g * 4)) ^ GROUPS_KEY) >>> 0) + mp * 4);
  const ev = await u32(header + 4);
  const items = [];
  const objs = await u32(ev + 4), bgs = await u32(ev + 16);
  for (let i = 0; i < await u8(ev); i++) {
    const o = objs + i * 24, s = await u32(o + 16);
    if (!inRom(s)) continue;
    const b = await e.rr(s, 12); // setvar VAR_0x8000 item; setvar VAR_0x8001 qty; callstd STD_FIND_ITEM
    if (b[0] === 0x1A && b.readUInt16LE(1) === 0x8000 && b[5] === 0x1A && b.readUInt16LE(6) === 0x8001 && b[10] === 0x09 && b[11] === 1) {
      items.push({ k: 1, item: b.readUInt16LE(3), qty: b.readUInt16LE(8), flag: await e.r16(o + 20) });
    }
    // the expansion's item ball (callnative; setvar 0x8000 VAR_RESULT; setvar 0x8001 VAR_0x8009; callstd STD_FIND_ITEM): the item
    // in the object's trainerRange_berryTreeId (+14), the quantity in movementRangeX (+10, low nibble, 0 is 1)
    const x = await e.rr(s, 17);
    if (x[0] === 0x23 && x[5] === 0x1A && x.readUInt16LE(6) === 0x8000 && x.readUInt16LE(8) === 0x800D && x[10] === 0x1A &&
      x.readUInt16LE(11) === 0x8001 && x.readUInt16LE(13) === 0x8009 && x[15] === 0x09 && x[16] === 1) {
      const q = (await u8(o + 10)) & 0x0F;
      items.push({ k: 1, item: await e.r16(o + 14), qty: q || 1, flag: await e.r16(o + 20) });
    }
  }
  for (let i = 0; i < await u8(ev + 3); i++) {
    const b = await e.rr(bgs + i * 12, 12);
    if (b[5] !== HIDDEN_KIND) continue;
    const off = PACKED ? b[10] : b.readUInt16LE(10), qty = PACKED ? b[11] & 0x7F : 1;
    items.push({ k: 2, item: b.readUInt16LE(8), qty, flag: HIDDEN_START + off });
  }
  // the map's first entry in a header table (the one the game reads), or null
  const entry = async (head) => {
    for (let i = 0; i < 400; i++) {
      const h = await e.rr(head + i * WILD_BYTES, WILD_BYTES);
      if (h[0] === 0xFF) return null;
      if (h[0] === g && h[1] === mp) return h;
    }
    return null;
  };
  const usual = await entry(WILD);
  let timed = null;
  if (WILD_MORE && CLOCK) {
    const [at, from, to] = CLOCK, hour = await u8(at);
    timed = await entry(WILD_MORE[hour >= from && hour <= to ? 1 : 0]);
  }
  const wild = [];
  for (const [m, at, first] of METHODS) {
    const info = timed?.readUInt32LE(at) || usual?.readUInt32LE(at) || 0;
    if (!inRom(info)) continue;
    const list = await u32(info + 4);
    if (!inRom(list)) continue;
    const by = new Map();
    for (let k = 0; k < SHARES[m].length; k++) {
      const sl = await e.rr(list + (first + k) * 4, 4), sp = sl.readUInt16LE(2);
      if (sp < 1 || sp >= NUM_SPECIES || sl[0] < 1 || sl[1] > 100) continue;
      const r = by.get(sp) ?? { s: sp, lo: 255, hi: 0, p: 0 };
      r.lo = Math.min(r.lo, sl[0], sl[1]); r.hi = Math.max(r.hi, sl[0], sl[1]); r.p += SHARES[m][k];
      by.set(sp, r);
    }
    if (by.size) wild.push({ m, rate: await u8(info), s: [...by.values()].sort((x, y) => y.p - x.p || x.s - y.s) });
  }
  return { items, wild };
}

// The guide A's client holds for the portal (coop.client:x_view().rg), without its names: only their length
const guideOf = async (e) => JSON.parse(await e.lua(`local v = coop.client:x_view() v = v and v.rg
  if not v then return "null" end
  local o = { g = v.g, m = v.m, sec = v.sec, a = #v.a, sp = v.sp, it = {}, en = {} }
  for i, t in ipairs(v.it) do o.it[i] = { t.k, t.i, t.q, t.c, #t.n } end
  for i, w in ipairs(v.en) do local s = {} for j, r in ipairs(w.s) do s[j] = { r.s, r.lo, r.hi, r.p, #r.n } end o.en[i] = { m = w.m, r = w.r, s = s } end
  return require("lib.json").encode(o)`));
// until the guide is of map (g, m) and `pred` holds; the guide is read every Coop.RG_EVERY frames
async function guideAt(d, e, g, m, pred = () => true, max = 600) {
  let v = null;
  const at = await d.until(async () => { v = await guideOf(e); return v !== null && v.g === g && v.m === m && pred(v); }, { max });
  return at >= 0 ? v : null;
}
// A's flags and vars (SaveBlock1): the guide must leave them as they are
export async function flagsAndVars(e) {
  const p = await e.r32(A.gSaveBlock1Ptr);
  return (await e.rr(p + K.SB1_FLAGS, K.SB1_VARS - K.SB1_FLAGS + VARS_BYTES)).toString('hex');
}

// A started game's Challenge rules change only with the partner's yes: the guest takes the host's request
// (as qol-challenge-settings does)
async function rule(d, k, v) {
  let ok = await d.A.lua(`return tostring((coop.client:set_rule("${k}", ${String(v)})))`);
  if (ok === 'false' && await d.until(async () => Number(await d.B.lua('return tostring(#coop.client.reqs)')) > 0, { max: 300 }) >= 0) {
    await d.B.lua('return tostring((coop.client:answer_request(coop.client.reqs[1].id, true)))');
    ok = (await d.until(async () => (await d.A.lua(`return tostring(coop.client:_rules().${k})`)) === String(v), { max: 300 })) >= 0 ? 'true' : 'false';
  }
  if (ok !== 'true') throw new Error(`rule ${k} = ${v}: not set`);
}

export default async function (t, states) {
  const IB = PLACE.items.ball;
  const repel = PLACE.items.repel ? async (x) => { for (const e of [x.A, x.B]) await setVar(e, K.VAR_REPEL_STEP_COUNT - 0x4000, 250); } : null;

  // ---- (1) and (2): the items map
  let d = await bothAt(states, IB.group, IB.map, IB.a, IB.b, repel);
  try {
    const rom = await romMap(d.A, IB.group, IB.map);
    const want = { balls: rom.items.filter((i) => i.k === 1).length, hidden: rom.items.filter((i) => i.k === 2).length,
      methods: rom.wild.map((w) => `${w.m}:${w.s.length}`).join(',') };
    t.note(`the ROM's ${IB.where} (${IB.group}:${IB.map}): ${JSON.stringify(want)}`);
    const before = await flagsAndVars(d.A);
    await d.A.lua('coop.extras({ rg = true })');
    const v = await guideAt(d, d.A, IB.group, IB.map);
    const got = [];
    for (const it of rom.items) got.push(it.flag !== 0 && (await flag(d.A, it.flag)) === 1 ? 1 : 0);
    const rows = v ? v.it : [];
    t.check(`(1) the guide of ${IB.where} lists the ROM's items: ${want.balls} balls and ${want.hidden} hidden, item, quantity and collected flag each`,
      v !== null && want.balls >= 1 && rom.items.some((i) => i.flag === IB.flag && i.item === IB.item) && rows.length === rom.items.length
        && rom.items.every((i, n) => rows[n][0] === i.k && rows[n][1] === i.item && rows[n][2] === i.qty && rows[n][3] === got[n] && rows[n][4] > 0)
        && v.a > 0 && v.sp === undefined,
      `rom ${JSON.stringify(rom.items)} guide ${JSON.stringify(v)}`);
    const en = v ? v.en : [];
    t.check(`(1) the guide lists the ROM's wild tables by method (${want.methods || 'none'}): species, levels and shares`,
      en.length === rom.wild.length && rom.wild.every((w, n) => en[n].m === w.m && en[n].r === w.rate && en[n].s.length === w.s.length
        && w.s.every((r, j) => en[n].s[j][0] === r.s && en[n].s[j][1] === r.lo && en[n].s[j][2] === r.hi && en[n].s[j][3] === Math.round(r.p) && en[n].s[j][4] > 0)),
      `rom ${JSON.stringify(rom.wild)} guide ${JSON.stringify(en)}`);
    await d.step(120);
    t.check('(1) the guide writes nothing: the flags and vars are the same after it read them', (await flagsAndVars(d.A)) === before);

    // (2) A takes the ball: its row flips, the others stay
    const n = rom.items.findIndex((i) => i.flag === IB.flag);
    await tap(d, d.A, KEY[IB.face]);
    const presses = await runScript(d, d.A);
    await d.step(120);
    const after = await guideAt(d, d.A, IB.group, IB.map, (x) => x.it[n]?.[3] === 1);
    t.check(`(2) A picks up the ball: its row is collected, the other rows as they were`,
      after !== null && (await flag(d.A, IB.flag)) === 1 && after.it.every((r, k) => r[3] === (k === n ? 1 : rows[k][3])),
      `script ${presses} presses; before ${JSON.stringify(rows)} after ${JSON.stringify(after?.it)}`);
  } finally { await d.close(); }

  // ---- (3) Challenge Mode's one encounter per area: A alone in the grass (B stays in town: the game's 1v1)
  d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await givePokemon(d.A, strong(PLACE.evolve.from, MOVES, { slot: 0, count: 1 }));
    await balls(d.A, 5); // the rule counts an encounter only once the player has a Poké Ball (lib/challenge.lua _has_ball)
    t.note(`invented setup: A with a level 50 lead (species ${await d.A.r16(PLAYER_PARTY + 32)}) and 5 Master Balls`);
    await rule(d, 'wild_pairs', 0);
    await rule(d, 'first_encounter', true);
    for (const e of [d.A, d.B]) await route101Done(e);
    const G = PLACE.grass;
    await warpVia(d.A, G.group, G.map, G.x, G.y, { adv: (n) => d.step(n) });
    await d.A.lua('coop.extras({ rg = true })');
    const fresh = await guideAt(d, d.A, G.group, G.map, (x) => x.sp !== undefined);
    const legs = await encounter(d, d.A);
    let m = -1;
    for (let i = 0; i < 60 && m < 0; i++) { if (await menuOf(d.A, 0)) m = i; else await tap(d, d.A, KEY.A, 30); }
    const spent = await guideAt(d, d.A, G.group, G.map, (x) => x.sp === true);
    t.check(`(3) the rule on: ${G.name} is fresh in the guide, and the first wild battle marks it spent`,
      fresh !== null && fresh.sp === false && legs >= 0 && spent !== null,
      `fresh ${JSON.stringify(fresh && { sec: fresh.sec, sp: fresh.sp })}; battle after ${legs} legs, menu ${m}; spent ${spent ? spent.sp : 'not within 600 frames'}`);
    await runBy(d, d.A, 0);
  } finally { await d.close(); }
}
