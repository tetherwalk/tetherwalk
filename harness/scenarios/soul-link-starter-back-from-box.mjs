// SPDX-License-Identifier: GPL-3.0-or-later

// soul-link-starter-back-from-box: a Soul Link save that a released package damaged, with the fallen starter already in the box of
// the fallen, loaded by this build. Runs only when COOP_OLD_LUA names the coop_main.lua of an unpacked release with the bug
// (0.1.0-alpha.3: a failed first encounter in the starter's area marked both starters fallen). Emerald.
// (1) The released build: real starters from Birch's bag, permadeath + soul_link + first_encounter, A runs from the first wild
// Pokémon of Route 101 (both starters marked), then each player catches on another route and its starter goes to Box 14. A saves
// both games from the start menu. (2) Both apps reopen with this build's Lua over the same .sav and checkpoint folder, CONTINUE and
// join: the starter is back, alive and unmarked, the catch is still there. (3) The player takes it out of the box and it stays.
// (4) They save, reopen and join again: nothing is given a second time.
// Invented memory setup (it does not exist in the game): 1 Master Ball each; for the catch, SaveBlock1's map number and the map
// header's section are set to Route 103's while the player stands in Route 101's grass (the map number is put back after the
// throw); in (3) the PC's withdrawal is written by the bench (the box record to the party, with the party-only bytes the starter
// had when it was received).
import { KEY, LUA_MAIN } from '../lib/emu.mjs';
import { A, MON, PLAYER_PARTY, PLAYER_PARTY_COUNT, inOverworld, pos } from '../lib/game.mjs';
import { PLACE, FAMILY, sym } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';
import { savedOnDisk } from '../lib/duo.mjs';
import { msgRe } from '../lib/msg.mjs';
import { ACTION_CURSOR } from './pair-battle-switches.mjs';
import { encounter, RUN_AT } from './wild-pair-battle.mjs';
import { balls, throwBall, nickAndFinish, menuOf } from './wild-pair-catch-one-rule.mjs';
import { openBag, playThrough } from './starters-in-parallel.mjs';
import { rule, section } from './soul-link-pair-catch.mjs';
import { pairOn, reopen, count, whoIsYes } from './old-checkpoint-loads.mjs';
import { saveFromMenu, synced } from './joint-save.mjs';
import { continueGame } from './reset-without-saving.mjs';

export const title = 'Soul Link: a released build\'s save with the fallen starter already in Box 14 gets the starter back, once';
export const unlocked = true;
export const skip = () => {
  if (!process.env.COOP_OLD_LUA) return 'no COOP_OLD_LUA: the coop_main.lua of an unpacked released package with the bug';
  return FAMILY !== 'emerald' || PLACE.startersWhy || PLACE.starterScreen ? 'needs the starter choice at Birch\'s bag (Emerald)' : undefined;
};

const START_SEC = 0x10; // MAPSEC_ROUTE_101
const ROUTE103 = { num: 18, sec: 0x12 }; // MAP_ROUTE103 (group 0) and MAPSEC_ROUTE_103
const FALLEN_BOX = 'box 14'; // the fallen go to the last free slot, searched from the last box down

// Every Pokémon the game holds: the party and the PC's 14 boxes of 30
const holdings = async (e) => [].concat(JSON.parse(await e.lua(`local mon = require("lib.mon")
  local m = coop.client.challenge.mem
  local out = {}
  local function add(where, a, size, hp)
    local raw = m.readRange(a, size)
    out[#out + 1] = { where = where, sp = mon.species(raw), pid = m.read32(a), met = mon.met_area(raw),
      marked = mon.marked_at(m, a) and true or false, hp = hp }
  end
  for i = 0, m.read8(${PLAYER_PARTY_COUNT}) - 1 do
    local a = ${PLAYER_PARTY} + i * ${MON.bytes}
    add("party", a, ${MON.bytes}, m.read16(a + mon.HP))
  end
  local base = m.read32(${sym('gPokemonStoragePtr')})
  for i = 0, 14 * 30 - 1 do
    local a = base + 4 + i * 80
    if mon.has_at(m, a) then add("box " .. (i // 30 + 1), a, 80) end
  end
  return require("lib.json").encode({ list = out })`)).list);
const one = (m) => `${m.sp}@${m.met} ${m.where}${m.marked ? ' MARKED' : ''}${m.hp === undefined ? '' : ` hp${m.hp}`}`;
const fmt = (list) => list.map(one).join(', ') || 'nothing';
const both = async (d) => ({ A: await holdings(d.A), B: await holdings(d.B) });
const said = (h) => `A [${fmt(h.A)}]; B [${fmt(h.B)}]`;
const every = (h, pred) => ['A', 'B'].every((k) => pred(h[k], k));

