// SPDX-License-Identifier: GPL-3.0-or-later

// trio-reserve-trainer-battle: the reserve's Pokémon in a trio trainer battle. Three emulator hosts in one
// trio room (seats 0, 1, 2) on the trainer's route (PLACE.trainer), as trio-trainer-battle-fighters. A walks into his sight, the three press X in the order
// A, B, C: A and B fight, C is the reserve. C has two Pokémon: the first goes into A's battle party (slot 2), the second into B's
// (slot 5); C's own copies stay in its party and C's controls are held while they are out. Runs:
//   (1) a win: C's two come back as the battle left them (unchanged: they never had to come out), C's hold lets go, and the prize
//       is split in thirds (C's third is B's, A keeps what the rounding leaves)
//   (2) a loss (weak Pokémon everywhere): all three go to their last healing point, healed, and all three pay the trio's loss rule
//       (C's two take the place of the fighter beaten first and C answers their choices)
//   (3) C's connection drops mid-battle: the battle goes on, and when C rejoins its two come back (the master's `rb` waited in the
//       relay's queue)
// Self-contained: it builds its hosts from Duo and Emu (as trio-peers-core to trio-trainer-battle-fighters).
export const unlocked = true;
import { Emu, KEY, LUA_MAIN } from '../lib/emu.mjs';
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { A as SYM, MON, pos, posStr, givePokemon, flag, inOverworld, PLAYER_PARTY, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { PLACE, sym, fn } from '../lib/addr.mjs';
import { queued } from './trio-reserve-replaces-fighter.mjs';

export const title = 'The reserve lends its two Pokémon to the fighters, gets them back, pays or whites out with them, and gets them on rejoin';

const T = PLACE.trainer;
const STATUS = SYM.sGlobalScriptContextStatus;
const lua = (e, x) => e.lua(`return tostring(${x})`);
export const running = async (e) => (await e.r8(STATUS)) !== 2;
export const synced = async (es) => { for (const e of es) if ((await lua(e, 'coop.client:_synced()')) !== 'true') return false; return true; };
export const pairState = (e) => lua(e, 'coop.client.pair.state');
export const hasPick = async (e) => (await lua(e, 'coop.client.bp ~= nil')) === 'true';
export const lendState = (e) => lua(e, 'coop.client.lend and coop.client.lend.state');
export const money = (e) => lua(e, 'coop.client.save:money()').then(Number);
const share = (e) => lua(e, '(function() local r = coop.client.pair.results; r = r[#r]; return r and r.share end)()').then(Number);
const watch = (e) => lua(e, '(function() local v = coop.client:battle_view(); return v and v.watch end)()');
const present = (e, s) => lua(e, `coop.client.peers[${s}].present`);
export const party = async (e) => (await e.rr(PLAYER_PARTY, 2 * MON.bytes)).toString('hex');
const noStats = (hex) => { const b = Buffer.from(hex, 'hex'); for (let m = 0; m * MON.bytes < b.length; m++) { b.fill(0, m * MON.bytes + MON.hp + 2, m * MON.bytes + MON.hp + 14); if (PLACE.pair?.expAll) { b.fill(0, m * MON.bytes + 0x24, m * MON.bytes + 0x28); b.fill(0, m * MON.bytes + 0x38, m * MON.bytes + 0x3E); } } return b.toString('hex'); };
export const sameParty = (x, y) => noStats(x) === noStats(y);
const slotBytes = async (e, s) => (await e.rr(PLAYER_PARTY + s * MON.bytes, MON.bytes)).toString('hex');
export const hp = async (e, s) => { const b = await e.rr(PLAYER_PARTY + s * MON.bytes, MON.bytes); return [b.readUInt16LE(MON.hp), b.readUInt16LE(MON.hp + 2)]; };
export const lossMoney = (m0) => m0 - Math.floor((m0 - Math.floor(m0 / 2)) * 50 / 100); // lib/pair.lua loss_money, money_loss 50
async function route(d, who, steps) { let p; for (const [dir, n] of steps) p = await d.walk(who, dir, n); return p; }

export const STRONG = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[1, 35]], ...(PLACE.pair?.strong ?? {}) };
export const WEAK = { level: 2, exp: 8, hp: 1, stat: 1, moves: [[1, 35]] };
export const MONEY0 = 1000;
const PARTY_MENU = sym('gPartyMenu'), CB2_PARTY_MENU = fn('CB2_UpdatePartyMenu'); // bench only: the cursor's slot at +9 (as ko-own-half)

