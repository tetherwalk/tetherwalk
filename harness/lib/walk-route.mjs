// SPDX-License-Identifier: GPL-3.0-or-later

// The ordered legs of the walked playthrough (harness/walkthrough.mjs), FireRed and LeafGreen: what each player wants to do
// at a given moment and when the leg is over. No ROM or RAM address here: maps are taken by their names, places from PLACE.
//
// A leg: { id, title, frames (budget), want(ctx, k, s), done(ctx, k, s), yes? }. `s` is what player k's game shows now.
// `want` answers one of:
//   { walk: goal(state), id }                  walk until the goal holds, then stand
//   { spots: [{ map, x, y, dir }], id }        walk to one of the tiles, face `dir` and press A
//   { grind: true }                            walk in the nearest grass, fighting what comes
//   null                                       stand still
// Optional in a leg: yes ('ball', or 'always': every script question gets yes), prefer (true, or (k) => bool: the attack
// against Rock first), flee (run from wild battles), fight (walk through the trainers' sight), ahead (one player waits at the start, so the other goes alone).
// `s.has(flag)` reads a flag of that game, `s.live` the objects on its screen.
import { PLACE, flagId } from './addr.mjs';
import { talkSpots, isGrass } from './nav.mjs';

const key = (p) => `${p.group}.${p.map}`;

export function places(world) {
  const by = (name) => {
    const m = [...world.maps.values()].find((x) => x.name === name);
    if (!m) throw new Error(`no map named ${name}`);
    return m;
  };
  return {
    by,
    lab: key(PLACE.lab), mart: key(PLACE.parcel), gym: PLACE.gym ? key(PLACE.gym) : by('PewterCity_Gym').key,
    pallet: by('PalletTown').key, route1: by('Route1').key, pewter: by('PewterCity').key,
    center4: by('Route4_PokemonCenter_1F').key, cerulean: by('CeruleanCity').key, center5: by('CeruleanCity_PokemonCenter_1F').key,
    moon1: by('MtMoon_1F'), moon3: by('MtMoon_B2F'), route24: by('Route24').key, cottage: by('Route25_SeaCottage'), gym2: by('CeruleanCity_Gym').key,
    // the hack keeps its first gym shut until a visit upstairs in the museum: this person, whose flag that visit sets
    museum: by('PewterCity_Museum_2F'),
    centers: ['ViridianCity', 'PewterCity', 'Route4', 'CeruleanCity'].map((n) => by(`${n}_PokemonCenter_1F`)),
  };
}

const onMap = (map) => ({ walk: (s) => s.map === map, id: `map ${map}` });

// The nurse: the topmost of the looks every Pokemon Center has (Pewter's Jigglypuff stands as high as she does), talked to from below, across the
// counter. Inside a center only its own nurse counts: with the partner at her counter the player waits, it does not walk to another town's.
export function nurseSpots(world, at, here) {
  const own = at.centers.filter((m) => m.key === here);
  return (own.length ? own : at.centers).flatMap((m) => {
    const everywhere = (o) => at.centers.every((c) => c.objects.some((q) => q.gfx === o.gfx));
    const nurse = m.objects.filter(everywhere).sort((a, b) => a.y - b.y)[0];
    return talkSpots(world, m, nurse.x, nurse.y).filter((t) => t.dir === 'UP').map((t) => ({ map: m.key, ...t }));
  });
}

// Heal when the lead is low (or its attacks are running out): wanted by every leg that goes through grass
export function healing(ctx, k, s) {
  const me = ctx.me[k];
  if (!s.lead) return null;
  // over once the nurse (the runner sets `nursed` when her script holds the player) has given everything back: HP alone would
  // miss the attacks' PP
  if (me.healWanted && me.nursed && s.lead.hp === s.lead.maxHp) { me.healWanted = false; me.nursed = false; me.battles = 0; me.visited = s.map; }
  // a grown lead stays out longer (Mt. Moon is long, and walking out every few battles never gets through it)
  const grown = level(s) >= 15;
  if (!me.healWanted && (s.lead.hp < s.lead.maxHp * (grown ? 0.25 : 0.45) || me.battles >= (grown ? 30 : 14))) {
    me.healWanted = true;
    // the hack puts a story scene behind a center's door, which opens to both only: one asking is both going
    const mate = (ctx.hack ?? !PLACE.gym) && ctx.me[1 - k];
    if (mate) { mate.healWanted = true; mate.nursed = false; }
  }
  return me.healWanted ? { spots: nurseSpots(ctx.world, ctx.at, s.map), id: 'heal' } : null;
}

