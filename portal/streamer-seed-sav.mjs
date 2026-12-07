// SPDX-License-Identifier: GPL-3.0-or-later

// How many Pokemon the newest save slot of a .sav holds (the seed game of portal/streamer-real-rom.test.mjs must have its starter).
// A seed saved with an empty party (a run starved of CPU) would be cached and make every later run red, so the seed step and
// the test both validate it with this. Emerald keeps the party count at +0x234 of save sector 1, FireRed/LeafGreen at +0x34.
import { readFileSync, openSync, readSync, closeSync } from 'node:fs';

export function romGameCode(rom) {
  const fd = openSync(rom, 'r'), b = Buffer.alloc(4);
  try { readSync(fd, b, 0, 4, 0xAC); } finally { closeSync(fd); }
  return b.toString('latin1');
}

export function savPartyCount(sav, rom) {
  const b = readFileSync(sav), off = romGameCode(rom) === 'BPEE' ? 0x234 : 0x34;
  let best = -1, count = 0;
  for (let s = 0; s < 28 && (s + 1) * 4096 <= b.length; s++) {
    const o = s * 4096;
    if (b.readUInt16LE(o + 0xFF4) !== 1 || b.readUInt32LE(o + 0xFF8) !== 0x08012025) continue;
    const c = b.readUInt32LE(o + 0xFFC);
    if (c > best) { best = c; count = b.readUInt32LE(o + off); }
  }
  return best < 0 ? 0 : count;
}
