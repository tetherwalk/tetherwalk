// SPDX-License-Identifier: GPL-3.0-or-later

// route-guide-shops-gifts: the route guide's shops and NPC gifts. For a sample of the ROM's maps (one of
// each kind: a shop, the biggest shop, a map with several shops, an item gift with a received flag, a "may give" gift, a Pokemon
// gift, an egg, a gift from a person a flag hides, plus maps spread over the rest) the guide A's client holds for the portal
// (coop.extras rg) equals what an independent reader finds in the ROM in memory, here in JS (tools/guide-ref.mjs, which walks the
// scripts of the map's people, signs and coord events): every shop's items in order with the price from the item table, every
// gift's kind, item or species, quantity or level, the received mark (the guarding flag's value) and "may give" (a conditional gift,
// or a person a set flag hides). The flags and vars are the same after all the reads (the guide never writes). Counts, ids and
// flags only: a name is only checked to be there, never copied from a ROM.
// Invented memory setup (it does not exist in the game): the player's map in SaveBlock1 is set by hand to each sampled map (the
// guide reads where the save says the player is); it is put back at the end. Nothing else changes.
import { Duo } from '../lib/duo.mjs';
import { A, flag, setFlag } from '../lib/game.mjs';
import { dataFile, REC, K, PLACE } from '../lib/addr.mjs';
import { parseStoryData, GBA } from '../../tools/story-lib.mjs';
import { mapShopsGifts } from '../../tools/guide-ref.mjs';
import { flagsAndVars } from './route-guide.mjs';
import { readFileSync, existsSync } from 'node:fs';

export const title = "route guide: each shop's items and prices and each gift's item, quantity, received mark and 'may give' as the ROM's scripts have them";

const NAMES = Object.fromEntries([...readFileSync(dataFile('names.lua'), 'utf8').matchAll(/\["(\w+)"\] = (0x[0-9A-Fa-f]+)/g)].map((m) => [m[1], Number(m[2])]));
const TWEAKS = existsSync(dataFile('tweaks.lua')) ? readFileSync(dataFile('tweaks.lua'), 'utf8') : '';
// a game that keys its group words
const GROUPS = Number(/groups = (\d+)/.exec(TWEAKS)?.[1] ?? K.MAP_GROUP_COUNT ?? 34), GROUPS_KEY = K.MAP_GROUPS_KEY ?? 0;
const ITEM_MAX = Number(/itemMax = (\d+)/.exec(TWEAKS)?.[1] ?? (K.ITEMS_COUNT ? K.ITEMS_COUNT - 1 : 376)); // the data folder says how many groups the ROM has
// the item table: pret's struct Item holds the price (u16) at +16 of a 44-byte entry; the data folder says where a rebuilt game keeps it
const PRICE_AT = K.ITEM_PRICE_AT ?? 16, ITEM_SIZE = K.ITEM_BYTES ?? 44;
const SAMPLE = 22;
const inRom = (p) => p >= GBA && p < GBA + (32 << 20); // a pointer into the 32 MiB of the cartridge

// Reads of the ROM in memory, 256 bytes at a time
function pagedReader(e) {
  const pages = new Map();
  const r8 = async (a) => {
    const base = a - (a % 256);
    let p = pages.get(base);
    if (!p) { p = await e.rr(base, 256); pages.set(base, p); }
    return p[a - base];
  };
  const r16 = async (a) => (await r8(a)) | ((await r8(a + 1)) << 8);
  const r32 = async (a) => ((await r8(a)) | ((await r8(a + 1)) << 8) | ((await r8(a + 2)) << 16) | ((await r8(a + 3)) << 24)) >>> 0;
  return { r8, r16, r32 };
}

// [{ g, m, header }] of every map in the ROM's group lists
async function allMaps(rd) {
  const out = [];
  for (let g = 0; g < GROUPS; g++) {
    const list = ((await rd.r32(NAMES.gMapGroups + g * 4)) ^ GROUPS_KEY) >>> 0;
    if (!inRom(list)) continue;
    const next = g + 1 < GROUPS ? ((await rd.r32(NAMES.gMapGroups + (g + 1) * 4)) ^ GROUPS_KEY) >>> 0 : NAMES.gMapGroups;
    const n = inRom(next) && next > list ? Math.min(256, (next - list) / 4) : 0;
    for (let m = 0; m < n; m++) {
      const header = await rd.r32(list + m * 4);
      if (inRom(header)) out.push({ g, m, header });
    }
  }
  return out;
}

