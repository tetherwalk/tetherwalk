// SPDX-License-Identifier: GPL-3.0-or-later

// FireRed's main story after Misty's badge to the League, as legs of story steps (harness/lib/walk-field.mjs). The order, the
// objects and the flags are pret's (reference only); tiles and object numbers are the map data's.
import { HELP, train, stepLeg, go, tile, talk, examine, boss, around, objectAt, onMap, learn, heal, push, only, reenter, atHead, MOVE, shopping, CANDY } from './walk-field.mjs';
import { ITEM } from './walk-items.mjs';
import { REC } from './addr.mjs';

// flags by number: the story names them only here
const F = { ssTicket: 0x234, hm01: 0x237, hm02: 0x238, hm03: 0x239, hm04: 0x23a, hm05: 0x23b, fuji: 0x23c, flute: 0x23d, switches: 0x264,
  tea: 0x2a6, lift: 0x2a5, liftKeyHidden: 0x36, silphScopeHidden: 0x37, giovanniHidden: 0x38, rocketHidden: 0x5b, hideout: 0x26d,
  snorlax12: 0x54, goldTeeth: 0x189,
  cardKey: 0x192, door3f: 0x27d, silphRival: 0x4e, lapras: 0x246, door11f: 0x28d, silphRockets: 0x53,
  mansionSwitch: 0x26c, secretKey: 0x1a8, quiz1: 0x265, quiz2: 0x267, // quiz2..6 follow each other
  boulder3f: 0x59, lorelei: 0x4b8, bruno: 0x4b9, agatha: 0x4ba, lance: 0x4bb };
const TEMP_SWITCH1 = 1; // FLAG_TEMP_1: the gym's first switch is found
export const TRAINER = 0x500;
const GRUNT16 = 366, GRUNT17 = 367, GYM_CORRIDOR = 324;
const badge = (n) => 0x820 + n - 1;
const HM = { cut: 339, surf: 341, strength: 342 }; // item ids
const TM = { gigaDrain: { item: 307, move: 202 }, waterPulse: { item: 291, move: 352 } }; // Erika's gift, Misty's
const A = 0, B = 1; // A starts with Bulbasaur (learns Cut), B with Squirtle (learns Surf and Strength)
const center = (town) => heal(`${town}_PokemonCenter_1F`);
// the guards of Saffron's four gates turn back whoever has no tea: the way goes round them until then
const GATES = ['Route5_SouthEntrance', 'Route6_NorthEntrance', 'Route7_EastEntrance', 'Route8_WestEntrance'];
// the gates of the Cycling Road turn back whoever has no Bicycle: the walk never takes one
const CYCLING = ['Route16_NorthEntrance_1F', 'Route18_EastEntrance_1F'];

const flagged = (id) => (s) => s.has(id);
// arrived on a map, or the story is past what it was visited for
const goUnless = (name, id, extra) => go(name, { until: (s, k, ctx) => s.has(id) || s.map === ctx.at.by(name).key, ...extra });

// the Vermilion gym's two switches, in bins the game draws at random (the host finds them, the partner waits)
const trash = {
  until: flagged(F.switches),
  want: (ctx, k, s) => {
    const key = ctx.at.by('VermilionCity_Gym').key;
    if (s.map !== key) return onMap(key);
    const n = ctx.me[k].temp?.[s.has(TEMP_SWITCH1) ? 1 : 0];
    // the mod holds the bins while the partner is far ("the story only goes on with your partner"): B keeps close to A
    if (k === 1) {
      const a = ctx.me[0].pos, close = (t) => t.map === key && Math.abs(t.x - a.x) <= 3 && Math.abs(t.y - a.y) <= 3;
      return a?.map === key && !close(s) ? { walk: close, id: 'follow' } : null;
    }
    if (!(n >= 1 && n <= 15)) return null;
    const x = 1 + 2 * ((n - 1) % 5), y = 10 + 2 * Math.floor((n - 1) / 5);
    return { spots: around(ctx, key, x, y), id: `bin ${n}` };
  },
};

// an elevator (`avoid`: maps whose own way to it is closed, which the finder cannot know from elsewhere): the floor chosen at its panel, then out through its mat. `there(s)`: a floor may have parts the elevator does
// not reach, and standing on one of those is not having ridden it
export const elevator = (name, panel, pick, floor, avoid, there = () => true) => {
  const out = (s, ctx) => s.map === ctx.at.by(floor).key && there(s);
  return [
    go(name, { until: (s, k, ctx) => s.map === ctx.at.by(name).key || out(s, ctx), avoid }),
    examine(name, panel[0], panel[1], (s, k, ctx) => ctx.me[k].picked || out(s, ctx), { pick }),
    { until: (s, k, ctx) => out(s, ctx),
      // of the mat's two tiles only the right one is the arrow warp
      want: (ctx, k, s) => (s.x === 2 && s.y === 5 ? { key: 'DOWN', walk: () => false, id: 'out of the elevator' }
        : { walk: (t) => t.map === s.map && t.x === 2 && t.y === 5, id: 'elevator mat' }) },
  ];
};

