// SPDX-License-Identifier: GPL-3.0-or-later

// leader-tm-every-gym (public issue 15): every gym leader's TM reaches a partner who walks out of the gym, or whose
// connection drops, while the leader is still talking. The badge and the TM are in each bag once.
// Cases: COOP_GYMS=all or a list of leader names (default: the first two); COOP_CASE=walks|drops (default both).
// COOP_CASE=fullA|fullB|alone|missed (first leader only): a TM pocket with no free slot on the talker's or the partner's side
// (only forged memory gets there: the pocket has more slots than the game has TMs and HMs), a partner who beat the leader alone
// before joining, and one who beat them alone but never got the TM. COOP_CASE=late: as alone, with the rule leader_tm_late on
// (not in Radical Red, whose leaders set other flags). Two more, as drops with that rule on, where the partner's client starts anew while
// the line is down (the bag and the flags stay, the client's memory does not):
// COOP_CASE=restarts: the partner saved alone before closing. That save counts as the player's own choice of game, so the rejoin loads
// no joint save: each has the TM once with no second talk.
// COOP_CASE=returns: closed with nothing saved. The rejoin takes both back to the autosave made before the talk (no TM, the badge
// there); spoken to again, the leader gives it to each once.
// "Walks out": the partner starts next to the leader and walks off towards the way out until the game no longer counts the two
// as together (more than six tiles, or another map). Only a partner together with us as the leader began to talk is owed the TM.
// Emerald's leaders hand the TM over before their speech, so there the partner has it before they can get away (and some rooms,
// such as Norman's, are too small to get away in).
// Invented memory setup (it does not exist in the game): both warped into each gym with every trainer beaten and that
// leader's badge already given (the state right after the battle, so the leader's next words are the TM).
// Radical Red is another case: its leaders give the TM only in the script that runs as the battle is won (spoken to again,
// none comes), four of them give another TM than FireRed's, and the eighth is Clair, not Giovanni. There the badge is not
// given beforehand, and the talk is that script, found in the leader's own trainerbattle and run in the talker's game as the
// battle's end would (as shared-hm-tm-key-items does for Brock). Normal difficulty only: in Hardcore, Sabrina gives another
// TM. The cases that need the rule leader_tm_late or a leader who gives the TM when spoken to again do not exist there.
import { readFileSync } from 'node:fs';
import { bothAt } from './shared-hm-tm-key-items.mjs';
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { FAMILY, K, sym, dataFile } from '../lib/addr.mjs';
import { A, bagAll, bagCount, bagAt, bagSlots, giveItem, pos, posStr, runScript, setFlag, setVar, flag, warpVia } from '../lib/game.mjs';
import { msgAny } from '../lib/msg.mjs';

export const title = 'every gym leader\'s TM reaches a partner who walks out or drops during the speech';
export const unlocked = true;

const FRLG = FAMILY === 'frlg', RR = Boolean(K.CFRU_EXT_FLAGS); // Radical Red is of the FireRed family too
const LEADERS = FRLG ? ['Brock', 'Misty', 'LtSurge', 'Erika', 'Koga', 'Sabrina', 'Blaine', RR ? 'Clair' : 'Giovanni']
  : ['Roxanne', 'Brawly', 'Wattson', 'Flannery', 'Norman', 'Winona', 'TateAndLiza', 'Juan'];
// each leader's TM (item ids, per game), in the order of LEADERS
const TMS = RR ? [327, 291, 417, 307, 324, 441, 326, 444]
  : FRLG ? [327, 291, 322, 307, 294, 292, 326, 314] : [327, 296, 322, 338, 330, 328, 292, 291];
const BADGE1 = FRLG ? 0x820 : 0x867, ALL_TRAINERS = FRLG ? 743 : 855;

// Emerald's gym leader rematch parties: with the second one marked as fought, the leader offers a rematch instead of the TM
const rematch = (id) => !FRLG && id >= 770 && id <= 801;
const beatAll = async (e) => { for (let id = 0; id < ALL_TRAINERS; id++) if (!rematch(id)) await setFlag(e, K.TRAINER_FLAGS_START + id); };
// bench only (FireRed): its small trees (graphics 95) out of the way, as after Cut
const cutTrees = async (e) => { for (let i = 0; FRLG && i < 16; i++) { const o = sym('gObjectEvents') + 0x24 * i; if ((await e.r8(o + 5)) === 95) await e.w8(o, (await e.r8(o)) & 0xfe); } };
// Emerald: Norman gives his TM once the gym's own state says the battle is over (VAR_PETALBURG_GYM_STATE, 0x4085, at 7)
const GYM_STATE = FRLG ? {} : { Norman: [0x85, 7] };
const data = (file) => readFileSync(dataFile(file), 'utf8');
// Radical Red: what a player has already done on the way up to these leaders, without which a partner cannot walk back out
// (the bench warps past it). Pewter: the aide on the mat, who holds back whoever has not heard him. Vermilion: the two
// switches that open the beams.
const PASSED = RR ? { Brock: { vars: [[0x5101, 1]] }, LtSurge: { flags: [0x264, 0x10bd] } } : {};

