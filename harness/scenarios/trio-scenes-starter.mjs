// SPDX-License-Identifier: GPL-3.0-or-later

// trio-scenes-starter: scenes and the starter for three. Three emulator hosts in one trio room (seats 0,
// 1, 2). The third player (seat 2, C) gets a card of the game's own multichoice with the region's fourth starters (FireRed: Pikachu,
// Eevee, Mankey; Radical Red: Eevee, Pikachu, Mankey; Emerald: Ralts, Plusle, Zigzagoon), the first time it is free with no starter; A and B never get one.
// Emerald:
//   (1) the story-follow reference with three: the three new games in the moving truck, A walks out, B and C follow to Littleroot Town,
//       StepOffTruck starts in the three once the three loaded, and Mom's first scene (EnterHouseMovingIn) too; Mom and the player
//       move the same in the three games.
//   (2) the starter scene with three: the three by Birch's bag (invented setup, as starters-in-parallel), A talks to it and the choice opens in the
//       three games; host first: A takes Torchic, B Mudkip, C (who took Zigzagoon on its card) the ball left over, Treecko, whose
//       entry gives Zigzagoon in C's game only; C's A on Torchic is refused. Each plays its own first battle; A has Torchic, B
//       Mudkip, C Zigzagoon; the rival keeps the ball nobody took (Treecko: VAR_STARTER_MON 2 in the three games, as in starters-in-parallel's
//       duo), and C's starter entries hold their own species again.
// FireRed:
//   (3) Oak's lab with three (invented setup, as frlg-starters-pick): the "choose one" scene plays in the three games; host first: A takes
//       Charmander, B Bulbasaur, C (the second row of its card) Squirtle's ball, which gives that species in C's game; each VAR_STARTER_MON its own ball;
//       the rival's line is the ball nobody took (VAR_COOP_RIVAL 3, Squirtle) in the three games, only where the ROM has that variable (rr41: each rival counters its own ball).
//   (4) the rival's first battle in the lab: the three walk to the exit row, each plays its own battle, and the rival's lead is
//       Squirtle, the ball nobody took, in the three games.
// Self-contained as trio-peers-core: it builds its third host from Duo and Emu.
import { Emu, KEY, LUA_MAIN } from '../lib/emu.mjs';
import { Duo, NET_SLACK, checkpointsOn } from '../lib/duo.mjs';
import { A as SYM, pos, posStr, inOverworld, warpVia, flag, setVar, varGet, partyMon } from '../lib/game.mjs';
import { PLACE, K, SPECIES, sym } from '../lib/addr.mjs';
import { state } from '../lib/boot.mjs';

export const title = 'Scenes and the starter for three: Mom\'s scene in three games, host-first picks, the third player\'s fourth starter, the rival on the ball nobody took';

export function skip() {
  if (!PLACE.lab && (PLACE.starterScreen || PLACE.startersWhy || PLACE.opening)) return 'the trio starter scenes are checked on the vanilla Emerald and FireRed shapes (Birch\'s bag and the truck, or Oak\'s lab)';
  // data-driven: the Emerald truck scene needs the script the ROM's pinned data names (a hack whose opening is not the truck has none)
  if (!PLACE.lab) { try { sym('LittlerootTown_EventScript_StepOffTruckMale'); } catch (e) { return 'this ROM has no truck scene (LittlerootTown_EventScript_StepOffTruckMale is not in its data): Mom\'s scene and the bag are not checked'; } }
  return undefined;
}

const lua = (e, x) => e.lua(`return tostring(${x})`);
const synced = async (es) => { for (const e of es) if ((await lua(e, 'coop.client:_synced()')) !== 'true') return false; return true; };
const free = async (e) => (await inOverworld(e)) && (await e.r8(SYM.sGlobalScriptContextStatus)) === 2 && (await e.r8(SYM.sLockFieldControls)) === 0;
const count = (e) => e.r8(SYM.gPlayerPartyCount);
const tail = (e, from = 0) => e.logs.slice(from).filter((l) => !l.startsWith('@@')).slice(-8).join(' / ');
// the fourth's card list in this game ("nil" off seat 2 or on a family with none) and the stub's trade UI step
export const fourthIds = (e) => e.lua('local ids = coop.client:_fourth_list(); return ids and table.concat(ids, ",") or "nil"');
const cardUi = (e) => e.lua(`local s = coop.client.trade.s
  if not (s and s.kind == "card") then return "-" end
  local y = s.y
  return tostring(y and y.sent and y.ui or 0)`);
