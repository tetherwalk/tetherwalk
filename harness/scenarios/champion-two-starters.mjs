// SPDX-License-Identifier: GPL-3.0-or-later

// champion-two-starters: FireRed's Champion has a trainer row for each player's starter, so two players who chose different ones ask for
// the same battle by different ids. Beaten together, he is beaten for both; and nobody is called out of the Hall of Fame to fight him.
//   late: A goes up and begins the battle, B is pulled in from the room below and the two win. A goes on to the Hall; B walks up later,
//         through the room with no battle, and both get the title
//   hall: A beat a Champion of their own and stands in the Hall; B begins theirs. It is fought alone and won, and both get the title
//   lose: as hall, and B's team falls: A never leaves the Hall and gets the title, B wakes up outside the League and walks
// Invented memory setup: both warped into the last member's room of a new game, one Pokémon each, the members' flags and the League's
// variable written, each game's starter variable (hall, lose: A's own Champion row too), the Champion's reserves without HP and the one
// on the field at 1 HP when it is to fall (lose: B's Pokémon instead).
// Emerald's Champion is one row and his room begins its scene for whoever walks in, so there (late) B fights him alone too.
// COOP_CHAMPION=late (or hall, lose): only that one. COOP_LUA_A / COOP_LUA_B (lib/emu.mjs) put another version of the mod in one game.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, BM, MON, flag, giveOwn, pos, posStr, setFlag, setVar, varGet } from '../lib/game.mjs';
import { K, PLACE, REC, flagId } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';
import { look } from '../lib/bot.mjs';
import { luaErrors } from '../lib/invariants.mjs';
import { enemyMoves, fightToEnd, last, pairState, strong, turnSelect, waitTurn } from './pair-battle-switches.mjs';

export const title = 'a Champion with a row for each starter: beaten together he is beaten for both, and nobody is called out of the Hall';
export const unlocked = true;

const FRLG = { group: 1, last: 78, champion: 79, hall: 80, flags: [0x4B8, 0x4B9, 0x4BA, 0x4BB], state: 0x68, heal: [3, 9, 11, 7], starters: [[1, 439], [0, 440]] };
const EMERALD = { group: 16, last: 3, champion: 4, hall: 11, flags: [0x4FB, 0x4FC, 0x4FD, 0x4FE], state: 0x9C, heal: [0, 8, 18, 6], starters: [[1, 335], [0, 335]] };
const PLACES = { bpee: EMERALD, bpre: FRLG, bpre1: FRLG, bpge: FRLG, bpge1: FRLG, rr41: FRLG };
const STARTER = REC.id === 'bpee' ? 0x23 : 0x31, LAST_HEAL = 0x1C;
const HARMLESS = PLACE.harmlessMove ?? 45, SWIFT = 129;
const CLEAR = flagId('FLAG_SYS_GAME_CLEAR');
const STEP = { 1: KEY.DOWN, 2: KEY.UP, 3: KEY.LEFT, 4: KEY.RIGHT };

export const skip = () => (PLACES[REC.id] ? null : 'the League rooms are not set up for this game');

export default async function (t, states) {
  const L = PLACES[REC.id];
  for (const how of (process.env.COOP_CHAMPION ?? 'late,hall,lose').split(',')) await once(t, states, L, how);
}

