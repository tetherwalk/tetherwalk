// SPDX-License-Identifier: GPL-3.0-or-later

// The proof that a walk was played by keys alone. `sealGames` shuts every write path of the harness for both games (Emu.seal)
// and names the only Lua the walk may still run, all of it reads. A leg passed under the seal leaves `after-<leg>.keys` with the
// hashes of the states it saved and the leg before it, and a resumed run accepts only states that carry such a chain back to
// the new game. Used by any walker: no game's data here.
import { createHash } from 'node:crypto';
import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

// the reads of the mod's client that the bench's own helpers make (joint save, the games finding each other again)
export const BENCH_READS = [
  /^return tostring\(coop\.client(:_synced\(\)|\.save:money\(\)|\.box:u8\("SV_STATE"\) ~= 0 or coop\.client\.native_save ~= nil|\.native_save == nil and coop\.client\.box:u8\("SV_STATE"\) == 0)\)$/,
  // the joint save: the room, the other's bubbles, the last trade saved, and the trade step (scenarios/pair-trade.mjs step)
  /^return tostring\(coop\.client(\.room|\.trade\.last\.saved)\)$/,
  /^local n = 0; for _ in pairs\(coop\.client\.bz_peer or \{\}\) do n = n \+ 1 end; return tostring\(n\)$/,
  /^local s = coop\.client\.trade\.s\n\s*if not s then return "none" end\n\s*local y = s\.y\n\s*return tostring\(y\):gsub\("%s", ""\) \.\. " " \.\. tostring\(y and y\.sent and y\.ui or 0\)$/,
  // the ball question open in this game (scenarios/frlg-starters-pick.mjs confirming)
  /^return tostring\(\(coop\.client:_field_confirm\(\)\)\)$/,
  // the duo's diagnosis of a leg that failed (lib/duo.mjs diag): reads of memory and of the client, nothing else
  /^local c = coop\.client; local b = c\.box; local p = c\.pair\n(?![\s\S]*(write|:set))/,
];

export const sealGames = (emus, reads) => { for (const e of emus) e.seal([...BENCH_READS, ...reads]); };

// A leg's states and its mark are kept by its name: two legs of one name would write over each other, and the chain of marks
// would then pass over every leg between them. Throws on a walk's ordered list of legs that names one twice
export function oneNameEach(order) {
  const twice = order.filter((id, i) => order.indexOf(id) !== i);
  if (twice.length) throw new Error(`two legs are named ${twice.join(', ')}`);
}

const file = (dir, leg, what) => join(dir, `after-${leg}${what}`);
const hash = (path) => createHash('sha256').update(readFileSync(path)).digest('hex');

export function markLeg(dir, leg, before, commit) {
  const files = Object.fromEntries(['-A.ss0', '-B.ss0'].map((n) => [n, hash(file(dir, leg, n))]));
  writeFileSync(file(dir, leg, '.keys'), `${JSON.stringify({ leg, before, commit, files })}\n`);
}

// Throws unless the states after `leg` come from keys all the way from the start; the chain of legs, oldest first
export function chainOf(dir, leg) {
  const chain = [];
  for (let at = leg; at && at !== 'new-game-start';) {
    const mark = file(dir, at, '.keys');
    if (!existsSync(mark)) throw new Error(`KEYS ONLY: the states after ${at} in ${dir} were not saved by a run by keys`);
    const m = JSON.parse(readFileSync(mark, 'utf8'));
    for (const [n, h] of Object.entries(m.files)) {
      if (hash(file(dir, at, n)) !== h) throw new Error(`KEYS ONLY: after-${at}${n} is not the file the run saved`);
    }
    chain.unshift(at);
    at = m.before;
  }
  if (chain[0] !== 'new-game') throw new Error(`KEYS ONLY: the chain of ${leg} starts at ${chain[0]}, not at the new game`);
  return chain;
}
