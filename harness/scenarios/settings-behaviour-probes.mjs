// SPDX-License-Identifier: GPL-3.0-or-later

// settings-behaviour-probes: behaviour probes for settings that were proved by wiring only. Each section sets the option off and on
// through the client (as the portal does) and reads the effect from the emulator's memory or the game's own result:
//   (1) last_mon_turns off: the pair's last Pokémon is chosen for by the player it stands with on
//       every turn (on, they alternate: pair-last-mon-choice), and the master decides no turn "in turns" (the stub's counter stays 0);
//   (2) traded_bonus: the x1.5 EXP of a Pokémon whose OT is not its player: a traded one earns 1.5 times a non-traded one, and with the
//       option off the same traded Pokémon earns what the non-traded one does;
//   (3) wild_scaled "highest": a wild Pokémon is raised to the level of the party's strongest (off: the route's own levels);
//   (4) both_bikes: a bag with one bike gets the other (Emerald only: FireRed has one);
//   (5) mono_p2 (only Player 2's wild battles refuse a Ball that is not that type) and shiny_clause (a shiny wild is never refused);
//   (6) lives_badge: the lives each badge adds;
//   (7) wipe "retry": a lost pair battle takes both games back to the newest joint checkpoint (the default whiteout does not).
// Invented memory setup (it does not exist in the game): each player's Pokémon (givePokemon), HP and levels, a shiny wild one written
// over the real one while the battle starts, badge flags and money set directly. Single sections: COOP_P231=1,2,3,4,5,6,7
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, BM, MON, givePokemon, giveOwn, benchOptions, warpVia, setFlag, bagCount, giveItem, inOverworld, pos, posStr, PLAYER_PARTY } from '../lib/game.mjs';
import { startBattle, enemyMoves, fightToEnd, strong, chooseMove, waitTurn, GROWL, TACKLE, MOVE_CURSOR } from './pair-battle-switches.mjs';
import { confirmMove } from './pair-battle-levelup.mjs';
import { battleSetup, chooser, lastAlone, tame, MB, C3_TURNS } from './pair-last-mon-choice.mjs';
import { last } from './wild-pair-battle.mjs';
import { route101Done, encounter, runBy, money } from './wild-pair-battle.mjs';
import { menuOf } from './wild-pair-catch-one-rule.mjs';
import { tap } from './joint-save.mjs';
import { PLACE, REC, K, SPECIES } from '../lib/addr.mjs';
import { readFileSync } from 'node:fs';

export const unlocked = true;
export const title = 'behaviour of the options only wired before: last_mon_turns, traded_bonus, wild_scaled, both_bikes, mono_p2, shiny_clause, lives_badge, wipe retry';
export const skip = () => (PLACE.settingsMons ? 'a game has its own rules for these, outside the public release' : undefined);

