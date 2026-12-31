// SPDX-License-Identifier: GPL-3.0-or-later

import { openSync, writeSync, closeSync, fchmodSync, fsyncSync, renameSync, readFileSync } from 'node:fs';
import { open } from 'node:fs/promises';
import { soundSeen } from './deliveries.mjs';

export const STATE_MAX_AGE_MS = 24 * 3600_000; // a file older than a room lives holds nothing anybody can come back to
export const STATE_URGENT_MS = 500; // wait before writing what must not be lost: a delivery, a confirmation, a room, a seat secret
export const STATE_SLOW_MS = 15_000; // and before writing the rest (who is in, rooms gone)
export const ID_JUMP = 1000; // delivery ids skipped after an unplanned stop: the ones given out since the last write are unknown
const SLICE_MS = 4; // the longest stretch of serialising before the event loop gets a turn
const SLICE_CHARS = 64 * 1024;

// The rooms, then the pairs whose room the operator closed: [pair hash, until when]
const tail = (closed) => (closed.length ? `],"closed":${JSON.stringify(closed)}}` : ']}');
const head = (unplanned) => `{"v":1,${unplanned ? '"unplanned":true,' : ''}"at":${Date.now()},"rooms":[`;

/** Writes `rooms` (plain objects) to `file` at once: all of it or nothing, mode 0600. `unplanned`: the relay is still running. `closed`: tail(). */
export function writeState(file, rooms, { unplanned = false, closed = [] } = {}) {
  const tmp = `${file}.tmp`;
  const fd = openSync(tmp, 'w', 0o600);
  try {
    fchmodSync(fd, 0o600); // a leftover file keeps its old mode
    writeSync(fd, `${head(unplanned)}${rooms.map((r) => JSON.stringify(r)).join(',')}${tail(closed)}`);
    fsyncSync(fd);
  } finally {
    closeSync(fd);
  }
  renameSync(tmp, file);
}

/**
 * Keeps `file` up to date while the relay runs, without holding up the event loop: the rooms are serialised one at a time and written
 * in pieces. Never two writes at once; nothing is written when nothing changed.
 * @param {object} opts
 * @param {string} opts.file
 * @param {() => Iterable<object>} opts.records the rooms as plain objects, read while writing (each one is a consistent moment of its room).
 * @param {() => [string, number][]} [opts.closed] the closed pairs, read at the end of each write.
 * @param {(line: string) => void} [opts.log]
 * @param {number} [opts.urgentMs]
 * @param {number} [opts.slowMs]
 * `after(fn, hurry)` calls `fn` once everything that is in the rooms now has been written.
 * @returns {{after: (fn: () => void, hurry?: boolean) => void, touch: (urgent?: boolean, hurry?: boolean) => void, stop: () => void, stats: {writes: number, maxSliceMs: number}}}
 */
