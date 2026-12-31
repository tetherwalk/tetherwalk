// SPDX-License-Identifier: GPL-3.0-or-later

// gym-jump: each player of Emerald's Mauville gym treads its own switches, so the two games can hold different barriers. Whoever
// co-op places at the partner's position takes the partner's barriers: "Go to my partner" with the story together and in
// "individual"; from there the player walks out by the door with the partner far; a joint save and a checkpoint are loaded back
// and the jump works again after the checkpoint (in "individual" and together); a Reunite keeps a way out; the walk to a scene
// of the partner's takes them too; and a game saved while shut in (an older build's jump) gets out with the same button.
// Invented setup: both games appear in the gym by a test warp, and a partner's switch is often set in memory.
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, flag, setFlag, setVar, varGet, walk, holdFrames, givePokemon, faceNpc, setRule, inOverworld } from '../lib/game.mjs';
import { REC } from '../lib/addr.mjs';
import { lua, tap, saveFromMenu, free, synced } from './joint-save.mjs';
import { talk, drive } from './pair-trade.mjs';
import { leashOn, install } from './leash-radius-stop.mjs';
import { benchWarp } from './leash-map-change-no-warp.mjs';

export const title = 'Mauville gym: nobody is put behind barriers the partner does not have';
export const skip = () => (REC.id === 'bpee' ? undefined : `Emerald only: the active ROM is ${REC.id}`);

const GYM = [10, 0], CITY = [0, 2];
const BARRIERS = 0x63, STATE = 0x93; // the gym's puzzle: flag 0x63 and var 0x4093
const WATTSON_BEATEN = 0x60B, GIFT = 0xA7; // TRAINER_WATTSON_1's flag, and his TM's
const ONLY_A = 0x8F; // a shared story flag that has nothing to do with the gym
const WAY = { 1: 'DOWN', 2: 'UP', 3: 'LEFT', 4: 'RIGHT' };
const grid = (e) => e.lua(`local f = require("lib.follow"); local m = coop.client.env.mem
  local w, h, p = m.read32(f.BACKUP_LAYOUT), m.read32(f.BACKUP_LAYOUT + 4), m.read32(f.BACKUP_LAYOUT + 8)
  local out = {}
  for y = 5 + 7, 16 + 7 do for x = 7, 8 + 7 do out[#out + 1] = (m.read16(p + (y * w + x) * 2) & 0x0C00) ~= 0 and "#" or "." end end
  return table.concat(out)`);
// the steps from where e stands to the door, around the people, or "none"
const way = (e) => e.lua(`local f = require("lib.follow"); local c = coop.client; local p = c.save:position()
  local blocked = {}
  for _, o in ipairs(c:_objects()) do blocked[o.x .. "," .. o.y] = true end
  local d = f.path(c.env.mem, p.x, p.y, 4, 19, blocked, 200)
  return d and table.concat(d, "") or "none"`);
const info = async (e) => `${posStr(await pos(e))} flag ${await flag(e, BARRIERS)} var ${await varGet(e, 0x4000 + STATE)}`;
const inGym = async (e) => { const p = await pos(e); return p.group === GYM[0] && p.map === GYM[1]; };
const CTX = A.sGlobalScriptContext; // +1 mode, +4 the native wait, +8 the script position
const ctx = async (e) => `st ${await e.r8(A.sGlobalScriptContextStatus)} mode ${await e.r8(CTX + 1)} native ${(await e.r32(CTX + 4)).toString(16)} at ${(await e.r32(CTX + 8)).toString(16)}`;
const said = (e) => e.logs.filter((l) => !l.startsWith('@@') && !/__EVAL__/.test(l) && /lock-step|Together|leash|go to|follow|puzzle|story|save|checkpoint|rror/i.test(l)).slice(-5).join(' / ');
const quiet = (e) => e.lua('return coop.leash_bench.quiet()');

