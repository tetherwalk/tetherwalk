// SPDX-License-Identifier: GPL-3.0-or-later

// The small characters' sprites by pixel surgery, never by resampling: the original graphics are read from the
// ROM (read only; the file is never modified), whole rows of the torso and legs are removed (the head and the feet are
// kept pixel for pixel, the figure stands on the same ground line of the same canvas) and one garment is recoloured by
// remapping colour indices inside the original 16-colour palette. Every frame is checked (head identical, same ground,
// closed outline, no stray pixel, 16 colours, same canvas) and the run fails if any frame breaks one.
// Output (ROM-derived art: never committed): comparison PNGs (original left, small right, 4x) in .local/sprites-review-v2/
// and the small sheets in the game's 4bpp tile format in .local/sprites-small/ (`.4bpp`; the front picture also `.4bpp.lz`,
// LZ77 as the game stores it). Usage: node tools/sprite-small.mjs [rom]
import { readFileSync, mkdirSync, writeFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { deflateSync } from 'node:zlib';
import assert from 'node:assert/strict';
import { DEFAULT_ROM } from '../harness/lib/platform.mjs';
import { gameImage } from '../harness/lib/patch.mjs';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const argv = process.argv.slice(2);
const GAME = argv.includes('--game') ? argv.splice(argv.indexOf('--game'), 2)[1] : null; // a game's lua/data/<dir>/sprites.lua, else Emerald's own maps below
const ROM = argv[0] ?? process.env.COOP_ROM ?? DEFAULT_ROM;
const rom = GAME ? gameImage(ROM) : readFileSync(ROM);
const at = (addr) => addr - 0x08000000;

// ---- the surgery, per sheet -----------------------------------------------------------------------------------------
// cut: the rows removed; head: the last row of the head. shift: per frame, how much lower that frame's figure stands than
//      the coordinates of cut and head (the walking steps bob one row down); none by default. poses: frames whose pose
//      needs its own map ({ frames, cut, head }, no shift). Every frame of a sheet loses the same number of rows.
// crop: the figure is cut by the frame's bottom edge (the back picture): it stands on that edge and its last rows can go.
// recolour: { from: to } colour indices remapped below the head (the garment); cols: [first, last] limits it (May's front
//      picture holds a Poke Ball in her red, left of her top).
const STEP = [0, 0, 0, 1, 1, 1, 1, 1, 1]; // the 9-frame sheets: down, up, left standing, then their steps one row lower
// the Acro Bike: frames 0-8 ride as the Mach Bike, the hops lift the rider and the bike together
const ACRO = [0, 0, 0, 0, 0, 0, 0, 0, 0, -1, -4, 0, 0, -1, -2, 0, 0, 0, 0, 0, 0, -4, -4, -2, -2, -2, -2];
const SURF = [0, -1, 0, -1, 0, -2]; // down, up, left: sitting, then raised a little
const FISH = [0, 0, 1, 0, -5, 1, -1, 0, -1, 1, -5, -8]; // where each fishing frame carries the walking head
// The garment: Brendan's green bag (and its strap) turns red, May's red top turns green.
const BAG = { 10: 12, 11: 13 }, TOP = { 12: 10, 13: 11 };
let SMALL = {
  'brendan-overworld-normal': { cut: [26, 28], head: 22, shift: STEP, recolour: BAG },
  'brendan-overworld-running': { cut: [25, 27], head: 22, shift: STEP, recolour: BAG },
  'brendan-overworld-machbike': { cut: [22, 28], head: 21, recolour: BAG },
  'may-overworld-machbike': { cut: [22, 28], head: 21, recolour: TOP },
  'brendan-overworld-acrobike': { cut: [22, 28], head: 21, shift: ACRO, poses: [{ frames: [11, 12], cut: [26, 28], head: 23 }], recolour: BAG },
  'brendan-overworld-surfing': { cut: [26, 28], head: 23, shift: SURF, recolour: BAG },
  'brendan-overworld-fieldmove': { cut: [25, 27], head: 22, recolour: BAG },
  'brendan-overworld-fishing': { cut: [26, 28], head: 22, shift: FISH, recolour: BAG },
  'brendan-overworld-underwater': { cut: [22, 24], head: 15, recolour: BAG },
  'may-overworld-normal': { cut: [24, 28], head: 22, shift: STEP, recolour: TOP },
  'may-overworld-running': { cut: [25, 27], head: 22, shift: STEP, recolour: TOP },
  'may-overworld-surfing': { cut: [26, 28], head: 23, shift: SURF, recolour: TOP },
  'may-overworld-fieldmove': { cut: [25, 28], head: 22, recolour: TOP },
  'may-overworld-fishing': { cut: [24, 28], head: 22, shift: FISH, recolour: TOP },
  'may-overworld-underwater': { cut: [22, 24], head: 15, recolour: TOP },
  'brendan-battle-back': { cut: [56, 57, 58, 59, 60, 61, 62, 63], head: 40, crop: true, recolour: BAG },
  'brendan-front': { cut: [25, 38, 41, 46, 48, 50, 53, 55], head: 23, recolour: BAG },
  'may-battle-back': { cut: [56, 57, 58, 59, 60, 61, 62, 63], head: 44, crop: true, recolour: TOP },
  'may-front': { cut: [26, 34, 42, 45, 47, 49, 53, 55], head: 24, recolour: TOP, cols: [20, 63] },
  'may-overworld-acrobike': { cut: [22, 28], head: 21, shift: ACRO, poses: [{ frames: [11, 12], cut: [26, 28], head: 23 }], recolour: TOP },
};

// ---- the sheets: addresses and sizes from pret's pokeemerald.sym (reference only); w, h in pixels of one frame ---------
const OBJ_PAL = { brendan: 0x084987f8, may: 0x084a4278 };
const TRAINER_PAL = { brendan: 0x08d61a30, may: 0x08d61d58 }; // LZ77
let SHEETS = [];
if (!GAME) for (const [who, base] of [['brendan', {
  normal: [0x084975f8, 0x900, 16], running: [0x08497ef8, 0x900, 16], machbike: [0x0849b258, 0x1200, 32],
  acrobike: [0x0849c458, 0x3600, 32], surfing: [0x0849a658, 0xc00, 32], fieldmove: [0x08499c58, 0xa00, 32],
  fishing: [0x0849fa58, 0x1800, 32], underwater: [0x084a2058, 0x800, 32] }], ['may', {
  normal: [0x084a3078, 0x900, 16], running: [0x084a3978, 0x900, 16], machbike: [0x084a56b8, 0x1200, 32],
  acrobike: [0x084a68b8, 0x3600, 32], surfing: [0x084a9eb8, 0xc00, 32], fieldmove: [0x084aaab8, 0xa00, 32],
  fishing: [0x084ab4b8, 0x1800, 32], underwater: [0x084a2858, 0x800, 32] }]]) {
  for (const [kind, [addr, size, w]] of Object.entries(base)) {
    SHEETS.push({ name: `${who}-overworld-${kind}`, data: rom.subarray(at(addr), at(addr) + size), w, h: 32, pal: palette(rom, at(OBJ_PAL[who])) });
  }
}
if (!GAME) SHEETS.push({ name: 'brendan-battle-back', data: rom.subarray(at(0x08d66480), at(0x08d66480) + 0x2000), w: 64, h: 64, pal: palette(lz77(rom, at(TRAINER_PAL.brendan)), 0) });
if (!GAME) SHEETS.push({ name: 'may-battle-back', data: rom.subarray(at(0x08d68480), at(0x08d68480) + 0x2000), w: 64, h: 64, pal: palette(lz77(rom, at(TRAINER_PAL.may)), 0) });
// the front picture: the trainer card and, for the rival's character, the small rival's battle picture (LZ77 in the ROM)
if (!GAME) SHEETS.push({ name: 'brendan-front', data: lz77(rom, at(0x08d6170c)), w: 64, h: 64, pal: palette(lz77(rom, at(TRAINER_PAL.brendan)), 0), lz: true });
if (!GAME) SHEETS.push({ name: 'may-front', data: lz77(rom, at(0x08d61a58)), w: 64, h: 64, pal: palette(lz77(rom, at(TRAINER_PAL.may)), 0), lz: true });

// ---- another game's sheets: lua/data/<dir>/sprites.lua (generated by tools/gen-tables.mjs from tools/games/<dir>.mjs) -------
// Only the sheets are read, with a minimal Lua table-literal parser (numbers, strings, booleans, `{ ... }` with `[n] = v` and
// `k = v` entries). The row maps are the generator's data; what this tool checks independently is the surgery itself.
function luaValue(src) {
  let i = 0;
  const ws = () => { for (;;) { while (/\s/.test(src[i])) i++; if (src.startsWith('--', i)) { while (i < src.length && src[i] !== '\n') i++; } else return; } };
  const value = () => {
    ws();
    if (src[i] === '{') {
      i++;
      const arr = [], obj = {};
      for (;;) {
        ws();
        if (src[i] === '}') { i++; break; }
        const key = src.slice(i).match(/^(?:\[(-?\d+)\]|([A-Za-z_]\w*))\s*=(?!=)/);
        if (key) { i += key[0].length; obj[key[1] ?? key[2]] = value(); } else arr.push(value());
        ws();
        if (src[i] === ',') i++;
      }
      return Object.keys(obj).length ? Object.assign(arr.length ? { ...arr } : {}, obj) : arr;
    }
    if (src[i] === '"') { const j = src.indexOf('"', i + 1); const v = src.slice(i + 1, j); i = j + 1; return v; }
    const m = src.slice(i).match(/^(true|false|-?0x[0-9A-Fa-f]+|-?\d+)/);
    if (!m) throw new Error('Lua value expected at ' + src.slice(i, i + 30));
    i += m[0].length;
    return m[1] === 'true' ? true : m[1] === 'false' ? false : Number(m[1]);
  };
  ws();
  if (!src.startsWith('return', i)) throw new Error('not a data file');
  i += 6;
  return value();
}
function gameSheets(dir) {
  const data = luaValue(readFileSync(join(ROOT, 'lua', 'data', dir, 'sprites.lua'), 'utf8'));
  const SM = {}, SH = [];
  for (const s of data.sheets) {
    SM[s.name] = { cut: s.cut, head: s.head, shift: s.shift, poses: s.poses, cols: s.cols, crop: s.crop, recolour: s.recolour && !Array.isArray(s.recolour) ? s.recolour : undefined };
    const raw = s.lz ? lz77(rom, at(s.addr)) : rom.subarray(at(s.addr), at(s.addr) + s.size);
    const pal = s.pal_lz ? palette(lz77(rom, at(s.pal)), 0) : palette(rom, at(s.pal));
    SH.push({ name: s.name, data: raw, w: s.w, h: s.h, pal, lz: s.lz });
  }
  return { SM, SH };
}

// ---- GBA formats ----------------------------------------------------------------------------------------------------
function palette(buf, off) {
  return Array.from({ length: 16 }, (_, i) => {
    const c = buf.readUInt16LE(off + i * 2);
    return [(c & 31) << 3, ((c >> 5) & 31) << 3, ((c >> 10) & 31) << 3];
  });
}
function lz77(buf, off) {
  if (buf[off] !== 0x10) throw new Error(`not LZ77 at ${off.toString(16)}`);
  const n = buf.readUInt32LE(off) >>> 8, out = Buffer.alloc(n);
  let i = off + 4, o = 0;
  while (o < n) {
    const flags = buf[i++];
    for (let b = 7; b >= 0 && o < n; b--) {
      if (flags & (1 << b)) {
        const len = (buf[i] >> 4) + 3, disp = (((buf[i] & 15) << 8) | buf[i + 1]) + 1;
        i += 2;
        for (let k = 0; k < len && o < n; k++, o++) out[o] = out[o - disp];
      } else out[o++] = buf[i++];
    }
  }
  return out;
}
// LZ77 with literals only: valid for the game's decompressors, just not smaller. ponytail: no back-references, add a
// real compressor if free ROM space ever runs short.
function lz77Literal(data) {
  const out = [0x10, data.length & 255, (data.length >> 8) & 255, data.length >> 16];
  for (let i = 0; i < data.length; i += 8) out.push(0, ...data.subarray(i, i + 8));
  while (out.length % 4) out.push(0);
  return Buffer.from(out);
}
// One frame (8x8 tiles in row order, 4bpp, low nibble first) <-> indices[h][w]
function frame(data, f, w, h) {
  const px = Array.from({ length: h }, () => new Array(w).fill(0));
  const tw = w / 8, base = f * (w * h / 2);
  for (let t = 0; t < (w / 8) * (h / 8); t++) {
    for (let y = 0; y < 8; y++) for (let x = 0; x < 8; x += 2) {
      const b = data[base + t * 32 + y * 4 + x / 2];
      px[(t / tw | 0) * 8 + y][(t % tw) * 8 + x] = b & 15;
      px[(t / tw | 0) * 8 + y][(t % tw) * 8 + x + 1] = b >> 4;
    }
  }
  return px;
}
function tiles(px) {
  const h = px.length, w = px[0].length, tw = w / 8, out = Buffer.alloc(w * h / 2);
  for (let t = 0; t < tw * (h / 8); t++) {
    for (let y = 0; y < 8; y++) for (let x = 0; x < 8; x += 2) {
      const Y = (t / tw | 0) * 8 + y, X = (t % tw) * 8 + x;
      out[t * 32 + y * 4 + x / 2] = px[Y][X] | (px[Y][X + 1] << 4);
    }
  }
  return out;
}

// ---- the small version -------------------------------------------------------------------------------------------------
const bottom = (px) => px.findLastIndex((row) => row.some(Boolean));
const N4 = [[0, 1], [1, 0], [0, -1], [-1, 0]], N8 = [...N4, [1, 1], [1, -1], [-1, 1], [-1, -1]];
const opaque = (px, x, y) => y >= 0 && y < px.length && x >= 0 && x < px[0].length && px[y][x] !== 0;
const clear = (px, x, y) => y >= 0 && y < px.length && x >= 0 && x < px[0].length && px[y][x] === 0; // outside: not clear
const edge = (px, x, y) => px[y][x] !== 0 && N4.some(([dx, dy]) => clear(px, x + dx, y + dy));
// The sheet's outline colours: those found on the figure's border at least 30% of the time, the most bordering first.
function outlines(frames) {
  const all = new Array(16).fill(0), border = new Array(16).fill(0);
  for (const px of frames) px.forEach((row, y) => row.forEach((c, x) => { if (c) { all[c]++; if (edge(px, x, y)) border[c]++; } }));
  return [...all.keys()].filter((c) => all[c] && border[c] >= 0.3 * all[c]).sort((a, b) => border[b] - border[a]);
}
// The map of frame f in that frame's own rows.
function mapOf(spec, f) {
  const pose = spec.poses?.find((p) => p.frames.includes(f)), d = pose ? 0 : spec.shift?.[f] ?? 0, { cut, head } = pose ?? spec;
  return { cut: cut.map((r) => r + d), head: head + d, crop: spec.crop, cols: spec.cols ?? [0, Infinity], recolour: spec.recolour };
}
// Removes the cut rows and drops everything above them by as many rows. The seams are repaired: a pixel left facing the
// background where it did not before takes the outline colour that closed it in the removed row (or the sheet's main
// outline colour). Then the garment is recoloured.
function small(px, map, outline) {
  const h = px.length, w = px[0].length, cut = new Set(map.cut);
  const src = [...Array(cut.size).fill(-1), ...px.map((_, y) => y).filter((y) => !cut.has(y))];
  const out = src.map((y) => (y < 0 ? new Array(w).fill(0) : [...px[y]]));
  const fix = [];
  out.forEach((row, y) => row.forEach((c, x) => {
    if (!c || !edge(out, x, y) || edge(px, x, src[y])) return;
    const closed = clear(out, x, y + 1) ? px[src[y] + 1][x] : px[src[y] - 1][x];
    fix.push([x, y, outline.includes(closed) ? closed : outline[0]]);
  }));
  for (const [x, y, c] of fix) out[y][x] = c;
  return out.map((row, y) => row.map((c, x) => (src[y] > map.head && x >= map.cols[0] && x <= map.cols[1] && map.recolour?.[c]) || c));
}

// ---- the checks ----------------------------------------------------------------------------------------------------------
// Pieces of the figure (8-connected). With crop, everything on the bottom row is one piece, joined outside the frame.
function components(px, crop) {
  const seen = px.map((row) => row.map(() => false)), last = px.length - 1;
  let n = 0;
  if (crop && px[last].some(Boolean)) {
    n = 1;
    const stack = [];
    px[last].forEach((c, x) => { if (c) { seen[last][x] = true; stack.push([x, last]); } });
    while (stack.length) {
      const [cx, cy] = stack.pop();
      for (const [dx, dy] of N8) if (opaque(px, cx + dx, cy + dy) && !seen[cy + dy][cx + dx]) { seen[cy + dy][cx + dx] = true; stack.push([cx + dx, cy + dy]); }
    }
  }
  for (let y = 0; y < px.length; y++) for (let x = 0; x < px[0].length; x++) {
    if (!px[y][x] || seen[y][x]) continue;
    n++;
    const stack = [[x, y]];
    seen[y][x] = true;
    while (stack.length) {
      const [cx, cy] = stack.pop();
      for (const [dx, dy] of N8) if (opaque(px, cx + dx, cy + dy) && !seen[cy + dy][cx + dx]) { seen[cy + dy][cx + dx] = true; stack.push([cx + dx, cy + dy]); }
    }
  }
  return n;
}
function check(orig, out, { cut, head, crop }, pal, outline, where) {
  const h = orig.length, w = orig[0].length, k = cut.length;
  assert.equal(out.length, h, `${where}: canvas height`);
  assert.ok(out.every((row) => row.length === w), `${where}: canvas width`);
  assert.ok(cut.every((r) => r > head), `${where}: a cut row is in the head`);
  // the head (and anything beside it on its rows) is pixel-identical, k rows lower
  for (let y = 0; y <= head; y++) assert.deepEqual(out[y + k], orig[y], `${where}: head row ${y} differs`);
  // the feet stand on the original ground row; a figure cut by the frame's bottom edge (the back picture) stands on that
  // edge, and removing its last rows crops it
  assert.equal(bottom(out), bottom(orig), `${where}: ground row`);
  assert.ok(crop || cut.every((r) => r < bottom(orig)), `${where}: a cut row is the ground row`);
  // at most 16 colours: the original palette's, no index outside it
  assert.ok(pal.length === 16 && out.flat().every((c) => c >= 0 && c < 16), `${where}: colours`);
  // the outline stays closed (every pixel on the figure's border was on the border in the original or is an outline
  // colour) and nothing is orphaned
  const src = [...Array(k).fill(-1), ...orig.map((_, y) => y).filter((y) => !cut.includes(y))];
  for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
    if (!out[y][x]) continue;
    if (edge(out, x, y)) assert.ok(edge(orig, x, src[y]) || outline.includes(out[y][x]), `${where}: (${x},${y}) opened in the outline`);
    assert.ok(N8.some(([dx, dy]) => opaque(out, x + dx, y + dy)), `${where}: (${x},${y}) is an isolated pixel`);
  }
  assert.ok(components(out, crop) <= components(orig, crop), `${where}: the figure broke into more pieces`);
}