const CITY = { Brock: 'PewterCity', Misty: 'CeruleanCity', LtSurge: 'VermilionCity', Erika: 'CeladonCity', Koga: 'FuchsiaCity',
  Sabrina: 'SaffronCity', Blaine: 'CinnabarIsland', Giovanni: 'ViridianCity', Clair: 'ViridianCity' };

// the gym's map and how to find its leader (the script address, or in Radical Red the trainer id), from the generated game data
function gymOf(name) {
  if (RR) {
    const m = data('storyscan.lua').match(new RegExp(`\\["(\\d+)\\.(\\d+)"\\] = "${CITY[name]}_Gym",`));
    return { trainer: K[`GYM_LEADER_${LEADERS.indexOf(name) + 1}`], group: Number(m[1]), map: Number(m[2]) };
  }
  const s = data('onetime.lua').match(new RegExp(`\\{ (0x[0-9A-F]+), 0x[0-9A-F]+, \\d \\}, -- (\\w+?_Gym(?:_1F)?)_EventScript_${name}\\n`));
  if (!s) throw new Error(`no script for ${name}`);
  const m = data('storyscan.lua').match(new RegExp(`\\["(\\d+)\\.(\\d+)"\\] = "${s[2]}",`));
  return { script: Number(s[1]), group: Number(m[1]), map: Number(m[2]) };
}

const events = async (e) => e.r32(sym('gMapHeader') + 4);
async function leaderObject(e, script) {
  const ev = await events(e), n = await e.r8(ev), list = await e.r32(ev + 4);
  for (let i = 0; i < n; i++) {
    const o = list + 24 * i;
    if ((await e.r32(o + 16)) === script) return { x: await e.r16(o + 4), y: await e.r16(o + 6), hide: await e.r16(o + 20) };
  }
  throw new Error('the leader is not an object of this map');
}
// the object of this map that fights this trainer, and where its script goes on once the battle is won (`win`): the pointer of
// a trainerbattle (0x5C) of type 1 or 2, or the command after one of type 3
async function leaderByTrainer(e, trainer) {
  const ev = await events(e), n = await e.r8(ev), list = await e.r32(ev + 4);
  for (let i = 0; i < n; i++) {
    const o = list + 24 * i, script = await e.r32(o + 16);
    if (script < 0x08000000 || script >= 0x0a000000) continue;
    const b = await e.rr(script, 128);
    for (let k = 0; k + 18 <= b.length; k++) {
      if (b[k] !== 0x5c || b[k + 1] < 1 || b[k + 1] > 3 || b.readUInt16LE(k + 2) !== trainer || b.readUInt16LE(k + 4)) continue;
      return { x: await e.r16(o + 4), y: await e.r16(o + 6), hide: await e.r16(o + 20), win: b[k + 1] === 3 ? script + k + 10 : b.readUInt32LE(k + 14) };
    }
  }
  throw new Error(`no object of this map fights trainer ${trainer}`);
}
// the way out: the lowest warp of the gym
async function exitWarp(e) {
  const ev = await events(e), n = await e.r8(ev + 1), list = await e.r32(ev + 8);
  let out = null;
  for (let i = 0; i < n; i++) {
    const w = { x: await e.r16(list + 8 * i), y: await e.r16(list + 8 * i + 2) };
    if (!out || w.y > out.y) out = w;
  }
  return out;
}

const tms = async (e) => { const out = []; for (const id of TMS) out.push(await bagCount(e, id)); return out; };
const tmPocket = async (e) => (await bagAll(e)).filter((r) => r[0] === 'tms').map((r) => `${r[1]}x${r[2]}`).join(' ');
const badges = async (e) => { const out = []; for (let i = 0; i < 8; i++) if (await flag(e, BADGE1 + i)) out.push(i + 1); return out.join(','); };
const tap = async (d, e, k, after = 30) => { await e.keys(k); await d.step(4); await e.keys(0); await d.step(after); };