export async function start(states, mons) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  d.C = await Emu.start({ name: 'C', scripts: [LUA_MAIN] });
  d.ports.set(d.C, await d.net.portFor(d.C));
  await d.C.load(states.route102);
  await checkpointsOn(d.C);
  await d.C.lua('coop.client:set_rule("dialogue", "either")');
  await d.C.lua('require("lib.partner").APART = false; return "ok"');
  await d.C.lua('require("lib.coop").FOURTH_CARD = false; return "ok"');
  await d.step(30);
  const { A, B, C } = d;
  await A.lua(`coop.host("127.0.0.1", ${d.ports.get(A)}, 3)`);
  if ((await d.until(async () => (await lua(A, 'coop.client.room')) !== 'nil', { max: 300 })) < 0) throw new Error('A gets no trio room code');
  const code = await lua(A, 'coop.client.room');
  await B.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(B)})`);
  await d.step(60);
  await C.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(C)})`);
  if ((await d.until(() => synced(d.all), { max: 1200 })) < 0) throw new Error('the three are not together');
  const idle = await d.until(async () => { for (const e of d.all) if ((await running(e)) || (await e.r8(SYM.sLockFieldControls)) !== 0) return false; return true; }, { max: 600 });
  if (idle < 0) throw new Error('the three games do not come free after the join');
  await d.step(30);
  // each fighter has two of its own, so C's go into the battle's slots 2 and 5 (the third of each side)
  for (const e of [A, B]) { await givePokemon(e, { ...mons, slot: 0, count: 2 }); await givePokemon(e, { ...mons, slot: 1, count: 2 }); }
  // C's two differ (HP), so each one's way back to its own slot shows
  await givePokemon(C, { ...mons, slot: 0, count: 2 });
  await givePokemon(C, { ...mons, hp: Math.max(1, mons.hp - 1), slot: 1, count: 2 });
  for (const e of d.all) await e.lua(`coop.client.save:set_money(${MONEY0}); return "ok"`);
  await d.step(60);
  return d;
}

// A walks into the trainer's sight and talks until the card is open in the three games and every seat holds on it
async function openCard(d) {
  const { A, B, C } = d;
  await route(d, A, T.sight);
  for (let i = 0; i < 80 && !(await hasPick(A)); i++) { await A.press(KEY.A, 4, 4); await d.step(14); }
  return d.until(async () => (await hasPick(A)) && (await hasPick(B)) && (await hasPick(C))
    && (await lua(A, '#coop.client:pick_view().hold')) === '3', { max: 900 });
}

async function pressAll(d, order) {
  for (const e of order) {
    const r = await lua(e, 'coop.client:pick_join()');
    if (r !== 'true') throw new Error(`${e.name}'s pick_join gave ${r}`);
    await queued(d, e);
    await d.step(40);
  }
}

// A fighter's Pokémon fainted and the party screen asks for the next one (only in a battle: bb_key on): the cursor walks to the next
// slot it has not tried and A, A sends it; B closes the message a refused one leaves (fainted, or not this side's to send). The
// screen's slots are not the party's (gBattlePartyCurrentOrder), so every slot is tried in turn, as ko-own-half sends slot 4.
const inBattle = async (e) => (await lua(e, 'coop.client.bb_key or "off"')).startsWith('on'); // the game's battle bit (Coop:_trio_bb)
async function sendNext(d, e) {
  const tried = new Set();
  await d.step(120);
  for (let k = 0; k < 24 && (await e.r32(SYM.gMain + 4)) === CB2_PARTY_MENU; k++) {
    const slot = await e.r8(PARTY_MENU + 9);
    if (slot < 6 && !tried.has(slot)) {
      tried.add(slot);
      await e.press(KEY.A, 4, 4); await d.step(40);
      await e.press(KEY.A, 4, 4); await d.step(120);
      if ((await e.r32(SYM.gMain + 4)) === CB2_PARTY_MENU) { await e.press(KEY.B, 4, 4); await d.step(40); }
    } else { await e.press(KEY[PLACE.partyNext ?? 'DOWN'], 4, 4); await d.step(20); }
  }
}

