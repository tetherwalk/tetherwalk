// SPDX-License-Identifier: GPL-3.0-or-later

// emerald-own-character: a boy and a girl play Emerald together and each keeps the character they chose (siblings = "mixed").
// The story is the host's in both games (lib/story_side.lua). Both ways round (boy host and girl guest, girl host and boy guest),
// each from power-on: the intro; out of the truck into the SAME house, Mom's scene in both; each screen shows both characters in
// their own colours (palette RAM); the same rival on Route 103, whose colours and the partner's do not mix, battled as a pair;
// then SAVE, each game alone again, and the home is still the one it was.
import { Duo, savedOnDisk } from '../lib/duo.mjs';
import { rmSync, mkdirSync } from 'node:fs';
import { join } from 'node:path';
import { KEY, LOCAL } from '../lib/emu.mjs';
import { A, pos, posStr, cb2, inOverworld, flag, setFlag, setVar, givePokemon } from '../lib/game.mjs';
import { sym, fn, titleCb2, introMovieCb2 } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';
import { continueAndSettle } from '../lib/continue-bench.mjs';
import { saveFromMenu } from './joint-save.mjs';
import { finish, pairState, last } from './first-rival-battle.mjs';
import { FLAG, VAR, TORCHIC, MUDKIP, clearFlag } from './starters-in-parallel.mjs';

export const title = 'Emerald, "mixed": a boy and a girl keep their characters and share one home, one rival and one story';

const NAMING = fn('CB2_NamingScreen'), CHOOSE_GENDER = fn('Task_NewGameBirchSpeech_ChooseGender');
const NAME_YESNO = fn('Task_NewGameBirchSpeech_ProcessNameYesNoMenu');
const SB2 = sym('gSaveBlock2Ptr'), SMENU = sym('sMenu#3'), TASKS = sym('gTasks');
const SIDE = 0x16, TRUCK = { group: 25, map: 40 }, ROUTE_103 = { group: 0, map: 18 };
const HOUSE_1F = [{ group: 1, map: 0 }, { group: 1, map: 2 }]; // Brendan's, May's
const RIVAL = [{ trainer: 520, gfx: [100, 104] }, { trainer: 529, gfx: [105, 109] }]; // by the RIVAL's character: Brendan, May
const HIDE_RIVAL_103 = 0x2D3, TFLAG = 0x500;

