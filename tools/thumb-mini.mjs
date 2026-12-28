// SPDX-License-Identifier: GPL-3.0-or-later

// A small Thumb-1 interpreter for the generator's witnesses: it runs one leaf-like function of the image, with its
// calls answered by the caller (calls: { [address]: (regs) => r0 }), until the function returns (a bx, or a pop into pc). Only the
// register forms a compiled C function of a few branches uses are decoded (shifts by an immediate, add/sub, the 8-bit immediates,
// the ALU operations, mov and cmp between registers, pc-relative loads, stores and loads by an immediate offset, branches and bl);
// anything else throws, so a witness never passes on an instruction it did not understand. Memory: the image for loads in ROM, the
// stores the function made (returned as stores: { address: { value, bytes } }); a load from anywhere else throws.
// ram: what the witness puts in RAM for the function to read, one byte per address ({ address: value }).
// other: the answer to a call the calls map does not name (none by default: such a call throws).
const ROM = 0x08000000;

export function runThumb(img, fn, { regs = {}, calls = {}, other = null, patch = {}, ram = {}, limit = 2000 } = {}) {
  const stores = {};
  for (const [a, v] of Object.entries(ram)) stores[a] = { value: v & 0xFF, bytes: 1 };
  const r = new Array(16).fill(0);
  for (const [k, v] of Object.entries(regs)) r[+k] = v >>> 0;
  let N = 0, Z = 0, C = 0, V = 0;
  const hw = (a) => (patch[a] ?? img.readUInt16LE(a - ROM));
  const w32 = (a) => img.readUInt32LE(a - ROM);
  const nz = (v) => { N = v >>> 31; Z = v === 0 ? 1 : 0; };
  const add = (a, b, c = 0) => { const s = a + b + c; const v = s >>> 0; C = s > 0xFFFFFFFF ? 1 : 0; V = ((~(a ^ b) & (a ^ v)) >>> 31) & 1; nz(v); return v; };
  const sub = (a, b, c = 1) => add(a, (~b) >>> 0, c);
  const cond = (c) => [Z, !Z, C, !C, N, !N, V, !V, C && !Z, !C || Z, N === V, N !== V, !Z && N === V, Z || N !== V][c];
  let pc = fn & ~1;
  for (let steps = 0; steps < limit; steps++) {
    const op = hw(pc), next = pc + 2;
    const rd = op & 7, rs = (op >> 3) & 7;
    if (op < 0x1800) { // lsls, lsrs, asrs by an immediate
      const sh = (op >> 6) & 31, kind = op >> 11, v = r[rs];
      let out;
      if (kind === 0) { if (sh) C = (v >>> (32 - sh)) & 1; out = (v << sh) >>> 0; }
      else if (kind === 1) { const s = sh || 32; C = (v >>> (s - 1)) & 1; out = s === 32 ? 0 : v >>> s; }
      else { const s = sh || 32; C = (v >> (s - 1)) & 1; out = (s === 32 ? v >> 31 : v >> s) >>> 0; }
      r[rd] = out; nz(out); pc = next; continue;
    }
    if (op < 0x2000) { // add / sub, a register or a 3-bit immediate
      const isImm = (op >> 10) & 1, isSub = (op >> 9) & 1, b = isImm ? (op >> 6) & 7 : r[(op >> 6) & 7];
      r[rd] = isSub ? sub(r[rs], b) : add(r[rs], b); pc = next; continue;
    }
    if (op < 0x4000) { // movs, cmp, adds, subs with an 8-bit immediate
      const k = (op >> 11) & 3, d = (op >> 8) & 7, imm = op & 0xFF;
      if (k === 0) { r[d] = imm; nz(imm); } else if (k === 1) sub(r[d], imm); else if (k === 2) r[d] = add(r[d], imm); else r[d] = sub(r[d], imm);
      pc = next; continue;
    }
    if (op < 0x4400) { // the ALU operations
      const k = (op >> 6) & 15, a = r[rd], b = r[rs];
      let v;
      switch (k) {
        case 0: v = (a & b) >>> 0; nz(v); r[rd] = v; break; // ands
        case 1: v = (a ^ b) >>> 0; nz(v); r[rd] = v; break; // eors
        case 2: case 3: case 4: case 7: { // lsls, lsrs, asrs, rors by a register (its low byte)
          const s = b & 0xFF;
          if (s === 0) v = a;
          else if (k === 2) { C = s <= 32 ? (s === 32 ? a & 1 : (a >>> (32 - s)) & 1) : 0; v = s >= 32 ? 0 : (a << s) >>> 0; }
          else if (k === 3) { C = s <= 32 ? (a >>> (s - 1)) & 1 : 0; v = s >= 32 ? 0 : a >>> s; }
          else if (k === 4) { C = s >= 32 ? a >>> 31 : (a >> (s - 1)) & 1; v = (s >= 32 ? a >> 31 : a >> s) >>> 0; }
          else { const t = s & 31; v = t ? ((a >>> t) | (a << (32 - t))) >>> 0 : a; C = v >>> 31; }
          nz(v); r[rd] = v; break;
        }
        case 5: r[rd] = add(a, b, C); break; // adcs
        case 6: r[rd] = sub(a, b, C); break; // sbcs
        case 8: nz((a & b) >>> 0); break; // tst
        case 9: r[rd] = sub(0, b); break; // negs
        case 10: sub(a, b); break; // cmp
        case 11: add(a, b); break; // cmn
        case 12: v = (a | b) >>> 0; nz(v); r[rd] = v; break; // orrs
        case 13: v = Math.imul(a, b) >>> 0; nz(v); r[rd] = v; break; // muls
        case 14: v = (a & ~b) >>> 0; nz(v); r[rd] = v; break; // bics
        case 15: v = (~b) >>> 0; nz(v); r[rd] = v; break; // mvns
        default: throw new Error(`thumb-mini: ALU op ${k} at 0x${pc.toString(16)}`);
      }
      pc = next; continue;
    }
    if (op < 0x4800) { // hi-register mov / cmp / add, and bx
      const k = (op >> 8) & 3, d = (op & 7) | ((op >> 4) & 8), s = (op >> 3) & 15;
      if (k === 3) return { r0: r[0], steps, stores };
      if (k === 2) r[d] = r[s]; else if (k === 1) sub(r[d], r[s]); else r[d] = (r[d] + r[s]) >>> 0;
      pc = next; continue;
    }
    if (op < 0x5000) { r[(op >> 8) & 7] = w32(((pc + 4) & ~3) + (op & 0xFF) * 4); pc = next; continue; } // ldr rd, [pc, #imm]
    if (op >= 0x6000 && op < 0x9000) { // str / ldr, strb / ldrb, strh / ldrh [rb, #imm]
      const k = (op >> 11) - 0x0C, imm = (op >> 6) & 31, bytes = k < 2 ? 4 : k < 4 ? 1 : 2, a = (r[rs] + imm * bytes) >>> 0, load = k & 1;
      if (load) {
        if (stores[a]?.bytes === bytes) r[rd] = stores[a].value;
        else if (a >= ROM && a + bytes <= ROM + img.length) r[rd] = bytes === 4 ? w32(a) : bytes === 2 ? img.readUInt16LE(a - ROM) : img[a - ROM];
        else throw new Error(`thumb-mini: a load from 0x${a.toString(16)} at 0x${pc.toString(16)}`);
      } else stores[a] = { value: bytes === 4 ? r[rd] : r[rd] & (bytes === 2 ? 0xFFFF : 0xFF), bytes };
      pc = next; continue;
    }
    if ((op & 0xF600) === 0xB400) { // push / pop
      if ((op & 0x0800) && (op & 0x0100)) return { r0: r[0], steps, stores }; // pop {..., pc}
      pc = next; continue;
    }
    if (op >= 0xD000 && op < 0xDE00) { // a conditional branch
      const off = ((op & 0xFF) << 24 >> 23);
      pc = cond((op >> 8) & 15) ? pc + 4 + off : next; continue;
    }
    if (op >= 0xE000 && op < 0xE800) { pc = pc + 4 + ((op & 0x7FF) << 21 >> 20); continue; } // b
    if (op >= 0xF000 && op < 0xF800) { // bl
      const lo = hw(pc + 2);
      if ((lo & 0xF800) !== 0xF800) throw new Error(`thumb-mini: a bl without its second half at 0x${pc.toString(16)}`);
      const to = (pc + 4 + (((op & 0x7FF) << 21 >> 9) | ((lo & 0x7FF) << 1))) >>> 0;
      const f = calls[to] ?? other;
      if (!f) throw new Error(`thumb-mini: a call to 0x${to.toString(16)} at 0x${pc.toString(16)} nobody answers`);
      r[0] = f(r) >>> 0; r[1] = r[2] = r[3] = 0; // the caller-saved registers are not kept across a call
      pc += 4; continue;
    }
    throw new Error(`thumb-mini: 0x${op.toString(16)} at 0x${pc.toString(16)} is not decoded`);
  }
  throw new Error(`thumb-mini: no return within ${limit} steps from 0x${fn.toString(16)}`);
}
