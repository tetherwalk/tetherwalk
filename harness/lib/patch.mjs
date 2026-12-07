// SPDX-License-Identifier: GPL-3.0-or-later

// ROM hack patches for the bench and the tools: the same IPS / UPS / BPS formats as the portal's appliers
// (portal/project/patch_*.gd), applied in memory. The patched image is never written to disk: the
// bench host gets it through its stdin (harness/lib/emu.mjs), the tools read it through gameImage().
//
//   COOP_ROM=<original .gba> COOP_PATCH=<hack patch>   every bench run, check and tool then works on the patched image
//
// apply(rom, patch) -> { data, format } or throws an Error whose .code is one of the portal's codes (patch_util.gd).
import { readFileSync } from 'node:fs';
import { crc32 } from 'node:zlib';

export const MAX_SIZE = 32 * 1024 * 1024; // the largest GBA cartridge

function fail(code, text) { const e = new Error(text); e.code = code; throw e; }

// the formats' variable-length number at pos: [value, next]
function varint(p, pos, limit) {
  let value = 0, shift = 1;
  for (;;) {
    if (pos >= limit) fail('truncated', 'The patch file is cut short.');
    const x = p[pos++];
    value += (x & 0x7F) * shift;
    if (x & 0x80) return [value, pos];
    shift *= 128;
    value += shift;
    if (shift > 2 ** 42) fail('corrupt', 'The patch file is damaged (number too long).');
  }
}

export function detect(patch) {
  const m = patch.subarray(0, 5).toString('latin1');
  if (m === 'PATCH') return 'ips';
  if (m.startsWith('UPS1')) return 'ups';
  if (m.startsWith('BPS1')) return 'bps';
  if (patch[0] === 0xD6 && patch[1] === 0xC3 && patch[2] === 0xC4) return 'xdelta';
  return '';
}

function ups(src, p) {
  if (p.length < 4 + 2 + 12) fail('truncated', 'The patch file is cut short.');
  const end = p.length - 12;
  const wantSrc = p.readUInt32LE(end), wantDst = p.readUInt32LE(end + 4), wantPatch = p.readUInt32LE(end + 8);
  if (crc32(p.subarray(0, p.length - 4)) !== wantPatch) fail('patch_checksum', 'The patch file is damaged or incomplete (its checksum does not match).');
  let [inSize, pos] = varint(p, 4, end);
  let outSize;
  [outSize, pos] = varint(p, pos, end);
  if (outSize > MAX_SIZE) fail('size', 'The patch asks for a ROM larger than a GBA cartridge.');
  const c = crc32(src);
  if (src.length === outSize && c === wantDst && c !== wantSrc) fail('already_patched', 'This ROM already has the patch applied.');
  if (src.length !== inSize) fail('source_size', 'This patch was made for a ROM of another size.');
  if (c !== wantSrc) fail('source_checksum', 'This is not the ROM the patch was made for (checksum mismatch).');
  const out = Buffer.alloc(outSize);
  src.copy(out, 0, 0, Math.min(src.length, outSize));
  let at = 0;
  while (pos < end) {
    let skip;
    [skip, pos] = varint(p, pos, end);
    at += skip;
    for (;;) {
      if (pos >= end) fail('truncated', 'The patch file is cut short.');
      const x = p[pos++];
      if (x === 0) { at++; break; }
      if (at >= outSize) fail('corrupt', 'The patch file is damaged (writes past the end of the result).');
      out[at++] ^= x;
    }
  }
  if (crc32(out) !== wantDst) fail('target_checksum', 'The patched ROM does not match what the patch promises (checksum mismatch).');
  return out;
}

