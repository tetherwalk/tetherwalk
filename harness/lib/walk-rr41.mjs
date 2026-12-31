// SPDX-License-Identifier: GPL-3.0-or-later

// What the walk (harness/walkthrough.mjs) does differently on Radical Red 4.1: the new game's questions, the mode the two play,
// and the legs, written as differences on FireRed's (harness/lib/walk-route.mjs, walk-league.mjs). No ROM or RAM address here.

import { healing } from './walk-route.mjs';
import { recruit, drill, season } from './walk-catch.mjs';
import { examine, learn, reenter, MOVE, tile, stepLeg, go, boss, only, talk, heal, shopping, onMap, mended, together, CANDY } from './walk-field.mjs';
import { selling, storing, holding, leading, exchanging } from './walk-stock.mjs';
import { elevator, TRAINER } from './walk-league.mjs';
import { ITEM } from './walk-items.mjs';

const A = 0; // the first player

// The walk plays the ordinary story in Easy mode: no randomizer, no custom option but the difficulty
// species ids of the hack: Machop, Makuhita, Timburr (Mt. Moon's by the hour of the day); Shinx and Pachirisu
const FIGHTERS = [66, 335, 585], SHINX = 456, LAPRAS = 131, HARIYAMA = 336;
// Cutiefly and Mienfoo of Route 7, met there at every hour, with what each becomes on its first candy past the wild level
const CUTIEFLY = 959, RIBOMBEE = 960, MIENFOO = 672, MIENSHAO = 673;
// A Pachirisu for the first player and a Shinx for the second, whichever does not matter against Erika: teams with either won about
// one battle in ten there (6 of 61), until each player had a Centiskorch
// (the clock decides which live there: thirty minutes on the grass after 17:00 met twelve Pachirisu and no Shinx, while Iron Moth wants
// the evening. So a whole run starts with its clock in the afternoon, about 15:45: TZ in its environment, which the host reads)
const wires = () => [[PACHIRISU], [SHINX]].flatMap((species, who) => recruit('Route4', 'CeruleanCity_PokemonCenter_1F', species, undefined, { who }));

export const MODE = { flags: ['RR_FLAG_EASY', 'RR_FLAG_HARDCORE', 'RR_FLAG_RESTRICTED'], want: '100', name: 'Easy' };

// The rows to go down to in the menu a new-game question opens (null: not one of those questions). `easy`: the flag is set, so
// the lists are left by their Done. "Simply play?" No; what to customize: Difficulty Options (first), Done (fourth); which
// difficulty: Default, Restricted, Hardcore, Easy, Done
export const newGameDowns = (text, easy) => (/simply play/.test(text) ? 1 : /to customize/.test(text) ? (easy ? 3 : 0)
  : /difficulty option/.test(text) ? (easy ? 4 : 3) : null);

// What the older legs give themselves by memory beyond levels and stats: the walk of Radical Red uses none of it
const MEMORY = ['beaten', 'held', 'boost', 'unbeaten', 'unmark', 'won', 'spotters', 'concedes'];
const byKeys = (leg) => Object.fromEntries(Object.entries(leg).filter(([name]) => !MEMORY.includes(name)));
// training in the grass is pointless with the team's levels given
const TRAINING = /^(train|levels2?)$/;

// The man at the end of Nugget Bridge holds his scene until both are on the road ("Together mode"): a leg of its own takes the
// two past him before either goes on to Route 25
const pastBridge = (ctx, s) => s.map === ctx.at.by('Route24').key && s.y < 15;
const nugget = (bridge) => ({ ...bridge, id: 'nugget', title: 'Nugget Bridge and the man at its end, both past him', ahead: false,
  want: (ctx, k, s) => (pastBridge(ctx, s) ? null : healing(ctx, k, s)
    ?? { walk: (t) => t.map === ctx.at.by('Route24').key && t.y < 15, id: 'past the bridge' }),
  done: (ctx, k, s) => pastBridge(ctx, s) || s.map === ctx.at.cottage.key });

// FireRed's legs to the second badge (walk-route.mjs, legs(true)) as Radical Red is walked: by keys, the team strong once it has one
export function rr41Legs(legs) {
  let strong = false;
  return legs.filter((l) => !TRAINING.test(l.id) || !process.env.WALK_HELP).flatMap((l) => {
    strong ||= l.id === 'rival';
    const leg = { ...byKeys(l), strong };
    // the team of three, by keys: a fighter from Mt. Moon's floor, a live wire from Route 4's grass
    if (l.id === 'moon' && !process.env.WALK_HELP) return [stepLeg('fighter', 'a second Pokemon: a fighter of Mt. Moon', recruit('MtMoon_1F', 'Route4_PokemonCenter_1F', FIGHTERS, { x: 18, y: 33, r: 3 })), leg];
    // (balls first: the seven left from Mt. Moon once broke open one after the other, and the walk went on without any)
    if (l.id === 'north' && !process.env.WALK_HELP) return [stepLeg('wire', 'a third Pokemon: an electric one of Route 4', [shopping('CeruleanCity_Mart', POKE_BALL, 20, 200), ...wires()]), stepLeg('drill', 'all three to level 25 on Route 4', [drill('Route4', 'CeruleanCity_PokemonCenter_1F', 25)], { flee: false, frames: 60 * 60 * 150 }), leg];
    // by keys the team comes out of Brock's gym worn down: both to Pewter's nurse before Route 3, and out of town together,
    // past the scene at its east side that waits for the two
    if (l.id === 'route3' && !process.env.WALK_HELP) return [stepLeg('rest', 'Pewter\'s nurse before Route 3', [heal('PewterCity_PokemonCenter_1F')]), leg];
    return l.id === 'bridge' ? [nugget(leg), leg] : [leg];
  });
}

// WALK_HELP only. Radical Red works the party's stats out again on the way into a battle, and raises its trainers to the team's
// level: level 100 alone helps nothing there. The stats are given to the battle's own copy instead, on the players' side
// (battlers 0 and 2): attack, defense, speed and the special two, after the species word. HP stays as the game has it.
const STAT = 999;
export async function battleStats(e, mons, size) {
  let given = false;
  for (const i of [0, 2]) {
    const at = mons + i * size, mon = await e.rr(at, 12);
    if (!mon.readUInt16LE(0) || mon.readUInt16LE(2) === STAT) continue;
    await e.w32(at, mon.readUInt16LE(0) + STAT * 0x10000);
    for (const o of [4, 8]) await e.w32(at + o, STAT * 0x10001);
    given = true;
  }
  return given;
}