const MENU = 4;
// a game's claims as it knows them, for a failure's detail
export const claims = (e) => e.lua(`local c = coop.client
  local b = c:_trio_balls()
  local sc = {}
  for s = 0, 2 do local x = c.peers and c.peers[s] and c.peers[s].sc; sc[#sc + 1] = x and (tostring(x.p) .. "/" .. tostring(x.k)) or "-" end
  local K = require("data.symbols").const
  local f = c.fourth or {}
  return string.format("seat %s: balls %s,%s,%s lockstep %s left %s sc %s; ingame %s sb1 %s inst %s get %s party %s fourth pick %s ball %s sp %s",
    tostring(c.seat), tostring(b[0]), tostring(b[1]), tostring(b[2]),
    tostring(c:_lockstep()), tostring(c:_trio_leftover()), table.concat(sc, " "), tostring(c.ingame), tostring(c.save:sb1() ~= nil),
    tostring(require("lib.loader").installed(c.env)), tostring(c.save:flag(K.FLAG_SYS_POKEMON_GET)), tostring(emu:read8(${SYM.gPlayerPartyCount})),
    tostring(f.pick), tostring(f.ball), tostring(f.species))`);

// The three emulators on one relay, in one trio room (A seat 0, B seat 1, C seat 2)
export async function start(st) {
  const d = await Duo.start({ stateA: st, stateB: st });
  d.C = await Emu.start({ name: 'C', scripts: [LUA_MAIN] });
  d.ports.set(d.C, await d.net.portFor(d.C));
  await d.C.load(st);
  await checkpointsOn(d.C);
  await d.C.lua('coop.client:set_rule("dialogue", "either")');
  await d.C.lua('require("lib.partner").APART = false; return "ok"');
  await d.step(30);
  await d.A.lua(`coop.host("127.0.0.1", ${d.ports.get(d.A)}, 3)`);
  if ((await d.until(async () => (await lua(d.A, 'coop.client.room')) !== 'nil', { max: 300 })) < 0) throw new Error('A gets no trio room code');
  const code = await lua(d.A, 'coop.client.room');
  await d.B.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(d.B)})`);
  await d.step(60);
  await d.C.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(d.C)})`);
  if ((await d.until(() => synced(d.all), { max: 1200 })) < 0) throw new Error('the three are not together in the trio room');
  return d;
}

// The third player's card: it shows in C alone (never in A or B); C moves `downs` rows and takes it with A. Returns the row picked.
export async function card(t, d, downs, label) {
  const { A, B, C } = d;
  const from = C.logs.length;
  const up = await d.until(async () => (await cardUi(C)) === String(MENU), { max: 1800 });
  const others = [await cardUi(A), await cardUi(B), await lua(A, 'coop.client.fourth'), await lua(B, 'coop.client.fourth')];
  t.check(`${label}: the fourth's card (the game's multichoice) shows in C's game alone, the first time C is free with no starter`,
    up >= 0 && others.join() === '-,-,nil,nil', `${up} frames; C ${posStr(await pos(C))} card ${await cardUi(C)}; A/B ${others}; C: ${tail(C)}`);
  await d.step(30); // the multichoice takes keys once it is drawn (pair-trade's drive waits 20 frames too)
  const cursor = await C.r8(sym('sMenu#3') + 2);
  t.check(`${label}: the card opens with its first row (species ${(await fourthIds(C)).split(',')[0]}) highlighted, so a plain confirm gives it`, cursor === 0, `cursor ${cursor}`);
  for (let i = 0; i < downs; i++) { await C.press(KEY.DOWN, 4, 10); await d.step(20); }
  await C.press(KEY.A, 4, 10);
  const over = await d.until(async () => (await lua(C, 'coop.client.fourth.pick')) !== 'nil' && (await cardUi(C)) === '-', { max: 300 });
  const ids = (await fourthIds(C)).split(',').map(Number);
  const pick = Number(await lua(C, 'coop.client.fourth.pick'));
  t.check(`${label}: C takes row ${downs + 1} of the card (species ${ids[downs]}) and is free again`, over >= 0 && pick === downs + 1
    && C.hasLog(new RegExp(`fourth starter: species ${ids[downs]} picked on the card`), from), `${over} frames; pick ${pick}; list ${ids}; C: ${tail(C, from)}`);
  await d.until(() => free(C), { max: 300 });
  return ids[downs];
}

