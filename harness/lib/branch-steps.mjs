// SPDX-License-Identifier: GPL-3.0-or-later

// The steps of a walked leg as branch points (harness/walk-steps.mjs), keys and reads only.
// WALK_BRANCH="steps:<leg>:<previous leg>": the reference pass. The leg is played step by step (a leg with no list is one
// step), with the states before each step saved in s<i>/ under the names of the previous leg, so --from starts there.
// WALK_BRANCH="step:<leg>:<i>:<way>": one step from those states, played out of step. Ways: late.A, late.B (that player
// stands until the other is through or stands still, then comes), menu.A, menu.B (the same, inside the start menu),
// tick.A.n, tick.B.n (starts n walk ticks of 16 frames after), lost.A, lost.B (loses the first trainer battle), down.A,
// down.B, downreal.A, downreal.B (starts the step from a Pokemon Center, the other where the step has them: lib/branch-down.mjs).
// says.A, says.B, says.AB (that player answers the step's first yes/no the other way),
// Every way but a lost one ends with the guest's link cut and joined again.
import { mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { KEY } from './emu.mjs';
import { A, cb2, pos, partyMon, PLAYER_PARTY_COUNT } from './game.mjs';
import { sym, FAMILY, REC } from './addr.mjs';
import { stepLeg } from './walk-field.mjs';
import { leagueLegs, homeLeg } from './walk-league.mjs';
import { markLeg } from './keys-only.mjs';
import { finger } from './branch-legs.mjs';
import { OWN_BENCH, replaceFallen } from './walk-menus.mjs';
import { downWay } from './branch-down.mjs';

const press = (ctx, key) => (ctx.tick % 2 ? key : 0);

const bothFingers = async (d, money) => {
  const out = { A: await finger(d.A, money), B: await finger(d.B, money) };
  for (const [k, e] of [d.A, d.B].entries()) out['AB'[k]].pos = await pos(e);
  return out;
};

export const stepsOf = (leg) => {
  if (!leg.list) return [leg];
  const { want, done, list, ...opts } = leg;
  // (played alone, a step that waits for the partner to come to its place in the list is over at once: both start it together)
  return list.map((step) => stepLeg(leg.id, leg.title, [step.abreast ? { ...step, until: () => true } : step], opts));
};

// the lost battle: another Pokemon still standing sent in every turn; with none left, the move that hurts least. Whether one
// is left is read each turn: counted once before the battle, the walk asked for a fainted one for ever.
const HEALS = [73, 79, 105, 156, 235]; // Leech Seed, Sleep Powder, Recover, Rest, Synthesis: they only make the loss longer
export function gentlest(moves) {
  const rank = (m) => (!m.id || !m.pp ? 1e4 : m.power + (HEALS.includes(m.id) ? 300 : 0));
  return moves.reduce((best, m, i) => (rank(m) < rank(moves[best]) ? i : best), 0);
}
function loser() {
  const choose = sym('HandleInputChooseAction#1') | 1, move = sym('HandleInputChooseMove') | 1;
  const menu = sym('CB2_UpdatePartyMenu') | 1, PARTY = sym('gPlayerParty');
  const DATA = sym('gBattleMoves'), ASKED = sym('gBattleBufferA'); // what the engine asks: the guest fills no gBattleMons
  let keys = [], going = null, refused = 0, sought = 0, tried = 0;
  // In a pair battle both games hold the host's team in the first three places and the guest's in the last three; Radical Red's
  // screen has the player's own at 0, 2 and 3 instead, and asking for the partner's would be refused for ever
  const other = async (e, b) => {
    const out = await e.r16(sym('gBattlerPartyIndexes') + 2 * b), pair = (await e.r8(sym('gBattleTypeFlags'))) & 0x40;
    const from = pair && out > 2 ? 3 : 0, to = pair ? from + 3 : await e.r8(PLAYER_PARTY_COUNT);
    const places = pair && REC.id === 'rr41' ? OWN_BENCH : Array.from({ length: to - from }, (_, n) => from + n);
    for (const i of places) {
      const mon = await partyMon(e, i);
      if (i !== out && mon.species && mon.hp > 0) return e.r32(PARTY + 100 * i);
    }
    return null;
  };
  return async (ctx, k, e) => {
    if (keys.length) { const key = keys.shift(); return key ? KEY[key] : 0; }
    if (going !== null && (await cb2(e)) === menu) {
      // the screen puts the places in its own order: the one wanted is found by its personality
      const at = await e.r8(sym('gPartyMenu') + 9);
      if (at > 5 || (await e.r32(PARTY + 100 * at)) !== going) {
        // a screen whose cursor never reaches it (Radical Red's pair battle lists all six): left, and it attacks this turn
        if (ctx.tick % 2) sought++;
        // a screen that B does not leave either (its own fell as it was asked for): the walk picks the next one
        if (sought > 40) { going = null; sought = 0; return null; }
        let col = 0; // Radical Red's screen has two columns: the odd places are on the right
        if (REC.id === 'rr41' && at < 6) for (let i = 0; i < 6; i++) if ((await e.r32(PARTY + 100 * i)) === going) col = (i ^ at) & 1;
        return press(ctx, sought > 14 ? KEY.B : col ? (at & 1 ? KEY.LEFT : KEY.RIGHT) : KEY.DOWN);
      }
      sought = 0;
      if (++tried > 3) { going = null; tried = 0; return null; } // asked for three times and still here: the game refuses that one
      keys = [null, null, 'A', null, null, null, null, 'B', null, 'B', null, 'B', null, null];
      return KEY.A;
    }
    // Radical Red's pair battle asks for another one: its own bench is places 2 and 3, and a "no energy left" still up takes a B first
    const next = REC.id === 'rr41' && going === null && (await cb2(e)) === menu ? await replaceFallen(e) : null;
    if (next) {
      if (ctx.tick % 2) sought++;
      if (sought % 4 === 3) return press(ctx, KEY.B);
      if (next === 'A') keys = [null, null, 'A', null, null, null, null];
      return next === 'A' ? KEY.A : press(ctx, KEY[next]);
    }
    for (let b = 0; b < 4; b++) {
      const fn = (await e.r32(sym('gBattlerControllerFuncs') + 4 * b)) | 1;
      if (fn === choose) {
        sought = 0;
        if (going !== null) { going = null; refused++; } // back from the screen with nobody sent in: it attacks this turn
        const at = await e.r8(sym('gActionSelectionCursor') + b), want = refused ? null : await other(e, b);
        if (at & 1) return press(ctx, KEY.LEFT);
        if (want === null) return press(ctx, at & 2 ? KEY.UP : KEY.A);
        if (!(at & 2)) return press(ctx, KEY.DOWN);
        going = want; tried = 0;
        keys = [null, null, null, null];
        return KEY.A;
      }
      if (fn === move) {
        refused = 0;
        const asked = await e.rr(ASKED + 0x200 * b + 4, 12), list = [];
        for (let i = 0; i < 4; i++) {
          const id = asked.readUInt16LE(2 * i);
          list.push({ id, pp: asked[8 + i], power: id ? await e.r8(DATA + 12 * id + 1) : 0 });
        }
        const want = gentlest(list), cur = await e.r8(sym('gMoveSelectionCursor') + b);
        return press(ctx, cur === want ? KEY.A : (cur ^ want) & 1 ? (cur & 1 ? KEY.LEFT : KEY.RIGHT) : cur & 2 ? KEY.UP : KEY.DOWN);
      }
    }
    return null;
  };
}

function played(leg, way, br) {
  const [name, who, n] = way.split('.'), k0 = who === 'B' ? 1 : 0;
  const loses = loser();
  let tick0 = null;
  const mate = { at: '', since: 0 };
  const out = {
    ...leg,
    keys: async (ctx, k, e, s) => {
      tick0 ??= ctx.tick;
      const own = (await leg.keys?.(ctx, k, e, s)) ?? null;
      if (name === 'lost') return own;
      if (name === 'tick') return k === k0 && ctx.tick - tick0 < Number(n) && s.free ? 0 : own;
      if (k !== k0) {
        const at = `${s.map},${s.x},${s.y}`;
        if (at !== mate.at || !s.ow) { mate.at = at; mate.since = ctx.tick; }
        return own;
      }
      if (!br.released) {
        const through = leg.done(ctx, 1 - k, ctx.me[1 - k].pos ?? s);
        if ((ctx.tick - tick0 > 8 && through) || ctx.tick - Math.max(mate.since, tick0) > 45 || ctx.tick - tick0 > 150) {
          br.released = ctx.tick;
          console.log(`  way ${way}: ${who} comes after ${ctx.tick - tick0} ticks, the other ${through ? 'through' : 'not through'}`);
        }
      }
      if (name === 'late') return !br.released && s.free ? 0 : own;
      if (name === 'menu') {
        if (!br.released) {
          if (!br.menu && s.free) { br.menu = true; return KEY.START; }
          return br.menu ? 0 : own;
        }
        if (br.menu && !br.closed) {
          // (a game reads as free with its start menu open: B for a while whatever it reads)
          if (s.free && ctx.tick - br.released > 16) br.closed = true;
          else return press(ctx, KEY.B);
        }
      }
      return own;
    },
  };
  if (name === 'says') {
    // the step's first yes/no box answered the other way than the walk would (says.A, says.B, says.AB)
    const yes = !leg.list?.[0]?.no, box = [{}, {}];
    out.answer = (ctx, k) => {
      const b = box[k];
      if ((who === 'AB' || k === k0) && !b.over) {
        // Over once the box is closed (a gap of a few ticks: a script that ends at once is talked to again, and gets the walk's
        // own answer), or after a while with it still open: a shared question answered two ways applies neither and asks again,
        // and it takes the two to agree from then on
        if (b.last !== undefined && (ctx.tick - b.last > 4 || ctx.tick - b.first > 30)) b.over = true;
        else {
          if (b.last === undefined) console.log(`  way ${way}: ${'AB'[k]} answers ${yes ? 'No' : 'Yes'} to the first question`);
          b.first ??= ctx.tick;
          b.last = ctx.tick;
          return !yes;
        }
      }
      return leg.answer?.(ctx, k);
    };
  }
  // a menu open reads as a battle to the walk, whose item macro would press keys inside it
  if (name === 'menu') out.items = false;
  if (name !== 'lost') return out;
  out.items = false;
  out.battle = async (ctx, k, e) => {
    if (k !== k0 || br.lost) return null;
    br.fighting = true;
    return loses(ctx, k, e);
  };
  out.done = (ctx, k, s) => {
    if (k === k0 && s.ow && s.free) {
      if (br.fighting) {
        br.fighting = false; br.lost = true; console.log(`  way ${way}: the battle is over for ${who} at ${s.map}`);
        // Emerald's walk trains three levels up after a lost battle: this one was lost on purpose
        if (FAMILY === 'emerald') ctx.me[k].target = 0;
      }
    }
    return leg.done(ctx, k, s);
  };
  return out;
}

export function stepsBranch(spec) {
  const [mode, id, ...rest] = spec.split(':');
  const br = {}, down = {};
  let after = null;
  return {
    legs(all, legs, ctx, playLeg, synced) {
      const leg = legs.find((l) => l.id === id) ?? [...leagueLegs(), homeLeg()].find((l) => l.id === id);
      if (!leg) throw new Error(`no leg ${id}`);
      const money = 'return tostring(coop.client.save:money())', { d } = ctx;
      const reference = async () => {
        const [prev] = rest, out = join(process.env.WALK_STEPS_DIR, id);
        let total = 0;
        for (const [i, sub] of stepsOf(leg).entries()) {
          if (i < Number(process.env.WALK_STEPS_FROM ?? 0)) continue; // (played already: this run began with that step's states)
          const at = join(out, `s${i}`);
          ctx.base = i; // the players' step counts begin again at each step played alone
          mkdirSync(at, { recursive: true });
          await d.A.save(join(at, `after-${prev}-A.ss0`)); await d.B.save(join(at, `after-${prev}-B.ss0`));
          markLeg(at, prev, process.env.WALK_STEPS_BEFORE, 'steps');
          const before = await bothFingers(d, money), battles = ctx.me.map((m) => m.battles), t0 = Date.now();
          const frames = await playLeg(ctx, sub);
          total += frames;
          const got = await bothFingers(d, money);
          const meta = { i, frames, seconds: Math.round((Date.now() - t0) / 100) / 10,
            story: ['A', 'B'].some((w) => got[w].story.join() !== before[w].story.join()),
            moved: ['A', 'B'].some((w) => got[w].pos.group !== before[w].pos.group || got[w].pos.map !== before[w].pos.map),
            fought: ctx.me.some((m, k) => m.battles > battles[k]), trainer: ctx.me.some((m) => m.foe !== null && m.foe !== undefined) };
          writeFileSync(join(out, `s${i}.json`), JSON.stringify({ ...meta, ...got }));
          console.log(`STEP ${id}/s${i} ${JSON.stringify(meta)}`);
        }
        return total;
      };
      const one = async () => {
        const [i, way] = rest, sub = stepsOf(leg)[Number(i)];
        const cap = Number(process.env.WALK_STEP_FRAMES ?? sub.frames);
        ctx.base = Number(i);
        let frames = way.startsWith('down')
          ? await downWay({ ctx, sub, leg, way, playLeg, record: down, dir: process.env.WALK_DOWN_OUT, money })
          : await playLeg(ctx, played({ ...sub, frames: Math.min(cap, sub.frames) + (way.startsWith('lost') ? 36000 : 0) + 3600 * Number(process.env.WALK_MORE_MINUTES ?? 0) }, way, br));
        after = await bothFingers(d, money);
        if (!way.startsWith('lost')) {
          d.net.cut(d.B);
          await d.step(300);
          const back = await d.until(() => synced(d), { max: 3600 });
          if (back < 0) throw new Error('the two games do not find each other again after the cut');
          frames += 300 + back;
        }
        return frames;
      };
      return [{ id, run: mode === 'steps' ? reference : one }];
    },
    async record(ctx, dir, money, ok) {
      if (mode === 'step') writeFileSync(join(dir, 'finger.json'), JSON.stringify({ way: spec, ok, lost: !!br.lost, ...after }));
      // a way set up by memory is no walk by keys: its states carry no mark
      if (spec.includes(':down')) for (const f of readdirSync(dir).filter((x) => x === `after-${id}.keys`)) rmSync(join(dir, f));
    },
  };
}
