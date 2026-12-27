// SPDX-License-Identifier: GPL-3.0-or-later

// connection-awkward: the drops connection-storm does not draw. Each case runs on a fresh pair, after a joint save:
//   stall-walk / stall-battle   the network of B (or A) holds everything for 25-90 s and then delivers it, with no drop
//   warp-cut-guest / -host      the network of one game is cut at a seeded frame of a warp to another map
//   kill-both-walk / -save      both emulators die at once and both CONTINUE
//   trade-kill-<t>-<who>        one game dies the moment message <t> of the trade leaves it or reaches it
//   relay-restart               an orderly restart of the relay (STATE_FILE: rooms saved, a new one loads them); run only when named.
//                               A relay that dies without saving loses its rooms: they live in its memory
// Run by name only (heavy): [COOP_AWK=case,case] [COOP_AWK_SEED=1] [COOP_NET=80/30] node harness/run.mjs connection-awkward
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { setTimeout as sleep } from 'node:timers/promises';
import { createServer } from '../../server/server.mjs';
import { BENCH_RELAY, checkpointsOn } from '../lib/duo.mjs';
import { Emu, LUA_MAIN } from '../lib/emu.mjs';
import { pos, warpVia, bagCount } from '../lib/game.mjs';
import { PLACE, REC } from '../lib/addr.mjs';
import { story, sharedDiff, luaErrors } from '../lib/invariants.mjs';
import { continueAndSettle } from '../lib/continue-bench.mjs';
import { msgRe } from '../lib/msg.mjs';
import { acquireSlots } from '../lib/benchlock.mjs';
import { saveFromMenu, joint, synced, lua } from './joint-save.mjs';
import { bothToRoute101, encounter } from './wild-pair-battle.mjs';
import { loadGame } from '../../tools/story-lib.mjs';
import { teleport } from '../lib/story-case.mjs';
import { look } from '../lib/bot.mjs';
import { rng, kill9, connected, snap, show, differs, watchCheckpoints, dump, savProblem, cpProblems, arm, settle, where, strong } from './connection-storm.mjs';
import { ITEM, tradeDuo, talk, drive, settled, readMon, SHINY, ZIG, FILLER } from './pair-trade.mjs';
import { Duo } from '../lib/duo.mjs';
import { givePokemon } from '../lib/game.mjs';
import { SPECIES } from '../lib/addr.mjs';

export const title = 'drops at awkward moments: long stalls, warps, both games killed, a game killed mid-trade: nothing lost, nothing doubled';
export const unlocked = true;

const SEED = Number(process.env.COOP_AWK_SEED ?? 1);
const LIMIT = 2400;
const CASES = ['stall-walk', 'stall-battle', 'warp-cut-guest', 'warp-cut-host', 'kill-both-walk', 'kill-both-save',
  'trade-kill-ta-B', 'trade-kill-tr-B', 'trade-kill-tc-A', 'trade-kill-tc-B', 'trade-kill-tk-A', 'trade-kill-sv-B', 'trade-kill-sv-A'];
const WANT = process.env.COOP_AWK?.split(',') ?? CASES;