// Lt. Surge's two switches lie under the same two bins every time (FireRed draws them at random), each with a flag of its own:
// the first one pressed opens the first lock, the other one the door
const BINS = { a: { x: 1, y: 10, flag: 0x264 }, b: { x: 9, y: 14, flag: 0x10bd } };
const bin = ({ x, y, flag }) => examine('VermilionCity_Gym', x, y, (s) => s.has(flag));

// the league legs (walk-league.mjs) with their steps changed where Radical Red's story differs; a leg's steps are its `list`
export function rr41League(legs) {
  const steps = (id) => legs.find((l) => l.id === id).list;
  // FireRed's training for the League is its Lapras' and its starters': the threes here are ready by then. Its first player is
  // taught Strength again before Koga, and both a machine's move before the Snorlax, which here would take a move from whoever
  // stands first
  legs = legs.filter((l) => !['league-prep', 'league-lapras'].includes(l.id));
  if (!process.env.WALK_HELP) for (const id of ['snorlax', 'koga']) for (let i = steps(id).length - 1; i >= 0; i--) if (steps(id)[i].teach) steps(id).splice(i, 1);
  steps('surge').splice(1, 1, bin(BINS.a), bin(BINS.b)); // in the place of the bins drawn at random
  // After the seventh badge a trigger in front of Viridian's gym takes both to Cerulean Cave: two Rockets on 1F, then
  // Giovanni with Lance on B1F. Only then does the gym open. The trigger beside it turns back whoever has not been there
  const inCave = (s, k, ctx) => s.map === ctx.at.by('CeruleanCave_1F').key || s.has(0x981);
  steps('viridian').splice(1, 0,
    { ...tile('ViridianCity', 39, 10, inCave), grid: [['ViridianCity', 38, 11, 1, 1, 1]] },
    tile('CeruleanCave_1F', 3, 6, (s) => s.has(0x981)),
    tile('CeruleanCave_B1F', 7, 15, (s) => s.has(0x982)));
  // Victory Road starts with the rival's damage still on the leads, and its two-on-two battles against whole teams are long:
  // to Viridian's nurse first, and more game time than the other legs have
  steps('victory-road').unshift(heal('ViridianCity_PokemonCenter_1F'));
  // the League opens on a Surf lesson for FireRed's Lapras: the second player's team here is another one, and its starter
  // learnt Surf after the Safari Zone
  // (in place: a leg's steps run from the very array it was made with)
  if (!process.env.WALK_HELP) for (let i = steps('elite').length - 1; i >= 0; i--) { if (steps('elite')[i].teach) steps('elite').splice(i, 1); }
  else if (steps('elite')[0].teach) steps('elite').shift();
  legs.find((l) => l.id === 'victory-road').frames = 60 * 60 * 90;
  // May waits in front of the Mansion's door: a story scene, so both walk up to it before one goes in
  // Together: the Mansion's statues are the story's, and answer only with the partner on the same floor, so both walk it
  // Lewis stands on the way to the basement statue and is fought first
  steps('mansion').splice(1, 0, { ...only(A, talk('PokemonMansion_B1F', 2, (s) => s.has(0x5db))), grid: steps('mansion')[1].grid });
  for (const step of steps('mansion')) if (step.both) step.until = step.both;
  steps('mansion').unshift(tile('CinnabarIsland', 8, 4, (s) => s.has(0x998)));
  // The Cinnabar gym's trainers are the story's too: both walk the rooms together (a door the partner opens is drawn on
  // this screen), so FireRed's wait at the entrance and its way out and in again go
  const gym = steps('blaine');
  // (by keys FireRed's own training comes first there, which would shift every place below: this walk trains in `train-blaine`; with
  // candies that training is a step that fights nothing. Seen: left in, it had the fourth room's trainer go unfought, the next door shut)
  const training = gym.findIndex((step) => step.fights || step.candies);
  if (training >= 0) gym.splice(training, 1);
  gym.splice(7, gym.length - 10);
  // Radical Red's quiz machine of the fourth room reads only from the north, where a wall stands: its trainer is talked to,
  // and his own script opens the fifth door (he is no longer beaten along with another room's, gen-pairs' closed pairs)
  gym.splice(4, 1, boss('CinnabarIsland_Gym', 5, (s) => s.has(0x269)));
  for (const step of gym) if (step.both) step.until = step.both;
  return drilled(supplied(sabrinaFirst(legs)));
}

