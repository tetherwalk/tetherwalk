// SPDX-License-Identifier: GPL-3.0-or-later

// Deliveries named by their sender (`gf` with `uid`, docs/protocol.md "Deliveries named by their sender"). A room remembers, for each
// seat, the last names it took from it (`seen`, kept in the state file) and which of them are still to be answered (`unsaved`: held in
// memory only, waiting for the state file or for their receiver).

export const SEEN_MAX = 256; // names remembered for each sending seat

export const isUid = (u) => typeof u === 'string' && /^[0-9a-fA-F]{8,32}$/.test(u);

/** The memory of a room of `n` seats as read from the state file: a list of names for each seat. */
export const soundSeen = (seen, n) => Array.isArray(seen) && seen.length === n &&
  seen.every((s) => Array.isArray(s) && s.length <= SEEN_MAX && s.every(isUid));

/** The fields a room of `n` seats starts with; `seen`: what the state file kept of it. */
export const memory = (n, seen) => ({
  seen: seen ?? Array.from({ length: n }, () => []),
  unsaved: Array.from({ length: n }, () => new Set()),
});

export function remember(r, seat, uid) {
  if (r.seen[seat].push(uid) > SEEN_MAX) r.seen[seat].shift();
}

/** The player of `seat` left on purpose: what was remembered of it goes. */
export function forget(r, seat) {
  r.seen[seat] = [];
  r.unsaved[seat] = new Set();
}

/** The host left a pair room and the guest is now seat 0: its memory moves with it. */
export function promote(r) {
  r.seen = [r.seen[1], []];
  r.unsaved = [r.unsaved[1], new Set()];
}

/** The seat still waiting for the `ga` of `uid`, which gets it now; -1 when nobody is. */
export function release(r, uid) {
  const seat = r.unsaved.findIndex((s) => s.has(uid));
  if (seat >= 0) r.unsaved[seat].delete(uid);
  return seat;
}