// ---- PNG -------------------------------------------------------------------------------------------------------------
const CRC = Array.from({ length: 256 }, (_, n) => { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; return c >>> 0; });
function crc(b) { let c = 0xffffffff; for (const x of b) c = CRC[(c ^ x) & 255] ^ (c >>> 8); return (c ^ 0xffffffff) >>> 0; }
function chunk(type, data) {
  const t = Buffer.from(type), len = Buffer.alloc(4), c = Buffer.alloc(4);
  len.writeUInt32BE(data.length); c.writeUInt32BE(crc(Buffer.concat([t, data])));
  return Buffer.concat([len, t, data, c]);
}
function png(w, h, rgb) {
  const raw = Buffer.alloc((w * 3 + 1) * h);
  for (let y = 0; y < h; y++) rgb.copy(raw, y * (w * 3 + 1) + 1, y * w * 3, (y + 1) * w * 3);
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(w); ihdr.writeUInt32BE(h, 4); ihdr[8] = 8; ihdr[9] = 2;
  return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', ihdr), chunk('IDAT', deflateSync(raw)), chunk('IEND', Buffer.alloc(0))]);
}
// The original frames on the left, the small ones on the right, at 4x; transparent = light grey, frames on a grid.
const Z = 4, GAP = 8, PER_ROW = 9, BG = [208, 208, 208], LINE = [160, 160, 160], SEP = [40, 40, 40];
function comparison(origs, smalls, { w, h, pal }) {
  const n = origs.length, cols = Math.min(n, PER_ROW), rows = Math.ceil(n / PER_ROW);
  const half = cols * (w + 1) + 1, W = (half * 2 + GAP) * Z, H = (rows * (h + 1) + 1) * Z;
  const img = Buffer.alloc(W * H * 3);
  const put = (x, y, c) => { for (let dy = 0; dy < Z; dy++) for (let dx = 0; dx < Z; dx++) { const i = ((y * Z + dy) * W + x * Z + dx) * 3; img[i] = c[0]; img[i + 1] = c[1]; img[i + 2] = c[2]; } };
  for (let y = 0; y < H / Z; y++) for (let x = 0; x < W / Z; x++) put(x, y, x >= half && x < half + GAP ? SEP : LINE);
  for (let f = 0; f < n; f++) {
    const fx = (f % PER_ROW) * (w + 1) + 1, fy = Math.floor(f / PER_ROW) * (h + 1) + 1;
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
      put(fx + x, fy + y, origs[f][y][x] ? pal[origs[f][y][x]] : BG);
      put(half + GAP + fx + x, fy + y, smalls[f][y][x] ? pal[smalls[f][y][x]] : BG);
    }
  }
  return png(W, H, img);
}