// A wild battle of `e` alone in Route 101's grass; `route103`: counted as Route 103's, so it is not the starter's area
const mapNum = async (e) => (await e.r32(sym('gSaveBlock1Ptr'))) + 5; // SaveBlock1.location.mapNum
async function wild(d, e, route103) {
  const G = PLACE.grass;
  await teleport(d, e, G.group, G.map, G.x, G.y);
  await d.step(60);
  const num = await e.r8(await mapNum(e));
  if (route103) {
    await e.w8(await mapNum(e), ROUTE103.num);
    await e.w8(A.gMapHeader + 0x14, ROUTE103.sec);
  }
  const at = await section(e);
  return { legs: await encounter(d, e), sec: at, restore: async () => e.w8(await mapNum(e), num) };
}
// `e` catches its first wild Pokémon "of Route 103" with its Master Ball, then goes back to `home`
async function catches(t, d, e, home) {
  const w = await wild(d, e, true);
  await d.step(300);
  for (let n = 0; n < 40 && !(await menuOf(e, 0)); n++) { await e.keys(KEY.A); await d.step(4); await e.keys(0); await d.step(40); }
  const open = await throwBall(d, e, 0);
  await d.step(60);
  await w.restore();
  await nickAndFinish(d, e);
  await d.step(900); // the starter is buried while its player is free
  t.check(`(1) ${e.name} catches on the other route`, w.legs >= 0 && w.sec === ROUTE103.sec && open && (await inOverworld(e)),
    `${w.legs} legs, section ${w.sec}, bag ${open}; ${fmt(await holdings(e))}`);
  await teleport(d, e, home.group, home.map, home.x, home.y);
  await d.step(60);
}

const RULES = ['permadeath', 'soul_link', 'first_encounter'];
async function rules(d) {
  for (const k of RULES) await rule(d, k, true);
}
const running = (e) => e.lua(`local r = coop.client:_rules() return tostring(${RULES.map((k) => `r.${k}`).join(' and ')})`);
// Both apps close and reopen with this build's Lua over their .sav and checkpoint folders, CONTINUE and join. `look`: called
// between the two, when each game is what its .sav holds and no rule is in force yet
async function restart(t, d, step, look) {
  for (const which of ['A', 'B']) await reopen(d, which, { scripts: [LUA_MAIN] });
  const at = [await continueGame(d, d.A), await continueGame(d, d.B)];
  t.check(`${step} both apps reopen with this build and CONTINUE from their .sav`, at.every((f) => f >= 0) && !d.A.crashed && !d.B.crashed,
    `frames ${at.join('/')}`);
  if (look) await look();
  // the app gives each game its player's settings when it starts, before the two join
  for (const e of d.all) for (const k of RULES) await e.lua(`coop.client:set_rule("${k}", true) return "ok"`);
  await d.connect();
  await whoIsYes(d);
  const ok = await d.until(() => synced(d), { max: 1800 });
  await d.step(900);
  t.check(`${step} they join and both run permadeath, soul_link and first_encounter`,
    ok >= 0 && (await running(d.A)) === 'true' && (await running(d.B)) === 'true', `synced ${ok}; A ${await running(d.A)}, B ${await running(d.B)}`);
  for (const e of d.all) for (const l of e.logs.filter((x) => /checkpoint/i.test(x))) t.note(`${step} ${e.name}: ${l}`);
}

async function saveBoth(t, d, step) {
  const r = await saveFromMenu(d, d.A);
  await d.step(180);
  t.check(`${step} A saves from the start menu: both .sav files hold a game`,
    r.frames >= 0 && savedOnDisk(d.A.sav) && savedOnDisk(d.B.sav), `${r.frames} frames`);
}

