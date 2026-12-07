// SPDX-License-Identifier: GPL-3.0-or-later

// The text sites of a script, in a deterministic walk, for tools/gen-sibs.mjs.
// A site is where a script loads the pointer of a text: `msgbox` compiles to `loadword 0, <ptr>; callstd <type>` and `message`
// is opcode 0x67 `<ptr>`. The walk is depth first in discovery order (a branch is walked where its goto_if / call_if stands, then
// the script goes on), so the n-th site of a root is the same beat in every ROM of a game family: translations and revisions
// move the addresses, never the script's shape. Every branch is taken (this is "what can this script say", as analyse does).

// -> [{ at, ptr, op: 'msgbox' | 'message', type }] : `at` is the address of the 4 pointer bytes, `type` the callstd id of a msgbox
export function textSites(g, rootAddr, maxDepth = 12) {
  const cmds = g.data.cmds;
  const sites = [], seen = new Set();
  const walk = (start, depth) => {
    if (depth > maxDepth) return;
    let a = start;
    for (let steps = 0; steps < 5000; steps++) {
      if (seen.has(a) || !g.ok(a)) return;
      seen.add(a);
      const c = cmds[g.r8(a)];
      if (!c) return;
      let len = c.len, end = false;
      const name = c.name;
      if (name === 'trainerbattle') {
        const type = g.r8(a + 1), t = g.data.tb[type];
        if (!t) return;
        len = 6 + 4 * t.n;
        if (t.script >= 0) walk(g.r32(a + 6 + 4 * t.script), depth + 1);
      } else if (name === 'goto') {
        a = g.r32(a + 1);
        continue;
      } else if (name === 'call') {
        walk(g.r32(a + 1), depth + 1);
      } else if (name === 'goto_if' || name === 'call_if') {
        walk(g.r32(a + 2), depth + 1);
      } else if (name === 'loadword' && g.r8(a + 1) === 0 && cmds[g.r8(a + 6)]?.name === 'callstd') {
        sites.push({ at: a + 2, ptr: g.r32(a + 2), op: 'msgbox', type: g.r8(a + 7) });
      } else if (name === 'message') {
        sites.push({ at: a + 1, ptr: g.r32(a + 1), op: 'message', type: 0 });
      } else if (name === 'callnative' && g.data.natives?.[g.r32(a + 1) & ~1]) {
        const nat = g.data.natives[g.r32(a + 1) & ~1];
        let w = nat.flagsAt >= 0 ? g.r32(a + 5 + nat.flagsAt) ?? 0 : 0, bits = 0;
        for (; w; w >>>= 1) bits += w & 1;
        len = 5 + nat.len + 2 * bits;
      } else if (/^warp/.test(name) && cmds[g.r8(a + len)]?.name === 'waitstate') {
        end = true;
      } else if (/^(end|return|endram|returnram|gotostd)$/.test(name)) {
        end = true;
      }
      if (len === null || len === undefined) return;
      if (end) return;
      a += len;
    }
  };
  walk(rootAddr, 0);
  return sites;
}

// The root of a story label (storyscan.lua scripts: "g.m:o3" -> "Label"): { key, addr } of the map event that carries it
export function rootOfLabel(g, mapRoots, label) {
  const key = Object.entries(g.data.scripts).find(([, l]) => l === label)?.[0];
  if (!key) return null;
  const map = g.maps.find((m) => key.startsWith(`${m.key}:`));
  if (!map) return null;
  const r = mapRoots(g, map).find((x) => x.key === key);
  return r ? { key, addr: r.addr } : null;
}

// The text of a pointer in the dump, as ASCII for a comparison (letters, digits and a few marks; anything else is '~'); up to 0xFF
export function decodeAscii(g, ptr, max = 400) {
  let out = '';
  for (let i = 0; i < max; i++) {
    const b = g.r8(ptr + i);
    if (b === undefined || b === 0xff) break;
    if (b === 0x00) out += ' ';
    else if (b >= 0xbb && b <= 0xd4) out += String.fromCharCode(65 + b - 0xbb);
    else if (b >= 0xd5 && b <= 0xee) out += String.fromCharCode(97 + b - 0xd5);
    else if (b >= 0xa1 && b <= 0xaa) out += String.fromCharCode(48 + b - 0xa1);
    else if (b === 0xab) out += '!';
    else if (b === 0xac) out += '?';
    else if (b === 0xad) out += '.';
    else if (b === 0xb4) out += "'";
    else if (b === 0xb8) out += ',';
    else if (b === 0xfe || b === 0xfa) out += '/';
    else if (b === 0xfb) out += '|';
    else if (b === 0xfc || b === 0xfd) { out += `<${b.toString(16)}>`; i++; }
    else out += '~';
  }
  return out;
}
