// SPDX-License-Identifier: GPL-3.0-or-later

// Draws the Android launcher icons of the Tetherwalk brand from the pixel SVG sources in tools/launcher-icons/ (the brand study's
// app icon and mark). The SVGs are plain grids of <rect> cells, so each is rasterised cell by cell and scaled by a whole factor
// (nearest neighbour, never smoothed), then written as a PNG with node's zlib: no image tool is needed.
// Outputs, all in portal/project/launcher-icons/ (that folder holds a .gdignore, so Godot never imports or packs them; the Android
// export presets read them by path, see launcher_icons/* in portal/project/export_presets.cfg):
//   main-192.png         the whole app icon (48 grid x4): ink tile with chamfered corners and the woven mark
//   foreground-432.png   adaptive icon layer: the mark (32 grid x8 = 256 px) centred in the 432 canvas, inside the 264 px safe zone
//   background-432.png   adaptive icon layer: flat ink
//   monochrome-432.png   adaptive icon layer for themed icons: the mark in one opaque colour (mark-links-mono.svg)
// Also: portal/project/icon.png (config/icon: the desktop window icon and the Windows .exe icon) and the phone page's icon-192, icon-512
// and apple-touch-icon (.png.bin in portal/project/phone/): the mark on a full-bleed ink square (see buildExtra()).
// Usage: node tools/launcher-icons.mjs [--check]   (--check writes nothing and fails when a committed PNG is stale)
import { readFileSync, writeFileSync, existsSync, mkdirSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { deflateSync } from 'node:zlib';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const SRC = join(ROOT, 'tools', 'launcher-icons');
const OUT = join(ROOT, 'portal', 'project', 'launcher-icons');
const INK = [0x0c, 0x0e, 0x12];

// An SVG of rect cells -> { size, px } where px[y][x] is [r,g,b,a]
export function readGrid(svg) {
  const size = Number(/viewBox="0 0 (\d+) \d+"/.exec(svg)?.[1]);
  if (!size) throw new Error('no viewBox');
  const px = Array.from({ length: size }, () => Array.from({ length: size }, () => [0, 0, 0, 0]));
  const re = /<rect x="(\d+)" y="(\d+)" width="(\d+)" height="(\d+)" fill="#([0-9A-Fa-f]{6})"\/>/g;
  let m;
  while ((m = re.exec(svg))) {
    const [x, y, w, h] = [m[1], m[2], m[3], m[4]].map(Number);
    const c = [0, 2, 4].map((i) => parseInt(m[5].slice(i, i + 2), 16));
    for (let j = y; j < y + h; j++) for (let i = x; i < x + w; i++) px[j][i] = [...c, 255];
  }
  return { size, px };
}

// A canvas of side `side` filled with `fill`, the grid pasted at (ox, oy) scaled by `k`; mono turns every drawn cell into `mono`
export function compose(side, fill, grid, k, ox, oy, mono) {
  const buf = Buffer.alloc(side * side * 4);
  for (let y = 0; y < side; y++) for (let x = 0; x < side; x++) buf.set(fill, (y * side + x) * 4);
  if (grid) {
    for (let gy = 0; gy < grid.size; gy++) for (let gx = 0; gx < grid.size; gx++) {
      let c = grid.px[gy][gx];
      if (c[3] === 0) continue;
      if (mono) c = [...mono, 255];
      for (let dy = 0; dy < k; dy++) for (let dx = 0; dx < k; dx++) buf.set(c, ((oy + gy * k + dy) * side + ox + gx * k + dx) * 4);
    }
  }
  return buf;
}

const crcTable = Array.from({ length: 256 }, (_, n) => {
  let c = n;
  for (let i = 0; i < 8; i++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
  return c >>> 0;
});
function crc32(b) {
  let c = 0xffffffff;
  for (const v of b) c = crcTable[(c ^ v) & 255] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}
function chunk(type, data) {
  const len = Buffer.alloc(4); len.writeUInt32BE(data.length);
  const body = Buffer.concat([Buffer.from(type), data]);
  const crc = Buffer.alloc(4); crc.writeUInt32BE(crc32(body));
  return Buffer.concat([len, body, crc]);
}
export function encodePng(side, rgba) {
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(side, 0); ihdr.writeUInt32BE(side, 4);
  ihdr[8] = 8; ihdr[9] = 6; // 8-bit RGBA
  const raw = Buffer.alloc((side * 4 + 1) * side);
  for (let y = 0; y < side; y++) rgba.copy(raw, y * (side * 4 + 1) + 1, y * side * 4, (y + 1) * side * 4);
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    chunk('IHDR', ihdr), chunk('IDAT', deflateSync(raw, { level: 9 })), chunk('IEND', Buffer.alloc(0)),
  ]);
}

// The mark on a full-bleed ink square of `side`, scaled by the whole factor `k` and centred (full bleed so that a phone's own mask
// rounds it; the mark stays inside the maskable safe zone)
function inkSquare(mark, side, k) {
  const o = (side - mark.size * k) / 2;
  return encodePng(side, compose(side, [...INK, 255], mark, k, o, o));
}

// Files outside launcher-icons/ (icon.png, the desktop window icon, the phone page's home-screen icons), keyed by path under portal/project/.
// The phone ones carry a .bin suffix so that Godot does not import them.
export function buildExtra() {
  const mark = readGrid(readFileSync(join(SRC, 'mark-links.svg'), 'utf8'));
  return {
    'icon.png': inkSquare(mark, 256, 6),
    'phone/icon-192.png.bin': inkSquare(mark, 192, 4),
    'phone/icon-512.png.bin': inkSquare(mark, 512, 10),
    'phone/apple-touch-icon.png.bin': inkSquare(mark, 180, 4),
  };
}

export function build() {
  const read = (f) => readGrid(readFileSync(join(SRC, f), 'utf8'));
  const app = read('icon-app.svg');
  const mark = read('mark-links.svg');
  const centre = (432 - mark.size * 8) / 2;
  const mono = read('mark-links-mono.svg');
  return {
    'main-192.png': encodePng(192, compose(192, [0, 0, 0, 0], app, 4, 0, 0)),
    'foreground-432.png': encodePng(432, compose(432, [0, 0, 0, 0], mark, 8, centre, centre)),
    'background-432.png': encodePng(432, compose(432, [...INK, 255], null, 1, 0, 0)),
    'monochrome-432.png': encodePng(432, compose(432, [0, 0, 0, 0], mono, 8, centre, centre, [255, 255, 255])),
  };
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const files = build();
  const check = process.argv.includes('--check');
  if (!check) mkdirSync(OUT, { recursive: true });
  let stale = 0;
  for (const [name, data] of Object.entries(files)) {
    const p = join(OUT, name);
    if (check) {
      if (!existsSync(p) || !readFileSync(p).equals(data)) { console.error(`stale: ${name}`); stale++; }
    } else writeFileSync(p, data);
  }
  const extra = buildExtra();
  for (const [name, data] of Object.entries(extra)) {
    const p = join(ROOT, 'portal', 'project', name);
    if (check) {
      if (!existsSync(p) || !readFileSync(p).equals(data)) { console.error(`stale: ${name}`); stale++; }
    } else writeFileSync(p, data);
  }
  if (check && stale) process.exit(1);
  console.log(check ? 'icons up to date' : `wrote ${Object.keys(files).length + Object.keys(extra).length} icons`);
}
