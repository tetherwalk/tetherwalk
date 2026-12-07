// SPDX-License-Identifier: GPL-3.0-or-later

// Minimal PNG tools for the visual QA pipeline (no dependencies): decode (8-bit gray, RGB, RGBA, palette, any filter, not
// interlaced), encode (RGB), area-average and nearest scaling, a DCT perceptual hash and the block metrics of layer 1.
import { inflateSync, deflateSync, crc32 } from 'node:zlib';

export function decodePng(buf) {
  if (buf.readUInt32BE(0) !== 0x89504e47) throw new Error('not a PNG');
  let off = 8, w = 0, h = 0, depth = 0, ctype = 0, interlace = 0, palette = null;
  const idat = [];
  while (off < buf.length) {
    const len = buf.readUInt32BE(off), type = buf.toString('latin1', off + 4, off + 8), d = buf.subarray(off + 8, off + 8 + len);
    if (type === 'IHDR') { w = d.readUInt32BE(0); h = d.readUInt32BE(4); depth = d[8]; ctype = d[9]; interlace = d[12]; }
    else if (type === 'PLTE') palette = d;
    else if (type === 'IDAT') idat.push(d);
    else if (type === 'IEND') break;
    off += 12 + len;
  }
  if (depth !== 8 || interlace) throw new Error(`unsupported PNG (depth ${depth}, interlace ${interlace})`);
  const ch = { 0: 1, 2: 3, 3: 1, 4: 2, 6: 4 }[ctype];
  if (!ch) throw new Error(`unsupported PNG colour type ${ctype}`);
  const raw = inflateSync(Buffer.concat(idat));
  const stride = w * ch, px = Buffer.alloc(h * stride);
  for (let y = 0; y < h; y++) {
    const f = raw[y * (stride + 1)], src = y * (stride + 1) + 1, dst = y * stride;
    for (let x = 0; x < stride; x++) {
      const a = x >= ch ? px[dst + x - ch] : 0, b = y ? px[dst - stride + x] : 0, c = x >= ch && y ? px[dst - stride + x - ch] : 0;
      let v = raw[src + x];
      if (f === 1) v += a; else if (f === 2) v += b; else if (f === 3) v += (a + b) >> 1;
      else if (f === 4) { const p = a + b - c, pa = Math.abs(p - a), pb = Math.abs(p - b), pc = Math.abs(p - c); v += pa <= pb && pa <= pc ? a : pb <= pc ? b : c; }
      px[dst + x] = v & 255;
    }
  }
  const rgb = Buffer.alloc(w * h * 3);
  for (let i = 0; i < w * h; i++) {
    let r, g, b;
    if (ctype === 2) { r = px[i * 3]; g = px[i * 3 + 1]; b = px[i * 3 + 2]; }
    else if (ctype === 6) { r = px[i * 4]; g = px[i * 4 + 1]; b = px[i * 4 + 2]; }
    else if (ctype === 0 || ctype === 4) { r = g = b = px[i * ch]; }
    else { const k = px[i] * 3; r = palette[k]; g = palette[k + 1]; b = palette[k + 2]; }
    rgb[i * 3] = r; rgb[i * 3 + 1] = g; rgb[i * 3 + 2] = b;
  }
  return { w, h, rgb };
}

export function encodePng({ w, h, rgb }) {
  const raw = Buffer.alloc(h * (w * 3 + 1));
  for (let y = 0; y < h; y++) rgb.copy(raw, y * (w * 3 + 1) + 1, y * w * 3, (y + 1) * w * 3);
  const chunk = (type, data) => {
    const b = Buffer.alloc(12 + data.length);
    b.writeUInt32BE(data.length, 0); b.write(type, 4, 'latin1'); data.copy(b, 8);
    b.writeUInt32BE(crc32(b.subarray(4, 8 + data.length)) >>> 0, 8 + data.length);
    return b;
  };
  const ihdr = Buffer.alloc(13); ihdr.writeUInt32BE(w, 0); ihdr.writeUInt32BE(h, 4); ihdr[8] = 8; ihdr[9] = 2;
  return Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), chunk('IHDR', ihdr), chunk('IDAT', deflateSync(raw)), chunk('IEND', Buffer.alloc(0))]);
}