// the record's lacks (lua/data/roms.lua): an option the game cannot offer is a note with the reason, never a pass
const LACKS = (() => {
  // the record may continue on the next line (bpre's `lacks` does): read from its id to the next record's start
  const src = readFileSync(new URL('../../lua/data/roms.lua', import.meta.url), 'utf8');
  const at = src.indexOf(`id = "${REC.id}"`);
  const row = at < 0 ? '' : src.slice(at).split(/\{ id = "/)[0];
  const m = /lacks = \{([^}]*)\}/.exec(row);
  return m ? [...m[1].matchAll(/"([^"]+)"/g)].map((x) => x[1]) : [];
})();
const lacks = (k) => LACKS.includes(k);
// a started game's Challenge rules change only with the partner's yes (the rule-lock, measured by qol-challenge-settings (5)): here the host sets them with the
// consent of both (the third argument), as the host does once the guest has said yes; a game that has not started takes them plainly
const rule = async (d, k, v) => {
  const lit = typeof v === 'string' ? `"${v}"` : String(v);
  const ok = await d.A.lua(`local ok, why = coop.client:set_rule("${k}", ${lit}, true); return tostring(ok) .. " " .. tostring(why)`).then((x) => x.startsWith("true") ? "true" : x);
  const got = await d.until(async () => (await d.B.lua(`return tostring(coop.client:_rules().${k})`)) === String(v), { max: 300 });
  if (ok !== 'true' || got < 0) throw new Error(`rule ${k} = ${v}: set ${ok}, reaches B ${got >= 0}`);
};

const HARMLESS = PLACE.harmlessMove ?? GROWL, FINISH = PLACE.finishMove ?? TACKLE;
const TREECKO = PLACE.evolve.from, MUDKIP = PLACE.evolveB.from;
const want = (n) => !process.env.COOP_P231 || process.env.COOP_P231.split(',').includes(String(n));
const lua = (e, x) => e.lua(`return tostring(${x})`);
const xflags = (e) => e.lua('return tostring(coop.client.box:u8("XFLAGS"))').then(Number);
// the lead's EXP (personality 0: Growth first; giveOwn encrypts the substructures with the OT id, so it is undone here as the game does)
const exp = async (e) => {
  if (MON.flat) return (await e.r32(PLAYER_PARTY + 8)) >>> 11;
  const raw = await e.rr(PLAYER_PARTY, 100), key = PLACE.monPlain || K.MON_PLAIN ? 0 : raw.readUInt32LE(4) ^ raw.readUInt32LE(0);
  return ((raw.readUInt32LE(36) ^ key) & (K.MON_EXP_MASK ?? 0xFFFFFFFF)) >>> 0;
};

// ---- (1) last_mon_turns off and on -------------------------------------------------------------------------------------------------
// A knocks out an opponent on turn 1 and B's Mudkip faints from poison: A's Treecko is left. With the option on B chooses turn 2, A turn 3, B
// turn 4 (pair-last-mon-choice: whoever has knocked out fewer starts, then they alternate); with the option off A, on whose side the lone Treecko is,
// chooses every turn and the stub decides no turn "in turns" (its counter stays 0).
async function lastMon(states, on) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const weak = { level: 50, exp: 117360, hp: 1, stat: 300, moves: [[HARMLESS, 40]], ...PLACE.pair?.noLevel };
    await givePokemon(d.A, strong(TREECKO, [[HARMLESS, 40], [FINISH, 35]], PLACE.pair?.noLevel));
    await givePokemon(d.B, { ...weak, species: MUDKIP });
    await d.B.w32(PLAYER_PARTY + MON.status, 8); // poisoned: it faints at the end of turn 1
    await rule(d, 'last_mon_turns', on);
    await d.step(30);
    await startBattle(d);
    await battleSetup(d, 2);
    const flag = Number(await lua(d.A, 'coop.client.box:u8("RULES")'));
    await d.A.w8(MOVE_CURSOR, 1); // the knockout move (the move menu is not open yet: the arrow would not move it)
    await chooseMove(d, d.A, 0, 1); await confirmMove(d, d.A, 0);
    await chooseMove(d, d.B, 2, 0); await confirmMove(d, d.B, 2);
    await waitTurn(d, { fresh: true });
    await lastAlone(d).catch(() => {});
    await d.step(on ? 0 : 120);
    const got = [];
    for (let turn = 2; turn <= 4; turn++) {
      const c = await chooser(d, 0);
      got.push(c.who);
      const e = c.who === 'A' ? d.A : c.who === 'B' ? d.B : null;
      if (!e) break;
      await tame(d);
      await chooseMove(d, e, 0, 0); await confirmMove(d, e, 0);
      await waitTurn(d, { fresh: true });
    }
    return { flag, got: got.join(','), turns: await d.A.r8(C3_TURNS) };
  } finally { await d.close(); }
}
async function section1(t, states) {
  const on = await lastMon(states, true), off = await lastMon(states, false);
  t.check('(1) last_mon_turns on: the lone Treecko is chosen for in turns, B, A, B, and the stub counts them',
    on.got === 'B,A,B' && on.turns >= 3 && (on.flag & 16) === 0, `RULES ${on.flag}; choosers ${on.got}; turns decided in turns ${on.turns}`);
  t.check('(1) last_mon_turns off (default): the stub flag is set (RULES bit 4) and A, whose side the Treecko is on, chooses turns 2, 3 and 4, no turn in turns',
    off.got === 'A,A,A' && off.turns === 0 && (off.flag & 16) === 16, `RULES ${off.flag}; choosers ${off.got}; turns decided in turns ${off.turns}`);
}

