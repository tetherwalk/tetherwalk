// SPDX-License-Identifier: GPL-3.0-or-later

// league-whiteout-restart: one player's whole team faints inside the League in a battle the partner's Pokémon win. The game's whiteout
// takes that player to the heal place and puts the League back to its start, which is the story of both, while the partner is still
// behind the shut rooms. The one inside is brought out to the partner, and the League starts over: both walk in, battle the first
// member and go on into the second one's room. Three times: with the first member just beaten, the second and the last.
// The first time the battle is played: B's only Pokémon blows itself up and A's win.
// Invented memory setup: both warped into place in a new game, one Pokémon each, the League's heal place written as the last one used,
// the member's reserves without HP, their attacks harmless and their two on the field at 1 HP from the turn both should win on; and the
// other two times the lost battle is not played: B's HP is written to 0 in the field, the state such a battle leaves.
// COOP_LEAGUE=2 (or 1,4): only those, by members beaten.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, BM, MON, bagAll, flag, giveOwn, pos, posStr, setFlag, setVar, varGet } from '../lib/game.mjs';
import { PLACE, REC } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';
import { look } from '../lib/bot.mjs';
import { faintAll, settle, team, healed } from './all-fainted-no-battle.mjs';
import { enemyMoves, fightToEnd, last, pairState, strong, turnSelect, waitTurn } from './pair-battle-switches.mjs';

export const title = 'a whiteout inside the League: the partner is brought out and the League starts over with both';
export const unlocked = true;

// per game: the rooms (rooms[0] the first member's), the tile below the door into the first one, the map of the League's heal place and
// its tile, the members' flags and the League's variable
const FRLG = { group: 1, rooms: [75, 76, 77, 78], outside: [13, 0, 4, 2], heal: [3, 9, 11, 7], flags: [0x4B8, 0x4B9, 0x4BA, 0x4BB], state: 0x68 };
const PLACES = {
  bpre: FRLG,
  rr41: FRLG,
  bpee: { group: 16, rooms: [0, 1, 2, 3], outside: [16, 9, 5, 3], heal: [0, 8, 18, 6], flags: [0x4FB, 0x4FC, 0x4FD, 0x4FE], state: 0x9C },
};
const HARMLESS = PLACE.harmlessMove ?? 45; // Growl
const SWIFT = 129, EXPLOSION = 153;
const LAST_HEAL = 0x1C; // SaveBlock1.lastHealLocation: { s8 group, s8 map, s8 warpId, pad, s16 x, s16 y }
const KEYS = { 1: KEY.DOWN, 2: KEY.UP, 3: KEY.LEFT, 4: KEY.RIGHT };

export const skip = () => (PLACES[REC.id] ? null : 'the League rooms are not set up for this game');

const said = (e) => e.logs.filter((l) => !/coop-(part|status)|__EVAL__/.test(l)).slice(-6).join(' | ');
const together = (a, b) => !!a && !!b && a.group === b.group && a.map === b.map;

export default async function (t, states) {
  for (const k of (process.env.COOP_LEAGUE ?? '1,2,4').split(',').map(Number)) await once(t, states, PLACES[REC.id], k);
}

