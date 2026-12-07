// SPDX-License-Identifier: GPL-3.0-or-later

// Reference reader of the route guide's shops and NPC gifts.
// The same reading lua/lib/guide.lua does at runtime, written again in JS over any byte source: a ROM file (tools/guide-scan.mjs) or
// the emulator's memory (harness/scenarios/route-guide.mjs, which compares it with what the client sends). Readers are async so both fit:
//   rd = { r8(addr), r16(addr), r32(addr) }  (addresses are GBA ones, 0x08000000...)
//   ops = { name -> { op, len } } and tb = { type -> { n, script } } from lua/data/[<id>/]storyscan.lua (parseStoryData)
// What it finds, from the scripts of a map's objects, bg events and coord events (every branch taken):
//   marts: `pokemart <list>` (the list is u16 item ids until 0);
//   gifts: the obtain-item standard call (callstd 0 after setvar/setorcopyvar 0x8000 item, 0x8001 quantity), additem, givemon, giveegg.
// A gift is "plain" when the only conditions on the way to it are the received flag the script itself sets after giving (the
// guard: checked unset, set again in the same walk) and the player's own answers (yes/no, menus, a won trainer battle). Any other
// condition (a flag that must be set, a story var, the result of a special) makes it "may" give: story state cannot be read statically.
const GBA = 0x08000000;
const inRom = (p) => p >= GBA && p < GBA + 0x02000000;
export const VAR_RESULT = 0x800D;
const STD_OBTAIN_ITEM = 0, STD_MSGBOX_YESNO = 5;
// bg event kinds that carry a script (include/global.fieldmap.h BG_EVENT_*)
const BG_SCRIPT_MAX = 4;
// results that are not story state: the player's answers, or a bag / party room check made before giving
const DIALOG = new Set(['yesno', 'multi', 'room']);
export const LIMITS = { states: 6000, steps: 800 };
const RET_MAX = 4; // calls nested deeper than this are stepped over

export function opTable(data) {
  const ops = {};
  for (const [op, c] of Object.entries(data.cmds)) ops[c.name] = { op: Number(op), len: c.len };
  return ops;
}

// Script vars the walker tracks as constants: a var the script sets (setvar, a copy of a known var, addvar / subvar) holds a
// known value until something else writes it. A compare of two known values decides its branch (only the path the game takes is
// followed), and a gift item, quantity or decoration read from a var resolves when the var is known. Vars of 0x8000 and up are the
// temporaries (0x800C = the facing, 0x800D = the last result, 0x800F = the last talked to); a compare on a copy of the facing, of a
// dialog result or of the player's gender is the player's own, not story state.
const VAR_FACING = 0x800C, VAR_LAST_TALKED = 0x800F;
const PLAYER = new Set(['facing', 'talked', 'gender']);
const cmpSign = (x, y) => (x < y ? -1 : x > y ? 1 : 0);
// Whether goto_if / call_if with condition cond (0 LT, 1 EQ, 2 GT, 3 LE, 4 GE, 5 NE) is taken after a compare with sign c
const taken = (c, cond) => [c < 0, c === 0, c > 0, c <= 0, c >= 0, c !== 0][cond] ?? null;
const without = (o, k) => { if (!(k in o)) return o; const n = { ...o }; delete n[k]; return n; };
// story vars (0x4000-0x7FFF) are counters and menu states: a few of them are tracked (a shop counter's menu choice prunes the paths
// that cannot happen), but every one tracked multiplies the states, so only the listed ones are
const STORY_TRACKED = new Set([0x4002]); // the frontier counters' menu choice (a temp var set at each NPC's root)
const isStory = (k) => k >= 0x4000 && k < 0x8000;
const withKey = (o, k, v) => {
  if (v === undefined) return without(o, k);
  if (isStory(k) && !STORY_TRACKED.has(k)) return without(o, k);
  return { ...o, [k]: v };
};
const varsKey = (o) => Object.keys(o).sort((x, y) => x - y).map((k) => `${k}=${o[k]}`).join(',');