// ---- Emerald ------------------------------------------------------------------------------------------------------------------

// Waits until the held scene `want` started in all three games, each after its own load; the starts measured on A's clock
async function allStart(t, d, label, want, max = 900) {
  const { held } = await import('./story-follow.mjs');
  const hex = (p) => `0x${p.toString(16).toUpperCase()}`;
  const ok = await d.until(async () => { for (const e of d.all) if ((await held(e))?.p !== want) return false; return true; }, { max });
  const frame = async (e) => Number(await e.lua('return coop.client.frame'));
  const hs = [], gaps = [];
  for (const e of d.all) {
    const h = await held(e);
    hs.push(h);
    if (h) gaps.push(h.start + (await frame(d.A)) - (await frame(e)) - hs[0].start);
  }
  const each = hs.every((h) => h && h.p === want && h.start >= h.loaded);
  t.check(`${label}: the scene starts in the three games, each only after it loaded`, ok >= 0 && each && gaps.every((g) => Math.abs(g) <= 30 + NET_SLACK),
    `scene ${hex(want)}; ${hs.map((h, i) => `${'ABC'[i]} ${JSON.stringify(h)}`).join(', ')}; starts after A's: ${gaps.join(', ')}${ok >= 0 ? '' : '; ' + await d.diag()}`);
  return ok >= 0 && each;
}

async function momScene(t) {
  const storyFollow = await import('./story-follow.mjs');
  const STEP_OFF = sym('LittlerootTown_EventScript_StepOffTruckMale');
  const MOM = sym('LittlerootTown_BrendansHouse_1F_EventScript_EnterHouseMovingIn');
  const TRACE = 900;
  const d = await start(state('intro'));
  try {
    const { A, B, C } = d;
    for (const e of d.all) await e.lua(storyFollow.traceLua);
    const tap = async (e, key, after) => { await e.keys(KEY[key]); await d.step(6); await e.keys(0); await d.step(after); };
    // the truck ride (B closes its boxes in each game); C's card shows the first time it is free in the truck
    let answered = false;
    for (let i = 0; i < 12; i++) {
      await d.step(60);
      if (!answered && (await cardUi(C)) === String(MENU)) { await card(t, d, 0, '(1)'); answered = true; continue; }
      await tap(A, 'B', 40); await tap(B, 'B', 0); if ((await cardUi(C)) === '-') await tap(C, 'B', 0);
    }
    if (!answered) await card(t, d, 0, '(1)');
    const from = [B.logs.length, C.logs.length];
    for (const [dir, n] of [['RIGHT', 2], ['UP', 1], ['RIGHT', 1], ['RIGHT', 1]]) await d.walk(A, dir, n);
    const out = await d.until(async () => { for (const e of d.all) if ((await pos(e))?.group !== 0) return false; return true; }, { max: 400 });
    const ps = await Promise.all(d.all.map(pos));
    t.check('(1) A walks out of the truck: B\'s and C\'s games follow to Littleroot Town', out >= 0
      && ps.every((p) => p.map === 9 && p.x === ps[0].x && p.y === ps[0].y)
      && B.hasLog(/story follow: following the partner to 0:9/, from[0]) && C.hasLog(/story follow: following the partner to 0:9/, from[1]),
      ps.map((p, i) => `${'ABC'[i]} ${posStr(p)}`).join(', '));
    if (!(await allStart(t, d, '(1) StepOffTruck', STEP_OFF))) return;
    let house = false;
    for (let i = 0; i < 40 && !house; i++) {
      await tap(A, 'A', 40);
      house = true;
      for (const e of d.all) if ((await storyFollow.held(e))?.p !== MOM) house = false;
    }
    if (!(await allStart(t, d, '(1) Mom\'s first scene in the house (after the step-off scene\'s own warp)', MOM))) return;
    for (let f = 0; f < TRACE + 60; f += 44) await tap(A, 'A', 40);
    const ma = await storyFollow.rows(A, MOM);
    for (const [e, n] of [[B, 'B'], [C, 'C']]) {
      const me = await storyFollow.rows(e, MOM);
      const c = storyFollow.compare(ma, me), per = storyFollow.perObject(ma, me);
      t.check(`(1) Mom's scene: Mom (#1) and the player (#255) move the same in A's and ${n}'s games, frame by frame from each start`,
        per[1]?.order && per[255]?.order && c.n >= TRACE - 10, `Mom ${storyFollow.cmpStr(per[1] || {})}; per object ${storyFollow.objStr(per)}`);
    }
  } finally { await d.close(); }
}