export default async function (t, states) {
  const d = await pairOn(states, [process.env.COOP_OLD_LUA]);
  try {
    // ---- (1) the released build
    await d.connect();
    await openBag(t, d);
    await d.A.press(KEY.A, 4, 4); await d.step(60);
    await d.A.press(KEY.A, 4, 4); await d.step(30);
    await d.B.press(KEY.RIGHT, 4, 20); await d.step(10);
    await d.B.press(KEY.A, 4, 4); await d.step(60);
    await d.B.press(KEY.A, 4, 4); await d.step(30);
    const used = await playThrough(d, d.A, { max: 1500, also: d.B });
    await d.step(180);
    t.check('(1) both take their starter at Birch\'s bag and are free after the first battle', used >= 0, `${used} presses`);
    await rules(d);
    await d.step(120);
    for (const e of d.all) await balls(e, 1);
    const starter = {}, tail = {}, home = {};
    for (const [k, e] of [['A', d.A], ['B', d.B]]) {
      starter[k] = (await holdings(e))[0];
      tail[k] = (await e.rr(PLAYER_PARTY + 80, MON.bytes - 80)).toString('hex');
      home[k] = await pos(e);
    }
    const start = await both(d);
    t.check('(1) each has its starter alone, alive and unmarked', every(start, (l) => l.length === 1 && !l[0].marked && l[0].hp > 0 && l[0].met === START_SEC), said(start));

    const first = await wild(d, d.A, false);
    for (let n = 0; n < 900 && !(await inOverworld(d.A)); n++) {
      await d.A.w8(ACTION_CURSOR, RUN_AT);
      await d.A.keys(KEY.A); await d.step(4); await d.A.keys(0); await d.step(14);
    }
    await d.step(900);
    const lost = await both(d);
    t.check('(1) A runs from the first wild Pokémon of Route 101: the released build marks both starters fallen',
      first.legs >= 0 && first.sec === START_SEC && every(lost, (l) => l.length === 1 && l[0].marked), said(lost));
    await teleport(d, d.A, home.A.group, home.A.map, home.A.x, home.A.y);
    await d.step(60);

    await catches(t, d, d.A, home.A);
    await catches(t, d, d.B, home.B);
    const buried = await both(d);
    const caught = {};
    for (const k of ['A', 'B']) caught[k] = buried[k].find((m) => m.pid !== starter[k].pid);
    const damaged = (h) => every(h, (l, k) => l.length === 2 &&
      l.some((m) => m.pid === starter[k].pid && m.where === FALLEN_BOX && m.marked) &&
      l.some((m) => m.pid === caught[k]?.pid && m.where === 'party' && !m.marked));
    t.check('(1) the bug is complete: each starter is in Box 14 marked fallen, the catch is in the party', damaged(buried), said(buried));
    if (!damaged(buried)) return;
    await saveBoth(t, d, '(1)');

    // ---- (2) this build over the same saves
    await restart(t, d, '(2)', async () => {
      const h = await both(d);
      t.check('(2) the continued games are the damaged ones: the starter in Box 14, marked', damaged(h), said(h));
    });
    const back = await both(d);
    const starterOf = (l, k) => l.filter((m) => m.pid === starter[k].pid);
    const catchOf = (l, k) => l.filter((m) => m.pid === caught[k].pid);
    const whole = (h) => every(h, (l, k) => l.length === 2 && starterOf(l, k).length === 1 && catchOf(l, k).length === 1 &&
      l.every((m) => !m.marked && (m.where !== 'party' || m.hp > 0)));
    t.check('(2) the starter is there once, alive and unmarked, in both games, and so is the earlier catch', whole(back), said(back));
    // the mod takes the mark off where the Pokémon is and never moves it: the player takes it out of the box
    t.check('(2) the starter stays in Box 14, unmarked, for its player to take out, in both games',
      every(back, (l, k) => starterOf(l, k)[0]?.where === FALLEN_BOX), said(back));
    const note = msgRe('note.starter_back');
    // once, also when the joint checkpoint loaded on joining takes the save back and the starter is settled again
    t.check('(2) each player is told once that the starter had not fallen', count(d.A, note) === 1 && count(d.B, note) === 1, `A ${count(d.A, note)}, B ${count(d.B, note)}`);

    // ---- (3) the player takes it out of the box
    for (const [k, e] of [['A', d.A], ['B', d.B]]) {
      await e.lua(`local m, mon = coop.client.challenge.mem, require("lib.mon")
        local base, n = m.read32(${sym('gPokemonStoragePtr')}), m.read8(${PLAYER_PARTY_COUNT})
        for i = 0, 14 * 30 - 1 do
          local a = base + 4 + i * 80
          if mon.has_at(m, a) and m.read32(a) == ${starter[k].pid} then
            local dst, tail = ${PLAYER_PARTY} + n * ${MON.bytes}, "${tail[k]}"
            for o = 0, 76, 4 do m.write32(dst + o, m.read32(a + o)); m.write32(a + o, 0) end
            for o = 1, #tail, 2 do m.write8(dst + 80 + o // 2, tonumber(tail:sub(o, o + 1), 16)) end
            m.write8(${PLAYER_PARTY_COUNT}, n + 1)
            break
          end
        end
        return "ok"`);
    }
    await d.step(900);
    const out = await both(d);
    const inParty = (h) => whole(h) && every(h, (l, k) => starterOf(l, k)[0]?.where === 'party');
    t.check('(3) taken out of the box, the starter stays in the party, alive and unmarked, in both games', inParty(out), said(out));

    // ---- (4) once
    await saveBoth(t, d, '(4)');
    await restart(t, d, '(4)');
    const again = await both(d);
    t.check('(4) after another restart and join nothing is given again: one starter, one catch, both in the party', inParty(again), said(again));
    t.check('(4) nobody is told again', count(d.A, note) === 0 && count(d.B, note) === 0, `A ${count(d.A, note)}, B ${count(d.B, note)}`);
  } finally { await d.close(); }
}
