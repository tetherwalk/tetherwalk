// SPDX-License-Identifier: GPL-3.0-or-later

// The mod's own messages as the active ROM prints them: a scenario that looks for one in the console log asks for it by
// key and gets a RegExp built from the string table of the ROM's language (lua/data/text/<lang>.lua, English where the language
// lacks the key, as lib/strings.lua does), never an English literal.
//   msgRe('story.wait_clock')   ->  the English sentence on an English ROM, the Spanish one on BPES
// %s matches any name, %d any number, a line break any run of white space, the ellipsis either "..." or "…".
import { readFileSync, existsSync } from 'node:fs';
import { join } from 'node:path';
import { ROOT } from './emu.mjs';
import { REC } from './addr.mjs';

const unlua = (s) => s.replace(/\\(.)/g, (_, c) => (c === 'n' ? '\n' : c));
function table(lang) {
  const f = join(ROOT, 'lua', 'data', 'text', `${lang}.lua`);
  const out = {};
  if (!existsSync(f)) return out;
  for (const m of readFileSync(f, 'utf8').matchAll(/^\s*\["([^"]+)"\]\s*=\s*"((?:[^"\\]|\\.)*)"/gm)) out[m[1]] = unlua(m[2]);
  return out;
}
const EN = table('en'), OWN = REC.lang === 'en' ? EN : table(REC.lang);

/** The text of a key in the active ROM's language (English if the language lacks it). */
export function msg(key) {
  const s = OWN[key] ?? EN[key];
  if (s === undefined) throw new Error(`msg: no such key ${key}`);
  return s;
}

/** A RegExp matching the message of `key` wherever it appears in a log line. */
export function msgRe(key, flags = '') {
  const src = msg(key).split(/(%[sd%]|\n|\.\.\.|…)/).map((p) => {
    if (p === '%s') return '.+?';
    if (p === '%d') return '\\d+';
    if (p === '%%') return '%';
    if (p === '\n') return '\\s+';
    if (p === '...' || p === '…') return '(?:\\.\\.\\.|…)';
    return p.replace(/[.*+?^${}()|[\]\\]/g, '\\$&').replace(/ +/g, '\\s+');
  }).join('');
  return new RegExp(src, flags);
}

/** A RegExp matching any of several messages (by key), optionally with extra literal alternatives (regex source strings, e.g. a debug log). */
export function msgAny(keys, extra = [], flags = '') {
  return new RegExp([...extra, ...keys.map((k) => msgRe(k).source)].join('|'), flags);
}

/** A message with its %d / %s filled in, for an exact comparison ("Player 2" on an English ROM, "Joueur 2" on BPEF). */
export function msgFmt(key, ...args) {
  let i = 0;
  return msg(key).replace(/%[sd]/g, () => String(args[i++]));
}

/** What the mod calls partner n (note.player: "Player 2", "Joueur 2", ...). */
export const playerName = (n) => msgFmt('note.player', n);
