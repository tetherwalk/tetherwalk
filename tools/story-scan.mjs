#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// Static pass of the story QA sweep.
//
//   node tools/story-scan.mjs <id> [--md] [--all] [--arrival] [--out <file>] [--rom <file>] [--no-file]
//   node tools/story-scan.mjs <id> --menus     writes lua/data/[<dir>/]menus.lua (the own menus, ownMenus below) and stops
//
// <id>        bpee | bpes | bpre | bpge (a record of lua/data/roms.lua)
// default     writes the compact table to .local[-<id>]/story-scan-<id>.tsv and prints ONLY the flagged rows, one line each
// --md        prints the section-2 style markdown inventory instead (chapters, "starts by", "asks the player", family, risk)
// --all       prints every story row, not only the flagged ones
// --arrival   also prints the arrival scripts (ON_LOAD / ON_TRANSITION / ON_RESUME / ON_WARP_INTO) that write the story
//
// It reads the ROM bytes (the dump is found by SHA-1: $COOP_ROM, else the usual dump folder; never copied, never written) and
// the generated data of lua/data/ (map groups, policies, one-time table, lua/data/[<id>/]storyscan.lua). No pret, no emulator.
import { writeFileSync, mkdirSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { pathToFileURL } from 'node:url';
import { loadGame, mapRoots, analyse, policyOfFlag, policyOfVar, root, VARS_START, STD } from './story-lib.mjs';

const VAR_RESULT = 0x800D;

// ---------------------------------------------------------------- names of specials by role (the index comes from the ROM's
// scripts, the name from the generated table; a game without one of these names simply never matches)
const SCREEN = new Set(['ChooseMonForMoveTutor', 'ChoosePartyMon', 'DoInGameTradeScene', 'ChangeBoxPokemonNickname',
  'ChangePokemonNickname', 'EnterSafariMode', 'ChooseHalfPartyForBattle', 'OpenPokenavForTutorial', 'DisplayBerryPowderVendorMenu',
  'GameClear', 'CableCar', 'ShowContestEntryMonPic', 'ChooseSendDaycareMon', 'ShowDaycareLevelMenu', 'ChooseMonForDaycare',
  'SelectMoveTutorMon', 'SelectMoveDeleterMove', 'ChooseMonForMoveRelearner', 'ShowPokemonStorageSystem', 'ChooseItemsToTossFromBag']);
const LEGEND = new Set(['BattleSetup_StartLegendaryBattle', 'StartRegiBattle', 'BattleSetup_StartLatiBattle',
  'BattleSetup_StartRoamerBattle', 'StartGroudonKyogreBattle', 'StartLegendaryBattle', 'StartDroughtWeatherBattle']);
// screens each player opens in their own game inside a shared scene, behind the per-player step barrier (lua/lib/story.lua STEPS)
const STEP_SCREENS = new Set(['StartWallClock', 'ViewWallClock']);
// pick specials: a choice only one player can have
const PICK = new Set(['ChooseStarter']);

// ---------------------------------------------------------------- features of one root, in the prototype's vocabulary
function features(g, f) {
  const names = new Set([...f.specials.keys()].map((i) => g.data.specials[i] ?? `special#${i}`));
  const ui = new Set([...f.uiSpecials].map((i) => g.data.specials[i] ?? `special#${i}`));
  const op = (n) => f.ops.get(n) ?? 0;
  return {
    names, ui,
    yesno: f.menus.filter((m) => m.kind === 'yesno').length,
    multi: f.menus.filter((m) => m.kind === 'multi').length,
    givemon: f.givemon, items: f.items, removeitem: op('removeitem'), money: op('addmoney') + op('removemoney'),
    trainers: f.trainers.size, wild: f.wild, warps: f.warps.size, movePlayer: f.movePlayer, naming: f.naming,
    heal: names.has('HealPlayerParty'),
  };
}
const anyIn = (set, names) => [...names].some((n) => set.has(n));

function classify(g, r) {
  const x = r.x;
  const perPlayer = x.givemon || x.items || x.money || x.naming || x.heal || anyIn(SCREEN, x.names);
  if (anyIn(PICK, x.names)) return ['F1a', 'OK', 'shared; parallel pick, the host arbitrates the claims (step barrier)'];
  if (x.names.has('StartWallClock')) return ['F2', 'OK', 'shared; each sets its own clock (step barrier)'];
  if (x.names.has('CountPlayerTrainerStars')) return ['F6', 'FORCED', 'shared'];
  if (anyIn(LEGEND, x.names) || x.wild) return ['F4b', 'DIVERGE', 'shared; each battles its own'];
  if (anyIn(SCREEN, x.names) || x.naming) return ['F1b', 'DIVERGE', 'shared; screen in both'];
  if ((x.yesno || x.multi) && perPlayer) return ['F1b', 'FORCED', 'shared'];
  if (x.yesno || x.multi) return ['F1c', 'OK', 'shared'];
  if (x.trainers) return ['F4a', 'OK', 'shared; pair battle'];
  if (x.givemon || x.items || x.removeitem || x.money) return ['F2', 'OK', 'shared; each its own'];
  if (x.warps) return ['F5', 'OK', 'shared'];
  return ['F3', 'OK', 'shared'];
}

function asks(r) {
  const x = r.x, s = x.names, out = [];
  if (anyIn(PICK, s)) out.push('starter screen');
  if (s.has('StartWallClock')) out.push('set-clock screen');
  if (s.has('ChooseMonForMoveTutor')) out.push('party screen (tutor)');
  if (s.has('ChoosePartyMon')) out.push('party screen');
  if (s.has('DoInGameTradeScene')) out.push('in-game trade');
  if (x.naming) out.push('nickname');
  if (s.has('ChooseHalfPartyForBattle')) out.push('pick 3 for a multi');
  if (s.has('OpenPokenavForTutorial')) out.push('PokéNav screen');
  if (s.has('EnterSafariMode')) out.push('Safari entry');
  if (s.has('CableCar')) out.push('cable car ride');
  if (s.has('GameClear')) out.push('Hall of Fame');
  if (x.yesno) out.push('yes/no');
  if (x.multi) out.push('choice menu');
  if (x.givemon) out.push('receive Pokémon');
  if (x.items) out.push('receive item');
  if (x.removeitem) out.push('hand in item');
  if (x.money) out.push('money');
  if (x.heal) out.push('heal');
  if (x.trainers) out.push(x.trainers > 1 ? `trainer battle (${x.trainers} variants)` : 'trainer battle');
  if (anyIn(LEGEND, s) || x.wild) out.push('wild/legendary battle');
  if (s.has('StartWallyTutorialBattle')) out.push("Wally's catch (watch)");
  if (x.movePlayer) out.push('forced movement');
  if (x.warps) out.push('warp');
  return out.join(', ') || 'cutscene / state only';
}

// ---------------------------------------------------------------- branches of a menu (what each answer can write or warp to)
// Follows the script after the menu once per possible answer, evaluating the compare + goto_if chains on VAR_RESULT when the
// answer decides them and taking both ways otherwise. Returns [{ answer, writes: Set("f:id"/"v:id" of shared ones), warps }].
const COND = [[1, 0, 0], [0, 1, 0], [0, 0, 1], [1, 1, 0], [0, 1, 1], [1, 0, 1]]; // lt eq gt le ge ne by comparison result
const KEEPS_RESULT = /^(compare\w*|goto_if|call_if|goto|call|return|setflag|clearflag|checkflag|msgbox|waitmessage|closemessage|playse|waitse|delay|lock\w*|release\w*|faceplayer|applymovement|waitmovement|fadescreen|playfanfare|waitfanfare|playbgm|fadedefaultbgm|fadeoutbgm|fadeinbgm|savebgm|special|setvar|addvar|subvar|nop|nop1|setmetatile|opendoor|closedoor|waitdooranim|turnobject|move\w*)$/;
export function menuBranches(g, menuAddr, answers, maxSteps = 4000) {
  const c0 = g.data.cmds[g.r8(menuAddr)];
  const out = [];
  for (const answer of answers) {
    const eff = { answer, writes: new Set(), warps: new Set(), path: [], namingAt: -1 };
    const seen = new Set();
    let steps = 0;
    // al: the var the answer was copied to (`switch VAR_RESULT` is copyvar VAR_0x8000, VAR_RESULT, then compares VAR_0x8000)
    const work = [{ a: menuAddr + c0.len, stack: [], cmp: null, res: answer, al: null }];
    while (work.length && steps < maxSteps) {
      const w = work.pop();
      for (; steps < maxSteps; steps++) {
        const key = `${w.a}:${w.cmp}:${w.res}:${w.stack.join(',')}`;
        if (seen.has(key) || !g.ok(w.a)) break;
        seen.add(key);
        const c = g.data.cmds[g.r8(w.a)];
        if (!c) break;
        const n = c.name, a = w.a;
        let len = c.len;
        if (n === 'trainerbattle') { const t = g.data.tb[g.r8(a + 1)]; if (!t) break; len = 6 + 4 * t.n; }
        if (len == null) break;
        eff.path.push(a);
        if ((n === 'special' || n === 'specialvar') && eff.namingAt < 0
          && /Nickname|NamingScreen/.test(g.data.specials[g.r16(a + (n === 'special' ? 1 : 3))] ?? '')) eff.namingAt = eff.path.length - 1;
        if (n === 'trainerbattle') eff.battle = true;
        if (n === 'goto') { w.a = g.r32(a + 1); continue; }
        if (n === 'call') { w.stack.push(a + len); w.a = g.r32(a + 1); continue; }
        if (n === 'return') { if (!w.stack.length) break; w.a = w.stack.pop(); continue; }
        if (n === 'goto_if' || n === 'call_if') {
          const cond = COND[g.r8(a + 1)];
          const r = cond && w.cmp !== null ? cond[w.cmp] : null;
          const take = () => { if (n === 'call_if') w.stack.push(a + len); w.a = g.r32(a + 2); };
          if (r === 1) { take(); continue; }
          if (r === 0) { w.a = a + len; continue; }
          if (eff.lin == null) eff.lin = eff.path.length; // the first fork the answer does not decide: the path is a union from here
          work.push({ a: g.r32(a + 2), stack: n === 'call_if' ? [...w.stack, a + len] : [...w.stack], cmp: w.cmp, res: w.res, al: w.al });
          w.a = a + len; continue;
        }
        if (n === 'compare_var_to_value') {
          const v = g.r16(a + 1), k = g.r16(a + 3);
          w.cmp = (v === VAR_RESULT || (w.al !== null && v === w.al)) && w.res !== null ? (w.res < k ? 0 : w.res === k ? 1 : 2) : null;
        } else if (n === 'compare_var_to_var' || n === 'checkflag') {
          w.cmp = null;
        } else if (n === 'setflag' || n === 'clearflag') {
          const id = g.r16(a + 1);
          if (policyOfFlag(g, id)) eff.writes.add(`f:${id}`);
        } else if (/^(setvar|addvar|subvar|copyvar|setorcopyvar)$/.test(n)) {
          const id = g.r16(a + 1);
          if (policyOfVar(g, id)) eff.writes.add(`v:${id}`);
          if (id === VAR_RESULT) w.res = n === 'setvar' ? g.r16(a + 3) : null;
          else if (n === 'copyvar' && g.r16(a + 3) === VAR_RESULT) w.al = id;
          else if (id === w.al) w.al = null;
        } else if (/^warp/.test(n)) {
          eff.warps.add(`${n}:${g.r8(a + 1)}.${g.r8(a + 2)}.${g.r8(a + 3)}`);
          break;
        } else if (/^(end|endram|returnram|killscript)$/.test(n)) {
          break;
        } else if (!KEEPS_RESULT.test(n)) {
          w.res = null;
        }
        w.a = a + len;
      }
    }
    out.push(eff);
  }
  return out;
}
const sameSet = (x, y) => x.size === y.size && [...x].every((v) => y.has(v));

// The commands one answer reaches whatever the later forks do: every path from `start` (the command after the menu) with
// VAR_RESULT = answer is followed on its own (both sides of a fork the answer does not decide), and the result is the first
// path's commands that every path has, in order. A path that loops back (a menu asked again) does not count: the way out is
// another path (LOOP when every path does). null when there are more than `cap` paths.
export const LOOP = 'loop'; // mustReach: every path of the answer loops back
export function mustReach(g, start, answer, cap = 256) {
  const paths = [];
  const work = [{ a: start, stack: [], cmp: null, res: answer, al: null, p: [], seen: new Set() }];
  let forks = 0;
  while (work.length) {
    const w = work.pop();
    let loop = false;
    for (let steps = 0; steps < 4000; steps++) {
      const key = `${w.a}:${w.stack.join(',')}`;
      if (w.seen.has(key)) { loop = true; break; }
      if (!g.ok(w.a)) break;
      w.seen.add(key);
      const c = g.data.cmds[g.r8(w.a)];
      if (!c) break;
      const n = c.name, a = w.a;
      let len = c.len;
      if (n === 'trainerbattle') { const t = g.data.tb[g.r8(a + 1)]; if (!t) break; len = 6 + 4 * t.n; }
      if (len == null) break;
      w.p.push(a);
      if (n === 'goto') { w.a = g.r32(a + 1); continue; }
      if (n === 'call') { w.stack.push(a + len); w.a = g.r32(a + 1); continue; }
      if (n === 'return') { if (!w.stack.length) break; w.a = w.stack.pop(); continue; }
      if (n === 'gotostd' || n === 'gotoram') break; // never comes back: this path ends in a standard script
      if (n === 'gotostd_if') { // the same, on a condition: the taken side ends here
        const cond = COND[g.r8(a + 1)];
        const r = cond && w.cmp !== null ? cond[w.cmp] : null;
        if (r === 1) break;
        if (r === null) { if (++forks > cap) return null; paths.push([...w.p]); }
        w.a = a + len; continue;
      }
      if (n === 'goto_if' || n === 'call_if') {
        const cond = COND[g.r8(a + 1)];
        const r = cond && w.cmp !== null ? cond[w.cmp] : null;
        const taken = { a: g.r32(a + 2), stack: n === 'call_if' ? [...w.stack, a + len] : [...w.stack] };
        if (r === 1) { Object.assign(w, taken); continue; }
        if (r === null) {
          if (++forks > cap) return null;
          work.push({ ...w, ...taken, p: [...w.p], seen: new Set(w.seen) });
        }
        w.a = a + len; continue;
      }
      if (n === 'compare_var_to_value') {
        const v = g.r16(a + 1), k = g.r16(a + 3);
        w.cmp = (v === VAR_RESULT || (w.al !== null && v === w.al)) && w.res !== null ? (w.res < k ? 0 : w.res === k ? 1 : 2) : null;
      } else if (n === 'compare_var_to_var' || n === 'checkflag') {
        w.cmp = null;
      } else if (/^(setvar|addvar|subvar|copyvar|setorcopyvar)$/.test(n)) {
        const id = g.r16(a + 1);
        if (id === VAR_RESULT) w.res = n === 'setvar' ? g.r16(a + 3) : null;
        else if (n === 'copyvar' && g.r16(a + 3) === VAR_RESULT) w.al = id;
        else if (id === w.al) w.al = null;
      } else if (/^warp/.test(n) || /^(end|endram|returnram|killscript)$/.test(n)) {
        break;
      } else if (n === 'yesnobox' || (n === 'callstd' && g.r8(a + 1) === STD.MSGBOX_YESNO)) {
        // a later yes/no: VAR_RESULT is YES or NO, nothing else (a goto_if chain on it has no third way out)
        if (++forks > cap) return null;
        work.push({ ...w, a: a + len, stack: [...w.stack], res: 0, al: null, p: [...w.p], seen: new Set(w.seen) });
        w.res = 1; w.al = null;
      } else if (!KEEPS_RESULT.test(n)) {
        w.res = null;
      }
      w.a = a + len;
    }
    if (!loop) paths.push(w.p);
  }
  if (!paths.length) return LOOP;
  const sets = paths.slice(1).map((q) => new Set(q));
  return [...new Set(paths[0])].filter((a) => sets.every((x) => x.has(a)));
}

const ANSWERS = { yesno: [1, 0], multi: [0, 1, 2, 3, 4, 5, 6, 7, 127] };
const WAIT_CMD = /^(callstd|callstd_if|yesnobox|multichoice|multichoicedefault|multichoicegrid|waitbuttonpress)$/;
export function waitKey(g, a) {
  const c = g.data.cmds[g.r8(a)];
  return c && WAIT_CMD.test(c.name) ? a + c.len : null;
}
// the join of the ways the answers take: past their common start (the compare / goto_if chain that dispatches the answer), the
// first command of the first way that every other way reaches too. Returns { addr, rest } (rest = that way from the join) or null.
export function joinOf(paths) {
  let p = 0;
  while (paths.every((q) => p < q.length && q[p] === paths[0][p])) p++;
  const rests = paths.map((q) => q.slice(p));
  const others = rests.slice(1).map((q) => new Set(q));
  const i = rests[0].findIndex((a) => others.every((s) => s.has(a)));
  return i < 0 ? null : { addr: rests[0][i], rest: rests[0].slice(i) };
}
export function ownMenus(g, rows) {
  const out = new Map();
  for (const r of rows) {
    if (!r.core || r.family !== 'F1b') continue;
    for (const m of r.f.menus) {
      const c = g.data.cmds[g.r8(m.addr)];
      if (!c || c.name === 'gotostd' || c.name === 'gotostd_if' || c.name === 'special') continue;
      const key = m.addr + c.len;
      if (out.has(key)) continue;
      const br = menuBranches(g, m.addr, ANSWERS[m.kind]);
      if (br.some((b) => b.warps.size || b.battle) || br.some((b) => !sameSet(b.writes, br[0].writes))) continue;
      const ways = [];
      for (const b of br) if (!ways.some((w) => w.length === b.path.length && w.every((a, i) => a === b.path[i]))) ways.push(b.path);
      // the join must be reached on every way, whatever the later forks do (mustReach; past the cap, only the part of the way
      // before its first undecided fork, where the path is not yet the union of both sides). No such join: own to the end.
      const musts = ways.map((p) => { const b = br.find((x) => x.path === p); return mustReach(g, key, b.answer) ?? p.slice(0, b.lin ?? p.length); });
      // a way that only loops back (asks the menu again) leaves by one of the others: it is left out
      const live = musts.filter((m) => m !== LOOP);
      const jl = live.length > 1 ? joinOf(live) : live.length === 1 && live[0].length ? { addr: live[0][0] } : null;
      const j = jl && { addr: jl.addr, rest: live[0].slice(live[0].indexOf(jl.addr)) };
      let wait = 0;
      if (j) for (const a of j.rest) { const k = waitKey(g, a); if (k) { wait = k; break; } }
      out.set(key, { key, join: j ? j.addr : 0, wait, root: title(g, r), menu: m.addr, kind: m.kind });
    }
  }
  return [...out.values()].sort((a, b) => a.key - b.key);
}

export function menusLua(g, list) {
  const lines = [
    '-- Own menus: the yes/no and multiple-choice menus of a shared scene that each player',
    '-- answers alone, because every answer writes the same shared state (only items, money, party, a nickname differ). From the',
    "-- menu on, this player's boxes and menus are their own until `wait`, the first wait after the join (where the ways meet again):",
    '-- there the first player waits for the other ("Waiting for <partner>..."). wait = 0: their own until the scene ends.',
    '-- { [the address the game holds while the menu waits (stack top or script pointer)] = { join = address, wait = address } }',
    `-- GENERATED by tools/story-scan.mjs ${g.id} --menus from the ROM's own scripts; do not edit by hand.`,
    'return {',
    ...list.map((e) => `  [${hex8(e.key)}] = { join = ${hex8(e.join)}, wait = ${hex8(e.wait)} }, -- ${e.root}: the ${e.kind === 'multi' ? 'multiple choice' : 'yes/no'} at ${hex8(e.menu)}`),
    '}',
  ];
  return `${lines.join('\n')}\n`;
}

// ---------------------------------------------------------------- the scan
export function scan(g) {
  // 1. every distinct root script of the game, analysed once
  const seenRoot = new Map(); // addr -> first root with that script
  const all = [];
  for (const map of g.maps) {
    for (const r of mapRoots(g, map)) {
      const dedup = r.src === 'arrival' ? `a${r.addr}` : r.addr;
      if (seenRoot.has(dedup)) continue;
      const row = { ...r, map: map.name, mapKey: map.key };
      seenRoot.set(dedup, row);
      row.f = analyse(g, r.addr);
      all.push(row);
    }
  }
  // 2. who writes and who reads each flag, over the whole game (a flavour flag is read only by the scripts that write it)
  const writers = new Map(), readers = new Map();
  for (const r of all) {
    for (const id of r.f.wFlags) (writers.get(id) ?? writers.set(id, new Set()).get(id)).add(r.addr);
    for (const id of r.f.rFlags) (readers.get(id) ?? readers.set(id, new Set()).get(id)).add(r.addr);
  }
  const flavour = (id) => {
    const rd = readers.get(id);
    if (!rd) return true;
    const wr = writers.get(id) ?? new Set();
    return [...rd].every((a) => wr.has(a));
  };
  // 3. the story roots
  const rows = [];
  const unknownOps = new Map();
  for (const r of all) {
    const f = r.f;
    for (const u of f.unknown) unknownOps.set(u, (unknownOps.get(u) ?? 0) + 1);
    const sharedFlags = [...f.wFlags].filter((id) => policyOfFlag(g, id));
    const sharedVars = [...f.wVars].filter((id) => policyOfVar(g, id));
    const condShared = (r.src === 'frame' || r.src === 'trigger') && policyOfVar(g, r.var);
    // a scene on a per-player state (a contest's) writes nothing shared, yet it stays in the inventory: the sweep checks
    // that it plays in its player's game alone and leaves the partner free (harness/lib/story-case.mjs ownScene)
    const condOwn = (r.src === 'frame' || r.src === 'trigger') && g.policy.ownVars.has(r.var);
    if (!(sharedFlags.length || sharedVars.length || condShared || condOwn)) continue;
    r.core = r.src !== 'arrival';
    r.sharedWrites = [...sharedFlags.map((id) => `f:${id}`), ...sharedVars.map((id) => `v:${id}`)];
    r.x = features(g, f);
    r.ot = g.onetimeBy.get(r.addr) ?? null;
    r.plain = r.x.trainers > 0 && r.ot?.kind === 1 && r.sharedWrites.length <= 1 && !r.x.givemon && !r.x.warps && r.src === 'npc';
    [r.family, r.risk, r.today] = r.plain ? ['F4a', 'OK', 'shared; pair battle'] : classify(g, r);
    r.label = g.data.scripts[r.key] ?? null;
    r.rule = r.ot ? `k${r.ot.kind}` : r.src === 'frame' ? 'list (ON_FRAME)' : r.src === 'arrival' ? 'arrival' : 'list';
    rows.push(r);
  }
  // 3b. own menus: a row whose every menu is own is answered by each player alone and runs in sync again at the joins
  const own = ownMenus(g, rows), ownKeys = new Set(own.map((e) => e.menu));
  const ownRoots = new Set(own.map((e) => e.root));
  for (const r of rows) {
    if (!ownRoots.has(title(g, r))) continue;
    const all = r.f.menus.every((m) => ownKeys.has(m.addr));
    r.today = all ? 'shared; own menus, each answers alone, joins at the next shared wait' : 'shared; some own menus, the others wait for both';
    if (all && r.family === 'F1b' && r.risk !== 'OK') r.risk = 'OK';
  }
  // 4. reasons
  const doneFlagGroups = new Map(); // map + done flag -> rows that give a Pokémon: an exclusive pick
  for (const r of rows) if (r.ot && r.ot.flag && r.x.givemon) {
    const k = `${r.mapKey}/${r.ot.flag}`;
    (doneFlagGroups.get(k) ?? doneFlagGroups.set(k, []).get(k)).push(r);
  }
  for (const r of rows) {
    const why = [];
    const x = r.x;
    const detail = (m) => why.push(m);
    if (anyIn(PICK, x.names)) detail('PICK_EXCLUSIVE');
    else if (r.ot && r.ot.flag && (doneFlagGroups.get(`${r.mapKey}/${r.ot.flag}`)?.length ?? 0) >= 2 && x.givemon) detail('PICK_EXCLUSIVE');
    if (anyIn(STEP_SCREENS, x.names)) detail('STEP_BARRIER');
    if (r.family === 'F1b' && r.risk === 'DIVERGE') detail('SCREEN_IN_SHARED');
    else if (r.family === 'F1b') detail('MENU_IN_SHARED');
    if (r.family === 'F4b') detail('BATTLE_EACH_IN_SHARED');
    const flavourOnly = r.sharedWrites.length > 0 && r.sharedWrites.every((w) => w[0] === 'f' && flavour(Number(w.slice(2))));
    // a kind 0 row is a per-player service: it runs in each player's own game, so it is informational
    if (r.ot && r.ot.kind === 0) detail('SERVICE_PER_PLAYER');
    else if ((r.family === 'F6' || (r.family === 'F1b' && r.risk === 'FORCED')) && flavourOnly) detail('SERVICE_SHARED');
    else if (r.family === 'F6') detail('SERVICE_SHARED');
    if (r.core && r.src !== 'frame' && !r.ot && r.rule === 'list') detail('NOT_IN_TABLE');
    if (r.ot && r.ot.kind === 2 && r.ot.flag && !policyOfFlag(g, r.ot.flag)) detail('FLAG_KIND_MISMATCH');
    // a warp reached on some answers of a menu only
    if (r.f.menus.length && r.f.warps.size) {
      for (const m of r.f.menus) {
        const br = menuBranches(g, m.addr, m.kind === 'yesno' ? [0, 1] : [0, 1, 2, 3, 127]);
        const withWarp = br.filter((b) => b.warps.size).length;
        if (withWarp && withWarp < br.length) { detail('WARP_ONE_SIDE'); break; }
      }
    }
    r.reasons = [...new Set(why)];
  }
  // 5. numbers for the names file and the notes
  const touchedFlags = new Set(), touchedVars = new Set();
  for (const r of rows) {
    for (const id of [...r.f.wFlags, ...r.f.rFlags]) touchedFlags.add(id);
    for (const id of [...r.f.wVars, ...r.f.rVars]) if (id >= VARS_START && id < 0x8000) touchedVars.add(id);
    if (r.var) touchedVars.add(r.var);
    if (r.ot?.flag) touchedFlags.add(r.ot.flag);
  }
  return { rows, all, touchedFlags, touchedVars, unknownOps, flavour };
}

// ---------------------------------------------------------------- output
const hex = (n, w) => `0x${n.toString(16).padStart(w, '0')}`;
const hex8 = (n) => `0x${n.toString(16).toUpperCase().padStart(8, '0')}`;
const idName = (g, kind, id) => (kind === 'f' ? g.data.flags[id] && `FLAG_${g.data.flags[id]}` : g.data.vars[id] && `VAR_${g.data.vars[id]}`) ?? hex(id, kind === 'f' ? 3 : 4);
const startsBy = (g, r) => {
  if (r.src === 'frame') return `arrival (${idName(g, 'v', r.var)}==${r.val})`;
  if (r.src === 'trigger') return `tile (${idName(g, 'v', r.var)}==${r.val})`;
  if (r.src === 'sign') return 'sign/object';
  if (r.src === 'arrival') return 'arrival script';
  return 'talk';
};
const title = (g, r) => r.label ?? `${hex(r.addr, 8)}@${r.mapKey}`;

const CHAPTERS = [
  ['C0 Intro, Littleroot, Route 101 (starter)', /^(InsideOfTruck|LittlerootTown|Route101)(_|$)/],
  ['C1 Oldale to Rustboro (badge 1)', /^(OldaleTown|Route10[234]|PetalburgCity|PetalburgWoods|RustboroCity|Route115|Route116|RusturfTunnel)/],
  ['C2 Dewford, Slateport, Mauville (badges 2-3)', /^(DewfordTown|Route10[5-9]|GraniteCave|SlateportCity|Route110|MauvilleCity|Route117|VerdanturfTown)/],
  ['C3 Fallarbor, Mt. Chimney, Lavaridge, Petalburg (badges 4-5)', /^(Route11[1-4]|FallarborTown|MeteorFalls|MtChimney|JaggedPass|LavaridgeTown|FieryPath|MagmaHideout_?)/],
  ['C4 Fortree, Mt. Pyre, Lilycove, hideouts (badge 6)', /^(Route11[89]|Route12[0-3]|FortreeCity|MtPyre|LilycoveCity|AquaHideout|SafariZone|Route121)/],
  ['C5 Mossdeep, Seafloor, Sootopolis, Sky Pillar (badges 7-8)', /^(Route12[4-9]|MossdeepCity|SeafloorCavern|SootopolisCity|CaveOfOrigin|SkyPillar|PacifidlogTown|Route13)/],
  ['C6 Ever Grande, Victory Road, the League (Hall of Fame)', /^(EverGrandeCity|VictoryRoad)/],
  ['C7 Side areas and post-game before the Frontier', /^(AbandonedShip|NewMauville|ShoalCave|MirageTower|DesertRuins|IslandCave|AncientTomb|SealedChamber|ContestHall|SSTidal|SouthernIsland|MarineCave|TerraCave|FarawayIsland|NavelRock|BirthIsland|TrainerHill)/],
  ['C8 Battle Frontier (list only)', /^BattleFrontier/],
];
const chapterOf = (name) => { for (let i = 0; i < CHAPTERS.length; i++) if (CHAPTERS[i][1].test(name)) return i; return 7; };

function markdown(g, rows) {
  const by = CHAPTERS.map(() => []);
  for (const r of rows) by[chapterOf(r.map)].push(r);
  let md = '', n = 0;
  const counts = {};
  CHAPTERS.forEach(([name], c) => {
    const list = by[c].sort((a, b) => a.map.localeCompare(b.map) || title(g, a).localeCompare(title(g, b)));
    if (c === CHAPTERS.length - 1) { md += `\n#### ${name}\n\n${list.map((r) => `\`${title(g, r)}\``).join(', ')}.\n`; return; }
    md += `\n#### ${name}\n\n| # | Map | Script | Starts by | Asks the player | Runs today | Rule | Family | Risk |\n|---|---|---|---|---|---|---|---|---|\n`;
    for (const r of list) {
      n++;
      counts[`${r.family} ${r.risk}`] = (counts[`${r.family} ${r.risk}`] ?? 0) + 1;
      md += `| ${n} | ${r.map} | \`${title(g, r)}\` | ${startsBy(g, r)} | ${asks(r)} | ${r.today} | ${r.rule} | ${r.family} | ${r.risk} |\n`;
    }
  });
  return { md, counts };
}

