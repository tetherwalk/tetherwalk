// SPDX-License-Identifier: GPL-3.0-or-later

// The value of an enumerator in a pret C source file (an enum no header exports, e.g. the anonymous one in src/battle_main.c).
// The generator uses it for config entries { enum: 'src/file.c', name: 'NAME' } so a per-game value is read from that game's
// own tree, never branched on the game code. Supports implicit numbering and plain decimal/hex `= N`.
export function cEnumValue(source, name) {
  const text = source.replace(/\/\*[\s\S]*?\*\//g, '').replace(/\/\/.*$/gm, '');
  for (const m of text.matchAll(/\benum\b\s*\w*\s*\{([^}]*)\}/g)) {
    let next = 0;
    for (const raw of m[1].split(',')) {
      const e = raw.trim().match(/^(\w+)(?:\s*=\s*(-?(?:0x[0-9a-fA-F]+|\d+)))?$/);
      if (!e) { if (raw.trim()) next = NaN; continue; }
      if (e[2] !== undefined) next = Number(e[2]);
      if (e[1] === name) { if (Number.isNaN(next)) throw new Error(`${name}: value not computable`); return next; }
      next += 1;
    }
  }
  throw new Error(`enumerator ${name} not found`);
}