// A player whose leg is over, still at the counter the partner has to heal at: two tiles back, or that player waits behind for ever
export function aside(ctx, k, s) {
  if (!ctx.me[1 - k].healWanted) return null;
  const spots = nurseSpots(ctx.world, ctx.at, s.map);
  if (!spots.some((t) => t.map === s.map && t.x === s.x && t.y === s.y)) return null;
  return { walk: (t) => t.map === s.map && t.y >= s.y + 2, id: 'aside' };
}

// Into that center and healed by its nurse, whatever the HP (where a whiteout brings a player back to)
export function visit(ctx, k, s, map) {
  const me = ctx.me[k];
  const spots = nurseSpots(ctx.world, ctx.at, map).filter((t) => t.map === map);
  const counter = (t) => spots.some((w) => w.map === t.map && w.x === t.x && w.y === t.y);
  // healed: two tiles back from the counter, so the partner can stand at it
  if (me.visited === map) return counter(s) ? { walk: (t) => t.map === map && t.y >= spots[0].y + 2, id: 'aside' } : null;
  me.healWanted = true;
  if (!healing(ctx, k, s) && me.visited === map) return null;
  me.healWanted = true;
  return { spots, id: `nurse ${map}` };
}

// The gym leader against both as a pair: the partner stands behind, the host talks once the partner is there.
// `a` is the host's tile (below the leader), `b` the partner's.
const leader = (mapOf, a, b) => (ctx, k, s) => {
  const map = mapOf(ctx.at);
  if (k === 1) return { walk: (t) => t.map === map && t.x === b[0] && t.y === b[1], id: 'behind' };
  const spot = { map, x: a[0], y: a[1], dir: 'UP' };
  const there = s.map === spot.map && s.x === spot.x && s.y === spot.y;
  if (there && !(s.partnerMap === map && s.partnerY === b[1])) return null;
  return { spots: [spot], id: 'leader' };
};

// The spots around an object of a map, where the ROM places it
const around = (world, m, o) => talkSpots(world, m, o.x, o.y).map((t) => ({ map: m.key, ...t }));

const level = (s) => s.lead?.level ?? 0;

// The hack's museum visit: the person upstairs who is gone once the gym is open (flag of that object, read from the ROM)
export const MUSEUM_GUIDE = 6;
// Radical Red's two fights before the badge, lost twice by the walk's lone starters, then given as their own scripts give a win
// (flag ids read from those scripts; `open` is the museum person's own flag, which shuts the story door until it is set)
const RR_WON = {
  museum: (open) => [0x915, open],
  gym: (badge) => [0x915, badge, 0x976, 0x977, 0x978],
};
export const concede = (s, badge) => (s.gymShut === undefined ? null : s.gymShut ? { what: 'the museum\'s pair battle', flags: (open) => RR_WON.museum(open) } : { what: 'the gym leader', flags: () => RR_WON.gym(badge) });

// Radical Red's Archer in Mt. Moon B2F (trainer 46), who beats the two lone starters every time: what the victory branch of
// his own script writes (the trigger at tiles 4 and 5,7 runs while var 0x4014 is 0; flags 0x200 and 0x201 hide the objects,
// 0x926 is set for the fight only; 0x52E is the trainer flag the battle itself sets)
const RR_ARCHER = { trainers: [46], what: 'Archer\'s script\'s win', set: [0x200, 0x201, 0x52e], clear: [0x926], vars: [[0x14, 1]] };

// Radical Red's rival north of Cerulean (one variant per starter, trainers 333 to 335): his script's win sets var 0x4052, flag
// 0x29B and removes object 8 (flag 0x3C); the three trainer flags are the battle's own. The item he hands over is not given.
const RR_RIVAL = { trainers: [333, 334, 335], what: 'the Cerulean rival\'s win', set: [0x29b, 0x3c, 0x64d, 0x64e, 0x64f], clear: [], vars: [[0x52, 1]] };

// Radical Red's Misty (trainer 415), alone against each player: her script's win sets the second badge (flag 0x821) and its two
// junior trainers' flags (234, 150) and clears 0x915, set for the fight. The TM she hands over is not given.
const RR_MISTY = { trainers: [415], what: 'Misty\'s script\'s win', own: true, set: [0x821, 0x69f, 0x5ea, 0x596], clear: [0x915], vars: [] };

