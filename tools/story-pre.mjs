// SPDX-License-Identifier: GPL-3.0-or-later

// Pre-state synthesis for the story sweep: which flags and vars must hold for a story root
// to reach its payload (the shared story write, or the one-time done flag), found by a best-first walk of the script bytecode.
//
//   solvePre(g, root, { doneFlag, hideFlag, startVar, startVal }) -> { flags: Map id -> 0|1, vars: Map id -> value, steps, hit } | null
//
// Baseline: every flag clear and every var 0 (a new game). A branch the baseline already takes costs nothing; the other branch
// costs one change (flip a flag, set a var), recorded as a constraint on the INITIAL value (a later `setflag` / `setvar` of the
// script itself changes the value the script sees but not the constraint). VAR_RESULT after a yes/no is YES (1) and after a
// multichoice 0 (the bot answers the first option); after any other result-writing command it is unknown and a compare on it
// can go either way for free. Locals, pointers and `compare_var_to_var` are unknown too. Pure data in, data out: no emulator.
import { policyOfFlag, policyOfVar, STD } from './story-lib.mjs';

const VAR_RESULT = 0x800D;
const COND = [[1, 0, 0], [0, 1, 0], [0, 0, 1], [1, 1, 0], [0, 1, 1], [1, 0, 1]]; // lt eq gt le ge ne by comparison result 0/1/2
// commands that leave VAR_RESULT alone (same idea as the scan's menuBranches)
const KEEPS = /^(compare\w*|goto_if|call_if|goto|call|return|setflag|clearflag|checkflag|msgbox|waitmessage|closemessage|playse|waitse|delay|lock\w*|release\w*|faceplayer|applymovement\w*|waitmovement\w*|fadescreen|playfanfare|waitfanfare|playbgm|fadedefaultbgm|fadeoutbgm|fadeinbgm|savebgm|special|setvar|addvar|subvar|nop|nop1|setmetatile|opendoor|closedoor|waitdooranim|turnobject|move\w*|buffer\w*|showmoneybox|hidemoneybox|updatemoneybox|textcolor|signmsg|normalmsg|removeobject\w*|addobject\w*|showobjectat|hideobjectat|setobjectxy\w*|playmoncry|waitmoncry|waitstate|giveegg|setrespawn|setweather|resetweather|doweather|dofieldeffect|waitfieldeffect|setfieldeffectargument|settrainerflag|cleartrainerflag|drawbox|erasebox|trainerbattle|dotrainerbattle|gotopostbattlescript|gotobeatenscript)$/;

class Heap {
  constructor() { this.a = []; }
  get size() { return this.a.length; }
  push(it) {
    const a = this.a; a.push(it);
    let i = a.length - 1;
    while (i > 0) { const p = (i - 1) >> 1; if (a[p].cost <= a[i].cost) break; [a[p], a[i]] = [a[i], a[p]]; i = p; }
  }
  pop() {
    const a = this.a, top = a[0], last = a.pop();
    if (a.length) {
      a[0] = last;
      let i = 0;
      for (;;) {
        const l = 2 * i + 1, r = l + 1; let m = i;
        if (l < a.length && a[l].cost < a[m].cost) m = l;
        if (r < a.length && a[r].cost < a[m].cost) m = r;
        if (m === i) break;
        [a[m], a[i]] = [a[i], a[m]]; i = m;
      }
    }
    return top;
  }
}

// One search state; `iflags` / `ivars` are the constraints on initial values, `wflags` / `wvars` what the script wrote on the way
const clone = (s, over) => ({
  ...s, stack: s.stack.slice(), iflags: new Map(s.iflags), ivars: new Map(s.ivars), wflags: new Map(s.wflags), wvars: new Map(s.wvars), ...over,
});

// the value of a var for this state, or undefined if it is not decided (VAR_RESULT unknown)
function varNow(s, id) {
  if (id === VAR_RESULT) return s.res;
  if (s.wvars.has(id)) return s.wvars.get(id);
  if (id >= 0x8000) return undefined;
  return s.ivars.get(id) ?? 0;
}
const flagNow = (s, id) => (s.wflags.has(id) ? s.wflags.get(id) : s.iflags.get(id) ?? 0);