// both fighters press A until back in the world; tick: run every `every` rounds (a check while it lasts, or the reserve's answers)
export async function fight(d, fighters, max = PLACE.pair?.rounds ?? 900, tick = null, every = 10) {
  const back = new Map();
  for (let i = 0; i < max && ![...fighters].every((e) => back.get(e)); i++) {
    if (tick && i % every === 0) await tick();
    for (const e of fighters) {
      back.set(e, await inOverworld(e));
      if (!back.get(e) && (await e.r32(SYM.gMain + 4)) === CB2_PARTY_MENU && (await inBattle(e))) { await sendNext(d, e); continue; }
      await e.keys(back.get(e) ? 0 : KEY.A);
    }
    await d.step(4);
    for (const e of fighters) await e.keys(0);
    await d.step(14);
  }
  return [...fighters].every((e) => back.get(e));
}

// (trio-reserve-replaces-fighter): once a fighter's own two are down the reserve's two take its place and the battle waits for C's choices; C answers
// each with its first move at the first foe, and the first Pokémon that can come in (lib/coop_reserve.lua Coop:reserve_choose)
export async function reserveAnswers(C) {
  await C.lua(`local r = coop.client.rc_req
    if not r then return "none" end
    if r.kind == "mon" then
      for _, x in ipairs(r.mons or {}) do if not x.field and (x.hp or 0) > 0 then coop.reserve_choose({ p = x.slot }); return "mon" end end
      return "none"
    end
    local tg = 1
    for _, f in ipairs(r.foes or {}) do if (f.hp or 0) > 0 then tg = f.b; break end end
    coop.reserve_choose(r.kind == "move" and { m = 0, tg = tg } or { a = "move", m = 0, tg = tg })
    return r.kind`);
}

// the pick up to the battle: A, B fight with C's two in their parties
export async function toBattle(t, d, n) {
  const { A, B, C } = d;
  const open = await openCard(d);
  t.check(`(${n}) A is challenged: the card is open in the three games`, open >= 0, `${open} frames`);
  await pressAll(d, [A, B, C]);
  const began = await d.until(async () => (await pairState(A)) === 'battle' && (await pairState(B)) === 'battle', { max: 1500 });
  return began;
}