// By keys alone the S.S. Anne is three hard fights with no nurse aboard, and whoever comes out of them worn meets the last
// trainer of the upper corridor alone: all three of each drill on Route 6 before boarding, to the level at which both starters
// have evolved, and start healed
function drilled(legs) {
  if (process.env.WALK_HELP) return legs;
  const anne = legs.find((l) => l.id === 'ss-anne');
  anne.list.splice(anne.list.length - 3, 0, mended(0.85)); // (then Vermilion, Cut taught and the nurse)
  anne.list.unshift(...recruit('Route6', 'VermilionCity_PokemonCenter_1F', FIERY), drill('Route6', 'VermilionCity_PokemonCenter_1F', 36, { count: 3 }), heal('VermilionCity_PokemonCenter_1F'));
  anne.frames = 60 * 60 * 300;
  for (const leg of legs.slice(legs.indexOf(anne), legs.findIndex((l) => l.id === 'erika'))) leg.first ??= BEFORE;
  // (`against` too: it stays after a loss, where `lessons` would put a three of its own in its place). Afterwards the two go to the
  // PC, and the later legs bring what they always did
  const erika = legs.find((l) => l.id === 'erika');
  Object.assign(erika, { first: AGAINST_ERIKA, against: { 417: AGAINST_ERIKA } });
  // Her Electrode explodes the turn it comes in and took both Centiskorch at once, and her Meowscrada's Triple Axel and Flower Trick
  // do far more than the table says: her battle is thought over with both known. And her trainers leave the two worn (a Centiskorch
  // began at 50 of 166 HP): back to the nurse once they are beaten, for from there nobody stands between the door and her
  erika.wary = { blast: true, full: true };
  // (the last of them, east of her, is walked up to: the two could both stand near her with that one not having seen them)
  erika.list.splice(erika.list.length - 2, 0, talk('CeladonCity_Gym', 8, (s) => s.has(TRAINER + 402)), heal(CELADON)); // (then she, and the center)
  erika.list.push(storing(0, CELADON, PC, FIERY), storing(1, CELADON, PC, FIERY));
  // Giovanni's leg starts where the Lift Key lay, worn: back to Celadon's nurse first, and into the elevator from B2F (B1F's
  // own way to it is shut). A loss starts the leg again: by the stairs the way back ends in B4F's part with no way on
  const gio = legs.find((l) => l.id === 'giovanni-hideout');
  // (after the shopping: from B2F the way to Lavender and back would cross B1F, which the elevator's steps keep shut)
  // A team raised by candies has no effort points and stands some ten HP each under a trained one. On paper two that live on Route 7
  // at every hour do more against him than the two Hariyama: a Ribombee for the first player and a Mienshao for the second
  const pair = CANDY ? [...recruit('Route7', CELADON, [CUTIEFLY, RIBOMBEE], undefined, { who: 0 }),
    ...recruit('Route7', CELADON, [MIENFOO, MIENSHAO], undefined, { who: 1 }), drill('Route7', CELADON, 50, { count: 6 })] : [];
  // (she leads: with Venusaur in front one of two teams lost four times running, and won at its second with her there)
  if (CANDY) gio.against = { 348: [[RIBOMBEE, VENUSAUR, LUXRAY], [BLASTOISE, MIENSHAO, LUXRAY]] };
  gio.list.splice(SUPPLIES['giovanni-hideout'].length, 0, heal(CELADON), ...pair, go('RocketHideout_B2F'));
  // the game goes no further than level 50 here: beaten, one can only try again. A team raised by candies stands some twenty HP
  // under a trained one and lost seven times running (a trained one won at its second), so its hours are the limit, not a count
  gio.restart = 20;
  // his two fell one of the pair's together before it has moved, and a player whose three are down watches: the paper must know both
  gio.wary = { apart: true, pack: true };
  gio.frames = 60 * 60 * 600; // the training, the shopping trip, and a long fight at the door with items used in it
  // after one player's loss the other comes out of the hideout too (by the elevator: B4F's part here has no stairs), so
  // that the two go back in together
  gio.regroup = true;
  const deep = (s, ctx) => s.map === ctx.at.by('RocketHideout_Elevator').key || (s.map === ctx.at.by('RocketHideout_B4F').key && s.x >= 16);
  const out = [...elevator('RocketHideout_Elevator', [0, 2], 1, 'RocketHideout_B2F', [])
    .map((step) => ({ ...step, until: (s, k, ctx) => !ctx.out?.[k] || !deep(s, ctx) || step.until(s, k, ctx) })),
    { until: (s, k, ctx) => !ctx.out?.[k] || s.map === ctx.at.by('CeladonCity').key, want: (ctx) => onMap(ctx.at.by('CeladonCity').key) }];
  // Giovanni's six are only a few levels under a team fresh from the hideout and still beat it: all three of each drill on
  // Route 7, next to Celadon, before the shopping
  gio.list.unshift(...out, drill('Route7', CELADON, 50, { count: 3 }));
  // (the two go to the PC afterwards: the later legs bring what they always did, and catch more)
  if (CANDY) gio.list.push(storing(0, CELADON, PC, [RIBOMBEE]), storing(1, CELADON, PC, [MIENSHAO]));
  for (const leg of legs.slice(legs.findIndex((l) => l.id === 'lavender'))) leg.frames = Math.max(leg.frames ?? 0, 60 * 60 * 300);
  // Training before the hard legs, not after a loss: the three in front of each team up to about the leader's level, on the
  // wild ones of a place already open, then the nurse. A leg of its own, so a try of the fight does not train again
  for (const [id, map, town, level, here] of DRILLS) {
    const at = legs.findIndex((l) => l.id === id), leg = legs[at], center = `${town}_PokemonCenter_1F`;
    const train = stepLeg(`train-${id}`, `training before ${id}`, [drill(map, center, level, { count: 3, here }), heal(center)], {});
    legs.splice(at, 0, { ...train, avoid: leg.avoid, walls: leg.walls, strong: leg.strong, frames: 60 * 60 * 600 });
  }
  // (the new one learns from the wild battles of the two only as one of the first three: the wire's place, who has done its part by then)
  legs.find((l) => l.id === 'train-erika').list.unshift(leading(0, CELADON, PC, FIERY, 2), leading(1, CELADON, PC, FIERY, 2));
  return process.env.WALK_HELP ? legs : team(ghosts(legs));
}