// Nearest-neighbour (pixel art: a 240x160 frame times 3) and area-average (big portal shots down) resize.
export function scale(img, nw, nh, mode = 'area') {
  const out = Buffer.alloc(nw * nh * 3);
  for (let y = 0; y < nh; y++) {
    const y0 = Math.floor((y * img.h) / nh), y1 = Math.max(y0 + 1, Math.floor(((y + 1) * img.h) / nh));
    for (let x = 0; x < nw; x++) {
      const x0 = Math.floor((x * img.w) / nw), x1 = Math.max(x0 + 1, Math.floor(((x + 1) * img.w) / nw));
      let r = 0, g = 0, b = 0, n = 0;
      if (mode === 'nearest') { const i = (Math.min(img.h - 1, y0) * img.w + Math.min(img.w - 1, x0)) * 3; r = img.rgb[i]; g = img.rgb[i + 1]; b = img.rgb[i + 2]; n = 1; }
      else for (let yy = y0; yy < y1; yy++) for (let xx = x0; xx < x1; xx++) { const i = (yy * img.w + xx) * 3; r += img.rgb[i]; g += img.rgb[i + 1]; b += img.rgb[i + 2]; n++; }
      const o = (y * nw + x) * 3; out[o] = r / n; out[o + 1] = g / n; out[o + 2] = b / n;
    }
  }
  return { w: nw, h: nh, rgb: out };
}

const gray = (img) => { const g = new Float64Array(img.w * img.h); for (let i = 0; i < g.length; i++) g[i] = 0.299 * img.rgb[i * 3] + 0.587 * img.rgb[i * 3 + 1] + 0.114 * img.rgb[i * 3 + 2]; return g; };

// 64-bit pHash: 32x32 gray, 2D DCT, the 8x8 lowest frequencies (DC left out) against their median. Hex string of 16 digits.
export function phash(img) {
  const s = scale(img, 32, 32), g = gray(s), N = 32;
  const cos = Array.from({ length: 8 }, (_, u) => Array.from({ length: N }, (_, x) => Math.cos(((2 * x + 1) * u * Math.PI) / (2 * N))));
  const dct = [];
  for (let u = 0; u < 8; u++) for (let v = 0; v < 8; v++) {
    let sum = 0;
    for (let y = 0; y < N; y++) for (let x = 0; x < N; x++) sum += g[y * N + x] * cos[u][y] * cos[v][x];
    dct.push(sum);
  }
  const sorted = dct.slice(1).sort((a, b) => a - b), med = sorted[31];
  let bits = 0n;
  for (let i = 0; i < 64; i++) bits = (bits << 1n) | (dct[i] > med ? 1n : 0n);
  return bits.toString(16).padStart(16, '0');
}
export function hamming(a, b) {
  let x = BigInt(`0x${a}`) ^ BigInt(`0x${b}`), n = 0;
  while (x) { n += Number(x & 1n); x >>= 1n; }
  return n;
}

// The difference of two frames the pHash misses (a cut line of text moves few low frequencies): the share of 32x32 grid cells whose
// mean colour moved more than 12 levels, and the share of pixels that differ by more than 24 in some channel (same size only).
export function diffMetrics(a, b) {
  if (a.w !== b.w || a.h !== b.h) return { sameSize: false, cells: 1, pixels: 1 };
  const sa = scale(a, 32, 32), sb = scale(b, 32, 32);
  let cells = 0;
  for (let i = 0; i < 1024; i++) {
    const d = Math.max(Math.abs(sa.rgb[i * 3] - sb.rgb[i * 3]), Math.abs(sa.rgb[i * 3 + 1] - sb.rgb[i * 3 + 1]), Math.abs(sa.rgb[i * 3 + 2] - sb.rgb[i * 3 + 2]));
    if (d > 12) cells++;
  }
  let px = 0;
  for (let i = 0; i < a.w * a.h; i++) {
    if (Math.abs(a.rgb[i * 3] - b.rgb[i * 3]) > 24 || Math.abs(a.rgb[i * 3 + 1] - b.rgb[i * 3 + 1]) > 24 || Math.abs(a.rgb[i * 3 + 2] - b.rgb[i * 3 + 2]) > 24) px++;
  }
  return { sameSize: true, cells: cells / 1024, pixels: px / (a.w * a.h) };
}

// Share of pixels equal to the most common colour (sampled on a 64x64 reduction would blur edges: count exact colours on a stride)
export function dominantShare(img) {
  const counts = new Map(); let n = 0;
  const step = Math.max(1, Math.floor((img.w * img.h) / 40000));
  for (let i = 0; i < img.w * img.h; i += step) {
    const k = (img.rgb[i * 3] << 16) | (img.rgb[i * 3 + 1] << 8) | img.rgb[i * 3 + 2];
    counts.set(k, (counts.get(k) ?? 0) + 1); n++;
  }
  let best = 0, bestK = 0;
  for (const [k, c] of counts) if (c > best) { best = c; bestK = k; }
  return { share: best / n, color: bestK.toString(16).padStart(6, '0') };
}