// the flags the gym looks at as it loads (its barriers and doors): all set, the gym is open. checkflag is command 0x2B
async function loadFlags(e) {
  let at = await e.r32(sym('gMapHeader') + 8);
  const out = [];
  for (let i = 0; at && i < 8 && (await e.r8(at)); i++, at += 5) {
    const entry = await e.rr(at, 5); // { u8 when, u32 script }, unaligned
    if (entry[0] !== 1) continue; // 1 = on load
    const b = await e.rr(entry.readUInt32LE(1), 96);
    for (let k = 0; k + 3 < b.length && b[k] !== 2; k++) if (b[k] === 0x2b && b.readUInt16LE(k + 1) >= 0x200 && b.readUInt16LE(k + 1) < 0x500) out.push(b.readUInt16LE(k + 1));
  }
  return out;
}

// the leader's tile and the way out, read in one game with no mod
async function survey(states, g) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot, scripts: [] });
  try {
    await warpVia(d.A, g.group, g.map, 1, 1, { adv: (n) => d.step(n) });
    return { leader: g.trainer ? await leaderByTrainer(d.A, g.trainer) : await leaderObject(d.A, g.script), exit: await exitWarp(d.A), open: await loadFlags(d.A) };
  } finally { await d.close(); }
}

// B walks the gym depth first, the tiles nearest the way out before the others, until the two are no longer together
async function walkOff(d, to, apart) {
  const STEPS = [['DOWN', 0, 1, 'UP'], ['LEFT', -1, 0, 'RIGHT'], ['RIGHT', 1, 0, 'LEFT'], ['UP', 0, -1, 'DOWN']];
  const seen = new Set(), back = [], key = (p) => `${p.group}:${p.map}:${p.x},${p.y}`;
  const press = async (dir) => { await cutTrees(d.B); await d.B.keys(KEY[dir]); // a tree comes back into view as the camera moves
     await d.step(17); await d.B.keys(0); await d.step(9); return pos(d.B); };
  for (let i = 0; i < 200 && !(await apart()); i++) {
    const p = await pos(d.B);
    seen.add(key(p));
    const next = STEPS.map(([dir, dx, dy, undo]) => ({ dir, undo, x: p.x + dx, y: p.y + dy }))
      .filter((n) => !seen.has(key({ ...p, x: n.x, y: n.y })))
      .sort((a, b) => Math.abs(a.x - to.x) + Math.abs(a.y - to.y) - Math.abs(b.x - to.x) - Math.abs(b.y - to.y))[0];
    if (!next) { const u = back.pop(); if (!u) break; await press(u); continue; }
    const q = await press(next.dir);
    if (q.x === p.x && q.y === p.y) seen.add(key({ ...p, x: next.x, y: next.y }));
    else back.push(next.undo);
  }
  // spinner tiles throw a walker about: then any direction, the same ones on every run
  for (let i = 0, n = 7; i < 300 && !(await apart()); i++) { n = (n * 75 + 74) % 65537; await press(STEPS[n % 4][0]); await d.step(20); }
  await d.step(120);
}