async function warp(d, e, [g, m], x, y) { await benchWarp(e, g, m, x, y); await d.step(240); await quiet(e); }
async function pieces(e, on, state) { if (on) await setFlag(e, BARRIERS); else await e.lua(`coop.client.save:write_flag(${BARRIERS}, 0)`); await setVar(e, STATE, state); }
async function jump(d) {
  await leashOn(d, 3);
  const ok = await d.A.lua('return tostring((coop.go_partner()))');
  await d.step(420);
  await setRule(d, 'leash_tiles', 0); // free to walk again
  await quiet(d.A);
  return ok;
}
async function withPartnersBarriers(t, d, name, ok) {
  const a = await pos(d.A), b = await pos(d.B), w = (await inGym(d.A)) ? await way(d.A) : 'not in the gym';
  t.check(name, ok === 'true' && Math.abs(a.x - b.x) + Math.abs(a.y - b.y) <= 1 && (await grid(d.A)) === (await grid(d.B)) && w !== 'none',
    `call ${ok}; A ${await info(d.A)}, B ${await info(d.B)}, way ${w}; ${said(d.A)}`);
}
// walks A to the door and through it
async function walkOut(d, trail = []) {
  for (let i = 0; i < 60 && (await inGym(d.A)); i++) {
    const p = await pos(d.A);
    trail.push(`${p.x},${p.y}`);
    // the two tiles under (4,19) are the door's mat: a step onto it, then the held direction takes it
    if (p.y >= 19 && (p.x === 4 || p.x === 5)) { await d.A.keys(KEY.DOWN); await d.step(40); await d.A.keys(0); await d.step(120); continue; }
    await quiet(d.A);
    const w = await way(d.A);
    if (w === 'none' || w === '') break;
    await walk(d.A, WAY[w[0]]);
    await d.step(20);
  }
  await d.step(120);
  return !(await inGym(d.A));
}

// a game as it stands in the gym: where, its pieces and the barriers drawn
const snap = async (e) => `${await info(e)} ${await grid(e)}`;
const settledAll = async (d) => (await synced(d)) && (await lua(d.A, 'coop.client.cp_expect')) === 'nil' && (await lua(d.B, 'coop.client.cp_expect')) === 'nil';
const slotOne = (e) => e.lua('local c = coop.client; local p = c.cp and c.cp_pair and c.cp.idx.pairs[c.cp_pair]; local s = p and p.slots["1"]; return s and s.id or ""');
const marked = async (d) => [await flag(d.A, ONLY_A), await flag(d.B, ONLY_A)].join();

// A back by the door behind its own barriers, the partner behind other ones: a checkpoint of that, something changed, the
// checkpoint loaded again, and "Go to my partner"
async function afterCheckpoint(t, d, name) {
  await pieces(d.A, false, 0);
  await warp(d, d.A, GYM, 4, 18);
  t.check(`${name}: the two games hold different barriers`, (await grid(d.A)) !== (await grid(d.B)), `A ${await info(d.A)}, B ${await info(d.B)}`);
  for (const e of [d.A, d.B]) await e.lua(`coop.client.save:write_flag(${ONLY_A}, 0)`);
  await d.until(() => settledAll(d), { max: 900 });
  const before = [await snap(d.A), await snap(d.B)];
  const had = await slotOne(d.A);
  const kept = await lua(d.A, 'coop.cp_save(1)');
  const taken = await d.until(async () => (await slotOne(d.A)) !== had && (await slotOne(d.A)) === (await slotOne(d.B)), { max: 1800 });
  const slot = await slotOne(d.A);
  await d.until(() => settledAll(d), { max: 900 });
  for (const e of [d.A, d.B]) await setFlag(e, ONLY_A); // the load must undo these and A's steps
  await walk(d.A, 'UP'); await d.step(60);
  const moved = (await snap(d.A)) !== before[0];
  const loaded = await lua(d.A, `coop.cp_load("${slot}")`);
  const back = await d.until(async () => (await marked(d)) === '0,0' && (await settledAll(d)), { max: 3600 });
  await d.step(900);
  await quiet(d.A); await quiet(d.B);
  const after = [await snap(d.A), await snap(d.B)];
  t.check(`${name}: the checkpoint is loaded in both games, as they were`, kept === 'true' && taken >= 0 && moved && loaded === 'true' && back >= 0 && String(after) === String(before),
    `save ${kept}, slot ${slot}, load ${loaded}, ${back} frames, mark ${await marked(d)}; before ${before}; after ${after}; ${said(d.A)}`);
  await withPartnersBarriers(t, d, `${name}: after the load "Go to my partner" takes the barriers the partner has`, await jump(d));
}

