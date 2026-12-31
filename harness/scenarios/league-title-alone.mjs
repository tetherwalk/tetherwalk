// SPDX-License-Identifier: GPL-3.0-or-later

// league-title-alone: a pair saves together inside the League, one player's team falls in the Champion's battle and the other wins alone.
// The winner sees the Hall of Fame and the credits with nobody beside them, and the partner, awake in the League's Center, can walk out of
// it meanwhile; then each game is reset and continued, the winner first and later the partner first.
// Whatever save each goes on from: both keep the title, nobody is in a room of the League, both walk, and the next save is a joint one.
//   joint: the joint save is made in the last member's room. The ending's save is a joint one too, with the title in both games
//   never: the two never saved together; each has a save of its own in that room, made with nobody in the room. The partner who goes on from
//          theirs is behind rooms already won with the winner outside: the way out brings them to the winner
//   cut:   as joint, and both games are cut the moment the winner's ending goes on, before its save
//   half:  as joint, and both are cut once one of the two saves of the joint save is made and the other is not
// The two cuts ask less than the title: the two games agree on it and on the joint save, nobody is shut in, both walk and save again.
// Last, both go in at the League's door and the first room's scene runs again in both.
//   back:  as joint, and then the way back of the one who fell. With the winner still in the credits: held at the League's door, free to turn
//          round. With the winner back: both go in, beat the Champion and see the ending. With both out of the room: the same, alone.
//   busy:  as joint, but B stands in the START menu until the winner has stopped waiting and saved alone. Then B plays on (money of its own,
//          the walk out of the Center) and the winner comes back from the credits: B keeps all of it, and both save together by themselves
//   slow:  as busy, with B in that menu until the winner, cut in the credits, has gone on from its save and walks
// Invented memory setup: both warped into the last room of a new game, one Pokémon each, the four members' flags and the League's
// variable written, the Champion's reserves without HP, their attacks harmless and their two on the field at 1 HP once B's only
// Pokémon has blown itself up.
// COOP_TITLE=joint (or never, cut, half, back, busy, slow): only that one. COOP_LUA_A / COOP_LUA_B (lib/emu.mjs) put another version of the mod in one game.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, BM, MON, flag, giveOwn, pos, posStr, setFlag, setVar, varGet, inOverworld } from '../lib/game.mjs';
import { PLACE, REC, sym, flagId } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';
import { look, TICK } from '../lib/bot.mjs';
import { luaErrors } from '../lib/invariants.mjs';
import { team } from './all-fainted-no-battle.mjs';
import { enemyMoves, fightToEnd, last, pairState, strong, turnSelect, waitTurn } from './pair-battle-switches.mjs';
import { free, joint, lua, saveFromMenu, tap } from './joint-save.mjs';
import { playOn } from './trio-save-cut-reset.mjs';

export const title = 'a League title won alone: both keep it and nobody is shut in, whatever save each goes on from';
export const unlocked = true;

const FRLG = { group: 1, last: 78, champion: 79, hall: 80, flags: [0x4B8, 0x4B9, 0x4BA, 0x4BB], state: 0x68, first: 75, outside: [13, 0, 4, 2], heal: [3, 9, 11, 7] };
const PLACES = {
  bpre: FRLG,
  bpre1: FRLG,
  bpge: FRLG,
  bpge1: FRLG,
  rr41: FRLG,
  bpee: { group: 16, last: 3, champion: 4, hall: 11, flags: [0x4FB, 0x4FC, 0x4FD, 0x4FE], state: 0x9C, first: 0, outside: [16, 9, 5, 3], heal: [0, 8, 18, 6],
    door: [16, 10, 9, 3], guards: 0x107 }, // the lobby's door, its guards already aside (FLAG_ENTERED_ELITE_FOUR)
};
const EMERALD = REC.id === 'bpee', NEXT = { dex: 0xD3, house: 0x82 }; // what Emerald's ending writes for each player (lua/lib/title.lua)
const HARMLESS = PLACE.harmlessMove ?? 45, SWIFT = 129, EXPLOSION = 153;
const COMBO = KEY.A | KEY.B | KEY.START | KEY.SELECT;
const CLEAR = flagId('FLAG_SYS_GAME_CLEAR'), DEX_GET = 0x861;
const STEP = { 1: KEY.DOWN, 2: KEY.UP, 3: KEY.LEFT, 4: KEY.RIGHT };
const cb = (...names) => new Set(names.flatMap((n) => { try { return [sym(n) | 1]; } catch { return []; } }));
const CREDITS = cb('CB2_StartCreditsSequence', 'CB2_Credits');
const ENDING = 48000; // frames, to the title and CONTINUE
const LAST_HEAL = 0x1C; // SaveBlock1.lastHealLocation: { s8 group, s8 map, s8 warpId, pad, s16 x, s16 y }