// ---- (2) traded_bonus ----------------------------------------------------------------------------------------------------------
// The same pair battle on Route 102 / 1 (EXP pair 100, EXP x2 so that a small award shows the x1.5): A's Pokémon is "traded" (givePokemon
// writes no OT: it is another trainer's) or A's own (giveOwn). The first EXP award of A's lead is read from its own struct; the
// Pokémon sits just under a level so the battle does not level it up part-way (as level-cap-exp-realistic).
const [LEVEL, EXP_L] = REC.id === 'rr41' ? [14, 1614] : [15, 2036];
async function expBattle(states, { own, rules }) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const mv = [[HARMLESS, 40], [FINISH, 35]];
    const slow = REC.id === 'rr41'; // Radical Red's own cap (15) clips a medium-slow level 14's award: slow growth (Larvitar, Dratini) has room
    const mon = { level: LEVEL, exp: slow ? 3431 : EXP_L, hp: 200, stat: 300 };
    await benchOptions(d);
    const give = own ? giveOwn : givePokemon;
    await give(d.A, strong(slow ? 246 : TREECKO, mv, mon));
    await givePokemon(d.B, strong(slow ? 147 : MUDKIP, mv, mon));
    for (const [k, v] of Object.entries({ exp_pair: 100, exp_mult: 200, ...rules })) await rule(d, k, v);
    await d.step(30);
    const x0 = await exp(d.A);
    await startBattle(d);
    await enemyMoves(d, HARMLESS);
    const awards = [];
    const step = d.step.bind(d);
    let seen = x0;
    d.step = async (n) => { const r = await step(n); const x = await exp(d.A); if (x !== seen) { awards.push(x - seen); seen = x; } return r; };
    await fightToEnd(d, { max: 3000 });
    return { first: awards[0] ?? 0, awards, res: await last(d.A) };
  } finally { await d.close(); }
}
async function section2(t, states) {
  const traded = await expBattle(states, { own: false, rules: {} });
  const off = await expBattle(states, { own: false, rules: { traded_bonus: false } });
  const own = await expBattle(states, { own: true, rules: {} });
  const show = (r) => `first award ${r.first} (awards ${r.awards.slice(0, 4)}), result ${r.res}`;
  t.check('(2) traded_bonus on (default): a traded Pokémon earns 1.5 times what the option off gives it', off.first > 0 && traded.first > off.first && Math.abs(traded.first / off.first - 1.5) <= 0.2,
    `traded ${show(traded)}; option off ${show(off)}; ratio ${(traded.first / off.first).toFixed(2)}`);
  t.check('(2) traded_bonus off: the traded Pokémon earns what the same Pokémon of its own player does (no bonus either way)', own.first > 0 && Math.abs(off.first - own.first) <= 1,
    `option off, traded ${show(off)}; own Pokémon, option on ${show(own)}`);
}

