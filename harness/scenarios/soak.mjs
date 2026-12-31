// SPDX-License-Identifier: GPL-3.0-or-later

import { spawn } from 'node:child_process';
import { appendFileSync, readFileSync, readdirSync, statSync, writeFileSync } from 'node:fs';
import { createServer as tcpServer } from 'node:net';
import { loadavg } from 'node:os';
import { join } from 'node:path';
import { Duo } from '../lib/duo.mjs';
import { KEY, LOCAL, ROOT } from '../lib/emu.mjs';
import { pos, posStr, givePokemon, setVar, setFlag } from '../lib/game.mjs';
import { story, sharedDiff, luaErrors } from '../lib/invariants.mjs';
import { teleport } from '../lib/story-case.mjs';
import { PLACE, REC } from '../lib/addr.mjs';
import { trackChild } from '../lib/benchlock.mjs';
import { loadGame } from '../../tools/story-lib.mjs';
import { freeBoth } from './input-chaos.mjs';
import { route101Done, encounter, runBy } from './wild-pair-battle.mjs';
import { pairState, waitTurn, fightToEnd, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { travel } from './leash-radius-stop.mjs';
import { holdUntilMap, same } from './leash-doors.mjs';
import { saveFromMenu, synced, lua } from './joint-save.mjs';

export const title = 'soak: hours of game time of one pair: flat memory and cost per frame, no shared difference, no error';
export const unlocked = true;

const SECS = Number(process.env.COOP_SOAK_SECS ?? 300), SEED = Number(process.env.COOP_SOAK_SEED ?? 1);
const EVERY = Math.round(Number(process.env.COOP_SOAK_EVERY ?? 1) * 3600); // frames
const WARMUP = 0.25;
const FLOOR = { heapA: 128, heapB: 128, rssA: 4096, rssB: 4096, rssRelay: 16384 };
const PALLET_OAK_VAR = 0x50; // as in input-chaos: the opening story of FireRed-based games, settled

const rng = (seed) => { let s = seed >>> 0; return () => { s = (s + 0x6D2B79F5) >>> 0; let t = s; t = Math.imul(t ^ (t >>> 15), t | 1); t ^= t + Math.imul(t ^ (t >>> 7), t | 61); return ((t ^ (t >>> 14)) >>> 0) / 4294967296; }; };

const freePort = () => new Promise((res) => { const s = tcpServer(); s.listen(0, '127.0.0.1', () => { const p = s.address().port; s.close(() => res(p)); }); });
async function startRelay(log) {
  const port = await freePort();
  const proc = trackChild(spawn(process.execPath, [join(ROOT, 'server', 'index.mjs'), String(port)], { env: { ...process.env, HOST: '127.0.0.1', VOICE: 'off' }, stdio: ['ignore', 'pipe', 'pipe'] }));
  writeFileSync(log, '');
  await new Promise((res, rej) => {
    const on = (b) => { appendFileSync(log, b); if (/listening on/.test(b)) res(); };
    proc.stdout.on('data', on); proc.stderr.on('data', on);
    proc.on('exit', (c) => rej(new Error(`the relay ended (code ${c})`)));
  });
  return { proc, port };
}

// resident plus swapped: on a loaded machine the pages swapped out would read as memory given back
const rssKB = (pid) => { const s = readFileSync(`/proc/${pid}/status`, 'utf8'); return ['VmRSS', 'VmSwap'].reduce((n, k) => n + Number(new RegExp(`${k}:\\s+(\\d+)`).exec(s)?.[1] ?? 0), 0); };
// user + system time of a process in ms (proc(5): fields 14 and 15, in ticks of 10 ms)
const cpuMs = (pid) => { const s = readFileSync(`/proc/${pid}/stat`, 'utf8'); const f = s.slice(s.lastIndexOf(')') + 2).split(' '); return (Number(f[11]) + Number(f[12])) * 10; };
const du = (dir) => { let files = 0, bytes = 0; try { for (const n of readdirSync(dir, { recursive: true })) { const s = statSync(join(dir, String(n))); if (s.isFile()) { files++; bytes += s.size; } } } catch { /* no such folder yet */ } return { files, bytes }; };

// The bench's own evals stay behind: mGBA's engine keeps a reference in the registry to every chunk it loads and never releases it
// (about 1 KB each), so they are dropped before the heap is read. What the game's scripts loaded stays.
// They are known by the name the host loads them under ("*eval", harness/host/coophost.c, which mGBA hands to Lua as "=eval"). The one
// that is running is always there, so finding none means the name changed and the heap would grow with the bench's own evals.
const HEAP = `local r = debug.getregistry()
local dead = {}
for k, v in next, r do
  if type(k) == 'number' and type(v) == 'function' and debug.getinfo(v, 'S').source == '=eval' then dead[#dead + 1] = k end
end
if not dead[1] then error('no eval of the bench found to drop: is its chunk still named =eval?') end
for _, k in ipairs(dead) do r[k] = nil end
dead = nil
collectgarbage('collect'); collectgarbage('collect')
return string.format('%.1f', collectgarbage('count'))`;
// where the heap is: everything reachable from the registry (globals, loaded modules, upvalues, metatables), weighed (a table 1 plus
// its entries, a function 1, a string its bytes) and added up under the first five keys of the path that reaches it, "weight path" lines
const CENSUS = `local seen, sum = {}, {}
local queue, head = { { debug.getregistry(), 'R', 1 } }, 1
local function add(v, path, depth, key)
  local kind = type(v)
  if kind == 'string' then sum[path] = (sum[path] or 0) + #v; return end
  if kind ~= 'table' and kind ~= 'function' or seen[v] then return end
  seen[v] = true
  if depth < 5 then
    path = path .. '.' .. (type(key) == 'number' and '#' or (tostring(key):sub(1, 40):gsub('[%c|]', '?')))
    depth = depth + 1
  end
  queue[#queue + 1] = { v, path, depth }
end
seen[seen], seen[sum], seen[queue] = true, true, true
while head <= #queue do
  local v, path, depth = table.unpack(queue[head])
  queue[head] = false
  head = head + 1
  local n = 1
  if type(v) == 'table' then
    for k, x in next, v do
      n = n + 1
      add(k, path, depth, '(key)')
      add(x, path, depth, k)
    end
    add(debug.getmetatable(v), path, depth, '(meta)')
  else
    for i = 1, 255 do
      local name, x = debug.getupvalue(v, i)
      if not name then break end
      add(x, path, depth, name)
    end
  end
  sum[path] = (sum[path] or 0) + n
end
local out = {}
for path, w in pairs(sum) do out[#out + 1] = w .. ' ' .. path end
return table.concat(out, '|')`;

// least squares of y over x: the slope and the standard deviation around the line
function fit(xs, ys) {
  const n = xs.length, mx = xs.reduce((a, b) => a + b, 0) / n, my = ys.reduce((a, b) => a + b, 0) / n;
  let sxy = 0, sxx = 0;
  for (let i = 0; i < n; i++) { sxy += (xs[i] - mx) * (ys[i] - my); sxx += (xs[i] - mx) ** 2; }
  const slope = sxx ? sxy / sxx : 0;
  const sd = Math.sqrt(ys.reduce((a, y, i) => a + (y - my - slope * (xs[i] - mx)) ** 2, 0) / Math.max(1, n - 2));
  return { slope, sd };
}
const mean = (a) => a.reduce((x, y) => x + y, 0) / Math.max(1, a.length);

export default async function (t, states) {
  const g = loadGame(REC.id);
  const out = (n) => join(LOCAL, n);
  const relay = process.env.COOP_SOAK_RELAY === 'inproc' || process.env.COOP_SERVER ? null : await startRelay(out('soak-relay.log'));
  if (relay) process.env.COOP_SERVER = `127.0.0.1:${relay.port}`;
  let d;
  try {
    d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  } finally { if (relay) delete process.env.COOP_SERVER; }
  d.quiet = true;
  // A relay outside this process cannot be drained: the legs are pumped by a timer, as on a host without byte counts. The emulators
  // forget the network too: a press of one of them would close its gate (Duo.solo), which without settle nothing opens again
  if (relay) {
    d.settles = false; d.net.queue = false; d.net.duo = null; d.net.release();
    for (const e of d.all) e.net = null;
    d.pumper = setInterval(() => d.net.pump(), 1);
  }

  // messages (lines) and bytes each game sends to the relay ("up") and gets from it
  const traffic = { upMsgs: 0, upBytes: 0, downMsgs: 0, downBytes: 0 };
  const data = d.net.data.bind(d.net);
  d.net.data = (emu, leg, buf) => {
    traffic[`${leg.dir}Bytes`] += buf.length;
    for (let i = buf.indexOf(10); i >= 0; i = buf.indexOf(10, i + 1)) traffic[`${leg.dir}Msgs`]++;
    return data(emu, leg, buf);
  };
  // the bench's own memory of closed connections, dropped after a cut: it is not the product's, and pump() walks it every chunk
  const prune = () => {
    for (const m of d.net.byEmu.values()) for (let i = m.socks.length - 2; i >= 0; i -= 2) {
      if (!(m.socks[i].destroyed && m.socks[i + 1].destroyed)) continue;
      d.net.gameSock.delete(m.socks[i]._port);
      m.socks.splice(i, 2); m.legs.splice(i, 2);
    }
    d.net.socks = [...d.net.byEmu.values()].flatMap((m) => m.socks); d.net.legs = [...d.net.byEmu.values()].flatMap((m) => m.legs);
  };

  const emus = [d.A, d.B], fails = [], samples = [];
  const logBytes = { A: 0, B: 0 }, census = new Map();
  // the mod's log lines leave the bench's memory for a file; the Lua errors among them are counted first
  const drain = () => {
    for (const e of emus) {
      for (const x of luaErrors(e)) if (fails.length < 20) fails.push(`LUA_ERROR ${e.name}: ${x.slice(0, 200)}`);
      const text = e.logs.filter((x) => !x.startsWith('__EVAL__')).map((x) => `${x}\n`).join('');
      e.logs.length = 0;
      logBytes[e.name] += Buffer.byteLength(text);
      appendFileSync(out(`soak-mod-${e.name}.log`), text);
    }
  };
  const give = async () => { for (const e of emus) await givePokemon(e, { level: 40, exp: 64000, hp: 120, stat: 80, moves: [[GROWL, 40], [TACKLE, 35]] }); };
  const role = (e) => lua(e, 'coop.client.trade.s and coop.client.trade.s.role');
  const where = async () => `A ${posStr(await pos(d.A))} B ${posStr(await pos(d.B))} frame ${d.A.frame}`;

  try {
    for (const e of emus) writeFileSync(out(`soak-mod-${e.name}.log`), '');
    writeFileSync(out('soak-heap.txt'), '');
    await give();
    for (const e of emus) await route101Done(e);
    if (PLACE.lab) for (const e of emus) { await setVar(e, PALLET_OAK_VAR, 1); await setVar(e, PLACE.lab.scene, PLACE.lab.beaten); await setFlag(e, PLACE.lab.beatenFlag); }
    if (!PLACE.lab && PLACE.grass.done) for (const e of emus) await setFlag(e, 0x2bc);
    await d.connect(); await d.step(120);

    const home = await pos(d.A), [dx, dy] = PLACE.door;
    const count = { cycles: 0, walks: 0, strays: 0, doors: 0, saves: 0, cuts: 0, fights: 0, runs: 0 };
    let mark = { frame: d.A.frame, wall: performance.now(), cpu: emus.map((e) => cpuMs(e.proc.pid)), relayCpu: relay ? cpuMs(relay.proc.pid) : 0, traffic: { ...traffic } };

    const columns = ['cycle', 'gameMin', 'wallS', 'load', 'heapA', 'heapB', 'rssA', 'rssB', 'rssRelay', 'rssBench', 'wallPer1k', 'cpuA', 'cpuB', 'cpuRelay', 'upMsgS', 'downMsgS', 'upKBs', 'downKBs', 'logA', 'logB', 'relayLog', 'cpFiles', 'cpKB', 'diffs', 'fails'];
    writeFileSync(out('soak.tsv'), `${columns.join('\t')}\n`);
    console.log(`    ${columns.join(' ')}`);
    const start = performance.now();

    const sample = async () => {
      const frames = d.A.frame - mark.frame, wall = performance.now() - mark.wall, k = 1000 / Math.max(1, frames), gameS = Math.max(1, frames) / 60;
      const cpu = emus.map((e, i) => (cpuMs(e.proc.pid) - mark.cpu[i]) * k);
      const relayCpu = relay ? (cpuMs(relay.proc.pid) - mark.relayCpu) * k : 0;
      const rate = (key) => (traffic[key] - mark.traffic[key]) / gameS;
      if (!(await freeBoth(d))) throw new Error(`NOT_FREE before a sample: ${await where()}`);
      await d.step(600);
      const diff = sharedDiff(g, await story(d.A), await story(d.B));
      if (diff.length) fails.push(`DIFF at cycle ${count.cycles}: ${diff.slice(0, 8).join(' ')}`);
      const heap = [];
      for (const e of emus) heap.push(Number(await e.lua(HEAP)));
      for (const e of emus) {
        const now = new Map(String(await e.lua(CENSUS)).split('|').map((l) => [l.slice(l.indexOf(' ') + 1), Number(l.split(' ')[0])]));
        const first = census.get(e) ?? census.set(e, now).get(e);
        const grown = [...now].map(([p, w]) => [w - (first.get(p) ?? 0), w, p]).filter((r) => r[0] > 0).sort((x, y) => y[0] - x[0]);
        appendFileSync(out('soak-heap.txt'), `cycle ${count.cycles} ${e.name}: grown since the first sample: ${grown.slice(0, 15).map((r) => `+${r[0]} (${r[1]}) ${r[2]}`).join(' | ')}\n`);
      }
      drain();
      const cp = emus.map((e) => du(join(e.dir, 'cp')));
      const s = {
        cycle: count.cycles, gameMin: d.A.frame / 3600, wallS: (performance.now() - start) / 1000, load: loadavg()[0],
        heapA: heap[0], heapB: heap[1], rssA: rssKB(d.A.proc.pid), rssB: rssKB(d.B.proc.pid), rssRelay: relay ? rssKB(relay.proc.pid) : 0, rssBench: rssKB(process.pid),
        wallPer1k: wall * k / 1000, cpuA: cpu[0], cpuB: cpu[1], cpuRelay: relayCpu,
        upMsgS: rate('upMsgs'), downMsgS: rate('downMsgs'), upKBs: rate('upBytes') / 1024, downKBs: rate('downBytes') / 1024,
        logA: logBytes.A, logB: logBytes.B, relayLog: relay ? statSync(out('soak-relay.log')).size : 0,
        cpFiles: cp[0].files + cp[1].files, cpKB: Math.round((cp[0].bytes + cp[1].bytes) / 1024), diffs: diff.length, fails: fails.length,
      };
      samples.push(s);
      const row = columns.map((c) => (Number.isInteger(s[c]) ? s[c] : s[c].toFixed(2)));
      appendFileSync(out('soak.tsv'), `${row.join('\t')}\n`);
      console.log(`    ${row.join(' ')}`);
      mark = { frame: d.A.frame, wall: performance.now(), cpu: emus.map((e) => cpuMs(e.proc.pid)), relayCpu: relay ? cpuMs(relay.proc.pid) : 0, traffic: { ...traffic } };
    };

    const step = async (name, ok) => { if (!ok) throw new Error(`${name}: ${await where()}`); };
    let broken = 0;
    while ((performance.now() - start) / 1000 < SECS && broken < 3 && !d.A.crashed && !d.B.crashed) {
      const n = ++count.cycles, r = rng(SEED * 100003 + n), between = (lo, hi) => lo + Math.floor(r() * (hi - lo + 1));
      const [first, second] = r() < 0.5 ? [d.A, d.B] : [d.B, d.A];
      let stage = 'town';
      try {
        await give(); // full HP and PP: the party of hour five is the party of minute one
        await step('not free', await freeBoth(d));
        await teleport(d, d.B, home.group, home.map, dx + 2, dy + 1);
        await teleport(d, d.A, home.group, home.map, dx, dy);
        stage = 'walk';
        for (let i = 0, legs = between(2, 4); i < legs; i++) {
          // apart: each to a tile of its own side of the door; together: side by side again. A tile the map refuses is skipped
          count.walks += Number(await travel(d, d.A, dx - between(1, 5), dy + between(0, 4), { max: 40 }));
          await travel(d, d.B, dx + between(1, 6), dy + between(0, 4), { max: 40 });
          await travel(d, d.A, dx, dy + 1, { max: 40 });
          await travel(d, d.B, dx + 1, dy + 1, { max: 40 });
        }
        stage = 'door';
        // a leg's way may cross a doorstep and take a player inside: back to the town before the door of this cycle
        for (const [e, x] of [[d.A, dx], [d.B, dx + 2]]) {
          const at = await pos(e);
          if (at.group === home.group && at.map === home.map) continue;
          await step('not free after wandering indoors', await freeBoth(d));
          await teleport(d, e, home.group, home.map, x, dy + 1);
          count.strays++;
        }
        await step('no way to the door', await travel(d, first, dx, dy));
        await step('the door does not open', await holdUntilMap(d, first, 'UP'));
        await d.step(between(60, 180));
        await step('the door after entering', await freeBoth(d));
        if (!same(await pos(first), home)) await step('no way out of the house', await holdUntilMap(d, first, 'DOWN'));
        await d.step(60);
        await step('back in town', (await freeBoth(d)) && same(await pos(first), home));
        count.doors++;
        stage = 'checkpoint';
        if (!same(await pos(second), home)) await teleport(d, second, home.group, home.map, dx + 2, dy + 1);
        const saved = await saveFromMenu(d, first);
        await step(`joint checkpoint (${JSON.stringify(saved)})`, saved.asked && saved.frames >= 0);
        count.saves++;
        stage = 'cut';
        await step('not together before the cut', (await d.until(() => synced(d), { max: 600 })) >= 0);
        await first.keys(KEY.LEFT);
        await d.step(between(4, 20));
        d.net.cut(second);
        const paused = await d.until(async () => (await role(first)) === 'W', { max: 600 });
        await first.keys(0);
        await step('no pause after the cut', paused >= 0);
        const back = await d.until(async () => (await synced(d)) && (await role(d.A)) === 'nil' && (await role(d.B)) === 'nil', { max: 3600 });
        await step('no resume after the cut', back >= 0);
        prune();
        count.cuts++;
        stage = 'battle';
        await step('not free before the battle', await freeBoth(d));
        const G = PLACE.grass;
        await teleport(d, d.B, G.group, G.map, G.x - 1, G.y);
        await teleport(d, d.A, G.group, G.map, G.x, G.y);
        await d.step(60);
        await step('no encounter', (await encounter(d, d.A)) >= 0);
        await step('no pair battle turn', await waitTurn(d));
        if (n % 2) { await step('running did not end the battle', (await runBy(d, d.A, 0)) >= 0); count.runs++; }
        else { await step('fighting did not end the battle', (await fightToEnd(d)) < 1500); count.fights++; }
        await step('the battle is still on', (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil');
        stage = 'sample';
        drain();
        if (d.A.frame - mark.frame >= EVERY) await sample();
      } catch (e) {
        broken++;
        fails.push(`cycle ${n} ${stage}: ${e.message.slice(0, 300)}`);
        console.log(`    FAILED cycle ${n} ${stage}: ${e.message.slice(0, 600)}`);
        drain();
        await Promise.all(emus.map((em) => em.keys(0).catch(() => {})));
        if (!(await freeBoth(d).catch(() => false))) break;
      }
      if (fails.length >= 20) break;
    }
    if (!d.A.crashed && !d.B.crashed && d.A.frame > mark.frame) await sample().catch((e) => fails.push(`last sample: ${e.message.slice(0, 200)}`));
    drain();

    t.note(`seed ${SEED}, net ${process.env.COOP_NET ?? '0'}: ${count.cycles} cycles, ${(d.A.frame / 216000).toFixed(2)} h of game time in ${((performance.now() - start) / 1000).toFixed(0)} s; ${count.doors} doors, ${count.saves} checkpoints, ${count.cuts} cuts, ${count.fights} battles won and ${count.runs} run from, ${count.walks} walks apart, ${count.strays} strays brought back; samples in ${out('soak.tsv')}`);
    t.check('every step of the loop worked and no Lua error, crash or shared difference', fails.length === 0 && !d.A.crashed && !d.B.crashed,
      `${fails.slice(0, 6).join(' | ')}${d.A.crashed || d.B.crashed ? ' GAME_CRASH' : ''} | repro: COOP_SOAK_SEED=${SEED} COOP_SOAK_SECS=${SECS} node harness/run.mjs soak`);
    const measured = samples.slice(Math.ceil(samples.length * WARMUP));
    if (measured.length < 4) { t.check('enough samples for a trend', false, `${measured.length} after the warm-up; raise COOP_SOAK_SECS or lower COOP_SOAK_EVERY`); return; }
    const hours = measured.map((s) => s.gameMin / 60), span = hours.at(-1) - hours[0];
    for (const [key, floor] of Object.entries(FLOOR)) {
      if (key === 'rssRelay' && !relay) continue;
      const { slope, sd } = fit(hours, measured.map((s) => s[key]));
      const limit = Math.max(floor, 3 * sd);
      t.check(`${key} stays flat: ${slope.toFixed(1)} KB per game hour over ${span.toFixed(2)} h (${(slope * span).toFixed(0)} KB, limit ${limit.toFixed(0)}, noise ${sd.toFixed(0)}; ${measured[0][key]} -> ${measured.at(-1)[key]})`, slope * span <= limit);
    }
    // the cost of a frame: CPU time of the two emulators, first quarter against last (CPU time, not wall time: waiting for a core is not counted)
    const q = Math.max(1, Math.floor(measured.length / 4)), cost = (l) => mean(l.map((s) => s.cpuA + s.cpuB));
    const early = cost(measured.slice(0, q)), late = cost(measured.slice(-q));
    t.check(`CPU per 1000 frames does not grow: ${early.toFixed(0)} ms -> ${late.toFixed(0)} ms (load ${mean(measured.slice(0, q).map((s) => s.load)).toFixed(1)} -> ${mean(measured.slice(-q).map((s) => s.load)).toFixed(1)}), limit x1.3`, late <= early * 1.3);
  } finally {
    await d.close();
    relay?.proc.kill();
  }
}