export const skip = () => (PLACES[REC.id] ? null : 'the League rooms are not set up for this game');

export default async function (t, states) {
  for (const how of (process.env.COOP_TITLE ?? 'joint,never,cut,half,back,busy,slow').split(',')) await once(t, states, PLACES[REC.id], how);
}

async function once(t, states, L, how) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  const each = async (f) => Promise.all(d.all.map(f));
  const say = async () => (await each(async (e) => `${e.name} ${posStr(await pos(e))} title ${await flag(e, CLEAR)} League ${await varGet(e, L.state)} joint ${await joint(e)}`)).join(', ');
  const inside = async (e) => { const p = await pos(e); return !p || p.group === L.group && [L.last, L.champion, L.hall].includes(p.map); };
  const both = async () => (await each((e) => flag(e, CLEAR))).every((c) => Number(c) === 1);
  // one step to any side that is open, by the keys
  const walks = async (e) => {
    const p = await pos(e);
    for (const k of [1, 3, 4, 2, 1, 3]) {
      await e.keys(STEP[k]); await d.step(26); await e.keys(0); await d.step(14);
      const q = await pos(e);
      if (!q || q.map !== p.map || q.x !== p.x || q.y !== p.y) return true;
    }
    return false;
  };
  const quiet = async (rounds = 400) => {
    for (let i = 0, calm = 0; i < rounds && calm < 6; i++) {
      const keys = await each(async (e) => ((await look(e)).free ? 0 : KEY.A));
      calm = keys.every((k) => !k) ? calm + 1 : 0;
      for (const [i2, e] of d.all.entries()) await e.keys(keys[i2]);
      await d.step(4); for (const e of d.all) await e.keys(0); await d.step(14);
    }
  };
  const tag = how, cuts = how === 'cut' || how === 'half', cut = { hit: '' };
  try {
    const S = PLACE.gym?.species ?? [277, 280, 283], mon = { level: 60, exp: 211060, hp: 700, stat: 600 };
    const place = async () => {
      for (const e of d.all) { for (const f of L.flags) await setFlag(e, f); await setVar(e, L.state, 4); if (EMERALD) await setFlag(e, DEX_GET); }
      await d.step(60);
      await teleport(d, d.B, L.group, L.last, 5, 7);
      await teleport(d, d.A, L.group, L.last, 6, 7);
      await d.step(200);
    };
    for (const e of d.all) { // the League's own heal place, as whoever plays it has
      const at = (await e.r32(A.gSaveBlock1Ptr)) + LAST_HEAL, [g, m, x, y] = L.heal;
      await e.w8(at, g); await e.w8(at + 1, m); await e.w8(at + 2, 0xFF); await e.w16(at + 4, x); await e.w16(at + 6, y);
    }
    await giveOwn(d.A, strong(S[0], [[SWIFT, 60], [SWIFT, 60]], mon));
    await giveOwn(d.B, strong(S[2], [[EXPLOSION, 60], [EXPLOSION, 60]], { ...mon, hp: 60, stat: 60 }));
    await d.connect(); await place(); await quiet();
    if (how === 'never') { // each saves with nobody in the room, and they meet again
      for (const e of [d.B, d.A]) await e.lua('coop.leave(); return ""');
      await d.step(120);
      for (const e of d.all) await saveFromMenu(d, e);
      await d.connect(); await d.step(300); await quiet();
    }
    const first = how === 'never' ? { frames: 0 } : await saveFromMenu(d, d.A), n0 = await joint(d.A);
    t.check(`${tag}: ${how === 'never' ? 'no joint save' : 'a joint save'} in the last member's room (precondition)`, first.frames >= 0 && (n0 > 0) === (how !== 'never') && !(await both()), await say());
    await quiet(60);

    // what each game says of the ending
    const from = d.all.map((e) => e.logs.length);
    const notes = () => d.all.map((e, i) => `${e.name}: ${[...new Set(e.logs.slice(from[i]).filter((l) => /joint save|the ending|put back|the title|back to your|partner went/.test(l) && !/^@@|__EVAL/.test(l)))].slice(-14).join(' | ')}`).join('\n').slice(0, 2600);
    // e goes up to the door and on (Emerald has a corridor between), to the Champion's battle or on to the Hall of Fame
    const climb = async (e, to = L.champion) => { for (let i = 0; i < 160 && ![to, L.hall].includes((await pos(e))?.map) && (await pairState(e)) === 'nil'; i++) {
      const p = await pos(e);
      if (!p) { await d.step(20); continue; }
      const o = await pos(e === d.A ? d.B : d.A), beside = o && o.group === p.group && o.map === p.map ? `b["${o.x},${o.y}"] = true` : ''; // round a partner who stands in a scene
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
    } };
    // the battle of the two, won from the turn `until` is true on
    const pairWin = async (until) => {
      for (let i = 0; i < 400 && (await pairState(d.A)) !== 'battle'; i++) { for (const e of d.all) await e.press(KEY.A, 4, 4); await d.step(14); }
      const turn = await waitTurn(d);
      await enemyMoves(d, HARMLESS);
      const slots = await d.A.rr(A.gBattlerPartyIndexes, 8), out = [slots.readUInt16LE(2), slots.readUInt16LE(6)];
      for (let i = 0; i < 6; i++) if (!out.includes(i)) await d.A.w16(A.gEnemyParty + i * MON.bytes + MON.hp, 0);
      await fightToEnd(d, { max: 700, each: async () => {
        if (!(await turnSelect(d)) || !(await until())) return;
        for (const b of [1, 3]) { const at = A.gBattleMons + b * BM.bytes + BM.hp; if ((await d.A.r16(at)) > 1) await d.A.w16(at, 1); }
      } });
      return turn;
    };
    // the Champion's scene for e, on to the Hall, with a battle of its own won if one comes; whether one came
    const soloWin = async (e) => {
      let fought = false;
      for (let i = 0; i < 900; i++) {
        const p = await look(e);
        if (p.bat) {
          fought = true;
          for (let j = 1; j < 6; j++) await e.w16(A.gEnemyParty + j * MON.bytes + MON.hp, 0);
          if (p.bmenu) { const at = A.gBattleMons + BM.bytes + BM.hp; if ((await e.r16(at)) > 1) await e.w16(at, 1); }
        } else if (p.overworld && (await pos(e))?.map === L.hall) break;
        await e.press(KEY.A, 4, 4); await d.step(10);
      }
      return fought;
    };
    await climb(d.A);
    const turn = await pairWin(async () => !(await team(d.B)).some((m) => m.hp > 0));
    t.check(`${tag}: A wins the Champion's battle with B's team fallen`, turn && (await last(d.A)) === '1' && !(await team(d.B)).some((m) => m.hp > 0), `results ${await last(d.A)} ${await last(d.B)}; ${await say()}`);

    // to the end of the ending of `who`: the credits, the title and CONTINUE. meanwhile: once the first credits roll and the others are
    // free, their time while somebody watches
    const ended = async (max, { who = [d.A], meanwhile = null } = {}) => {
      const seen = new Map(d.all.map((e) => [e, { credits: false, dark: 0, title: false }]));
      let stood = 0; // ticks a winner stands free outside the League with no credits: the ending that never came
      for (let f = 0; f < max; f += TICK) {
        const keys = [];
        let home = true, left = false;
        if (cut.hit) return [];
        for (const e of d.all) {
          const s = await look(e), w = seen.get(e);
          if (CREDITS.has(s.cb2)) { w.credits = true; w.dark = 0; } else if (s.overworld) w.dark = 0; else if (w.credits && ++w.dark >= 14) w.title = true;
          if (!s.free || (await inside(e))) home = false;
          else if (who.includes(e) && !w.credits) left = true;
          keys.push(s.free || (w.credits && !w.title && !s.overworld) ? 0 : f % (2 * TICK) ? 0 : KEY.A); // the credits untouched, CONTINUE by A
        }
        if (home && who.every((e) => seen.get(e).title)) return [...seen.values()].map((w) => w.credits);
        stood = left ? stood + 1 : 0;
        if (stood > 200) return null;
        if (meanwhile && (stood > 60 || who.every((e) => seen.get(e).credits)) && (await each(async (e) => who.includes(e) || (await look(e)).free)).every(Boolean)) {
          const f = meanwhile; meanwhile = null; await f(); continue;
        }
        for (const [i, e] of d.all.entries()) await e.keys(keys[i]);
        await d.step(4); for (const e of d.all) await e.keys(0); await d.step(TICK - 4);
      }
      return null;
    };
    // a cut: looked for on every frame, and both games reset at once
    const plain = d.step.bind(d), marks = d.all.map((e) => e.logs.length);
    if (cuts) d.step = async (n) => {
      for (let k = 0; k < n && !cut.hit; k++) {
        await plain(1);
        const goes = d.A.hasLog(/^the ending won alone goes on, saved together/, marks[0]);
        const saved = d.all.filter((e, i) => e.hasLog(/^joint save \d+/, marks[i]));
        if (how === 'cut' ? goes : saved.length) cut.hit = `the ending goes on ${goes}, saved ${saved.map((e) => e.name)}`;
      }
    };
    // B, out of the Center they woke in, by the keys; the maps they were on
    const out = { from: '', to: '', walks: false };
    const walkOut = async () => {
      const p0 = await pos(d.B); out.from = posStr(p0);
      for (let i = 0; i < 90; i++) {
        const p = await pos(d.B);
        if (!p) { await d.step(20); continue; }
        if (p.group !== p0.group || p.map !== p0.map) break;
        const k = await d.B.lua(`local f, c = require("lib.follow"), coop.client; local p, b = c.save:position(), {}
          for _, o in ipairs(c:_objects()) do b[o.x .. "," .. o.y] = true end
          local h, i = f.header(c.env.mem, p.group, p.map), 0
          local w = f.warp_by_id(c.env.mem, h, 0)
          while w do
            local r = w.g ~= p.group and f.path(c.env.mem, p.x, p.y, w.x, w.y, b, 80)
            if r then return tostring(r[1] or 1) end
            i = i + 1; w = f.warp_by_id(c.env.mem, h, i)
          end
          return "0"`);
        await d.B.keys(STEP[k] ?? 0); await d.step(18); await d.B.keys(0); await d.step(10);
      }
      await d.until(async () => (await look(d.B)).free, { max: 900 });
      out.to = posStr(await pos(d.B));
      const p = await pos(d.B);
      out.left = !!p && (p.group !== p0.group || p.map !== p0.map);
      out.walks = await walks(d.B);
      if (how !== 'back') return;
      // the League's door with the winner in the credits
      await d.step(120); await d.until(async () => (await look(d.B)).free, { max: 900 }); // that step may have been through a door
      if (L.guards) await setFlag(d.B, L.guards);
      await teleport(d, d.B, ...(L.door ?? L.outside)); await d.step(60);
      await d.B.keys(KEY.UP); await d.step(120); await d.B.keys(0); await d.step(600);
      await d.until(async () => (await look(d.B)).free, { max: 1200 });
      out.door = posStr(await pos(d.B)); out.held = !(await inside(d.B)) && !((p2) => p2 && p2.group === L.group && p2.map === L.first)(await pos(d.B)); out.back = await walks(d.B);
    };
    if (how === 'busy' || how === 'slow') {
      const life = () => lua(d.B, 'coop.client.life'), money = async () => Number(await lua(d.B, 'coop.client.save:money()'));
      const alone = () => d.A.hasLog(/^the ending won alone goes on with no joint save/, from[0]);
      let menu = false, waited = 0;
      for (let i = 0; i < 4000 && !alone(); i++) {
        const [a, b] = await each(look);
        if (!menu && b.free && !(await inside(d.B))) { await tap(d, d.B, KEY.START, 4, 40); menu = !(await look(d.B)).free; continue; }
        if (d.A.hasLog(/^the ending won alone waits/, from[0])) waited += TICK;
        await d.A.keys(a.free || i % 2 ? 0 : KEY.A); await d.B.keys(menu || b.free || i % 2 ? 0 : KEY.A);
        await d.step(4); for (const e of d.all) await e.keys(0); await d.step(TICK - 4);
      }
      const held = menu && !(await free(d.B));
      const was = { life: await life(), money: (await money()) + 12345 };
      await d.B.lua(`coop.client.save:set_money(${was.money}); return ""`); // what B earns from here on
      t.check(`${tag}: B in a menu for over a minute: A's ending goes on with no joint save (precondition)`, alone() && held && (await joint(d.B)) === n0, `waited ${waited} frames; ${await say()}`);
      const shut = async () => { for (let i = 0; i < 10 && !(await free(d.B)); i++) await tap(d, d.B, KEY.B, 4, 30); };
      let back;
      if (how === 'busy') {
        await shut();
        back = await ended(ENDING, { meanwhile: walkOut });
      } else {
        for (let i = 0; i < 3000 && !CREDITS.has((await look(d.A)).cb2); i++) { await d.A.keys(i % 2 ? 0 : KEY.A); await d.step(4); await d.A.keys(0); await d.step(TICK - 4); }
        const rolls = CREDITS.has((await look(d.A)).cb2);
        await d.step(600); await d.A.keys(COMBO); await d.step(60); await d.A.keys(0);
        for (let i = 0; i < 900 && !(await look(d.A)).free; i++) { await d.A.keys([KEY.START, 0, KEY.A, 0][i % 4]); await d.step(4); await d.A.keys(0); await d.step(14); }
        await d.step(300);
        back = rolls && (await look(d.A)).free && (await walks(d.A)) ? [true, false] : null;
        t.check(`${tag}: A walks with B in the menu still, and B's game is the same one`, !!back && !(await free(d.B)) && (await life()) === was.life, `credits ${rolls}; ${await say()}`);
        await shut();
      }
      const same = { life: (await life()) === was.life, money: await money() };
      t.check(`${tag}: A is back from the ending and B keeps what they had played`, !!back && back[0] && same.life && same.money === was.money && (await both()),
        `the same game ${same.life}, money ${same.money} of ${was.money}; ${await say()}`);
      const settled = async () => { const n = await each(joint); return n[0] === n[1] && n[0] > n0 && d.all.every((e, i) => e.hasLog(new RegExp(`^joint save ${n[0]}$`), from[i])); };
      for (let i = 0; i < 150 && !(await settled()); i++) await quiet(2);
      await quiet(60);
      t.check(`${tag}: the two games save together by themselves`, await settled(), await say());
      await d.A.keys(COMBO); await d.step(60); await d.A.keys(0);
      await d.until(async () => !(await inOverworld(d.A)), { max: 300 });
      const r = await playOn(d, d.A, async () => true);
      await d.step(300); await quiet(60);
      const n = await each(joint), walk = []; for (const e of d.all) walk.push(await walks(e));
      t.check(`${tag}: A loads that save: both go on from it with B's money and the title, both walking`, r.ok && n[0] === n[1] && n[0] > n0 && (await money()) === was.money && (await both())
        && !(await each(inside)).some(Boolean) && walk.every(Boolean), `returns ${r.times.join('/')}; money ${await money()}; walk ${walk}; ${await say()}`);
      const wrong = d.all.flatMap((e, i) => luaErrors(e, from[i]));
      t.check(`${tag}: no Lua error`, wrong.length === 0, wrong[0] ?? '');
      t.note(notes());
      return;
    }
    const end = await ended(ENDING, { meanwhile: cuts ? null : walkOut });
    if (cuts) {
      d.step = plain;
      for (const e of d.all) await e.keys(COMBO);
      await d.step(60); for (const e of d.all) await e.keys(0);
      t.check(`${tag}: both games cut ${how === 'cut' ? "before the winner's save" : 'with one save of the two made'} (precondition)`, !!cut.hit && (how === 'cut' || !/A,B/.test(cut.hit)), cut.hit);
      const r = await playOn(d, d.B, async () => true);
      await d.step(300); await quiet(60);
      await d.until(async () => !(await both()) || !(await each(inside)).some(Boolean), { max: 1200 }); await d.step(120); await quiet(60);
      const has = await each((e) => flag(e, CLEAR)), n = await each(joint), state = await say(), shut = (await each(inside)), walk = [];
      for (const e of d.all) walk.push(await walks(e));
      t.check(`${tag}: both continued: one joint save, one story, nobody shut in, both walking`, r.ok && n[0] === n[1] && n[0] >= n0 && Number(has[0]) === Number(has[1])
        && shut[0] === shut[1] && !(Number(has[0]) && shut[0]) && walk.every(Boolean), `returns ${r.times.join('/')}; walk ${walk}; ${state}`);
      const again = await saveFromMenu(d, d.A), now = await each(joint);
      t.check(`${tag}: the next save is a joint one`, again.frames >= 0 && now[0] > n[0] && now[0] === now[1], `${again.frames} frames; ${n} -> ${now}`);
      const bad = d.all.flatMap((e, i) => luaErrors(e, from[i]));
      t.check(`${tag}: no Lua error`, bad.length === 0, bad[0] ?? '');
      t.note(notes());
      return;
    }
    await quiet(60);
    const n1 = await joint(d.A);
    t.check(`${tag}: A sees the ending to its end alone, both have the title and are out of the League`, !!end && end[0] && !end[1] && (await both()) && !(await each(inside)).some(Boolean), `credits ${end}; ${await say()}`);
    t.check(`${tag}: meanwhile B walks out of the Center they woke in, and on`, !!out.left && out.walks, JSON.stringify(out));
    if (EMERALD) t.check(`${tag}: what follows the ending is ready in both games, the Pokédex upgrade and the scene at home`,
      (await each((e) => varGet(e, NEXT.dex))).every((v) => v === 1) && (await each((e) => varGet(e, NEXT.house))).every((v) => v === 3), `${await each((e) => varGet(e, NEXT.dex))} ${await each((e) => varGet(e, NEXT.house))}`);

    // into the League by its door: `who` presses up below it, and the first room's scene runs
    const enter = async (who) => {
      for (const e of who) await teleport(d, e, ...L.outside);
      await d.step(60); for (const e of who) await e.keys(KEY.UP); await d.step(24); for (const e of who) await e.keys(0);
      const inFirst = async () => (await Promise.all(who.map(pos))).every((p) => p && p.group === L.group && p.map === L.first);
      const went = await d.until(inFirst, { max: 1200 });
      await d.step(300); await quiet(60);
      const at = await Promise.all(who.map((e) => varGet(e, L.state))), won = await Promise.all(who.map(async (e) => (await Promise.all(L.flags.map((f) => flag(e, f)))).map(Number).join('')));
      return { ok: went >= 0 && (await inFirst()) && at.every((v) => v === 1) && won.every((w) => w === '0000'), won };
    };
    if (how === 'back') {
      t.check(`${tag}: with A in the credits B is held at the League's door, and can turn round`, out.held && out.back, JSON.stringify(out));
      const full = strong(S[2], [[SWIFT, 60], [SWIFT, 60]], mon);
      const swift = async (e) => { await giveOwn(e, full); for (const f of L.flags) await setFlag(e, f); await setVar(e, L.state, 4); };
      const two = await enter(d.all);
      t.check(`${tag}: with A back both go into the League, its first scene runs`, two.ok, `${await say()}; members ${two.won}`);
      for (const e of d.all) await swift(e);
      await teleport(d, d.B, L.group, L.last, 5, 7); await teleport(d, d.A, L.group, L.last, 6, 7); await d.step(200); await quiet(60);
      await climb(d.B);
      await pairWin(async () => true);
      const r2 = [await last(d.A), await last(d.B)];
      // who fought from the last room walks in after it: the Champion again, their own battle, or nobody and on up to the Hall
      const again = await each(async (e) => (await pos(e))?.map === L.last);
      let twice = false;
      if (again[0]) {
        await climb(d.A); await d.step(300);
        if ((await look(d.A)).free) await climb(d.A, L.hall); else twice = await soloWin(d.A);
      }
      const end2 = await ended(ENDING, { who: d.all });
      await quiet(60);
      t.check(`${tag}: both beat the Champion and see the ending`, r2.join() === '1,1' && !!end2 && end2.every(Boolean) && (await both()) && !(await each(inside)).some(Boolean), `results ${r2}; A left in the last room ${again[0]}, fought twice ${twice}; credits ${end2}; ${await say()}`);
      // A leaves and B, as the game then tells them to, leaves the room too: B's League is their own
      for (const e of d.all) { await e.lua('coop.leave(); return ""'); await d.step(180); } await quiet(60);
      const one = await enter([d.B]);
      t.check(`${tag}: with A gone B goes into the League alone, its first scene runs`, one.ok, `${await say()}; members ${one.won}`);
      await swift(d.B); await teleport(d, d.B, L.group, L.last, 5, 7); await d.step(200); await quiet(60);
      await climb(d.B);
      const fought = await soloWin(d.B);
      const end3 = await ended(ENDING, { who: [d.B] });
      await quiet(60);
      t.check(`${tag}: alone B beats the Champion and sees the ending`, fought && !!end3 && end3[1] && (await walks(d.B)), `credits ${end3}; ${await say()}`);
      await d.connect(); await d.step(300); await quiet(120);
      const walk = []; for (const e of d.all) walk.push(await walks(e));
      t.check(`${tag}: together again, both walk`, walk.every(Boolean) && !(await each(inside)).some(Boolean), `walk ${walk}; ${await say()}`);
      const wrong = d.all.flatMap((e, i) => luaErrors(e, from[i]));
      t.check(`${tag}: no Lua error`, wrong.length === 0, wrong[0] ?? '');
      t.note(notes());
      return;
    }
    // each goes on from its save, in both orders
    for (const order of [[d.A, d.B], [d.B, d.A]]) {
      const names = order.map((e) => e.name).join(' then ');
      let ok = true, times = [];
      for (const e of order) {
        await e.keys(COMBO); await d.step(60); await e.keys(0);
        await d.until(async () => !(await inOverworld(e)), { max: 300 });
        const r = await playOn(d, e, async () => true);
        ok = ok && r.ok; times = times.concat(r.times);
        await d.step(300); await quiet(60);
      }
      await d.until(async () => !(await each(inside)).some(Boolean), { max: 1200 }); await d.step(120); await quiet(60);
      const state = await say(), shut = (await each(inside)).some(Boolean), titles = await both(), walk = [];
      for (const e of d.all) walk.push(await walks(e));
      t.check(`${tag}: ${names} reset and continued: both with the title, out of the League and walking`, ok && !shut && titles && walk.every(Boolean), `returns ${times.join('/')}; walk ${walk}; ${state}`);
      if (!ok || shut || walk.includes(false)) t.note(`${await d.diag()}`);
    }
    await quiet(60);

    const next = await saveFromMenu(d, d.A), then = await each(joint);
    t.check(`${tag}: the next save is a joint one`, next.frames >= 0 && then[0] > n0 && then[0] === then[1], `${next.frames} frames; ${n0} -> ${n1} -> ${then}`);
    // the League again, from its door
    const again = await enter(d.all);
    t.check(`${tag}: both go into the League again and the first room's scene runs, its members not beaten`, again.ok, `${await say()}; members ${again.won}`);
    const errs = d.all.flatMap((e, i) => luaErrors(e, from[i]));
    t.check(`${tag}: no Lua error`, errs.length === 0, errs[0] ?? '');
    t.note(notes());
  } finally { await d.close(); }
}