// starters-in-parallel's playThrough for the three games at once (the per-player step barrier holds the first ones back until the last is done):
// A on every box, B on each game's first yes/no (the nickname), until the three are free with a starter
export async function playBag(d, max) {
  const YESNO_WAIT = sym('Std_MsgboxYesNo') + 9;
  const games = d.all.map((x) => ({ x, asked: 0, prev: 0 }));
  const done = async (x) => (await free(x)) && (await count(x)) > 0;
  for (let i = 0; i < max; i++) {
    const fin = [];
    for (const g of games) fin.push(await done(g.x));
    if (fin.every(Boolean)) return i;
    for (const [k, g] of games.entries()) {
      const ptr = await g.x.r32(SYM.sGlobalScriptContext + 8);
      if (ptr === YESNO_WAIT && g.prev !== YESNO_WAIT) g.asked++;
      g.prev = ptr;
      await g.x.keys(fin[k] ? 0 : ptr === YESNO_WAIT && g.asked === 1 ? KEY.B : KEY.A);
    }
    await d.step(4);
    for (const g of games) await g.x.keys(0);
    await d.step(10);
  }
  return -1;
}

// the ball under the cursor of the starter choice (-1: the balls are not being chosen in this game)
export async function choosing(e) {
  const TASK = SYM.Task_HandleStarterChooseInput | 1;
  const b = await e.rr(SYM.gTasks, 16 * 0x28);
  for (let i = 0; i < 16; i++) if (b.readUInt32LE(i * 0x28) === TASK && b[i * 0x28 + 4]) return b.readInt16LE(i * 0x28 + 8);
  return -1;
}

