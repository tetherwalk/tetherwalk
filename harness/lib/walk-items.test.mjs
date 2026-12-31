// SPDX-License-Identifier: GPL-3.0-or-later

// Which healing item the walkthrough's player takes out (no ROM): node --test harness/lib/walk-items.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { ITEM, partyKey, pickItem, pickCure, startMenu, STATUS } from './walk-items.mjs';
import { KEY } from './emu.mjs';


const have = (...ids) => new Map(ids.map((id) => [id, 1]));

test('a standing Pokemon with a status is cured, the fallen are not', () => {
  const party = [{ hp: 0, status: 0x10 }, { hp: 30, status: 0 }, { hp: 30, status: 0x40 }];
  const have = new Map([[ITEM.fullHeal, 1], [ITEM.fullRestore, 1]]);
  assert.deepEqual(pickCure(party, have), { item: ITEM.fullHeal, slot: 2 });
  assert.equal(pickCure(party, have, STATUS.lasting), null);
  assert.deepEqual(pickCure([{ hp: 9, status: 0x20 }], new Map([[ITEM.fullRestore, 1]]), STATUS.lasting), { item: ITEM.fullRestore, slot: 0 });
  assert.equal(pickCure(party, new Map()), null);
});

test('the fallen is revived before anyone is healed, then the worst hurt gets the best heal', () => {
  const party = [{ hp: 20, maxHp: 100 }, { hp: 0, maxHp: 60 }];
  assert.deepEqual(pickItem(party, have(ITEM.hyperPotion, ITEM.revive), 0.5), { item: ITEM.revive, slot: 1 });
  assert.deepEqual(pickItem(party, have(ITEM.potion, ITEM.fullRestore), 0.5), { item: ITEM.fullRestore, slot: 0 });
  assert.deepEqual(pickItem([{ hp: 40, maxHp: 100 }, { hp: 5, maxHp: 60 }], have(ITEM.potion), 0.5), { item: ITEM.potion, slot: 1 });
});

test('nothing to use: nobody hurt enough, or an empty bag', () => {
  assert.equal(pickItem([{ hp: 80, maxHp: 100 }], have(ITEM.fullRestore), 0.5), null);
  assert.equal(pickItem([{ hp: 1, maxHp: 100 }], new Map(), 0.5), null);
  assert.equal(pickItem([{ hp: 1, maxHp: 100 }], new Map([[ITEM.potion, 0]]), 0.5), null);
});

test('a status is cured where nobody needs HP first', () => {
  const party = [{ hp: 90, maxHp: 100 }, { hp: 50, maxHp: 60, status: 0x40 }];
  assert.deepEqual(pickItem(party, have(ITEM.fullHeal, ITEM.hyperPotion), 0.5), { item: ITEM.fullHeal, slot: 1 });
  assert.equal(pickItem(party, have(ITEM.hyperPotion), 0.5), null);
});

test('the cursor finds every place of a party screen whose layout nobody told it', () => {
  const { UP: U, DOWN: D, LEFT: L, RIGHT: R } = KEY;
  // one column beside the lead; two columns; and the shared battle's, where the two halves of a column are apart
  const screens = {
    column: { 0: { [D]: 1, [R]: 1, [U]: 7 }, 1: { [D]: 2, [U]: 0, [L]: 0 }, 2: { [D]: 3, [U]: 1 }, 3: { [D]: 4, [U]: 2 }, 4: { [D]: 5, [U]: 3 }, 5: { [D]: 7, [U]: 4 }, 7: { [D]: 0, [U]: 5 } },
    grid: { 0: { [D]: 2, [R]: 1 }, 1: { [D]: 3, [L]: 0 }, 2: { [D]: 4, [R]: 3, [U]: 0 }, 3: { [D]: 5, [L]: 2, [U]: 1 }, 4: { [D]: 7, [R]: 5, [U]: 2 }, 5: { [D]: 7, [L]: 4, [U]: 3 }, 7: { [D]: 0, [U]: 4 } },
    shared: { 0: { [D]: 2, [R]: 1 }, 1: { [D]: 4, [L]: 0 }, 2: { [D]: 3, [U]: 0, [R]: 4 }, 3: { [D]: 7, [U]: 2, [R]: 5 }, 4: { [D]: 5, [U]: 1, [L]: 2 }, 5: { [D]: 7, [U]: 4, [L]: 3 }, 7: { [D]: 0, [U]: 3 } },
  };
  for (const [name, screen] of Object.entries(screens)) for (const from of [0, 1, 2, 3, 4, 5]) for (const to of [0, 1, 2, 3, 4, 5]) {
    const leads = new Map();
    let at = from, n = 0;
    for (; at !== to && n < 40; n++) { const k = partyKey(leads, at, to), now = screen[at][k] ?? at; leads.set(`${at},${k}`, now); at = now; }
    assert.equal(at, to, `${name}: ${from} to ${to}`);
    assert.ok(n <= 26, `${name}: ${from} to ${to} in ${n} keys`);
  }
});

test('a scene that holds the player is no fault for who only wanted medicine, and is one for a step that needs the menu', async () => {
  const e = { name: 'A', r8: async () => 1 }; // controls locked, a script running
  const run = async (it) => { for (;;) { const n = await it.next(); if (n.done) return n.value; assert.equal(n.value, 0); } };
  assert.equal(await run(startMenu(e, true)), false);
  await assert.rejects(run(startMenu(e)), /does not open/);
});