// Walks one script root. Returns { gifts: [{ a, kind, item?, qty?, species?, level?, held?, bp?, cons }], marts: [{ a, list, cons }],
// decos: [{ a, list, cons }], setFlags: Set }. A gift with bp set is a Battle Frontier point-shop purchase (kind item, or decor for
// a decoration): bp is its cost in points, 0 when the walker cannot read it.
// A root that reaches the state cap is walked again "coarse" (conditions left out of the state key, so each place is visited once per
// var / flag state): what only that pass finds is added as a "may give" (its path conditions are unknown), never as a proof.
export async function walk(rd, data, root, limits = LIMITS) {
  const w = await walkOnce(rd, data, root, limits, false);
  if (!w.truncated) return w;
  const c = await walkOnce(rd, data, root, limits, true);
  const gk = (g) => `${g.kind}:${g.a}:${g.item ?? g.species}:${g.qty ?? g.level ?? ''}`;
  const have = new Set(w.gifts.map(gk));
  for (const g of c.gifts) if (!have.has(gk(g))) w.gifts.push({ ...g, ctxs: [['?']] });
  const ml = new Set(w.marts.map((m) => m.list)), dl = new Set(w.decos.map((m) => m.list));
  for (const m of c.marts) if (!ml.has(m.list)) w.marts.push(m);
  for (const m of c.decos) if (!dl.has(m.list)) w.decos.push(m);
  for (const f of c.setFlags) w.setFlags.add(f);
  return w;
}

