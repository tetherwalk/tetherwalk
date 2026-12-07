// SPDX-License-Identifier: GPL-3.0-or-later

// Turns a harness bench state (an mGBA PNG state, <name>.ss0) into the raw state buffer the portal's core loads with
// emu:loadStateBuffer: the PNG's "gbAs" chunk holds the zlib-deflated state struct.
// Usage: node png-state.mjs <in.ss0> <out.raw>
import { readFileSync, writeFileSync } from 'node:fs';
import { inflateSync } from 'node:zlib';

const [inp, out] = process.argv.slice(2);
if (!inp || !out) {
  console.error('usage: node png-state.mjs <in.ss0> <out.raw>');
  process.exit(2);
}
const d = readFileSync(inp);
let i = 8;
while (i < d.length) {
  const len = d.readUInt32BE(i);
  if (d.toString('latin1', i + 4, i + 8) === 'gbAs') {
    const raw = inflateSync(d.subarray(i + 8, i + 8 + len));
    writeFileSync(out, raw);
    console.log(`${out}: ${raw.length} bytes`);
    process.exit(0);
  }
  i += 12 + len;
}
console.error('no gbAs chunk: not an mGBA PNG state');
process.exit(1);
