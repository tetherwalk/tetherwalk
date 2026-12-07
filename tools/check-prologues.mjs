#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// Checks that every orig_* copy in a stub replays the hooked function's first instructions as the ROM has them.
//   COOP_KEEP_ELF=<dir> sh patches/build.sh && node tools/check-prologues.mjs <dir>/<id>.elf <rom.gba>
// An orig_* copy is "the function's first N bytes, then ldr rX,=fn+N|1; bx rX". The script reads fn+N from the copy itself,
// then compares the N bytes instruction by instruction: equal halfwords, or for `ldr rX,[pc,#n]` the same register and the same
// loaded word, or for a `bl` the same target. A wrong copy is a crash the first time the hook runs, so this runs per ROM.
import { readFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { join } from 'node:path';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';

const [elf, romPath] = process.argv.slice(2);
if (!elf || !romPath) { console.error('usage: node tools/check-prologues.mjs <stub.elf> <rom.gba>'); process.exit(2); }
const bin = (t) => (process.env.ARM_GCC_DIR ? join(process.env.ARM_GCC_DIR, t) : t);
const run = (t, args) => {
  const r = spawnSync(bin(t), args, { encoding: 'buffer', maxBuffer: 1 << 26, windowsHide: true });
  if (r.status !== 0) { console.error(`${t} failed: ${r.stderr}`); process.exit(2); }
  return r.stdout;
};
const rom = readFileSync(romPath);
// the stub's bytes by address: the .text section of the ELF (objcopy -O binary from the lowest address)
const tmp = mkdtempSync(join(tmpdir(), 'prologues-'));
run('arm-none-eabi-objcopy', ['-O', 'binary', elf, join(tmp, 'stub.bin')]);
const text = readFileSync(join(tmp, 'stub.bin'));
rmSync(tmp, { recursive: true });
const syms = run('arm-none-eabi-nm', [elf]).toString('latin1').split(/\r?\n/)
  .map((l) => l.match(/^([0-9a-f]{8}) (\w) (\S+)$/)).filter(Boolean).map((m) => [m[3], parseInt(m[1], 16) & ~1, m[2]]);
const base = Math.min(...syms.map(([, a]) => a).filter((a) => a >= 0x08000000)); // the stub's first byte (its header)
const at = (buf, off) => buf.readUInt16LE(off);
const pcWord = (buf, off, h) => buf.readUInt32LE(((off + 4) & ~3) + (h & 0xFF) * 4);
const blTarget = (buf, off, addr) => {
  const hi = at(buf, off), lo = at(buf, off + 2);
  if ((hi & 0xF800) !== 0xF000 || (lo & 0xF800) !== 0xF800) return null;
  let d = ((hi & 0x7FF) << 12) | ((lo & 0x7FF) << 1);
  if (d & 0x400000) d -= 0x800000;
  return addr + 4 + d;
};
let bad = 0, n = 0;
for (const [name, addr] of syms.filter(([s, , t]) => s.startsWith('orig_') && /[tT]/.test(t))) {
  const s = addr - base;
  // find the exit: ldr rX,[pc,#n]; bx rX with a ROM address
  let end = -1;
  for (let o = s; o < s + 32; o += 2) {
    const h = at(text, o); // ldr rX,[pc,#n]; bx rX
    if ((h & 0xF800) === 0x4800 && at(text, o + 2) === (0x4700 | (((h >> 8) & 7) << 3))) { end = o; break; }
  }
  if (end < 0) { console.log(`?? ${name}: no ldr rX/bx rX exit`); bad++; continue; }
  const target = pcWord(text, end, at(text, end)) & ~1;
  if (target < 0x08000000 || target >= 0x0A000000) { console.log(`?? ${name}: exit to 0x${target.toString(16)}`); bad++; continue; }
  // the copied bytes are [s, end); a copy that makes a call itself (bl to a ldr r3 + bx r3 pair) skips that BL in the ROM
  // the hooked entry is 4-aligned and the copy covers its first 8-11 bytes, or 12 for an "entry3" hook (lua/lib/loader.lua)
  const walk = (start) => {
    let o = s, r = start;
    const diffs = [];
    while (o < end) {
      const h = at(text, o);
      if ((h & 0xF800) === 0x4800) { // ldr rX,[pc,#n]
        const rh = at(rom, r);
        if ((rh & 0xF800) === 0x4800 && (rh & 0x0700) === (h & 0x0700) && pcWord(rom, r, rh) === pcWord(text, o, h)) { o += 2; r += 2; continue; }
        // the stub's ldr r3,=callee; bl helper (bx r3) stands for the ROM's bl callee
        const callee = pcWord(text, o, h) & ~1;
        if (((h >> 8) & 7) === 3 && blTarget(rom, r, r + 0x08000000) === callee && blTarget(text, o + 2, base + o + 2) !== null) {
          o += 6; r += 4; continue;
        }
        diffs.push(`+${o - s}`); o += 2; r += 2; continue;
      }
      if (at(rom, r) !== h) diffs.push(`+${o - s}`);
      o += 2; r += 2;
    }
    return { start, diffs, r };
  };
  const starts = [((target - 8) & ~3) - 0x08000000];
  if (((target - 12) & 3) === 0) starts.push(target - 12 - 0x08000000);
  const ok = (w) => w.diffs.length === 0 && w.r === target - 0x08000000;
  const tries = starts.map(walk);
  const { start: romStart, diffs, r } = tries.find(ok) ?? tries[0];
  n++;
  if (diffs.length || r !== target - 0x08000000) {
    bad++;
    console.log(`BAD ${name} -> 0x${(romStart + 0x08000000).toString(16)}: differs at ${diffs.join(' ') || '(length)'}`);
  }
}
console.log(`${n} orig_* copies checked, ${bad} wrong`);
process.exit(bad ? 1 : 0);