if (GAME) { const g = gameSheets(GAME); SMALL = g.SM; SHEETS = g.SH; }
const REVIEW = join(ROOT, '.local', GAME ? `sprites-review-${GAME}` : 'sprites-review-v2'), OUT = join(ROOT, '.local', GAME ? `sprites-small-${GAME}` : 'sprites-small');
mkdirSync(REVIEW, { recursive: true });
mkdirSync(OUT, { recursive: true });
let failed = 0;
for (const s of SHEETS) {
  const spec = SMALL[s.name] ?? { cut: [], head: s.h - 1 };
  const n = s.data.length / (s.w * s.h / 2);
  const origs = Array.from({ length: n }, (_, f) => frame(s.data, f, s.w, s.h)), outline = outlines(origs);
  const maps = origs.map((_, f) => mapOf(spec, f)), smalls = origs.map((px, f) => small(px, maps[f], outline));
  writeFileSync(join(REVIEW, `${s.name}.png`), comparison(origs, smalls, s));
  try {
    assert.ok(maps.every((m) => m.cut.length === spec.cut.length), `${s.name}: every frame must lose the same number of rows`);
    smalls.forEach((px, f) => check(origs[f], px, maps[f], s.pal, outline, `${s.name} frame ${f}`));
  } catch (e) {
    console.error(`FAIL ${e.message.split('\n')[0]}`);
    failed++;
    continue;
  }
  const data = Buffer.concat(smalls.map(tiles));
  writeFileSync(join(OUT, `${s.name}.4bpp`), data);
  if (s.lz) {
    const packed = lz77Literal(data);
    assert.deepEqual(lz77(packed, 0), data, `${s.name}: LZ77 round trip`);
    writeFileSync(join(OUT, `${s.name}.4bpp.lz`), packed);
  }
  console.log(`${s.name}: ${n} frames, ${spec.cut.length} rows cut, checks OK`);
}
console.log(`review: ${REVIEW}\nsheets: ${OUT}`);
process.exitCode = failed ? 1 : 0;