// ---- wild battles on the grass (3 and 5) -----------------------------------------------------------------------------------------------
// One game of the pair walks the grass alone (wild_pairs 0: the game's own 1v1) with `e`'s party; `wild(e)` walks to an encounter, reads
// what the battle shows once the action menu is up and runs away. A: the host (Player 1); B: the guest (Player 2).
const SHOTS = process.env.COOP_PROBE_SHOTS; // screenshots go outside the repo, only when this names the folder
const shot = async (e, name) => { if (SHOTS) await e.shot(`${SHOTS}/${name}.png`); };
async function grass(states, { party = [], walker = 'A' } = {}) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  await d.connect();
  for (const g of [d.A, d.B]) await route101Done(g);
  const e = walker === 'A' ? d.A : d.B;
  party.forEach((m, i) => { m.slot = i; m.count = i + 1; });
  for (const m of party) await givePokemon(e, m);
  await d.A.lua('return tostring((coop.client:set_rule("wild_pairs", 0)))');
  const G = PLACE.grass;
  await warpVia(e, G.group, G.map, G.x, G.y, { adv: (n) => d.step(n) });
  await d.step(60);
  return { d, e };
}
async function wild(d, e, { picture, shiny: inject = false } = {}) {
  const leg = await encounter(d, e);
  let m = -1;
  for (let i = 0; i < 60 && m < 0; i++) { if (await menuOf(e, 0)) m = i; else await tap(d, e, KEY.A, 30); }
  // a shiny wild Pokémon: the enemy's personality is replaced by one that is shiny (same order of substructures, re-packed by the mod's own
  // layout code), and the challenge rules judge the battle again, as they do when a battle starts
  if (inject) {
    const done = await e.lua(`local m, mon = coop.client.tweaks.env.mem, require("lib.mon")
local raw = m.readRange(${A.gEnemyParty}, ${MON.bytes})
local pid, otid = string.unpack("<I4I4", raw)
local X = (otid & 0xFFFF) ~ (otid >> 16)
for lo = 0, 0xFFFF do
  for k = 0, 7 do
    local pid2 = ((lo ~ X ~ k) << 16) | lo
    if pid2 % 24 == pid % 24 then
      local s = mon.pack(raw, pid2, otid, mon.subs(raw))
      for i = 0, ${MON.bytes} - 4, 4 do m.write32(${A.gEnemyParty} + i, (string.unpack("<I4", s, i + 1))) end
      local c = coop.client.challenge
      c.battle, c.no_catch = false, false
      return "ok"
    end
  end
end
return "none"`);
    if (done !== 'ok') throw new Error(`no shiny personality: ${done}`);
    await d.step(40); // the challenge rules tick every 8 frames, the mailbox follows
  }
  const level = await e.r8(A.gEnemyParty + MON.level); // the wild Pokémon is the first of the enemy party
  const flags = await xflags(e);
  const types = await e.lua(`local m = coop.client.tweaks.env.mem
local mon = m.readRange(${A.gEnemyParty}, 100)
local sp = require("lib.mon").species(mon)
local i = ${A.gSpeciesInfo ?? K.INFO_TABLE} + sp * ${K.INFO_BYTES ?? 28}
local T, base = require("lib.rules").TYPES, ${K.TYPE_BASE ?? 0}
return T[m.read8(i + 6) - base] .. "," .. T[m.read8(i + 7) - base]`);
  const shiny = await e.lua(`return tostring(require("lib.mon").shiny(coop.client.tweaks.env.mem.readRange(${A.gEnemyParty}, 100)))`);
  if (picture) await shot(e, picture);
  for (let i = 0; i < 20 && !(await menuOf(e, 0)); i++) await tap(d, e, KEY.B, 40);
  const run = await runBy(d, e, 0);
  return { leg, m, level, refused: (flags & 4) === 4, types, shiny, run };
}
const wildOk = (r) => r.leg >= 0 && r.m >= 0 && r.run >= 0;

