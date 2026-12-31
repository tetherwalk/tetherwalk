// SPDX-License-Identifier: GPL-3.0-or-later

// Pure parts of the askers' sweep (harness/side-askers.mjs, harness/side-sweep.mjs): the lines of its list and what two
// readings of one game differ in. No ROM, no emulator: harness/lib/side-sweep.test.mjs runs them alone.

export const familyOfGame = (game) => (game === 'bpee' ? 'emerald' : 'frlg');

export const EXT_FLAGS_BASE = 0x900; // the first flag of Radical Red's own flag array
const VARS_BASE = 0x4000;
// the engine's temporary and scratch variables move with any script
const NOISE = /^v40(0[0-9a-f]|2[0-9a-f]|3[0-9a-f])=/;

// '+<flag>' set and '-<flag>' cleared between two flag arrays, the first bit being flag `base`
export function flagChanges(before, after, base = 0) {
  const out = [];
  for (let i = 0; i < before.length; i++) {
    if (before[i] === after[i]) continue;
    for (let bit = 0; bit < 8; bit++) {
      if (!(((before[i] ^ after[i]) >> bit) & 1)) continue;
      const sign = (after[i] >> bit) & 1 ? '+' : '-';
      out.push(sign + (base + i * 8 + bit).toString(16));
    }
  }
  return out;
}

// 'v<var>=<new value>' for each variable that moved between two variable arrays (two bytes each)
export function varChanges(before, after) {
  const out = [];
  for (let i = 0; i < before.length; i += 2) {
    if (before.readUInt16LE(i) === after.readUInt16LE(i)) continue;
    out.push(`v${(VARS_BASE + i / 2).toString(16)}=${after.readUInt16LE(i)}`);
  }
  return out;
}

// What moved between two readings { flags, ext, vars } of one game, the temporary variables left out
export function readingChanges(before, after) {
  const all = [
    ...flagChanges(before.flags, after.flags),
    ...flagChanges(before.ext, after.ext, EXT_FLAGS_BASE),
    ...varChanges(before.vars, after.vars),
  ];
  return all.filter((x) => !NOISE.test(x));
}

// 'i/n': this run plays every n-th line of the list, from line i
export function parseSlice(text) {
  const [index, count] = text.split('/').map(Number);
  if (!Number.isInteger(index) || !Number.isInteger(count) || index < 0 || index >= count) throw new Error(`--slice i/n, not ${text}`);
  return { index, count };
}
export function sliceOf(text, { index, count }) {
  return text.split('\n').filter(Boolean).filter((_, i) => i % count === index);
}

// one line of the list: '<Map>#<lid> <script address in hex>'
export const listLine = (map, lid, script) => `${map}#${lid} ${script.toString(16)}`;
export function parseRef(line) {
  const [ref] = line.split(' ');
  const cut = ref.lastIndexOf('#');
  return { ref, name: ref.slice(0, cut), lid: Number(ref.slice(cut + 1)) };
}

// The flags a script both asks about and sets (what it gave already): cleared, the person starts anew. `rom` = { ok, r8, r16, r32, cmds, tb }
export function ownFlags(address, { ok, r8, r16, r32, cmds, tb }) {
  const seen = new Set(), queue = [address], asked = new Set(), set = new Set();
  while (queue.length) {
    let at = queue.pop();
    for (let n = 0; n < 400 && ok(at) && !seen.has(at); n++) {
      seen.add(at);
      const cmd = cmds[r8(at)];
      if (!cmd) break;
      if (cmd.name === 'checkflag') asked.add(r16(at + 1));
      if (cmd.name === 'setflag') set.add(r16(at + 1));
      if (cmd.name === 'goto' || cmd.name === 'call') queue.push(r32(at + 1));
      if (cmd.name === 'goto_if' || cmd.name === 'call_if') queue.push(r32(at + 2));
      if (['end', 'return', 'goto'].includes(cmd.name)) break;
      at += cmd.name === 'trainerbattle' ? 6 + 4 * (tb[r8(at + 1)]?.n ?? 2) : cmd.len;
    }
  }
  return [...asked].filter((f) => set.has(f));
}