// a new process for a killed game, on the same .sav, back in its game by CONTINUE
async function revive(d, w) {
  const old = d[w];
  d.net.cut(old);
  d.ports.delete(old);
  const e = await Emu.start({ name: w, scripts: [LUA_MAIN], sav: old.sav });
  d[w] = e;
  d.ports.set(e, await d.net.portFor(e));
  if (w === 'B') d.port = d.ports.get(e);
  await checkpointsOn(e, { keep: true });
  await e.lua('coop.client:set_rule("dialogue", "either")');
  await e.lua('require("lib.partner").APART = false; return "ok"');
  if ((await continueAndSettle(d, e)) < 0) throw new Error(`${w} never got back into the game with CONTINUE`);
  return e;
}
const rejoin = (d, e, code) => e.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(e)})`);
const together = (d) => async () => (await connected(d.A)) && (await connected(d.B));

// `beside`: B is put on the tile next to A. A case that then warps both goes without it: A stands in front of the door B would walk back to.
async function pair(states, beside = true) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  await d.connect();
  await givePokemon(d.A, strong(SPECIES.TREECKO));
  await givePokemon(d.B, strong(SPECIES.MUDKIP));
  if (beside) {
    const p = await pos(d.A);
    await warpVia(d.B, p.group, p.map, p.x + 1, p.y, { adv: (n) => d.step(n) });
  }
  await d.step(60);
  return d;
}

async function jointSave(d, who = d.A) {
  if ((await d.until(() => synced(d), { max: 1800 })) < 0) throw new Error('baseline: the pair never synced');
  const first = await saveFromMenu(d, who);
  const n = async () => (await joint(d.A)) === 1 && (await joint(d.B)) === 1;
  await d.until(async () => (await n()) && (await synced(d)), { max: 2400 });
  if (first.frames < 0 || !(await n())) throw new Error(`baseline: no joint save (A ${await joint(d.A)}, B ${await joint(d.B)})`);
  await d.step(240);
}

// what every case must end with
async function after(d, from, base, bad, notes) {
  const got = await settle(d, from);
  if (!got.ok) bad.push(`not free and synced: ${await where(d.A)} | ${await where(d.B)}`);
  if (!(await connected(d.A)) || !(await connected(d.B))) bad.push('not connected');
  for (const e of [d.A, d.B]) {
    const errors = luaErrors(e, from[e.name] ?? 0);
    if (errors.length) bad.push(`Lua errors in ${e.name}: ${errors.slice(0, 2).join(' | ')}`);
    const sp = savProblem(e);
    if (sp) bad.push(sp);
    bad.push(...cpProblems(e));
  }
  const fresh = sharedDiff(loadGame(REC.id), await story(d.A), await story(d.B)).filter((x) => !base.has(x));
  if (fresh.length) bad.push(`shared flags or vars differ: ${fresh.slice(0, 6).join(', ')}`);
  return got;
}
const begin = async (d) => ({ from: { A: d.A.logs.length, B: d.B.logs.length }, base: new Set(sharedDiff(loadGame(REC.id), await story(d.A), await story(d.B))),
  held: { A: await snap(d.A), B: await snap(d.B) } });
const kept = (b, d, opts) => async (bad) => { for (const w of ['A', 'B']) { const why = differs(await snap(d[w]), b.held[w], opts); if (why.length) bad.push(`${w}: ${why.join(', ')}`); } };

// ---- cases ------------------------------------------------------------------------------------

async function stallCase(states, phase, r, bad, notes) {
  const d = await pair(states, phase !== 'battle');
  try {
    if (phase === 'battle') await bothToRoute101(d);
    await jointSave(d);
    const b = await begin(d);
    if (phase === 'battle' && (await encounter(d, d.A)) < 0) throw new Error('no wild encounter');
    const who = r() < 0.5 ? 'A' : 'B', secs = 25 + Math.floor(r() * 66);
    await d.step(Math.floor(r() * 300));
    d.net.stall(d[who], secs * 60);
    notes.push(`${who} stalled ${secs} s`);
    // paced to the clock: the client's silence test needs seconds as well as frames
    for (let f = 0; f < secs * 60 + 120; f += 60) {
      await settle(d, b.from, 1);
      await d.step(30);
      await sleep(250);
    }
    if ((await d.until(together(d), { max: LIMIT })) < 0) bad.push('not together after the stall');
    const got = await after(d, b.from, b.base, bad, notes);
    if (Object.keys(got.reloaded).length) bad.push(`a stall sent ${Object.keys(got.reloaded)} back to a save`);
    await kept(b, d, { battle: phase === 'battle' })(bad);
    return d;
  } catch (x) { await d.close(); throw x; }
}

async function warpCase(states, side, r, bad, notes) {
  const d = await pair(states);
  try {
    await jointSave(d);
    const b = await begin(d);
    const T = PLACE.trade, ev = { kind: `cut-${side}`, at: Math.floor(r() * 140), cut: 60 + Math.floor(r() * 900) };
    const armed = arm(d, ev), home = {};
    for (const [w, at] of [['A', T.a], ['B', T.b]]) {
      const start = home[w] = await pos(d[w]);
      try { await teleport(d, d[w], T.group, T.map, ...at); } catch (x) {
        // the cut fell in A's warp and B's game was already paused ("Not connected to your partner"): it takes no warp there, as a
        // player who cannot walk to the door. The warp is asked again once the pair is back; any other failure is the case's
        const p = await pos(d[w]);
        if (!armed.s.fired || !p || p.group !== start.group || p.map !== start.map) throw x;
        if ((await d.until(async () => (await together(d)()) && (await look(d[w])).free, { max: LIMIT })) < 0) throw new Error(`${w} stayed paused after the cut`);
        notes.push(`${w} was paused by the cut: warped once back`);
        await teleport(d, d[w], T.group, T.map, ...at);
      }
    }
    for (let i = 0; i < 200 && !armed.s.healed; i++) await d.step(30);
    armed.disarm();
    notes.push(`cut at warp frame ${ev.at} for ${ev.cut}`);
    if ((await d.until(together(d), { max: LIMIT })) < 0) bad.push('not together after the cut');
    await after(d, b.from, b.base, bad, notes);
    for (const [w] of [['A'], ['B']]) { const p = await pos(d[w]); if (p?.group !== T.group || p?.map !== T.map) bad.push(`${w} is on map ${p?.group}:${p?.map}, warped to ${T.group}:${T.map}`); }
    // the cut leaves nothing behind: with the pair back, both change map once more, and are still together and free there
    if (!bad.length) {
      for (const w of ['A', 'B']) await teleport(d, d[w], home[w].group, home[w].map, home[w].x, home[w].y);
      if ((await d.until(async () => (await together(d)()) && (await look(d.A)).free && (await look(d.B)).free, { max: LIMIT })) < 0) bad.push('not together and free after the second map change');
      for (const w of ['A', 'B']) { const p = await pos(d[w]); if (p?.group !== home[w].group || p?.map !== home[w].map) bad.push(`${w} is on map ${p?.group}:${p?.map} after the second map change`); }
      if (!bad.length) notes.push('both changed map again after the cut');
    }
    await kept(b, d, {})(bad);
    return d;
  } catch (x) { await d.close(); throw x; }
}

async function killBothCase(states, phase, r, bad, notes) {
  const d = await pair(states);
  try {
    const cps = watchCheckpoints(d);
    await jointSave(d);
    const saved = { A: await snap(d.A), B: await snap(d.B) };
    for (const e of [d.A, d.B]) await e.lua(`coop.client.save:set_money(${saved[e.name].money + 100})`);
    const b = await begin(d), code = await lua(d.A, 'coop.client.room');
    if (phase === 'save') await saveFromMenu(d, d[r() < 0.5 ? 'A' : 'B'], { max: 30 + Math.floor(r() * 200) }).catch(() => {});
    else await d.step(Math.floor(r() * 300));
    await Promise.all([kill9(d.A), kill9(d.B)]);
    const order = r() < 0.5 ? ['A', 'B'] : ['B', 'A'];
    notes.push(`back in order ${order}`);
    for (const w of order) { d.net.cut(d[w]); }
    d.step = Object.getPrototypeOf(d).step.bind(d);
    // one at a time: the first is alone in the room for a while
    const first = order[0], second = order[1], dead = d[second];
    const solo = async (w) => { const e = await revive(d, w); await rejoin(d, e, code); return e; };
    Object.defineProperty(d, 'all', { configurable: true, get() { return [this.A, this.B].filter((e) => !e.dead); } });
    await solo(first);
    await d.step(300);
    if (dead !== d[second]) bad.push('bench: the second game was replaced early');
    await solo(second);
    delete d.all;
    if ((await d.until(together(d), { max: LIMIT })) < 0) bad.push('not together after both came back');
    await d.step(600);
    await after(d, { A: 0, B: 0 }, b.base, bad, notes);
    const names = {};
    for (const w of ['A', 'B']) {
      const now = await snap(d[w]);
      const points = [{ name: 'joint save', s: saved[w] }, ...Object.entries(cps[w]).map(([id, s]) => ({ name: id, s }))];
      names[w] = points.filter((p) => !differs(now, p.s, { exact: false, battle: false }).length).map((p) => p.name);
      if (!names[w].length) bad.push(`${w} holds no saved state: ${show(now)}; saved ${show(saved[w])}`);
    }
    if ((await joint(d.A)) !== (await joint(d.B))) bad.push(`joint numbers ${await joint(d.A)} / ${await joint(d.B)}`);
    notes.push(`A = ${names.A.join('=')}, B = ${names.B.join('=')}`);
    return d;
  } catch (x) { await d.close(); throw x; }
}

async function tradeKillCase(states, msg, victim, r, bad, notes) {
  const d = await tradeDuo(states, [SHINY, FILLER(1)], [ZIG, FILLER(2)]);
  try {
    const cps = watchCheckpoints(d);
    await jointSave(d);
    const pids = async () => [await readMon(d.A, 0), await readMon(d.A, 1), await readMon(d.B, 0), await readMon(d.B, 1)].map((m) => `${m.pid.toString(16)}`);
    const was = await pids(), code = await lua(d.A, 'coop.client.room');
    const other = victim === 'A' ? 'B' : 'A';
    const re = new RegExp(`"t":"${msg}"`);
    // the victim dies when the message first crosses its leg, in either direction
    const up = d.net.trap(d[victim], 'up', re), down = d.net.trap(d[victim], 'down', re);
    if (!(await talk(d))) throw new Error('the trade does not start');
    let hit = false;
    await drive(d, new Map([[d.A, { menu: 0, party: [0], ask: [true] }], [d.B, { ask: [true], party: [0] }]]),
      { max: 6000, stop: () => up.hit || down.hit });
    hit = up.hit || down.hit;
    if (!hit) throw new Error(`no "${msg}" crossed ${victim}'s connection`);
    notes.push(`${victim} killed at ${msg} (${up.hit ? 'sending' : 'receiving'})`);
    const from = { A: d.A.logs.length, B: d.B.logs.length };
    await kill9(d[victim]);
    const e = await revive(d, victim);
    from[victim] = 0;
    await rejoin(d, e, code);
    if ((await d.until(together(d), { max: LIMIT })) < 0) bad.push('not together after the rejoin');
    await d.step(600);
    // the survivor's trade may still be on its screens (the scene waits for A, which a player presses)
    await drive(d, new Map([[d.A, {}], [d.B, {}]]), { max: 4000 });
    await after(d, from, new Set(), bad, notes);
    for (const w of ['A', 'B']) if (d[w].logs.slice(from[w] ?? 0).some((l) => msgRe('note.cp_load_fail').test(l))) bad.push(`${w} was told the shared save could not be loaded`);
    if (bad.length) for (const w of ['A', 'B']) notes.push(`${w} trade ${await d[w].lua(`local s = coop.client.trade.s if not s then return "none" end local y = s.y or {}
      local types = "" for k in pairs(y.wait or {}) do types = types .. k .. " " end
      return string.format("%s/%s ui=%s wait=[%s] open=%s lost=%s scene=%s cb2=%x ui_box=%d seq=%d/%s", tostring(s.kind), tostring(s.role), tostring(y.ui), types, tostring(y.open), tostring(s.lost),
        tostring(coop.client.trade.scene ~= nil), coop.client.env.mem.read32(require("data.symbols").addr.gMain + 4), coop.client.box:u8("TR_UI"), coop.client.box:u8("TR_SEQ"), tostring(y.seq))`)}`);
    const journals = await settled(d);
    if (journals[0] || journals[1]) bad.push(`trade journals still open: ${journals}`);
    const now = await pids();
    const want = [...was].sort().join(), have = [...now].sort().join();
    if (want !== have) bad.push(`Pokémon lost or doubled: before A[${was.slice(0, 2)}] B[${was.slice(2)}], after A[${now.slice(0, 2)}] B[${now.slice(2)}]`);
    else notes.push(now[0] === was[0] ? 'both back to before the trade' : 'trade kept');
    notes.push(`joint save A ${await joint(d.A)} B ${await joint(d.B)}, ${other} held on`);
    return d;
  } catch (x) { await d.close(); throw x; }
}

