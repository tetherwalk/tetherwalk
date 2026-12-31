// SPDX-License-Identifier: GPL-3.0-or-later

// scene-fast-forward: a shared story scene runs faster only while both players chose it, and ends as when watched at x1. The bench
// does what the portal does with the client's verdict (as pair-battle-fast-forward): each game runs the extra frames its status
// line allows. The same scene five times: (1) both at ff x4 with the choice off: x1; (2) the choice on in both: x4; (3) B lets go
// halfway: x1 in both; (4) the choice on over a slow network (and the choice off over it, the control). (2)-(4) end with (1)'s shared flags and vars, bag and positions.
// Emerald: Littleroot Town's trigger (as shared-story-scenes). FireRed: Oak's trigger at Pallet Town's north exit (PLACE.scene).
// Invented setup: the Littleroot scene var written in both games (Emerald). The network's delay counts emulator frames, so
// 2400 ms here is 600 ms of the clock on the wall for games running at x4.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, bagAll, setVar } from '../lib/game.mjs';
import { PLACE, REC } from '../lib/addr.mjs';
import { netConfig } from '../lib/netsim.mjs';

export const title = 'fast-forward in a shared story scene: only when both chose it, x1 when one lets go, the same end as at x1';
export const unlocked = true;
export function skip() {
  return ['bpee', 'bpre'].includes(REC.id) ? undefined : `scene-fast-forward runs on Emerald and FireRed (the active ROM is ${REC.id})`;
}

const CHUNK = 6, FF = 4;
const SPEED = `local v = coop.client:x_view(); if not v or not v.ff then return "1" end
  return tostring(math.min(coop.client.x.o.ff, v.fm or 8))`;
const speed = async (e) => Number(await e.lua(SPEED));
const choose = (e, ff, fs) => e.lua(`coop.extras({hp=true, ff=${ff}, fs=${fs}}); return "ok"`);
const WHY = `local c, t = coop.client, {}
  for _, k in ipairs({ "sv_held", "rbf", "ls_out", "ls_in", "cancel_ls", "holding", "pb_request", "native_save", "cp_out", "cp_in",
    "cp_load_out", "cp_load_now", "cp_expect", "follow", "lead", "follow_in", "wait", "invite_in", "invite_out", "moment", "back",
    "must_reload", "peer_silent" }) do if c[k] then t[#t + 1] = k end end
  if c.pending then t[#t + 1] = "pending:" .. tostring(c.pending.cmd) end
  if c.screen.waiting then t[#t + 1] = "screen.waiting" end
  if c.screen.held then t[#t + 1] = "screen.held" end
  if c.scene and c.scene.step then t[#t + 1] = "step" end
  if not c.scene then t[#t + 1] = "no scene" end
  if not c.save:overworld() then t[#t + 1] = "not overworld" end
  return table.concat(t, "+")`;

const snap = async (e) => (await e.lua('return tostring(coop.client.snap ~= nil)')) === 'true';
const running = async (e) => (await e.r8(A.sGlobalScriptContextStatus)) !== 2;
const idle = async (e) => !(await running(e)) && (await e.r8(A.sLockFieldControls)) === 0;
const tap = async (d, e, key) => { await e.keys(KEY[key]); await d.step(4); await e.keys(0); };
const key = (e) => e.lua('local l = coop.client.screen.last; return l and l.ready and l.key or ""');
const shared = (e) => e.lua(`local c = coop.client; local pol = require("lib.flagpolicy")
  local f, v, out = c.save:flags_raw(), c.save:vars_raw(), {}
  for id = 0, pol.FLAGS_COUNT - 1 do if pol.flag(id) ~= 0 and (f:byte(id // 8 + 1) >> (id % 8)) & 1 == 1 then out[#out + 1] = id end end
  for i = 0, pol.VARS_COUNT - 1 do
    local x = v:byte(i * 2 + 1) | v:byte(i * 2 + 2) << 8
    if pol.var(i) and x ~= 0 then out[#out + 1] = "v" .. i .. "=" .. x end
  end
  return table.concat(out, ",")`);
const end_ = async (e) => ({ story: await shared(e), bag: JSON.stringify(await bagAll(e)), at: posStr(await pos(e)) });

const route = async (d, who, steps) => { for (const [dir, n] of steps) await d.walk(who, dir, n); };
async function place(d) {
  const S = PLACE.scene;
  if (S.var) { await setVar(d.A, ...S.var); await setVar(d.B, ...S.var); }
  await route(d, d.A, S.path); // the tile below the scene's
  await route(d, d.B, S.near); // B near enough for the scene to start in both
}