const tap = async (d, e, k, hold = 4, after = 0) => { await e.keys(KEY[k]); await d.step(hold); await e.keys(0); await d.step(after); };
const key = (e) => e.lua('local l = coop.client.screen.last; return l and l.ready and l.key or ""');
const stage = async (e) => Number(await e.lua('return coop.client.screen.stage or 0'));
const sfunc = async (e) => ((await e.r8(TASKS + 4)) ? e.r32(TASKS) : 0);
const byte = async (e, at) => e.r8((await e.r32(SB2)) + at);
const free = async (e) => (await inOverworld(e)) && (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;
const on = (p, m) => !!p && p.group === m.group && p.map === m.map;

// The palette (colours 1-15, hex) and graphics id of an object: the player's (who = "me"), the partner's ghost ("partner") or
// the first object drawn with a graphics id of a range
async function drawn(e, who, range = []) {
  const s = await e.lua(`local c = coop.client; local mb = require("lib.mailbox"); local A = require("data.symbols").addr
    local id
    if "${who}" == "me" then id = c.save:player_object_id()
    elseif "${who}" == "partner" then id = c.save:objects_with(mb.PARTNER_LOCAL_ID)[1]
    else for i = 0, 15 do local o = c.save:object(i); if o and o.active and o.gfx >= ${range[0] ?? 0} and o.gfx <= ${range[1] ?? 0} then id = i break end end end
    if not id then return "none" end
    local spr = emu:read8(c.save:object_addr(id) + 4)
    local n = emu:read16(A.gSprites + spr * 0x44 + 4) >> 12
    return c.save:object(id).gfx .. " " .. n .. " " .. (emu:readRange(0x05000200 + n * 32 + 2, 30):gsub(".", function(x) return string.format("%02x", x:byte()) end))`);
  if (s === 'none') return { gfx: -1, place: -1, pal: 'none' };
  const [gfx, place, pal] = s.split(' ');
  return { gfx: Number(gfx), place: Number(place), pal };
}

// Each screen shows both in their own colours: A's picture of the partner has the colours of B's own character and the other way
async function colours(t, d, where) {
  await d.step(120);
  const [am, ap, bm, bp] = [await drawn(d.A, 'me'), await drawn(d.A, 'partner'), await drawn(d.B, 'me'), await drawn(d.B, 'partner')];
  t.check(`${where}: each screen shows both characters in their own colours`, ap.pal === bm.pal && bp.pal === am.pal && am.pal !== bm.pal && am.pal !== 'none',
    `A: own ${am.place}:${am.pal.slice(0, 12)}, partner ${ap.place}:${ap.pal.slice(0, 12)}; B: own ${bm.place}:${bm.pal.slice(0, 12)}, partner ${bp.place}:${bp.pal.slice(0, 12)}`);
}

// Power-on to the truck: each chooses their own gender and name; every box gets A in the game that shows it
async function intro(d, genders) {
  if ((await d.until(async () => (await cb2(d.A)) === introMovieCb2, { max: 1500 })) < 0) throw new Error('no intro movie');
  await d.step(90);
  await tap(d, d.A, 'A');
  if ((await d.until(async () => (await cb2(d.A)) === titleCb2, { max: 600 })) < 0) throw new Error('no title');
  for (const [want, k] of [[3, 'A'], [4, 'START'], [5, 'A']]) {
    for (let i = 0; i < 12 && (await stage(d.A)) < want; i++) { await d.step(20); await tap(d, d.A, k, 4, 30); }
    if ((await d.until(async () => (await stage(d.B)) >= want, { max: 600 })) < 0) throw new Error(`B never reaches stage ${want}`);
  }
  const named = new Set();
  for (let n = 0; n < 1500; n++) {
    const at = [await pos(d.A), await pos(d.B)];
    if (at.every((p) => on(p, TRUCK)) && (await inOverworld(d.A)) && (await inOverworld(d.B))) return;
    for (const [i, e] of [d.A, d.B].entries()) {
      const f = await sfunc(e), c = await cb2(e);
      if (f === CHOOSE_GENDER) {
        await d.step(20);
        await tap(d, e, (await e.r8(SMENU + 2)) === genders[i] ? 'A' : genders[i] ? 'DOWN' : 'UP', 4, 20);
      } else if (c === NAMING) {
        if (named.has(e)) continue;
        await d.step(90);
        for (const k of ['A', 'START', 'A']) await tap(d, e, k, 4, 24);
        named.add(e);
      } else if (f === NAME_YESNO || (await key(e)) !== '') await tap(d, e, 'A', 4, 2);
    }
    await d.step(8);
  }
  throw new Error(`the intro does not end in the truck: ${posStr(await pos(d.A))} / ${posStr(await pos(d.B))}`);
}

// Out of the truck and through Mom's scene, until both games are free inside a house
async function toTheHouse(d) {
  for (let n = 0; n < 200; n++) {
    let moved = 0;
    for (const e of [d.A, d.B]) if (on(await pos(e), TRUCK)) { await e.keys(KEY.RIGHT); moved++; } else await e.keys(0);
    if (!moved) break;
    await d.step(8);
  }
  for (let n = 0, still = 0; n < 900; n++) {
    let ok = true;
    for (const e of [d.A, d.B]) {
      const p = await pos(e), f = await free(e);
      if (!f) { ok = false; await e.keys(n % 2 ? 0 : KEY.A); } else await e.keys(0);
      if (!p || p.group !== 1) ok = false;
    }
    still = ok ? still + 1 : 0;
    if (still > 8) return true;
    await d.step(8);
  }
  return false;
}

async function run(t, genders) {
  const [ga, gb] = genders, name = (g) => (g ? 'girl' : 'boy');
  const tag = `${name(ga)} host, ${name(gb)} guest`;
  const dir = join(LOCAL, 'own-character');
  rmSync(dir, { recursive: true, force: true });
  mkdirSync(dir, { recursive: true });
  const savA = join(dir, 'A.sav'), savB = join(dir, 'B.sav');
  const rival = RIVAL[1 - ga]; // the host's story: the rival is the other one of the host
  let d = await Duo.start({ savA, savB });
  try {
    await d.A.lua('coop.client:set_rule("siblings", "mixed")'); // the host decides; its rule travels at connect
    await d.connect();
    if ((await d.until(async () => (await d.B.lua('local r = coop.client.host_rules; return r and r.siblings or ""')) === 'mixed', { max: 600 })) < 0) {
      throw new Error('"mixed" does not reach B');
    }
    await intro(d, genders);
    const chosen = [await byte(d.A, 8), await byte(d.B, 8)];
    t.check(`${tag}: both keep their choice`, chosen[0] === ga && chosen[1] === gb, `A ${chosen[0]} B ${chosen[1]}`);
    const inHouse = await toTheHouse(d);
    const at = [await pos(d.A), await pos(d.B)];
    t.check(`${tag}: both arrive from the truck in the host's house, Mom's scene over in both`, inHouse && at.every((p) => on(p, HOUSE_1F[ga])),
      `A ${posStr(at[0])} B ${posStr(at[1])}`);
    const sides = [await byte(d.A, SIDE), await byte(d.B, SIDE)], after = [await byte(d.A, 8), await byte(d.B, 8)];
    t.check(`${tag}: one story side, two characters`, sides[0] === ga && sides[1] === ga && after[0] === ga && after[1] === gb,
      `side ${sides}, character ${after}`);
    // on moving day the movers hold the second palette place: the partner is drawn as mine then, and my colours stay mine
    await d.step(120);
    const home = [await drawn(d.A, 'me'), await drawn(d.A, 'partner'), await drawn(d.B, 'me'), await drawn(d.B, 'partner')];
    t.check(`${tag}, at home beside the movers: each keeps their own colours and the partner borrows them`,
      home[0].pal !== home[2].pal && home[1].pal === home[0].pal && home[3].pal === home[2].pal,
      home.map((x) => `${x.place}:${x.pal.slice(0, 12)}`).join(' '));

    // Route 103 (invented setup, as first-rival-battle): one strong Pokemon each, starters settled, the rival shown
    const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[33, 35]] };
    await givePokemon(d.A, { ...strong, species: TORCHIC });
    await givePokemon(d.B, { ...strong, species: MUDKIP });
    for (const e of [d.A, d.B]) {
      await setVar(e, VAR.STARTER, 2); await setFlag(e, FLAG.SETTLED); await setFlag(e, FLAG.POKEMON_GET);
      await clearFlag(e, HIDE_RIVAL_103);
    }
    await teleport(d, d.B, ROUTE_103.group, ROUTE_103.map, 9, 4);
    await teleport(d, d.A, ROUTE_103.group, ROUTE_103.map, 10, 4);
    await colours(t, d, `${tag}, on Route 103 beside the rival`);
    const seen = [await drawn(d.A, 'gfx', rival.gfx), await drawn(d.B, 'gfx', rival.gfx)];
    // the rival is the character the host did not choose: here the guest's own, so the colours are the guest's
    const theirs = (await drawn(d.B, 'me')).pal;
    t.check(`${tag}: the same rival in both games, in that character's colours`, seen.every((r) => r.gfx >= 0 && r.pal === theirs),
      `A ${seen[0].gfx}@${seen[0].place}:${seen[0].pal.slice(0, 12)} B ${seen[1].gfx}@${seen[1].place}:${seen[1].pal.slice(0, 12)}, expected ${theirs.slice(0, 12)}`);
    const from = d.A.logs.length;
    await d.A.press(KEY.UP, 2, 10); await d.step(10);
    for (let i = 0; i < 60 && !d.A.hasLog(/trainer battle/, from); i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    const began = (await d.until(async () => (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle', { max: 1500 })) >= 0;
    t.check(`${tag}: the rival battle is a pair battle, the host's rival`, began && d.A.hasLog(new RegExp(`trainer battle ${rival.trainer}: pair battle`), from),
      d.A.logs.slice(from).filter((l) => /trainer battle/.test(l)).join(' | ') || (await d.diag()));
    const n = await finish(d);
    await d.step(60);
    const won = [await last(d.A), await last(d.B)];
    t.check(`${tag}: it ends in both, the rival defeated`, n >= 0 && won.every((r) => r.startsWith('1 ')) &&
      (await flag(d.A, TFLAG + rival.trainer)) === 1 && (await flag(d.B, TFLAG + rival.trainer)) === 1, `${won.join(' / ')} (${n} presses)`);
    await d.step(600);
    for (let i = 0; i < 40 && !((await free(d.A)) && (await free(d.B))); i++) { await d.A.press(KEY.B, 4, 4); await d.B.press(KEY.B, 4, 4); await d.step(20); }
    for (const e of [d.A, d.B]) await saveFromMenu(d, e);
    await d.step(300);
    t.check(`${tag}: saved`, savedOnDisk(savA) && savedOnDisk(savB));
  } finally { await d.close(); }

  d = await Duo.start({ savA, savB, checkpoints: 'keep' });
  try {
    const back = [await continueAndSettle(d, d.A), await continueAndSettle(d, d.B)];
    await d.step(60);
    const sides = [await byte(d.A, SIDE), await byte(d.B, SIDE)], own = [await byte(d.A, 8), await byte(d.B, 8)];
    const record = [];
    for (const e of [d.A, d.B]) record.push(`${await flag(e, 0x21)}${await flag(e, 0x22)}`);
    t.check(`${tag}: each alone after a reload, the home is the host's still and the character their own`,
      back.every((x) => x >= 0) && sides.every((s) => s === ga) && own[0] === ga && own[1] === gb && record.every((r) => r === `1${ga}`),
      `continued ${back}, side ${sides}, character ${own}, record ${record}`);
  } finally { await d.close(); }
}

export default async function (t) {
  await run(t, [0, 1]);
  await run(t, [1, 0]);
}