// the Pokemon Mansion's barriers with its switch on, as tiles to plan with from another floor ([map, x, y, w, h, wall])
const MANSION_ON = [
  ['PokemonMansion_1F', 22, 10, 3, 2, 0], ['PokemonMansion_1F', 27, 25, 3, 2, 0], ['PokemonMansion_1F', 32, 25, 3, 2, 0], ['PokemonMansion_1F', 31, 18, 3, 2, 1],
  ['PokemonMansion_B1F', 33, 20, 3, 2, 1], ['PokemonMansion_B1F', 16, 26, 1, 5, 1], ['PokemonMansion_B1F', 12, 8, 1, 2, 1],
  ['PokemonMansion_B1F', 12, 10, 1, 3, 0], ['PokemonMansion_B1F', 20, 22, 3, 2, 0],
];
// A statue is read from below only, and one player presses it (two presses would undo each other): the first reads it, the
// second waits two or three tiles off, never at the one spot it can be read from. The switch is a shared flag
const statue = (name, x, y, on) => {
  const read = examine(name, x, y, (s) => s.has(F.mansionSwitch) === on, { face: 'UP' });
  return { ...read, want: (ctx, k, s) => {
    const key = ctx.at.by(name).key, off = (t) => Math.max(Math.abs(t.x - x), Math.abs(t.y - y));
    const near = { walk: (t) => t.map === key && [2, 3].includes(off(t)), id: `near statue ${key} ${x},${y}` };
    // the press waits for the partner: a switch thrown while it is still on its way shuts gates in front of it
    const mate = ctx.me[1 - k].pos, close = !!mate && mate.map === key && off(mate) <= 6;
    return k === A && close ? read.want(ctx, k, s) : near;
  } };
};

// the way out of the Rocket Hideout's lowest floor: the lift, which no path on the floors knows about
export const hideoutOut = () => [
  ...elevator('RocketHideout_Elevator', [0, 2], 1, 'RocketHideout_B2F', []),
  go('CeladonCity'),
];