// The guide A's client holds, without its names (only their length): shops as [id, price, name length, in points, decoration], gifts as [kind, id, q, c, m, name length]
const guideOf = async (e) => JSON.parse(await e.lua(`local v = coop.client:x_view() v = v and v.rg
  if not v then return "null" end
  local o = { g = v.g, m = v.m, sh = {}, gf = {} }
  for i, row in ipairs(v.sh or {}) do local r = {} for j, t in ipairs(row) do r[j] = { t.i, t.p, #t.n, t.u or 0, t.d or 0 } end o.sh[i] = r end
  for i, t in ipairs(v.gf or {}) do o.gf[i] = { t.k, t.i, t.q, t.c == nil and -1 or t.c, t.m or 0, #t.n } end
  return require("lib.json").encode(o)`));

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const sb1 = await d.A.r32(A.gSaveBlock1Ptr);
  const here = await d.A.rr(sb1 + 4, 2);
  try {
    await d.connect();
    const rd = pagedReader(d.A);
    const data = parseStoryData(readFileSync(dataFile('storyscan.lua'), 'utf8'));
    data.noDecor = !NAMES.gDecorations;
    const kinds = { item: 1, mon: 2, egg: 3 };
    const rows = [];
    for (const m of await allMaps(rd)) {
      const r = await mapShopsGifts(rd, data, m.header);
      // a map the game's own player never reaches is left out of the sample when the game names it (PLACE.guideSkip: a game's
      // Emerald leftovers)
      if ((r.marts.length || r.decos.length || r.points.length || r.gifts.length) && !(PLACE.guideSkip ?? []).includes(`${m.g}:${m.m}`)) rows.push({ ...m, ...r });
    }
    const gifts = rows.flatMap((r) => r.gifts);
    t.note(`the ROM's scripts (${REC.id}): ${rows.length} maps with something; ${rows.reduce((n, r) => n + r.marts.length, 0)} shops (${rows.reduce((n, r) => n + r.marts.reduce((k, x) => k + x.items.length, 0), 0)} items); gifts: ${gifts.filter((x) => x.kind === 'item').length} items, ${gifts.filter((x) => x.kind === 'mon').length} Pokemon, ${gifts.filter((x) => x.kind === 'egg').length} eggs; ${gifts.filter((x) => x.may).length} may give, ${gifts.filter((x) => !x.may && x.guard !== null).length} with a received flag`);
    // the sample: one of each kind first, then maps spread over the rest
    const pick = [];
    const add = (r) => { if (r && !pick.includes(r)) pick.push(r); };
    add(rows.find((r) => r.marts.length));
    add([...rows].sort((a, b) => b.marts.reduce((n, x) => n + x.items.length, 0) - a.marts.reduce((n, x) => n + x.items.length, 0))[0]);
    add(rows.find((r) => r.marts.length > 1));
    add(rows.find((r) => r.gifts.some((x) => x.kind === 'item' && !x.may && x.guard !== null)));
    add(rows.find((r) => r.gifts.some((x) => x.may)));
    add(rows.find((r) => r.gifts.some((x) => x.kind === 'mon')));
    add(rows.find((r) => r.gifts.some((x) => x.kind === 'egg')));
    add(rows.find((r) => r.gifts.some((x) => x.hide !== 0)));
    add(rows.find((r) => r.gifts.some((x) => !x.may && x.guard === null)));
    add(rows.find((r) => r.decos.length));
    add(rows.find((r) => r.points.length));
    for (let i = 0; pick.length < SAMPLE && i < rows.length; i++) add(rows[Math.floor((i * 7919) % rows.length)]);
    for (let i = 0; pick.length < SAMPLE && i < rows.length; i++) add(rows[i]);

    const before = await flagsAndVars(d.A);
    await d.A.lua('coop.extras({ rg = true })');
    const bad = [];
    let nBlank = 0, nPoints = 0, nDecos = 0, nShops = 0, nItems = 0, nGifts = 0, nMarks = 0, nMay = 0;
    for (const r of pick) {
      await d.A.w8(sb1 + 4, r.g); await d.A.w8(sb1 + 5, r.m);
      let v = null;
      const at = await d.until(async () => { v = await guideOf(d.A); return v !== null && v.g === r.g && v.m === r.m; }, { max: 600 });
      if (at < 0) { bad.push(`${r.g}:${r.m} no guide`); continue; }
      // shops: the marts, then the decoration shops, then one shop of what a Battle Frontier point counter sells (priced in points)
      const wantShops = [...r.marts.map((x) => ({ ids: x.items, deco: 0, pts: 0 })), ...r.decos.map((x) => ({ ids: x.items, deco: 1, pts: 0 }))];
      if (r.points.length) wantShops.push({ ids: r.points.map((x) => x.id), deco: 0, pts: 1, rows: r.points });
      if (v.sh.length !== wantShops.length) bad.push(`${r.g}:${r.m} shops ${v.sh.length} vs ${wantShops.length}`);
      for (let s = 0; s < wantShops.length; s++) {
        const ws = wantShops[s], want = ws.ids, got = v.sh[s] ?? [];
        nShops++;
        if (got.length !== want.length) { bad.push(`${r.g}:${r.m} shop ${s} items ${got.length} vs ${want.length}`); continue; }
        for (let k = 0; k < want.length; k++) {
          let price, blank = false, deco = ws.deco;
          if (ws.pts) { price = ws.rows[k].cost; deco = ws.rows[k].kind === 'decor' ? 1 : 0; nPoints++; }
          else if (ws.deco) { price = want[k] > 120 ? 0 : await rd.r16(NAMES.gDecorations + want[k] * 32 + 20); nDecos++; }
          else {
            price = want[k] > ITEM_MAX ? 0 : await rd.r16(A.gItems + want[k] * ITEM_SIZE + PRICE_AT);
            // a table row of zeros has no name to show
            blank = want[k] <= ITEM_MAX && (await rd.r16(A.gItems + want[k] * ITEM_SIZE)) === 0 && (await rd.r16(A.gItems + want[k] * ITEM_SIZE + 2)) === 0;
          }
          nItems++;
          if (blank) nBlank++;
          if (got[k][0] !== want[k] || got[k][1] !== price || got[k][3] !== ws.pts || got[k][4] !== deco || (got[k][2] <= 0 && !blank)) bad.push(`${r.g}:${r.m} shop ${s} #${k}: ${JSON.stringify(got[k])} vs ${want[k]} ${ws.pts ? 'BP' : '$'}${price}`);
        }
      }
      // gifts
      if (v.gf.length !== r.gifts.length) bad.push(`${r.g}:${r.m} gifts ${v.gf.length} vs ${r.gifts.length}`);
      for (let k = 0; k < r.gifts.length; k++) {
        const w = r.gifts[k], got = v.gf[k];
        if (!got) continue;
        const id = w.kind === 'item' ? w.item : w.species, q = w.kind === 'item' ? w.qty : w.kind === 'mon' ? w.level : 0;
        const mark = w.guard === null ? -1 : (await flag(d.A, w.guard)) === 1 ? 1 : 0;
        const may = w.may || (w.hide !== 0 && (await flag(d.A, w.hide)) === 1) ? 1 : 0;
        nGifts++; nMarks += mark >= 0 ? 1 : 0; nMay += may;
        if (got[0] !== kinds[w.kind] || got[1] !== id || got[2] !== q || got[3] !== mark || got[4] !== may || got[5] <= 0) {
          bad.push(`${r.g}:${r.m} gift ${k}: ${JSON.stringify(got)} vs ${w.kind} ${id} ${q} mark ${mark} may ${may}`);
        }
      }
    }
    t.note(`${pick.length} sampled maps: ${nShops} shops, ${nItems} shop items (${nBlank} on a blank table row; ${nDecos} decorations, ${nPoints} point-counter items), ${nGifts} gifts (${nMarks} with a received mark, ${nMay} may give)`);
    t.check(`(1) on ${pick.length} sampled maps the guide's shops, prices and gifts equal what the scripts in the ROM hold`,
      bad.length === 0 && pick.length >= 8 && nShops >= 3 && nItems >= 10 && nGifts >= 8 && nMay >= 1 && nMarks >= 1, bad.slice(0, 6).join('; '));

    t.check('(2) the guide writes nothing: the flags and vars are the same after all the reads', (await flagsAndVars(d.A)) === before);

    // (3) a received flag set in the game flips the mark on that gift
    const withMark = pick.find((r) => r.gifts.some((x) => !x.may && x.guard !== null && x.hide === 0));
    if (withMark) {
      const n = withMark.gifts.findIndex((x) => !x.may && x.guard !== null && x.hide === 0);
      await d.A.w8(sb1 + 4, withMark.g); await d.A.w8(sb1 + 5, withMark.m);
      const was = await flag(d.A, withMark.gifts[n].guard);
      const mark = () => guideOf(d.A).then((v) => (v !== null && v.g === withMark.g && v.m === withMark.m ? v.gf[n]?.[3] : undefined));
      await d.until(async () => (await mark()) === was, { max: 600 });
      await setFlag(d.A, withMark.gifts[n].guard);
      const flipped = await d.until(async () => (await mark()) === 1, { max: 600 });
      t.check(`(3) a gift's received mark follows the game's flag (was ${was}, set by hand: now shown)`, flipped >= 0, `map ${withMark.g}:${withMark.m} gift ${n}`);
    } else t.note('(3) skipped: this ROM has no plain gift with a received flag on the sample');
  } finally {
    await d.A.w8(sb1 + 4, here[0]); await d.A.w8(sb1 + 5, here[1]);
    await d.close();
  }
}
