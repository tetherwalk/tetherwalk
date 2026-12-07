// SPDX-License-Identifier: GPL-3.0-or-later

// The matcher for a hack that KEEPS its base game's addresses (a CFRU build on FireRed, such as Radical Red).
// tools/sig-match.mjs finds where a moved build put each function; here nothing moved, so each item
// of the reference build is asked one question instead: is the image's copy at the same address, and how was it changed?
//
//   function  same     the image holds the reference's bytes at that address
//             entry    the first bytes are CFRU's veneer "ldr rX,[pc,#n]; bx rX" (the hack's replacement; `target` is its literal)
//             inside   the entry is the reference's but later halfwords differ (`runs`: "+off:len")
//   data      ROM data kept only when the image's bytes equal the reference's over the symbol's size; else it is not answered
//             (a moved or edited table is a pin of the game config, witnessed in the image)
//             RAM  the reference's address (the hack links against the same RAM map; the free spans were measured, and
//             cross-checked with sig-match's pool votes)
//
// run() answers the same shape as sig-match's run(): { out: [{ it, ref, r: { to, how, high } }], survey, M: { res }, missing },
// plus `status` (item -> { state, target, runs }) for the data file that lists what the hack changed. Every function the
// image holds at its reference address is a high answer: the address is right whatever the hack did to the body, and the
// state says what the stub can rely on.
const ROM = 0x08000000;
const inRom = (v) => v >= ROM && v < ROM + 0x02000000;
const isRam = (v) => (v >= 0x02000000 && v < 0x02040000) || (v >= 0x03000000 && v < 0x03008000);

// "ldr rX, [pc, #n]; bx rX" at the entry (CFRU lays the hook as a 4-byte veneer and the literal after it, 4-aligned), possibly
// behind a nop for the alignment; null when the entry is not one
export function entryVeneer(B, a) {
  const o = a - ROM;
  for (const skip of [0, 2]) {
    const h0 = B.readUInt16LE(o + skip), h1 = B.readUInt16LE(o + skip + 2);
    if ((h0 & 0xF800) === 0x4800 && (h1 & 0xFF87) === 0x4700 && ((h1 >> 3) & 15) === ((h0 >> 8) & 7)) {
      const lit = (a + skip + 4 + (h0 & 0xFF) * 4) & ~3;
      return { skip, target: B.readUInt32LE(lit - ROM) >>> 0 };
    }
  }
  return null;
}

// the runs of differing bytes of [a, a+n): "+0xOFF:len"
export function diffRuns(R, T, a, n) {
  const runs = [];
  let from = -1;
  for (let i = 0; i <= n; i++) {
    const d = i < n && R[a - ROM + i] !== T[a - ROM + i];
    if (d && from < 0) from = i;
    else if (!d && from >= 0) { runs.push([from, i - from]); from = -1; }
  }
  return runs;
}

// items: { name, kind (fn | data), key (reference address, Thumb bit off) }; entryOf(it) -> the reference's .sym entry or null
export function runKept(R, T, items, entryOf) {
  const out = [], res = new Map(), status = new Map(), missing = [];
  for (const it of items) {
    const e = entryOf(it) ?? { addr: it.key, size: 0, span: 0, name: it.name, local: false };
    const a = it.key, span = e.span || e.size || 0;
    let r;
    if (it.kind === 'fn' && inRom(a)) {
      const n = span || 8, runs = diffRuns(R, T, a, Math.min(n, R.length - (a - ROM)));
      let st;
      if (!runs.length) st = { state: 'same' };
      else {
        const v = entryVeneer(T, a), rv = entryVeneer(R, a);
        st = v && !rv && runs[0][0] < 8 ? { state: 'entry', target: v.target } : { state: 'inside' };
        st.runs = runs.map(([o, l]) => `+0x${o.toString(16)}:${l}`);
        st.diffs = runs.reduce((s, x) => s + x[1], 0);
      }
      st.size = n; st.sized = span > 0;
      status.set(it, st);
      const how = st.state === 'same' ? 'kept (same bytes)' : st.state === 'entry' ? `kept (hooked at the entry, to 0x${st.target.toString(16).toUpperCase()})` : `kept (edited in place: ${st.runs.slice(0, 4).join(' ')}${st.runs.length > 4 ? ' ...' : ''})`;
      r = { to: a, how, high: true, state: st.state };
      res.set(a & ~1, r);
    } else if (isRam(a)) {
      r = { to: a, how: 'kept (RAM)', high: true };
    } else if (inRom(a)) {
      const n = span;
      if (!n) r = { to: null, how: 'kept? no size in the reference .sym', high: false };
      else {
        const runs = diffRuns(R, T, a, Math.min(n, R.length - (a - ROM)));
        r = runs.length ? { to: null, how: `the image's bytes differ from the reference's at ${runs.length} runs (${runs.reduce((s, x) => s + x[1], 0)} of ${n} bytes)`, high: false }
          : { to: a, how: 'kept (same bytes)', high: true };
      }
    } else r = { to: null, how: 'not a ROM or RAM address', high: false };
    out.push({ it, ref: e, r });
  }
  return { out, survey: {}, M: { res }, missing, status };
}
