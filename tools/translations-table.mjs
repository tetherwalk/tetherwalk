// SPDX-License-Identifier: GPL-3.0-or-later

// Prints the table of.md (all messages, five languages) from lua/data/text/*.lua:  node tools/translations-table.mjs
import { readFileSync } from 'node:fs';
const dir = new URL('../lua/data/text/', import.meta.url);
const parse = (l) => { const o = {}; for (const m of readFileSync(new URL(l + '.lua', dir), 'utf8').matchAll(/^\s*\["([^"]+)"\] = "((?:[^"\\]|\\.)*)",?/gm)) o[m[1]] = m[2]; return o; };
const LANGS = ['en', 'es', 'fr', 'de', 'it'];
const L = Object.fromEntries(LANGS.map((l) => [l, parse(l)]));
const ctx = (k) => k.startsWith('menu.') ? 'Menu label, one line' : k.startsWith('pick.') || k.startsWith('fail.') || k.startsWith('cancelled.') || k === 'trade.off' ? 'Message box: refusal or ending of a trade, duel or reunite' : k.startsWith('trade.') ? 'Message box during a trade (%s = names)' : k.startsWith('save.') ? 'Joint save and pause' : k.startsWith('duel.') ? 'Final Duel' : k.startsWith('reunite.') ? 'Reunite (%d = player number)' : k.startsWith('rollback.') ? 'Partner gone, scene rolls back' : k.startsWith('story.') ? 'Wait for the partner in a shared scene' : k.startsWith('npc.') ? 'Portal notice: NPC is busy for the partner' : k.startsWith('intro.') ? 'New game: the partner picks name or gender' : 'Other';
const esc = (s) => s.replace(/\|/g, '\\|').replace(/\\n/g, ' / ');
console.log('| key | English | Spanish | French | German | Italian | context of use |\n|---|---|---|---|---|---|---|');
for (const k of Object.keys(L.en)) console.log(`| \`${k}\` | ${LANGS.map((l) => esc(L[l][k])).join(' | ')} | ${ctx(k)} |`);