async function relayCase(states, r, bad, notes) {
  const d = await pair(states);
  let fresh;
  const dir = mkdtempSync(join(tmpdir(), 'relay-state-')), state = join(dir, 'rooms.json');
  try {
    await jointSave(d);
    const b = await begin(d), code = await lua(d.A, 'coop.client.room');
    d.srv.saveState(state); // as server/index.mjs does on SIGTERM, before the connections end
    await new Promise((res) => { d.srv.server.close(res); d.net.cut(d.A); d.net.cut(d.B); });
    await d.step(120);
    // an item given while there is no relay: it waits in A's copies and reaches B once
    const potions = await bagCount(d.B, ITEM.POTION);
    await d.A.lua(`return coop.client:send({ t = "gf", k = 1, i = ${ITEM.POTION}, n = 1, b = coop.client:_n() })`);
    await d.step(120);
    fresh = createServer({ log: (m) => d.serverLog.push(m), ...BENCH_RELAY });
    fresh.loadState(state);
    await new Promise((res) => fresh.server.listen(d.serverPort, '127.0.0.1', res));
    d.net.relay(fresh.server);
    if ((await d.until(together(d), { max: LIMIT })) < 0) bad.push(`not together ${LIMIT} frames after the new relay: room A ${await lua(d.A, 'coop.client.room')} B ${await lua(d.B, 'coop.client.room')}, was ${code}`);
    await after(d, b.from, b.base, bad, notes);
    const got = (await bagCount(d.B, ITEM.POTION)) - potions;
    if (got !== 1) bad.push(`B got ${got} of the 1 Potion given while the relay was down`);
    return d;
  } finally { fresh?.server.close(); rmSync(dir, { recursive: true, force: true }); }
}