async function bagScene(t, states) {
  const startersInParallel = await import('./starters-in-parallel.mjs');
  const { FLAG, VAR, clearFlag } = startersInParallel;
  const { TREECKO, TORCHIC, MUDKIP } = SPECIES;
  const sites = (e) => e.lua('local m = coop.client.env.mem; local o = {}; for _, a in ipairs(require("lib.randomizer").starter_addrs()) do o[#o + 1] = m.read8(a) | m.read8(a + 1) << 8 end; return table.concat(o, ",")');
  t.note('invented setup (2): the three new games at Birch\'s bag on Route 101 (the rescue scene), A south of it, B east, C west');
  const d = await start(states.littleroot);
  try {
    const { A, B, C } = d;
    const fourth = await card(t, d, 2, '(2)'); // the third row: Zigzagoon (Tackle wins the first battle; Ralts and Plusle have no damaging move at level 5)
    const own = await sites(A);
    for (const e of d.all) {
      for (const f of [FLAG.BAG, FLAG.BIRCH_BATTLE, FLAG.ZIGZAGOON]) await clearFlag(e, f);
      await setVar(e, VAR.ROUTE101, 2);
    }
    await warpVia(B, 0, 16, 8, 14, { adv: (n) => d.step(n) });
    await warpVia(C, 0, 16, 6, 14, { adv: (n) => d.step(n) });
    await warpVia(A, 0, 16, 7, 15, { adv: (n) => d.step(n) });
    await d.step(60);
    await A.press(KEY.UP, 2, 10); await d.step(10);
    await A.press(KEY.A, 4, 4);
    const open = await d.until(async () => { for (const e of d.all) if ((await choosing(e)) < 0) return false; return true; }, { max: 900 });
    t.check('(2) A talks to the bag: the starter choice opens in the three games at once (a shared scene of three)', open >= 0,
      `${open} frames; ${(await Promise.all(d.all.map(async (e) => `${e.name} ${await choosing(e)} ${posStr(await pos(e))}`))).join(', ')}`);
    await d.step(30);
    const from = d.all.map((e) => e.logs.length);
    await A.press(KEY.A, 4, 4); await d.step(60); await A.press(KEY.A, 4, 4); await d.step(60); // Torchic (the cursor's default), YES
    t.check('(2) A (the host) takes Torchic', (await choosing(A)) < 0, `choosing ${await choosing(A)}`);
    await B.press(KEY.RIGHT, 4, 20); await d.step(10);
    await B.press(KEY.A, 4, 4); await d.step(60); await B.press(KEY.A, 4, 4); await d.step(60); // Mudkip, YES
    t.check('(2) B takes Mudkip once the host has its ball', (await choosing(B)) < 0, `choosing ${await choosing(B)}; B: ${tail(B, from[1])}`);
    const held = await d.until(async () => C.hasLog(/fourth starter: ball 0 gives species \d+ here$/, from[2]), { max: 300 });
    t.check(`(2) once A and B hold their balls, C's game alone gives species ${fourth} on the ball left over (Treecko's entry)`,
      held >= 0 && C.hasLog(new RegExp(`fourth starter: ball 0 gives species ${fourth} here$`), from[2])
      && !A.hasLog(/fourth starter/, from[0]) && !B.hasLog(/fourth starter/, from[1]),
      `C sites ${await sites(C)}, A sites ${await sites(A)}; ${(await Promise.all(d.all.map(claims))).join(' | ')}; C: ${tail(C, from[2])}`);
    const s0 = await choosing(C);
    await C.press(KEY.A, 4, 4); await d.step(40);
    t.check('(2) C\'s A on Torchic (A\'s ball) is refused: the cursor stays', s0 === 1 && (await choosing(C)) === 1, `selection ${s0} -> ${await choosing(C)}`);
    await C.press(KEY.LEFT, 4, 20); await d.step(10);
    await C.press(KEY.A, 4, 4); await d.step(60); await C.press(KEY.A, 4, 4); await d.step(30); // Treecko's ball, YES
    t.check('(2) C takes the ball left over (Treecko\'s)', (await choosing(C)) < 0, `choosing ${await choosing(C)}; C: ${tail(C, from[2])}`);
    // each plays its own first battle and the rest of the scene (the three games pressed together, each with its own keys)
    const used = await playBag(d, 2400);
    t.check('(2) each plays its own first battle and the scene to its end; the three are free with a starter', used >= 0,
      `${used} presses; ${(await Promise.all(d.all.map(async (e) => `${e.name} ${posStr(await pos(e))} party ${await count(e)}`))).join(', ')}`);
    const mons = await Promise.all(d.all.map(async (e) => (await partyMon(e, 0)).species));
    t.check(`(2) A has Torchic, B Mudkip and C the fourth (species ${fourth}) in their party`, mons.join() === [TORCHIC, MUDKIP, fourth].join(),
      `A ${mons[0]}, B ${mons[1]}, C ${mons[2]}`);
    const settled = await d.until(async () => { for (const e of d.all) if ((await flag(e, FLAG.SETTLED)) !== 1) return false; return true; }, { max: 1200 });
    const vs = await Promise.all(d.all.map((e) => varGet(e, VAR.STARTER)));
    t.check('(2) the rival keeps the ball nobody took (Treecko): VAR_STARTER_MON 2 in the three games', settled >= 0 && vs.every((v) => v === 2),
      `settled ${settled}; VAR_STARTER_MON ${vs}`);
    const back = await sites(C);
    t.check('(2) with its starter given, C\'s starter entries hold their own species again (as A\'s game)', back === own && back.split(',')[0] === String(TREECKO),
      `C ${back}, A ${own}`);
  } finally { await d.close(); }
}

// ---- FireRed ------------------------------------------------------------------------------------------------------------------