const FUCHSIA = 'FuchsiaCity_PokemonCenter_1F', LAVENDER = 'LavenderTown_PokemonCenter_1F', CELADON = 'CeladonCity_PokemonCenter_1F', CERULEAN = 'CeruleanCity_PokemonCenter_1F', CINNABAR = 'CinnabarIsland_PokemonCenter_1F', LAB = 'CinnabarIsland_PokemonLab_Entrance', STONE_GIVEN = [0x966, 0x968], PC = [11, 1]; // (every center has its PC there)
function team(legs) {
  const at = legs.findIndex((l) => l.id === 'again-vermilion'), { avoid, walls } = legs[at], shared = { avoid, walls, frames: 60 * 60 * 600 };
  const leg = (id, title, list, opts = {}) => ({ ...stepLeg(id, title, list, {}), ...shared, ...opts });
  legs.splice(at, 0,
    leg('team-balls', 'Ultra Balls, and Fuchsia\'s nurse, for the Safari Zone', [shopping('FuchsiaCity_Mart', ULTRA_BALL, 14, 800), heal(FUCHSIA)]),
    // what they hold that no one of the team needs pays for the balls and for the TMs; and room is made for the new ones
    leg('team-room', 'sold what is not needed, more balls, and room in both parties', [selling('FuchsiaCity_Mart', SOLD), shopping('FuchsiaCity_Mart', ULTRA_BALL, 25, 800),
      storing(0, FUCHSIA, PC, [SPIRITOMB, ZEBSTRIKA, LUXRAY], TEAM), storing(1, FUCHSIA, PC, [SPIRITOMB], TEAM), heal(FUCHSIA)]),
    // (the Safari Zone's man asks for 500)
    leg('team-money', 'what the first player could not sell the first time', [selling('FuchsiaCity_Mart', SOLD), shopping('FuchsiaCity_Mart', ULTRA_BALL, 25, 800), heal(FUCHSIA)]),
    // (who lives in the grass depends on the hour of the machine's clock: Iron Moth was met from 20:00 on, Iron Hands was not)
    leg('team-moth', 'an Iron Moth each, in the middle of the Safari Zone', [...recruit('SafariZone_Center', FUCHSIA, [IRON_MOTH]), heal(FUCHSIA)]),
    leg('team-wing', 'a Slither Wing each, in the west of the Safari Zone', [storing(0, FUCHSIA, PC, [], TEAM), storing(1, FUCHSIA, PC, [HARIYAMA], TEAM), ...recruit('SafariZone_West', FUCHSIA, [SLITHER_WING]), heal(FUCHSIA)]),
    // the second player's Pachirisu knew nothing but Cut that the pair still needs: Lapras learns it
    leg('team-ape', 'an Annihilape each, out of the Tower', [learn(1, 339, MOVE.cut, 3, LAPRAS), storing(0, FUCHSIA, PC, [], TEAM), storing(1, FUCHSIA, PC, [PACHIRISU], TEAM),
      ...recruit('PokemonTower_6F', LAVENDER, [ANNIHILAPE], null, { here: true }), heal(LAVENDER)]),
    leg('team-train', 'the new ones up to the rest, a Lucky Egg on two of each', [holding(0, LAVENDER, PC, EGGS), holding(1, LAVENDER, PC, EGGS),
      drill('PokemonTower_6F', LAVENDER, 66, { here: true }), heal(LAVENDER)]),
    // past Route 16's Snorlax, with the Poke Flute both have, the man upstairs in the gatehouse gives the stone of a fully evolved starter shown to him: the first of each party
    leg('team-stones', 'a Mega Stone for each starter', [heal(CELADON), boss('Route16', 10, (s) => s.has(0x80), { fights: true }),
      talk('Route16_NorthEntrance_2F', 3, (s, k) => s.has(STONE_GIVEN[k])), heal(CELADON),
      holding(0, CELADON, PC, [[MEGA.get(VENUSAUR)[0], VENUSAUR]]), holding(1, CELADON, PC, [[MEGA.get(BLASTOISE)[0], BLASTOISE]])]));
  // Blaine's sun hurts Talonflame least of all that lives on the way (Route 13, the hours of Iron Moth): 2.2 on paper against him
  // with one in the first player's team, -0.5 without. Trained where the wild ones still give something
  legs.splice(legs.findIndex((l) => l.id === 'again-vermilion') + 1, 0,
    leg('team-bird', 'a Talonflame for the first player, for Blaine', [storing(0, FUCHSIA, PC, [HARIYAMA], TEAM), shopping('FuchsiaCity_Mart', ULTRA_BALL, 20, 800, true), ...recruit('Route13', FUCHSIA, [TALONFLAME], undefined, { who: 0 }), heal(FUCHSIA)]),
    leg('team-school', 'the bird up to the rest, the first player\'s other Lucky Egg on it', [holding(0, FUCHSIA, PC, [[LUCKY_EGG, TALONFLAME]]),
      drill('Route15', FUCHSIA, 71), heal(FUCHSIA)]));
  // the threes that do best on paper against the six met in the battles lost, with the teams as these legs leave them
  legs.find((l) => l.id === 'again-vermilion').first = [[VENUSAUR, HARIYAMA, LAPRAS], [SLITHER_WING, DODRIO, ANNIHILAPE]];
  legs.find((l) => l.id === 'koga').first = [[TALONFLAME, LAPRAS, SLITHER_WING], [BLASTOISE, IRON_MOTH, SLITHER_WING]];
  legs.find((l) => l.id === 'blaine').first = [[TALONFLAME, LAPRAS, SLITHER_WING], [SLITHER_WING, IRON_MOTH, ANNIHILAPE]];
  legs.find((l) => l.id === 'viridian').first = [[LAPRAS, SLITHER_WING, TALONFLAME], [SLITHER_WING, IRON_TREADS, DODRIO]];
  // The last one of Cerulean Cave, 69, has Tapu Lele and Mewtwo under a Psychic Terrain: three losses, and no three of the pair's
  // wins on paper. An Iron Treads each, which lives on that very floor, does (Steel, and Earthquake, Heavy Slam, Knock Off and
  // Wild Charge of its own), and does best against Giovanni too. So the cave's first floor is a leg, then the catch, then the rest
  // (in place: a leg's steps run from the very array it was made with)
  const last = legs.findIndex((l) => l.id === 'viridian'), viridian = legs[last], floor = 'CeruleanCave_B1F';
  const cave = viridian.list.splice(0, viridian.list.findIndex((step) => step.want?.({ at: { by: (key) => ({ key }) } }, 0, { map: '' })?.id === `tile ${floor} 7,15`));
  const same = { avoid: viridian.avoid, walls: viridian.walls, items: true };
  legs.splice(last, 0,
    leg('cave', 'Cerulean Cave, its first floor', [shopping('ViridianCity_Mart', ULTRA_BALL, 20, 800), ...cave],
      { ...same, first: [[LAPRAS, SLITHER_WING, TALONFLAME], [SLITHER_WING, DODRIO, ANNIHILAPE]] }),
    leg('team-treads', 'an Iron Treads each, out of Cerulean Cave', [storing(0, CERULEAN, PC, [ANNIHILAPE], TEAM), storing(1, CERULEAN, PC, [IRON_MOTH], TEAM),
      ...recruit(floor, CERULEAN, [IRON_TREADS], null, { here: true }), heal(CERULEAN)], same),
    leg('team-treads-train', 'the new ones up to the rest', [holding(0, CERULEAN, PC, [[BLACK_BELT, SLITHER_WING], [LUCKY_EGG, IRON_TREADS]]), holding(1, CERULEAN, PC, [[LUCKY_EGG, IRON_TREADS]]),
      leading(0, CERULEAN, PC, IRON_TREADS), leading(1, CERULEAN, PC, IRON_TREADS),
      // (in front: last of six, one of them gained nothing in 1,400 s. And in the mansion, whose wild ones are weak to it: the cave's
      // first floor has fighters, and its way back to a nurse is long)
      drill('PokemonMansion_1F', 'CinnabarIsland_PokemonCenter_1F', 81, { here: true, count: 1 }), heal('CinnabarIsland_PokemonCenter_1F')], same),
    // (they are at the level cap: the eggs have done their part, and Heavy Slam is what they hit with)
    leg('team-coats', 'a Metal Coat for each Iron Treads', [shopping('CinnabarIsland_Mart', ITEM.revive, 12, 400), shopping('CeladonCity_DepartmentStore_4F', METAL_COAT, 1, 3000, false, 3),
      holding(0, CELADON, PC, [[METAL_COAT, IRON_TREADS]]), holding(1, CELADON, PC, [[METAL_COAT, IRON_TREADS]]), heal(CELADON)], same));
  viridian.against = { 69: [[IRON_MOTH, IRON_TREADS, TALONFLAME], [IRON_TREADS, LAPRAS, ANNIHILAPE]] };
  // A Metagross each before the League, out of Victory Road's first floor: on paper what the team lacks against the Champion
  const road = legs.findIndex((l) => l.id === 'victory-road'), train = legs[road - 1], ours = 'ViridianCity_PokemonCenter_1F';
  legs.splice(road, 0,
  // For the Metagross to come: no one of the pair has an Ice attack, and Lance's dragons are four times weak to it. Earthquake
  // from the boy in Saffron who fights for it when told No twice, Ice Punch from the grass of Route 9
  leg('team-tms', 'two TMs for the Metagross to come', [boss('SaffronCity_CopycatsHouse_1F', 4, (s) => s.has(0x98d), { fights: true, no: true }), heal('SaffronCity_PokemonCenter_1F'),
    talk('Route9', 11, (s) => s.has(0x16b)), heal(CERULEAN)], { avoid: train.avoid, walls: train.walls, items: true }),
  // (`road`: the guards of Route 23 let nobody by without the partner, and the catching is one after the other. Trained in the grass the pair
  // has been there already; on candies it has not, so both walk in first)
  leg('team-metagross', 'a Metagross each, out of Victory Road', [...(CANDY ? [together('VictoryRoad_1F'), heal(ours)] : []), shopping('ViridianCity_Mart', ULTRA_BALL, 20, 800), storing(0, ours, PC, [IRON_MOTH], TEAM), storing(1, ours, PC, [DODRIO], TEAM),
    ...recruit('VictoryRoad_1F', ours, [METAGROSS], null, { here: true }), heal(ours)], { avoid: train.avoid, walls: train.walls, items: true }),
  // It comes with one attack of use (Meteor Mash) and some levels under the rest: two TMs, and everybody up to the cap (88). The boy's Earthquake is
  // given to the first player alone
  // (`season`, for levels had by candy: Route 23's wild ones fall to one hit and give two points each, most of them Speed. Without them the
  // pair lost eleven of thirteen to Lorelei)
  leg('team-moves', 'the Metagross taught, and all of them up to the level cap', [tutor(0, TM.earthquake, 89, METAGROSS), ...[0, 1].flatMap((k) => [tutor(k, TM.icePunch, 8, METAGROSS),
    holding(k, ours, PC, [[LUCKY_EGG, METAGROSS]]), leading(k, ours, PC, METAGROSS)]), drill('VictoryRoad_1F', ours, 88, { here: true }), ...(CANDY ? [season('Route23', ours, 450)] : []), heal(ours)], { avoid: train.avoid, walls: train.walls, items: true }),
  // Half of the team held nothing and the foes of the League all do. Koga, spoken to again with one in front that has 150 effort points
  // in Speed, gives a Life Orb; the man of Cinnabar's Lab, once beaten, an Assault Vest for one with 150 in Defense. One each.
  // And four TMs that both have carried for long: the dragons of Lance fall to Draco Meteor, the second player's Lapras had no Water
  // attack, and Annihilape's Ice Punch goes over Cross Chop (it keeps Close Combat, and its only Ghost attack)
  // (raised on candies nobody has 150 in Defense, and the vest is left out: a candy gives none. The Speed for Koga is what Route 23's grass
  // gives, and the second player's Blastoise is full without it. The leg ends on Cinnabar all the same: from Fuchsia the way on would lead
  // through the boulders of the Seafoam Islands)
  leg('team-holds', 'a Life Orb and an Assault Vest each', [tutor(0, TM.dracoMeteor, 369, LAPRAS), tutor(1, TM.dracoMeteor, 369, LAPRAS), tutor(1, TM.surf, MOVE.surf, LAPRAS),
    tutor(0, TM.fireBlast, 126, TALONFLAME), tutor(1, TM.icePunch, 8, ANNIHILAPE, 238), ...(CANDY ? [leading(0, FUCHSIA, PC, TALONFLAME), leading(1, FUCHSIA, PC, ANNIHILAPE), talk('FuchsiaCity_Gym', 7, (s) => s.has(0x964)),
    ...[0, 1].map((k) => holding(k, FUCHSIA, PC, [[LIFE_ORB, SLITHER_WING]])), shopping('FuchsiaCity_Mart', ITEM.revive, 15, 400), heal(CINNABAR)] : [leading(0, FUCHSIA, PC, TALONFLAME), leading(1, FUCHSIA, PC, BLASTOISE), talk('FuchsiaCity_Gym', 7, (s) => s.has(0x964)),
    ...[0, 1].map((k) => holding(k, FUCHSIA, PC, [[LIFE_ORB, SLITHER_WING]])), shopping('FuchsiaCity_Mart', ITEM.revive, 15, 400), heal(FUCHSIA), boss(LAB, 3, (s) => s.has(0x96d), { fights: true }), ...[0, 1].map((k) => leading(k, CINNABAR, PC, LAPRAS)), heal(CINNABAR), talk(LAB, 3, (s) => s.has(0x96e)),
    ...[0, 1].map((k) => holding(k, CINNABAR, PC, [[ASSAULT_VEST, LAPRAS]])), heal(CINNABAR)])], { avoid: [...train.avoid, 'SeafoamIslands_1F'], walls: train.walls, items: true }));
  legs.find((l) => l.id === 'team-holds').first = [[SLITHER_WING, IRON_TREADS, TALONFLAME], [ANNIHILAPE, LAPRAS, SLITHER_WING]];
  // (his team plays in the rain; the pair's usual threes lost to it once)
  legs.find((l) => l.id === 'team-tms').against = { 25: [[SLITHER_WING, TALONFLAME, VENUSAUR], [IRON_TREADS, LAPRAS, ANNIHILAPE]] };
  // Its Mega Stone lies on Victory Road's second floor, on the way out once the last boulder is in place (the three last
  // steps are the way to the Plateau); held once there
  const way = legs.find((l) => l.id === 'victory-road').list;
  way.splice(way.length - 3, 0, talk('VictoryRoad_2F', 7, (s) => s.has(0x1ac)));
  way.push(...[0, 1].map((k) => holding(k, 'IndigoPlateau_PokemonCenter_1F', [17, 9], [[MEGA.get(METAGROSS)[0], METAGROSS]])));
  // Each member of the League has one of two teams, not known before: the threes that do best on paper against both, items used,
  // with the foes hitting 1.3 to 2.5 times as hard as counted (every loss so far came out as one from 1.7 on), and no two in a three
  // that Mega Evolve. Lance's and the Champion's by playing each battle 120 times with chance in it (rolls, critical hits, foes that
  // make themselves stronger): 86 and 95 of 100 against 75 and 67 for the threes that led before; 100 and 98 against 70 and 90.
  // Lance's again, with the Stealth Rock both his teams lay on the first turn counted for each that comes in after it: Talonflame
  // loses half of itself to it, and the three that led with it fell from 80 of 100 to 37 and 66 (against his two teams, 240 battles
  // each); these win 74 and 60
  // Lorelei's second team plays in the rain, the first in the hail
  // (there her Glaceon goes twice as fast and fells a Metagross that leads)
  const lorelei = [[SLITHER_WING, LAPRAS, METAGROSS], [SLITHER_WING, IRON_TREADS, METAGROSS]], rain = [[VENUSAUR, LAPRAS, SLITHER_WING], [METAGROSS, LAPRAS, ANNIHILAPE]];
  const bruno = [[TALONFLAME, LAPRAS, METAGROSS], [ANNIHILAPE, SLITHER_WING, METAGROSS]], agatha = [[IRON_TREADS, TALONFLAME, METAGROSS], [LAPRAS, SLITHER_WING, METAGROSS]];
  const lance = [[LAPRAS, SLITHER_WING, METAGROSS], [SLITHER_WING, LAPRAS, METAGROSS]], champion = [[METAGROSS, IRON_TREADS, TALONFLAME], [SLITHER_WING, LAPRAS, METAGROSS]];
  // (by their rooms too: 1.75 to 1.79)
  // stones, coats and the eggs that teach no more at the cap: what they fetch buys the medicine of more than one try
  if (CANDY) legs.find((l) => l.id === 'elite').list.unshift(evened());
  legs.find((l) => l.id === 'elite').list.unshift(selling('IndigoPlateau_PokemonCenter_1F', SPARE));
  // The Champion is fought alone with the six in the party's order, and whoever trained last stood in front. The first player's
  // Metagross there wins 91 of 100 on paper against Talonflame's 78 (70 against 48 with the foes hitting a quarter harder); for the
  // second player no order stands out
  legs.find((l) => l.id === 'elite').list.unshift(leading(0, 'IndigoPlateau_PokemonCenter_1F', [17, 9], METAGROSS));
  // Lance's door leads straight to the Champion, whom each fights alone with all six: seen, both walked in seconds after Lance with
  // two of the six at a third of their HP, and on paper that is the difference between 75 and 28 of 100. Whole first, as a person would
  const five = legs.find((l) => l.id === 'elite').list;
  five.splice(five.length - 2, 0, mended(0.85)); // (the two last steps are his room and the Hall of Fame)
  // Iron Treads goes before both Eternatus and Miraidon there, and its Earthquake leaves them with 60 to 80 HP of 347 and 9 to 30 of
  // 281: with Slither Wing's Life Orb it fells either. The two change what they hold in Lance's room, by the START menu, and back at
  // the Plateau after a loss: the four before the Champion were weighed, and won, with the Life Orb on Slither Wing
  // (then through the door together: seen, one went in while the other was still at its menus, and the battle came out as one for the pair)
  five.splice(five.length - 2, 0, ...[0, 1].map((k) => exchanging(k, 'PokemonLeague_LancesRoom', [6, 9], LIFE_ORB, IRON_TREADS, SLITHER_WING, ITEM.revive)), abreast(five));
  five.unshift(...[0, 1].map((k) => exchanging(k, 'IndigoPlateau_PokemonCenter_1F', [17, 9], LIFE_ORB, SLITHER_WING, IRON_TREADS, ITEM.revive)));
  // Pheromosa's three kicks are worth 120 where the table says 20: a Venusaur was sent out against them
  legs.find((l) => l.id === 'elite').wary = { full: true };
  legs.find((l) => l.id === 'elite').restart = 40; // a lost League is lived, as people do: the hours below are the limit
  legs.find((l) => l.id === 'elite').frames = 60 * 60 * 60 * 30; // every loss starts the five battles over: hours, as for people
  legs.find((l) => l.id === 'elite').against = { 77: lorelei, 78: rain, 80: bruno, 81: bruno, 83: agatha, 84: agatha, 86: lance, 87: lance, 438: champion, 439: champion, 440: champion,
    1.75: rain, 1.76: bruno, 1.77: agatha, 1.78: lance, 1.79: champion };
  return legs;
}