async function one(t, states, name, g, at, how) {
  const i = LEADERS.indexOf(name), again = how === 'restarts' || how === 'returns', win = at.leader.win;
  const before = async (x) => {
    for (const e of [x.A, x.B]) {
      await beatAll(e);
      if (!win) await setFlag(e, BADGE1 + i); // the script of a battle just won gives the badge itself
      for (const id of at.open) await setFlag(e, id);
      if (GYM_STATE[name]) await setVar(e, ...GYM_STATE[name]);
      for (const id of PASSED[name]?.flags ?? []) await setFlag(e, id);
      // CFRU keeps the vars from 0x5000 in an array of its own
      for (const [v, value] of PASSED[name]?.vars ?? []) await e.w16(K.CFRU_EXT_VARS + 2 * (v - 0x5000), value);
    }
    if (again) await x.A.lua('return tostring((coop.client:set_rule("leader_tm_late", true)))');
  };
  const cut = how !== 'walks';
  // A stands below the leader; B right behind A
  const d = await bothAt(states, g.group, g.map, [at.leader.x, at.leader.y + 1], [at.leader.x, at.leader.y + 2], before);
  try {
    const start = [await tms(d.A), await tms(d.B)], b0 = [await badges(d.A), await badges(d.B)];
    if (how === 'returns') { // the autosave of every few minutes, now
      await d.A.lua('coop.client:_cp_due("time"); return "ok"');
      const filed = /checkpoint \S+ \(autosave\)/, from = [d.A.logs.length, d.B.logs.length];
      if ((await d.until(async () => d.A.hasLog(filed, from[0]) && d.B.hasLog(filed, from[1]), { max: 1800 })) < 0) throw new Error('no autosave before the talk');
      await d.step(60);
    }
    const apart = async () => (await d.A.lua('return tostring(coop.client.real_gate)')) === '1';
    await tap(d, d.A, KEY.UP, 16);
    if (!win) await tap(d, d.A, KEY.A, 40);
    else {
      await d.A.lua(`local mb = require("lib.mailbox"); coop.client.box:send({ cmd = mb.CMD.SCENE, go = ${win} }); return "ok"`);
      await d.step(40);
    }
    const talking = (await d.A.r8(A.sGlobalScriptContextStatus)) !== 2, early = (await tms(d.A)).join() !== start[0].join();
    if (how === 'walks') await walkOff(d, at.exit, apart);
    else { d.net.down(d.B); await d.step(400); }
    if (how === 'restarts') await d.B.lua('coop.client.cp:mark_alone(); return "ok"'); // what the game's own save does while apart
    if (again) await d.B.lua('coop.client:_new_life(); return "ok"');
    const gone = cut || await apart();
    await runScript(d, d.A);
    if (cut) { d.net.up(d.B); await d.step(900); }
    for (let k = 0; k < 12; k++) await tap(d, d.B, KEY.A);
    const gained = async (e, was) => (await tms(e)).map((n, k) => n - was[k]);
    await d.until(async () => (await gained(d.B, start[1])).some((n) => n > 0), { max: 1500 });
    await d.step(120);
    // a leader whose words are a shared scene (Norman): the drop takes both games back to before it, the TM included
    // a partner that closed without saving: both games are back at the autosave from before the talk
    const loaded = [d.A, d.B].some((e) => e.hasLog(/checkpoint: both games load/));
    const undone = loaded || d.A.logs.some((l) => msgAny(['note.scene_back', 'note.scene_back_fail']).test(l));
    const back = loaded ? `${await gained(d.A, start[0])} / ${await gained(d.B, start[1])}` : '';
    if (undone) {
      await tap(d, d.A, KEY.UP, 16);
      await tap(d, d.A, KEY.A, 40);
      for (let k = 0; k < 4; k++) await tap(d, d.B, KEY.A);
      await runScript(d, d.A, { also: d.B });
      await d.step(600);
    }
    const got = [await gained(d.A, start[0]), await gained(d.B, start[1])], b1 = [await badges(d.A), await badges(d.B)];
    const one1 = got[0].reduce((s, n) => s + n, 0) === 1 && got[0].join() === got[1].join() && got[0][i] === 1;
    const had = win ? '' : `${i + 1}`; // the badges before the talk
    t.check(`(${how}) ${name}: the TM once in each bag, the badge not doubled`, talking && (gone || early) && one1 && loaded === (how === 'returns') && b0.join(';') === `${had};${had}` && b1[0] === `${i + 1}` && b1[1] === b1[0],
      `TM ${TMS[i]}; A +${got[0].join('')} B +${got[1].join('')}${win ? ` (TM pockets: A [${await tmPocket(d.A)}] B [${await tmPocket(d.B)}])` : ''}; badges A ${b1[0]} B ${b1[1]}; B gone ${gone} (${posStr(await pos(d.B))})${early ? '; given before the speech' : ''}${loaded ? `; both went back to the joint save (TMs there ${back}), given on speaking again` : undone ? '; the scene was undone by the drop, given on speaking again' : ''}`);
  } finally { await d.close(); }
}

const GOT_TM1 = FRLG ? 0x254 : 0xa5; // the first leader's "you have my TM" flag (FireRed's Brock, Emerald's Roxanne)
const full = async (e) => { for (let id = 289; id <= 346; id++) if (id !== TMS[0]) await giveItem(e, id, 1, 'tms'); for (let id = 1; await giveItem(e, id, 1, 'tms') && id < 80; id++); };
const freeSlot = async (e) => { const at = (await bagAt(e, 'tms')) + 4 * (bagSlots('tms') - 1); await e.w16(at, 0); };
const has = async (e) => bagCount(e, TMS[0]);