async function lab(t, states) {
  const frlgStartersPick = await import('./frlg-starters-pick.mjs');
  const { LAB, clearFlag, toBall, openBall, stepTo, yesno, confirming } = frlgStartersPick;
  const labVar = (e) => varGet(e, LAB.scene);
  const ENEMY = sym('gEnemyParty');
  const BATTLE_MAIN = sym('BattleMainCB2') | 1;
  const enemySpecies = async (e) => {
    if (K.MON_PLAIN) return (await partyMon(e, 0, ENEMY)).species;
    const ORDER = ['GAEM', 'GAME', 'GEAM', 'GEMA', 'GMAE', 'GMEA', 'AGEM', 'AGME', 'AEGM', 'AEMG', 'AMGE', 'AMEG',
      'EGAM', 'EGMA', 'EAGM', 'EAMG', 'EMGA', 'EMAG', 'MGAE', 'MGEA', 'MAGE', 'MAEG', 'MEGA', 'MEAG'];
    const b = await e.rr(ENEMY, 100);
    const pid = b.readUInt32LE(0), ot = b.readUInt32LE(4);
    if (!pid && !ot) return 0;
    return (b.readUInt32LE(32 + ORDER[pid % 24].indexOf('G') * 12) ^ pid ^ ot) & 0xffff;
  };
  // every game pressed with its own key until done(e) holds in the three and the three are free; `seen` runs every press
  const playAll = async (done, bound, seen = null) => {
    for (let used = 0; used < bound; used += 18) {
      const ok = [];
      for (const e of d.all) ok.push((await free(e)) && (await done(e)));
      if (ok.every(Boolean)) return used;
      const keys = [];
      for (const [k, e] of d.all.entries()) {
        if (seen) await seen(e, k);
        keys.push(ok[k] ? 0 : (await yesno(e)) && (await confirming(e)) === 'nil' ? KEY.B : KEY.A);
      }
      for (const [k, e] of d.all.entries()) await e.keys(keys[k]);
      await d.step(4);
      for (const e of d.all) await e.keys(0);
      await d.step(14);
    }
    return -1;
  };
  t.note('invented setup (3): as frlg-starters-pick, the three new games with the lab\'s var 1 and Oak shown, warped to the lab\'s door');
  const d = await start(states.littleroot);
  try {
    const { A, B, C } = d;
    const fourth = await card(t, d, 1, '(3)'); // the second row: Eevee on FireRed, Pikachu on Radical Red (its list starts with Eevee)
    for (const e of d.all) { await setVar(e, LAB.scene, 1); await clearFlag(e, LAB.oak); }
    for (const e of [B, C, A]) await warpVia(e, LAB.group, LAB.map, LAB.entry[0], LAB.entry[1], { adv: (n) => d.step(n) });
    let used = -1;
    for (let i = 0; i < 200; i++) {
      let ok = true;
      for (const e of d.all) if (!((await free(e)) && (await labVar(e)) === 2)) ok = false;
      if (ok) { used = i; break; }
      for (const e of d.all) await e.keys(KEY.A);
      await d.step(4);
      for (const e of d.all) await e.keys(0);
      await d.step(14);
    }
    t.check('(3) the lab\'s "choose one" scene plays in the three games; the three are free by the balls (var 2)', used >= 0,
      `${used} presses; ${(await Promise.all(d.all.map(async (e) => `${e.name} ${posStr(await pos(e))} var ${await labVar(e)}`))).join(', ')}`);
    const from = d.all.map((e) => e.logs.length);
    const seesP = (e, s) => lua(e, `coop.client.peers[${s}].sc and coop.client.peers[${s}].sc.p`);
    // host first: A takes Charmander (ball 2), B Bulbasaur (ball 0), C the ball left over (Squirtle's, ball 1)
    await toBall(d, A, 2); await toBall(d, B, 0, 'above');
    await openBall(d, A, 2);
    await A.press(KEY.A, 4, 10);
    for (let i = 0; i < 80 && (await seesP(B, 0)) === 'nil'; i++) { await A.keys((await yesno(A)) ? KEY.B : KEY.A); await d.step(4); await A.keys(0); await d.step(20); }
    await openBall(d, B, 0);
    await B.press(KEY.A, 4, 10);
    for (let i = 0; i < 80 && (await seesP(C, 1)) === 'nil'; i++) { await B.keys((await yesno(B)) ? KEY.B : KEY.A); await d.step(4); await B.keys(0); await d.step(20); }
    const held = await d.until(async () => C.hasLog(/fourth starter: ball 1 gives species \d+ here$/, from[2]), { max: 300 });
    t.check(`(3) once A and B have their starters, C's game alone gives species ${fourth} on the ball left over (Squirtle's)`,
      held >= 0 && C.hasLog(new RegExp(`fourth starter: ball 1 gives species ${fourth} here$`), from[2])
      && !A.hasLog(/fourth starter/, from[0]) && !B.hasLog(/fourth starter/, from[1]), `C: ${tail(C, from[2])}`);
    await toBall(d, C, 1);
    await openBall(d, C, 1);
    await C.press(KEY.A, 4, 10);
    used = await playAll(async (e) => (await labVar(e)) === LAB.picked, 3600);
    t.check(`(3) the three get control back with the choice closed (var ${LAB.picked})`, used >= 0,
      `${used} frames; ${(await Promise.all(d.all.map(async (e) => `${e.name} ${posStr(await pos(e))} var ${await labVar(e)} party ${await count(e)}`))).join(', ')}; C: ${tail(C, from[2])}`);
    const mons = await Promise.all(d.all.map(async (e) => (await partyMon(e, 0)).species));
    const vs = await Promise.all(d.all.map((e) => varGet(e, LAB.starterVar)));
    t.check(`(3) A has Charmander, B Bulbasaur and C the fourth (species ${fourth}); each VAR_STARTER_MON its own ball (2, 0, 1)`,
      mons.join() === [LAB.species[2], LAB.species[0], fourth].join() && vs.join() === '2,0,1', `species ${mons}; VAR_STARTER_MON ${vs}`);
    // data-driven: a ROM with VAR_COOP_RIVAL (FireRed) has its rival take the ball nobody took; one without it (Radical Red: its rival is
    // scripted by its own starter var) has each game's rival counter that game's own ball (frlg-story-after-starters's counters)
    const third = K.VAR_COOP_RIVAL !== undefined;
    if (third) {
      const lines = await Promise.all(d.all.map((e) => varGet(e, K.VAR_COOP_RIVAL - 0x4000)));
      t.check('(3) the rival\'s line is the ball nobody took (Squirtle): VAR_COOP_RIVAL 3 in the three games', lines.every((l) => l === 3), `lines ${lines}`);
    }
    // (4) the rival's first battle
    await stepTo(A, LAB.rival[0], LAB.rival[1] - 1);
    await stepTo(B, LAB.rival[0] + 1, LAB.rival[1] - 1);
    await stepTo(C, LAB.rival[0] - 1, LAB.rival[1] - 1);
    for (const e of d.all) await e.keys(KEY.DOWN);
    await d.step(20);
    for (const e of d.all) await e.keys(0);
    const rival = [0, 0, 0];
    const from4 = d.all.map((e) => e.logs.length);
    used = await playAll(async (e) => (await labVar(e)) === LAB.beaten, 14000,
      async (e, k) => { if (!rival[k] && (await e.r32(SYM.gMain + 4)) === BATTLE_MAIN) rival[k] = await enemySpecies(e); });
    t.check('(4) the rival stops the three at the exit row; each plays its own battle and the three get control back (var 4)', used >= 0,
      `${used} frames; ${(await Promise.all(d.all.map(async (e, i) => `${e.name} ${posStr(await pos(e))} var ${await labVar(e)}: ${tail(e, from4[i])}`))).join('; ')}`);
    // the counter of the last ball, as in frlg-story-after-starters: Radical Red's balls hold Johto species while its rival keeps the Kanto line
    if (third) t.check('(4) the rival\'s lead is Squirtle, the line of the ball nobody took, in the three games (C\'s too, where that ball gave the fourth)',
      rival.every((s) => s === LAB.counter[2]), `rival A ${rival[0]}, B ${rival[1]}, C ${rival[2]}`);
    else {
      const want = [2, 0, 1].map((b) => LAB.counter[b]);
      t.check('(4) no rival line in this ROM: each game\'s rival leads with the counter of that game\'s own ball',
        rival.join() === want.join(), `rival A ${rival[0]}, B ${rival[1]}, C ${rival[2]}; wanted ${want}`);
    }
  } finally { await d.close(); }
}

export default async function (t, states) {
  if (PLACE.lab) return lab(t, states);
  await momScene(t);
  await bagScene(t, states);
}