// ---- (3) wild_scaled -------------------------------------------------------------------------------------------------------------
// A's party: a level 50 Pokémon and a level 20 one (average 35, highest 50). Route 101 / 1 holds levels 2 to 5: off, the battle shows
// those; "average" raises the table to the party's average and "highest" to its strongest.
async function section3(t, states) {
  if (lacks('wild_scaled')) return t.note(`(3) wild_scaled: not applicable, ${REC.id} lacks wild_scaled (lua/data/roms.lua; the reason in tools/games/${REC.id}.mjs tweaksOff)`);
  const mv = [[HARMLESS, 40], [FINISH, 35]];
  const { d, e } = await grass(states, { party: [strong(TREECKO, mv), strong(MUDKIP, mv, { level: 20, exp: 8000 })] });
  try {
    const out = {};
    for (const v of ['off', 'average', 'highest']) {
      await rule(d, 'wild_scaled', v);
      await d.step(60); // the tune of the wild tables runs every 8 frames
      const r = await wild(d, e, { picture: `wild_scaled-${REC.id}-${v === 'off' ? 'off' : v === 'highest' ? 'on' : 'average'}` });
      out[v] = r;
    }
    const party = [];
    for (let i = 0; i < 2; i++) party.push(await e.r8(PLAYER_PARTY + i * MON.bytes + MON.level));
    // the levels the record really gave (a game's own rules move the invented ones: 90 and 22 there)
    const avg = Math.floor((party[0] + party[1]) / 2), top = Math.max(...party);
    const lv = (v) => `${v} ${out[v].level}${wildOk(out[v]) ? '' : ' (no battle)'} (party levels ${party.join(',')})`;
    t.check('(3) wild_scaled off: the wild Pokémon keeps the route\'s own level (at most 10)', wildOk(out.off) && out.off.level <= 10, lv('off'));
    t.check(`(3) wild_scaled average: the wild level follows the party's average (${avg}, within 4)`, wildOk(out.average) && Math.abs(out.average.level - avg) <= 4, lv('average'));
    t.check(`(3) wild_scaled highest: the wild level follows the party's strongest (${top}, within 4)`, wildOk(out.highest) && Math.abs(out.highest.level - top) <= 4, lv('highest'));
  } finally { await d.close(); }
}

// ---- (5) mono_p2 and shiny_clause ---------------------------------------------------------------------------------------------------
// Player 2 (the guest) walks the grass with mono_p2 "fire": the wild Pokémon of Route 101 / 1 is not Fire, so the Ball is refused (the
// stub's XFLAGS bit 4) in B and not in A (A is Player 1, ruled by mono_p1 "any"). Then a shiny wild Pokémon, as above: with shiny_clause it
// can always be caught, without it the type rule refuses it as it does any other.
async function section5(t, states) {
  const mv = [[HARMLESS, 40], [FINISH, 35]];
  const notFire = async (d, e, opts) => {
    let r = await wild(d, e, opts);
    for (let i = 0; i < 3 && wildOk(r) && r.types.split(',').includes('fire'); i++) r = await wild(d, e, { ...opts, picture: undefined });
    return r;
  };
  {
    const { d, e } = await grass(states, { party: [strong(MUDKIP, mv)], walker: 'B' });
    try {
      await rule(d, 'mono_p2', 'fire');
      await d.step(60);
      const on = await notFire(d, e, {});
      t.check('(5) mono_p2 fire: Player 2 (the guest) cannot catch a wild Pokémon that is not Fire (Ball refused)', wildOk(on) && on.refused, JSON.stringify(on));
      await rule(d, 'mono_p2', 'any');
      await d.step(60);
      const off = await wild(d, e, {});
      t.check('(5) mono_p2 any: the same player can catch it again', wildOk(off) && !off.refused, JSON.stringify(off));
      await rule(d, 'mono_p2', 'fire');
      await d.step(60);
      const noSh = await notFire(d, e, { shiny: true });
      t.check('(5) shiny_clause off: a shiny wild Pokémon is refused by the type rule like any other', wildOk(noSh) && noSh.shiny === 'true' && noSh.refused, JSON.stringify(noSh));
      await rule(d, 'shiny_clause', true);
      await d.step(60);
      const sh = await notFire(d, e, { shiny: true });
      t.check('(5) shiny_clause on: the shiny wild Pokémon can always be caught (not refused) with the same type rule', wildOk(sh) && sh.shiny === 'true' && !sh.refused, JSON.stringify(sh));
      const plain = await notFire(d, e, {});
      t.check('(5) shiny_clause on: a wild Pokémon that is not shiny is still refused by the type rule', wildOk(plain) && plain.shiny === 'false' && plain.refused, JSON.stringify(plain));
    } finally { await d.close(); }
  }
  {
    const { d, e } = await grass(states, { party: [strong(TREECKO, mv)], walker: 'A' });
    try {
      await rule(d, 'mono_p2', 'fire');
      await d.step(60);
      const r = await wild(d, e, {});
      t.check('(5) mono_p2 fire does not bind Player 1: the host catches a non-Fire wild Pokémon (Ball not refused)', wildOk(r) && !r.refused, JSON.stringify(r));
    } finally { await d.close(); }
  }
}

