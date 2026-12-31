// SPDX-License-Identifier: GPL-3.0-or-later

// One way of a branch point as legs for harness/walkthrough.mjs (WALK_BRANCH="<point>/<way number>"): keys and reads only.
import { writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { POINTS } from './branch-points.mjs';
import { KEY } from './emu.mjs';
import { talkSpots } from './nav.mjs';
import { A, bagAll, partyMon, PLAYER_PARTY_COUNT, pos } from './game.mjs';
import { sym } from './addr.mjs';
import { sharedStory } from './continue-bench.mjs';

const has = (list, k) => !!list?.includes('AB'[k]);
const press = (ctx, key) => (ctx.tick % 2 ? key : 0);

export async function finger(e, money) {
  const party = [];
  for (let i = 0, n = await e.r8(PLAYER_PARTY_COUNT); i < n; i++) party.push((await partyMon(e, i)).species);
  return {
    story: (await sharedStory(e)).split(',').filter(Boolean),
    bag: (await bagAll(e)).map((x) => x.join(':')),
    money: Number(await e.lua(money)), party,
  };
}

// the status move in the second place (Growl, Tail Whip), so the foe wins
async function loseKey(ctx, e) {
  const choose = sym('HandleInputChooseMove') | 1;
  for (let b = 0; b < 4; b++) {
    if (((await e.r32(sym('gBattlerControllerFuncs') + 4 * b)) | 1) !== choose) continue;
    return press(ctx, (await e.r8(sym('gMoveSelectionCursor') + b)) === 1 ? KEY.A : KEY.RIGHT);
  }
  return press(ctx, KEY.A);
}

export function branch(spec) {
  const [id, n = '0'] = spec.split('/');
  const point = POINTS.find((p) => p.id === id);
  if (!point?.ways[n]) throw new Error(`no branch ${spec}`);
  const way = point.ways[n];
  const br = [{}, {}];
  let tick0 = null;

  // the hooks every way shares: the answers, the lost battle, the menu held open
  const hooks = (ctx, leg) => ({
    ...leg,
    answer: (c, k) => {
      if (!way.answer) return null;
      const b = br[k];
      if (!(c.tick - b.boxAt <= 3)) b.boxes = (b.boxes ?? 0) + 1;
      b.boxAt = c.tick;
      return way.answer === 'noyes' ? b.boxes > 1 : way.answer === 'yes';
    },
    battle: async (c, k, e) => {
      br[k].fighting = true;
      return has(way.lose, k) && !br[k].lost ? loseKey(c, e) : null;
    },
    done: (c, k, s) => {
      if (br[k].fighting && s.ow) { br[k].fighting = false; br[k].lost = true; }
      return leg.done(c, k, s);
    },
  });

  // a leg of the walk, played this way
  function walked(leg) {
    const base = hooks(null, leg);
    const got = (ctx, k, s) => (leg.id === 'starters' ? s.count > 0 : leg.done(ctx, k, s));
    return {
      ...base,
      // read on every tick: a player held by the mod until the other has done theirs is never asked what it wants
      keys: async (ctx, k, e, s) => {
        if (way.first || way.mate) br[k].got ||= got(ctx, k, s);
        // the mod has Player 1 choose first: the second player, asked first, is held with a waiting message, and the first goes
        if (leg.id === 'starters' && way.first === 'B' && k === 1 && !s.free) {
          br[1].locked ??= ctx.tick;
          br[1].got ||= ctx.tick - br[1].locked > 60;
        }
        return (await base.keys?.(ctx, k, e, s)) ?? null;
      },
      want: (ctx, k, s) => {
        const want = leg.want(ctx, k, s);
        if (way.first && way.first !== 'both' && 'AB'[k] !== way.first && !br[1 - k].got) return null;
        if (way.first === 'both' && want?.spots) {
          const [t] = want.spots;
          const there = s.map === t.map && s.x === t.x && s.y === t.y;
          br[k].there ||= there;
          if (!(br[0].there && br[1].there)) return { walk: (p) => p.map === t.map && p.x === t.x && p.y === t.y, id: 'ready' };
        }
        if (way.mate === 'away' && k === 1 && !br[0].got) return s.map === ctx.at.pallet ? null : { walk: (p) => p.map === ctx.at.pallet, id: 'outside' };
        return want;
      },
    };
  }

  // a person, a sign or a tile: the leg is over when whoever goes has had it and is free again
  function side(ctx) {
    const talkers = way.who === 'both' || way.who === 'AB' ? [0, 1] : [way.who === 'B' ? 1 : 0];
    const m = ctx.at.by(point.map);
    const obj = point.lid ? m.objects.find((o) => o.lid === point.lid) : null;
    if (point.lid && !obj) throw new Error(`no object ${point.lid} on ${point.map}`);
    const spotsOf = () => {
      if (point.step) return [{ map: m.key, x: point.step[0], y: point.step[1] }];
      const [x, y] = obj ? [obj.x, obj.y] : point.at;
      return talkSpots(ctx.world, m, x, y).map((t) => ({ map: m.key, ...t }));
    };
    const at = (s, t) => s.map === t.map && s.x === t.x && s.y === t.y;
    // an item ball is gone for both once one of them has it
    const gone = (s) => obj && obj.gfx === 92 && s.has(obj.flag);
    const goes = (k, s) => talkers.includes(k) && !br[k].got && !gone(s);
    const target = () => (point.step ? { x: point.step[0], y: point.step[1] } : obj ?? { x: point.at[0], y: point.at[1] });
    // the partner comes along (Together holds a story trigger until both are near); for `away` it waits outside the door
    const outside = () => m.warps.map((w) => w.dest).find((d) => /^\d+\.\d+$/.test(d) && d !== '127.127');
    const follow = (k, s) => {
      if (way.mate === 'away' && outside()) return { walk: (p) => p.map === outside(), id: 'outside' };
      const t = target();
      // already on the map: it stands, unless it is on a tile the talker needs, or the point is a tile Together holds
      // until both are near it
      if (!point.step && s.map === m.key && !spotsOf().some((p) => p.x === s.x && p.y === s.y)) return null;
      const near = (p) => p.map === m.key && Math.abs(p.x - t.x) + Math.abs(p.y - t.y) >= 2 && Math.abs(p.x - t.x) + Math.abs(p.y - t.y) <= 5;
      return { walk: near, id: 'near it' };
    };
    const all = () => talkers.every((t) => br[t].got);
    const leg = {
      id: 'branch', title: `${point.id}: ${way.name}`, frames: 60 * 60 * 20, team: false,
      want: (c, k, s) => {
        if (!goes(k, s)) {
          if (!talkers.includes(k)) return way.mate === 'menu' && br[k].menu ? null : follow(k, s);
          // its own turn over, the other's still to come: out of the way
          const t = target();
          return all() ? null : { walk: (p) => p.map === m.key && Math.abs(p.x - t.x) + Math.abs(p.y - t.y) >= 3, id: 'aside' };
        }
        if (way.who === 'AB' && k === 1 && !br[0].got) return null;
        if (way.mate && !br[1 - k].settled && !(way.mate === 'away' && !outside())) return null;
        const spots = spotsOf();
        if (way.who === 'both') {
          const t = spots[Math.min(k, spots.length - 1)];
          br[k].there ||= at(s, t);
          if (!(br[0].there && br[1].there)) return { walk: (p) => at(p, t), id: 'ready' };
          return point.step ? { walk: (p) => at(p, t), id: 'on it' } : { spots: [t], id: 'both' };
        }
        return point.step ? { walk: (p) => at(p, spots[0]), id: 'on it' } : { spots, id: 'it' };
      },
      done: (c, k, s) => {
        const b = br[k];
        if (!talkers.includes(k)) return all() && !b.menu;
        if (spotsOf().some((t) => at(s, t))) b.near = c.tick;
        if (!s.free && s.ow && c.tick - b.near < 40) b.held = true;
        if (b.held && s.free) b.got = true;
        if (gone(s)) b.got = true;
        return all();
      },
    };
    const wrapped = hooks(ctx, leg);
    wrapped.keys = async (c, k, e, s) => {
      const b = br[k];
      tick0 ??= c.tick;
      if (!talkers.includes(k)) {
        // the partner's place first: a map away, or the start menu open
        if (way.mate === 'away') { b.settled ||= s.map === outside() || c.tick - tick0 > 600; return null; }
        if (way.mate === 'menu' && s.ow) {
          if (!br[1 - k].got) {
            const t = target();
            if (!b.menu) { if (!s.free || s.map !== m.key || Math.abs(s.x - t.x) + Math.abs(s.y - t.y) > 5) return null; b.menu = true; b.since = c.tick; }
            b.settled = c.tick - b.since > 8;
            return b.since === c.tick || (c.tick - b.since === 1) ? KEY.START : 0;
          }
          if (b.menu) { if (s.free && c.tick - b.since > 20) b.menu = false; return press(c, KEY.B); }
        }
        return null;
      }
      // out of a list or a shop with B
      if (way.exit === 'B' && b.held && !s.free && s.ow) return press(c, KEY.B);
      return null;
    };
    return wrapped;
  }

  return {
    point, way,
    legs(all, legs, ctx, playLeg, synced) {
      const play = point.leg ? walked(legs.find((l) => l.id === point.leg)) : side(ctx);
      const run = async () => {
        let frames = await playLeg(ctx, play);
        if (way.rejoin) {
          const { d } = ctx;
          d.net.cut(d.B);
          await d.step(300);
          const back = await d.until(() => synced(d), { max: 3600 });
          if (back < 0) throw new Error('the two games do not find each other again after the cut');
          frames += 300 + back;
        }
        return frames;
      };
      return [{ id: play.id, run }];
    },
    async record(ctx, dir, money, ok) {
      const out = { point: id, way: way.name, ok, A: await finger(ctx.d.A, money), B: await finger(ctx.d.B, money) };
      for (const [k, e] of [ctx.d.A, ctx.d.B].entries()) out['AB'[k]].pos = await pos(e);
      writeFileSync(join(dir, 'finger.json'), JSON.stringify(out));
    },
  };
}