async function once(t, states, L, how) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  const { A: a, B: b } = d;
  const say = async () => (await Promise.all(d.all.map(async (e) => `${e.name} ${posStr(await pos(e))} title ${await flag(e, CLEAR)}`))).join(', ');
  const at = async (e, map) => { const p = await pos(e); return p?.group === L.group && p.map === map; };
  try {
    const S = PLACE.gym?.species ?? [277, 280, 283], mon = { level: 60, exp: 211060, hp: 700, stat: 600 };
    for (const [i, e] of d.all.entries()) {
      const heal = (await e.r32(A.gSaveBlock1Ptr)) + LAST_HEAL, [g, m, x, y] = L.heal;
      await e.w8(heal, g); await e.w8(heal + 1, m); await e.w8(heal + 2, 0xFF); await e.w16(heal + 4, x); await e.w16(heal + 6, y);
      await giveOwn(e, strong(S[i * 2], [[SWIFT, 60], [SWIFT, 60]], mon));
    }
    await d.connect();
    for (const [i, e] of d.all.entries()) {
      for (const f of L.flags) await setFlag(e, f);
      await setVar(e, L.state, 4);
      await setVar(e, STARTER, L.starters[i][0]);
    }
    if (how !== 'late') await setFlag(a, K.TRAINER_FLAGS_START + L.starters[0][1]);
    await d.step(60);
    await teleport(d, b, L.group, L.last, 5, 7);
    await teleport(d, a, L.group, L.last, 6, 7);
    await d.step(200);
    t.check(`${how}: the starters differ (precondition)`, (await varGet(a, STARTER)) === 1 && (await varGet(b, STARTER)) === 0, `${await varGet(a, STARTER)} ${await varGet(b, STARTER)}`);

    // what each tick of B's way up sees: a pair battle, and A anywhere but the Hall
    const seen = { pair: 0, left: '', fought: 0, menus: 0, ticks: 0 };
    const watch = async () => {
      if ((await pairState(a)) !== 'nil' || (await pairState(b)) !== 'nil') seen.pair++;
      const p = await pos(a);
      if (p && p.map !== L.hall && !seen.left && !Number(await flag(a, CLEAR))) seen.left = posStr(p);
    };
    // one tick of e's way up to `to`: the scenes by A, the rest on foot to the door, round whoever stands there
    const up = async (e) => {
      const s = await look(e), p = await pos(e);
      if (!p || !s.free) { await e.press(KEY.A, 4, 4); await d.step(10); return; }
      const o = await pos(e === a ? b : a), beside = o && o.group === p.group && o.map === p.map ? `b["${o.x},${o.y}"] = true` : '';
      const k = await e.lua(`local f, c = require("lib.follow"), coop.client; local p, b, best = c.save:position(), {}, nil
        if not p then return "0" end
        ${beside}
        for _, o in ipairs(c:_objects()) do b[o.x .. "," .. o.y] = true end
        local h, i = f.header(c.env.mem, p.group, p.map), 0
        local w = f.warp_by_id(c.env.mem, h, 0)
        while w do if w.y < p.y and (not best or w.y < best.y) then best = w end; i = i + 1; w = f.warp_by_id(c.env.mem, h, i) end
        local r = best and f.path(c.env.mem, p.x, p.y, best.x, best.y + 1, b, 60)
        return r and tostring(r[1] or 2) or "2"`);
      await e.keys(STEP[k] ?? 0); await d.step(16); await e.keys(0); await d.step(10);
    };

    if (how === 'late') {
      for (let i = 0; i < 400 && (await pairState(a)) !== 'battle'; i++) await up(a);
      const turn = await waitTurn(d);
      const below = await at(b, L.last);
      await enemyMoves(d, HARMLESS);
      const slots = await a.rr(A.gBattlerPartyIndexes, 8), out = [slots.readUInt16LE(2), slots.readUInt16LE(6)];
      for (let i = 0; i < 6; i++) if (!out.includes(i)) await a.w16(A.gEnemyParty + i * MON.bytes + MON.hp, 0);
      await fightToEnd(d, { max: 700, each: async () => {
        if (!(await turnSelect(d))) return;
        for (const n of [1, 3]) { const hp = A.gBattleMons + n * BM.bytes + BM.hp; if ((await a.r16(hp)) > 1) await a.w16(hp, 1); }
      } });
      t.check(`${how}: the two beat A's Champion, B from the room below`, turn && (await last(a)) === '1' && (await last(b)) === '1', `below ${below}, results ${await last(a)} ${await last(b)}; ${await say()}`);
    }
    if (how !== 'late' && L === EMERALD) { await teleport(d, a, L.group, L.hall, 7, 16); await d.step(60); } // on foot its Champion would be fought
    for (let i = 0; i < 900 && !(await at(a, L.hall)); i++) await up(a);
    t.check(`${how}: A is in the Hall of Fame with B a room below (precondition)`, (await at(a, L.hall)) && (await at(b, L.last)), await say());

    const old = [await last(a), await last(b)], from = b.logs.length;
    let fell = false;
    for (let i = 0; i < 3000 && !(await at(b, L.hall)) && !fell; i++) {
      const s = await look(b);
      await watch(); seen.ticks++;
      if (s.bat) {
        seen.fought++;
        for (let j = 1; j < 6; j++) await b.w16(A.gEnemyParty + j * MON.bytes + MON.hp, 0);
        if (s.bmenu) {
          seen.menus++;
          const hp = (n) => A.gBattleMons + n * BM.bytes + BM.hp;
          if (how === 'lose') {
            await enemyMoves({ A: b }, SWIFT); await b.w16(hp(0), 1);
            for (let m = 0; m < 4; m++) await b.w16(A.gBattleMons + BM.moves + 2 * m, HARMLESS);
          } else { // the Champion keeps his moves (Radical Red's battle does not go on with others), B's Pokémon its HP
            await b.w16(hp(0), mon.hp);
            if ((await b.r16(hp(1))) > 1) await b.w16(hp(1), 1);
          }
        }
        await b.press(KEY.A, 4, 4); await d.step(10);
      } else {
        fell = how === 'lose' && seen.fought && s.overworld && (await pos(b))?.group !== L.group;
        if (!fell) await up(b);
      }
      if (seen.pair) break; // called out already: the rest says nothing more
    }
    const said = [...new Set(b.logs.slice(from).filter((l) => /Champion|trainer battle|Hall of Fame/.test(l) && !/^@@|__EVAL/.test(l)))].join(' | ');
    t.check(`${how}: nobody is called to a second battle, and A stays in the Hall`, !seen.pair && !seen.left, `pair ticks ${seen.pair}, A seen at ${seen.left || 'the Hall only'}; ${seen.ticks} ticks, ${seen.fought} in battle, ${seen.menus} at its menu; ${await say()}; ${said}`);
    if (seen.pair) return;
    if (how === 'late' && L !== EMERALD) t.check(`${how}: B walks through to the Hall with no battle of their own`, !seen.fought && (await at(b, L.hall)) && (await last(b)) === old[1], await say());
    else if (how !== 'lose') t.check(`${how}: B fights their own Champion alone and goes on to the Hall`, seen.fought > 0 && (await at(b, L.hall)) && (await last(b)) === old[1], await say());
    else t.check(`${how}: B fights alone, falls and wakes up outside the League`, seen.fought > 0 && fell, await say());

    const need = how === 'lose' ? [a] : d.all;
    const got = async () => (await Promise.all(need.map((e) => flag(e, CLEAR)))).every((c) => Number(c) === 1);
    for (let i = 0; i < 900 && !(await got()); i++) { for (const e of need) await e.press(KEY.A, 4, 4); await d.step(10); }
    t.check(`${how}: ${need.length > 1 ? 'both get' : 'A gets'} the title`, await got(), await say());
    if (how === 'lose') {
      for (let i = 0; i < 200 && !(await look(b)).free; i++) { await b.press(KEY.A, 4, 4); await d.step(10); }
      t.check(`${how}: B is free, outside the League`, (await look(b)).free && (await pos(b))?.group !== L.group, await say());
    }
    const errors = d.all.flatMap((e) => luaErrors(e));
    t.check(`${how}: no Lua error`, !errors.length, errors.slice(0, 3).join(' | '));
  } finally { await d.close(); }
}