// Stands still until the partner has come to this same step of `list`
export function abreast(list) {
  const step = { abreast: true, want: () => null, until: (s, k, ctx) => (ctx.me[1 - k].step ?? 0) >= list.indexOf(step) };
  return step;
}

const SPIRITOMB = 495, LUXRAY = 458, ZEBSTRIKA = 1275;
const POKE_BALL = 4, GREAT_BALL = 3, ULTRA_BALL = 2, WISH_PIECE = 641, BIG_NUGGET = 115, IRON_HANDS = 1262, IRON_MOTH = 1247, SLITHER_WING = 1255, ANNIHILAPE = 937, TALONFLAME = 771, PACHIRISU = 470, VENUSAUR = 3, BLASTOISE = 9, DODRIO = 1277, IRON_TREADS = 1258, METAGROSS = 400, BLACK_BELT = 207, METAL_COAT = 199;
// Sizzlipede of Route 6 (three in ten there, at every hour) and the Centiskorch it becomes at 28: Fire and Bug, so nearly all that Erika's
// five have barely scratches it, and the only Fire attack the pair gets before her. Until her the threes stay those of before
const SIZZLIPEDE = 1142, CENTISKORCH = 1143, FIERY = [SIZZLIPEDE, CENTISKORCH];
const GROWN = [66, 67, 68, 335, HARIYAMA, 585, 586, 587], WIRES = [SHINX, 457, 458, PACHIRISU];
const BEFORE = [[1, 2, 3, ...GROWN, ...WIRES], [7, 8, 9, ...GROWN, ...WIRES]], AGAINST_ERIKA = [[CENTISKORCH, 3, ...GROWN], [CENTISKORCH, 9, ...GROWN]];
// those that Mega Evolve: species -> its stone, and the species it becomes
// Once the Champion has fallen to one of the two, the cap of 88 goes and the League's foes come three levels under the pair's best. The
// one that leads takes the experience: with it at 100 the foes stood at 97 and four of the six still at 88 to 90. After a loss all six go up
// to the best of the pair's twelve; under the cap all are at it and nothing is asked. With candies only: a way back down to Victory
// Road's wild ones from the Plateau was not tried, and without candies the gap stays
export const evened = (count = 6) => {
  const best = (ctx) => Math.max(0, ...ctx.me.map((m) => m.best ?? 0));
  const step = { heal: false, candies: { count, to: best }, want: () => null,
    until: (s, k, ctx) => {
      const me = ctx.me[k], levels = s.party?.slice(0, count).map((m) => m.level) ?? [];
      if (levels.length) me.best = Math.max(...levels);
      return !me.losses || me.fed === step || (!!levels.length && levels.every((l) => l >= best(ctx)));
    } };
  return step;
};
// The move that makes its user stronger learned by level (Blastoise's Shell Smash, at 82), and the attacks it goes beside. Alone against the
// Champion one turn of it is worth two of anybody's attacks: his team calls back whoever would fall, and meets a doubled Special Attack
// (under both numbers: in the battle where it reaches the level the party already holds its Mega form)
export const RAISE = new Map([BLASTOISE, 872].map((species) => [species, { move: 452, keep: [MOVE.surf, 58] }]));
export const MEGA = new Map([[VENUSAUR, [533, 869]], [BLASTOISE, [536, 872]], [METAGROSS, [570, 906]]]);
const TM = { icePunch: 426, earthquake: 314, dracoMeteor: 444, surf: 341, fireBlast: 326 }, LIFE_ORB = 678, ASSAULT_VEST = 711;
// `learn` for a move another of the party knows already: over once that `species` itself has it. `over`: the move it gives up,
// where the weakest is not the one to lose
const tutor = (who, item, move, species, over = null) => ({ ...learn(who, item, move, 0, species), teach: { item, move, slot: 0, species, over },
  until: (s, k, ctx) => k !== who || !!ctx.me[k].party?.[(s.party ?? []).findIndex((m) => m.species === species)]?.includes(move) });