// the way out of the Mansion's basement for one player with nobody to wait for: the leg's own route after the key, pressed alone
export const mansionOut = () => [
  examine('PokemonMansion_B1F', 27, 5, (s) => !s.has(F.mansionSwitch), { face: 'UP' }),
  examine('PokemonMansion_B1F', 24, 29, (s) => s.has(F.mansionSwitch), { face: 'UP' }),
  { ...go('CinnabarIsland'), grid: MANSION_ON },
];
// A quiz machine of the Cinnabar gym answered No, both near (Together mode). For the fourth room: its trainer is fought in
// one battle with the third's, which marks him beaten without running his own script, the one that opens the door (a mod
// fault); the machine still opens it
const quiz = (name, x, y, flag) => {
  const read = examine(name, x, y, flagged(flag), { face: 'UP' });
  return { ...read, no: true, want: (ctx, k, s) => {
    const key = ctx.at.by(name).key, off = (t) => Math.max(Math.abs(t.x - x), Math.abs(t.y - y));
    const mate = ctx.me[1 - k].pos;
    return k === A && mate && mate.map === key && off(mate) <= 6 ? read.want(ctx, k, s) : { walk: (t) => t.map === key && [2, 3].includes(off(t)), id: `near quiz ${key} ${x},${y}` };
  } };
};
// Some trainers "can only be battled with your partner nearby": where the second player walks ahead, the first stays by them
const by = (mate) => ({ walk: (t) => t.map === mate.map && Math.max(Math.abs(t.x - mate.x), Math.abs(t.y - mate.y)) <= 3, id: 'at the partner\'s side' });
const apart = (s, mate) => !!mate && (mate.map !== s.map || Math.max(Math.abs(mate.x - s.x), Math.abs(mate.y - s.y)) > 3);
// both up to an object of a map, the second leading (`until`: what makes it pointless)
const together = (name, lid, until) => {
  const at = (ctx) => { const m = ctx.world.maps.get(ctx.at.by(name).key); return { key: m.key, ...m.objects.find((o) => o.lid === lid) }; };
  const near = (ctx, p) => { const o = at(ctx); return !!p && p.map === o.key && Math.max(Math.abs(p.x - o.x), Math.abs(p.y - o.y)) <= 5; };
  return { until: (s, k, ctx) => until(s) || (near(ctx, s) && near(ctx, ctx.me[1 - k].pos)), want: (ctx, k, s) => {
    const o = at(ctx), mate = ctx.me[1 - k].pos;
    if (s.map !== o.key) return onMap(o.key);
    // a partner already there is walked to by the ring itself: the way round a wall is longer than the straight distance, and
    // a step along it that opened that distance sent A back, for good (Viridian's gym)
    return k === A && apart(s, mate) && mate.map === o.key && !near(ctx, mate) ? by(mate) : { walk: (t) => t.map === o.key && [2, 3, 4].includes(Math.max(Math.abs(t.x - o.x), Math.abs(t.y - o.y))), id: `near ${o.key}:${lid}` };
  } };
};
// Anywhere: a partner the game keeps telling "the story only goes on together" (a scene cut half way stands in its way) is fetched, as
// people would. `parted`/`partedAt` = how many times it was told, and when last; both held: the second one goes.
export const called = (ctx, k, s) => {
  const me = ctx.me[k], other = ctx.me[1 - k], mate = other.pos;
  const calls = (p) => p.parted >= 8 && ctx.tick - p.partedAt < HELD;
  if (calls(other) && apart(s, mate) && !(k === 0 && calls(me))) me.goes = ctx.tick;
  if (!me.goes || !mate) return null;
  // (both in Victory Road and this one's pushes not over: the barriers between the two only open with them. Seen: the first held at the
  // cave's far exit, and the second stood for good before a boulder of the shortcut to it, with Strength not used on that floor)
  const inCave = (p) => CAVE.some((n) => keyOf(ctx, n) === p.map);
  if (ctx.list?.[me.step]?.pushes && inCave(s) && inCave(mate)) { me.goes = null; return null; }
  // (no way to it that the finder knows, as over a lift with a list of floors: its own steps lead there, and it is looked at again later.
  // Seen: called to the hideout's third floor from a shop, the second stood in the shop for good)
  if (apart(s, mate) && me.pathId === by(mate).id && (me.noPath ?? 0) >= 8) Object.assign(me, { goes: null, noPath: 0, noWayTill: ctx.tick + HELD });
  if (ctx.tick < (me.noWayTill ?? 0)) { me.goes = null; return null; }
  if (apart(s, mate)) { me.near = ctx.tick; return by(mate); }
  if (ctx.tick - (me.near ?? 0) < 60) return by(mate); // at its side for a while: the scene starts
  me.goes = null; other.parted = 0;
  return null;
};
// Neither goes on before the other has done all that comes before: whoever goes into the League takes the partner along, out of
// the middle of its shopping
// (a partner on the way back alone is held at Victory Road's exit, "the story only goes on together": whoever waits goes for them
// once they have stood there for some 80 s, and comes back at their side)
const HELD = 300; // of the walk's ticks, sixteen frames each: 80 s
// (Radical Red's Champion fights each player alone: a partner still in there is further on by its steps, but it has a battle to end.
// Seen: the first went to the door meanwhile, and the second, beaten, was taken in with it unhealed, its steps back at the Plateau's)
const aloneInside = (s, k, ctx) => { const mate = ctx.me[1 - k].pos?.map; return !VANILLA && ['PokemonLeague_ChampionsRoom', 'PokemonLeague_HallOfFame'].some((n) => keyOf(ctx, n) === mate) && mate !== s.map; };
// (nor while the partner's last battle is not settled: beaten by the Champion it wakes at the counter, and until it moves freely its
// steps are still those of the last room. Seen: the first took that for "ready", went in, and pulled the other one along)
export const ready = { until: (s, k, ctx) => ctx.me[1 - k].step >= ctx.me[k].step && !ctx.me[1 - k].fought && !aloneInside(s, k, ctx), want: (ctx, k, s) => {
  const me = ctx.me[k], mate = ctx.me[1 - k].pos;
  // (still in the League's rooms, whose door is shut from outside: its battle ends, and it comes out by itself)
  const inside = !!mate && mate.map !== s.map && LEAGUE.slice(1).some((n) => keyOf(ctx, n) === mate.map);
  if (!ctx.me[1 - k].titled || !mate || inside) { me.fetch = null; return null; }
  const on = !!me.fetch?.on;
  if (!on && !apart(s, mate)) { me.fetch = null; return null; }
  if (me.fetch?.x !== mate.x || me.fetch.y !== mate.y || me.fetch.map !== mate.map) me.fetch = { ...mate, tick: ctx.tick, on };
  me.fetch.on ||= ctx.tick - me.fetch.tick >= HELD;
  return me.fetch.on && apart(s, mate) ? by(mate) : null;
} };
// Victory Road with one of the two beaten in it. Route 23 shuts the barriers and stands the boulders back whenever it is come to, from
// the gatehouse, from the cave's own mouth or from the Plateau, and in the partner's game as well: the pushes start again from the first,
// whoever of the two came (seen: with one taken for done, the two stood for good in front of the boulder, back in its place, and the
// second player in front of a barrier shut again while the first came back alone). Out at the cave's far end nothing is left to push
const CAVE = ['VictoryRoad_1F', 'VictoryRoad_2F', 'VictoryRoad_3F'];
export const roadShut = (ctx, k, s, list) => {
  const me = ctx.me[k];
  // (told once, on coming to it: a push the second player makes with the first already on the road stands)
  const came = me.road?.on !== s.map;
  if (came) me.road = { on: s.map, from: me.road?.on };
  return came && s.map === keyOf(ctx, 'Route23') && !!me.road.from && me.road.from !== keyOf(ctx, 'VictoryRoad_2F') && (ctx.base ?? 0) + ctx.me[B].step > list.findIndex((step) => step.pushes);
};
// The first one beaten alone is let past the gatehouse only with the partner there ("the story only goes on together"): the second
// comes back out for it, as a person would, and does not go on to the Plateau by itself
export const goneBack = (ctx, s) => {
  const me = ctx.me[B], mate = ctx.me[A].pos, on = (map, names) => names.some((n) => keyOf(ctx, n) === map);
  const out = !!mate && !on(mate.map, [...CAVE, 'Route23', 'IndigoPlateau_Exterior', 'IndigoPlateau_PokemonCenter_1F']);
  // (met: the two wait for each other for good otherwise, the first for the second to lead the way and the second at the first's side)
  return (me.fetching = out && apart(s, mate) && (!!me.fetching || on(s.map, CAVE)));
};
// the second player on Route 23 with the first still behind: it waits by the cave's mouth. (It went back for them once, while they came
// to its side: the two crossed at every door, for good. Seen: two trials, over 9,000 s at the door between Route 22 and its gate.)
// It goes for them once they have stood on one tile for some 80 s, held at the gatehouse, and they wait meanwhile
export const ahead = (ctx, s) => {
  const me = ctx.me[B], mate = ctx.me[A].pos, name = ['Route23', ...CAVE, 'IndigoPlateau_Exterior', 'IndigoPlateau_PokemonCenter_1F'];
  const behind = !!mate && !name.some((n) => mate.map === keyOf(ctx, n)), on = !!me.bring?.on;
  if (!behind || !apart(s, mate) || (!on && s.map !== keyOf(ctx, 'Route23'))) { me.bring = null; return null; }
  if (me.bring?.x !== mate.x || me.bring.y !== mate.y || me.bring.map !== mate.map) me.bring = { ...mate, tick: ctx.tick, on };
  me.bring.on ||= ctx.tick - me.bring.tick >= HELD;
  return me.bring.on ? by(mate) : byMouth(ctx);
};
const byMouth = (ctx) => {
  const { key, warps } = ctx.world.maps.get(keyOf(ctx, 'Route23')), cave = keyOf(ctx, 'VictoryRoad_1F'), mouth = warps.find((w) => w.dest === cave);
  return { walk: (t) => t.map === key && [2, 3, 4].includes(Math.max(Math.abs(t.x - mouth.x), Math.abs(t.y - mouth.y))), id: 'by the mouth of Victory Road' };
};
// A boulder whose pushes the partner made while this game was in a battle stands half way, here only, and may shut a passage one tile
// wide (seen: 8,19 of the first floor, with the second player two floors on). As a person would, this one walks off until it is out of
// sight, where the game stands it back at its first place, and comes again. The boulder to lose sight of, or null
const BOULDER = 97;
export const halfway = (ctx, k, s) => {
  const me = ctx.me[k], next = me.path?.[0]?.to, here = (o) => o.map === s.map;
  const stones = (s.live ?? []).filter((o) => here(o) && ctx.at.by('VictoryRoad_1F').key === s.map && ctx.at.by('VictoryRoad_1F').objects.some((h) => h.lid === o.lid && h.gfx === BOULDER && (h.x !== o.x || h.y !== o.y)));
  if (me.stone) { if (!stones.some((o) => o.lid === me.stone.lid)) me.stone = null; }
  else if (next && ctx.me[1 - k].pos?.map !== s.map) me.stone = stones.find((o) => next.map === s.map && o.x === next.x && o.y === next.y) ?? null;
  return me.stone;
};
// a step of the second player's alone, the first at their side all along
export const escorted = (step) => ({ ...step,
  until: (s, k, ctx) => (k === B ? step.until(s, k, ctx) : ctx.me[B].step > ctx.me[A].step),
  want: (ctx, k, s) => {
    // (nor does the second go into the cave ahead: the first, coming by Route 23 behind, would have the pushes undone. Seen: seventeen times over)
    if (k === B) { ctx.me[B].noPush = false; return goneBack(ctx, s) ? by(ctx.me[A].pos) : ahead(ctx, s) ?? step.want(ctx, k, s); }
    const mate = ctx.me[B].pos;
    // standing in the second one's way in a passage one tile wide, neither of the two would ever pass: the first moves on
    // (or on the tile the push has to be made from: the cave's own mouth, with the boulder right above it)
    const inWay = !!mate && mate.map === s.map && CAVE.some((n) => keyOf(ctx, n) === s.map) && !!ctx.me[B].noPush && !apart(s, mate) || !!mate && mate.map === s.map && Math.abs(mate.x - s.x) + Math.abs(mate.y - s.y) === 1 &&
      !!ctx.me[B].path?.slice(0, 8).some((st) => st.to.map === s.map && st.to.x === s.x && st.to.y === s.y);
    if (inWay) return { walk: (t) => t.map === s.map && Math.abs(t.x - mate.x) + Math.abs(t.y - mate.y) >= 4, id: 'out of the partner\'s way' };
    if (ctx.me[B].bring?.on || ctx.me[B].fetching) return null; // on its way here: whoever walks up to it meets it at a door and passes it by
    const stone = halfway(ctx, k, s);
    if (stone) return { walk: (t) => t.map === s.map && Math.abs(t.x - stone.x) >= 11, id: 'out of sight of a boulder left half way' };
    return apart(s, mate) ? by(mate) : null;
  } });