// One run of the scene. letGo: the frame of the pair (inside the scene) from which B no longer asks.
async function play(states, { fs, net = null, letGo = null }) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot, net });
  try {
    await d.connect(); await d.step(60);
    await place(d);
    await choose(d.A, FF, fs); await choose(d.B, FF, fs);
    await d.step(240);
    await d.walk(d.A, 'UP', 1);
    const started = await d.until(async () => (await running(d.B)) && (await running(d.A)), { max: 1200 });
    // from here the two games run at the speed each one is allowed
    const base = d.step.bind(d);
    const seen = { frames: 0, fast: 0, max: 1, why: new Set(), dropped: null, after: 1 };
    d.step = async (n) => {
      for (let left = n; left > 0; left -= CHUNK) {
        const k = Math.min(CHUNK, left);
        await base(k);
        const on = (await running(d.A)) && (await running(d.B));
        if (on && letGo !== null && seen.frames >= letGo && seen.dropped === null) { await choose(d.B, 1, fs); seen.dropped = seen.frames; }
        const a = await speed(d.A), b = await speed(d.B), both = Math.min(a, b);
        if (on) {
          seen.frames += k;
          if (both > 1) seen.fast += k; else seen.why.add(await d.A.lua(WHY));
          seen.max = Math.max(seen.max, a, b);
          // 60 frames after B let go, at any delay used here, neither runs faster
          if (seen.dropped !== null && seen.frames > seen.dropped + 180) seen.after = Math.max(seen.after, a, b);
        }
        if (both > 1) await base(k * (both - 1));
        if (a > both) await d.solo(d.A, k * (a - both));
        if (b > both) await d.solo(d.B, k * (b - both));
      }
    };
    let boxes = 0, stuck = '';
    for (let i = 0; i < 60; i++) {
      const f = await d.until(async () => {
        const ka = await key(d.A);
        return (ka !== '' && ka === (await key(d.B))) || ((await idle(d.A)) && (await idle(d.B)));
      }, { max: 1800 });
      if (f < 0) { stuck = `A ${await key(d.A) || '-'} | B ${await key(d.B) || '-'}`; break; }
      if ((await idle(d.A)) && (await idle(d.B))) {
        // a warp leaves a gap with no script before the next map's one starts: over a slow network the two agree on it first
        if ((await d.until(async () => (await running(d.A)) || (await running(d.B)), { max: 900 })) < 0) break;
        continue;
      }
      await d.step(30);
      const k = await key(d.A);
      if (k === '' || k !== (await key(d.B))) continue;
      await tap(d, boxes % 2 === 0 ? d.A : d.B, 'A');
      boxes++;
      await d.until(async () => (await key(boxes % 2 === 0 ? d.A : d.B)) !== k, { max: 240 });
    }
    d.step = base;
    // both still ask for FF: how many of the games' frames until both have it again, and whether either still keeps the state from
    // before the scene (it holds x1 for SCENE_KEEP, 1800 frames, when the other never says its copy is over)
    let back = null, kept = false;
    if (letGo === null && !stuck) {
      back = await d.until(async () => (await speed(d.A)) === FF && (await speed(d.B)) === FF, { max: 2400 });
      kept = (await snap(d.A)) || (await snap(d.B));
    }
    await choose(d.A, 1, fs); await choose(d.B, 1, fs);
    await d.step(300);
    const free = (await idle(d.A)) && (await idle(d.B));
    return { started, boxes, stuck, free, back, kept, ...seen, why: [...seen.why].join(' | '), A: await end_(d.A), B: await end_(d.B), diag: await d.diag() };
  } finally { await d.close(); }
}

const said = (r) => `started ${r.started}, ${r.boxes} boxes, ${r.frames} frames of the scene, ${r.fast} faster (max x${r.max})`
  + `${r.stuck ? `, stuck ${r.stuck}` : ''}; A ${r.A.at}, B ${r.B.at}; x1 while: ${r.why || '-'}`;
const differs = (r, w) => ['A', 'B'].flatMap((p) => ['story', 'bag', 'at'].filter((k) => r[p][k] !== w[p][k]).map((k) => `${p} ${k}: ${w[p][k]} -> ${r[p][k]}`)).join(' / ');
const done = (r) => r.started >= 0 && r.free && !r.stuck && r.boxes >= 1;

export default async function (t, states) {
  const watched = await play(states, { fs: false });
  t.check('(1) the choice off, both at ff x4: the scene runs at x1 from end to end', done(watched) && watched.max === 1, said(watched));
  // 60 frames are a second
  const soon = (r, max) => r.back >= 0 && r.back <= max && !r.kept;
  const after = (r) => `both at x${FF} again ${r.back} frames after the last box, a kept state left: ${r.kept}`;
  t.check('(1) after the scene the speed asked for is back within a second', soon(watched, 60), after(watched));
  const fast = await play(states, { fs: true });
  t.check('(2) after the scene the speed asked for is back within a second', soon(fast, 60), after(fast));
  t.check('(2) the choice on in both: the scene runs at x4', done(fast) && fast.max === FF && fast.fast * 2 > fast.frames, said(fast));
  t.check('(2) and ends as when watched: flags and vars, bag, positions', !differs(fast, watched), differs(fast, watched) || 'the same');
  const half = await play(states, { fs: true, letGo: Math.floor(fast.frames / 2) });
  t.check('(3) B lets go halfway: faster before, x1 in both after', done(half) && half.max === FF && half.dropped !== null && half.after === 1,
    `${said(half)}; let go at ${half.dropped}, after it x${half.after}`);
  t.check('(3) and ends as when watched', !differs(half, watched), differs(half, watched) || 'the same');
  const net = () => netConfig({ COOP_NET: '2400/80', COOP_NET_SEED: '1' });
  const control = await play(states, { fs: false, net: net() });
  t.check('(4) control: over 600 ms of delay at x1 the scene ends as without delay', done(control) && control.max === 1 && !differs(control, watched),
    `${said(control)}; ${differs(control, watched) || 'the same'}`);
  const slow = await play(states, { fs: true, net: net() });
  // the other's word takes the network's 600 ms (144 frames of the games) on top
  t.check('(4) over 600 ms of delay the speed is back a second after the other is heard', soon(slow, 204), after(slow));
  t.check('(4) the choice on over 600 ms of delay: the scene runs faster and ends', done(slow) && slow.max === FF && slow.fast > 0, said(slow));
  t.check('(4) and ends as when watched', !differs(slow, watched), differs(slow, watched) || 'the same');
}
