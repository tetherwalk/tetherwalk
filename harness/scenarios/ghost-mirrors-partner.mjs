// SPDX-License-Identifier: GPL-3.0-or-later

// ghost-mirrors-partner: the partner's ghost does what the partner really does.
// A moves and B's ghost of A is sampled every frame (the Duo advances one frame at a time). A step's lag is the frames from A's
// tile changing (the game moves it the frame a step starts) to the ghost's tile changing to the same one; the gap is the
// largest tile distance between the two on any frame. (1) Walking and running on the home town's longest free line. (2) The
// Mach Bike (gPlayerAvatar.flags 0x02 staged: the bench has no bike in a fresh game, as partner-avatar-state): 10 tiles back and forth, the
// ghost never warped (no WARP command in B, never more than 1 tile in a frame). (3) Surfing (flags 0x08 staged): B's ghost
// carries the game's own surf blob (a sprite running UpdateSurfBlobFieldEffect on the ghost's object) and the surfing pose, and
// the blob goes when A is back on foot. (4) A ledge jump: the town has no ledge, so A's own object is given the jump the game
// starts on a ledge (the 2-tile JUMP_2 held movement, as ObjectEventSetHeldMovement sets it); the ghost runs the same action.
// GHOST_MIRRORS_PARTNER_DEBUG=1 prints every frame of the segments. Prints the measured lag per segment; the notes of the phase hold the numbers before and after per ROM.
export const unlocked = true;
import { Duo, NET_SLACK } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, K, REC, flagId } from '../lib/addr.mjs';
import { setFlag, holdFrames } from '../lib/game.mjs';

export const title = 'the ghost replays the partner\'s steps: walk/run lag, the Mach Bike, the surf blob, a ledge jump (OV1)';

const DIRS = [['DOWN', 0, 1], ['UP', 0, -1], ['LEFT', -1, 0], ['RIGHT', 1, 0]]; // game dirs 1-4
const OPP = { DOWN: 'UP', UP: 'DOWN', LEFT: 'RIGHT', RIGHT: 'LEFT' };
// with a simulated network (COOP_NET) a message may be held NET_SLACK frames more, and the ghost may be a tile further behind
const LAG = 3 + NET_SLACK, GAP = NET_SLACK ? 2 : 1;
// running covers a tile in 8 frames (walking 16): a 400 ms stall (24 frames) leaves the ghost up to 3 tiles behind with nothing
// the ghost could do about it, the steps have not arrived. Measured at 80/30 seed 1: gap 3; allowed 4 (one tile of margin)
const RUN_GAP = NET_SLACK ? 4 : 1;
const BASE = K.RUN_DOWN - K.WALK_DOWN === 13 ? K.WALK_DOWN - 8 : null; // this game's movement ids = Emerald's + BASE
const JUMP_2 = 0x0C;

// one frame's view: A's player tile, B's ghost of A (tile, movement action, object index, graphics info pointer)
const sample = async (d) => {
  const [a, b] = await Promise.all([
    d.A.lua('local s = coop.client.save; local p = s:object(s:player_object_id()); return p.x .. "," .. p.y'),
    d.B.lua(`local c = coop.client; local s = c.save; if not c.obj_id then return "none" end
      local o = s:object(c.obj_id); local at = s:object_addr(c.obj_id)
      return o.x .. "," .. o.y .. "," .. emu:read8(at + 0x1C) .. "," .. c.obj_id .. "," .. tostring(c.ghost_var)`),
  ]);
  const [ax, ay] = a.split(',').map(Number);
  if (b === 'none') return { ax, ay, g: null };
  const [gx, gy, act, id, v] = b.split(',');
  return { ax, ay, g: { x: Number(gx), y: Number(gy), act: Number(act), id: Number(id), v } };
};

// runs `frames` frames one at a time; keys(i) gives A's keys on frame i
async function track(d, frames, keys) {
  const out = [];
  let held = -1;
  for (let i = 0; i < frames; i++) {
    const k = keys(i);
    if (k !== held) { await d.A.keys(k); held = k; }
    await d.step(1);
    out.push(await sample(d));
    if (process.env.GHOST_MIRRORS_PARTNER_DEBUG) {
      const x = out.at(-1);
      const a = await d.A.lua('local s = coop.client.save; local i = s:player_object_id(); local at = s:object_addr(i); return emu:read8(at + 0x1C) .. "/" .. emu:read8(at)');
      const b = await d.B.lua('local c = coop.client; return tostring(c.box:u8("GQ1")) .. " q" .. tostring(c.steps and #c.steps) .. " r" .. tostring(c.replaying) .. " f" .. (c.obj_id and emu:read8(c.save:object_addr(c.obj_id)) or -1)');
      console.log(`    f${i} A(${x.ax},${x.ay}) act/fl ${a}  ghost(${x.g?.x},${x.g?.y}) act ${x.g?.act}  ${b}`);
    }
  }
  await d.A.keys(0);
  return out;
}