// one of the Elite Four: into the room, the battle, then the door at the far end
// A player sent out to the counter while the other is further in walks the rooms already won again, one by one: their doors are
// open in the game's map alone, so only the next room can be seen from where it stands
const LEAGUE = ['IndigoPlateau_PokemonCenter_1F', ...['Loreleis', 'Brunos', 'Agathas', 'Lances', 'Champions'].map((w) => `PokemonLeague_${w}Room`), 'PokemonLeague_HallOfFame'];
const through = (name, step) => ({ ...step, want: (ctx, k, s, ...rest) => {
  const at = LEAGUE.findIndex((n) => keyOf(ctx, n) === s.map);
  return at >= 0 && at + 1 < LEAGUE.indexOf(name) ? onMap(keyOf(ctx, LEAGUE[at + 1])) : step.want(ctx, k, s, ...rest);
} });
// Victory Road's five pushes, in the order its barriers ask for them
const boulders = () => [
  push('VictoryRoad_1F', 5, 20, 16, (s, k, ctx) => atSwitch(ctx, s, 'VictoryRoad_1F', 5, 20, 16)),
  push('VictoryRoad_2F', 11, 2, 19, (s, k, ctx) => atSwitch(ctx, s, 'VictoryRoad_2F', 11, 2, 19)),
  push('VictoryRoad_3F', 10, 7, 7, (s, k, ctx) => atSwitch(ctx, s, 'VictoryRoad_3F', 10, 7, 7)),
  push('VictoryRoad_3F', 8, 34, 18, flagged(F.boulder3f)),
  push('VictoryRoad_2F', 12, 14, 19, (s, k, ctx) => atSwitch(ctx, s, 'VictoryRoad_2F', 12, 14, 19)),
];
// who won alone goes on from home after the credits and walks back for the partner: Route 23 shuts Victory Road's barriers and stands
// its boulders back on every visit, so all five are pushed again
const backUp = () => boulders().map((step) => ({ ...step, until: (s, k, ctx) => !ctx.me[k].titled ||
  ['IndigoPlateau_Exterior', ...LEAGUE].some((n) => keyOf(ctx, n) === s.map) || step.until(s, k, ctx) }));
