// SPDX-License-Identifier: GPL-3.0-or-later

// the siblings line of the `siblings` = "mixed" setting, drawn as a PNG with the portal's own pixel font
// (portal/project/pixel_font.gd), the way a portal notice shows it. Preview only: node tools/siblings-line-png.mjs <outdir> [lang...]
// Writes siblings-line-<lang>.png, the four combinations (little one x big one), "AB" as the big one's name. Never committed output.
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { deflateSync } from 'node:zlib';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { fontGlyphs } from '../portal/lang.mjs';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const out = process.argv[2];
const langs = process.argv.length > 3 ? process.argv.slice(3) : ['en', 'es'];
if (!out) { console.error('usage: node tools/siblings-line-png.mjs <outdir> [lang...]'); process.exit(1); }
mkdirSync(out, { recursive: true });
const glyphs = fontGlyphs();
const SCALE = 3;

function crc(buf) {
  let c, crcv = 0xffffffff;
  for (const b of buf) { c = (crcv ^ b) & 0xff; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; crcv = (crcv >>> 8) ^ c; }
  return (crcv ^ 0xffffffff) >>> 0;
}
function chunk(type, data) {
  const len = Buffer.alloc(4); len.writeUInt32BE(data.length);
  const body = Buffer.concat([Buffer.from(type), data]);
  const c = Buffer.alloc(4); c.writeUInt32BE(crc(body));
  return Buffer.concat([len, body, c]);
}
function png(w, h, px) { // px: Uint8Array w*h, 0 = background, 1 = ink, 2 = accent
  const pal = [[24, 24, 32], [240, 240, 240], [120, 200, 255]];
  const raw = Buffer.alloc((w * 3 + 1) * h);
  for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) { const o = y * (w * 3 + 1) + 1 + x * 3; raw.set(pal[px[y * w + x]], o); }
  const ihdr = Buffer.alloc(13); ihdr.writeUInt32BE(w, 0); ihdr.writeUInt32BE(h, 4); ihdr[8] = 8; ihdr[9] = 2;
  return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', ihdr), chunk('IDAT', deflateSync(raw)), chunk('IEND', Buffer.alloc(0))]);
}
function table(lang) {
  const src = readFileSync(join(ROOT, 'lua/data/text', `${lang}.lua`), 'utf8');
  const t = {};
  for (const m of src.matchAll(/\["([^"]+)"\] = "((?:\\.|[^"\\])*)"/g)) t[m[1]] = m[2].replace(/\\n/g, '\n').replace(/\\(.)/g, '$1');
  return t;
}
const rowsOf = (ch) => (glyphs[ch] ?? glyphs['?'] ?? '.').split('/');
const widthOf = (s) => [...s].reduce((a, ch) => a + rowsOf(ch)[0].length + 1, 0);

for (const lang of langs) {
  const T = table(lang);
  const lines = [];
  for (const [little, big] of [['b', 'b'], ['b', 'g'], ['g', 'b'], ['g', 'g']]) {
    lines.push({ head: `${little === 'g' ? 'little girl' : 'little boy'} beside ${big === 'g' ? 'a big girl' : 'a big boy'}`, text: T[`intro.gender_narrow_mix_${little}${big}`].replace('%s', 'AB') });
  }
  const pad = 6, lineH = 11;
  const all = lines.flatMap((l) => [{ s: l.head, c: 2 }, ...l.text.split('\n').map((s) => ({ s, c: 1 }))]);
  const W = (Math.max(...all.map((l) => widthOf(l.s))) + pad * 2) * SCALE, H = (all.length * lineH + pad * 2 + lines.length * 4) * SCALE;
  const px = new Uint8Array(W * H);
  let y = pad;
  for (const l of all) {
    if (l.c === 2) y += 4;
    let x = pad;
    for (const ch of l.s) {
      const rows = rowsOf(ch);
      rows.forEach((r, j) => [...r].forEach((v, i) => {
        if (v !== '#') return;
        for (let dy = 0; dy < SCALE; dy++) for (let dx = 0; dx < SCALE; dx++) px[((y + j) * SCALE + dy) * W + (x + i) * SCALE + dx] = l.c;
      }));
      x += rows[0].length + 1;
    }
    y += lineH;
  }
  writeFileSync(join(out, `siblings-line-${lang}.png`), png(W, H, px));
}
console.log(`siblings-line: ${langs.join(', ')} written to ${out}`);