// A leader who fights each player alone (Radical Red's Brock, more than three Pokemon: no pair): each walks up to him and
// talks. The tiles around him are tried as they are free; the leg is over when both have the badge.
export const loneLeader = (to) => ({
  id: 'gym', title: 'Brock, against each player alone', frames: 60 * 60 * 40, prefer: true, yes: 'always', concedes: 2,
  unbeaten: to, // an earlier leg marked every trainer beaten, the leader among them
  want: (ctx, k, s) => {
    if (s.badge) return null;
    const heal = s.map === ctx.at.gym ? null : healing(ctx, k, s);
    if (heal) return heal;
    // the gym's door turns players back until the museum has been visited (`gymShut`, set by the runner)
    if (s.gymShut) return { spots: around(ctx.world, ctx.at.museum, ctx.at.museum.objects.find((o) => o.lid === MUSEUM_GUIDE)), id: 'museum' };
    const m = ctx.world.maps.get(ctx.at.gym), boss = m.objects.find((o) => o.lid === to);
    if (!boss) throw new Error(`no object ${to} in the gym`);
    // one at a time: the guest comes along into the gym (its door opens to both) and waits until the host has the badge, close
    // enough for the together rule to let the host's talk start and off the tiles beside the leader
    const near = (t) => t.map === ctx.at.gym && [2, 3, 4].includes(Math.max(Math.abs(t.x - boss.x), Math.abs(t.y - boss.y)));
    if (k === 1 && !ctx.me[0].pos?.badge) return { walk: near, id: 'near the leader' };
    return { spots: around(ctx.world, m, boss), id: 'leader' };
  },
  done: (ctx, k, s) => s.badge,
});

const train = (id, to) => ({
  id, title: `both fight in the grass until their lead is level ${to}`, frames: 60 * 60 * 90,
  want: (ctx, k, s) => healing(ctx, k, s) ?? (level(s) >= to ? null : { grind: true }),
  done: (ctx, k, s) => level(s) >= to && !ctx.me[k].healWanted,
});

// `hack`: Radical Red. Its legs end at the first gym, whose leader fights each player alone, after training to his level cap.
export function legs(hack = !PLACE.gym) {
  const lab = PLACE.lab, parcel = PLACE.parcel, gym = PLACE.gym;
  // A takes Bulbasaur, B Squirtle: both hit Brock's rocks for double damage
  // (WALK_STARTERS="i,j" gives the two other balls, by their place in `lab.balls`: the other starter lines of walk-branches)
  const picks = (process.env.WALK_STARTERS ?? '0,1').split(',').map(Number);
  const ball = (k) => ({ map: `${lab.group}.${lab.map}`, x: lab.balls[picks[k]][0], y: lab.balls[picks[k]][1], dir: 'UP' });
  return [
    { id: 'oak', title: 'out of the house; Oak stops them at the grass and takes them to his lab', frames: 60 * 60 * 8,
      want: (ctx, k, s) => (s.vars.lab >= 1 || s.map === ctx.at.lab ? null : onMap(ctx.at.route1)),
      done: (ctx, k, s) => s.map === ctx.at.lab && s.vars.lab === 2 },
    { id: 'starters', title: 'each takes a starter from the table', frames: 60 * 60 * 8, yes: 'ball',
      want: (ctx, k, s) => (s.count === 0 ? { spots: [ball(k)], id: 'ball' } : null),
      done: (ctx, k, s) => s.count === 1 && s.vars.lab === lab.picked },
    { id: 'rival', title: 'the first rival battle at the lab\'s exit', frames: 60 * 60 * 10,
      want: (ctx, k, s) => (s.vars.lab === lab.beaten ? null : onMap(ctx.at.pallet)),
      done: (ctx, k, s) => s.vars.lab === lab.beaten },
    { id: 'parcel', title: 'up Route 1 to Viridian\'s Mart for the parcel', frames: 60 * 60 * 20,
      want: (ctx, k, s) => (s.vars.lab >= parcel.labValue ? null : healing(ctx, k, s) ?? onMap(ctx.at.mart)),
      done: (ctx, k, s) => s.vars.mart === 1 && s.vars.lab === parcel.labValue },
    { id: 'pokedex', title: 'back to the lab: the parcel to Oak, both get the Pokedex', frames: 60 * 60 * 20,
      want: (ctx, k, s) => {
        if (s.dex) return null;
        const heal = healing(ctx, k, s);
        if (heal) return heal;
        if (k === 1) return { walk: (t) => t.map === ctx.at.lab && t.x === 7 && t.y === 5, id: 'by Oak' };
        // the host talks once the partner is in the room too
        if (s.map === ctx.at.lab && s.partnerMap !== ctx.at.lab) return null;
        return { spots: [{ map: ctx.at.lab, x: 6, y: 4, dir: 'UP' }], id: 'Oak' };
      },
      done: (ctx, k, s) => s.dex },
    // only for the forced-loss runs (FAINT_LEG=route22, harness/lib/faint.mjs): the optional rival west of Viridian City
    ...(process.env.FAINT_LEG === 'route22' ? [{ id: 'route22', title: 'the rival on Route 22', frames: 60 * 60 * 20,
      want: (ctx, k, s) => (ctx.me[k].faced ? null : { walk: (t) => t.map === places(ctx.world).by('Route22').key && t.x === 33 && t.y === 5, id: 'Route 22' }),
      done: (ctx, k) => !!ctx.me[k].faced }] : []),
    // the hack's forest trainers have rebuilt teams that two level-10 starters never beat: grow first
    train('train', hack ? RR_CAP - 1 : 9),
    { id: 'forest', title: 'Route 2 and Viridian Forest to Pewter City', frames: 60 * 60 * 40,
      // set by memory: a trigger in the forest (temp var 0x4013) starts a battle with trainer 44, whose rebuilt Hardcore
      // team beat both starters at levels 10 and 14; the var is held at 1 while a game is on that map
      held: hack ? { map: '1.0', idx: 0x13, value: 1 } : null,
      // and its ordinary trainers whited both out as well: the forest's and the gym's are marked beaten, no others (a mark is
      // shared with the partner and comes back when cleared, so a later road's trainers must never get one)
      beaten: hack ? ['ViridianForest', 'PewterCity_Gym'] : null,
      want: (ctx, k, s) => healing(ctx, k, s) ?? onMap(ctx.at.pewter),
      done: (ctx, k, s) => s.map === ctx.at.pewter && !ctx.me[k].healWanted },
    train('levels', hack ? RR_CAP : 12),
    ...(hack ? [loneLeader(1), ...toCascade(true)] : [
    { id: 'gym', title: 'Brock and Liam against both as a pair', frames: 60 * 60 * 30, prefer: true,
      want: (ctx, k, s) => {
        if (s.badge) return null;
        const heal = s.map === ctx.at.gym ? null : healing(ctx, k, s);
        return heal ?? leader((at) => at.gym, gym.a, gym.b)(ctx, k, s);
      },
      done: (ctx, k, s) => s.badge },
    ...toCascade(),
    ]),
  ];
}

