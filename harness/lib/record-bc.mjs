// SPDX-License-Identifier: GPL-3.0-or-later

// Recorder of the reserve's command card messages (`bc`, `bk`, `bw`, `bi`) for portal/fixtures/reserve_command_card_recorded.jsonl.
// Off by default; COOP_RECORD_BC=<path> turns it on. NetSim.tap() hands it every chunk a game writes towards the relay, in the
// order the network's release() lets them in (fixed by Duo.settle, so a re-record gives the same file). One JSON per line, as the
// Lua sent it, plus `from` (the sender's seat, which the relay stamps on delivery; seats follow the order the games joined the
// network). Volatile fields are normalised: `s` (the pair session) becomes 0, 1, 2 ... by first appearance in the file.
// To re-record the reserve's messages, run the recorder this file documents.
import { writeFileSync, appendFileSync } from 'node:fs';

export const KINDS = new Set(['bc', 'bk', 'bw', 'bi']);
const state = { started: false, bufs: new Map(), sessions: new Map() };

export const recordPath = (env = process.env) => env.COOP_RECORD_BC || null;

// emu: the game's index among the network's games (its seat); data: a Buffer the game wrote
export function tap(seat, key, data, env = process.env) {
  const path = recordPath(env);
  if (!path) return;
  if (!state.started) { writeFileSync(path, ''); state.started = true; }
  const text = (state.bufs.get(key) ?? '') + data.toString('utf8');
  const lines = text.split('\n');
  state.bufs.set(key, lines.pop());
  let out = '';
  for (const line of lines) {
    let m;
    try { m = JSON.parse(line); } catch { continue; }
    if (!m || !KINDS.has(m.t)) continue;
    out += JSON.stringify(normalise(m, seat)) + '\n';
  }
  if (out) appendFileSync(path, out);
}

export function normalise(m, seat) {
  const r = { ...m, from: seat };
  if (r.s !== undefined) {
    if (!state.sessions.has(r.s)) state.sessions.set(r.s, state.sessions.size);
    r.s = state.sessions.get(r.s);
  }
  return r;
}
