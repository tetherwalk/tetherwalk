// SPDX-License-Identifier: GPL-3.0-or-later

// A small GDScript lexer for the portal's translation tooling (lang.mjs): finds the double-quoted string literals of a source,
// skipping comments, with the position of each and the GDScript escapes resolved. Single-quoted strings carry Lua code in the portal and are skipped.
export function literals(src, file = '') {
  const out = [];
  let i = 0;
  const n = src.length;
  while (i < n) {
    const c = src[i];
    if (c === '#') { while (i < n && src[i] !== '\n') i++; continue; }
    if (c === "'") { // single quotes carry Lua code in the portal: skipped, never translated
      i++;
      while (i < n && src[i] !== "'") i += src[i] === '\\' ? 2 : 1;
      i++;
      continue;
    }
    if (c === '"') {
      const start = i;
      i++;
      let val = '';
      while (i < n && src[i] !== '"') {
        if (src[i] === '\\') {
          const e = src[i + 1];
          val += e === 'n' ? '\n' : e === 't' ? '\t' : e;
          i += 2;
        } else val += src[i++];
      }
      out.push({ start, end: i + 1, value: val, raw: src.slice(start, i + 1) });
      i++;
      continue;
    }
    i++;
  }
  return out;
}

// GDScript literal source for a string value
export function quote(v) {
  return '"' + v.replace(/\\/g, '\\\\').replace(/"/g, '\\"').replace(/\n/g, '\\n').replace(/\t/g, '\\t') + '"';
}