// Radical Red's level cap before the first badge in Hardcore (experience stops there)
const RR_CAP = 15;

// Radical Red's Hardcore level cap before the second badge, given by memory to the lone starters from Pewter on (Hardcore's
// trainers scale with the player, so a higher level buys nothing)
const RR_LEVEL = 27;

// The hack's Misty (object 3 of her gym; FireRed's is object 1) fights each player alone (pairs.lua kind 4), as its Brock
// does: the host first, the guest once the host has the badge.
const loneMisty = (badge) => (ctx, k, s) => {
  const m = ctx.world.maps.get(ctx.at.gym2), boss = m.objects.find((o) => o.lid === 3);
  if (!boss) throw new Error('no object 3 in the Cerulean gym');
  const near = (t) => t.map === m.key && [2, 3, 4].includes(Math.max(Math.abs(t.x - boss.x), Math.abs(t.y - boss.y)));
  if (k === 1 && !ctx.me[0].pos?.has(badge)) return { walk: near, id: 'near Misty' };
  return { spots: around(ctx.world, m, boss), id: 'Misty' };
};

// From the Boulder Badge to the Cascade Badge
function toCascade(hack = false) {
  const fossils = PLACE.fossils, ticket = () => flagId('FLAG_GOT_SS_TICKET'), shoes = () => flagId('FLAG_SYS_B_DASH'), badge2 = () => flagId('FLAG_BADGE02_GET');
  // the ball near Mt. Moon's entrance: both go for it
  const ball = (at) => at.moon1.objects.find((o) => o.x === 11 && o.y === 35);
  const road = { ahead: true, fight: true, prefer: (k) => k === 1 };
  return [
    { id: 'route3', title: 'the running shoes, Route 3 and its trainers, to the center below Mt. Moon', frames: 60 * 60 * 60, ...road,
      // Radical Red: the lone starters are raised by memory, well over Hardcore's cap of 27: the walk neither catches nor
      // trains a team, and two lone starters lose to its trainers (Mt. Moon's Archer brings five Pokemon)
      ...(hack ? { boost: RR_LEVEL } : {}),
      want: (ctx, k, s) => visit(ctx, k, s, ctx.at.center4),
      // Radical Red hands out no running shoes on this road
      done: (ctx, k, s) => !visit(ctx, k, s, ctx.at.center4) && (hack || s.has(shoes())) },
    { id: 'ball', title: 'into Mt. Moon: both go for the same item ball', frames: 60 * 60 * 40, ...road, flee: true,
      want: (ctx, k, s) => (s.has(ball(ctx.at).flag) ? null : healing(ctx, k, s) ?? { spots: around(ctx.world, ctx.at.moon1, ball(ctx.at)), id: 'ball' }),
      done: (ctx, k, s) => s.has(ball(ctx.at).flag) },
    { id: 'moon', title: 'down Mt. Moon: the Super Nerd and a fossil each', frames: 60 * 60 * 90, yes: 'always', ...road, flee: true, // two lone starters may lose to him twice (seed 2)
      want: (ctx, k, s) => {
        if (s.has(fossils.own[k])) return null;
        const [x, y, dir] = fossils.a[k];
        // at its fossil, the partner's game holds it until this one chooses too (no flag yet): no walk back to a nurse then
        const mate = ctx.me[1 - k].pos, [mx, my] = fossils.a[1 - k];
        const held = !!mate && mate.map === ctx.at.moon3.key && mate.x === mx && mate.y === my;
        return (held ? null : healing(ctx, k, s)) ?? { spots: [{ map: ctx.at.moon3.key, x, y, dir }], id: 'fossil' };
      },
      done: (ctx, k, s) => s.has(fossils.own[k]) && s.has(fossils.done) },
    { id: 'cerulean', title: 'out of Mt. Moon, Route 4, the center of Cerulean', frames: 60 * 60 * 60, ...road, flee: true,
      ...(hack ? { won: [RR_ARCHER] } : {}),
      want: (ctx, k, s) => visit(ctx, k, s, ctx.at.center5),
      done: (ctx, k, s) => !visit(ctx, k, s, ctx.at.center5) },
    { id: 'north', title: 'the rival north of Cerulean', frames: 60 * 60 * 30, ...road,
      ...(hack ? { won: [RR_RIVAL] } : {}),
      want: (ctx, k, s) => (s.map === ctx.at.route24 ? null : healing(ctx, k, s) ?? onMap(ctx.at.route24)),
      done: (ctx, k, s) => s.map === ctx.at.route24 },
    { id: 'bridge', title: 'Nugget Bridge, the man at its end, Route 25 to Bill\'s cottage', frames: 60 * 60 * 60, ...road,
      ...(hack ? { spotters: true } : {}),
      want: (ctx, k, s) => (s.map === ctx.at.cottage.key ? null : healing(ctx, k, s) ?? onMap(ctx.at.cottage.key)),
      done: (ctx, k, s) => s.map === ctx.at.cottage.key },
    { id: 'bill', title: 'Bill out of the Pokemon he became, and the S.S. ticket', frames: 60 * 60 * 20, yes: 'always', ahead: true,
      want: (ctx, k, s) => {
        if (s.has(ticket())) return null;
        const m = ctx.at.cottage;
        if (s.map !== m.key) return onMap(m.key);
        // the Pokemon first (object 2), then Bill himself (object 1); with neither in the room, his computer
        const who = s.live.find((o) => o.map === m.key && o.lid === 2) ?? s.live.find((o) => o.map === m.key && o.lid === 1);
        return who ? { spots: around(ctx.world, m, who), id: `Bill ${who.lid} ${who.x},${who.y}` }
          : { spots: [{ map: m.key, x: 4, y: 6, dir: 'UP' }], id: 'computer' };
      },
      done: (ctx, k, s) => s.has(ticket()) },
    { ...train('levels2', 19), prefer: (k) => k === 1, frames: 60 * 60 * 150 },
    { id: 'misty', title: hack ? 'the Cascade Badge: Misty against each player alone' : 'the Cascade Badge: Misty against both as a pair', frames: 60 * 60 * 40, prefer: true, ...(hack ? { yes: 'always', won: [RR_MISTY], spotters: true, unmark: { map: 'gym2', trainer: 415, badge: 0x821 } } : {}),
      want: (ctx, k, s) => {
        if (s.has(badge2())) return null;
        if (s.map !== ctx.at.gym2) {
          const heal = visit(ctx, k, s, ctx.at.center5);
          if (heal) return heal;
        }
        return hack ? loneMisty(badge2())(ctx, k, s) : leader((at) => at.gym2, [8, 7], [8, 8])(ctx, k, s);
      },
      done: (ctx, k, s) => s.has(badge2()) },
  ];
}

export const BADGE_FLAG = () => flagId('FLAG_BADGE01_GET');
export { isGrass };