export function solvePre(g, root, { doneFlag = null, hideFlag = null, startVar = null, startVal = null, maxCost = 6, maxExpand = 40000 } = {}) {
  const cmds = g.data.cmds;
  const init = { a: root, stack: [], cmp: null, res: undefined, cost: 0, steps: 0, iflags: new Map(), ivars: new Map(), wflags: new Map(), wvars: new Map() };
  if (hideFlag) init.iflags.set(hideFlag, 0);
  if (startVar !== null && startVar >= 0x4000 && startVar < 0x8000) init.ivars.set(startVar, startVal ?? 0);
  const heap = new Heap();
  heap.push(init);
  const seen = new Set();
  let expanded = 0;
  // the payload the walk is after: a flag write { kind: 'flag', id, value } or a shared var write { kind: 'var', id }
  const isPayload = (name, a) => {
    if (name === 'setflag' || name === 'clearflag') {
      const id = g.r16(a + 1);
      const hit = doneFlag !== null ? name === 'setflag' && id === doneFlag : !!policyOfFlag(g, id);
      return hit ? { kind: 'flag', id, value: name === 'setflag' ? 1 : 0 } : null;
    }
    if (doneFlag === null && /^(setvar|addvar|subvar|copyvar|setorcopyvar)$/.test(name)) {
      const id = g.r16(a + 1);
      return policyOfVar(g, id) ? { kind: 'var', id } : null;
    }
    return null;
  };
  while (heap.size && expanded < maxExpand) {
    let s = heap.pop();
    expanded++;
    for (let n = 0; n < 4000 && s; n++) {
      const a = s.a;
      const k = `${a}|${s.stack.join(',')}|${[...s.iflags].sort().join(';')}|${[...s.ivars].sort().join(';')}|${s.res}|${s.cmp ? JSON.stringify(s.cmp) : ''}`;
      if (seen.has(k)) { s = null; break; }
      seen.add(k);
      if (!g.ok(a)) { s = null; break; }
      const c = cmds[g.r8(a)];
      if (!c) { s = null; break; }
      const name = c.name;
      let len = c.len;
      s.steps++;
      const payload = isPayload(name, a);
      if (payload) return { flags: s.iflags, vars: s.ivars, steps: s.steps, hit: `${name}@0x${a.toString(16)}`, cost: s.cost, payload };
      if (name === 'trainerbattle') {
        const t = g.data.tb[g.r8(a + 1)];
        if (!t) { s = null; break; }
        len = 6 + 4 * t.n;
        if (t.script >= 0) {
          // the post-battle script runs once this trainer is beaten: its flag is set (Route 109 Seashore House checks all three)
          const won = clone(s, { a: g.r32(a + 6 + 4 * t.script), cost: s.cost + 0.1 });
          if (g.trainerFlagsStart !== null && g.trainerFlagsStart !== undefined) won.wflags.set(g.trainerFlagsStart + g.r16(a + 2), 1);
          heap.push(won);
        }
        s.res = undefined;
      } else if (name === 'goto') {
        s.a = g.r32(a + 1); continue;
      } else if (name === 'call') {
        s.stack.push(a + len); s.a = g.r32(a + 1);
        if (s.stack.length > 12) s = null;
        continue;
      } else if (name === 'return') {
        if (!s.stack.length) { s = null; break; }
        s.a = s.stack.pop(); continue;
      } else if (/^(end|endram|returnram|killscript|gotostd)$/.test(name)) {
        s = null; break;
      } else if (name === 'goto_if' || name === 'call_if') {
        const cond = COND[g.r8(a + 1)], target = g.r32(a + 2), next = a + len;
        if (!cond) { s = null; break; }
        const outs = []; // { r: result of the comparison, cost, apply(state) }
        const cmp = s.cmp;
        if (cmp === null || cmp.kind === 'unknown') {
          for (const r of [0, 1, 2]) outs.push({ r, cost: 0.05, apply: () => {} });
        } else if (cmp.kind === 'flag') {
          const cur = flagNow(s, cmp.id), fixed = s.wflags.has(cmp.id) || s.iflags.has(cmp.id);
          outs.push({ r: cur, cost: 0, apply: (t) => { if (!t.wflags.has(cmp.id)) t.iflags.set(cmp.id, cur); } });
          if (!fixed) outs.push({ r: 1 - cur, cost: 1, apply: (t) => t.iflags.set(cmp.id, 1 - cur) });
        } else {
          const cur = varNow(s, cmp.id);
          if (cur === undefined) {
            for (const r of [0, 1, 2]) outs.push({ r, cost: 0.05, apply: () => {} });
          } else {
            const rel = (v) => (v < cmp.k ? 0 : v === cmp.k ? 1 : 2);
            const fixed = s.wvars.has(cmp.id) || s.ivars.has(cmp.id) || cmp.id === VAR_RESULT;
            outs.push({ r: rel(cur), cost: 0, apply: (t) => { if (!t.wvars.has(cmp.id) && cmp.id < 0x8000) t.ivars.set(cmp.id, cur); } });
            if (!fixed) {
              for (const [r, v] of [[0, cmp.k - 1], [1, cmp.k], [2, cmp.k + 1]]) {
                if (r !== rel(cur) && v >= 0 && v <= 0xFFFF) outs.push({ r, cost: 1, apply: (t) => t.ivars.set(cmp.id, v) });
              }
            }
          }
        }
        let cont = null;
        for (const o of outs) {
          const t = clone(s, { cost: s.cost + o.cost + 0.01 });
          o.apply(t);
          if (cond[o.r] === 1) { if (name === 'call_if') t.stack.push(next); t.a = target; } else t.a = next;
          if (t.cost > maxCost) continue;
          if (!cont && o.cost === 0) cont = t; else heap.push(t);
        }
        s = cont;
        continue;
      } else if (name === 'checkflag') {
        s.cmp = { kind: 'flag', id: g.r16(a + 1) };
      } else if (name === 'checktrainerflag' && g.trainerFlagsStart !== null && g.trainerFlagsStart !== undefined) {
        s.cmp = { kind: 'flag', id: g.trainerFlagsStart + g.r16(a + 1) }; // goto_if_(not_)defeated: a flag test of that trainer
      } else if (name === 'compare_var_to_value') {
        s.cmp = { kind: 'var', id: g.r16(a + 1), k: g.r16(a + 3) };
      } else if (/^compare/.test(name)) {
        s.cmp = { kind: 'unknown' };
      } else if (name === 'setflag') {
        s.wflags.set(g.r16(a + 1), 1);
      } else if (name === 'clearflag') {
        s.wflags.set(g.r16(a + 1), 0);
      } else if (name === 'setvar') {
        const id = g.r16(a + 1), v = g.r16(a + 3);
        if (id === VAR_RESULT) s.res = v; else s.wvars.set(id, v);
      } else if (name === 'addvar' || name === 'subvar') {
        const id = g.r16(a + 1), v = g.r16(a + 3), cur = varNow(s, id);
        if (cur !== undefined) { const nv = (name === 'addvar' ? cur + v : cur - v) & 0xFFFF; if (id === VAR_RESULT) s.res = nv; else s.wvars.set(id, nv); }
      } else if (name === 'copyvar' || name === 'setorcopyvar') {
        const id = g.r16(a + 1), src = g.r16(a + 3);
        const v = name === 'setorcopyvar' && src < 0x4000 ? src : varNow(s, src);
        if (id === VAR_RESULT) s.res = v; else if (v !== undefined) s.wvars.set(id, v); else s.wvars.delete(id);
      } else if (name === 'yesnobox') {
        s.res = 1;
      } else if (/^multichoice/.test(name)) {
        s.res = 0;
      } else if (name === 'callstd' || name === 'callstd_if') {
        if (g.r8(a + (name === 'callstd' ? 1 : 2)) === STD.MSGBOX_YESNO) s.res = 1;
      } else if (!KEEPS.test(name)) {
        s.res = undefined;
      }
      if (len === null || len === undefined) { s = null; break; }
      s.a = a + len;
    }
  }
  return null;
}