// The seats' scenes after a trio whiteout end on presses: FireRed's (FieldCB_RushInjuredPokemonToCenter, then the nurse's or
// Mom's script) runs over 1000 frames of text, Emerald's none. 20 frames a try
const FREE_TRIES = 200;
const PRINTERS = 32, PRINTER_SIZE = 0x24, PRINTER_ACTIVE = 0x1b;
export async function printing(e) {
  const b = await e.rr(sym('sTextPrinters'), PRINTERS * PRINTER_SIZE);
  for (let i = 0; i < PRINTERS; i++) if (b[i * PRINTER_SIZE + PRINTER_ACTIVE]) return true;
  return false;
}

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }

  // ---- (1) a win: C's two come back unchanged, the prize in thirds
  {
    const d = await start(states, STRONG);
    try {
      const { A, B, C } = d;
      const c0 = await party(C), c1 = await slotBytes(C, 0), c2 = await slotBytes(C, 1);
      const began = await toBattle(t, d, 1);
      t.check('(1) A and B fight, C is the reserve (no pair battle there) and its Pokémon are out', began >= 0
        && (await pairState(C)) === 'nil' && (await lendState(C)) === 'out', `${began} frames; C pair ${await pairState(C)} lend ${await lendState(C)}`);
      const aN = await A.r8(PLAYER_PARTY_COUNT), bN = await B.r8(PLAYER_PARTY_COUNT);
      const a2 = await slotBytes(A, 2), b2 = await slotBytes(B, 2);
      t.check('(1) each fighter carries one of C\'s: A\'s battle party slot 2 is C\'s first, B\'s is C\'s second (3 each)',
        aN === 3 && bN === 3 && a2 === c1 && b2 === c2, `A ${aN} B ${bN}; A slot 2 ${a2 === c1 ? 'C1' : a2.slice(0, 16)} B slot 2 ${b2 === c2 ? 'C2' : b2.slice(0, 16)}`);
      const held = await d.until(async () => (await C.r8(SYM.sLockFieldControls)) !== 0, { max: 120 });
      t.check('(1) C\'s controls are held and its party is untouched while its Pokémon are out', held >= 0 && (await party(C)) === c0,
        `lock ${await C.r8(SYM.sLockFieldControls)}`);
      let watched = false;
      const back = await fight(d, [A, B], undefined, async () => { if (!watched) watched = (await watch(C)) === '0'; });
      t.check('(1) while A and B fight, C\'s battle view watches the first fighter\'s battle (watch = seat 0)', watched,
        `watch ${await watch(C)}; C sees A in a battle ${await lua(C, 'coop.client.peers[0].bb ~= nil')}`);
      t.check('(1) A and B win and both return to the world', back && (await flag(A, T.flag)) === 1, `A ${posStr(await pos(A))} B ${posStr(await pos(B))} flag ${await flag(A, T.flag)}`);
      const got = await d.until(async () => (await lendState(C)) === 'nil', { max: 900 });
      await d.step(120);
      t.check('(1) C gets its two back, unchanged (they never came out), in their own slots, 2 Pokémon',
        got >= 0 && sameParty(await party(C), c0) && (await C.r8(PLAYER_PARTY_COUNT)) === 2, `${got} frames; lend ${await lendState(C)}; party ${sameParty(await party(C), c0) ? 'same' : 'changed'}`);
      t.check('(1) C\'s hold lets go: its controls are free', (await C.r8(SYM.sLockFieldControls)) === 0 && !(await running(C)), `lock ${await C.r8(SYM.sLockFieldControls)}`);
      const sa = await share(A), sb = await share(B), gc = (await money(C)) - MONEY0;
      t.check('(1) the prize in thirds: C gains B\'s third, A keeps what the rounding leaves (0 to 2 more)',
        sb > 0 && gc === sb && sa - sb >= 0 && sa - sb <= 2, `A +${sa} B +${sb} C +${gc}`);
    } finally { await d.close(); }
  }

  // ---- (2) a loss: all three to their last healing point, healed, and all three pay
  {
    const d = await start(states, WEAK);
    try {
      const { A, B, C } = d;
      const began = await toBattle(t, d, 2);
      t.check('(2) A and B fight with weak Pokémon, C\'s two are out', began >= 0 && (await lendState(C)) === 'out', `${began} frames; C lend ${await lendState(C)}`);
      const back = await fight(d, [A, B], 1500, () => reserveAnswers(C), 1);
      t.note(`(2) the fighters ${back ? 'are back in the world' : 'did not return'}: A pair ${await pairState(A)} cb2 ${(await A.r32(SYM.gMain + 4)).toString(16)} outcome ${await A.r8(SYM.gBattleOutcome)}`);
      const white = await d.until(async () => (await lendState(C)) === 'nil' && (await inOverworld(C)), { max: 1200 });
      await d.step(200);
      const away = (p) => p && (p.group !== T.group || p.map !== T.map);
      const [pa, pb, pc] = [await pos(A), await pos(B), await pos(C)];
      // a game whose data lacks CB2_WhiteOut (Radical Red) heals the reserve where it stands (lib/coop_pick.lua
      // "heal"): the fighters' own battles end in the game's whiteout, the reserve is not warped
      const cWhites = (await lua(C, 'require("lib.names")("CB2_WhiteOut") ~= false')) === 'true';
      t.check(`(2) the fighters go back to their last healing point (off the route)${cWhites ? ', and so does the reserve' : '; this ROM heals the reserve where it stands'}`,
        white >= 0 && away(pa) && away(pb) && (cWhites ? away(pc) : !away(pc)),
        `${white} frames; A ${posStr(pa)} B ${posStr(pb)} C ${posStr(pc)}`);
      const full = async (e, s) => { const [h, m] = await hp(e, s); return h === m && h > 0; };
      t.check('(2) every party is healed (C\'s two included) and in place', (await full(A, 0)) && (await full(B, 0)) && (await full(C, 0)) && (await full(C, 1))
        && (await C.r8(PLAYER_PARTY_COUNT)) === 2, `A ${await hp(A, 0)} B ${await hp(B, 0)} C ${await hp(C, 0)} / ${await hp(C, 1)}`);
      const ms = [await money(A), await money(B), await money(C)];
      t.check(`(2) all three pay the trio's rule: ${MONEY0} -> ${lossMoney(MONEY0)}`, ms.every((m) => m === lossMoney(MONEY0)), `A ${ms[0]} B ${ms[1]} C ${ms[2]}`);
      // FireRed's whiteout ends in the Center's own scene (FieldCB_RushInjuredPokemonToCenter): its text goes on with B, as a player's
      let free = false;
      const loose = new Set(); // the seats seen with their controls free under a message
      for (let i = 0; i < FREE_TRIES && !free; i++) {
        free = true;
        for (const e of d.all) {
          const lock = await e.r8(SYM.sLockFieldControls), msg = await printing(e);
          if (lock === 0 && msg) loose.add(e.name);
          if (lock !== 0 || msg || (await running(e))) { free = false; await e.press(i % 2 ? KEY.B : KEY.A, 4, 4); }
        }
        await d.step(20);
      }
      const locks = `locks ${await A.r8(SYM.sLockFieldControls)}/${await B.r8(SYM.sLockFieldControls)}/${await C.r8(SYM.sLockFieldControls)}`;
      t.check('(2) the trainer stays undefeated', (await flag(A, T.flag)) === 0, `flag ${await flag(A, T.flag)}`);
      t.check('(2) the three are free', free, locks);
      t.check('(2) no seat has its controls free while a message waits for a press', loose.size === 0, [...loose].join(', ') || 'none');
    } finally { await d.close(); }
  }

  // ---- (3) C drops mid-battle: the battle goes on, and C's two come back on rejoin
  {
    const d = await start(states, STRONG);
    try {
      const { A, B, C } = d;
      const c0 = await party(C);
      const began = await toBattle(t, d, 3);
      t.check('(3) A and B fight with C\'s two', began >= 0 && (await lendState(C)) === 'out' && (await A.r8(PLAYER_PARTY_COUNT)) === 3,
        `${began} frames; C lend ${await lendState(C)}`);
      await C.lua('coop.client._may_reconnect = function() return false end; return "ok"');
      d.net.cut(C);
      const gone = await d.until(async () => (await present(A, 2)) === 'false' && (await present(B, 2)) === 'false', { max: 600 });
      t.check('(3) C drops: A and B see seat 2 away and their battle goes on', gone >= 0 && (await pairState(A)) === 'battle' && (await pairState(B)) === 'battle',
        `${gone} frames; A pair ${await pairState(A)} B pair ${await pairState(B)}`);
      const back = await fight(d, [A, B]);
      t.check('(3) A and B win without C and return to the world', back && (await flag(A, T.flag)) === 1, `flag ${await flag(A, T.flag)}`);
      await d.step(120);
      const m0 = await money(C);
      t.check('(3) while away C still waits for them: nothing came back', (await lendState(C)) === 'out' && m0 === MONEY0, `lend ${await lendState(C)} money ${m0}`);
      await C.lua('coop.client._may_reconnect = nil; return "ok"');
      const rejoin = await d.until(async () => (await present(A, 2)) === 'true' && (await synced(d.all)), { max: 1800 });
      t.check('(3) C rejoins seat 2 by itself', rejoin >= 0 && (await lua(C, 'coop.client.seat')) === '2', `${rejoin} frames`);
      const got = await d.until(async () => (await lendState(C)) === 'nil', { max: 900 });
      await d.step(120);
      const sb = await share(B), gc = (await money(C)) - MONEY0;
      t.check('(3) on rejoin C gets its two back (unchanged, 2 in the party) and its third of the prize',
        got >= 0 && sameParty(await party(C), c0) && (await C.r8(PLAYER_PARTY_COUNT)) === 2 && sb > 0 && gc === sb,
        `${got} frames; lend ${await lendState(C)}; party ${sameParty(await party(C), c0) ? 'same' : 'changed'}; B +${sb} C +${gc}`);
      t.check('(3) C is free afterwards', (await C.r8(SYM.sLockFieldControls)) === 0, `lock ${await C.r8(SYM.sLockFieldControls)}`);
    } finally { await d.close(); }
  }
}
