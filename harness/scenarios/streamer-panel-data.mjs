// SPDX-License-Identifier: GPL-3.0-or-later

// streamer-panel-data: the streamer panel's data. The portal's streamer panel (stream_panel.gd) draws
// what the OBS view draws, from the status line, and asks the game for it with the extras call tests/ui/check_ui_overlays_stream.gd pins: the OBS
// snapshot only, no HP feed, progress, counters or route guide.
// (1) With only that call on, A's status line carries A's own snapshot and B's within 600 frames (10 s), and the party icons of both
//     teams arrive as status lines go by.
// (2) A Pokémon at 0 HP in A's party is in A's fallen list (the snapshot's graveyard), and the line carries the panel's counters' source.
// (3) Nothing more is asked of the partner: A wants only the snapshot ("o"), and B was asked for nothing else.
//   COOP_ROM=<FireRed English rev0> [COOP_PATCH=<Radical Red 4.1 .ups>] COOP_LOCAL=.local-<id> node harness/run.mjs streamer-panel-data
import { Duo } from '../lib/duo.mjs';
import { givePokemon } from '../lib/game.mjs';

export const title = 'Streamer panel: the panel\'s call alone brings both snapshots, the icons and the fallen, and asks the partner for nothing more';
export const unlocked = true;
export function skip() { return undefined; }

// the exact call the portal sends with only the streamer panel on (tests/ui/check_ui_overlays_stream.gd, extras_prefs.gd lua_call)
const MS1_CALL = 'coop.extras({hp=false,pr=false,st=false,ff=1,ob=true,ac=true})';
const MINE = [{ species: 4, hp: 30 }, { species: 25, hp: 0 }, { species: 7, hp: 25 }]; // Charmander, Pikachu (fallen), Squirtle
const THEIRS = [{ species: 1, hp: 30 }, { species: 12, hp: 28 }];                       // Bulbasaur, Butterfree

const PREFIX = '@@coop-status ';
// a status line over 3500 bytes (the OBS icons, the rules) goes out as numbered pieces "@@coop-part <seq> <i>/<n> <slice>"
// (lib/logline.lua, the message filter); the portal puts them back together, and so does this
const PART = /^@@coop-part (\d+) (\d+)\/(\d+) ([\s\S]*)$/;
function statusLines(e, from) {
  const out = [], parts = new Map();
  const take = (text) => {
    if (!text.startsWith(PREFIX)) return;
    try { out.push(JSON.parse(text.slice(PREFIX.length))); } catch { /* a cut line is not the portal's either */ }
  };
  for (const l of e.logs.slice(from)) {
    const m = PART.exec(l);
    if (m) {
      const [, seq, i, n, slice] = m;
      const got = parts.get(seq) ?? { n: Number(n), s: [] };
      got.s[Number(i) - 1] = slice;
      parts.set(seq, got);
      if (got.s.filter((x) => x !== undefined).length === got.n) { parts.delete(seq); take(got.s.join('')); }
    } else take(l);
  }
  return out;
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    t.note(`invented setup: A's party ${MINE.map((m) => `${m.species}@${m.hp}`).join(' ')}, B's party ${THEIRS.map((m) => `${m.species}@${m.hp}`).join(' ')}`);
    for (const [i, m] of MINE.entries()) await givePokemon(d.A, { species: m.species, level: 10 + i, hp: m.hp, slot: i, count: MINE.length });
    for (const [i, m] of THEIRS.entries()) await givePokemon(d.B, { species: m.species, level: 20 + i, hp: m.hp, slot: i, count: THEIRS.length });

    const from = d.A.logs.length;
    await d.A.lua(MS1_CALL);
    const icons = new Set();
    let last = null;
    const want = [...MINE, ...THEIRS].map((m) => String(m.species));
    // the icons come from the ROM's icon tables (lib/obs.lua O:icon); a ROM whose data lack one of the three sends none, and the panel
    // draws its placeholder squares
    const hasIcons = (await d.A.lua('local o = require("lib.obs"); return tostring(not not (o.ICON_TABLE and o.ICON_PAL_INDEX and o.ICON_PALETTES))')) === 'true';
    const used = await d.until(async () => {
      for (const s of statusLines(d.A, from)) {
        const ob = s.x?.ob;
        if (!ob) continue;
        for (const k of Object.keys(ob.ic ?? {})) icons.add(k);
        if (ob.me?.p && ob.peer?.p) last = ob;
      }
      return !!last && last.me.p.length === MINE.length && last.peer.p.length === THEIRS.length && (!hasIcons || want.every((k) => icons.has(k)));
    }, { max: 600 });

    // (1) both snapshots and every party icon on the status line within 10 s
    t.check('(1) with only the panel\'s call on, A\'s status line carries A\'s and B\'s snapshots within 600 frames',
      !!last && last.me.p.length === MINE.length && last.peer.p.length === THEIRS.length,
      last ? `after ${used} frames: me ${last.me.p.map((p) => p.s).join(',')} / peer ${last.peer.p.map((p) => p.s).join(',')}` : `no snapshot pair (${used})`);
    const one = statusLines(d.A, from).map((s) => s.x?.ob?.ic).find((ic) => ic && Object.keys(ic).length);
    const hexLen = one ? Object.values(one)[0].length : 0;
    if (hasIcons) {
      t.check('(1) the party icons of both teams arrived on the status line within the same 600 frames',
        want.every((k) => icons.has(k)), `icons: ${[...icons].sort().join(',')}; wanted ${want.join(',')}`);
      t.check('(1) an icon is 512+32 bytes of hex (frame 0 and its palette)', hexLen === 2 * (512 + 32), `${hexLen} hex characters`);
    } else {
      t.note(`this ROM's data lack an icon table (lib/obs.lua ICON_TABLE / ICON_PAL_INDEX / ICON_PALETTES): the panel draws placeholders`);
      t.check('(1) a ROM without icon tables sends no icon (the panel keeps its placeholders, nothing half-drawn)',
        icons.size === 0, `icons: ${[...icons].sort().join(',')}`);
    }

    // (2) the fallen list
    const dead = last?.me?.d ?? [];
    t.check('(2) the Pokémon at 0 HP is in A\'s fallen list (graveyard) and its party entry reads 0 HP',
      dead.some((z) => z[0] === 25) && last?.me?.p?.[1]?.h === 0, `graveyard ${JSON.stringify(dead)}; slot 1 ${JSON.stringify(last?.me?.p?.[1])}`);
    t.check('(2) the line carries no HP feed, progress, counters or route guide (the panel did not ask for them)',
      statusLines(d.A, from).every((s) => !s.x || (s.x.peer === undefined && s.x.me === undefined && s.x.st === undefined && s.x.rg === undefined)),
      JSON.stringify(Object.keys(statusLines(d.A, from).at(-1)?.x ?? {})));

    // (3) nothing more asked of the partner
    const sent = await d.A.lua('return coop.client.x.want_sent');
    const asked = JSON.parse(await d.B.lua('return require("lib.json").encode(coop.client.x.pw)'));
    t.check('(3) A asks the partner for the snapshot alone ("o"), and B holds no other wish of A\'s',
      sent === 'o' && asked.o === true && !asked.h && !asked.g && !asked.s, `want_sent "${sent}", B's pw ${JSON.stringify(asked)}`);
  } finally { await d.close(); }
}
