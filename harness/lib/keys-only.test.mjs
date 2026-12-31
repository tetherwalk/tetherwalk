// SPDX-License-Identifier: GPL-3.0-or-later

// The marks of a walk by keys (no ROM): node --test harness/lib/keys-only.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { chainOf, markLeg, oneNameEach } from './keys-only.mjs';

test('two legs of one name are refused', () => {
  oneNameEach(['new-game', 'steven', 'sootsteven']);
  assert.throws(() => oneNameEach(['new-game', 'steven', 'cave', 'steven']), /two legs are named steven/);
});

test('a chain goes back to the new game and breaks on a state written over', () => {
  const dir = mkdtempSync(join(tmpdir(), 'keys-'));
  try {
    const leg = (name, before) => {
      for (const n of ['A', 'B']) writeFileSync(join(dir, `after-${name}-${n}.ss0`), `${name} ${n}`);
      markLeg(dir, name, before, 'abc');
    };
    leg('new-game', 'new-game-start');
    leg('oak', 'new-game');
    assert.deepEqual(chainOf(dir, 'oak'), ['new-game', 'oak']);
    writeFileSync(join(dir, 'after-new-game-A.ss0'), 'other');
    assert.throws(() => chainOf(dir, 'oak'), /not the file the run saved/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
