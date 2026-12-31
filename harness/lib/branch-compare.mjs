// SPDX-License-Identifier: GPL-3.0-or-later

// What makes two plays of a branch point "the same point" (harness/walk-branches.mjs). Pure: no ROM, no emulator.
// A finger is { A, B }, each { story: [entries], bag: ['pocket:item:count'], money, party: [species] }.
export const FIELDS = ['story', 'bag', 'money', 'party'];

const set = (v) => new Set(Array.isArray(v) ? v : [String(v)]);
const delta = (a, b) => {
  const x = set(a), y = set(b);
  return [...[...y].filter((k) => !x.has(k)).map((k) => `+${k}`), ...[...x].filter((k) => !y.has(k)).map((k) => `-${k}`)];
};

// The differences of `got` from `ref`, split into those the branch declares legitimate (`expect`) and the rest
export function differ(ref, got, expect = []) {
  const legit = [], other = [];
  for (const who of ['A', 'B']) {
    for (const f of FIELDS) {
      const d = delta(ref[who][f], got[who][f]);
      if (d.length) (expect.includes(f) ? legit : other).push(`${who} ${f} ${d.join(' ')}`);
    }
  }
  return { legit, other };
}

export const verdict = (ok, diff) => (!ok ? 'FAIL' : diff.other.length ? 'DIFFERENT' : diff.legit.length ? 'own line' : 'same point');