// ---- (4) both_bikes ------------------------------------------------------------------------------------------------------------------
// A holds the Mach Bike only. Off, the Acro Bike never arrives; on, the mod gives it (a Bag gift, the game's own message) within a few
// seconds. Emerald only: FireRed has one bicycle, so Radical Red lack the option.
async function section4(t, states) {
  if (lacks('both_bikes')) return t.note(`(4) both_bikes: not applicable, ${REC.id} lacks both_bikes (FireRed has one bicycle: lua/data/roms.lua)`);
  const [MACH, ACRO] = bikes();
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await giveItem(d.A, MACH, 1, 'key');
    await d.step(300);
    const off = [await bagCount(d.A, MACH), await bagCount(d.A, ACRO)];
    t.check('(4) both_bikes off: with a Mach Bike the Acro Bike never comes', off[0] === 1 && off[1] === 0, `Mach ${off[0]}, Acro ${off[1]} after 300 frames`);
    await rule(d, 'both_bikes', true);
    const got = await d.until(async () => (await bagCount(d.A, ACRO)) === 1, { max: 900 });
    await d.step(120);
    await shot(d.A, `both_bikes-${REC.id}-on`);
    t.check('(4) both_bikes on: the Acro Bike arrives in A\'s bag and the Mach Bike stays', got >= 0 && (await bagCount(d.A, MACH)) === 1 && (await bagCount(d.A, ACRO)) === 1,
      `Acro after ${got} frames; Mach ${await bagCount(d.A, MACH)}, Acro ${await bagCount(d.A, ACRO)}; B's bag: Mach ${await bagCount(d.B, MACH)}, Acro ${await bagCount(d.B, ACRO)}`);
  } finally { await d.close(); }
}
function bikes() { // Emerald's two (lua/data/symbols.lua gifts.bikes of this ROM's data: Mach, Acro)
  const dir = REC.dir ? `${REC.dir}/` : '';
  const src = readFileSync(new URL(`../../lua/data/${dir}symbols.lua`, import.meta.url), 'utf8');
  const m = /bikes = \{ (\d+), (\d+) \}/.exec(src);
  if (!m) throw new Error('no bike pair in this ROM\'s data');
  return [Number(m[1]), Number(m[2])];
}