export default async function (t, states) {
  const release = process.env.COOP_BENCH_HELD ? () => {} : await acquireSlots(1, { log: (m) => console.log(m) });
  try {
    for (const [i, name] of WANT.entries()) {
      const r = rng(SEED * 1009 + (CASES.indexOf(name) + 1) * 31 + i * 0);
      const bad = [], notes = [];
      const repro = `COOP_AWK=${name} COOP_AWK_SEED=${SEED}${process.env.COOP_NET ? ` COOP_NET=${process.env.COOP_NET}` : ''} node harness/run.mjs connection-awkward`;
      let d;
      try {
        const [head] = name.split('-');
        if (head === 'stall') d = await stallCase(states, name.slice(6), r, bad, notes);
        else if (head === 'warp') d = await warpCase(states, name.slice(9), r, bad, notes);
        else if (head === 'kill') d = await killBothCase(states, name.split('-')[2], r, bad, notes);
        else if (head === 'trade') d = await tradeKillCase(states, name.split('-')[2], name.split('-')[3], r, bad, notes);
        else if (head === 'relay') d = await relayCase(states, r, bad, notes);
        else throw new Error(`no such case: ${name}`);
      } catch (x) {
        bad.push(x.stack?.split('\n').slice(0, 3).join(' ') ?? `${x}`);
      } finally {
        if (d && bad.length) notes.push(`logs in ${dump(d, `awk-${name}-s${SEED}${process.env.COOP_NET ? '-net' : ''}`)}`);
        await d?.close();
      }
      t.check(`seed ${SEED} ${name}`, !bad.length, bad.length ? `${bad.join(' ;; ')} ;; ${notes.join(', ')} ;; repro: ${repro}` : notes.join(', '));
    }
  } finally { release(); }
}