const room = (who, flag) => [through(`PokemonLeague_${who}Room`, go(`PokemonLeague_${who}Room`)), through(`PokemonLeague_${who}Room`, boss(`PokemonLeague_${who}Room`, 1, flagged(flag)))];

const keyOf = (ctx, name) => ctx.at.by(name).key;
// the boulder stands on that tile of the map this player is on
const atSwitch = (ctx, s, name, lid, x, y) => s.live.some((o) => o.map === ctx.at.by(name).key && o.lid === lid && o.x === x && o.y === y);

// By keys alone each player brings its own Pokemon up to the level on the wild ones of a road near the leg's gym, healing at
// that town's center (nothing of it with WALK_HELP): leg -> [map, town, level, box of floor where there is no grass]
// Radical Red's marts and Victory Road are its own: what is named for them here is vanilla's alone
const VANILLA = REC.id !== 'rr41';
const VR_FLOOR = { x: 39, y: 11, r: 1 }; // floor of Victory Road's second floor where the walk meets the wild ones
const SPECIES = { venusaur: 3, blastoise: 9, lapras: 131 }; // species numbers, the team of this walk
const TRAIN = {
  surge: ['Route6', 'VermilionCity', 27],
  'rock-tunnel': ['Route6', 'VermilionCity', 32],
  erika: ['Route7', 'CeladonCity', 36],
  koga: ['Route15', 'FuchsiaCity', 45],
  blaine: ['Route21_North', 'CinnabarIsland', 52],
};
const trained = (leg) => {
  if (!HELP && TRAIN[leg.id]) {
    const [map, town, level, spot] = TRAIN[leg.id];
    // after the leg's teaching: the new attacks shorten the training
    const at = leg.list.findIndex((step) => !step.teach);
    leg.list.splice(at, 0, train(map, `${town}_PokemonCenter_1F`, level, spot));
    leg.frames = 60 * 60 * 400;
  }
  return leg;
};

// By keys alone each buys its healing items at a mart's counter and uses them on the way (`items`): so many of each kept in
// the bag, as the money pays for (nothing of it with WALK_HELP)
const shops = !HELP && VANILLA;
// a leader's battle lost this many times stops the walk; before that the leg starts again: shop, train higher, go back
const RETRIES = 8;
const supplies = (mart, ...wanted) => (!shops ? [] : wanted.map(([item, count]) => shopping(mart, item, count)));
// a step only for who has lost a battle of this leg
const afterLoss = (step) => ({ ...step, until: (s, k, ctx) => !ctx.me[k].losses || step.until(s, k, ctx) });
// at the Plateau's counter: Revives first, then Max Potions with what is left (all the HP, for less than a Full Restore)
const leagueSupplies = () => supplies('IndigoPlateau_PokemonCenter_1F', [ITEM.revive, 5], [ITEM.maxPotion, 10]);
// leg -> what is bought before it
const SUPPLIES = {
  erika: ['LavenderTown_Mart', [ITEM.superPotion, 5], [ITEM.revive, 1]],
  koga: ['FuchsiaCity_Mart', [ITEM.superPotion, 8], [ITEM.revive, 2]],
  sabrina: ['SaffronCity_Mart', [ITEM.hyperPotion, 5]],
  blaine: ['CinnabarIsland_Mart', [ITEM.hyperPotion, 6], [ITEM.revive, 3]],
  // nothing bought, what is left is used. Raised on candies the pair has earned no money in the grass, and the Plateau's Max Potion costs
  // twice this one: bought here with the League in mind (the second player went in against the Champion at half HP with none, five times)
  viridian: ['CinnabarIsland_Mart', ...(CANDY ? [[ITEM.hyperPotion, 15]] : [])],
};
const supplied = (leg) => {
  if (shops && SUPPLIES[leg.id]) { leg.list.unshift(...supplies(...SUPPLIES[leg.id])); leg.items = true; }
  return leg;
};

// a scene the mod holds for both: with the partner thrown out to `town` (a blackout), this one walks out to it and waits, and
// they go back in together
// (both in `town` already: on with the step, or each would stand waiting for the other)
const meets = (town, step) => ({ ...step, want: (ctx, k, s) =>
  (ctx.me[1 - k].pos?.map === ctx.at.by(town).key && s.map !== ctx.at.by(town).key ? onMap(ctx.at.by(town).key) : step.want(ctx, k, s)) });

// the same on the way in to the scene: who is aboard past `deck` while the partner lies in `town` walks all the way out, as the
// ticket check lets nobody board alone after a partner; both in town, they board together
export const fetches = (town, deck, step) => ({ ...step, want: (ctx, k, s) => {
  const me = ctx.me[k], home = ctx.at.by(town).key;
  if (s.map === home) me.fetching = false;
  else if (s.map !== ctx.at.by(deck).key && ctx.me[1 - k].pos?.map === home) me.fetching = true;
  return me.fetching ? onMap(home) : step.want(ctx, k, s);
} });

