// SPDX-License-Identifier: GPL-3.0-or-later

// Every ported data folder names the same things as its reference: a symbol added for the reference (a new hook of the stub, a new
// address of the mod) has to be ported to the other languages and revisions too, or the mod runs there without it. No ROM needed.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const data = join(dirname(fileURLToPath(import.meta.url)), '..', 'lua', 'data');
const names = (dir, file, re) => new Set([...readFileSync(join(data, dir, file), 'utf8').matchAll(re)].map((m) => m[1]));
const FILES = [
  ['symbols.lua', /^\s*([A-Za-z_]\w*) = 0x/gm],
  ['expected.lua', /^\s*\{ "([^"]+)"/gm],
  ['game_syms.h', /^#define (\w+) /gm],
];
const PORTS = {
  '.': ['bpes', 'bped', 'bpef', 'bpei'],
  bpre: ['bpre1', 'bprs', 'bprf', 'bprd', 'bpri'],
  bpge: ['bpge1', 'bpgs', 'bpgf', 'bpgd', 'bpgi'],
};
// the English Emerald header is patches/game_syms.h, not a file of lua/data
for (const [ref, ports] of Object.entries(PORTS)) {
  for (const port of ports) {
    test(`${port} names what its reference names`, () => {
      for (const [file, re] of FILES) {
        if (ref === '.' && file === 'game_syms.h') continue;
        const want = names(ref, file, re), have = names(port, file, re);
        assert.ok(want.size, `${ref}/${file}: nothing read`);
        assert.deepEqual([...want].filter((n) => !have.has(n)), [], `${port}/${file} lacks names of the reference`);
        assert.deepEqual([...have].filter((n) => !want.has(n)), [], `${port}/${file} has names the reference lacks`);
      }
    });
  }
}