async function walkOnce(rd, data, root, limits, coarse) {
  const cmds = data.cmds, tb = data.tb;
  const byName = {};
  for (const [op, c] of Object.entries(cmds)) byName[c.name] = Number(op);
  const bpSpecials = new Set(data.specials.map((n, i) => (n === 'TakeFrontierBattlePoints' ? i : -1)).filter((i) => i >= 0));
  const gifts = new Map(), marts = new Map(), decos = new Map(), setFlags = new Set();
  const seen = new Set();
  const stack = [{ a: root, cons: [], vars: {}, org: {}, flags: {}, ret: [], bp: undefined, last: null, rs: 'unknown' }];
  let states = 0;
  const addGift = (g, st) => {
    const k = `${g.kind}:${g.a}:${g.item ?? g.species}:${g.qty ?? g.level ?? ''}`;
    const e = gifts.get(k) ?? { ...g, ctxs: [] };
    if (e.ctxs.length < 8) e.ctxs.push(st.cons);
    gifts.set(k, e);
  };
  // the last result changed: a constant held for it is stale
  const result = (st, src) => ({ ...st, rs: src, vars: without(st.vars, VAR_RESULT), org: without(st.org, VAR_RESULT) });
  // an item or decoration was added: the vars that named it (and the points it cost) are done with. A counter loops back to its menu
  // after each purchase, and a stale choice would make every purchase a new state of the whole menu
  const spent = (st) => ({ ...st, bp: undefined, vars: Object.fromEntries(Object.entries(st.vars).filter(([k]) => k !== '32776' && k !== '32777')) });
  const val = (st, v) => (v < 0x4000 ? v : st.vars[v]); // an operand that is a number or a var
  while (stack.length && states < limits.states) {
    let st = stack.pop();
    let { a } = st;
    for (let steps = 0; steps < limits.steps; steps++) {
      const key = `${a}|${coarse ? '' : st.cons.join(',')}|${varsKey(st.vars)}|${varsKey(st.org)}|${varsKey(st.flags)}|${st.ret.map((r) => `${r.a}`).join('>')}|${st.bp}|${st.last ? st.last.k + (st.last.id ?? st.last.src ?? st.last.c ?? '') : ''}|${st.rs}`;
      if (seen.has(key)) break;
      seen.add(key);
      states++;
      if (!inRom(a)) break;
      const op = await rd.r8(a);
      const c = cmds[op];
      if (!c) break;
      const name = c.name;
      let len = c.len;
      // a goto_if / call_if after a compare: the target is followed when the compare says so; for two known values only the path the
      // game takes. Otherwise both are followed, each with its constraint: a flag test gives 1 when set, 0 when not (EQ / LT conditions)
      const branch = async (target, cond, kind) => {
        const L = st.last;
        let tk, fall;
        if (L && L.k === 'cmp') {
          const t = taken(L.c, cond);
          if (t !== null) {
            if (t) { if (kind === 'goto') return target; stack.push({ ...st, a: target }); }
            return null;
          }
          tk = fall = ['?'];
        } else if (!L) { tk = fall = ['?']; }
        else if (L.k === 'flag') {
          const set = cond === 1; // EQ: the flag is set; LT (0): it is not set
          tk = [`f${set ? '+' : '-'}${L.id}`]; fall = [`f${set ? '-' : '+'}${L.id}`];
        } else if (L.k === 'res') {
          tk = fall = DIALOG.has(L.src) || PLAYER.has(L.src) ? [] : [`r${L.src}`];
        } else if (L.k === 'var') {
          const story = L.id >= 0x4000 && L.id < 0x8000;
          tk = fall = story ? [`v${L.id}`] : [`s${L.id.toString(16)}`];
        } else { tk = fall = [`t${L.k}`]; }
        const add = (l) => [...st.cons, ...l.filter((x) => !st.cons.includes(x))];
        stack.push({ ...st, a: target, cons: add(tk) });
        if (kind === 'goto') { st = { ...st, cons: add(fall) }; }
        return null;
      };
      if (name === 'trainerbattle') {
        const type = await rd.r8(a + 1), t = tb[type];
        if (!t) break;
        len = 6 + 4 * t.n;
        if (t.script >= 0) stack.push({ ...st, a: await rd.r32(a + 6 + 4 * t.script), last: null });
        st = result(st, 'multi');
      } else if (name === 'goto') {
        a = await rd.r32(a + 1);
        continue;
      } else if (name === 'call') {
        { const t = await rd.r32(a + 1); if (st.ret.length < RET_MAX && !st.ret.some((r) => r.t === t)) { st = { ...st, ret: [...st.ret, { a: a + len, t, cons: st.cons, last: st.last }] }; a = t; continue; } }
      } else if (name === 'goto_if') {
        const go = await branch(await rd.r32(a + 2), await rd.r8(a + 1), 'goto');
        if (go !== null) { a = go; continue; }
      } else if (name === 'call_if') {
        // the callee runs in the taken case; the caller goes on either way, so only the callee carries the condition
        const t = await rd.r32(a + 2), cond = await rd.r8(a + 1);
        const save = st;
        if (st.ret.length < RET_MAX && !st.ret.some((r) => r.t === t)) st = { ...st, ret: [...st.ret, { a: a + len, t, cons: st.cons, last: st.last }] };
        await branch(t, cond, 'call');
        st = save;
      } else if (name === 'callstd' || name === 'gotostd') {
        const id = await rd.r8(a + 1);
        if (id === STD_OBTAIN_ITEM) {
          const item = st.vars[0x8000], qty = st.vars[0x8001];
          if (item !== undefined && qty !== undefined && item < 0x4000 && qty < 0x4000) addGift({ a, kind: 'item', item, qty }, st);
        } else if (id === STD_MSGBOX_YESNO) {
          st = result(st, 'yesno');
        }
        if (name === 'gotostd') break;
      } else if (name === 'callstd_if' || name === 'gotostd_if') {
        // an item / message standard script under a condition: not followed
      } else if (name === 'setvar' || name === 'setorcopyvar') {
        const v = await rd.r16(a + 1), x = await rd.r16(a + 3);
        const copy = name === 'setorcopyvar' && x >= 0x4000;
        st = { ...st, vars: withKey(st.vars, v, copy ? st.vars[x] : x), org: withKey(st.org, v, copy ? (x === VAR_RESULT ? st.rs : st.org[x]) : undefined) };
      } else if (name === 'copyvar') {
        const v = await rd.r16(a + 1), x = await rd.r16(a + 3);
        const o = x === VAR_RESULT ? st.rs : x === VAR_FACING ? 'facing' : x === VAR_LAST_TALKED ? 'talked' : st.org[x];
        st = { ...st, vars: withKey(st.vars, v, st.vars[x]), org: withKey(st.org, v, o) };
      } else if (name === 'addvar' || name === 'subvar') {
        const v = await rd.r16(a + 1), x = await rd.r16(a + 3);
        const cur = v >= 0x4000 && v < 0x8000 ? undefined : st.vars[v]; // a story-var counter is not tracked: its values multiply the states
        st = { ...st, vars: withKey(st.vars, v, cur === undefined ? undefined : (name === 'addvar' ? cur + x : cur - x) & 0xffff), org: without(st.org, v) };
      } else if (name === 'additem') {
        const item = val(st, await rd.r16(a + 1)), qty = val(st, await rd.r16(a + 3));
        if (item !== undefined && qty !== undefined && item < 0x4000 && qty < 0x4000) {
          addGift({ a, kind: 'item', item, qty, silent: true, ...(st.bp !== undefined ? { bp: st.bp } : {}) }, st);
        }
        st = spent(result(st, 'room'));
      } else if (name === 'adddecoration') {
        // only a Battle Frontier point purchase is kept: a decoration won at the Game Corner is a coin prize
        const item = val(st, await rd.r16(a + 1));
        if (st.bp !== undefined && item !== undefined && item > 0 && item < 0x4000) addGift({ a, kind: 'decor', item, qty: 1, bp: st.bp }, st);
        st = spent(result(st, 'room'));
      } else if (name === 'waitstate') {
        // the script waits for a menu or a window: what it was given in 0x8004..0x8009 is consumed there (the Battle Frontier counters
        // loop back to their menu with the last choice still set, which would make every choice a new state of the whole menu)
        st = { ...st, vars: Object.fromEntries(Object.entries(st.vars).filter(([k]) => k < 0x8004 || k > 0x8009)), org: Object.fromEntries(Object.entries(st.org).filter(([k]) => k < 0x8004 || k > 0x8009)) };
      } else if (name === 'special') {
        // TakeFrontierBattlePoints: what follows on this path is paid in points; the cost was copied to 0x8004 just before
        if (bpSpecials.has(await rd.r16(a + 1))) st = { ...st, bp: st.vars[0x8004] ?? 0 };
        // a special takes its arguments in 0x8004..0x8007 and may leave its answer there: those are no longer known
        const keep = Object.fromEntries(Object.entries(st.vars).filter(([k]) => k < 0x8004 || k > 0x8007));
        st = { ...st, vars: keep, org: Object.fromEntries(Object.entries(st.org).filter(([k]) => k < 0x8004 || k > 0x8007)) };
      } else if (name === 'givemon') {
        const species = await rd.r16(a + 1), level = await rd.r8(a + 3), held = await rd.r16(a + 4);
        if (species < 0x4000 && species > 0) addGift({ a, kind: 'mon', species, level, held: held < 0x4000 ? held : 0 }, st);
        st = result(st, 'room');
      } else if (name === 'giveegg') {
        const species = await rd.r16(a + 1);
        if (species < 0x4000 && species > 0) addGift({ a, kind: 'egg', species }, st);
        st = result(st, 'room');
      } else if (name === 'pokemart') {
        const list = await rd.r32(a + 1);
        if (inRom(list) && !marts.has(list)) marts.set(list, { a, list, cons: st.cons });
      } else if (name === 'pokemartdecoration' || name === 'pokemartdecoration2') {
        const list = await rd.r32(a + 1);
        if (inRom(list) && !decos.has(list)) decos.set(list, { a, list, cons: st.cons });
      } else if (name === 'setflag' || name === 'clearflag') {
        const f = await rd.r16(a + 1);
        if (name === 'setflag') setFlags.add(f);
        st = { ...st, flags: { ...st.flags, [f]: name === 'setflag' ? 1 : 0 } };
      } else if (name === 'checkflag') {
        const f = await rd.r16(a + 1);
        st = { ...st, last: f in st.flags ? { k: 'cmp', c: cmpSign(st.flags[f], 1) } : { k: 'flag', id: f } };
      } else if (name === 'compare_var_to_value' || name === 'compare_var_to_var') {
        const v = await rd.r16(a + 1), x = await rd.r16(a + 3);
        const lhs = st.vars[v], rhs = name === 'compare_var_to_value' ? x : st.vars[x];
        const o = v === VAR_RESULT ? st.rs : v === VAR_FACING ? 'facing' : v === VAR_LAST_TALKED ? 'talked' : st.org[v];
        st = { ...st, last: lhs !== undefined && rhs !== undefined ? { k: 'cmp', c: cmpSign(lhs, rhs) } : o !== undefined ? { k: 'res', src: o } : { k: 'var', id: v } };
      } else if (name === 'checktrainerflag') {
        st = { ...st, last: { k: 'trainer' } };
      } else if (name === 'yesnobox' || /^multichoice/.test(name) || name === 'dynmultichoice') {
        st = result(st, name === 'yesnobox' ? 'yesno' : 'multi');
      } else if (name === 'checkitemspace') {
        st = result(st, 'room');
      } else if (name === 'specialvar') {
        const dst = await rd.r16(a + 1), idx = await rd.r16(a + 3);
        const sn = data.specials[idx] ?? '';
        const src = /PartyCount|PartySize/.test(sn) ? 'room' : `special${idx}`;
        // the answer lands in dst: only a compare of VAR_RESULT itself reads the last result
        st = dst === VAR_RESULT ? result(st, src) : { ...st, vars: without(st.vars, dst), org: withKey(st.org, dst, src) };
      } else if (name === 'checkplayergender') {
        st = result(st, 'gender');
      } else if (/^(checkitem|checkitemtype|checkpcitem|checkdecor|checkdecorspace|checkpartymove|getpartysize|random|checkmoney|checkcoins|getplayerxy|getpokenewsactive)$/.test(name)) {
        st = result(st, name);
      } else if (name === 'return') {
        // back to the caller: what the callee did to the vars stays, its conditions do not (it returns on every path that reaches here)
        if (!st.ret.length) break;
        const f = st.ret[st.ret.length - 1];
        st = { ...st, ret: st.ret.slice(0, -1), cons: f.cons, last: f.last };
        a = f.a;
        continue;
      } else if (/^(end|endram|returnram|gotonative|gotopostbattlescript|gotobeatenscript)$/.test(name) || /^warp/.test(name)) {
        break;
      }
      if (len === null || len === undefined) break;
      a += len;
    }
  }
  return { gifts: [...gifts.values()], marts: [...marts.values()], decos: [...decos.values()], setFlags, states, truncated: states >= limits.states };
}

