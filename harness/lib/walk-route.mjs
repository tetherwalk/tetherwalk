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
import { PLACE, flagId } from './addr.mjs';
import { talkSpots, isGrass } from './nav.mjs';

const key = (p) => `${p.group}.${p.map}`;
// Radical Red has no gym entry in PLACE (its scenarios do not use one): the walk stands where it does in FireRed
const RR_GYM = { group: 6, map: 2, a: [6, 6], b: [6, 7] };

export function places(world) {
  const by = (name) => {
    const m = [...world.maps.values()].find((x) => x.name === name);
    if (!m) throw new Error(`no map named ${name}`);
    return m;
  };
  return {
    by,
    lab: key(PLACE.lab), mart: key(PLACE.parcel), gym: key(PLACE.gym ?? RR_GYM),
    pallet: by('PalletTown').key, route1: by('Route1').key, pewter: by('PewterCity').key,
    centers: [by('ViridianCity_PokemonCenter_1F'), by('PewterCity_PokemonCenter_1F')],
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
  if (me.healWanted && me.nursed && s.lead.hp === s.lead.maxHp) { me.healWanted = false; me.nursed = false; me.battles = 0; }
  if (s.lead.hp < s.lead.maxHp * 0.45 || me.battles >= 14) me.healWanted = true;
  return me.healWanted ? { spots: nurseSpots(ctx.world, ctx.at, s.map), id: 'heal' } : null;
}

const level = (s) => s.lead?.level ?? 0;

const train = (id, to) => ({
  id, title: `both fight in the grass until their lead is level ${to}`, frames: 60 * 60 * 90,
  want: (ctx, k, s) => healing(ctx, k, s) ?? (level(s) >= to ? null : { grind: true }),
  done: (ctx, k, s) => level(s) >= to && !ctx.me[k].healWanted,
});

export function legs() {
  const lab = PLACE.lab, parcel = PLACE.parcel, gym = PLACE.gym ?? RR_GYM;
  // A takes Bulbasaur, B Squirtle: both hit Brock's rocks for double damage
  const ball = (k) => ({ map: `${lab.group}.${lab.map}`, x: lab.balls[k][0], y: lab.balls[k][1], dir: 'UP' });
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
      want: (ctx, k, s) => (ctx.me[k].fought ? null : { walk: (t) => t.map === places(ctx.world).by('Route22').key && t.x === 33 && t.y === 5, id: 'Route 22' }),
      done: (ctx, k) => !!ctx.me[k].fought }] : []),
    train('train', 9),
    { id: 'forest', title: 'Route 2 and Viridian Forest to Pewter City', frames: 60 * 60 * 40,
      want: (ctx, k, s) => healing(ctx, k, s) ?? onMap(ctx.at.pewter),
      done: (ctx, k, s) => s.map === ctx.at.pewter && !ctx.me[k].healWanted },
    train('levels', 12),
    { id: 'gym', title: 'Brock and Liam against both as a pair', frames: 60 * 60 * 30, prefer: true,
      want: (ctx, k, s) => {
        if (s.badge) return null;
        const heal = s.map === ctx.at.gym ? null : healing(ctx, k, s);
        if (heal) return heal;
        if (k === 1) return { walk: (t) => t.map === ctx.at.gym && t.x === gym.b[0] && t.y === gym.b[1], id: 'behind' };
        const spot = { map: ctx.at.gym, x: gym.a[0], y: gym.a[1], dir: 'UP' };
        const there = s.map === spot.map && s.x === spot.x && s.y === spot.y;
        if (there && !(s.partnerMap === ctx.at.gym && s.partnerY === gym.b[1])) return null;
        return { spots: [spot], id: 'Brock' };
      },
      done: (ctx, k, s) => s.badge },
  ];
}

export const BADGE_FLAG = () => flagId('FLAG_BADGE01_GET');
export { isGrass };