async function once(t, states, L, k) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  const where = async () => `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`;
  const story = async (e) => `${(await Promise.all(L.flags.map((f) => flag(e, f)))).map(Number).join('')} ${await varGet(e, L.state)}`;
  const both = async () => `${await where()}; League ${await story(d.A)} / ${await story(d.B)}`;
  const kept = async (e) => JSON.stringify([(await team(e)).map((m) => m.sp), await e.lua('return coop.client.save:money()'), await bagAll(e)]);
  const same = async () => together(await pos(d.A), await pos(d.B));
  // A pressed on whoever is busy, until both are free
  const quiet = async (rounds = 600) => {
    for (let i = 0, calm = 0; i < rounds && calm < 4; i++) {
      const busy = [];
      for (const e of d.all) if (!(await look(e)).free) busy.push(e);
      calm = busy.length ? 0 : calm + 1;
      for (const e of busy) await e.keys(KEY.A);
      await d.step(4); for (const e of busy) await e.keys(0); await d.step(14);
    }
  };
  // e walks beside (x, y), around the map's people, one step at a time; true once there or off the map
  const walkTo = async (e, x, y) => {
    const p0 = await pos(e);
    for (let i = 0; i < 60; i++) {
      const p = await pos(e);
      if (!together(p, p0)) return true;
      const n = await e.lua(`local c = coop.client; local p, b = c.save:position(), {}
        for _, o in ipairs(c:_objects()) do b[o.x .. "," .. o.y] = true end
        local r = require("lib.follow").path(c.env.mem, p.x, p.y, ${x}, ${y}, b, 60)
        return r and (r[1] and tostring(r[1]) or "there") or "none"`);
      if (n === 'there') return true;
      if (n === 'none') return false;
      await e.keys(KEYS[n]); await d.step(10); await e.keys(0); await d.step(10);
      if (!(await look(e)).free) await quiet(60);
    }
    return false;
  };
  // e talks to the room's member, and both battle and win, from the turn `until` is true on
  const battle = async (e, until) => {
    const [x, y] = (await e.lua('local o = coop.client:_objects()[1]; return o and o.x .. "," .. o.y or "0,0"')).split(',').map(Number);
    await walkTo(e, x, y + 1);
    await e.press(KEY.UP, 4, 4); await d.step(20);
    for (let i = 0; i < 150 && (await pairState(e)) === 'nil'; i++) { await e.press(KEY.A, 4, 4); await d.step(14); }
    if ((await d.until(async () => (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle', { max: 2400 })) < 0) return false;
    if (!(await waitTurn(d))) return false;
    await enemyMoves(d, HARMLESS);
    const slots = await d.A.rr(A.gBattlerPartyIndexes, 8), out = [slots.readUInt16LE(2), slots.readUInt16LE(6)];
    for (let i = 0; i < 6; i++) if (!out.includes(i)) await d.A.w16(A.gEnemyParty + i * MON.bytes + MON.hp, 0);
    await fightToEnd(d, { each: async () => {
      if (!(await turnSelect(d)) || (until && !(await until()))) return;
      for (const b of [1, 3]) { const at = A.gBattleMons + b * BM.bytes + BM.hp; if ((await d.A.r16(at)) > 1) await d.A.w16(at, 1); }
    } });
    return true;
  };
  // e goes on by the door at the top of the room, and the other after them if the crossing did not take both
  const north = async (e) => {
    const p0 = await pos(e);
    const door = (await e.lua(`local f, c = require("lib.follow"), coop.client; local p, best = c.save:position(), nil
      local h, i = f.header(c.env.mem, p.group, p.map), 0
      local w = f.warp_by_id(c.env.mem, h, 0)
      while w do if w.y < p.y and (not best or w.y < best.y) then best = w end; i = i + 1; w = f.warp_by_id(c.env.mem, h, i) end
      return best and best.x .. "," .. best.y or "0,0"`)).split(',').map(Number);
    await walkTo(e, door[0], door[1] + 1);
    for (let i = 0; i < 8 && together(await pos(e), p0); i++) { await e.keys(KEY.UP); await d.step(20); await e.keys(0); await d.step(20); }
    await d.step(300); await quiet();
  };
  const tag = `${k} beaten`;
  try {
    await d.connect();
    const S = PLACE.gym?.species ?? [277, 280, 283], mon = { level: 60, exp: 211060, hp: 700, stat: 600 };
    await giveOwn(d.A, strong(S[0], [[SWIFT, 60], [SWIFT, 60]], mon));
    const played = k === 1;
    await giveOwn(d.B, played ? strong(S[2], [[EXPLOSION, 60], [EXPLOSION, 60]], { ...mon, hp: 60, stat: 60 }) : strong(S[2], [[SWIFT, 60], [SWIFT, 60]], mon));
    for (const e of d.all) {
      for (let i = 0; i < k - (played ? 1 : 0); i++) await setFlag(e, L.flags[i]);
      await setVar(e, L.state, k);
      const at = (await e.r32(A.gSaveBlock1Ptr)) + LAST_HEAL, [g, m, x, y] = L.heal;
      await e.w8(at, g); await e.w8(at + 1, m); await e.w8(at + 2, 0xFF); await e.w16(at + 4, x); await e.w16(at + 6, y);
    }
    await d.step(60);
    await teleport(d, d.B, L.group, L.rooms[k - 1], 5, 7);
    await teleport(d, d.A, L.group, L.rooms[k - 1], 6, 7);
    await d.step(120);

    let own = await kept(d.A);
    const from = d.A.logs.length;
    if (played) {
      const began = await battle(d.A, async () => !(await team(d.B)).some((m) => m.hp > 0));
      own = null; // the prize and the experience are A's: compared from here on
      t.check(`${tag}: the member is battled by both and A's Pokémon win`, began && (await last(d.A)) === '1', `result ${await last(d.A)} ${await last(d.B)}; ${await both()}; ${await d.diag()}`);
    } else await faintAll(d.B);
    // the way out runs by itself: A is only pressed through the member's words
    let out = -1, woke = null;
    for (let i = 0; i < 400 && out < 0; i++) {
      for (const e of d.all) if (!(await look(e)).free) await e.keys(KEY.A);
      await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
      const a = await pos(d.A), b = await pos(d.B);
      if (b && b.group !== L.group) woke ??= await team(d.B);
      if (woke && !own) own = await kept(d.A);
      if (woke && together(a, b)) out = i;
    }
    await quiet();
    t.check(`${tag}: B woke outside and A was brought out to them`, out >= 0, `${await both()}; ${d.A.logs.slice(from).filter((l) => /put back|partner/.test(l)).slice(-4).join(' | ')}; ${await d.diag()}`);
    if (out < 0) return;
    t.check(`${tag}: B healed, A with the same team, money and bag, the League at its start in both`, healed(await team(d.B)) && (await kept(d.A)) === own
      && (await story(d.A)) === '0000 0' && (await story(d.B)) === '0000 0', `${await both()}; ${own} -> ${await kept(d.A)}`);

    if (played) await giveOwn(d.B, strong(S[2], [[SWIFT, 60], [SWIFT, 60]], mon));
    for (const e of d.all) await teleport(d, e, ...L.outside);
    await d.step(60);
    for (const e of d.all) await e.keys(KEY.UP);
    await d.step(24);
    for (const e of d.all) await e.keys(0);
    const first = async () => { const a = await pos(d.A); return (await same()) && a.group === L.group && a.map === L.rooms[0]; };
    const inside = await d.until(first, { max: 1200 });
    await d.step(300); await quiet();
    t.check(`${tag}: both walk into the first room and its scene runs`, inside >= 0 && (await first()) && (await story(d.A)) === '0000 1' && (await story(d.B)) === '0000 1', await both());
    if (inside < 0) return;

    const again = await battle(d.B);
    await quiet();
    t.check(`${tag}: the first member is battled again by both, and won`, again && (await last(d.A)) === '1' && (await last(d.B)) === '1' && (await story(d.A)) === '1000 1' && (await story(d.B)) === '1000 1',
      `results ${await last(d.A)} ${await last(d.B)}; ${await both()}; ${await d.diag()}`);

    // on into the second member's room (Emerald has a corridor between)
    const second = async (e) => { const p = await pos(e); return !!p && p.group === L.group && p.map === L.rooms[1]; };
    // whoever stands nearer the door goes first (the other one may be behind them on the only way), with the other close behind:
    // the door of a Together pair waits for both
    for (let i = 0; i < 6 && !((await second(d.A)) && (await second(d.B))); i++) {
      const a = await pos(d.A), b = await pos(d.B), [e, p, o] = together(a, b) ? (a.y > b.y ? [d.B, b, d.A] : [d.A, a, d.B]) : (await second(d.A)) ? [d.B] : [d.A];
      if (o) await walkTo(o, p.x, p.y + 1);
      await north(e);
    }
    t.check(`${tag}: both go on into the second member's room and its scene runs`, (await second(d.A)) && (await second(d.B)) && (await story(d.A)) === '1000 2' && (await story(d.B)) === '1000 2',
      `${await both()}; ${said(d.A)} / ${said(d.B)}`);
  } finally { await d.close(); }
}
