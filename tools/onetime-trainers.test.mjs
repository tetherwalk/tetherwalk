// The "partner nearby" rows of the trainers (lua/data/<id>/onetime.lua) against the trainers of the battle pairings (pairs.lua):
// a name filter of the generator must never drop a trainer class. TRAINER_PIC* (the pictures) once took every TRAINER_PICNICKER_*
// with it, so one player alone could spend those trainers with the partner in another place.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const data = join(dirname(fileURLToPath(import.meta.url)), '..', 'lua', 'data');
const FLAGS_START = 0x500;
// The rival and the Champion: their battles belong to story scripts, which have their own rows
const STORY = new Set(['BRENDAN', 'MAY', 'RIVAL', 'CHAMPION']);

function trainersOf(dir) {
  const rows = [...readFileSync(join(dir, 'pairs.lua'), 'utf8').matchAll(/^ {2}\[(\d+)\] = \{.*?-- TRAINER_([A-Z][A-Z_0-9]*)/gm)];
  const flags = new Set([...readFileSync(join(dir, 'onetime.lua'), 'utf8').matchAll(/^ {2}\{ 0x[0-9A-Fa-f]+, 0x([0-9A-Fa-f]+), 1 \}/gm)].map((m) => parseInt(m[1], 16)));
  return rows.map((m) => ({ id: +m[1], cls: m[2].split('_')[0], covered: flags.has(FLAGS_START + +m[1]) }));
}

const own = readdirSync(data).filter((d) => ['pairs.lua', 'onetime.lua'].every((f) => existsSync(join(data, d, f))));
for (const [id, dir] of [['bpee', data], ...own.map((d) => [d, join(data, d)])]) {
  test(`one-time rows: no trainer class is missing in ${id}`, () => {
    const by = new Map();
    for (const t of trainersOf(dir)) {
      const c = by.get(t.cls) ?? { n: 0, covered: 0 };
      c.n++;
      if (t.covered) c.covered++;
      by.set(t.cls, c);
    }
    assert.ok(by.size > 20, `only ${by.size} classes read from pairs.lua`);
    const missing = [...by].filter(([cls, c]) => c.n >= 3 && c.covered === 0 && !STORY.has(cls)).map(([cls, c]) => `${cls} (${c.n})`);
    assert.deepEqual(missing, []);
  });
}

// Pokemon Mansion's statues are a switch, pressed as often as the players like: as a shared scene (kind 2) the first press was the last
// one, and one player alone could not press it at all.
const FLAG_MANSION_SWITCH = 0x26C;
for (const id of own.filter((d) => /^(bpr|bpg|rr)/.test(d))) {
  test(`one-time rows: the Mansion's switch is nobody's scene in ${id}`, () => {
    const kinds = [...readFileSync(join(data, id, 'onetime.lua'), 'utf8').matchAll(/^ {2}\{ 0x[0-9A-Fa-f]+, 0x([0-9A-Fa-f]+), (\d) \}/gm)]
      .filter((m) => parseInt(m[1], 16) === FLAG_MANSION_SWITCH).map((m) => m[2]);
    assert.deepEqual(kinds, ['0', '0', '0', '0']);
  });
}
