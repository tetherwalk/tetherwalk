// SPDX-License-Identifier: GPL-3.0-or-later

import { writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { KEY } from './emu.mjs';
import { A, pos, posStr, MON, PLAYER_PARTY, PLAYER_PARTY_COUNT } from './game.mjs';
import { look } from './bot.mjs';
import { isGrass } from './nav.mjs';
import { stepLeg } from './walk-field.mjs';
import { hideoutOut, mansionOut } from './walk-league.mjs';

const NEAR = 4; // tiles: the two are together again
const PATIENCE = 350; // walk ticks (16 frames) in the field with no tile new to the walker: the way is taken to be shut
// what the walk cannot work out by itself: how one player alone leaves a house of switches, or a floor only a lift serves
const WAY_OUT = { mansion: mansionOut, 'giovanni-hideout': hideoutOut };
// switches the walk cannot work again from where the two met (the mansion's statues thrown, the road's boulders stood back by
// the way out through Route 23): the step is left, and the record says so
const SWITCHED = ['mansion', 'victory-road'];
const who = (k) => 'AB'[k];
const gap = (a, b) => (a.map === b.map ? Math.abs(a.x - b.x) + Math.abs(a.y - b.y) : Infinity);
const spot = (s) => `${s.map} (${s.x},${s.y})`;

// writes into one game, outside the walk's seal: setup only, never while a way is being walked
async function unsealed(e, work) {
  const reads = e.reads;
  e.reads = null;
  try { return await work(); } finally { e.reads = reads; }
}

const party = async (e) => {
  const n = await e.r8(PLAYER_PARTY_COUNT), out = [];
  for (let i = 0; i < n; i++) out.push(await e.r16(PLAYER_PARTY + MON.hp + MON.bytes * i));
  return out;
};

// The game's own whiteout, then the words of whoever healed: A while the player is held, nothing once free (or the nurse
// would be asked again)
async function wakes(d, e, from, money) {
  let free = 0;
  for (let f = 0; f < 60 * 90; f += 8) {
    const p = await pos(e), s = await look(e);
    const away = !!p && (p.group !== from.group || p.map !== from.map);
    free = away && s.free && (await party(e)).every((hp) => hp > 0) ? free + 8 : 0;
    await e.keys(!s.free && (f / 8) % 4 === 0 ? KEY.A : 0);
    await d.step(8);
    if (free >= 180) { await e.keys(0); return p; }
  }
  throw new Error(`${e.name} did not wake in a Center: at ${posStr(await pos(e))}, money ${await e.lua(money)}, HP ${await party(e)}`);
}

async function putDown(ctx, k, money) {
  const { d } = ctx, e = [d.A, d.B][k], from = await pos(e), money0 = Number(await e.lua(money));
  await d.A.keys(0); await d.B.keys(0);
  return unsealed(e, async () => {
    const n = (await party(e)).length;
    for (let i = 0; i < n; i++) await e.w16(PLAYER_PARTY + MON.hp + MON.bytes * i, 0);
    const to = await wakes(d, e, from, money);
    // the mod gives the money of a whiteout with no battle back; a lost battle does not
    await e.lua(`coop.client.save:set_money(${money0 >> 1}) return "ok"`);
    return { from: posStr(from), to: posStr(to), money: [money0, money0 >> 1] };
  });
}

// The lost battle for real: found by walking about where the player stands, the other standing
async function loseBattle(ctx, k, money, playLeg, sub) {
  const { d } = ctx, e = [d.A, d.B][k], from = await pos(e), money0 = Number(await e.lua(money));
  await unsealed(e, async () => {
    const n = (await party(e)).length;
    for (let i = 0; i < n; i++) await e.w16(PLAYER_PARTY + MON.hp + MON.bytes * i, i ? 0 : 1);
    for (const at of [90, 92, 94, 96, 98]) await e.w16(PLAYER_PARTY + at, 1); // attack, defence, speed, both specials
  });
  const m = ctx.world.maps.get(`${from.group}.${from.map}`);
  let grass = false;
  for (let y = 0; y < m.h && !grass; y++) for (let x = 0; x < m.w && !grass; x++) grass = isGrass(ctx.world, m, x, y);
  const home = `${from.group}.${from.map}`;
  let woke = false;
  const leg = {
    id: sub.id, title: 'a wild battle lost alone', frames: 60 * 60 * 20, team: true, flee: false, items: false,
    want: (c, i) => (i === k && !woke ? { grind: grass || { x: from.x, y: from.y, r: 2 }, id: 'a wild one', on: home } : null),
    keys: async (c, i, _e, s) => (i !== k && s.free ? 0 : null),
    done: (c, i, s) => {
      if (i === k && s.ow && s.free && s.map !== home && s.lead?.hp > 0) woke = true;
      return woke;
    },
  };
  await playLeg(ctx, leg);
  return { from: posStr(from), to: posStr(await pos(e)), money: [money0, Number(await e.lua(money))] };
}

// One walk toward each other (or, with `goals`, toward a place each): `movers` walk, the rest stand. Over when the two are
// near (the movers, at their places), or when a mover has seen no new tile for long (or finds no way at all)
async function toward(ctx, sub, movers, title, playLeg, limits, goals) {
  const seen = new Set();
  const watch = { last: ctx.tick, result: null, at: null, why: null };
  const over = (result, why) => { watch.result ??= result; watch.why ??= why; watch.at ??= ctx.me.map((m) => (m.pos ? spot(m.pos) : '?')); };
  const leg = {
    id: sub.id, title, frames: 60 * 60 * 40, team: true, flee: true, avoid: limits.avoid, walls: limits.walls,
    want: (c, i, s) => {
      const t = goals ? goals[i] : c.me[1 - i].pos;
      if (!movers.includes(i) || !t?.map) return null;
      return { walk: (q) => q.map === t.map && Math.abs(q.x - t.x) + Math.abs(q.y - t.y) < NEAR && !(q.x === t.x && q.y === t.y), id: 'to the partner' };
    },
    done: (c, i, s) => {
      const other = c.me[1 - i].pos;
      if (!goals && s.free && other?.free && gap(s, other) <= NEAR) over('met');
      if (goals && movers.every((j) => c.me[j].pos?.free && gap(c.me[j].pos, goals[j]) < NEAR)) over('met');
      if (movers.includes(i)) {
        if (!s.ow) watch.last = c.tick; // a battle
        const key = `${who(i)} ${spot(s)}`;
        if (s.ow && !seen.has(key)) { seen.add(key); watch.last = c.tick; }
        if (c.me[i].noPath > 200) over('gave up', `${who(i)} finds no way`);
        if (c.tick - watch.last > PATIENCE) over('gave up', `no new tile for ${PATIENCE} ticks`);
      }
      return watch.result === 'met';
    },
    ends: () => watch.result === 'gave up',
  };
  try {
    await playLeg(ctx, leg);
  } catch (x) {
    if (/crashed|script error/.test(x.message)) throw x;
    over('gave up', x.message.slice(0, 300));
  }
  await ctx.d.A.keys(0); await ctx.d.B.keys(0);
  over('met'); // the leg returns only as met or as given up
  return watch;
}

// the step itself until `k` stands in the map with nothing on (the other is then somewhere behind or ahead)
async function upTo(ctx, sub, map, k, playLeg) {
  let there = false;
  await playLeg(ctx, {
    ...sub, ends: () => there,
    done: (c, i, s) => {
      there ||= i === k && s.map === map && s.free && s.ow;
      return there || sub.done(c, i, s);
    },
  });
  if (!there) throw new Error('the step ended and the player never stood in the map to split in');
  await ctx.d.A.keys(0); await ctx.d.B.keys(0);
  await ctx.d.step(120);
}

// `k`, alone, plays the place's own way out
async function leave(ctx, sub, k, playLeg) {
  const out = stepLeg(sub.id, 'the way out, alone', WAY_OUT[sub.id](), { avoid: sub.avoid, walls: sub.walls });
  try {
    await playLeg(ctx, { ...out, want: (c, i, s) => (i === k ? out.want(c, i, s) : null), done: (c, i, s) => i !== k || out.done(c, i, s) });
  } catch (x) {
    if (/crashed|script error/.test(x.message)) throw x;
    return x.message.slice(0, 300);
  }
  return null;
}

async function picture(ctx, dir, name) {
  for (const e of [ctx.d.A, ctx.d.B]) {
    await e.shot(join(dir, `${name}-${e.name}.png`)).catch(() => {});
    await e.save(join(dir, `${name}-${e.name}.ss0`)).catch(() => {});
  }
}

// The whole way. `record` is filled as it goes, so a way that fails keeps what it got to
export async function downWay({ ctx, sub, leg, way, playLeg, record, dir, money }) {
  const [, name, side, place] = way.match(/^(down|downreal)\.([AB])(?:@(\w+))?$/), k = side === 'B' ? 1 : 0, o = 1 - k;
  const limits = { avoid: leg.avoid ?? sub.avoid, walls: leg.walls ?? sub.walls };
  for (const m of ctx.me) m.pos = null;
  if (place) {
    await upTo(ctx, sub, ctx.at.by(place).key, k, playLeg);
    record.split = place;
    for (const m of ctx.me) m.pos = null;
  }
  const began = [];
  for (const e of [ctx.d.A, ctx.d.B]) { const p = await pos(e); began.push({ map: `${p.group}.${p.map}`, x: p.x, y: p.y }); }
  record.setup = name === 'down' ? 'invented: HP 0 by memory, the whiteout, half the money off' : 'invented up to the battle: 1 HP, stats 1; the battle lost by keys';
  record.down = who(k);
  record.put = name === 'down' ? await putDown(ctx, k, money) : await loseBattle(ctx, k, money, playLeg, sub);
  record.away = await pos([ctx.d.A, ctx.d.B][o]).then(posStr);
  console.log(`  way ${way}: ${who(k)} wakes at ${record.put.to} (from ${record.put.from}), ${who(o)} stays at ${record.away}`);
  await picture(ctx, dir, 'split');
  record.phases = [];
  let met = false;
  const tries = [[[o], `${who(o)} walks back alone`], [[k], `${who(k)} comes out`], [[o, k], 'both walk']];
  for (const [movers, title] of tries) {
    const r = await toward(ctx, sub, movers, title, playLeg, limits);
    record.phases.push({ movers: movers.map(who).join(''), result: r.result, at: r.at, ...(r.why ? { why: r.why } : {}) });
    console.log(`  way ${way}: ${title}: ${r.result} at A ${r.at[0]}, B ${r.at[1]}${r.why ? ` (${r.why})` : ''}`);
    if (r.result === 'met') { met = true; break; }
    await picture(ctx, dir, `held-${movers.map(who).join('')}`);
  }
  if (!met && WAY_OUT[sub.id]) {
    const why = await leave(ctx, sub, o, playLeg);
    const r = await toward(ctx, sub, [o, k], 'after the way out, both walk', playLeg, limits);
    record.phases.push({ movers: who(o), to: 'out by its own way', result: r.result, at: r.at, ...(why || r.why ? { why: why ?? r.why } : {}) });
    console.log(`  way ${way}: ${who(o)} out by its own way: ${r.result} at A ${r.at[0]}, B ${r.at[1]}${why ? ` (${why})` : ''}`);
    met = r.result === 'met';
  }
  writeFileSync(join(dir, 'down.json'), JSON.stringify(record, null, 1));
  if (!met) throw new Error(`held for good: no walk brings the two together (${way})`);
  await picture(ctx, dir, 'met');
  // moved with no key of theirs: the mod brought the one inside out, so the League is at its start and the leg is played whole
  if (record.away.split(' ')[0] !== began[o].map.replace('.', ':')) {
    record.step = 'the mod brought the one inside out: the whole leg played again';
    writeFileSync(join(dir, 'down.json'), JSON.stringify(record, null, 1));
    return playLeg(ctx, leg);
  }
  // a search for a way that is not there costs a second of real time a tick: with both lost, stop at once
  const step = { ...sub, done: (c, i, s) => {
    if (c.me.every((m) => m.noPath > 150)) throw new Error('neither finds a way to what the step wants');
    return sub.done(c, i, s);
  } };
  try {
    return await playLeg(ctx, step);
  } catch (x) {
    if (/crashed|script error/.test(x.message)) throw x;
    // the walk plans a house of switches or doors only from near enough: back to where the step began, then the step again
    record.stepFirst = x.message.slice(0, 200);
    await picture(ctx, dir, 'step-first');
    // the two have met: what is missing is the walk's own way through the switches
    if (SWITCHED.includes(sub.id)) {
      record.step = 'not replayed: the walk cannot work the switches again from where they met';
      writeFileSync(join(dir, 'down.json'), JSON.stringify(record, null, 1));
      return 0;
    }
    // the leg's own route up to this step: what is done already is passed over, a lift or a door on the way is taken again
    const upto = leg.list?.slice(0, leg.list.indexOf(sub.list?.[0]) + 1);
    if (upto?.length > 1) {
      const route = stepLeg(sub.id, 'the leg\'s own route up to the step', upto, { avoid: sub.avoid, walls: sub.walls });
      try {
        const frames = await playLeg(ctx, { ...route, frames: sub.frames });
        record.step = 'played with the leg\'s earlier steps again';
        return frames;
      } catch (y) {
        if (/crashed|script error/.test(y.message)) throw y;
        record.route = y.message.slice(0, 200);
      }
    }
    const r = await toward(ctx, sub, [0, 1], 'both walk back to where the step began', playLeg, limits, began);
    record.phases.push({ movers: 'AB', to: 'the step\'s own start', result: r.result, at: r.at, ...(r.why ? { why: r.why } : {}) });
    console.log(`  way ${way}: back to the step's start: ${r.result} at A ${r.at[0]}, B ${r.at[1]}${r.why ? ` (${r.why})` : ''}`);
    writeFileSync(join(dir, 'down.json'), JSON.stringify(record, null, 1));
    return playLeg(ctx, step);
  }
}