// the team these legs build: what a full party never leaves in a box to make room (`storing`)
const TEAM = [VENUSAUR, BLASTOISE, LAPRAS, IRON_MOTH, SLITHER_WING, ANNIHILAPE, TALONFLAME, IRON_TREADS, METAGROSS];
const LUCKY_EGG = 197, EGGS = [[LUCKY_EGG, IRON_MOTH], [LUCKY_EGG, SLITHER_WING]];
const SOLD = [WISH_PIECE, BIG_NUGGET]; // no one of the team needs them
const SPARE = [99, 94, 93, 55, 224, 194, LUCKY_EGG]; // Shiny, Moon and Sun Stones, Dream Patch, Thick Club, Smoke Ball
function ghosts(legs) {
  const at = legs.findIndex((l) => l.id === 'sabrina'), sabrina = legs[at], train = legs[at - 1];
  const center = 'LavenderTown_PokemonCenter_1F', ghostTower = 'PokemonTower_6F';
  sabrina.first = [[LUXRAY, VENUSAUR, ZEBSTRIKA], [LUXRAY, BLASTOISE, HARIYAMA, DODRIO]]; // (a Hariyama in front falls to one Expanding Force)
  sabrina.restart = 25; // at the level cap the battle is close: a run lost it eight times in a row with the team another won with
  const shared = { avoid: train.avoid, walls: train.walls, strong: train.strong, frames: 60 * 60 * 600 };
  legs.splice(at, 0,
    { ...stepLeg('ghost', 'a Spiritomb each out of the Tower, for Sabrina',
      [shopping('LavenderTown_Mart', GREAT_BALL, 10, 600), ...recruit(ghostTower, center, [SPIRITOMB], null, { here: true }), heal(center)], {}), ...shared },
    { ...stepLeg('train-ghost', 'the Spiritombs up to the rest', [drill(ghostTower, center, 62, { here: true }), heal(center)], {}), ...shared });
  return legs;
}

