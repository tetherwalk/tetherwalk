// SPDX-License-Identifier: GPL-3.0-or-later

import { writeFileSync } from 'node:fs';
import { Duo } from '../lib/duo.mjs';
import { givePokemon } from '../lib/game.mjs';
import { site, REC } from '../lib/addr.mjs';

export const title = 'Feed API v1.1: a party Pokémon\'s types, nature and held item name are read from the ROM';
export const unlocked = true;
export function skip() { return undefined; }

const MS1_CALL = 'coop.extras({hp=false,pr=false,st=false,ff=1,ob=true,ac=true})';
// personality values keep the substructure order 0 (pv % 24 = 0): growth first; the nature is pv % 25 (480: Bold, 24: Quirky, 0: Hardy)
// species (national numbers 1..251 are the same in every Gen 3 game), the item (139: Oran Berry), the personality value
const MINE = [{ species: 25, hp: 30, item: 139, pv: 480 }, { species: 6, hp: 40, item: 0, pv: 24 }]; // Pikachu, Bold; Charizard, Quirky
const THEIRS = [{ species: 1, hp: 30, item: 0, pv: 0 }];                                          // Bulbasaur, Hardy
// the words the ROM's own text tables give (types 13, natures 5, item 139) in the languages the bench has dumps for
const WORDS = { en: { elec: /^elec/i, bold: /^bold/i, oran: /oran/i }, es: { elec: /^el[eé]ct/i, bold: /^osada/i, oran: /aranja/i },
  fr: { elec: /^[eé]lectr/i, bold: /^assur/i, oran: /oran/i }, de: { elec: /^elek/i, bold: /^k[uü]hn/i, oran: /sinel/i }, it: { elec: /^elett/i, bold: /^sicura/i, oran: /baccarancia/i } };
const W = WORDS[REC.lang] ?? WORDS.en;
const TYPE = { 25: [13], 6: [10, 2], 1: [12, 3] }; // Electric; Fire, Flying; Grass, Poison (the type ids of every Gen 3 game)
const has = (name) => { try { return !!site(name); } catch { return true; } };
const HAS_TYPES = has('gTypeNames'), HAS_NATURES = has('gNatureNamePointers');
const PREFIX = '@@coop-status ';
const PART = /^@@coop-part (\d+) (\d+)\/(\d+) ([\s\S]*)$/;
function statusLines(e, from) {
  const out = [], parts = new Map();
  const take = (text) => { if (text.startsWith(PREFIX)) { try { out.push(JSON.parse(text.slice(PREFIX.length))); } catch { /* a cut line */ } } };
  for (const l of e.logs.slice(from)) {
    const m = PART.exec(l);
    if (m) {
      const [, seq, i, n, slice] = m;
      const got = parts.get(seq) ?? { n: Number(n), s: [] };
      got.s[Number(i) - 1] = slice; parts.set(seq, got);
      if (got.s.filter((x) => x !== undefined).length === got.n) { parts.delete(seq); take(got.s.join('')); }
    } else take(l);
  }
  return out;
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    for (const [side, party] of [[d.A, MINE], [d.B, THEIRS]]) {
      for (const [i, m] of party.entries()) {
        await givePokemon(side, { species: m.species, level: 12 + i, hp: m.hp, slot: i, count: party.length, item: m.item });
        // personality and OT id equal: the substructures' key is their XOR, 0, so they stay in the clear
        const at = (await import('../lib/game.mjs')).PLAYER_PARTY + i * 100;
        await side.w32(at, m.pv); await side.w32(at + 4, m.pv);
      }
    }
    const from = d.A.logs.length;
    await d.A.lua(MS1_CALL);
    let last = null;
    const icons = new Set();
    await d.until(async () => {
      for (const s of statusLines(d.A, from)) {
        const ob = s.x?.ob;
        for (const k of Object.keys(ob?.ic ?? {})) icons.add(k);
        if (ob?.me?.p && ob?.peer?.p) last = { ob, line: s };
      }
      // the icons too, so the dump the theme check reads is whole
      return !!last && last.ob.me.p.length === MINE.length && last.ob.peer.p.length === THEIRS.length && icons.size >= 3;
    }, { max: 900 });
    const ob = last?.ob;
    t.check('(1) both snapshots arrived', !!ob, ob ? 'yes' : 'no snapshot pair');
    if (process.env.COOP_M1B_DUMP && last) writeFileSync(process.env.COOP_M1B_DUMP, JSON.stringify(statusLines(d.A, from)));
    const mine = ob?.me?.p ?? [], peer = ob?.peer?.p ?? [];
    t.note(`ty/nt/names: ${JSON.stringify(mine.map((p) => [p.s, p.ty, p.nt, p.it]))} tn ${JSON.stringify(ob?.me?.tn)} nn ${JSON.stringify(ob?.me?.nn)} im ${JSON.stringify(ob?.me?.im)}`);
    const all = [...mine, ...peer];
    const word = (tbl, k) => (tbl && typeof tbl[String(k)] === 'string' ? tbl[String(k)] : '');
    const me = ob?.me ?? {};
    const none = (tbl) => !tbl || Object.keys(tbl).length === 0;
    if (HAS_TYPES) {
      t.check('(1) the species\' types are in the entry, by the ROM\'s type ids',
        all.every((p) => JSON.stringify(p.ty) === JSON.stringify(TYPE[p.s])), JSON.stringify(all.map((p) => [p.s, p.ty])));
      t.check('(1) the ROM\'s own words for the types are there (Electric, Fire, Flying)', [13, 10, 2].every((k) => /^\p{L}{3,}/u.test(word(me.tn, k))), JSON.stringify(me.tn));
    } else t.check('(2) this ROM\'s names table leaves gTypeNames unresolved: no entry carries types and no type word is sent',
      all.length > 0 && all.every((p) => p.ty === undefined) && none(me.tn), `${JSON.stringify(all.map((p) => [p.s, p.ty]))} tn ${JSON.stringify(me.tn)}`);
    if (HAS_NATURES) {
      t.check('(1) the nature is the personality value mod 25', mine[0]?.nt === 5 && mine[1]?.nt === 24 && peer[0]?.nt === 0, JSON.stringify([mine[0]?.nt, mine[1]?.nt, peer[0]?.nt]));
      t.check('(1) the ROM\'s own words for the natures are there (Bold, Quirky)', [5, 24].every((k) => /^\p{L}{3,}/u.test(word(me.nn, k))), JSON.stringify(me.nn));
    } else t.check('(2) this ROM\'s names table leaves gNatureNamePointers unresolved: no entry carries a nature and no nature word is sent',
      all.length > 0 && all.every((p) => p.nt === undefined) && none(me.nn), `${JSON.stringify(all.map((p) => p.nt))} nn ${JSON.stringify(me.nn)}`);
    t.check('(1) the held item\'s own name is there (Oran Berry)', W.oran.test(word(me.im, 139)), JSON.stringify(me.im));
    if (HAS_TYPES && HAS_NATURES) t.check('(1) the words belong to their ids: Electr(ic) for 13, Bold for 5', W.elec.test(word(me.tn, 13)) && W.bold.test(word(me.nn, 5)), `${word(me.tn, 13)} / ${word(me.nn, 5)}`);
  } finally { await d.close(); }
}