// A plain object for the harness: { flags: { id: 0|1 }, vars: { id: value } }
export function preOf(res) {
  if (!res) return null;
  return { flags: Object.fromEntries(res.flags), vars: Object.fromEntries(res.vars), hit: res.hit, payload: res.payload, cost: Math.round(res.cost * 100) / 100 };
}

// The pre-state of one scan row for the dynamic sweep: { flags, vars, payload, how } where `how` says what the solver managed
// ('solved' with the one-time done flag as the goal, 'solved-write' with the first shared write, 'start-only' when no write is
// reachable and only the start constraints remain: the object's hide flag clear, the trigger / ON_FRAME var at its value).
// `opts.done` names another flag as the goal: the first talk of a scene whose one-time flag comes at a later one.
export function planRow(g, row, opts = {}) {
  const common = {
    hideFlag: row.src === 'npc' && row.hide ? row.hide : null,
    startVar: row.src === 'trigger' || row.src === 'frame' ? row.var : null,
    startVal: row.val ?? null,
  };
  const done = opts.done ?? (row.ot?.flag || null);
  let res = done ? solvePre(g, row.addr, { ...common, doneFlag: done }) : null;
  let how = 'solved';
  if (!res) { res = solvePre(g, row.addr, common); how = 'solved-write'; }
  if (res) return { ...preOf(res), how };
  const pre = { flags: {}, vars: {}, hit: null, payload: null, cost: 0, how: 'start-only' };
  if (common.hideFlag) pre.flags[common.hideFlag] = 0;
  if (common.startVar !== null && common.startVar >= 0x4000 && common.startVar < 0x8000) pre.vars[common.startVar] = common.startVal ?? 0;
  return pre;
}
