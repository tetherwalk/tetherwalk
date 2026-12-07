#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// Static survey of the route guide's shops and NPC gifts over a whole ROM.
//
//   node tools/guide-scan.mjs <id> [--maps] [--may]
//
// <id>     a record of lua/data/roms.lua (bpee, bpre, bpes, ...)
// default  prints the totals: maps with a shop / gifts, shops, shop items, decoration shops, point-counter items, gifts (plain, with a received flag, "may give")
// --maps   one line per map with something
// --may    lists the "may give" gifts (map key, kind, id, the reason is the script's story state)
// The dump is found by SHA-1 (tools/story-lib.mjs findRom); never copied, never written. Output holds ids only, no ROM text.
import { loadGame } from './story-lib.mjs';
import { mapShopsGifts } from './guide-ref.mjs';

export async function survey(id, opt = {}) {
  const g = loadGame(id);
  const rd = { r8: async (a) => g.r8(a) ?? 0, r16: async (a) => g.r16(a) ?? 0, r32: async (a) => g.r32(a) ?? 0 };
  const rows = [];
  for (const m of g.maps) {
    const r = await mapShopsGifts(rd, g.data, m.header);
    if (r.marts.length || r.decos.length || r.points.length || r.gifts.length) rows.push({ key: m.key, name: m.name, ...r });
  }
  return rows;
}

async function main() {
  const [id, ...flags] = process.argv.slice(2);
  if (!id) { console.error('usage: node tools/guide-scan.mjs <id> [--maps] [--may]'); process.exit(2); }
  const rows = await survey(id);
  const gifts = rows.flatMap((r) => r.gifts.map((x) => ({ ...x, key: r.key, name: r.name })));
  const marts = rows.flatMap((r) => r.marts.map((x) => ({ ...x, key: r.key })));
  const kind = (k) => gifts.filter((x) => x.kind === k);
  const decos = rows.flatMap((r) => r.decos), points = rows.flatMap((r) => r.points);
  console.log(`${id}: ${rows.length} maps; ${marts.length} shops (${marts.reduce((n, m) => n + m.items.length, 0)} items); ` +
    `${decos.length} decoration shops (${decos.reduce((n, m) => n + m.items.length, 0)} items); ${points.length} point-counter items; ${gifts.length} gifts:` +
    ` items ${kind('item').length}, Pokemon ${kind('mon').length}, eggs ${kind('egg').length}; with a received flag ${gifts.filter((x) => x.guard !== null && !x.may).length},` +
    ` plain without ${gifts.filter((x) => x.guard === null && !x.may).length}, may give ${gifts.filter((x) => x.may).length}`);
  if (flags.includes('--maps')) {
    for (const r of rows) console.log(`${r.key} ${r.name}: shops ${r.marts.map((m) => m.items.length).join('+') || 0}, decorations ${r.decos.map((m) => m.items.length).join('+') || 0}, points ${r.points.length}, gifts ${r.gifts.length}`);
  }
  if (flags.includes('--may') || flags.includes('--all')) {
    for (const x of gifts) {
      if (!flags.includes('--all') && !x.may) continue;
      const what = x.kind === 'item' ? `item ${x.item} x${x.qty}` : x.kind === 'mon' ? `species ${x.species} L${x.level}` : `egg ${x.species}`;
      console.log(`${x.may ? 'MAY ' : x.guard !== null ? 'FLAG' : 'PLAIN'} ${x.key} ${x.name} ${what}${x.guard !== null ? ` guard ${x.guard}` : ''}${x.may ? ` why ${x.why.join(',')}` : ''}`);
    }
  }
}
if (process.argv[1] && import.meta.url.endsWith(process.argv[1].split('/').pop())) main();
