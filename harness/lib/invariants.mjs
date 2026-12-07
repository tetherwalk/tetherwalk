// SPDX-License-Identifier: GPL-3.0-or-later

// Invariants of the story sweep (rows come from tools/story-classify.mjs). Pure checks on what the driver collected plus memory reads of
// the two games; every failure is a reason code:
//
//   LUA_ERROR            a Lua error line in either game's log
//   CTRL_TIMEOUT:<w>     a player did not get control back (w = locked | cb2) within the frame budget
//   WAIT_STUCK@<pc>      a player's screen and script pointer did not move for STUCK_FRAMES while the bot pressed
//   SOFTLOCK@<pc>        the pointer cycled in a small set for STUCK_FRAMES (same loop, no progress)
//   FLAG_DIFF:<id>       a shared flag differs between the two games after the settle window
//   VAR_DIFF:<id>        a shared var differs
//   NO_OUTCOME:<what>    a player did not get what the row promises (its payload flag / var, a Pokemon)
//   NPC_DIFF:<lid>      a self-moving actor of the row stands on another tile in the two games when the shared scene is on in both
//                       ; NPC_DIFF:<lid>:face when it stands still in both and faces another way
//   NOT_STARTED          not a failure: the trigger fired in neither game (the pre-state or the placement is wrong)
import { A, pos } from './game.mjs';
import { K, PLACE, dataFile } from './addr.mjs';
import { readFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

export const STUCK_FRAMES = 1200;
const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..', '..');

// ---- the sync policy, from lua/data/flags.lua (the same file the game reads): { flags: Uint8Array, vars: Uint8Array }
let policyCache = null;
export function policy(g) {
  if (policyCache) return policyCache;
  const NF = Math.max(2400, String(g.policy.flags).length), NV = Math.max(256, String(g.policy.vars).length); // CFRU: 6400 flags, 4608 vars
  const flags = new Uint8Array(NF), vars = new Uint8Array(NV);
  for (let i = 0; i < NF; i++) flags[i] = Number(g.policy.flags[i] ?? 0);
  for (let i = 0; i < NV; i++) vars[i] = Number(g.policy.vars[i] ?? 0);
  // never synced: ground and hidden items, unique legendaries under the default rule (lua/lib/flagpolicy.lua); the ranges and the
  // legendary list are the active game's own (lua/data/<dir>/flags.lua `items` and `legend`)
  const text = readFileSync(dataFile('flags.lua'), 'utf8');
  const items = text.slice(text.indexOf('items = {'));
  for (const m of items.matchAll(/\{\s*0x([0-9A-Fa-f]+),\s*0x([0-9A-Fa-f]+)\s*\}/g)) {
    for (let i = parseInt(m[1], 16); i <= parseInt(m[2], 16) && i < NF; i++) flags[i] = 0;
  }
  const leg = text.slice(text.indexOf('legend = {'), text.indexOf('items = {'));
  for (const m of leg.matchAll(/^\s+0x([0-9A-Fa-f]+),/gm)) flags[parseInt(m[1], 16)] = 0;
  policyCache = { flags, vars };
  return policyCache;
}

// SaveBlock1 flags (300 bytes at SB1_FLAGS) and vars (256 u16 at SB1_VARS) of one game: the offsets are the game's own (Emerald +0x1270 / +0x139C, FireRed +0xEE0 / +0x1000)
// CFRU (PLACE.extFlags / PLACE.extVars): the flags 0x900..0x18FF and the vars 0x5000..0x51FF live in EWRAM arrays of their own;
// they are appended at their ids (flags bytes 288.., var indexes 0x1000..) so flagOf / varOf and the policy index them the same way
export async function story(e) {
  const p = await e.r32(A.gSaveBlock1Ptr);
  const flags = await e.rr(p + K.SB1_FLAGS, 300), vars = await e.rr(p + K.SB1_VARS, 512);
  if (!PLACE.extFlags) return { flags, vars };
  const pad = Buffer.alloc(0x1000 * 2 - vars.length);
  return { flags: Buffer.concat([flags.subarray(0, 0x900 >> 3), await e.rr(PLACE.extFlags, 0x1000 >> 3)]),
    vars: Buffer.concat([vars, pad, await e.rr(PLACE.extVars, 0x200 * 2)]) };
}
export const flagOf = (s, id) => (s.flags[id >> 3] >> (id & 7)) & 1;
export const varOf = (s, idx) => s.vars.readUInt16LE(idx * 2);

// The shared flags / vars that differ: ['FLAG_DIFF:123', 'VAR_DIFF:0x4050', ...]
export function sharedDiff(g, a, b) {
  const pol = policy(g), out = [];
  const nf = Math.min(pol.flags.length, a.flags.length * 8), nv = Math.min(pol.vars.length, a.vars.length >> 1);
  for (let i = 0; i < nf; i++) if (pol.flags[i] && flagOf(a, i) !== flagOf(b, i)) out.push(`FLAG_DIFF:${i}`);
  for (let i = 0; i < nv; i++) if (pol.vars[i] && varOf(a, i) !== varOf(b, i)) out.push(`VAR_DIFF:0x${(0x4000 + i).toString(16)}`);
  return out;
}

// Did this player get the row's payload? payload: { kind: 'flag', id, value } | { kind: 'var', id } (changed from `before`)
export function gotPayload(s, payload, before) {
  if (!payload) return true;
  if (payload.kind === 'flag') return flagOf(s, payload.id) === payload.value || (payload.alt ?? []).some((id) => flagOf(s, id) === payload.value);
  // a var outcome: the var left its value from before, or (with payload.value: a via row's, harness/lib/story-answers.mjs) took that value
  if (payload.value !== undefined) return varOf(s, payload.id - 0x4000) === payload.value;
  return varOf(s, payload.id - 0x4000) !== (before.vars?.get?.(payload.id) ?? before.vars?.[payload.id] ?? 0);
}

// Lua / host error lines in a log
export const LUA_ERR = /lua error|stack traceback|attempt to (index|call|compare|perform|concatenate|get length)|\.lua:\d+:/i;
export const luaErrors = (e, from = 0) => e.logs.slice(from).filter((l) => LUA_ERR.test(l) && !l.startsWith('__EVAL__'));

// Classifies a player who did not get control back from its recent signatures (pc history, one entry per tick):
// the same pointer for the whole window -> WAIT_STUCK, a small set repeated -> SOFTLOCK, else a plain timeout
export function stuckCode(s, pcs) {
  const set = new Set(pcs);
  const pc = (pcs[pcs.length - 1] >>> 0).toString(16);
  if (set.size === 1) return s.overworld && s.status === 2 ? `CTRL_TIMEOUT:locked` : `WAIT_STUCK@${pc}`;
  if (set.size <= 8) return `SOFTLOCK@${pc}`;
  return s.overworld ? 'CTRL_TIMEOUT:locked' : 'CTRL_TIMEOUT:cb2';
}

// ---- NPC_DIFF: the self-moving actors of a row, seen in both games
// { lid -> { x, y, px, py, d } } of the objects of the player's current map with these local ids (gObjectEvents: flags +0, local id +8,
// map +9, group +10, current coords +0x10/+0x12, previous coords +0x14/+0x16, facing +0x18 low nibble; coordinates carry MAP_OFFSET 7)
export async function actors(e, lids) {
  const p = await pos(e);
  if (!p) return {};
  const b = await e.rr(A.gObjectEvents, 16 * 0x24), out = {};
  for (let i = 0; i < 16; i++) {
    const o = b.subarray(i * 0x24, (i + 1) * 0x24), lid = o[8];
    if (!(o[0] & 1) || !lids.includes(lid) || o[9] !== p.map || o[10] !== p.group) continue;
    out[lid] = { x: o.readInt16LE(0x10) - 7, y: o.readInt16LE(0x12) - 7, px: o.readInt16LE(0x14) - 7, py: o.readInt16LE(0x16) - 7, d: o[0x18] & 0xF };
  }
  return out;
}

const towards = (o, p) => {
  const dx = p.x - o.x, dy = p.y - o.y;
  if (Math.abs(dx) + Math.abs(dy) < 1 || Math.abs(dx) + Math.abs(dy) > 2) return 0;
  return Math.abs(dx) >= Math.abs(dy) ? (dx > 0 ? 4 : 3) : (dy > 0 ? 1 : 2); // DIR_EAST, DIR_WEST, DIR_SOUTH, DIR_NORTH
};
export function npcDiff(hist, { asker = 'A', face = true } = {}) {
  const n = hist.length - 1;
  if (n < 0) return [];
  const mine = asker === 'A' ? 'a' : 'b', other = asker === 'A' ? 'b' : 'a';
  const first = hist.findIndex((h) => h[asker === 'A' ? 'busyA' : 'busyB']);
  if (first < 0 || !hist.some((h) => h[asker === 'A' ? 'busyB' : 'busyA'])) return [];
  const from = Math.max(0, first - 1), fol = hist[n][other], out = [];
  for (const lid of Object.keys(fol)) {
    const f = fol[lid], os = hist.slice(from, n + 1).map((h) => h[mine][lid]).filter(Boolean);
    if (!os.length) continue;
    if (!os.some((o) => (o.x === f.x && o.y === f.y) || (o.px === f.x && o.py === f.y))) out.push(`NPC_DIFF:${lid}`);
    else if (face && !os.some((o) => o.d === f.d) && !(hist[n][`p${other}`] && towards(f, hist[n][`p${other}`]) === f.d)) out.push(`NPC_DIFF:${lid}:face`);
  }
  return out;
}