export function createStateWriter({ file, records, closed = () => [], log = () => {}, urgentMs = STATE_URGENT_MS, slowMs = STATE_SLOW_MS }) {
  const tmp = `${file}.new`; // not writeState's name: the last orderly write may come while one of these is half way
  const stats = { writes: 0, maxSliceMs: 0 };
  let wanted = 0; // when the next write is due (0: nothing changed)
  let timer = null;
  let timerAt = 0;
  let writing = false;
  let stopped = false;
  let failing = false;
  let restUntil = 0; // a large state is not written again at once: at most 4 MB a second on average
  let waiting = []; // to be told once what is in the rooms now is on disk

  const arm = () => {
    if (writing || stopped || !wanted || (timer && timerAt <= wanted)) return;
    clearTimeout(timer);
    timerAt = wanted;
    timer = setTimeout(run, Math.max(0, wanted - Date.now()));
    timer.unref();
  };

  async function write() {
    const out = await open(tmp, 'w', 0o600);
    try {
      await out.chmod(0o600);
      let part = head(true);
      let comma = '';
      let since = performance.now();
      const measure = () => { stats.maxSliceMs = Math.max(stats.maxSliceMs, performance.now() - since); };
      for (const r of records()) {
        part += comma + JSON.stringify(r);
        comma = ',';
        if (part.length < SLICE_CHARS && performance.now() - since < SLICE_MS) continue;
        measure();
        await out.writeFile(part);
        if (stopped) return;
        part = '';
        since = performance.now();
      }
      measure();
      await out.writeFile(`${part}${tail(closed())}`);
      restUntil = Date.now() + (await out.stat()).size / 4000;
      await out.sync();
    } finally {
      await out.close();
    }
    if (stopped) return; // the orderly write has replaced the file by now
    renameSync(tmp, file);
    stats.writes++;
    return true;
  }

  async function run() {
    timer = null;
    wanted = 0; // what changes from here on goes in the next write
    writing = true;
    const told = waiting; // what comes while this write is under way may not be in it: it waits for the next
    waiting = [];
    try {
      if (await write()) for (const fn of told) fn();
      failing = false;
    } catch (e) {
      waiting = told.concat(waiting);
      if (!failing) log(`the rooms could not be saved (${e.code ?? e.name}): trying again`);
      failing = true;
      wanted = Date.now() + slowMs;
    }
    writing = false;
    arm();
  }

  return {
    stats,
    after(fn, hurry = false) {
      waiting.push(fn);
      this.touch(true, hurry);
    },
    // `hurry`: written at once, without the rest a large state takes between writes
    touch(urgent = false, hurry = false) {
      if (stopped) return;
      const at = hurry ? Date.now() : Math.max(restUntil, Date.now() + (urgent ? urgentMs : slowMs));
      if (!wanted || at < wanted) wanted = at;
      arm();
    },
    stop() {
      stopped = true;
      clearTimeout(timer);
    },
  };
}

const list = (a, n, ok) => Array.isArray(a) && a.length === n && a.every(ok);
const whole = (x) => Number.isSafeInteger(x) && x >= 0;
const sound = (r) => r && typeof r.code === 'string' && (r.n === 2 || r.n === 3) && list(r.saved, r.n, whole) && list(r.next, r.n, whole) &&
  list(r.q, r.n, (q) => Array.isArray(q) && q.every((it) => it && typeof it === 'object')) && list(r.vk, 3, (k) => k === null || typeof k === 'string') &&
  (r.later === undefined || list(r.later, 3, (l) => Array.isArray(l) && l.every((k) => typeof k === 'string'))) &&
  (r.seen === undefined || soundSeen(r.seen, r.n)) &&
  (r.pair === undefined || /^[0-9a-f]{64}$/.test(r.pair)) &&
  (r.invite === undefined || typeof r.invite === 'string') &&
  (r.n === 2 || list(r.away, 3, (b) => typeof b === 'boolean'));

/**
 * The rooms saved in `file`, which stays. None when there is no file, it is damaged or too old. `unplanned`: the relay did not stop in
 * order, so what happened after the last write is unknown. `closed` carries its own end times, so an old file still gives it.
 * @returns {{rooms: object[], unplanned: boolean, closed: [string, number][], expired: boolean}}
 */
export function readState(file, log = () => {}, maxAgeMs = STATE_MAX_AGE_MS) {
  const none = { rooms: [], unplanned: false, closed: [], expired: false };
  let text;
  try { text = readFileSync(file, 'utf8'); } catch (e) {
    if (e.code !== 'ENOENT') log(`the saved rooms could not be read (${e.code})`);
    return none;
  }
  let state = null;
  try { state = JSON.parse(text); } catch { /* reported below */ }
  if (state?.v !== 1 || !Array.isArray(state.rooms) || (state.rooms.length && !state.rooms.some(sound))) { log('the saved rooms were damaged: ignored'); return none; }
  const marks = Array.isArray(state.closed) ? state.closed : [];
  const closed = marks.filter((c) => Array.isArray(c) && /^[0-9a-f]{64}$/.test(c[0]) && c[1] > Date.now());
  const expired = closed.length < marks.length; // the file holds marks that are over: it is written again
  if (!(Date.now() - state.at <= maxAgeMs)) { log('the saved rooms were too old: ignored'); return { ...none, closed, expired }; }
  const good = state.rooms.filter(sound);
  if (good.length < state.rooms.length) log(`${state.rooms.length - good.length} saved rooms were damaged: ignored`);
  return { rooms: good, unplanned: state.unplanned === true, closed, expired };
}
