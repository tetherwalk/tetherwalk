// SPDX-License-Identifier: GPL-3.0-or-later

import { ROM } from './sig-match.mjs';

const hw = (img, o) => img.readUInt16LE(o);
const sext = (v, bits) => (v & (1 << (bits - 1)) ? v - (1 << bits) : v);

const isBL = (img, o) => o + 4 <= img.length && (hw(img, o) & 0xF800) === 0xF000 && (hw(img, o + 2) & 0xF800) === 0xF800;
const blTo = (img, o) => { let off = ((hw(img, o) & 0x7FF) << 12) | ((hw(img, o + 2) & 0x7FF) << 1); if (off & 0x400000) off -= 0x800000; return o + 4 + off; };
const isUncond = (x) => (x & 0xF800) === 0xE000;
const isCond = (x) => (x & 0xF000) === 0xD000 && ((x >> 8) & 0xF) < 0xE;
const condTo = (x, o) => o + 4 + sext(x & 0xFF, 8) * 2;
const uncondTo = (x, o) => o + 4 + sext(x & 0x7FF, 11) * 2;

// where the site's own non-link path starts (an offset in the image), or null. The pair is the target of a branch taken when
// gBattleTypeFlags has the link bit; the non-link path is what that branch skips: the fall-through of the conditional branch
// that targets the pair, else the branch right before the pair (a far jump is a BL pair the compiler's long-jump veneer uses).
function nonLinkEntry(img, o) {
  for (let k = 2; k <= 0x30; k += 2) { const x = hw(img, o - k); if (isCond(x) && condTo(x, o - k) === o) return o - k + 2; }
  const p1 = hw(img, o - 2);
  if (isUncond(p1)) return uncondTo(p1, o - 2);
  if (isCond(p1)) return condTo(p1, o - 2);
  if (isBL(img, o - 4)) return blTo(img, o - 4);
  return null;
}
// follows the path (short jumps and long-jump BL pairs) to the first register shift `lsls rd, rs` and names the register that
// holds the battler there: rs, or the register rs was just copied from (mov / movs); { reg, load } when the path loaded rs
// itself with `ldrb rs, [rN, #imm]` (load = { base: N, imm })
function battlerReg(img, entry) {
  const alias = new Map(), load = new Map();
  let p = entry;
  for (let n = 0; n < 24 && p >= 0 && p + 4 <= img.length; n++) {
    const h = hw(img, p);
    if (isBL(img, p)) { p = blTo(img, p); continue; }
    if (isUncond(h)) { p = uncondTo(h, p); continue; }
    if ((h & 0xFFC0) === 0x4080) {
      const rs = (h >> 3) & 7;
      return load.has(rs) ? { reg: rs, load: load.get(rs) } : { reg: alias.get(rs) ?? rs };
    }
    if ((h & 0xFF00) === 0x4600) alias.set(((h >> 4) & 8) | (h & 7), ((h >> 3) & 8) | ((h >> 3) & 7));
    else if ((h & 0xF800) === 0x0000) alias.set(h & 7, (h >> 3) & 7);
    else if ((h & 0xF800) === 0x7800) { load.set(h & 7, { base: (h >> 3) & 7, imm: (h >> 6) & 0x1F }); alias.delete(h & 7); }
    p += 2;
  }
  return null;
}

// true when the function around the site at offset `o` never uses lr as a register between its `push {.., lr}` and the next
// function: a `bl` at the site (the fix of an inlined mark) then costs it nothing
export function lrFree(img, o) {
  let p = o;
  while (p > 0 && p > o - 0x4000 && (hw(img, p) & 0xFF00) !== 0xB500) p -= 2;
  if (p < 0 || (hw(img, p) & 0xFF00) !== 0xB500) return false;
  for (let a = p + 2; a < img.length - 2 && (hw(img, a) & 0xFF00) !== 0xB500 && a < p + 0x4000; a += 2) {
    const h = hw(img, a);
    if ((h & 0xFC00) === 0x4400 && ((h >> 8) & 3) !== 3 && ((((h >> 4) & 8) | (h & 7)) === 14 || ((h >> 3) & 0xF) === 14)) return false;
  }
  return true;
}

// every site of `img` (a Buffer of the ROM at `ROM`), given the address of gBattleControllerExecFlags; sorted by address
export function scanLinkMark(img, flags, { end = 0x01800000 } = {}) {
  const out = [];
  for (let o = 0x30; o + 4 < Math.min(img.length, end); o += 2) {
    const h = hw(img, o), rx = (h >> 8) & 7;
    if ((h & 0xF8FF) !== 0x2080 || hw(img, o + 2) !== (0x0540 | (rx << 3) | rx)) continue;
    let found = false;
    for (let k = 2; k <= 0x30 && !found; k += 2) {
      const p = hw(img, o - k);
      if ((p & 0xF800) !== 0x4800) continue;
      const a = ((o - k + 4) & ~3) + (p & 0xFF) * 4;
      found = a + 4 <= img.length && img.readUInt32LE(a) === (flags >>> 0);
    }
    if (!found) continue;
    const e = nonLinkEntry(img, o), b = e == null ? null : battlerReg(img, e);
    const site = { at: ROM + o, shiftReg: `r${rx}`, battler: b == null ? null : `r${b.reg}` };
    if (b?.load) site.load = { base: `r${b.load.base}`, imm: b.load.imm };
    if (e != null) site.nonLink = ROM + e;
    out.push(site);
  }
  return out;
}
