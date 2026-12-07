// SPDX-License-Identifier: GPL-3.0-or-later

// wild-pair-battle: wild pair battles. (1) Together (same map, 6 tiles or less apart): A's encounter starts a 2v2 wild battle
// in both games, with the two wild Pokémon from the map's table and the first 3 standing Pokémon of each one, with no
// menu. Both wild Pokémon end up "seen" in both Pokédexes. One turn is measured. A chooses RUN: the battle ends in both
// (result "ran"), with no money, and each one returns with their team. (2) Apart (B on another map): A's encounter is the
// game's 1v1, B does not even notice: neither does their Pokédex (setting `seen`, "viewer"). (3) Together and with a mass outbreak on Route
// 101 (Seedot): A's encounter is a 2v2 with two outbreak Seedot, in both games.
// Invented memory setup (it does not exist in the game): each player's Pokémon (givePokemon; A with a fainted one
// in slot 1, which must not come in), Route 101's opening scene marked as done, the test warp to Route 101 (warpVia) and, in (3), the outbreak written into A's save
// (SaveBlock1, outbreak* fields, probability 100). Single sections: COOP_P17=1,2,3
import { readFileSync } from 'node:fs';
import { fontWidths } from '../../tools/text-width.mjs';
import { Duo } from '../lib/duo.mjs';
import { KEY, ROM } from '../lib/emu.mjs';
import { A, MON, BM, dexBase, nationalOf, DEX_BYTES, inOverworld, givePokemon, warpVia, setVar, pos, posStr, battleMons, BATTLERS_COUNT, PLAYER_PARTY, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { chooseMove, waitTurn, turnSelect, pairState, strong, ACTION_CURSOR, MOVE_CURSOR, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { sym, PLACE, K, SPECIES, FAMILY, REC } from '../lib/addr.mjs';

export const unlocked = true;

export const title = 'wild: together 2v2 with automatic 3+3 and A running away; apart, the game\'s 1v1';

// pret (bench only)
export const DOUBLE = 0x1, TRAINER = 0x8, RUN = 3;
export const RAN = '4', CAUGHT = '7', WON = '1';
// RUN's place in the action menu where the game has its own, else pret's 3
export const RUN_AT = PLACE.actionMenu?.run ?? RUN;
// the nickname's place in the party struct: pret's +8, a game's flat struct +38 (after the OT name at +31)
const NICK_AT = MON.flat ? 38 : 8;
// Pokédex (pret: struct Pokedex in SaveBlock2 at +0x18; owned +0x10, seen +0x44), by national number - 1; the game's own offsets and block
const DEX_OWNED = K.SB2_DEX_OWNED, DEX_SEEN = K.SB2_DEX_SEEN;
// The grass spot's species (PLACE.grass.nat): Route 101 only has Poochyena (286), Zigzagoon (288) and Wurmple (290), in a range
// where national = internal - 25; FireRed's Route 1 has Kanto species (national = internal)
export const nat = (sp) => { const [lo, hi, off] = PLACE.grass.nat; return sp >= lo && sp <= hi ? sp - off : 0; };
// The flag index is the game's own number (nationalOf): an expansion hack numbers its Pokédex in gSpeciesInfo (Treecko 1, Poochyena 10)
export async function dex(e, sp, which) {
  const n = nat(sp) && (K.INFO_NATDEX !== undefined || PLACE.natTable ? await nationalOf(e, sp) : nat(sp)); // natTable: Radical Red's internal numbers are not the national ones
  if (!n) return -1;
  const p = await dexBase(e);
  return ((await e.r8(p + (which === 'owned' ? DEX_OWNED : DEX_SEEN) + ((n - 1) >> 3))) >> ((n - 1) & 7)) & 1;
}
// The whole Pokédex of a game: caught and seen (SaveBlock2) and the two "seen" copies of SaveBlock1 (pret: seen1, seen2; the
// offsets per ROM, K.SB1_SEEN1/2: Emerald +0x988 and +0x3B24), 52 bytes each
export async function dexBytes(e) {
  const p2 = await dexBase(e), p1 = await e.r32(A.gSaveBlock1Ptr);
  return [await e.rr(p2 + DEX_OWNED, DEX_BYTES), await e.rr(p2 + DEX_SEEN, DEX_BYTES), await e.rr(p1 + K.SB1_SEEN1, DEX_BYTES), await e.rr(p1 + K.SB1_SEEN2, DEX_BYTES)]
    .map((b) => b.toString('hex')).join('|');
}
const LINK_PLAYERS = sym('gLinkPlayers'); // gLinkPlayers (pret, bench only): struct LinkPlayer of 0x1C, name at +8
const cut = (b) => { const k = b.indexOf(0xff); return b.subarray(0, k < 0 ? b.length : k).toString('hex'); };
export const last = (e, f = 'outcome') => e.lua(`local r = coop.client.last_pair; return r and tostring(r.${f}) or "nil"`);
export const money = (e) => e.lua('return tostring(coop.client.save:money())').then(Number);
// species of the 6 team slots (givePokemon does not encrypt: species at +32; MON: the game's struct)
export const six = async (e) => { const out = []; for (let i = 0; i < 6; i++) out.push((await e.rr(PLAYER_PARTY + i * MON.bytes + MON.species, 2)).readUInt16LE(0)); return out.join(','); };
export const party = async (e) => (await six(e)).split(',').slice(0, await e.r8(PLAYER_PARTY_COUNT)).join(',');
// personality of a wild Pokémon (gEnemyParty, slot i)
export const enemyPid = async (e, i) => (await e.rr(A.gEnemyParty + i * MON.bytes, 4)).readUInt32LE(0);
// the enemy party slot of battler b (gBattlerPartyIndexes): in the wild pair battle battler 1 is slot 0 and battler 3 slot 3 on
// Emerald; FireRed's link multi has them the other way round (design A)
export const slotOf = async (e, b) => e.r16(A.gBattlerPartyIndexes + 2 * b);

// Route 101's opening scene (ON_FRAME on VAR_ROUTE101_STATE 0) is a story moment: since the story lock-step it waits
// for both games and the player cannot walk meanwhile. The wild scenarios play after it: the state the starter leaves, 3 (pret,
// bench only: VAR_ROUTE101_STATE = 0x4060).
export const route101Done = async (e) => { if (PLACE.grass.done) await setVar(e, ...PLACE.grass.done); }; // nothing to do on FireRed
// Both to the ROM's grass spot (PLACE.grass: Route 101 on Emerald, Route 1 on FireRed): `walker` (A by default) on it, the
// other one tile behind (Emerald (10,11) and (9,11)). Not on one tile: there the partner's sprite would stand on a free tile
// beside the player and block the walker's way into the grass.
export async function bothToRoute101(d, walker = d.A) {
  const other = walker === d.A ? d.B : d.A, G = PLACE.grass;
  for (const e of [d.A, d.B]) await route101Done(e);
  await warpVia(other, G.group, G.map, G.x - 1, G.y, { adv: (n) => d.step(n) });
  await warpVia(walker, G.group, G.map, G.x, G.y, { adv: (n) => d.step(n) });
  await d.step(60);
}
// `e` walks through the grass (4 tiles right and left) until an encounter: the pair battle starts or
// the game leaves the world. Returns the legs walked or -1.
export async function encounter(d, e, maxLegs = 150) {
  for (let i = 0; i < maxLegs; i++) {
    await d.walk(e, i % 2 ? 'LEFT' : 'RIGHT', 4);
    if ((await pairState(e)) !== 'nil' || !(await inOverworld(e))) return i;
  }
  return -1;
}
// Until both are back in the world, with no pair battle: `runner` (battler rb) chooses RUN; the other, FIGHT with the
// move of slot `mv`. Returns the rounds or -1.
// A move the game refuses at the selection (a wild Taunt forbids Growl; Disable, Torment, no PP) is answered with the game's own
// message, CONTROLLER_PRINTSTRINGPLAYERONLY in that battler's buffer A, and then the move menu again (CONTROLLER_CHOOSEMOVE, the
// buffer rewritten): each new message switches the other one to the other slot of the bench's two moves for the rest of the call
// (choosing the refused move again loops for ever, wild-pair-battle (1) at COOP_NET=80/30 seed 1). The
// refusals' string ids are kept in runBy.refused for the caller's detail.
// An expansion build has no gBattleBufferA: its buffers live in the heap block gBattleResources points to, bufferA at the
// record's BRES_BUFFER_A (decoded per image: 36 on an expansion hack and a game, 32 on a game), read again each time, null while
// that block is not there.
const PRINT_PLAYER_ONLY = 0x11, BUFFER_SIZE = 0x200; // pret: CONTROLLER_PRINTSTRINGPLAYERONLY; one battler's gBattleBufferA
const bufferA = async (e, b) => {
  if (K.BRES_BUFFER_A === undefined) return sym('gBattleBufferA') + b * BUFFER_SIZE;
  const res = await e.r32(sym('gBattleResources'));
  return res ? res + K.BRES_BUFFER_A + b * BUFFER_SIZE : null;
};
export async function runBy(d, runner, rb, mv = 0, max = 1500) {
  const other = runner === d.A ? d.B : d.A, ob = rb === 0 ? 2 : 0;
  let slot = mv, inMessage = false;
  runBy.refused = [];
  for (let n = 0; n < max; n++) {
    const owA = await inOverworld(d.A), owB = await inOverworld(d.B);
    if (owA && owB && (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil') { await d.step(60); return n; }
    if (!(await inOverworld(runner))) { await runner.w8(ACTION_CURSOR + rb, RUN_AT); await runner.keys(KEY.A); }
    if (!(await inOverworld(other))) {
      const bufA = await bufferA(other, ob), message = bufA !== null && (await other.r8(bufA)) === PRINT_PLAYER_ONLY;
      if (message && !inMessage) { slot ^= 1; runBy.refused.push((await other.r16(bufA + 2)).toString(16)); }
      inMessage = message;
      await other.w8(ACTION_CURSOR + ob, 0); await other.w8(MOVE_CURSOR + ob, slot); await other.keys(KEY.A);
    }
    await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
  }
  return -1;
}

// The versus screen's task (InitLinkBattleVsScreen, pret battle_bg.c): data[3] and data[4] hold the balls, 6 bits per link id
// (2 per Pokemon: 01 healthy, 11 fainted, 00 none), ids 0 and 2 the two players, ids 1 and 3 the foes. Sampled while waiting for
// the turn: the values the screen is built from, as "data3/data4" in hexadecimal; null while there is no such task.
const vsTask = async (e) => {
  if (FAMILY !== 'frlg') return null; // Emerald has no link versus screen (no InitLinkBattleVsScreen in pokeemerald.sym): see emMsg*
  const base = sym('gTasks'), fn0 = sym('InitLinkBattleVsScreen') >>> 0;
  for (let i = 0; i < 16; i++) {
    const a = base + i * 0x28, f = await e.r32(a);
    if (((f & ~1) >>> 0) === fn0 && (await e.r8(a + 4))) {
      const b = await e.rr(a + 8, 32);
      return `${b.readUInt16LE(6).toString(16)}/${b.readUInt16LE(8).toString(16)}`;
    }
  }
  return null;
};
// waitTurn that records the versus screen's balls of both games into `seen`
const waitTurnVs = async (d, seen, max) => {
  const r = await d.until(async () => {
    for (const [n, e] of [['A', d.A], ['B', d.B]]) { const v = await vsTask(e); if (v) seen.add(`${n} ${v}`); }
    return turnSelect(d);
  }, { max });
  await d.step(90);
  return r >= 0;
};


// The versus screen's outcome word (FRLG: Huida / Capturado / Derrota). The fix draws it on window 21 (the native non-draw branch uses 22 or 23) (B_WIN_VS_OUTCOME_DRAW,
// 8x2 tiles, 4 bits per pixel); a per-frame callback measures the width in pixels of the ink in that window's bitmap
// (gWindows[21].tileData, pret's gWindows at 0x020204b4 on every FireRed / LeafGreen build) and keeps every width it saw.
// The word's expected width is the sum of its glyph widths read from the ROM (tools/text-width.mjs), the ink is 1 to 3 px
// narrower or wider: "Huida" 28 px against the false "Derrota" 39 px, in the same window.
const GWINDOWS = 0x020204b4, VS_WINDOW = 21, VS_WIN_LEFT = 22, VS_WIN_RIGHT = 23;
const vsWordArm = async (e) => {
  if (FAMILY !== 'frlg') return;
  await e.lua(`_vsw = {}; _vsok = true
    callbacks:add("frame", function()
      for _, id in ipairs({${VS_WINDOW}, ${VS_WIN_LEFT}, ${VS_WIN_RIGHT}}) do
        local w = ${GWINDOWS} + id * 12
        local data = emu:read32(w + 8)
        if data >= 0x02000000 and data < 0x03000000 then
          local cols = (id == ${VS_WINDOW}) and 8 or emu:read8(w + 3)
          local rows = emu:read8(w + 4)
          if id == ${VS_WINDOW} and (cols ~= 8 or rows ~= 2) then _vsok = false
          elseif cols * rows > 0 and cols * rows <= 32 then
            local cnt, px = {}, {}
            for t = 0, cols * rows - 1 do for r = 0, 7 do for c = 0, 3 do
              local b = emu:read8(data + t * 32 + r * 4 + c)
              for h = 0, 1 do local v = (h == 0) and (b & 15) or (b >> 4); local x = (t % cols) * 8 + c * 2 + h
                px[#px + 1] = {x, v}; cnt[v] = (cnt[v] or 0) + 1 end
            end end end
            local bg, best, minx, maxx = 0, -1, 999, -1
            for v, n in pairs(cnt) do if n > best then bg, best = v, n end end
            for _, q in ipairs(px) do if q[2] ~= bg then if q[1] < minx then minx = q[1] end if q[1] > maxx then maxx = q[1] end end end
            if maxx >= 0 then _vsw[id .. ":" .. (maxx - minx + 1)] = true end
          end
        end
      end
    end)`);
};
// -> { ok, centre: ink widths seen on window 21, sides: "id:width" seen on the win/lose windows 22 and 23 }
const vsWordGet = async (e) => {
  const ok = await e.lua('return tostring(_vsok)'), s = await e.lua('local t = {}; for k in pairs(_vsw or {}) do t[#t + 1] = k end; table.sort(t); return table.concat(t, ",")');
  const all = s.split(',').filter(Boolean);
  return { ok: ok === 'true', centre: all.filter((x) => x.startsWith('21:')).map((x) => Number(x.slice(3))), sides: all.filter((x) => !x.startsWith('21:')) };
};
// FRLG per language: the word for "ran" (the game's charset letters, e acute as 0x1b)
const RAN_WORD = { rr41: 'Fled', bpre: 'Fled', bpre1: 'Fled', bprs: 'Huida', bprf: 'Fuite', bprd: 'Flucht', bpri: 'Fuga' };
const wordPx = (word) => {
  const w = fontWidths(readFileSync(ROM));
  return [...word].reduce((n, c) => n + w[/[A-Z]/.test(c) ? 0xbb + c.charCodeAt(0) - 65 : 0xd5 + c.charCodeAt(0) - 97], 0);
};

// Emerald: the game has no link versus screen; the end of a pair battle is the battle text box. A per-frame callback keeps every
// distinct string the box was handed (gDisplayedStringBattle, the game's charset) so a flee or a catch can be told from the
// "lost / defeated / out of usable Pokemon" lines that only a wipe-out may print. -> the strings, decoded to ASCII (unknown glyphs: '~')
const emMsgArm = async (e) => {
  if (FAMILY === 'frlg') return;
  await e.lua(`_msg = {}; _msgl = ""
    callbacks:add("frame", function()
      local s = {}
      for i = 0, 119 do local c = emu:read8(${sym('gDisplayedStringBattle')} + i); if c == 0xFF then break end; s[#s + 1] = string.char(c) end
      local h = table.concat(s)
      if h ~= _msgl then _msgl = h; if #h > 0 then _msg[#_msg + 1] = h:gsub(".", function(c) return string.format("%02x", c:byte()) end) end end
    end)`);
};
const emDecode = (hex) => [...hex.match(/../g)].map((h) => {
  const c = parseInt(h, 16);
  if (c === 0) return ' ';
  if (c >= 0xA1 && c <= 0xAA) return String(c - 0xA1);
  if (c >= 0xBB && c <= 0xD4) return String.fromCharCode(65 + c - 0xBB);
  if (c >= 0xD5 && c <= 0xEE) return String.fromCharCode(97 + c - 0xD5);
  return ({ 0xAB: '!', 0xAC: '?', 0xAD: '.', 0xAE: '-', 0xB4: "'", 0xB8: ',', 0xFA: '/', 0xFB: '/', 0xFE: '/', 0xFD: '~', 0xFC: '~' })[c] ?? '~';
}).join('');
const emMsgGet = async (e) => {
  const raw = await e.lua('return table.concat(_msg or {}, "|")');
  return raw.split('|').filter(Boolean).map(emDecode);
};

const { TREECKO, TORCHIC, MUDKIP, SWAMPERT, GROVYLE, COMBUSKEN, MARSHTOMP, SEEDOT } = SPECIES;

export default async function (t, states) {
  const want = (n) => !process.env.COOP_P17 || process.env.COOP_P17.split(',').includes(String(n));
  const mv = [[GROWL, 40], [TACKLE, 35]];

  // ---- (1) together: 2v2 for both, automatic 3+3, Pokédex, one turn measured and A running away
  if (want(1) && PLACE.wildWhy) t.note(`(1) not on this game yet: ${PLACE.wildWhy}`);
  else if (want(1)) {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      await givePokemon(d.A, strong(TREECKO, mv, { slot: 0, count: 4 }));
      await givePokemon(d.A, strong(TORCHIC, mv, { slot: 1, count: 4, hp: 0 }));
      await givePokemon(d.A, strong(MUDKIP, mv, { slot: 2, count: 4 }));
      await givePokemon(d.A, strong(SWAMPERT, mv, { slot: 3, count: 4 }));
      await givePokemon(d.B, strong(GROVYLE, mv, { slot: 0, count: 3 }));
      await givePokemon(d.B, strong(COMBUSKEN, mv, { slot: 1, count: 3 }));
      await givePokemon(d.B, strong(MARSHTOMP, mv, { slot: 2, count: 3 }));
      t.note('invented setup: A with Treecko, Torchic (fainted), Mudkip and Swampert; B with Grovyle, Combusken and Marshtomp; level 50, Growl and Tackle');
      await bothToRoute101(d);
      const m0 = [await money(d.A), await money(d.B)];
      const pa = await pos(d.A), pb = await pos(d.B);
      t.check(`(1) both on ${PLACE.grass.name}, together (gate open)`, pa.map === PLACE.grass.map && pb.map === PLACE.grass.map && (await d.A.lua('return tostring(coop.client.box:u8("GATE_CLOSED"))')) === '0',
        `A ${posStr(pa)}, B ${posStr(pb)}`);
      const legs = await encounter(d, d.A);
      const vsSeen = new Set();
      const turn = await waitTurnVs(d, vsSeen, 3 * 3600);
      // 3 healthy each (the fainted Torchic is left out of the trio): 0x15 per player; one wild Pokemon each: 01 per foe
      if (FAMILY === 'frlg') t.check('(1) versus screen balls: 3 per player, 1 per foe, in both games (not the fixed 2 and 2)',
        vsSeen.size > 0 && [...vsSeen].every((x) => x.endsWith(' 555/41')), [...vsSeen].join(', ') || 'no versus task seen');
      const flags = await d.A.r32(A.gBattleTypeFlags), n = await d.A.r8(BATTLERS_COUNT);
      const st = [await pairState(d.A), await pairState(d.B)];
      t.check('(1) A\'s encounter starts a 2v2 wild battle in both games (double, no trainer, 4 battlers)',
        legs >= 0 && turn && st[0] === 'battle' && st[1] === 'battle' && (flags & DOUBLE) && !(flags & TRAINER) && n === 4,
        `legs ${legs}; pair A ${st[0]}, B ${st[1]}; type 0x${flags.toString(16)}; battlers ${n}${turn ? '' : '; ' + await d.diag()}`);
      const want6 = `${TREECKO},${MUDKIP},${SWAMPERT},${GROVYLE},${COMBUSKEN},${MARSHTOMP}`;
      const sA = await six(d.A), sB = await six(d.B);
      t.check('(1) automatic 3+3, no menu: the first 3 standing of A (without the fainted Torchic) and the 3 of B, in both games',
        sA === want6 && sB === want6, `A ${sA}; B ${sB}`);
      const mons = await battleMons(d.A);
      const sp = mons.split(' ').map((x) => Number(x.split(':')[0]));
      const pid = [await enemyPid(d.A, 0), await enemyPid(d.A, 3)], pidB = [await enemyPid(d.B, 0), await enemyPid(d.B, 3)];
      t.check(`(1) the two wild Pokémon are from the ${PLACE.grass.name} table and are the same in both games`,
        nat(sp[1]) > 0 && nat(sp[3]) > 0 && pid[0] === pidB[0] && pid[1] === pidB[1] && pid[0] !== pid[1],
        `battlers (A) ${mons}; personalities A ${pid.map((x) => x.toString(16))}, B ${pidB.map((x) => x.toString(16))}`);
      // versus screen: in the opponents' place (gLinkPlayers names), the name of each wild Pokémon
      const vs = [];
      for (const e of [d.A, d.B]) {
        const names = []; for (let i = 0; i < 4; i++) names.push(cut(await e.rr(LINK_PLAYERS + i * 0x1c + 8, 8)));
        vs.push(names);
      }
      const wildNames = [cut(await d.A.rr(A.gEnemyParty + NICK_AT, 7)), cut(await d.A.rr(A.gEnemyParty + 3 * MON.bytes + NICK_AT, 7))];
      t.check('(1) versus screen: the names of the two wild Pokémon in the opponents\' place, in both games (not blank)',
        `wild ${wildNames}; A ${vs[0]}; B ${vs[1]}`);
      if (PLACE.dexWhy) t.note(`(1) Pokédex: not on this game yet: ${PLACE.dexWhy}`);
      else {
        const seen = [await dex(d.A, sp[1], 'seen'), await dex(d.A, sp[3], 'seen'), await dex(d.B, sp[1], 'seen'), await dex(d.B, sp[3], 'seen')];
        t.check('(1) Pokédex: both wild Pokémon "seen" in both games', seen.every((x) => x === 1), `A ${seen.slice(0, 2)}, B ${seen.slice(2)}`);
      }

      // one turn with Growl from both (plus the two wild ones): how long it takes
      if (PLACE.grass.scaled) { // invented: wild levels follow the party's here, so the wild ones get 999 HP to last the turn
        for (const b of [1, 3]) for (const f of [BM.hp, BM.maxHp]) await d.A.w16(A.gBattleMons + b * BM.bytes + f, 999);
        t.note('invented setup: the two wild Pokémon with 999 HP (wild levels follow the party\'s on this game)');
      }
      await chooseMove(d, d.A, 0, 0);
      await d.until(async () => ((await d.B.r32(A.gBattleControllerExecFlags)) & 0x40) !== 0, { max: 3600 });
      await chooseMove(d, d.B, 2, 0);
      const f0 = d.A.frame, w0 = Date.now();
      await d.until(async () => !(await turnSelect(d)), { max: 3600 });
      const back = await d.until(() => turnSelect(d), { max: 3 * 3600 });
      const frames = d.A.frame - f0;
      t.note(`2v2 wild turn (Growl x2 + 2 wild): ${frames} frames = ${(frames / 59.73).toFixed(1)} s of game time (${((Date.now() - w0) / 1000).toFixed(1)} s real)`);
      t.check('(1) the turn ends and the selection returns', back >= 0, back >= 0 ? '' : await d.diag());
      await d.step(90);

      await vsWordArm(d.A); await vsWordArm(d.B); await emMsgArm(d.A); await emMsgArm(d.B);
      const rounds = await runBy(d, d.A, 0);
      const r = [await last(d.A), await last(d.B)], m1 = [await money(d.A), await money(d.B)];
      const pA = await party(d.A), pB = await party(d.B);
      t.check('(1) A chooses RUN: the battle ends in both ("ran"), with no money, and each one returns with their team in their order',
        rounds >= 0 && r[0] === RAN && r[1] === RAN && m1[0] === m0[0] && m1[1] === m0[1]
          && pA === `${TREECKO},${TORCHIC},${MUDKIP},${SWAMPERT}` && pB === `${GROVYLE},${COMBUSKEN},${MARSHTOMP}`,
        `rounds ${rounds}; result A ${r[0]}, B ${r[1]}; money ${m0} -> ${m1}; teams A ${pA}, B ${pB}${runBy.refused.length ? `; B's moves refused (string ids) ${runBy.refused}` : ''}${r[0] === RAN ? '' : '; ' + await d.diag()}`);
      if (FAMILY !== 'frlg') {
        const msgs = { A: await emMsgGet(d.A), B: await emMsgGet(d.B) };
        // English words for the lost line; another language cannot be named here, so there the check is that both games end on the same
        // line, one with an exclamation mark (a flee line), and the lost line is the English dump's to catch
        const bad = (m) => /lost|defeat|white|blacked|no more|out of/i.test(m);
        const lastOf = (k) => msgs[k][msgs[k].length - 1] ?? '';
        const en = REC.id === 'bpee';
        t.check('(1) Emerald end text: both end on the flee line ("Got away safely!"), never a lost / defeat line',
          lastOf('A') === lastOf('B') && lastOf('A').includes('!') && ['A', 'B'].every((k) => !msgs[k].some(bad)) &&
          (!en || ['A', 'B'].every((k) => msgs[k].some((m) => /got away/i.test(m)))), JSON.stringify(msgs));
      }
      if (FAMILY === 'frlg') {
        const word = RAN_WORD[REC.id.replace(/^bpg/, 'bpr')], px = wordPx(word), w = [await vsWordGet(d.A), await vsWordGet(d.B)];
        t.check(`(1) versus screen after RUN: the outcome word is "${word}" (${px} px), not a false "Derrota", in both games`,
          w.every((x) => x.ok && x.centre.length > 0 && x.centre.every((y) => Math.abs(y - px) <= 3) && x.sides.length === 0),
          `expected ~${px} px; ink widths on window 21: A ${w[0].centre}, B ${w[1].centre}; on the win/lose windows 22 and 23 (the native word): A [${w[0].sides}], B [${w[1].sides}]${w.every((x) => x.ok) ? '' : '; window 21 is not 8x2: gWindows moved'}`);
      }
    } finally { await d.close(); }
  }

  // ---- (2) apart: the game's 1v1
  if (want(2)) {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      await givePokemon(d.A, strong(TREECKO, mv));
      await givePokemon(d.B, strong(MUDKIP, mv));
      await route101Done(d.A); await route101Done(d.B);
      await warpVia(d.A, PLACE.grass.group, PLACE.grass.map, PLACE.grass.x, PLACE.grass.y, { adv: (n) => d.step(n) });
      await d.step(60);
      t.note('invented setup: A with a Treecko and B with a level 50 Mudkip; A on Route 101 and B in Littleroot Town');
      const dexB0 = PLACE.dexWhy ? '' : await dexBytes(d.B);
      const legs = await encounter(d, d.A);
      await d.step(200);
      const wild = Number((await battleMons(d.A)).split(' ')[1]?.split(':')[0]);
      const flags = await d.A.r32(A.gBattleTypeFlags), n = await d.A.r8(BATTLERS_COUNT);
      const st = [await pairState(d.A), await pairState(d.B)], owB = await inOverworld(d.B);
      t.check('(2) apart: A\'s encounter is the game\'s 1v1 (2 battlers, no pair); B stays in the world',
        legs >= 0 && !(await inOverworld(d.A)) && !(flags & DOUBLE) && n === 2 && st[0] === 'nil' && st[1] === 'nil' && owB,
        `legs ${legs}; type 0x${flags.toString(16)}; battlers ${n}; pair A ${st[0]}, B ${st[1]}; B in the world ${owB}`);
      let k = 0;
      for (; k < 200 && !(await inOverworld(d.A)); k++) {
        await d.A.w8(ACTION_CURSOR, RUN_AT); await d.A.keys(KEY.A); await d.step(4); await d.A.keys(0); await d.step(20);
      }
      await d.step(60);
      const out = await d.A.r8(A.gBattleOutcome);
      t.check('(2) A runs and returns to the world as in the original game', (await inOverworld(d.A)) && out === Number(RAN), `rounds ${k}; result ${out}`);
      await d.step(3 * 20 + 60); // more than two rounds of the sync (SYNC_EVERY = 20)
      if (PLACE.dexWhy) t.note(`(2) Pokédex: not on this game yet: ${PLACE.dexWhy}`);
      else {
        const dexB1 = await dexBytes(d.B), seenA = await dex(d.A, wild, 'seen');
        t.check('(2) Pokédex "seen": only A sees the wild Pokémon; B\'s Pokédex does not change at all (seen and caught, its 3 copies), not even after the sync',
          seenA === 1 && dexB1 === dexB0, `wild ${wild}: seen in A ${seenA}; B ${dexB1 === dexB0 ? 'same' : 'CHANGES'}`);
      }
    } finally { await d.close(); }
  }

  // ---- (3) mass outbreak: two from the outbreak, as a pair
  if (want(3) && !PLACE.grass.outbreak) t.note('(3) mass outbreaks: not paired on this game (FireRed has none; an expansion hack keeps them 1v1)');
  if (want(3) && PLACE.grass.outbreak) {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      await givePokemon(d.A, strong(TREECKO, mv));
      await givePokemon(d.B, strong(MUDKIP, mv));
      const sb1 = await d.A.r32(A.gSaveBlock1Ptr);
      // pret SaveBlock1: outbreakPokemonSpecies +0x2B90, map +0x2B92/+0x2B93, level +0x2B94, moves +0x2B98, probability
      // +0x2BA1, days +0x2BA2
      await d.A.w16(sb1 + 0x2b90, SEEDOT); await d.A.w8(sb1 + 0x2b92, 16); await d.A.w8(sb1 + 0x2b93, 0); await d.A.w8(sb1 + 0x2b94, 3);
      for (let i = 0; i < 4; i++) await d.A.w16(sb1 + 0x2b98 + i * 2, i ? 0 : GROWL);
      // days: the maximum. The game subtracts the days that passed since the saved state was made (real clock,
      // UpdateMassOutbreakTimeLeft): with 2, the outbreak ended two days after recording the states
      await d.A.w8(sb1 + 0x2ba1, 100); await d.A.w16(sb1 + 0x2ba2, 0xffff);
      t.note('invented setup: A with a Treecko and B with a level 50 Mudkip; Seedot mass outbreak on Route 101 (probability 100) in A\'s save');
      await bothToRoute101(d);
      const legs = await encounter(d, d.A);
      const turn = await waitTurn(d, { max: 3 * 3600 });
      // the slave does not fill the opponents' gBattleMons: in both, the species of slots 0 and 3 of the opposing team (decrypted)
      const wild = (e) => e.lua(`local pair = require("lib.pair"); local m = coop.client.env.mem; local out = {}
        for _, i in ipairs({ 0, 3 }) do out[#out + 1] = tostring((string.unpack("<I2", pair.mon_subs(m.readRange(${A.gEnemyParty} + i * 100, 100)).G))) end
        return table.concat(out, ",")`);
      const sp = [await wild(d.A), await wild(d.B)];
      t.check('(3) mass outbreak: A\'s encounter is a 2v2 pair battle with two Seedot, in both games',
        legs >= 0 && turn && (await pairState(d.B)) === 'battle' && sp.every((x) => x === `${SEEDOT},${SEEDOT}`),
        `legs ${legs}; opponents A ${sp[0]}, B ${sp[1]}; battlers A ${await battleMons(d.A)}${turn ? '' : '; ' + await d.diag()}`);
      const rounds = await runBy(d, d.A, 0);
      t.check('(3) A runs and both return', rounds >= 0 && (await last(d.A)) === RAN, `rounds ${rounds}`);
    } finally { await d.close(); }
  }

  // ---- (4) one Pokemon each: the versus screen shows one ball per player and per foe
  if (want(4) && PLACE.wildWhy) t.note(`(4) not on this game yet: ${PLACE.wildWhy}`);
  else if (want(4)) {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      await givePokemon(d.A, strong(TREECKO, mv));
      await givePokemon(d.B, strong(MUDKIP, mv));
      t.note('invented setup: A with a Treecko and B with a level 50 Mudkip, together on Route 101');
      await bothToRoute101(d);
      const legs = await encounter(d, d.A);
      const vsSeen = new Set();
      const turn = await waitTurnVs(d, vsSeen, 3 * 3600);
      t.check(FAMILY === 'frlg' ? '(4) versus screen balls: 1 per player, 1 per foe, in both games' : '(4) the pair battle starts (Emerald draws no versus screen)',
        legs >= 0 && turn && (FAMILY !== 'frlg' || vsSeen.size > 0) && [...vsSeen].every((x) => x.endsWith(' 41/41')), `legs ${legs}; ${[...vsSeen].join(', ') || (FAMILY === 'frlg' ? 'no versus task seen' : 'no versus screen on Emerald')}`);
      const rounds = await runBy(d, d.A, 0);
      t.check('(4) A runs and both return', rounds >= 0 && (await last(d.A)) === RAN, `rounds ${rounds}`);
    } finally { await d.close(); }
  }
}
