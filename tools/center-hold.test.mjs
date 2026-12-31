// What together mode lets through so that a player alone can walk a Pokémon Center: the flags and map scene variables that are
// each player's own because a center's arrival or entrance script writes them. The list is held here: a game whose data shares
// one of them again, or adds a player's own scene without listing it, fails.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const data = join(dirname(fileURLToPath(import.meta.url)), '..', 'lua', 'data');

// folder ('' = Emerald) -> flags never synced, scene variables each player's own
// 0x4085 is no center's: the credits after a title, a scene of the Plateau outside in the winner's own game
const FR = { flags: [0x070], vars: [0x407C, 0x4085] };
const EXPECTED = {
  // 0x40A3 is no center's: which way the cable car of Route 112 carries this player
  '': { flags: [0x2BE, 0x3E1, 0x8B4], vars: [0x4086, 0x4099, 0x40A7, 0x40A5, 0x40CD, 0x40A3] },
  ...Object.fromEntries(['bpre', 'bpre1', 'bprd', 'bprf', 'bpri', 'bprs', 'bpge', 'bpge1', 'bpgd', 'bpgf', 'bpgi', 'bpgs'].map((id) => [id, FR])),
  // 0x511B is no center's: the bedroom stairs' own step, which gives the START menu its SAVE back
  rr41: { flags: [0x070, 0x1043], vars: [0x407C, 0x4085, 0x511B, 0x513B, 0x5128, 0x5149, 0x513D] },
};

for (const [id, want] of Object.entries(EXPECTED)) {
  const file = join(data, id, 'flags.lua');
  test(`center hold: ${id || 'bpee'} lets the center scripts through`, { skip: !existsSync(file) }, () => {
    const text = readFileSync(file, 'utf8');
    const digits = (key) => [...new RegExp(`  ${key} = \\n((?:  "[012]+"(?: \\.\\.)?,?\\n)+)`).exec(text)[1].matchAll(/"([012]+)"/g)].map((m) => m[1]).join('');
    const flags = digits('flags'), vars = digits('vars');
    for (const f of want.flags) assert.equal(flags[f], '0', `flag 0x${f.toString(16)} is shared`);
    for (const v of want.vars) assert.equal(vars[v - 0x4000], '0', `var 0x${v.toString(16)} is shared`);
    const own = /  own_vars = \{\n([\s\S]*?)\n  \},/.exec(text)[1];
    assert.deepEqual([...own.matchAll(/^ {4}0x([0-9A-F]+),/gm)].map((m) => parseInt(m[1], 16)), want.vars, 'own_vars');
  });
}