// leg -> where its training is, the town whose nurse serves it, the level, and whether the wild ones come out of any floor
const DRILLS = [
  // Erika's five double hits won four times running against a front of 45 and two of 42; 47 is the level cap there
  ['erika', 'Route7', 'CeladonCity', 47, false],
  ['silph', 'PokemonTower_6F', 'LavenderTown', 59, true],
  // (past the cap the training ends by itself: `drill`)
  ['sabrina', 'PokemonTower_6F', 'LavenderTown', 65, true],
  ['koga', 'Route15', 'FuchsiaCity', 68, false],
  ['blaine', 'PokemonMansion_1F', 'CinnabarIsland', 76, true],
  ['viridian', 'PokemonMansion_1F', 'CinnabarIsland', 81, true],
  ['victory-road', 'VictoryRoad_1F', 'ViridianCity', 85, true],
];

// By keys alone healing items are bought in town before a hard fight and used from there on, in battle and between battles:
// the leg -> what is bought before it, so many of each kept in the bag as the money pays for, at Radical Red's own price (its
// potions cost less than FireRed's). Hyper Potions are sold from the Marsh Badge on, so Super ones before Sabrina.
const SUPPLIES = {
  'ss-anne': [['VermilionCity_Mart', ITEM.superPotion, 12, 150]],
  erika: [['LavenderTown_Mart', ITEM.superPotion, 20, 150]],
  // (more for Giovanni: with 20 and 6 both tries that reached him were lost, the last with two of his six nearly down)
  // (with candies, balls first: two more are caught before him)
  'giovanni-hideout': [...(CANDY ? [['LavenderTown_Mart', GREAT_BALL, 6, 600, true]] : []), ['LavenderTown_Mart', ITEM.superPotion, 35, 150], ['LavenderTown_Mart', ITEM.revive, 15, 400]],
  lavender: [['LavenderTown_Mart', ITEM.superPotion, 20, 150], ['LavenderTown_Mart', ITEM.revive, 6, 400]],
  sabrina: [['SaffronCity_Mart', ITEM.superPotion, 30, 150], ['SaffronCity_Mart', ITEM.revive, 8, 400], ['SaffronCity_Mart', ITEM.fullHeal, 10, 600, true]],
  snorlax: [['SaffronCity_Mart', ITEM.hyperPotion, 20, 300], ['SaffronCity_Mart', ITEM.revive, 6, 400]],
  koga: [['FuchsiaCity_Mart', ITEM.hyperPotion, 30, 300], ['FuchsiaCity_Mart', ITEM.revive, 8, 400], ['FuchsiaCity_Mart', ITEM.fullHeal, 10, 600, true]],
  blaine: [['CinnabarIsland_Mart', ITEM.hyperPotion, 30, 300], ['CinnabarIsland_Mart', ITEM.revive, 8, 400], ['CinnabarIsland_Mart', ITEM.fullHeal, 10, 600, true]],
  viridian: [['ViridianCity_Mart', ITEM.hyperPotion, 30, 300], ['ViridianCity_Mart', ITEM.revive, 10, 400], ['ViridianCity_Mart', ITEM.fullHeal, 10, 600, true]],
  'victory-road': [['ViridianCity_Mart', ITEM.hyperPotion, 40, 300], ['ViridianCity_Mart', ITEM.revive, 10, 400], ['ViridianCity_Mart', ITEM.fullHeal, 10, 600, true]],
  // (Revives first: with ten each the pair stood before Lance without one, and Full Restores to spare)
  elite: [['IndigoPlateau_PokemonCenter_1F', ITEM.revive, 60, 400], ['IndigoPlateau_PokemonCenter_1F', ITEM.fullRestore, 20, 500]],
};
function supplied(legs) {
  if (process.env.WALK_HELP) return legs;
  const first = legs.findIndex((l) => SUPPLIES[l.id]);
  for (const leg of legs.slice(first)) {
    if (SUPPLIES[leg.id]) leg.list.unshift(...SUPPLIES[leg.id].map((wanted) => shopping(...wanted)));
    leg.items = true;
  }
  return legs;
}