export function classify(gift, setFlags) {
  let guard = null, may = gift.ctxs.length > 0;
  const why = [];
  for (const cons of gift.ctxs) {
    let g = null, clean = true;
    for (const c of cons) {
      const m = /^f([+-])(\d+)$/.exec(c);
      if (m && m[1] === '-' && setFlags.has(Number(m[2]))) { g ??= Number(m[2]); continue; }
      clean = false;
      if (!why.includes(c)) why.push(c);
    }
    if (clean) may = false;
    guard ??= g;
  }
  return { may, guard, why };
}

// The roots of a map: its objects, bg events with a script and coord events with a script
export async function roots(rd, header) {
  const out = [];
  const ev = await rd.r32(header + 4);
  if (!inRom(ev)) return out;
  const nObj = await rd.r8(ev), nCoord = await rd.r8(ev + 2), nBg = await rd.r8(ev + 3);
  const pObj = await rd.r32(ev + 4), pCoord = await rd.r32(ev + 12), pBg = await rd.r32(ev + 16);
  for (let i = 0; i < Math.min(nObj, 64) && inRom(pObj); i++) {
    const o = pObj + i * 24, s = await rd.r32(o + 16);
    if (inRom(s)) out.push({ src: 'obj', i, addr: s, hide: await rd.r16(o + 20), gfx: await rd.r8(o + 1) });
  }
  for (let i = 0; i < Math.min(nBg, 64) && inRom(pBg); i++) {
    const b = pBg + i * 12, kind = await rd.r8(b + 5);
    const s = await rd.r32(b + 8);
    if (kind <= BG_SCRIPT_MAX && inRom(s)) out.push({ src: 'bg', i, addr: s, hide: 0, gfx: 0 });
  }
  for (let i = 0; i < Math.min(nCoord, 64) && inRom(pCoord); i++) {
    const c = pCoord + i * 16, s = await rd.r32(c + 12);
    if (inRom(s)) out.push({ src: 'coord', i, addr: s, hide: 0, gfx: 0 });
  }
  return out;
}

