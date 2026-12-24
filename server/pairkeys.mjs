// SPDX-License-Identifier: GPL-3.0-or-later

// The pair key: 32 random bytes the relay makes for the two players of a room, so that they meet again without a code (`meet`) after
// the relay has forgotten the room. The relay never keeps the key: a room holds the hash of its hash, so what is in memory or in the
// state file can be sent back neither as a key (`meet`) nor as the proof of holding one (`pairkey`'s `have`).
import { createHash, randomBytes, timingSafeEqual } from 'node:crypto';

const sha = (s) => createHash('sha256').update(s).digest('hex');
export const isKey = (k) => typeof k === 'string' && /^[0-9a-f]{64}$/i.test(k);
const stored = (have) => sha(have.toLowerCase()); // what a room keeps, from sha256(key)
export const pairOfKey = (k) => stored(sha(k.toLowerCase()));

/**
 * The room a pair meets in. Two can carry one hash (a kept one and a newer one): a room with a player in it, else one with deliveries
 * waiting, else the one used last. The others stay as they are, for their codes and seat secrets.
 * @returns {string|null} its code
 */
export function pairRoom(rooms, pair) {
  const want = Buffer.from(pair);
  const rank = (r) => (r.seats.some(Boolean) ? 2 : r.q.some((q) => q.length) ? 1 : 0);
  let best = null;
  for (const [code, r] of rooms) {
    if (r.n !== 2 || r.pair?.length !== pair.length || !timingSafeEqual(Buffer.from(r.pair), want)) continue;
    const b = best && rooms.get(best);
    if (!b || rank(r) > rank(b) || (rank(r) === rank(b) && r.active > b.active)) best = code;
  }
  return best;
}

/**
 * `pairkey {have}` from seat `me` of room `r`. Answered to both once both seats have asked: `ok` when they hold the same key,
 * `k` (a new one) when they do not, `wait` (seconds) when a new one was made less than `gapMs` ago.
 */
export function askPairKey(sock, r, me, msg, { gapMs, send, fail, changed, log }) {
  if (r.n !== 2) return fail(sock, 'not_available', 'a room of three has no pair key');
  if (msg.have !== '' && !isKey(msg.have)) return fail(sock, 'bad_message', 'have must be empty or 64 hex digits');
  r.have ??= [null, null];
  r.have[me] = msg.have.toLowerCase();
  const [mine, theirs] = [r.have[me], r.have[1 - me]];
  if (!r.seats[1 - me] || theirs === null) return;
  r.have = null; // whoever asks next waits for the other again
  const both = (answer) => r.seats.forEach((s) => send(s, { t: 'pairkey', ...answer }));
  const keep = (pair) => {
    if (r.pair === pair) return;
    r.pair = pair;
    changed(true);
  };
  if (mine && mine === theirs) {
    keep(stored(mine));
    return both({ ok: true });
  }
  const left = (r.keyAt ?? -Infinity) + gapMs - Date.now();
  if (left > 0) return both({ wait: Math.ceil(left / 1000) });
  const k = randomBytes(32).toString('hex');
  r.keyAt = Date.now();
  keep(pairOfKey(k));
  log('a pair key was made');
  return both({ k });
}