export function tsv(g, rows) {
  const head = ['key', 'map', 'script', 'addr', 'src', 'starts', 'asks', 'rule', 'family', 'risk', 'reasons', 'writes'];
  const lines = [head.join('\t')];
  for (const r of rows) {
    const writes = r.sharedWrites.map((w) => idName(g, w[0], Number(w.slice(2)))).join(' ');
    lines.push([r.key, r.map, title(g, r), hex(r.addr, 8), r.src, startsBy(g, r), asks(r), r.rule, r.family, r.risk, r.reasons.join(','), writes].join('\t'));
  }
  return `${lines.join('\n')}\n`;
}

export function flaggedLine(g, r) {
  return `${r.family} ${r.risk} ${r.reasons.join(',')} ${r.map} ${title(g, r)} ${startsBy(g, r)} ${r.rule}`;
}

function main() {
  const argv = process.argv.slice(2);
  const o = { md: false, all: false, arrival: false, file: true, out: null, rom: null };
  const rest = [];
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--md') o.md = true;
    else if (a === '--all') o.all = true;
    else if (a === '--arrival') o.arrival = true;
    else if (a === '--no-file') o.file = false;
    else if (a === '--out') o.out = argv[++i];
    else if (a === '--rom') o.rom = argv[++i];
    else if (a === '--menus') o.menus = true;
    else rest.push(a);
  }
  const id = rest[0];
  if (!id) { console.error('usage: node tools/story-scan.mjs <bpee|bpes|bpre|bpge> [--md] [--all] [--arrival] [--out <file>] [--rom <file>] [--no-file]'); process.exit(2); }
  const g = loadGame(id, { romPath: o.rom ?? undefined });
  const res = scan(g);
  if (o.menus) {
    const list = ownMenus(g, res.rows);
    const file = join(root, 'lua', 'data', ...(g.rec.dir ? [g.rec.dir] : []), 'menus.lua');
    writeFileSync(file, menusLua(g, list));
    console.error(`story-scan ${id}: ${list.length} own menus in ${file}`);
    return;
  }
  const rows = res.rows.filter((r) => o.arrival || r.core);
  if (o.file) {
    const dir = process.env.COOP_LOCAL ?? (id === 'bpee' ? '.local' : `.local-${id}`);
    const file = o.out ?? join(root, dir, `story-scan-${id}.tsv`);
    mkdirSync(dirname(file), { recursive: true });
    writeFileSync(file, tsv(g, res.rows));
    console.error(`story-scan ${id}: ${res.rows.length} story roots (${rows.length} shown), table in ${file}`);
  }
  if (o.md) { const { md, counts } = markdown(g, rows.filter((r) => r.core)); console.log(md); console.error(JSON.stringify(counts)); return; }
  const shown = rows.filter((r) => o.all || r.reasons.length);
  for (const r of shown) console.log(flaggedLine(g, r));
  const byFamily = {};
  for (const r of rows.filter((r2) => r2.reasons.length)) byFamily[r.family] = (byFamily[r.family] ?? 0) + 1;
  console.error(`flagged ${rows.filter((r) => r.reasons.length).length} of ${rows.filter((r) => r.core).length}: ${JSON.stringify(byFamily)}${res.unknownOps.size ? `; unknown opcodes ${[...res.unknownOps].map(([k, v]) => `${typeof k === 'number' ? hex(k, 2) : k}x${v}`).join(' ')}` : ''}`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) main();