// lag of each tile A entered (frames until the ghost's tile is the same), the largest gap, the ghost's largest jump in one frame
function measure(s) {
  const lags = [];
  let gap = 0, jump = 0, lost = 0;
  for (let i = 1; i < s.length; i++) {
    const p = s[i], q = s[i - 1];
    if (!p.g) { lost++; continue; }
    gap = Math.max(gap, Math.abs(p.ax - p.g.x) + Math.abs(p.ay - p.g.y));
    if (q.g) jump = Math.max(jump, Math.abs(p.g.x - q.g.x) + Math.abs(p.g.y - q.g.y));
    if (p.ax === q.ax && p.ay === q.ay) continue;
    let j = i;
    while (j < s.length && !(s[j].g && s[j].g.x === p.ax && s[j].g.y === p.ay)) j++;
    lags.push(j < s.length ? j - i : Infinity);
  }
  const moved = s.length ? Math.abs(s.at(-1).ax - s[0].ax) + Math.abs(s.at(-1).ay - s[0].ay) : 0;
  return { lags, max: lags.length ? Math.max(...lags) : NaN, gap, jump, lost, steps: lags.length, moved };
}
const fmt = (m) => `${m.steps} tiles, lag max ${m.max} (${m.lags.join(' ')}), gap ${m.gap}, ghost moved at most ${m.jump} in a frame${m.lost ? `, no ghost on ${m.lost} frames` : ''}`;

// the longest free line from A's tile (inside the map, the live grid's collision: lib/follow.lua): [dir name, tiles]
async function freeLine(d) {
  const s = await d.A.lua(`local f = require("lib.follow"); local s = coop.client.save; local p = s:object(s:player_object_id())
    local out = {}
    for _, v in ipairs({ { 0, 1 }, { 0, -1 }, { -1, 0 }, { 1, 0 } }) do
      local n = 0
      while n < 8 and f.in_map(s.mem, ${A.gMapHeader}, p.x + v[1] * (n + 1), p.y + v[2] * (n + 1))
        and f.walkable(s.mem, p.x + v[1] * (n + 1), p.y + v[2] * (n + 1)) do n = n + 1 end
      out[#out + 1] = n
    end
    return table.concat(out, ",")`);
  const n = s.split(',').map(Number);
  let best = 0;
  for (let i = 1; i < 4; i++) if (n[i] > n[best]) best = i;
  return [DIRS[best][0], n[best], best + 1];
}

// B's commands to its ghost, counted by kind (lib/mailbox.lua CMD) from now on
const countCmds = (e) => e.lua(`local c = coop.client; c._p397 = {}; local box = c.box
  if not box._p397_send then box._p397_send = box.send end
  box.send = function(b, cmd) c._p397[cmd.cmd] = (c._p397[cmd.cmd] or 0) + 1; return b._p397_send(b, cmd) end`);
const cmdCount = async (e, name) => Number(await e.lua(`return coop.client._p397[require("lib.mailbox").CMD.${name}] or 0`));

// B's sprites running the surf blob's callback on the ghost's object: their count (and the ghost's info is the surfing one)
const blobs = (e) => e.lua(`local c = coop.client; local a = ${A.UpdateSurfBlobFieldEffect ?? 'nil'}
  if not a or not c.obj_id then return "-1" end
  local n = 0
  for i = 0, 63 do
    local at = ${A.gSprites} + i * 0x44
    if emu:read8(at + 0x3E) & 1 == 1 and emu:read32(at + 0x1C) == a | 1 and emu:read16(at + 0x32) == c.obj_id then n = n + 1 end
  end
  return tostring(n)`).then(Number);