// and once the ship is due to leave: it does so for both, and only with the partner in the town itself or aboard does the door of the ship
// open for the one still inside. Whoever woke up in the Pokemon Center goes out to the street for it (seen: one asleep at the counter, the
// other at the ship's door for good)
const SHIP = ['SSAnne_Exterior', 'SSAnne_1F_Corridor', 'SSAnne_2F_Corridor', 'SSAnne_CaptainsOffice'];
export const comesOut = (town, step) => {
  const left = (ctx, k) => SHIP.some((n) => ctx.at.by(n).key === ctx.me[1 - k].pos?.map);
  return { ...step, until: (s, k, ctx) => !left(ctx, k) && step.until(s, k, ctx),
    want: (ctx, k, s) => (left(ctx, k) && !SHIP.some((n) => ctx.at.by(n).key === s.map) ? onMap(ctx.at.by(town).key) : step.want(ctx, k, s)) };
};

export function leagueLegs() {
  const before = { avoid: [...GATES, ...CYCLING] }, after = { avoid: CYCLING };
  return [
    stepLeg('vermilion', 'the robbed house and the Underground Path to Vermilion City', [center('CeruleanCity'), go('VermilionCity'), center('VermilionCity')], before),
    stepLeg('ss-anne', 'the S.S. Anne: the rival, the captain gives Cut, the ship leaves', [
      fetches('VermilionCity', 'SSAnne_Exterior', goUnless('SSAnne_CaptainsOffice', F.hm01)),
      meets('VermilionCity', talk('SSAnne_CaptainsOffice', 1, flagged(F.hm01))),
      go('VermilionCity'),
      learn(A, HM.cut, MOVE.cut),
      comesOut('VermilionCity', center('VermilionCity')),
    ], before),
    stepLeg('surge', 'Cut to the gym, the two switches, Lt. Surge', [
      go('VermilionCity_Gym'),
      trash,
      boss('VermilionCity_Gym', 1, flagged(badge(3))),
      center('VermilionCity'),
    ], { ...before, restart: RETRIES }),
    stepLeg('rock-tunnel', 'back to Cerulean, Route 9, Rock Tunnel to Lavender Town', [center('CeruleanCity'), go('LavenderTown'), center('LavenderTown')], before),
    stepLeg('erika', 'the Underground Path to Celadon City, Erika', [
      go('CeladonCity'),
      go('CeladonCity_Gym'),
      boss('CeladonCity_Gym', 7, flagged(badge(4))),
      center('CeladonCity'),
    ], { ...before, restart: RETRIES }),
    stepLeg('hideout-b4f', 'the Game Corner\'s poster and down the Rocket Hideout to the Lift Key', [
      goUnless('CeladonCity_GameCorner', F.lift),
      talk('CeladonCity_GameCorner', 11, (s) => s.has(F.rocketHidden) || s.has(F.lift)),
      examine('CeladonCity_GameCorner', 11, 1, (s) => s.has(F.hideout) || s.has(F.lift)),
      goUnless('RocketHideout_B4F', F.lift),
      talk('RocketHideout_B4F', 3, (s) => !s.has(F.liftKeyHidden) || s.has(F.lift)),
      talk('RocketHideout_B4F', 4, flagged(F.lift)),
    ], before),
    stepLeg('giovanni-hideout', 'the elevator, the two guards of the door, Giovanni, the Silph Scope', [
      // B4F's north-west corner, where the Lift Key lies, is not the part the elevator opens on
      // B1F's way to it is behind a barrier
      ...elevator('RocketHideout_Elevator', [0, 2], 2, 'RocketHideout_B4F', ['RocketHideout_B1F'], (s) => s.x >= 16),
      talk('RocketHideout_B4F', 6, (s) => s.has(TRAINER + GRUNT16) || s.has(F.giovanniHidden)),
      talk('RocketHideout_B4F', 5, (s) => s.has(TRAINER + GRUNT17) || s.has(F.giovanniHidden)),
      // the guards' defeat opens the door only in the game of whoever talked
      ...reenter('RocketHideout_B4F', 17, 13, 'RocketHideout_Elevator', { mat: [2, 5], avoid: ['RocketHideout_B1F'] }).map((step) => only(B, step)),
      boss('RocketHideout_B4F', 1, flagged(F.giovanniHidden)),
      talk('RocketHideout_B4F', 2, flagged(F.silphScopeHidden)),
      ...elevator('RocketHideout_Elevator', [0, 2], 1, 'RocketHideout_B2F', []),
      center('CeladonCity'),
    ], before),
    stepLeg('lavender', 'Pokemon Tower: the rival, the ghost, the Rockets, Mr. Fuji and the Poke Flute', [
      goUnless('PokemonTower_7F', F.fuji, { fights: true }), // the ghost in the way comes back after a run
      talk('PokemonTower_7F', 1, flagged(F.fuji)),
      goUnless('LavenderTown_VolunteerPokemonHouse', F.flute),
      talk('LavenderTown_VolunteerPokemonHouse', 1, flagged(F.flute)),
      center('LavenderTown'),
    ], before),
    stepLeg('snorlax', 'the Poke Flute wakes the Snorlax of Route 12; on to Fuchsia City', [
      // the hardest hitting attacks of the TM Case, over status moves: with Water Gun alone Snorlax's Rest wins
      learn(A, TM.gigaDrain.item, TM.gigaDrain.move),
      learn(B, TM.waterPulse.item, TM.waterPulse.move),
      // through the gate building first: asked for the map alone, the way leaves it again by the north door
      tile('Route12', 14, 69, (s, k, ctx) => s.has(F.snorlax12) || (s.map === ctx.at.by('Route12').key && s.y >= 21)),
      // as at a leader: the partner comes near first, and the one who talks does not take the only spot beside it
      boss('Route12', 5, flagged(F.snorlax12), { fights: true }),
      center('FuchsiaCity'),
    ], before),
    stepLeg('safari', 'the Safari Zone: the Secret House\'s Surf and the Gold Teeth; the warden\'s Strength', [
      goUnless('SafariZone_SecretHouse', F.hm03),
      talk('SafariZone_SecretHouse', 1, flagged(F.hm03)),
      goUnless('SafariZone_West', F.goldTeeth),
      talk('SafariZone_West', 1, flagged(F.goldTeeth)),
      goUnless('FuchsiaCity_WardensHouse', F.hm04),
      talk('FuchsiaCity_WardensHouse', 1, flagged(F.hm04)),
      learn(B, HM.strength, MOVE.strength),
      learn(B, HM.surf, MOVE.surf),
      center('FuchsiaCity'),
    ], before),
    stepLeg('koga', 'Koga', [
      // A's Venusaur has no attack but grass ones and Cut: Strength, which Koga's poison types do not resist
      learn(A, HM.strength, MOVE.strength),
      go('FuchsiaCity_Gym'),
      boss('FuchsiaCity_Gym', 7, flagged(badge(5))),
      center('FuchsiaCity'),
    ], { ...before, restart: RETRIES }),
    stepLeg('tea', 'back to Celadon for the old lady\'s tea', [
      goUnless('CeladonCity_Condominiums_1F', F.tea),
      talk('CeladonCity_Condominiums_1F', 4, flagged(F.tea)),
      center('CeladonCity'),
    ], before),
    stepLeg('saffron', 'past the guard with the tea, into Saffron City', [go('SaffronCity'), center('SaffronCity')], after),
    stepLeg('silph', 'Silph Co.: the Card Key, the rival, Lapras, Giovanni', [
      talk('SilphCo_5F', 8, flagged(F.cardKey)),
      examine('SilphCo_3F', 21, 13, flagged(F.door3f)),
      ...reenter('SilphCo_3F', 21, 13, 'SilphCo_4F'), // a card key door the partner opened
      tile('SilphCo_7F', 2, 4, flagged(F.silphRival)),
      only(A, talk('SilphCo_7F', 2, flagged(F.lapras), { no: true })), // the gift, without a nickname
      learn(A, HM.surf, MOVE.surf, 1),
      // the gift is the story's and waits for the partner: the second player stays in the room, clear of the way to the man
      { until: (s, k, ctx) => k === 0 || ctx.me[0].step >= ctx.me[k].step,
        want: (ctx) => { const key = ctx.at.by('SilphCo_7F').key; return { walk: (t) => t.map === key && t.x === 3 && t.y === 8, id: `beside the gift in ${key}` }; } },
      examine('SilphCo_11F', 6, 17, flagged(F.door11f)),
      ...reenter('SilphCo_11F', 6, 17, 'SilphCo_10F'),
      tile('SilphCo_11F', 6, 15, flagged(F.silphRockets)),
      go('SaffronCity'),
      center('SaffronCity'),
    ], after),
    stepLeg('sabrina', 'Sabrina, through the warp panels', [
      go('SaffronCity_Gym'),
      boss('SaffronCity_Gym', 7, flagged(badge(6))),
      center('SaffronCity'),
    ], { ...after, restart: RETRIES }),
    stepLeg('cinnabar', 'by Diglett\'s Cave, Viridian and Route 21 to Cinnabar Island', [center('ViridianCity'), center('CinnabarIsland')], after),
    stepLeg('mansion', 'the Pokemon Mansion: its switches and the Secret Key', [
      // both go to every switch
      statue('PokemonMansion_3F', 12, 5, true),
      { ...statue('PokemonMansion_B1F', 24, 29, false), grid: MANSION_ON },
      statue('PokemonMansion_B1F', 27, 5, true),
      // a ground item is each player's own (lib/flagpolicy.lua), and the gym's door is locked to whoever has not got theirs
      talk('PokemonMansion_B1F', 6, flagged(F.secretKey)),
      statue('PokemonMansion_B1F', 27, 5, false),
      statue('PokemonMansion_B1F', 24, 29, true),
      { ...go('CinnabarIsland'), grid: MANSION_ON },
      { ...center('CinnabarIsland'), grid: MANSION_ON },
    ], after),
    stepLeg('blaine', 'the Cinnabar gym\'s six rooms and Blaine; no to the trip to One Island', [
      go('CinnabarIsland_Gym'),
      // the rooms' trainers are story scenes in Together mode: the second player follows into each room, whose door must
      // open on their screen too
      boss('CinnabarIsland_Gym', 1, flagged(F.quiz1)),
      boss('CinnabarIsland_Gym', 3, flagged(F.quiz2)),
      boss('CinnabarIsland_Gym', 4, flagged(F.quiz2 + 1)),
      quiz('CinnabarIsland_Gym', 13, 17, F.quiz2 + 2),
      boss('CinnabarIsland_Gym', 6, flagged(F.quiz2 + 3)),
      boss('CinnabarIsland_Gym', 7, flagged(F.quiz2 + 4)),
      boss('CinnabarIsland_Gym', 8, flagged(badge(7))),
      go('CinnabarIsland_PokemonCenter_1F', { no: true }), // Bill asks on the way out
      center('CinnabarIsland'),
    ], { ...after, restart: RETRIES }),
    stepLeg('viridian', 'Viridian\'s gym and Giovanni', [
      center('ViridianCity'),
      go('ViridianCity_Gym'),
      // the first trainer walks down into the only corridor up and stays there until the map is loaded again, the second
      // player to pass shut below him: he is fought first, then out and in, which stands him back at his post
      ...(VANILLA ? [talk('ViridianCity_Gym', 1, (s) => s.has(TRAINER + GYM_CORRIDOR)), go('ViridianCity'), go('ViridianCity_Gym')] : []),
      together('ViridianCity_Gym', 8, flagged(badge(8))),
      boss('ViridianCity_Gym', 8, flagged(badge(8))),
      center('ViridianCity'),
    ], { ...after, restart: RETRIES }),
    stepLeg('route22', 'the rival on Route 22 and the badge guards of Route 23', [go('Route22_NorthEntrance'), go('Route23')], after),
    stepLeg('victory-road', 'Victory Road: the second player pushes its boulders, then to the Indigo Plateau', [
      ...boulders().map(escorted),
      escorted(go('IndigoPlateau_PokemonCenter_1F')),
      go('IndigoPlateau_PokemonCenter_1F'),
      center('IndigoPlateau'),
    ], { ...after, undone: roadShut }),
    // A leg of its own, so that a League run lost is tried again from here and not from the training
    stepLeg('league-prep', 'ready for the League: medicine, the starters and the Lapras trained on Victory Road', [
      // bought first: a wild battle lost in the training halves the money
      ...leagueSupplies(),
      // B's Lapras has nothing that touches a ghost (Agatha): Surf from the bag, as a player getting ready would
      learn(B, HM.surf, MOVE.surf, 1),
      // the gift Lapras is the second of each team: trained at the head of the party until it has Ice Beam (31) and the HP to
      // stand against Lance's dragons (Ice Beam at 40 takes over half of Dragonite's HP), then back behind the starter
      ...(shops ? [train('VictoryRoad_2F', 'IndigoPlateau_PokemonCenter_1F', 72, VR_FLOOR), atHead(SPECIES.lapras, SPECIES.lapras),
        train('VictoryRoad_2F', 'IndigoPlateau_PokemonCenter_1F', 40, VR_FLOOR), atHead(SPECIES.venusaur, SPECIES.blastoise)] : []),
      center('IndigoPlateau'),
    ], { ...after, frames: 60 * 60 * 400 }),
    // the second of each team is what takes the Champion's Charizard, Venusaur and Pidgeot in two hits (Surf, Ice Beam), which no
    // starter does with Strength
    stepLeg('league-lapras', 'the Lapras trained on to stand against the Champion', [
      ...(shops ? [atHead(SPECIES.lapras, SPECIES.lapras), train('VictoryRoad_2F', 'IndigoPlateau_PokemonCenter_1F', 62, VR_FLOOR), atHead(SPECIES.venusaur, SPECIES.blastoise)] : []),
      center('IndigoPlateau'),
    ], { ...after, frames: 60 * 60 * 400 }),
    stepLeg('elite', 'the Elite Four, the Champion and the Hall of Fame', [
      ...backUp(),
      // a run lost starts again here: the one who takes the Champion is trained on first, as a player beaten there would
      ...(shops ? [atHead(SPECIES.lapras, SPECIES.lapras), train('VictoryRoad_2F', 'IndigoPlateau_PokemonCenter_1F', 62, VR_FLOOR)].map(afterLoss) : []),
      ...(shops ? [atHead(SPECIES.venusaur, SPECIES.blastoise)] : []),
      // topped up, and each starts healed
      ...leagueSupplies(),
      center('IndigoPlateau'),
      // the rooms lock behind both (after a loss one trains longer than the other, and the one pulled along would be left with
      // the counter's steps to do from inside)
      ready,
      ...room('Loreleis', F.lorelei),
      ...room('Brunos', F.bruno),
      ...room('Agathas', F.agatha),
      ...room('Lances', F.lance),
      // the starters come out of the four with few PP left and only Normal moves against him: the Lapras goes in first, fresh
      ...(shops ? [atHead(SPECIES.lapras, SPECIES.lapras)] : []),
      // each fights the Champion in their own game: the first to win is already in the Hall of Fame, never free in the room
      through('PokemonLeague_ChampionsRoom', go('PokemonLeague_ChampionsRoom', { until: (s, k, ctx) => [keyOf(ctx, 'PokemonLeague_ChampionsRoom'), keyOf(ctx, 'PokemonLeague_HallOfFame')].includes(s.map) })),
      through('PokemonLeague_HallOfFame', go('PokemonLeague_HallOfFame')),
      // the Hall of Fame's script never gives the controls back: the leg is over once both are in the room
      // (healed from 45% in battle: Hyper Beam takes about half of what these starters have)
    // five long battles with medicine: far over a leg's forty minutes
    ], { ...after, frames: 60 * 60 * 400, restart: RETRIES,
      // one beaten while the pair wins wakes at the Plateau, and the mod brings the other out to them: the League starts over for both
      inside: (ctx, s) => LEAGUE.slice(1).some((n) => keyOf(ctx, n) === s.map),
      items: shops, healAt: 0.45, alternate: true, tell: true, ends: (ctx, s) => s.map === keyOf(ctx, 'PokemonLeague_HallOfFame') }),
  ].map(trained).map(supplied);
}

// after the League: CONTINUE puts both before the house, so each goes in and walks out again, on their own feet
// (not one who won before the other and has walked away from there already: `home`)
export const homeLeg = () => stepLeg('home', 'into the house and out into Pallet Town again', [go('PalletTown_PlayersHouse_1F'), go('PalletTown')]
  .map((step) => ({ ...step, until: (s, k, ctx) => ctx.me[k].home || step.until(s, k, ctx) })));
