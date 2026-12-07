// SPDX-License-Identifier: GPL-3.0-or-later

// A parser for the Gen 3 flash save (the .sav an emulator or a cartridge writes): two slots of 14 sectors of 4096 bytes, each sector
// ending in a footer (section id u16 at 0xFF4, checksum u16 at 0xFF6, signature u32 at 0xFF8, save counter u32 at 0xFFC). The game
// loads the valid slot with the highest counter; a slot is valid only when all its sectors carry the signature, a checksum that
// matches, a section id nobody else in the slot has and the same counter. Used by the crash bench (crash-resume).
// No ROM or RAM address in here: this is the file format, shared by every Gen 3 game.
//
// The checksum covers the section's real data, whose size depends on the section id (and, for ids 0 and 4, on the game family): ids
// 1-3 and 5-12 hold 3968 bytes, id 13 holds 2000, id 0 holds 3876 (FireRed, LeafGreen) or 3884 (Ruby, Sapphire, Emerald), id 4 holds
// 3816 (FireRed, LeafGreen, Ruby, Sapphire) or 3848 (Emerald). Ids 0 and 4 are accepted at any of those lengths: a damaged sector
// passes by chance at about 1 in 30000 (`selfTest` measures it on a real file by flipping bytes).
import { createHash } from 'node:crypto';

export const SECTOR = 4096, SECTORS_PER_SLOT = 14, SLOTS = 2, FLASH_BYTES = SECTOR * SECTORS_PER_SLOT * SLOTS;
export const SIGNATURES = [0x08012025, 0x01121999]; // vanilla; CFRU-based hacks
// Radical Red keeps its own, larger sections: measured on real files of its bench, every sector's checksum covers a length inside these
// ranges (the intersection over the sectors seen); the checksum, the footer, the signature and the counter still have to agree.
const RR = { 0: [2780, 4084], 4: [3476, 3804], 13: [1104, 1324] };
let family = 'vanilla';
export const useFamily = (name) => { family = name === 'rr' ? 'rr' : 'vanilla'; };
// the lengths (as [low, high] ranges, multiples of 4) the checksum of section id may cover
const SIZES = (id) => {
  if (family === 'rr') return [RR[id] || [3968, 4084]];
  return (id === 0 ? [3876, 3884] : id === 4 ? [3816, 3848] : id === 13 ? [2000] : [3968]).map((n) => [n, n]);
};

export const sha1 = (buf) => createHash('sha1').update(buf).digest('hex');
export const isBlank = (buf) => buf.length >= FLASH_BYTES && buf.subarray(0, FLASH_BYTES).every((b) => b === 0xff);

// Does the sum of the first n bytes of the sector (folded to 16 bits) equal ck for a length n this section id has?
function checksumOk(sec, id, ck) {
  const want = SIZES(id);
  let sum = 0;
  for (let n = 4; n <= 4084; n += 4) {
    sum = (sum + sec.readUInt32LE(n - 4)) >>> 0;
    if (want.some(([lo, hi]) => n >= lo && n <= hi) && ((((sum >>> 16) + (sum & 0xffff)) & 0xffff) === ck)) return true;
  }
  return false;
}

// -> { ok, why, slot, counter, slots: [{ valid, counter, why }], hash, size } ; hash = sha1 of the whole file
export function parseSave(buf) {
  const out = { ok: false, why: '', slot: -1, counter: -1, slots: [], hash: sha1(buf), size: buf.length };
  if (buf.length < FLASH_BYTES) { out.why = `the file is ${buf.length} bytes, shorter than ${FLASH_BYTES}`; return out; }
  for (let slot = 0; slot < SLOTS; slot++) {
    const ids = new Set();
    let counter = null, why = '';
    for (let i = 0; i < SECTORS_PER_SLOT && !why; i++) {
      const sec = buf.subarray((slot * SECTORS_PER_SLOT + i) * SECTOR, (slot * SECTORS_PER_SLOT + i + 1) * SECTOR);
      const id = sec.readUInt16LE(0xff4), ck = sec.readUInt16LE(0xff6), sig = sec.readUInt32LE(0xff8), cnt = sec.readUInt32LE(0xffc);
      if (!SIGNATURES.includes(sig)) why = `sector ${i}: no signature`;
      else if (id >= SECTORS_PER_SLOT || ids.has(id)) why = `sector ${i}: section id ${id} out of range or repeated`;
      else if (counter !== null && cnt !== counter) why = `sector ${i}: counter ${cnt}, the slot's is ${counter}`;
      else if (!checksumOk(sec, id, ck)) why = `sector ${i}: checksum`;
      else { ids.add(id); counter = cnt; }
    }
    out.slots.push({ valid: !why, counter: why ? -1 : counter, why });
  }
  const best = out.slots.map((s, i) => ({ ...s, i })).filter((s) => s.valid).sort((a, b) => b.counter - a.counter)[0];
  if (best) { out.ok = true; out.slot = best.i; out.counter = best.counter; } else out.why = out.slots.map((s, i) => `slot ${i}: ${s.why}`).join('; ');
  return out;
}

// Flips one random bit in the real data of one random sector of the slot the game would load: how often does parseSave still accept it?
export function selfTest(buf, rand, tries = 400) {
  const base = parseSave(buf);
  if (!base.ok) return { base: false, tries: 0, accepted: 0 };
  let accepted = 0;
  for (let i = 0; i < tries; i++) {
    const b = Buffer.from(buf);
    const at = (base.slot * SECTORS_PER_SLOT + Math.floor(rand() * SECTORS_PER_SLOT)) * SECTOR;
    const id = b.readUInt16LE(at + 0xff4);
    b[at + Math.floor(rand() * Math.min(...SIZES(id).map((r) => r[0])))] ^= 1 << Math.floor(rand() * 8);
    const p = parseSave(b);
    if (p.ok && p.slot === base.slot) accepted++;
  }
  return { base: true, tries, accepted };
}