// ---- (6) lives_badge --------------------------------------------------------------------------------------------------------------------
// A started game's challenge rules change only with the partner's yes (the rule-lock): the host asks, the guest answers (as qol-challenge-settings).
async function lockedRule(d, k, v) {
  const lit = typeof v === 'string' ? `"${v}"` : String(v);
  let ok = await d.A.lua(`return tostring((coop.client:set_rule("${k}", ${lit})))`);
  if (ok === 'false' && await d.until(async () => Number(await d.B.lua('return tostring(#coop.client.reqs)')) > 0, { max: 300 }) >= 0) {
    await d.B.lua('return tostring((coop.client:answer_request(coop.client.reqs[1].id, true)))');
    ok = (await d.until(async () => (await d.A.lua(`return tostring(coop.client:_rules().${k})`)) === String(v), { max: 300 })) >= 0 ? 'true' : 'false';
  }
  const got = await d.until(async () => (await d.B.lua(`return tostring(coop.client:_rules().${k})`)) === String(v), { max: 300 });
  if (ok !== 'true' || got < 0) throw new Error(`rule ${k} = ${v}: set ${ok}, reaches B ${got >= 0}`);
}
// lives 3 and the badges A holds: lives_badge adds that many lives per badge (the maximum is lives + badges x lives_badge)
async function section6(t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const mv = [[HARMLESS, 40], [FINISH, 35]];
    await givePokemon(d.A, strong(TREECKO, mv)); await givePokemon(d.B, strong(MUDKIP, mv));
    const lives = (e) => e.lua('local c = coop.client.challenge return tostring(c.lives) .. "/" .. tostring(c.lives_max)');
    const reads = async (want) => (await d.until(async () => (await lives(d.A)) === want, { max: 900 })) >= 0 ? want : await lives(d.A);
    await lockedRule(d, 'lives', 3);
    const none = await reads('3/3');
    const badge1 = Number(await d.A.lua('return tostring(require("data.symbols").const.BADGE1_FLAG)'));
    await setFlag(d.A, badge1); await setFlag(d.A, badge1 + 1);
    await lockedRule(d, 'lives_badge', 2);
    const two = await reads('7/7');
    await lockedRule(d, 'lives_badge', 1);
    const one = await reads('5/5');
    await lockedRule(d, 'lives_badge', 0);
    const zero = await reads('3/3');
    t.check('(6) lives 3, no badge: 3 lives whatever lives_badge is', none === '3/3', none);
    t.check('(6) lives_badge 2 with 2 badges: 3 + 2 x 2 = 7 lives; lives_badge 1: 5; lives_badge 0: back to 3', two === '7/7' && one === '5/5' && zero === '3/3', `2: ${two}; 1: ${one}; 0: ${zero}`);
    // a fallen Pokémon costs one of the new total
    await lockedRule(d, 'lives_badge', 2);
    await reads('7/7');
    await givePokemon(d.A, strong(TREECKO, mv, { slot: 1, count: 2 }));
    for (const at of [0, 4]) await d.A.w32(PLAYER_PARTY + MON.bytes + at, 24); // not the first one's personality (qol-challenge-settings)
    await d.A.w16(PLAYER_PARTY + MON.bytes + MON.hp, 0);
    const fell = await reads('6/7');
    t.check('(6) a fallen Pokémon costs one of the 7 lives', fell === '6/7', fell);
  } finally { await d.close(); }
}