async function settleGhost(d, max = 240) {
  return d.until(async () => { const s = await sample(d); return s.g && s.g.x === s.ax && s.g.y === s.ay; }, { max });
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await d.step(120);
    // B steps aside so that its own ghost in A's game is not on A's line
    const [dir, n, gdir] = await freeLine(d);
    await d.walk(d.B, OPP[dir], 1);
    await d.step(30);
    t.check('B has a ghost of A on A\'s tile', (await settleGhost(d)) >= 0, JSON.stringify(await sample(d)));
    if (BASE === null) t.note(`${REC.id}: the movement ids are neither Emerald's nor FireRed's numbering: no step is replayed`);
    d.chunk = 1;
    await countCmds(d.B);
    const tiles = Math.min(n, 6);
    t.note(`A's line: ${tiles} tiles ${dir}`);

    // (1) walking there and back, then running
    const walk = measure(await track(d, holdFrames(tiles) + 30, (i) => (i < holdFrames(tiles) ? KEY[dir] : 0)));
    const back = measure(await track(d, holdFrames(tiles) + 30, (i) => (i < holdFrames(tiles) ? KEY[OPP[dir]] : 0)));
    t.check(`walking: lag at most ${LAG} frames, gap at most ${GAP} tile`, walk.steps >= tiles - 1 && walk.max <= LAG && walk.gap <= GAP && back.max <= LAG && back.gap <= GAP, `${fmt(walk)}; back ${fmt(back)}`);
    // the Running Shoes: B held runs (a CFRU game runs by default once its flag is set, and B there is not the run button)
    await setFlag(d.A, flagId('FLAG_SYS_B_DASH'));
    const RUN = KEY.B;
    const runF = tiles * 8 + 4;
    const run = measure(await track(d, runF + 30, (i) => (i < runF ? KEY[dir] | RUN : 0)));
    const runBack = measure(await track(d, runF + 30, (i) => (i < runF ? KEY[OPP[dir]] | RUN : 0)));
    t.check(`running: lag at most ${LAG} frames, gap at most ${RUN_GAP} tile`, run.steps >= 1 && run.max <= LAG && run.gap <= RUN_GAP && runBack.max <= LAG && runBack.gap <= RUN_GAP, `${fmt(run)}; back ${fmt(runBack)}`);
    await settleGhost(d);

    // (2) the Mach Bike, 10 tiles or more back and forth
    await d.A.w8(A.gPlayerAvatar, 0x02);
    await d.step(90);
    await settleGhost(d);
    const warps0 = await cmdCount(d.B, 'WARP'), spawns0 = await cmdCount(d.B, 'SPAWN');
    const bike = [];
    let travelled = 0;
    for (let leg = 0; leg < 6 && travelled < 10; leg++) {
      const k = leg % 2 ? KEY[OPP[dir]] : KEY[dir];
      const s = await track(d, tiles * 10 + 20, (i) => (i < tiles * 10 ? k : 0));
      const m = measure(s);
      travelled += m.steps;
      bike.push(m);
    }
    const warps = (await cmdCount(d.B, 'WARP')) - warps0, spawns = (await cmdCount(d.B, 'SPAWN')) - spawns0;
    const bmax = Math.max(...bike.map((m) => m.max)), bgap = Math.max(...bike.map((m) => m.gap)), bjump = Math.max(...bike.map((m) => m.jump));
    t.check('Mach Bike: 10 tiles with no WARP (the ghost moves a tile at a time, never made again)', travelled >= 10 && warps === 0 && spawns === 0 && bjump <= 1,
      `${travelled} tiles, WARP ${warps}, SPAWN ${spawns}, at most ${bjump} tile in a frame, lag max ${bmax} (${bike.map((m) => m.lags.join(' ')).join(' | ')}), gap ${bgap}`);
    await d.A.w8(A.gPlayerAvatar, 0);
    await d.step(90);
    await settleGhost(d);

    // (3) surfing: the blob and the pose
    if (A.UpdateSurfBlobFieldEffect === undefined || A.FldEff_SurfBlob === undefined) {
      t.note(`${REC.id}: the data do not name the surf blob's field effect: the ghost surfs without it (the fallback)`);
    } else {
      await d.A.w8(A.gPlayerAvatar, 0x08);
      let f = -1;
      for (let i = 1; i <= 120; i++) {
        await d.step(1);
        const s = await sample(d);
        if (s.g?.v === 'surf' && (await blobs(d.B)) === 1) { f = i; break; }
      }
      await d.step(30);
      const n1 = await blobs(d.B), s1 = await sample(d);
      t.check('surfing: B\'s ghost has the surfing pose and one surf blob on its object', f > 0 && n1 === 1 && s1.g?.v === 'surf', `${f} frames; blobs ${n1}; ghost ${JSON.stringify(s1.g)}`);
      await d.A.w8(A.gPlayerAvatar, 0);
      let g = -1;
      for (let i = 1; i <= 120; i++) { await d.step(1); if ((await blobs(d.B)) === 0 && (await sample(d)).g?.v !== 'surf') { g = i; break; } }
      t.check('back on foot: the blob is gone and the ghost walks again', g > 0, `${g} frames`);
      await d.step(60);
      await settleGhost(d);
    }

    // (4) a ledge jump: A's object gets the game's 2-tile jump toward its free line
    if (BASE === null || n < 2) t.note(`no jump staged (${BASE === null ? 'unknown numbering' : 'no 2 free tiles'})`);
    else {
      const id = JUMP_2 + gdir - 1 + BASE;
      const before = await sample(d);
      await d.A.lua(`local s = coop.client.save; local i = s:player_object_id(); local at = s:object_addr(i)
        emu:write8(at + 0x1C, ${id}); emu:write8(at, (emu:read8(at) | 0x40) & 0x7F)
        emu:write8(${A.gSprites} + emu:read8(at + 4) * 0x44 + 0x32, 0); emu:write8(${A.gSprites} + emu:read8(at + 4) * 0x44 + 0x33, 0)`);
      const s = [before, ...(await track(d, 60, () => 0))];
      const m = measure(s);
      const ghostJumped = s.some((x) => x.g?.act === id);
      t.check('a ledge: the ghost runs the same jump (JUMP_2) and lands on A\'s tile', ghostJumped && m.max <= LAG && m.moved === 2 && s.at(-1).g?.x === s.at(-1).ax && s.at(-1).g?.y === s.at(-1).ay,
        `jump ${ghostJumped ? 'seen' : 'not seen'} (id ${id}); ${fmt(m)}; A moved ${m.moved}`);
    }
  } finally { await d.close(); }
}