// Route 12 turns back whoever has no badge from Erika AND Sabrina: Saffron (tea, Silph, her gym) comes before the Snorlax,
// the Safari Zone and Koga. So Silph's Lapras is had before the Safari Zone's Surf, and learns it there, from the third
// slot: Radical Red's second one is an Egg by then
function sabrinaFirst(legs) {
  const by = (id) => legs.find((l) => l.id === id);
  const silph = by('silph'), safari = by('safari'), later = ['snorlax', 'safari', 'koga'].map(by);
  // Route 12's trainer 285 has a leader's team (Boomburst, Roar, snow); the threes the walk chose after losing to it once, which won
  by('snorlax').first = [[LAPRAS, VENUSAUR, HARIYAMA], [LAPRAS, BLASTOISE, DODRIO]];
  // Silph's rival leads with Staraptor and Kingambit, which one Fighting hit knocks out: the first player's Hariyama goes in
  // front, the second's starter stays there for the bird
  silph.first = [HARIYAMA];
  const at = silph.list.findIndex((s) => s.teach);
  silph.list.splice(at, 1);
  // Giovanni's scene brings the partner into his room, so its card key door has to be open in both games by then: the one
  // whose partner opened it goes out by 7F's pad (10F is behind that door), and each waits for the other to have it open
  const re = silph.list.length - 5; // the two steps of 11F's way out and in again, before the tile, the city and the nurse
  silph.list.splice(re, 2, ...reenter('SilphCo_11F', 6, 17, 'SilphCo_7F'),
    { until: (s, k, ctx) => (ctx.base ?? 0) + ctx.me[1 - k].step >= re + 2, want: () => null });
  // the first player, HM03: the Lapras stands third with the memory help, further down a team caught by keys
  safari.list.splice(-1, 0, process.env.WALK_HELP ? learn(0, 341, MOVE.surf, 2) : learn(0, 341, MOVE.surf, 0, LAPRAS));
  // Fuchsia's gym turns back whoever has not beaten Brock, Misty and Surge a second time: the trigger before its door
  // is kept off until then, on the way to the nurse too
  const shut = [['FuchsiaCity', 9, 33]];
  by('snorlax').walls = safari.walls = shut;
  const again = [['PewterCity_Gym', 1, 0x959], ['CeruleanCity_Gym', 3, 0x932], ['VermilionCity_Gym', 1, 0x934]];
  // one leg each, the way between them is long; both cut (Blastoise cannot: Lapras does), as they rarely come to Route 2's
  // tree together. By species: the third of the party is a Luxray in some runs, and it cannot learn it
  const talks = again.map(([gym, lid, flag]) => ({ ...stepLeg(`again-${gym.split('City')[0].toLowerCase()}`, `${gym}: its leader again, for Koga's gym`,
    [process.env.WALK_HELP ? learn(1, 339, MOVE.cut, 2) : learn(1, 339, MOVE.cut, 0, LAPRAS), go(gym), boss(gym, lid, (s) => s.has(flag))], {}), walls: shut }));
  // Brock's second six are eased by no three: a team raised by candies, five levels over them, lost to them seventeen times running, and
  // a trained one of the same levels beats them at the first. The difference is the effort points, so they are had here
  if (CANDY) { talks[0].frames = 60 * 60 * 420; talks[0].list.splice(1, 0, season('Route15', 'FuchsiaCity_PokemonCenter_1F', 300), heal('FuchsiaCity_PokemonCenter_1F')); }
  later.splice(later.indexOf(by('koga')), 0, ...talks);
  for (const leg of later) leg.avoid = silph.avoid; // Saffron's gates are open by then, the way out of it goes through one
  by('cinnabar').avoid = [...silph.avoid, 'SeafoamIslands_1F']; // its currents throw a surfer back: by Route 21
  by('mansion').walls = [['PokemonMansion_2F', 9, 14]]; // stairs to 3F's shut-off west side, walked up and down for ever
  const rest = legs.filter((l) => !later.includes(l));
  rest.splice(rest.findIndex((l) => l.id === 'sabrina') + 1, 0, ...later);
  return rest;
}
