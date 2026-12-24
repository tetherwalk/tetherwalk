// SPDX-License-Identifier: GPL-3.0-or-later

// qol-challenge-settings: quality of life and challenge rules in both games. (1) The defaults: every
// code site the new rules write is the ROM's own and the stub's flag is clear in both games; a personal option (A's text speed and
// running and cycling indoors) changes only A, a shared one (60 Safari Balls) both, and back at the defaults both are the ROM again.
// (2) One encounter per area (Nuzlocke), with each player's encounters 1v1: in each game the first wild Pokémon of Route 101 marks
// the area; the second cannot be caught: the stub refuses the Ball (the game's notice, the Ball not spent). (3) Permadeath: a
// Pokémon of B's at 0 HP goes to B's box of the fallen (the last box, marked); then Soul Link: A's Pokémon at 0 HP goes to A's box
// of the fallen and B's Pokémon met in the same area follows it into B's box, while the rest stay.
// Invented memory setup (it does not exist in the game): each player's Pokémon (givePokemon, with a met location written in),
// Master Balls in the bag, the HP set to 0 in the field, Route 101's opening scene marked as done and the test warp (wild-pair-battle).
// (4) lives counted from the fallen in each game, also after a fresh start of the rules; the unique primary type sends the
// party types to the partner.
// (5) the rule-lock (the partner's yes, a rejection, the "modified" mark in both saves), one Center per town, the heal limit,
// gifts spending their area, the unique primary type refusing a wild Pokémon and the failed first encounter reaching the partner.
// Single sections: COOP_P67=1,2,3,4,5
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, homeBase, givePokemon, warpVia, PLAYER_PARTY, PLAYER_PARTY_COUNT, MON } from '../lib/game.mjs';
import { strong, tap, party, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { route101Done, encounter, runBy } from './wild-pair-battle.mjs';
import { balls, throwBall, menuOf, bagOpen, SHORT } from './wild-pair-catch-one-rule.mjs';
import { sym, dataFile, PLACE, REC, K, SPECIES, FAMILY } from '../lib/addr.mjs';
import { readFileSync, existsSync } from 'node:fs';

export const unlocked = true;
export const title = 'quality of life and challenges: personal and shared options, one encounter per area, permadeath and Soul Link';

const FR = FAMILY === 'frlg'; // FireRed and LeafGreen, every language and revision
const TREECKO = PLACE.evolve.from, TORCHIC = FR ? 4 : SPECIES.TORCHIC, MUDKIP = PLACE.evolveB.from; // Bulbasaur, Charmander and Squirtle on FireRed
const AREAS_OFF = REC.dir && existsSync(dataFile('tweaks.lua')) ? Number(readFileSync(dataFile('tweaks.lua'), 'utf8').match(/areas = { off = (0x[0-9a-f]+) }/)?.[1] ?? 0) : 0;
const STORAGE_PTR = sym('gPokemonStoragePtr'), FALLEN = K.MON_MARK ?? 0xfa11, LAST_BOX = (K.PC_BOXES ?? 14) - 1; // pret, bench only (lib/challenge.lua)
// the layouts: pret's 100-byte party Pokemon and 80-byte box one, or a game's flat 76 and 52 (lib/mon.lua flat_layout: species +16, met +30, the fallen mark in the u16 at K.MON_MARK_AT)
const PB = MON.bytes, BOXB = MON.flat ? 52 : 80, HPAT = MON.hp, BOX_SP = MON.flat ? 16 : 32, BOX_MARK = MON.flat ? (K.MON_MARK_AT ?? 50) : 30;
// the fallen mark's bits in the u16 at +30 (lib/mon.lua: all 16 on pret's layout, bit 15 on 1.9.2's packed one)
const MARK_MASK = K.MON_MARK_MASK ?? 0xffff;
const MAPSEC = A.gMapHeader + 0x14;

// A started game's Challenge rules change only with the partner's yes: the guest takes the host's request
async function rule(d, k, v, both = true) {
  const lit = typeof v === 'string' ? `"${v}"` : String(v);
  let ok = await d.A.lua(`return tostring((coop.client:set_rule("${k}", ${lit})))`);
  if (ok === 'false' && await d.until(async () => Number(await d.B.lua('return tostring(#coop.client.reqs)')) > 0, { max: 300 }) >= 0) {
    await d.B.lua('return tostring((coop.client:answer_request(coop.client.reqs[1].id, true)))');
    ok = (await d.until(async () => (await d.A.lua(`return tostring(coop.client:_rules().${k})`)) === String(v), { max: 300 })) >= 0 ? 'true' : 'false';
  }
  const got = both ? await d.until(async () => (await d.B.lua(`return tostring(coop.client:_rules().${k})`)) === String(v), { max: 300 }) : 0;
  if (ok !== 'true' || got < 0) throw new Error(`rule ${k} = ${v}: set ${ok}, reaches B ${got >= 0}`);
}
// The same rules' code sites as lib/tweaks.lua has them on this ROM (a site its data give no address is not there: names.lua says why
// and which phase ports it): "key have original want" each, want = the halfword the rule's value `v` writes (the original otherwise)
const RULE_KEYS = ['own_indoors', 'own_autorun', 'egg_hatch', 'egg_rate', 'safari_balls', 'safari_steps', 'nickname'];
const romSites = async (e, v = {}) => (await e.lua(`local mem, v, out = coop.client.env.mem, { ${Object.entries(v).map(([k, x]) => `${k} = ${typeof x === 'string' ? `"${x}"` : x}`).join(', ')} }, {}
local keys = {}; for _, k in ipairs({ ${RULE_KEYS.map((k) => `"${k}"`).join(', ')} }) do keys[k] = true end
for _, c in ipairs(require("lib.tweaks").CODE) do
  if keys[c[3]] then out[#out + 1] = string.format("%s:%x:%x:%x", c[3], mem.read16(c[1]), c[2], c[4][v[c[3]]] or c[2]) end
end
return table.concat(out, " ")`)).split(' ').filter(Boolean).map((s) => { const [key, have, orig, want] = s.split(':'); return { key, have, orig, want }; });
const showSites = (s) => s.map((c) => `${c.key} ${c.have}`).join(', ');
const sitesAre = (s, keys, field) => s.filter((c) => keys.includes(c.key)).every((c) => c.have === c[field]);
const xflags = (e) => e.lua('return tostring(coop.client.box:u8("XFLAGS"))').then(Number);
const textSpeed = async (e) => (await e.r8((await e.r32(A.gSaveBlock2Ptr)) + 0x14)) & 7;
const hex = (v) => v.toString(16);

// givePokemon leaves personality and id 0 (no encryption, GAEM order): the met location is byte 1 of Misc (+32+37); the
// checksum goes up by it in the high byte
async function give(e, species, slot, count, met) {
  await givePokemon(e, strong(species, [[GROWL, 40], [TACKLE, 35]], { slot, count }));
  const a = PLAYER_PARTY + slot * PB, pid = 24 * (slot + 1);
  // the challenge rules know a Pokémon by its personality: one for each. The same id leaves the data in clear (key 0) and a multiple of 24 keeps its order (GAEM)
  await e.w32(a, pid);
  await e.w32(a + 4, pid);
  if (MON.flat) { await e.w8(a + 30, met); return; } // nothing encrypted, no checksum
  await e.w16(a + 28, ((await e.r16(a + 28)) + (met << 8)) & 0xffff);
  await e.w8(a + 69, met);
}
// box of the fallen: one slot of the last box, "species/mark"
async function fallen(e, slot) {
  const a = (await e.r32(STORAGE_PTR)) + 4 + (LAST_BOX * 30 + slot) * BOXB;
  return `${await e.r16(a + BOX_SP)}/${hex((await e.r16(a + BOX_MARK)) & MARK_MASK)}`;
}

// a game whose PC the mod does not write (PLACE.pc, Radical Red): the fallen stay in the party, marked and at 0 HP. Per party slot
// "species" or "species/fallen"; `down` waits until slot `slot` is
const laid = async (e) => {
  const out = [];
  for (let i = 0; i < (await e.r8(PLAYER_PARTY_COUNT)); i++) {
    const a = PLAYER_PARTY + i * PB, mark = (await e.r16(a + BOX_MARK)) & MARK_MASK;
    out.push(`${await e.r16(a + BOX_SP)}${mark === FALLEN && (await e.r16(a + HPAT)) === 0 ? '/fallen' : ''}`);
  }
  return out.join(',');
};
const down = (d, e, slot, max) => d.until(async () => ((await laid(e)).split(',')[slot] ?? '').endsWith('/fallen'), { max });

// (2) for one game: only `e` goes to the grass spot (PLACE.grass: Route 101, Route 1 on FireRed; the other stays in town: apart, the
// game's 1v1); two wild battles there: the first marks the area, the second refuses the Ball
// the battle's action menu: A through the opening texts until it shows
async function toMenu(d, e) {
  for (let i = 0; i < 60; i++) { if (await menuOf(e, 0)) return i; await tap(d, e, KEY.A, 30); }
  return -1;
}
async function twoEncounters(d, e) {
  for (const g of [d.A, d.B]) await route101Done(g);
  const G = PLACE.grass;
  await warpVia(e, G.group, G.map, G.x, G.y, { adv: (n) => d.step(n) });
  await d.step(60);
  const sec = await e.r8(MAPSEC);
  // the mark of this area: lib/challenge.lua's own reading, and on a game that keeps a bitmap (data tweaks `areas`) the raw bit too
  const flag = async () => {
    const s = await e.lua(`return tostring(require("lib.challenge").area_seen(coop.client.save, ${sec}))`);
    if (!AREAS_OFF) return s === 'true' ? '1' : '0';
    const raw = ((await e.r8((await homeBase(e)) + AREAS_OFF + (sec >> 3))) >> (sec & 7)) & 1;
    return s === String(raw === 1) ? String(raw) : `mismatch ${s}/${raw}`;
  };
  const r = { sec: hex(sec), before: await flag() };
  r.legs1 = await encounter(d, e);
  r.m1 = await toMenu(d, e);
  r.x1 = await xflags(e); r.after = await flag();
  r.run1 = await runBy(d, e, 0);
  r.legs2 = await encounter(d, e);
  r.m2 = await toMenu(d, e);
  r.x2 = await xflags(e);
  const q0 = await balls(e);
  r.open = await throwBall(d, e, 0);
  await d.step(60);
  r.q = `${q0}->${await balls(e)}`; r.inBag = await bagOpen(e);
  for (let i = 0; i < 20 && !(await menuOf(e, 0)); i++) await tap(d, e, KEY.B, 40);
  r.run2 = await runBy(d, e, 0);
  return r;
}

export default async function (t, states) {
  const want = (n) => !process.env.COOP_P67 || process.env.COOP_P67.split(',').includes(String(n));
  // COOP_QOL_CHALLENGE_SETTINGS_PROFILE=<profile id> turns on every rule that profile sets on this game (harness/probes/data/profiles-<id>.json)
  // in sections 2 and 3 first, so the one-encounter and permadeath/Soul Link checks run with the whole profile in force, not alone
  const BG = process.env.COOP_QOL_CHALLENGE_SETTINGS_PROFILE ? JSON.parse(readFileSync(new URL(`../probes/data/profiles-${REC.id}.json`, import.meta.url), 'utf8'))[process.env.COOP_QOL_CHALLENGE_SETTINGS_PROFILE] : null;
  const bg = async (d) => { if (BG) for (const [k, v] of Object.entries(BG)) await rule(d, k, v); };

  if (want(1)) {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      await d.step(40);
      const def = [await romSites(d.A), await romSites(d.B)], x = [await xflags(d.A), await xflags(d.B)];
      const ts0 = [await textSpeed(d.A), await textSpeed(d.B)];
      t.check('(1) defaults: in both games every code site of the new rules is the ROM\'s and the stub\'s flags are clear',
        def.every((s) => (s.length > 0 || !!PLACE.tweaksNone) && sitesAre(s, RULE_KEYS, 'orig')) && x[0] === 0 && x[1] === 0, `A ${showSites(def[0])}; B ${showSites(def[1])}; XFLAGS ${x}`);
      const speed = ts0[0] === 2 ? 'slow' : 'fast', wantTs = speed === 'fast' ? 2 : 0;
      await rule(d, 'own_text_speed', speed, false);
      await rule(d, 'own_indoors', 'both', false);
      await rule(d, 'safari_balls', 60);
      await d.step(40);
      const on = [await romSites(d.A, { own_indoors: 'both', safari_balls: 60 }), await romSites(d.B, { safari_balls: 60 })];
      const ts = [await textSpeed(d.A), await textSpeed(d.B)];
      const indoors = (s) => s.filter((c) => c.key === 'own_indoors');
      t.check('(1) personal options only in A: text speed and running and cycling indoors (the sites this ROM has); B keeps its own',
        ts[0] === wantTs && ts[1] === ts0[1] && (indoors(on[0]).length > 0 || !!PLACE.tweaksNone) && sitesAre(on[0], ['own_indoors'], 'want') && sitesAre(on[1], ['own_indoors'], 'orig'),
        `text speed A ${ts0[0]}->${ts[0]}, B ${ts0[1]}->${ts[1]}; indoors A ${showSites(indoors(on[0]))}, B ${showSites(indoors(on[1]))}`);
      const balls60 = (s) => s.filter((c) => c.key === 'safari_balls');
      if (balls60(on[0]).length === 0) t.note('(1) 60 Safari Balls: this ROM has no safari_balls site (names.lua gives the phase that ports it)');
      else t.check('(1) a shared option in both games: 60 Safari Balls', on.every((s) => sitesAre(s, ['safari_balls'], 'want')), `A ${showSites(balls60(on[0]))}, B ${showSites(balls60(on[1]))}`);
      await rule(d, 'own_indoors', 'original', false);
      await rule(d, 'safari_balls', 30);
      await d.step(40);
      const back = [await romSites(d.A), await romSites(d.B)];
      t.check('(1) back at the defaults: the ROM\'s code in both games', back.every((s) => sitesAre(s, RULE_KEYS, 'orig')), `A ${showSites(back[0])}; B ${showSites(back[1])}`);
    } finally { await d.close(); }
  }

  if (want(2)) {
    t.note('invented setup: A with a level 50 Treecko and B with a level 50 Mudkip; 5 Master Balls in each bag');
    for (const n of ['A', 'B']) {
      const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
      try {
        await d.connect();
        await bg(d);
        await give(d.A, TREECKO, 0, 1, 0); await give(d.B, MUDKIP, 0, 1, 0);
        await balls(d.A, 5); await balls(d.B, 5);
        await rule(d, 'wild_pairs', 0);
        await rule(d, 'first_encounter', true);
        const r = await twoEncounters(d, n === 'A' ? d.A : d.B);
        const s = JSON.stringify(r);
        t.check(`(2) ${n}: the first wild Pokémon of Route 101 can be caught and marks the area`,
          r.legs1 >= 0 && r.m1 >= 0 && r.x1 === 0 && r.before === '0' && r.after === '1' && r.run1 >= 0, s);
        t.check(`(2) ${n}: the second cannot: the stub refuses the Ball (the game's notice in the bag, or on a game with the throw shortcut only the Ball not spent)`,
          r.legs2 >= 0 && r.m2 >= 0 && (r.x2 & 4) === 4 && r.open && r.q === '5->5' && (!!SHORT || r.inBag) && r.run2 >= 0, s);
      } finally { await d.close(); }
    }
  }

  if (want(3)) {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      await bg(d);
      await give(d.A, TREECKO, 0, 2, 0x11); await give(d.A, TORCHIC, 1, 2, 0x10);
      await give(d.B, MUDKIP, 0, 3, 0x10); await give(d.B, TORCHIC, 1, 3, 0x11); await give(d.B, TREECKO, 2, 3, 0x12);
      t.note('invented setup: A with Treecko (met in area 0x11) and Torchic (0x10); B with Mudkip (0x10), Torchic (0x11) and Treecko (0x12); level 50');
      await rule(d, 'permadeath', true);
      await d.B.w16(PLAYER_PARTY + 2 * PB + HPAT, 0);
      const b1 = PLACE.pc ? await down(d, d.B, 2, 300) : await d.until(async () => (await d.B.r8(PLAYER_PARTY_COUNT)) === 2, { max: 300 });
      await d.step(60);
      const r1 = PLACE.pc ? { b: await laid(d.B), a: await laid(d.A) } : { b: await party(d.B), a: await party(d.A), box: await fallen(d.B, 0), boxA: await fallen(d.A, 0) };
      if (PLACE.pc) t.check('(3) permadeath: B\'s Treecko at 0 HP stays in B\'s party, fallen; A\'s party is untouched',
        b1 >= 0 && r1.b === `${MUDKIP},${TORCHIC},${TREECKO}/fallen` && r1.a === `${TREECKO},${TORCHIC}`, JSON.stringify(r1));
      else t.check('(3) permadeath: B\'s Treecko at 0 HP goes to B\'s box of the fallen (the last box, marked); A\'s party is untouched',
        b1 >= 0 && r1.b === `${MUDKIP},${TORCHIC}` && r1.box === `${TREECKO}/${hex(FALLEN)}` && r1.a === `${TREECKO},${TORCHIC}` && r1.boxA === '0/0',
        JSON.stringify(r1));
      await rule(d, 'soul_link', true);
      await d.step(40);
      await d.A.w16(PLAYER_PARTY + PB + HPAT, 0);
      const a2 = PLACE.pc ? await down(d, d.A, 1, 300) : await d.until(async () => (await d.A.r8(PLAYER_PARTY_COUNT)) === 1, { max: 300 });
      const b2 = PLACE.pc ? await down(d, d.B, 0, 1200) : await d.until(async () => (await d.B.r8(PLAYER_PARTY_COUNT)) === 1, { max: 1200 });
      await d.step(60);
      const r2 = PLACE.pc ? { a: await laid(d.A), b: await laid(d.B), a2, b2 } : { a: await party(d.A), b: await party(d.B), boxA: await fallen(d.A, 0), boxB: await fallen(d.B, 1), a2, b2 };
      if (PLACE.pc) t.check('(3) Soul Link: A\'s Torchic at 0 HP falls in A\'s party; B\'s Mudkip, met in the same area, falls in B\'s',
        a2 >= 0 && b2 >= 0 && r2.a === `${TREECKO},${TORCHIC}/fallen` && r2.b === `${MUDKIP}/fallen,${TORCHIC},${TREECKO}/fallen`, JSON.stringify(r2));
      else t.check('(3) Soul Link: A\'s Torchic at 0 HP goes to A\'s box of the fallen; B\'s Mudkip, met in the same area, follows it into B\'s',
        a2 >= 0 && b2 >= 0 && r2.a === `${TREECKO}` && r2.boxA === `${TORCHIC}/${hex(FALLEN)}` && r2.b === `${TORCHIC}` && r2.boxB === `${MUDKIP}/${hex(FALLEN)}`,
        JSON.stringify(r2));
    } finally { await d.close(); }
  }

  if (want(4)) { // lives and the unique primary type's party types
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      await give(d.A, TREECKO, 0, 2, 0x11); await give(d.A, TORCHIC, 1, 2, 0x10);
      await give(d.B, MUDKIP, 0, 1, 0x10);
      t.note('invented setup: A with Treecko and Torchic, B with Mudkip; level 50');
      const lives = (e) => e.lua('local c = coop.client.challenge return tostring(c.lives) .. "/" .. tostring(c.lives_max)');
      await rule(d, 'lives', 3);
      const l0 = [await d.until(async () => (await lives(d.A)) === '3/3', { max: 600 }), await d.until(async () => (await lives(d.B)) === '3/3', { max: 600 })];
      await d.A.w16(PLAYER_PARTY + PB + HPAT, 0);
      const a1 = await d.until(async () => (await lives(d.A)) === '2/3', { max: 900 });
      await d.step(60);
      const r = { l0, a1, a: await lives(d.A), b: await lives(d.B), party: PLACE.pc ? await laid(d.A) : await party(d.A), box: PLACE.pc ? null : await fallen(d.A, 0) };
      t.check('(4) lives: 3 in both games; A\'s Torchic at 0 HP costs one of A\'s (to the box of the fallen, or fallen in the party), B keeps its 3',
        l0[0] >= 0 && l0[1] >= 0 && a1 >= 0 && r.b === '3/3' && (PLACE.pc ? r.party === `${TREECKO},${TORCHIC}/fallen` : r.party === `${TREECKO}` && r.box === `${TORCHIC}/${hex(FALLEN)}`), JSON.stringify(r));
      // a new client object (what a reconnection or a reload builds) counts the same: the lives are never stored
      await d.A.lua('coop.client.challenge = require("lib.challenge").new(coop.client.challenge.mem, coop.client.save) return "ok"');
      const again = await d.until(async () => (await lives(d.A)) === '2/3', { max: 900 });
      t.check('(4) lives after a fresh start of the rules: still 2, the death counts', again >= 0, await lives(d.A));
      await rule(d, 'unique_type', true);
      const mask = await d.A.lua('return tostring(coop.client.challenge:party_types())');
      const got = await d.until(async () => (await d.B.lua('return tostring(coop.client.challenge.peer_t)')) === mask, { max: 900 });
      t.check('(4) unique primary type: B holds A\'s party types (the "cl" message)', got >= 0 && mask !== '0', `A ${mask}, B ${await d.B.lua('return tostring(coop.client.challenge.peer_t)')}`);
      await rule(d, 'unique_type', false); await rule(d, 'lives', 0);
    } finally { await d.close(); }
  }

  if (want(5)) { // rule-lock, Centers (per town and limited), gifts, the unique primary type, the pair's failed encounter
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      await give(d.A, TREECKO, 0, 2, 0x11); await give(d.A, TORCHIC, 1, 2, 0x10);
      await give(d.B, MUDKIP, 0, 1, 0x10);
      await balls(d.A, 5);
      t.note('invented setup: A with Treecko and Torchic, B with Mudkip; level 50; 5 Master Balls in A\'s bag');
      const modified = (e) => e.lua('return tostring(require("lib.challenge").modified(coop.client.save))');
      for (const e of [d.A, d.B]) await e.lua('coop.client.save:write_flag(require("data.symbols").const.FLAG_SYS_POKEMON_GET, 1) return "ok"'); // the game has started (the starter is chosen)
      await d.step(24);
      const started = await d.A.lua('return tostring(coop.client:_rnd_started())');
      // the rule-lock: a started game's Challenge rule changes only with the partner's yes
      const first = await d.A.lua('local ok, why = coop.client:set_rule("lives_badge", 2) return tostring(ok) .. "|" .. tostring(why)');
      const asked = await d.until(async () => Number(await d.B.lua('return tostring(#coop.client.reqs)')) > 0, { max: 300 });
      await d.B.lua('return tostring((coop.client:answer_request(coop.client.reqs[1].id, false)))');
      await d.step(60);
      const kept = await d.A.lua('return tostring(coop.client:_rules().lives_badge)');
      const m0 = [await modified(d.A), await modified(d.B)];
      t.check('(5) rule-lock: the host\'s change of a Challenge rule waits for the partner; a rejection leaves the rule and no mark',
        started === 'true' && first.startsWith('false|') && asked >= 0 && kept === '0' && m0[0] === '0' && m0[1] === '0', JSON.stringify({ started, first, kept, m0 }));
      await rule(d, 'lives_badge', 2);
      await d.step(60);
      const m1 = [await modified(d.A), await modified(d.B)];
      t.check('(5) rule-lock: with the partner\'s yes the rule changes in both games and both saves are marked modified',
        m1[0] === '1' && m1[1] === '1', JSON.stringify(m1));
      await rule(d, 'lives_badge', 0);
      // one Pokémon Center per town (the nurse\'s visit is the save\'s own counter; the heal is undone from the second one in a town)
      await rule(d, 'centers', 'city');
      // the nurse's visit as the game does it: the counter goes up while her script runs, then the party is healed and the script ends.
      // All in one call (the game's own loop would put the script status back to 2 between two of ours)
      const visit = async (sec) => {
        await d.A.w8(MAPSEC, sec);
        return Number(await d.A.lua(`local cl, S = coop.client, require("data.symbols").addr
          local m = cl.challenge.mem
          m.write16(S.gPlayerParty + ${HPAT}, 3); m.write8(S.sGlobalScriptContextStatus, 0)
          cl.save:add_stat(require("lib.challenge").STAT_CENTER, 1)
          cl:_challenge_tick()
          m.write16(S.gPlayerParty + ${HPAT}, 20); m.write8(S.sGlobalScriptContextStatus, 2)
          cl:_challenge_tick()
          return tostring(m.read16(S.gPlayerParty + ${HPAT}))`));
      };
      await d.step(24);
      const c1 = await visit(0x30), c2 = await visit(0x30), c3 = await visit(0x31);
      t.check('(5) centers "city": the first visit in a town heals, the second does not, another town does', c1 === 20 && c2 === 3 && c3 === 20, `${c1}/${c2}/${c3}`);
      await rule(d, 'centers', 'limit'); await rule(d, 'centers_max', 1);
      await d.step(24);
      const used = Number(await d.A.lua('return tostring(coop.client.save:stat(require("lib.challenge").STAT_CENTER))'));
      await d.A.lua(`coop.client.save:add_stat(require("lib.challenge").STAT_CENTER, ${Math.max(0, 1 - used)}) return "ok"`);
      await d.step(24);
      const l1 = await visit(0x32);
      t.check('(5) centers "limit": over the count the heal is undone', used >= 1 && l1 === 3, `used ${used}, hp ${l1}`);
      await rule(d, 'centers', 'unlimited');
      // gifts: a Pokémon new to the party spends the area it was met in
      await rule(d, 'first_encounter', true); await rule(d, 'gifts_count', true);
      await d.step(24);
      await d.A.lua(`local m, pair = coop.client.challenge.mem, require("lib.pair")
        local P = require("data.symbols").addr.gPlayerParty
        local raw = m.readRange(P, ${PB})
        local new
        if require("lib.mon").FLAT then -- the flat struct: personality +0, the met location at +30 (nothing encrypted)
          new = string.pack("<I4", 0x5151) .. raw:sub(5, 30) .. string.char(0x40) .. raw:sub(32)
        else
          local pid, otid = string.unpack("<I4I4", raw)
          local subs = pair.mon_subs(raw)
          subs.M = subs.M:sub(1, 1) .. string.char(0x40) .. subs.M:sub(3)
          new = pair.mon_pack(raw, 0x5151, otid, subs)
        end
        for i = 1, ${PB} do m.write8(P + 2 * ${PB} + i - 1, new:byte(i)) end
        m.write8(require("data.symbols").addr.gPlayerPartyCount, 3)
        return "ok"`); // a third Pokémon, met in area 0x40, joins the party outside a battle
      const seen = (sec) => d.A.lua(`return tostring(require("lib.challenge").area_seen(coop.client.save, ${sec}))`);
      const g = await d.until(async () => (await seen(0x40)) === 'true', { max: 600 });
      t.check('(5) gifts: a Pokémon that joins the party spends its met area', g >= 0, `area 0x40 ${await seen(0x40)}`);
      // the unique primary type: a wild Pokémon of a type the party already has cannot be caught
      await rule(d, 'unique_type', true);
      const refused = await d.A.lua(`local c, m = coop.client.challenge, coop.client.challenge.mem
        local E = require("data.symbols").addr.gEnemyParty
        local P = require("data.symbols").addr.gPlayerParty
        for i = 0, ${PB} - 1 do m.write8(E + i, m.read8(P + ${PB} + i)) end
        m.write32(require("data.symbols").addr.gBattleTypeFlags, 0)
        c.no_catch = false
        c:_encounter(coop.client:_rules(), true)
        return tostring(c.no_catch)`);
      t.check('(5) unique primary type: a wild Torchic is refused when the pair already has a Fire Pokémon', refused === 'true', refused);
      await rule(d, 'unique_type', false);
      // the first encounter per pair: an area failed by A reaches B in the "cl" message
      await rule(d, 'soul_link', true);
      await d.A.lua('require("lib.challenge").mark_failed(coop.client.save, 0x21) coop.client.challenge.scan_at = 0 return "ok"');
      const f = await d.until(async () => (await d.B.lua('local f = coop.client.challenge.peer_f return tostring(f and (f:byte(0x21 // 8 + 1) >> (0x21 % 8)) & 1)')) === '1', { max: 900 });
      t.check('(5) first encounter per pair: the area A failed reaches B (the fallen areas of the "cl" message)', f >= 0, String(f));
    } finally { await d.close(); }
  }
}