async function edge(t, states, name, g, at, how) {
  const before = async (x) => {
    for (const e of how === 'alone' || how === 'late' || how === 'missed' ? [x.B] : [x.A, x.B]) await beatAll(e);
    await setFlag(x.B, BADGE1);
    if (how !== 'alone' && how !== 'late' && how !== 'missed') await setFlag(x.A, BADGE1);
    if (how === 'late') await x.A.lua('return tostring((coop.client:set_rule("leader_tm_late", true)))');
    if (how === 'alone' || how === 'late') { await giveItem(x.B, TMS[0], 1); await setFlag(x.B, GOT_TM1); }
    if (how === 'fullA') await full(x.A);
    if (how === 'fullB') await full(x.B);
  };
  const d = await bothAt(states, g.group, g.map, [at.leader.x, at.leader.y + 1], [at.leader.x, at.leader.y + 2], before);
  try {
    const talk = async () => {
      await tap(d, d.A, KEY.UP, 16);
      await tap(d, d.A, KEY.A, 40);
      await runScript(d, d.A);
      for (let k = 0; k < 12; k++) await tap(d, d.B, KEY.A);
      await d.step(600);
    };
    const flags = async () => `badge A ${await flag(d.A, BADGE1)} B ${await flag(d.B, BADGE1)}`;
    const count = async () => `A ${await has(d.A)} B ${await has(d.B)}`;
    const start = await count(), from = d.A.logs.length;
    await talk();
    const first = await count();
    const lines = () => d.A.logs.slice(from).concat(d.B.logs).filter((l) => /deliver/.test(l)).slice(-2).join(' / ') || 'no delivery line';
    if (how === 'late') {
      t.check('(late) the partner took the TM before joining: the join hands one over, and the talk doubles nothing', first === 'A 1 B 1', `before the talk ${start}; after ${first}; ${await flags()}; ${lines()}`);
    } else if (how === 'fullA') {
      t.check('(fullA) no free slot where the talker is: nothing is given to either, and the offer stays', first === 'A 0 B 0', `${first}; ${await flags()}; ${lines()}`);
      await freeSlot(d.A);
      await talk();
      t.check('(fullA) room made, spoken to again: the TM once in each bag', (await count()) === 'A 1 B 1', `${await count()}; ${lines()}`);
    } else if (how === 'fullB') {
      await freeSlot(d.B);
      await talk();
      const after = await count();
      t.note(`(fullB) no free slot on the partner's side: ${first} after the give, ${after} after making room and talking again; ${lines()}`);
      t.check('(fullB) the talker has the TM once; the games stay free', first.startsWith('A 1') && after.startsWith('A 1'), `${first} then ${after}`);
    } else if (how === 'alone') {
      t.note(`(alone) the partner beat this leader and took the TM before joining: ${first} after speaking to the leader (the join shares the badge and the "you have the TM" flag, not the bag)`);
      t.check('(alone) nothing is doubled', first === 'A 0 B 1', `before the talk ${start}; after ${first}; ${await flags()}; ${lines()}`);
    } else {
      t.check('(missed) the partner beat this leader alone and never got the TM: the talk gives it to both, once', first === 'A 1 B 1' && await flag(d.A, GOT_TM1), `before ${start}; after ${first}; ${await flags()}; ${lines()}`);
    }
  } finally { await d.close(); }
}

export default async function (t, states) {
  const edges = ['fullA', 'fullB', 'alone', 'late', 'missed'].filter((c) => (process.env.COOP_CASE ?? '').split(',').includes(c));
  if (edges.length && RR) return t.note('SKIP: these cases talk to a leader again for the TM, which Radical Red\'s leaders do not give');
  if (edges.length) {
    const name = LEADERS[0], g = gymOf(name), at = await survey(states, g);
    for (const how of edges) { try { await edge(t, states, name, g, at, how); } catch (x) { t.check(`(${how}) ${name}`, false, x.message); } }
    return;
  }
  const want = process.env.COOP_GYMS;
  const names = want === 'all' ? LEADERS : want ? want.split(',') : LEADERS.slice(0, 2);
  t.note(`invented setup: warp into each gym, its trainers beaten${RR ? '; the leader\'s own script of a battle just won, run in A\'s game' : ' and its badge already given'}`);
  for (const name of names) {
    try {
      const g = gymOf(name), at = await survey(states, g);
      for (const how of ['walks', 'drops', 'restarts', 'returns']) {
        if (process.env.COOP_CASE ? !process.env.COOP_CASE.split(',').includes(how) : how === 'restarts' || how === 'returns') continue;
        if (RR && (how === 'restarts' || how === 'returns')) { t.note(`(${how}) ${name}: SKIP, the rule leader_tm_late does not reach Radical Red`); continue; }
        try { await one(t, states, name, g, at, how); } catch (x) { t.check(`(${how}) ${name}`, false, x.message); }
      }
    } catch (x) { t.check(`${name}: survey`, false, x.message); }
  }
}
