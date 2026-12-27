// SPDX-License-Identifier: GPL-3.0-or-later

// language-switch: one save carried between copies of the same game in two languages. One run is one LEG on one ROM; the next leg
// runs on another ROM with the files this one wrote (the bench is one ROM per process).
//   COOP_LS_OUT=<prefix>   required: writes <prefix>.sav, <prefix>.json (what the game held when it saved) and <prefix>.ss0
//   COOP_LS_IN=<prefix>    the previous leg's files: CONTINUE from <in>.sav and compare the game with <in>.json
//   COOP_LS_FROM=<point>   first leg only: a credits-chain story point (lib/continue-bench.mjs); without it, a new game
//   COOP_LS_SHOTS=<folder> frames of the menus and dialogues
// Legs after the first one also play: a wild and a trainer battle with a level up, a Pokémon Center (door, nurse, talking, PC),
// the bag and the party. Every leg ends with the game's own save and a CONTINUE of it on a fresh emulator.
// A trade between two players of the new language is pair-trade run with `--boot-state <prefix>.ss0`.
// Invented memory setup: the first leg puts a level 5 lead, box Pokémon (one nicknamed), items and Pokédex entries in memory.
import { copyFileSync, readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { Duo, savedOnDisk } from '../lib/duo.mjs';
import { KEY, ROOT } from '../lib/emu.mjs';
import { A, PLAYER_PARTY, PLAYER_PARTY_COUNT, DEX_BYTES, dexBase, bagAll, giveItem, giveOwn, setDex, pos, posStr, inOverworld, goTo, walk,
  walkIntoBattle, setVar, setFlag, clearFlag, flag, npcBeside } from '../lib/game.mjs';
import { REC, FAMILY, K, PLACE, SPECIES, sym } from '../lib/addr.mjs';
import { nightlyStates, continueAndSettle, saveAlone } from '../lib/continue-bench.mjs';
import { teleport } from '../lib/story-case.mjs';
import { free } from './joint-save.mjs';

export const title = 'a save carried between two languages of one game: the same game after CONTINUE, plays on, saves again';
export const unlocked = true;
export const skip = () => (process.env.COOP_LS_OUT ? undefined : 'a two-ROM check run leg by leg: set COOP_LS_OUT (see the file header)');

const EMERALD = FAMILY === 'emerald';
// the center used (Oldale Town's / Viridian City's), and the town with the tile before its door
const [GROUP, FLOOR1] = EMERALD ? [2, 2] : [5, 4];
const TOWN = EMERALD ? [0, 10, 6, 17] : [3, 1, 26, 27];
const BOXES = 14, PER_BOX = 30, BOXMON = 80, NAMES_AT = 4 + BOXES * PER_BOX * BOXMON, STORAGE_BYTES = NAMES_AT + BOXES * 9 + BOXES;
const MB_PC = 0x83;
// START menu action ids (pret: the same order on Emerald and FireRed/LeafGreen)
const MENU = { dex: 0, party: 1, bag: 2 };

// the game's Western charset to text: ASCII ranges plus the accented bytes lua/data/charset.lua lists
const CHARS = new Map([[0, ' '], [0xab, '!'], [0xac, '?'], [0xad, '.'], [0xae, '-'], [0xb4, "'"], [0xb8, ','], [0xf0, ':'], [0xba, '/'],
  [0xfe, ' | '], [0xfa, ' | '], [0xfb, ' | ']]);
for (let i = 0; i < 26; i++) { CHARS.set(0xbb + i, String.fromCharCode(65 + i)); CHARS.set(0xd5 + i, String.fromCharCode(97 + i)); }
for (let i = 0; i < 10; i++) CHARS.set(0xa1 + i, String(i));
for (const m of readFileSync(join(ROOT, 'lua/data/charset.lua'), 'utf8').matchAll(/\["([^"]+)"\] = 0x([0-9A-Fa-f]+)/g)) CHARS.set(parseInt(m[2], 16), m[1]);
const decode = (b) => { let s = ''; for (const c of b) { if (c === 0xff) break; s += CHARS.get(c) ?? '·'; } return s; };

async function read(e, at, n) {
  const parts = [];
  for (let i = 0; i < n; i += 2048) parts.push(await e.rr(at + i, Math.min(2048, n - i)));
  return Buffer.concat(parts);
}
const storage = async (e) => read(e, await e.r32(sym('gPokemonStoragePtr')), STORAGE_BYTES);

const storyLua = `local policy = require("lib.flagpolicy"); local s = coop.client.save; local f, v = {}, {}
  for id = 0, policy.FLAGS_COUNT - 1 do if s:flag(id) == 1 then f[#f + 1] = string.format("%x", id) end end
  for i = 0, policy.VARS_COUNT - 1 do if s:var(i) ~= 0 then v[#v + 1] = string.format("%x=%d", i, s:var(i)) end end
  return table.concat(f, ",") .. ";" .. table.concat(v, ",") .. ";" .. tostring(s:money())`;

// Everything the player would notice, read from memory
async function snapshot(e) {
  const p = await pos(e), sb2 = await e.r32(A.gSaveBlock2Ptr);
  const [flags, vars, money] = (await e.lua(storyLua)).split(';');
  const n = await e.r8(PLAYER_PARTY_COUNT);
  const party = await read(e, PLAYER_PARTY, n * 100);
  const st = await storage(e);
  const dex = await dexBase(e);
  const nick = (b) => decode(b.subarray(8, 18));
  const boxed = [];
  for (let i = 0; i < BOXES * PER_BOX; i++) {
    const m = st.subarray(4 + i * BOXMON, 4 + (i + 1) * BOXMON);
    if (m.some((x) => x)) boxed.push(`${Math.floor(i / PER_BOX)}:${i % PER_BOX} ${nick(m)} lang${m[18]}`);
  }
  return {
    position: `${p.group}:${p.map} (${p.x},${p.y})`,
    name: `${decode(await e.rr(sb2, 8))} gender ${await e.r8(sb2 + 8)} id ${(await e.rr(sb2 + 10, 4)).toString('hex')}`,
    money, flags, vars,
    party: party.toString('hex'),
    partyNames: Array.from({ length: n }, (_, i) => `${nick(party.subarray(i * 100))} L${party[i * 100 + 84]} lang${party[i * 100 + 18]}`).join(', '),
    bag: (await bagAll(e)).map((x) => x.join(':')).join(' '),
    dexOwned: (await e.rr(dex + K.SB2_DEX_OWNED, DEX_BYTES)).toString('hex'),
    dexSeen: (await e.rr(dex + K.SB2_DEX_SEEN, DEX_BYTES)).toString('hex'),
    boxes: st.subarray(0, NAMES_AT).toString('hex'),
    boxed: boxed.join(', '),
    boxNames: Array.from({ length: BOXES }, (_, i) => decode(st.subarray(NAMES_AT + i * 9, NAMES_AT + i * 9 + 9))).join(' | '),
    wallpapers: st.subarray(NAMES_AT + BOXES * 9).toString('hex'),
  };
}
// Emerald rewrites these vars from the clock and its own random draws on every CONTINUE, also in the same language (pret
// include/constants/vars.h: mirage island, days, Birch's state, the lottery, 0x402F/0x4030 weather steps): left out of the check
const CLOCK_VARS = EMERALD ? /^(24|25|2f|30|40|49|4b|4c)=/ : /^$/;
// Emerald's flag 0x8BF comes on at the first CONTINUE of a new game, also in the same language: left out too
const settled = (k, v) => (k === 'vars' ? v.split(',').filter((x) => !CLOCK_VARS.test(x)).join(',')
  : k === 'flags' && EMERALD ? v.split(',').filter((x) => x !== '8bf').join(',') : v);
const short = (s) => (s.length > 300 ? `${s.slice(0, 300)}... (${s.length} chars)` : s);
function compare(t, label, a, b) {
  for (const k of Object.keys(a)) {
    const was = settled(k, a[k]), is = settled(k, b[k]);
    let detail = short(is);
    if (was !== is) {
      if (k === 'flags' || k === 'vars') {
        const x = new Set(was.split(',')), y = new Set(is.split(','));
        detail = `lost [${[...x].filter((v) => !y.has(v))}] new [${[...y].filter((v) => !x.has(v))}]`;
      } else detail = `${short(was)} -> ${short(is)}`;
    }
    t.check(`${label}: ${k} is the same`, was === is, detail);
  }
}

const hex = (s) => [...s].map((c) => [...CHARS].find(([, v]) => v === c)[0]);
async function putMon(e, box, slot) {
  // a BoxPokemon is the first 80 bytes of the party struct in slot 5, built there and then copied
  const src = await e.rr(PLAYER_PARTY + 500, 100), at = (await e.r32(sym('gPokemonStoragePtr'))) + 4 + (box * PER_BOX + slot) * BOXMON;
  for (let i = 0; i < BOXMON; i += 4) await e.w32(at + i, src.readUInt32LE(i));
  for (let i = 0; i < 100; i += 4) await e.w32(PLAYER_PARTY + 500 + i, 0);
}
async function setName(e, at, text) {
  const b = hex(text);
  for (let i = 0; i < 10; i++) await e.w8(at + 8 + i, b[i] ?? 0xff);
}
const LANG = { en: 2, fr: 3, it: 4, de: 5, es: 7 };
// a level 5 lead one point of experience short of level 6 (Medium Slow), strong enough to win either battle in one hit
async function lead(e, level = 5, exp = 178) {
  const n = Math.max(await e.r8(PLAYER_PARTY_COUNT), 1);
  await giveOwn(e, { species: SPECIES.TREECKO, level, exp, hp: 200, stat: 300, moves: [[57, 25], [45, 40]], slot: 0, count: n });
  await setName(e, PLAYER_PARTY, 'TREECKO');
  await e.w8(PLAYER_PARTY + 18, LANG[REC.lang ?? 'en']);
}
async function enrich(e) {
  await lead(e);
  for (const [box, slot, name] of [[0, 0, 'SPROUT'], [0, 1, 'TREECKO'], [3, 29, 'Zz9']]) {
    const count = await e.r8(PLAYER_PARTY_COUNT);
    await giveOwn(e, { species: SPECIES.TREECKO, level: 7, exp: 236, hp: 25, slot: 5, count });
    await setName(e, PLAYER_PARTY + 500, name);
    await e.w8(PLAYER_PARTY + 518, LANG[REC.lang ?? 'en']);
    await putMon(e, box, slot);
  }
  for (const [id, n] of [[13, 7], [4, 12], [17, 3], [139, 5], [289, 1]]) await giveItem(e, id, n);
  await setDex(e, 20); // below Pikachu and Zigzagoon, which pair-trade expects to be new
  // FLAG_SYS_POKEMON_GET and FLAG_SYS_POKEDEX_GET (pret): the START menu lists the party and the Pokédex only with them
  for (const id of EMERALD ? [0x860, 0x861] : [0x828, 0x829]) await setFlag(e, id);
}

export default async function (t) {
  const out = process.env.COOP_LS_OUT, from = process.env.COOP_LS_IN, point = process.env.COOP_LS_FROM;
  const shots = process.env.COOP_LS_SHOTS ?? join(dirname(out), 'shots');
  mkdirSync(dirname(out), { recursive: true });
  const sav = `${out}.sav`;
  let states;
  if (from) copyFileSync(`${from}.sav`, sav);
  else if (point) states = nightlyStates(point);
  else states = { A: (await (await import('../lib/boot.mjs')).ensureStates()).littleroot };
  if (!from && !states) { t.check(`the story point ${point} has savestates`, false); return; }
  let d = await Duo.start({ stateA: states?.A, savA: sav });
  const e = () => d.A;
  const shot = (name) => e().shot(join(shots, `${REC.id}-${name}.png`));
  const press = async (key, hold = 4, after = 14) => { await e().keys(KEY[key]); await d.step(hold); await e().keys(0); await d.step(after); };
  const textNow = async () => decode(await e().rr(sym('gStringVar4'), 160));
  // B (with an A every sixth press, for a yes/no that B would loop on) until the player is free
  const finish = async (key = 'B', max = 400) => {
    for (let i = 0; i < max && !(await free(e())); i++) await press(i % 6 === 5 ? 'A' : key, 4, 8);
    return free(e());
  };
  try {
    if (from) {
      const back = await continueAndSettle(d, d.A);
      t.check('CONTINUE takes the save', back >= 0 && (await inOverworld(d.A)), `frames ${back}`);
      await shot('1-continued');
      compare(t, 'after CONTINUE', JSON.parse(readFileSync(`${from}.json`, 'utf8')), await snapshot(d.A));
      await d.A.lua('coop.client:install()');
      await d.step(60);
      await play();
    } else {
      await d.step(60);
      await d.A.lua('coop.client:install()');
      await enrich(d.A);
      await d.step(60);
    }
    t.check('the player is free before saving', await finish(), posStr(await pos(d.A)));
    const frames = await saveAlone(d, d.A);
    await d.step(240);
    const saved = await snapshot(d.A);
    t.check('the game saves by itself and the .sav holds a game', frames >= 0 && savedOnDisk(sav), `${frames} frames`);
    await shot('8-saved');
    writeFileSync(`${out}.json`, JSON.stringify(saved, null, 1));
    t.note(`saved: ${saved.position}; ${saved.name}; money ${saved.money}; party ${saved.partyNames}; boxes ${saved.boxed}; box names ${saved.boxNames}; bag ${saved.bag}`);
    await d.close();
    const reload = `${out}.reload.sav`;
    copyFileSync(sav, reload);
    d = await Duo.start({ savA: reload });
    const back = await continueAndSettle(d, d.A);
    t.check('the new save loads again', back >= 0 && (await inOverworld(d.A)), `frames ${back}`);
    compare(t, 'after the reload', saved, await snapshot(d.A));
    await d.A.lua('coop.client:install()');
    await d.step(60);
    // the savestate stands below the player's own door, where the scenarios that take --boot-state (pair-trade) start
    await teleport(d, d.A, PLACE.home.group, PLACE.home.map, ...PLACE.door);
    await finish();
    await d.A.save(`${out}.ss0`);
  } finally { await d.close(); }

  async function fight(what) {
    let outcome = 0, said = '';
    // the last battle's outcome stays in memory until the next one starts
    if (await inOverworld(d.A)) await d.A.w8(sym('gBattleOutcome'), 0);
    // over only when the player stays free: between a trainer's words and the battle's fade there is a free moment
    const over = async () => (await free(d.A)) && (await d.step(120), free(d.A));
    for (let i = 0; i < 400 && !(await over()); i++) {
      outcome ||= await d.A.r8(sym('gBattleOutcome'));
      if (i === 6) await shot(`${what}-battle`);
      if (i === 4) said = await textNow();
      await press('A', 4, 30);
    }
    return { outcome, said, ok: await free(d.A), level: await d.A.r8(PLAYER_PARTY + 84) };
  }

  async function startMenu(name, action) {
    if (!(await finish())) return t.check(`${name}: free to open the menu`, false);
    await press('START', 4, 40);
    const n = await d.A.r8(sym('sNumStartMenuActions'));
    const at = [...(await d.A.rr(sym('sCurrentStartMenuActions'), 9))].slice(0, n).indexOf(action);
    for (let i = 0; i < 9 && (await d.A.r8(sym('sStartMenuCursorPos'))) !== at; i++) await press('DOWN', 4, 10);
    await shot(`menu-${name}-start`);
    await press('A', 4, 150);
    const opened = at >= 0 && !(await inOverworld(d.A));
    await shot(`menu-${name}`);
    for (let i = 0; i < 8 && !(await inOverworld(d.A)); i++) await press('B', 4, 90);
    for (let i = 0; i < 3 && !(await free(d.A)); i++) await press('B', 4, 40);
    t.check(`${name}: opens from the START menu and closes`, opened && (await free(d.A)));
  }

  async function play() {
    await lead(d.A);
    // ---- wild battle
    const g = PLACE.grass;
    if (g.done) await setVar(d.A, ...g.done);
    await setVar(d.A, K.VAR_REPEL_STEP_COUNT - 0x4000, 0); // a repel left running would keep wild Pokémon away
    await teleport(d, d.A, g.group, g.map, g.x, g.y);
    await shot('grass-arrived');
    // a save from late in the story gets phone calls (Match Call) that stop the walk: answer them and walk on
    let met = false;
    for (let i = 0; i < 8 && !met; i++) { await finish('A'); met = await walkIntoBattle(d.A, { maxLegs: 12 }); }
    const wild = met ? await fight('wild') : null;
    if (!wild) await shot('wild-none');
    t.check('a wild battle is fought to its end and won', !!wild && wild.ok && wild.outcome === 1, wild ? `outcome ${wild.outcome}; "${wild.said}"` : `no battle at ${posStr(await pos(d.A))}`);
    t.check('the lead gains a level', !!wild && wild.level === 6, `level ${wild?.level}`);
    // ---- trainer battle
    await lead(d.A, 40, 56660); // a level up after the first of two Pokémon would give the lead its real, weak stats back
    const tr = PLACE.trainer;
    await clearFlag(d.A, tr.flag);
    await finish();
    await teleport(d, d.A, tr.group, tr.map, tr.x, tr.y);
    for (const [dir, n] of tr.sight) for (let i = 0; i < n && (await free(d.A)); i++) await walk(d.A, dir, 1);
    await d.step(200);
    await shot('trainer-intro');
    const intro = await textNow();
    const fought = await fight('trainer');
    await finish();
    t.check('a trainer battle is fought to its end: the trainer is beaten', fought.ok && (await flag(d.A, tr.flag)) === 1,
      `outcome ${fought.outcome}; level ${fought.level}; "${intro}"`);
    // ---- Pokémon Center: door, nurse, talking, PC, door
    await finish();
    await teleport(d, d.A, ...TOWN);
    // TOWN is the tile below the Center's door: walk up into it
    for (let i = 0; i < 6 && (await pos(d.A)).group !== GROUP; i++) { await finish(); await press('UP', 20, 60); }
    await d.step(120);
    const inside = await pos(d.A);
    t.check('walks into the Pokémon Center through its door', inside.group === GROUP && inside.map === FLOOR1, posStr(inside));
    await finish();
    await d.A.w16(PLAYER_PARTY + 86, 5);
    await goTo(d.A, 7, 4);
    await press('UP'); await press('A', 4, 90);
    await shot('nurse');
    const nurse = await textNow();
    await finish('A');
    const [hp, max] = [await d.A.r16(PLAYER_PARTY + 86), await d.A.r16(PLAYER_PARTY + 88)];
    t.check('the nurse heals', hp === max && max > 5, `hp ${hp}/${max}; "${nurse}"`);
    // somebody who is not the nurse: stand beside each object of the room in turn until one talks
    let talked = '';
    const objs = await d.A.rr(A.gObjectEvents, 16 * 0x24);
    for (let i = 0; i < 16 && !talked; i++) {
      const o = objs.subarray(i * 0x24, (i + 1) * 0x24);
      const x = o.readInt16LE(0x10) - 7, y = o.readInt16LE(0x12) - 7;
      if (!(o[0] & 1) || o[8] === 0xff || o[8] === 0xf1 || (x === 7 && y === 2)) continue;
      for (const [dx, dy] of [[0, 1], [1, 0], [-1, 0], [0, -1]]) {
        await finish();
        try { await goTo(d.A, x + dx, y + dy, { maxSteps: 30 }); } catch { continue; }
        const n = await npcBeside(d.A);
        if (!n) continue;
        await press(n.dir); await press('A', 4, 90);
        if (await free(d.A)) continue;
        await shot('talk');
        talked = await textNow();
        break;
      }
    }
    await finish();
    t.check('talks to somebody in the room', !!talked, `"${talked}"`);
    const pc = (await d.A.lua(`local F = require("lib.follow") local c = coop.client
      local h = F.header(c.env.mem, ${GROUP}, ${FLOOR1}) local w, ht = F.map_size(c.env.mem, h)
      for y = 0, ht - 1 do for x = 0, w - 1 do if F.behavior(c.env.mem, h, x, y) == ${MB_PC} then return x .. "," .. y end end end return ""`)).split(',').map(Number);
    await goTo(d.A, pc[0], pc[1] + 1);
    await press('UP'); await press('A', 4, 60);
    const booted = await textNow();
    for (let i = 0; i < 6; i++) await press('A', 4, 200); // the first PC of the list, up to the storage menu
    await shot('pc-menu');
    const menu = await textNow();
    await press('DOWN'); await press('DOWN'); await press('A', 4, 300); // MOVE POKéMON: the box screen
    const boxScreen = !(await inOverworld(d.A));
    await shot('pc-boxes');
    for (let i = 0; i < 12 && !(await inOverworld(d.A)); i++) await press(i % 3 === 1 ? 'A' : 'B', 4, 90);
    t.check('the PC opens its boxes and closes', boxScreen && (await finish()), `"${booted}" / "${menu}"`);
    await goTo(d.A, 7, 7);
    for (let i = 0; i < 6 && (await pos(d.A)).group === GROUP; i++) await press('DOWN', 20, 60);
    await d.step(120);
    t.check('leaves through the door', (await pos(d.A)).group !== GROUP && (await finish()), posStr(await pos(d.A)));
    await startMenu('bag', MENU.bag);
    await startMenu('party', MENU.party);
    await startMenu('pokedex', MENU.dex);
  }
}