// ---- (7) wipe "retry" --------------------------------------------------------------------------------------------------------------------
// Both games take a joint checkpoint (slot 1) with 3001 money; A's money is then set to 7777 and the pair loses its battle on Route 102.
// With "retry" both games load the checkpoint: A's money is 3001 again (the loaded game), and the log says so. With "whiteout" (the
// default) the load never happens, A keeps what the whiteout leaves of its 7777 and both games wake up at their last heal place (the
// native whiteout: pair_end ends the battle with CB2_EndTrainerBattle / CB2_EndWildBattle, which run CB2_WhiteOut on a loss).
async function lostBattle(states, wipe) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const mv = [[HARMLESS, 40], [FINISH, 35]], weak = { hp: 1, stat: 1 };
    await benchOptions(d);
    await givePokemon(d.A, strong(TREECKO, mv, weak)); await givePokemon(d.B, strong(MUDKIP, mv, weak));
    for (const e of [d.A, d.B]) await e.lua('coop.client.save:set_money(3001); return "ok"');
    await rule(d, 'exp_pair', 100);
    await lockedRule(d, 'wipe', wipe);
    await d.until(async () => (await lua(d.A, 'coop.client:_cp_calm()')) === 'true' && (await lua(d.B, 'coop.client:_cp_calm()')) === 'true', { max: 900 });
    const saved = await d.A.lua('return tostring((coop.client:cp_save(1)))');
    const joint = `local c = coop.client; for _, i in ipairs(c.cp and c.cp_pair and c.cp:ids(c.cp_pair) or {}) do if c.cp_both[i] then return "yes" end end return "no"`;
    const cp = await d.until(async () => (await d.A.lua(joint)) === 'yes', { max: 900 });
    await d.step(120);
    for (const e of [d.A, d.B]) await e.lua('coop.client.save:set_money(7777); return "ok"');
    const at0 = await pos(d.A), at0B = await pos(d.B);
    await startBattle(d);
    await enemyMoves(d, TACKLE);
    await fightToEnd(d, { max: 3000 });
    const outcome = await last(d.A);
    // after the loss: until the loaded game shows (money back to 3001 in A) or 1800 frames
    // (the whiteout's own text waits for A on some games, as a player would press it: Radical Red locks the field until then)
    let back = -1;
    for (let i = 0; i < 40 && back < 0; i++) {
      back = await d.until(async () => (await money(d.A)) === 3001, { max: 45 });
      if (back < 0) await tap(d, d.A, KEY.A, 20);
    }
    await d.step(60);
    const why = await d.A.lua(`local c = coop.client; local m = c.env.mem; return tostring(#c.pair.results) .. " n" .. tostring(c.wipe_n) .. " due" .. tostring(c.wipe_due) .. " still" .. tostring(c:_cp_still()) .. " ig" .. tostring(c.ingame) .. " ow" .. tostring(c.save:overworld()) .. " ctx" .. m.read8(${A.sGlobalScriptContextStatus}) .. " lock" .. m.read8(${A.sLockFieldControls}) .. " idle" .. tostring(c.box:idle()) .. " sv" .. c.box:u8("SV_STATE") .. " busy" .. tostring(c.pair:busy()) .. " pbr" .. tostring(c.pb_request) .. tostring(c.pb_fallback) .. " nat" .. tostring(c.native_save) .. " pend" .. tostring(c.pending) .. " back" .. tostring(c.back)`);
    return { why, saved, cp, outcome, back, mA: await money(d.A), mB: await money(d.B), at0: posStr(at0), at1: posStr(await pos(d.A)), at0B: posStr(at0B), at1B: posStr(await pos(d.B)),
      loaded: d.A.hasLog(/the pair lost, both games load/, 0) };
  } finally { await d.close(); }
}
async function section7(t, states) {
  const ret = await lostBattle(states, 'retry'), def = await lostBattle(states, 'whiteout');
  const show = (r) => `cp_save ${r.saved}, joint checkpoint after ${r.cp} frames; battle result ${r.outcome}; money A ${r.mA}, B ${r.mB} (set to 7777 after the checkpoint); A at ${r.at0} before the battle, ${r.at1} after; B at ${r.at0B}, then ${r.at1B}; money back after ${r.back} frames; "both games load" logged ${r.loaded}; state ${r.why}`;
  t.check('(7) wipe retry: the pair lost, and both games load the joint checkpoint (A and B back to 3001 money, A where the checkpoint was)', ret.cp >= 0 && ret.outcome !== '1' && ret.back >= 0 && ret.mA === 3001 && ret.mB === 3001 && ret.loaded && ret.at1 === ret.at0, show(ret));
  t.check('(7) wipe whiteout (default): the same loss loads nothing (no "both games load" line, A keeps what the whiteout leaves of the 7777; A and B both wake up at their last heal place, as in the original)', def.cp >= 0 && def.outcome !== '1' && !def.loaded && def.mA !== 3001 && def.mA > 0 && def.at1 !== def.at0 && def.at1B !== def.at0B, show(def));
}

export default async function (t, states) {
  t.note(`${REC.id}: lacks ${['both_bikes', 'wild_scaled', 'candy_cap'].filter(lacks).join(', ') || 'none of the probed options'}`);
  if (want(1)) await section1(t, states);
  if (want(2)) await section2(t, states);
  if (want(3)) await section3(t, states);
  if (want(4)) await section4(t, states);
  if (want(5)) await section5(t, states);
  if (want(6)) await section6(t, states);
  if (want(7)) await section7(t, states);
}