// Shops and gifts of one map header, in script order (objects, then bg events, then coord events; by command address inside one):
//   marts: [{ list, items: [id] }]    one per distinct list (money, items)
//   decos: [{ list, items: [id] }]    one per distinct list of an Emerald decoration shop (money; the ids are decoration ids)
//   points: [{ kind: 'item' | 'decor', id, cost }]   what a Battle Frontier point counter sells, in script order, one per distinct id (cost in points)
//   gifts: [{ kind, item, qty | species, level, guard, may, hide }]  one per distinct (kind, id, quantity or level): the give sites
//     of one gift merge: may only when every site is conditional, guard = the first received flag found, hide = 0 when any NPC
//     that gives it is always there, else the first NPC's hide flag
export async function mapShopsGifts(rd, data, header) {
  const marts = [], decos = [], points = [], gifts = new Map();
  const seenMart = new Set(), seenPoint = new Set();
  const list = async (at) => {
    const items = [];
    for (let k = 0; k < 64; k++) { const it = await rd.r16(at + k * 2); if (!it) break; items.push(it); }
    return items;
  };
  for (const r of await roots(rd, header)) {
    const w = await walk(rd, data, r.addr);
    for (const m of w.marts) {
      if (seenMart.has(m.list)) continue;
      seenMart.add(m.list);
      marts.push({ list: m.list, items: await list(m.list) });
    }
    // a game without Emerald's decoration table (FireRed and its hacks keep the opcodes but have no decoration shops) lists none
    for (const m of data.noDecor ? [] : w.decos) {
      if (seenMart.has(m.list)) continue;
      seenMart.add(m.list);
      decos.push({ list: m.list, items: await list(m.list) });
    }
    for (const g of [...w.gifts].sort((x, y) => x.a - y.a)) {
      if (g.bp !== undefined) {
        const k = `${g.kind}:${g.item}`;
        if (!seenPoint.has(k)) { seenPoint.add(k); points.push({ kind: g.kind, id: g.item, cost: g.bp }); }
        continue;
      }
      if (g.kind === 'decor') continue;
      const c = classify(g, w.setFlags);
      const key = `${g.kind}:${g.item ?? g.species}:${g.qty ?? g.level ?? 0}`;
      const e = gifts.get(key) ?? { kind: g.kind, item: g.item, qty: g.qty, species: g.species, level: g.level, guard: null, may: true, hide: undefined, why: [] };
      e.guard ??= c.guard;
      e.may = e.may && c.may;
      e.hide = e.hide === undefined ? r.hide : (e.hide === 0 || r.hide === 0 ? 0 : e.hide);
      for (const x of c.why) if (!e.why.includes(x)) e.why.push(x);
      gifts.set(key, e);
    }
  }
  return { marts, decos, points, gifts: [...gifts.values()] };
}