// both consoles are reset and both pick CONTINUE, pressed side by side: A skips the intro and the title and takes the menu's first line
async function continueBoth(d) {
  await d.A.reset();
  await d.B.reset();
  await d.step(600);
  for (let i = 0; i < 60; i++) {
    const out = [];
    for (const e of [d.A, d.B]) if (!(await inOverworld(e))) out.push(e);
    if (!out.length) return i;
    for (const e of out) await e.keys(KEY.A);
    await d.step(6);
    for (const e of out) await e.keys(0);
    await d.step(114);
  }
  return -1;
}

const toward = (a, b) => (b.x < a.x ? 'LEFT' : b.x > a.x ? 'RIGHT' : b.y < a.y ? 'UP' : 'DOWN');

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await checkpointsOn(d.A);
    await checkpointsOn(d.B);
    await d.connect();
    await install(d.A, d.B);
    await setRule(d, 'leash_tiles', 0);
    await d.step(60);
    for (const e of [d.A, d.B]) await givePokemon(e);
    // nobody is in that gym without having been to the town: its arrival script has to have run, or the door out is a story moment
    for (const e of [d.A, d.B]) await warp(d, e, CITY, 8, 6);
    const dex = Number(await lua(d.A, '(require("lib.coop.continue_marks").of() or {}).dex or -1'));
    if (dex >= 0) for (const e of [d.A, d.B]) await setFlag(e, dex);

    // ---- (1) together: the partner stands by Wattson behind the other barriers; the jump, then out by the door
    await pieces(d.B, true, 1);
    await warp(d, d.B, GYM, 5, 3);
    await warp(d, d.A, GYM, 4, 18);
    t.check('(1) in the gym with different barriers', (await grid(d.A)) !== (await grid(d.B)), `A ${await info(d.A)}, B ${await info(d.B)}`);
    await withPartnersBarriers(t, d, '(1) together: the jump lands behind the partner\'s barriers, with a way to the door', await jump(d));
    const trail = [];
    let out = await walkOut(d, trail);
    t.check('(1) and A walks out of the door with the partner far inside', out, `A ${await info(d.A)}, trail ${trail.slice(-8).join(' ')}; ${said(d.A)}`);

    // ---- (2) individual: the partner treads a switch after the join, with A inside the gym
    await d.A.lua('coop.client:set_rule("free_mode", true)');
    await d.until(async () => (await lua(d.B, 'require("lib.flagpolicy").individual')) === 'true', { max: 300 });
    await warp(d, d.B, CITY, 8, 6);
    await warp(d, d.B, GYM, 4, 13);
    await warp(d, d.A, CITY, 8, 6);
    await warp(d, d.A, GYM, 4, 18);
    const mine = await snap(d.A);
    await d.B.keys(KEY.UP); await d.step(holdFrames(1)); await d.B.keys(0); await d.step(240);
    t.check('(2) B treads a switch after the join', (await flag(d.B, BARRIERS)) === 1, await info(d.B));
    t.check('(2) nothing of it was written in A\'s game', (await flag(d.A, BARRIERS)) === 0 && (await snap(d.A)) === mine, `before ${mine}; after ${await snap(d.A)}`);
    await warp(d, d.B, GYM, 5, 3);
    await withPartnersBarriers(t, d, '(2) individual: the jump takes the barriers the partner has now', await jump(d));

    // ---- (3) after the jump: a joint save and a checkpoint, each loaded back, and a Reunite
    const saved = await saveFromMenu(d, d.A);
    await d.step(240);
    await quiet(d.A); await quiet(d.B);
    const written = [await snap(d.A), await snap(d.B)];
    for (const e of [d.A, d.B]) await setFlag(e, ONLY_A); // not in the save: the load must undo it
    const again = await continueBoth(d);
    const together = await d.until(() => settledAll(d), { max: 1800 });
    await d.step(600);
    await quiet(d.A); await quiet(d.B);
    const read = [await snap(d.A), await snap(d.B)];
    t.check('(3) the joint save taken after the jump is loaded as it was written, with a way out', saved.frames >= 0 && again >= 0 && together >= 0 &&
      (await inOverworld(d.A)) && (await inOverworld(d.B)) && (await marked(d)) === '0,0' && String(read) === String(written) && (await way(d.A)) !== 'none' && (await way(d.B)) !== 'none',
      `${JSON.stringify(saved)}, continue ${again} presses, must reload ${await lua(d.A, 'coop.client.must_reload')},${await lua(d.B, 'coop.client.must_reload')}, mark ${await marked(d)}; written ${written}; loaded ${read}; ${said(d.A)}`);
    await afterCheckpoint(t, d, '(3) individual');
    await setFlag(d.A, ONLY_A); // a story only A has
    const differ = await d.until(async () => (await lua(d.A, 'coop.client:stories_differ()')) === 'true', { max: 600 });
    let a = await pos(d.A), b = await pos(d.B);
    await warp(d, d.A, GYM, 5, 4); // under the partner, to talk to them
    a = await pos(d.A);
    const started = await talk(d, d.A, toward(a, b));
    await d.until(async () => (await d.A.lua('local s = coop.client.trade.s; return tostring(s ~= nil)')) === 'true', { max: 60 });
    const frames = started ? await drive(d, new Map([[d.A, { menu: [3, 0] }], [d.B, { menu: [0] }]])) : -1;
    await d.step(240);
    await quiet(d.A); await quiet(d.B);
    t.check('(3) a Reunite after the jump leaves both with a way out', differ >= 0 && started && frames >= 0 && (await flag(d.B, ONLY_A)) === 1 &&
      (await way(d.A)) !== 'none' && (await way(d.B)) !== 'none', `differ ${differ}, started ${started}, frames ${frames}; A ${await info(d.A)}, B ${await info(d.B)}; ${said(d.A)}`);

    // ---- (4) a game saved shut in by an older build's jump: inside, behind barriers with no way out
    await d.A.lua('coop.client:set_rule("free_mode", false)');
    const switched = await d.until(async () => (await lua(d.B, 'require("lib.flagpolicy").individual')) === 'false', { max: 300 });
    // the same checkpoint round with the story together
    t.check('(3) the story is together again', switched >= 0, `${switched}; A ${said(d.A)}`);
    await warp(d, d.B, CITY, 8, 6);
    await pieces(d.B, true, 1);
    await warp(d, d.B, GYM, 5, 3);
    await warp(d, d.A, CITY, 8, 6);
    await afterCheckpoint(t, d, '(3) together');
    await d.step(120);
    await warp(d, d.B, CITY, 8, 6);
    await warp(d, d.A, CITY, 8, 6);
    await pieces(d.A, false, 0);
    await warp(d, d.A, GYM, 5, 3);
    t.check('(4) shut in: no way from there to the door', (await way(d.A)) === 'none', `${await info(d.A)}, way ${await way(d.A)}, barriers ${await grid(d.A)}`);
    await setFlag(d.A, BARRIERS); // the flag an older partner's switch flipped here without redrawing
    await warp(d, d.A, GYM, 5, 3);
    t.note(`(4) the same place with flag 0x63 set and the map loaded again: way ${await way(d.A)}`);
    await pieces(d.A, false, 0);
    await warp(d, d.A, GYM, 5, 3);
    const ok = await jump(d);
    t.check('(4) "Go to my partner" takes the shut in player out to a partner outside', ok === 'true' && !(await inGym(d.A)), `call ${ok}; A ${await info(d.A)}; ${said(d.A)}`);

    // ---- (5) the walk to a partner's scene, with its fade. No script of this gym is a shared scene of its own (STORY_N 0 there:
    // a leader's challenge with the partner far is refused), so the partner's request is made by the bench, for the leader's script
    await d.A.lua('coop.client:set_rule("free_mode", false)');
    await d.until(async () => (await lua(d.B, 'require("lib.flagpolicy").individual')) === 'false', { max: 300 });
    for (const e of [d.A, d.B]) await e.lua(`coop.client.save:write_flag(${WATTSON_BEATEN}, 0)`);
    await warp(d, d.B, GYM, 5, 3);
    await pieces(d.B, true, 1);
    await warp(d, d.B, GYM, 5, 3);
    await pieces(d.A, false, 0);
    await warp(d, d.A, GYM, 4, 18);
    const listed = await d.B.lua('return coop.client.box:u8("STORY_N")');
    await faceNpc(d, d.B, 300);
    await tap(d, d.B, KEY.A, 8, 90);
    t.note(`(5) story scripts of the gym ${listed}; B's own challenge with A far: ${await ctx(d.B)}; ${said(d.B)}`);
    const made = await d.A.lua(`local m = coop.client.env.mem; local h = require("lib.follow").header(m, ${GYM[0]}, ${GYM[1]})
      local p = m.read32(m.read32(m.read32(h + 4) + 4) + 0x10)
      coop.client:_on_ls_request({ t = "zq", s = 4242, p = p, g = ${GYM[0]}, m = ${GYM[1]}, lt = 0, f = 0, x = 5, y = 3, d = 2 }, 1)
      return string.format("%08X %s", p, tostring(coop.client.ls_in ~= nil))`);
    await d.step(600);
    const pa = await pos(d.A);
    t.check('(5) the walk to the partner\'s scene takes the partner\'s barriers', pa.x === 5 && pa.y === 3 && (await grid(d.A)) === (await grid(d.B)) && (await way(d.A)) !== 'none',
      `request ${made}; A ${await info(d.A)}, B ${await info(d.B)}, way ${await way(d.A)}; A ${said(d.A)}`);
    await d.B.lua('coop.client:send({ t = "zx", s = 4242 })'); // the asker lets go: the bench's request has no scene behind it
    await d.step(600);
    t.check('(5) and nothing is left held when the asker lets go', (await free(d.A)) && (await free(d.B)) && (await grid(d.A)) === (await grid(d.B)), `A free ${await free(d.A)}, B free ${await free(d.B)}; A ${said(d.A)}`);

    // ---- (6) with A walked beside, how far B's presses get: the leader's dialogue is long (the script waits in the game's own
    // waitmessage and waitbuttonpress), the battle follows it
    for (let i = 0; i < 20 && !((await free(d.A)) && (await free(d.B))); i++) { await tap(d, d.A, KEY.B, 8, 30); await tap(d, d.B, KEY.B, 8, 30); }
    await warp(d, d.B, GYM, 5, 3);
    await warp(d, d.A, GYM, 4, 18);
    await jump(d);
    await faceNpc(d, d.B, 300);
    let seen = '', n = 0;
    for (; n < 40 && (await inOverworld(d.B)); n++) {
      await tap(d, d.B, KEY.A, 8, 90);
      if ((await d.A.lua('return tostring(coop.client.ls_in ~= nil)')) === 'true') await tap(d, d.A, KEY.A, 8, 30);
      const now = await ctx(d.B);
      if (now !== seen) t.note(`(6) press ${n}: ${now}`);
      seen = now;
    }
    t.check('(6) B\'s presses reach the battle', !(await inOverworld(d.B)), `${n} presses, A free ${await free(d.A)}; B ${said(d.B)}; A ${said(d.A)}`);
  } finally { await d.close(); }
}