function bps(src, p) {
  if (p.length < 4 + 3 + 12) fail('truncated', 'The patch file is cut short.');
  const end = p.length - 12;
  const wantSrc = p.readUInt32LE(end), wantDst = p.readUInt32LE(end + 4), wantPatch = p.readUInt32LE(end + 8);
  if (crc32(p.subarray(0, p.length - 4)) !== wantPatch) fail('patch_checksum', 'The patch file is damaged or incomplete (its checksum does not match).');
  let [srcSize, pos] = varint(p, 4, end);
  let dstSize, meta;
  [dstSize, pos] = varint(p, pos, end);
  [meta, pos] = varint(p, pos, end);
  if (pos + meta > end) fail('corrupt', 'The patch file is damaged (bad header).');
  pos += meta;
  if (dstSize > MAX_SIZE) fail('size', 'The patch asks for a ROM larger than a GBA cartridge.');
  if (src.length !== srcSize) fail('source_size', 'This patch was made for a ROM of another size.');
  if (crc32(src) !== wantSrc) fail('source_checksum', 'This is not the ROM the patch was made for (checksum mismatch).');
  const out = Buffer.alloc(dstSize);
  let at = 0, srcRel = 0, dstRel = 0;
  while (pos < end) {
    let v;
    [v, pos] = varint(p, pos, end);
    const cmd = v & 3, len = Math.floor(v / 4) + 1;
    if (at + len > dstSize) fail('corrupt', 'The patch file is damaged (writes past the end of the result).');
    if (cmd === 0) {
      if (at + len > src.length) fail('corrupt', 'The patch file is damaged (reads past the end of the ROM).');
      src.copy(out, at, at, at + len);
    } else if (cmd === 1) {
      if (pos + len > end) fail('truncated', 'The patch file is cut short.');
      p.copy(out, at, pos, pos + len);
      pos += len;
    } else {
      let d;
      [d, pos] = varint(p, pos, end);
      const delta = (d & 1 ? -1 : 1) * Math.floor(d / 2);
      if (cmd === 2) {
        srcRel += delta;
        if (srcRel < 0 || srcRel + len > src.length) fail('corrupt', 'The patch file is damaged (copies from outside the ROM).');
        src.copy(out, at, srcRel, srcRel + len);
        srcRel += len;
      } else {
        dstRel += delta;
        if (dstRel < 0 || dstRel >= at) fail('corrupt', 'The patch file is damaged (copies from the result before it exists).');
        for (let i = 0; i < len; i++) out[at + i] = out[dstRel + i]; // may overlap its own output: a repeating run
        dstRel += len;
      }
    }
    at += len;
  }
  if (at !== dstSize) fail('corrupt', 'The patch file is damaged (the result has the wrong size).');
  if (crc32(out) !== wantDst) fail('target_checksum', 'The patched ROM does not match what the patch promises (checksum mismatch).');
  return out;
}

function ips(src, p) {
  if (p.length < 8) fail('truncated', 'The patch file is cut short.');
  const recs = [];
  let pos = 5, reach = src.length, cut = -1, closed = false;
  while (pos + 3 <= p.length) {
    const off = (p[pos] << 16) | (p[pos + 1] << 8) | p[pos + 2];
    pos += 3;
    if (off === 0x454F46) { // "EOF"
      closed = true;
      if (p.length - pos === 3) cut = (p[pos] << 16) | (p[pos + 1] << 8) | p[pos + 2];
      else if (p.length !== pos) fail('corrupt', 'The patch file is damaged (data after its end mark).');
      break;
    }
    if (pos + 2 > p.length) fail('truncated', 'The patch file is cut short.');
    let n = (p[pos] << 8) | p[pos + 1], rle = -1;
    pos += 2;
    const at = pos;
    if (n === 0) {
      if (pos + 3 > p.length) fail('truncated', 'The patch file is cut short.');
      n = (p[pos] << 8) | p[pos + 1]; rle = p[pos + 2]; pos += 3;
    } else {
      if (pos + n > p.length) fail('truncated', 'The patch file is cut short.');
      pos += n;
    }
    if (off + n > MAX_SIZE) fail('size', 'The patch asks for a ROM larger than a GBA cartridge.');
    reach = Math.max(reach, off + n);
    recs.push([off, n, at, rle]);
  }
  if (!closed) fail('truncated', 'The patch file is cut short (no end mark).');
  if (cut > MAX_SIZE) fail('size', 'The patch asks for a ROM larger than a GBA cartridge.');
  let out = Buffer.alloc(reach);
  src.copy(out);
  for (const [off, n, at, rle] of recs) {
    if (rle < 0) p.copy(out, off, at, at + n); else out.fill(rle, off, off + n);
  }
  if (cut >= 0 && cut !== out.length) out = cut < out.length ? out.subarray(0, cut) : Buffer.concat([out, Buffer.alloc(cut - out.length)]);
  return out;
}

export function apply(rom, patch) {
  const format = detect(patch);
  if (format === 'xdelta') fail('format', "xdelta patches are not supported. Use the hack's IPS, UPS or BPS patch.");
  const fn = { ips, ups, bps }[format];
  if (!fn) fail('format', 'That file is not an IPS, UPS or BPS patch.');
  return { data: fn(rom, patch), format };
}

// The game the bench and the tools run: the ROM file, with $COOP_PATCH (or the patch given) applied in memory when set.
const cache = new Map();
export function gameImage(romPath, patchPath = process.env.COOP_PATCH) {
  const key = `${romPath}\n${patchPath ?? ''}`;
  if (cache.has(key)) return cache.get(key);
  const rom = readFileSync(romPath);
  const img = patchPath ? apply(rom, readFileSync(patchPath)).data : rom;
  cache.set(key, img);
  return img;
}
