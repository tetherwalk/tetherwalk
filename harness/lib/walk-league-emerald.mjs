// SPDX-License-Identifier: GPL-3.0-or-later

// Emerald's walk from Wattson to the League (harness/walkthrough-emerald.mjs): the legs, and what they need of their own.
// Everything goes by keys. With WALK_HELP=1 the one help by memory is the party's level and stats (printed as HELP);
// without it the walk writes nothing. Flags, vars, map and object numbers are the story's own (pret, reference only).
import { teach, partyMoves, ORDER } from './walk-menus.mjs';
import { sym } from './addr.mjs';
import { iceWay } from './walk-ice.mjs';
import { moveTable } from './walk-team.mjs';
import { partyMon } from './game.mjs';

export const FLAGS = { archie: 0xCF, chimney: 0x8B, badge4: 0x86A, goggles: 0xDD, badge5: 0x86B, surf: 0x7A, badge6: 0x86C,
  scope: 0x11D, smash: 0x6B, strength: 0x6A, badge7: 0x86D, badge8: 0x86E, clear: 0x864,
  orb: 0xD4, groudon: 0x6F, harbor: 0x61, kyogre: 0x81, space: 0x75, dive: 0x7B, waterfall: 0x138, drake: 0x4FE };
export const VARS = { METEOR: 0x40BF, INSTITUTE: 0x40B3, SLATEPORT: 0x4058, HARBOR: 0x40A0, SOOT: 0x405E, JAGGED: 0x40C8 };
export const HM_FLAGS = { cut: 0x867, smash: 0x869, strength: 0x86A, surf: 0x86B, dive: 0x86D, waterfall: 0x86E };
const MUDKIPS = [283, 284, 285];
export const STRENGTH_ON = 0x889; // set while boulders give way on this map
export const MOVES = { cut: 15, surf: 57, strength: 70, smash: 249, dive: 291, waterfall: 127 };
export const SPECIES = { marill: 183 };
export const NURSES = ['5.4', '4.5', '6.4', '12.2', '13.6', '7.0', '14.3', '15.2', '16.10', '16.12'];
export const HELP = process.env.WALK_HELP === '1';
const LAYOUTS = { '0.46': 319, '24.79': 433, '24.80': 434, '24.81': 435, '24.82': 436, '24.84': 437, '24.85': 438 };
// Dives whose other end a map's script sets, not a connection (pret): from a map, by diving (on deep water) or surfacing
export const DIVE_WARPS = { '0.7': { dive: ['24.5', 9, 6] }, '24.5': { emerge: ['0.7', 29, 53] },
  '24.27': { dive: ['24.26', 6, 5] }, '24.26': { emerge: ['24.27', 10, 17] } };
// set when Matt is beaten: the grunts leave Lilycove
const FLAG_AQUA_GONE = 0x354;

// Level, stats and the experience that goes with the level; species, moves, PP and damage taken stay as the game has them. The
// experience must follow: under its level's first point the bar after a won battle takes minutes, and a recount of the stats
// goes back to the old level (pret's layout: the box data's substructures, XOR-ed with personality ^ trainer id)
const LEVEL = Number(process.env.WALK_HELP_LEVEL ?? 50);
const SPECIES_BYTES = 28, GROWTH_RATE = 19;
async function experience(e, at) {
  const box = await e.rr(at, 80), pid = box.readUInt32LE(0), key = (pid ^ box.readUInt32LE(4)) >>> 0;
  const data = Buffer.alloc(48);
  for (let i = 0; i < 48; i += 4) data.writeUInt32LE((box.readUInt32LE(32 + i) ^ key) >>> 0, i);
  const growth = 12 * ORDER[pid % 24].indexOf('G'), species = data.readUInt16LE(growth);
  const rate = await e.r8(sym('gSpeciesInfo') + species * SPECIES_BYTES + GROWTH_RATE);
  const least = await e.r32(sym('gExperienceTables') + (rate * 101 + LEVEL) * 4);
  if (data.readUInt32LE(growth + 4) >= least) return false;
  data.writeUInt32LE(least, growth + 4);
  let sum = 0;
  for (let i = 0; i < 48; i += 2) sum = (sum + data.readUInt16LE(i)) & 0xffff;
  await e.w16(at + 28, sum);
  for (let i = 0; i < 48; i += 4) await e.w32(at + 32 + i, (data.readUInt32LE(i) ^ key) >>> 0);
  return true;
}
export async function boost(e, party, count) {
  let raised = false;
  for (let slot = 0; slot < count; slot++) {
    const at = party + 100 * slot, b = await e.rr(at + 84, 16), level = b[0];
    if (!level) continue;
    if (level <= LEVEL && await experience(e, at)) raised = true;
    if (level >= LEVEL) continue;
    const up = (v) => Math.round((v * LEVEL) / level);
    const hp = b.readUInt16LE(2), max = b.readUInt16LE(4);
    await e.w8(at + 84, LEVEL);
    await e.w16(at + 86, Math.round((hp * up(max)) / max));
    for (let o = 88; o < 100; o += 2) await e.w16(at + o, up(b.readUInt16LE(o - 84)));
    raised = true;
  }
  return raised;
}

// By keys alone both train before what is strong: { leg: [map with grass, level of the first Pokemon] }. Levels of the
// leaders: pret's trainer parties (reference)
export const TRAIN = {
  meteor: ['0.32', 22], // Route 117, by Mauville: Meteor Falls and Maxie ahead
  // no ground for Flannery: the only grass near Lavaridge is below Route 112's one-way ledges, and the cable car back up is a
  // story moment to the mod, held for a player alone. A player who loses to her tries again from Lavaridge
  togym: ['0.27', 34], // still there: Norman's grass nearby is far weaker
  winona: ['0.34', 46], // Route 119, by Fortree (lost with the leads at 40 to 42)
  tate: ['0.36', 44], // Route 121
  // Victory Road's first floor, under its upper way out: wild ones at 36 to 44, the League's nurse next door. A cave has
  // no grass, so the steps are taken inside a box of floor
  // (lost at Glacia from 60 and from 66, where Walrein outlived a Leaf Blade and two of its Ice Beams felled the Sceptile:
  // at 75 the Leaf Blade takes it down in one and the Sceptile stands two)
  sidney: ['24.43', 75, { x: 35, y: 18, r: 2 }],
};
// where the losers at the League train on
const VICTORY_ROAD = TRAIN.sidney;
// what is bought at the League's counter before the Elite Four: [item, how many the bag should hold] (Revive, Hyper
// Potion, Full Heal). Revives first, as far as the money goes: a player whose three all fall blacks out alone. A Hyper
// Potion fills any HP the walk's team has, at less than half a Full Restore's price; a Full Heal takes what a room left
// behind (a burn halves the physical attacks of every room after it)
const STOCK = [[24, 8], [23, 6], [21, 18]];
// and at a town's mart before its leader: [mart, what the bag should hold] (Hyper Potion, Revive)
const MARTS = { institute: ['10.7', [[22, 10]]], mauvilleback: ['10.7', [[22, 10]]], winona: ['12.4', [[21, 5], [24, 2]]], tate: ['14.5', [[21, 8], [24, 3]]], juan: ['15.4', [[21, 8], [24, 3]]] };
const grind = (onMap, s, [map, , box]) => (s.map === map ? { id: `grass:${map}`, grind: map, box } : onMap(map));

// tiles of the static maps the finder has to see otherwise
export function patchMaps(world) {
  // long grass (Routes 119 and 120) holds wild Pokemon too: without it a level to train for there has no ground
  world.rules = { ...world.rules, grass: [...new Set([...world.rules.grass, 0x03])] };
  // Route 131 with Sky Pillar on it, and Sky Pillar's floors before its second visit (no crack to fall through): the layouts
  // their scripts put in place (pret's layout ids)
  for (const [key, id] of Object.entries(LAYOUTS)) world.relayout(key, sym('gMapLayouts'), id);
  // Sky Pillar's door is shut in the ROM and opened by Wallace's scene: walked into like any door
  const out = world.maps.get('24.78'), door = 5 * out.w + 14;
  out.beh[door] = world.rules.door;
  // Sky Pillar's cracked floors drop whoever walks on one to the same tile of the floor below (0xD2): the way up crosses
  // one on the fourth floor, on purpose. A step warp there, landing on an entry no route can take back
  for (const [from, to] of [['24.80', '24.79'], ['24.82', '24.81'], ['24.84', '24.82']]) {
    const m = world.maps.get(from), below = world.maps.get(to);
    for (let i = 0; i < m.w * m.h; i++) {
      if (m.beh[i] !== 0xd2) continue;
      const x = i % m.w, y = Math.floor(i / m.w), warpId = below.warps.push({ x, y, warpId: 0, dest: '127.127' }) - 1;
      m.warps.push({ x, y, warpId, dest: to });
      m.beh[i] = world.rules.stepWarps[0];
    }
  }
  // the Elite Four's and the Champion's far doors are shut in the ROM's layout and open once the room is won
  for (let i = 0; i < 5; i++) { const m = world.maps.get(`16.${i}`), at = 2 * m.w + 6; m.col[at] = 0; m.beh[at] = world.rules.door; }
  // muddy slopes (behavior 0xD0) throw back whoever has no Mach Bike and bumpy slopes (0xD1) stop whoever has no Acro Bike:
  // the walk has neither. Route 119 has a way round, and Mt. Chimney is reached by the cable car, ridden by its own legs
  for (const m of world.maps.values()) for (let i = 0; i < m.w * m.h; i++) if (m.beh[i] === 0xd0 || m.beh[i] === 0xd1) m.col[i] = 1;
  const wall = (key, list) => { const m = world.maps.get(key); for (const [x, y] of list) m.col[y * m.w + x] = 1; };
  // Route 111: the sandstorm pushes back a walker without the Go-Goggles (the desert is not on the way anyway)
  wall('0.26', [[11, 61], [12, 61], [13, 61], [14, 61], [12, 44], [13, 43], [14, 42], [16, 40], [17, 39], [18, 38]]);
  // Petalburg Gym: the door out of a room is shut in the ROM's layout and opens once the room's trainer is beaten
  const gym = world.maps.get('8.1');
  for (const w of gym.warps) if (w.dest === '8.1' && w.y % 13 === 1) { const i = w.y * gym.w + w.x; gym.col[i] = 0; gym.beh[i] = 0x8D; }
}

// Petalburg's rooms, Fortree's gates, Mossdeep's belts and Sootopolis' ice: one route leads through, each walks it on its own
const ALONE = ['8.1', '12.1', '14.0', '15.0'];

// The two keep together on the way: the guest comes after a host left behind, the host waits (for a while) for a guest
// `errand`: on its way to a nurse, or to its training ground while the partner does not train
export function together(ctx, k, s, want, errand = false) {
  const me = ctx.me[k], mate = ctx.me[1 - k].pos;
  // Petalburg Gym's rooms are one map joined by doors: the leg's one route brings them together. On Sootopolis' ice each
  // tile is stepped once: no waiting and no following
  if (ALONE.includes(s.map)) return want;
  if (!want || !mate || mate.map !== s.map || mate.x === undefined) { me.waited = 0; return want; }
  // nobody turns back from a counter (nurse or clerk) or an errand for a partner across the room: with one by the League's door the
  // other walked to and fro between the two, never healed, for hours (and again back from the training, out of attacks)
  // (nor on the way to the shop: with the first done and standing by the Center, the second went three tiles towards it and back, for good)
  if (errand || want.errand || /^(nurse:|clerk$)/.test(want.id ?? '')) { me.waited = 0; me.following = false; return want; }
  const dx = Math.abs(mate.x - s.x), dy = Math.abs(mate.y - s.y);
  if (k === 0) {
    if (Math.max(dx, dy) <= 6 || !mate.free || (me.waited = (me.waited ?? 0) + 1) > 600) { if (Math.max(dx, dy) <= 6) me.waited = 0; return want; }
    return { id: 'wait', spots: [{ map: s.map, x: s.x, y: s.y }] };
  }
  me.following = dx + dy > (me.following ? 2 : 5);
  if (!me.following) return want;
  return { id: `by:${mate.x},${mate.y}`, near: { map: s.map, x: mate.x, y: mate.y } };
}

// As two people play: next to a partner who is in a scene one waits (talking to a beaten leader over them starts the battle
// again), and one goes to a partner the game holds in place (Together: the story waits for the other). `other`: their look()
// `errand`: this player is on its way to a nurse or to its training grass. A partner that only stands before a story spot (its
// controls are its own) waits for that: called back each time it pushed on, a player with 6 HP walked half of Route 111 and back
// for two hours and never reached the Center
export function beside(ctx, k, s, other, want, used, errand = false) {
  const mate = ctx.me[1 - k];
  if (!want || !other.p || ALONE.includes(s.map)) return want;
  const far = other.map !== s.map ? Infinity : Math.abs(other.x - s.x) + Math.abs(other.y - s.y);
  // a partner that blacked out alone in a shared battle stands at its Center, and the story holds both where they are:
  // one goes back for it
  if (mate.away) {
    if (far <= 8) mate.away = false;
    else return other.map === s.map ? { id: `to:${other.x},${other.y}`, near: { map: s.map, x: other.x, y: other.y } } : { id: `map:${other.map}`, walk: (t) => t.map === other.map };
  }
  const held = (!errand && (mate.jam ?? 0) > 60) || (other.ow && !other.free && used - mate.changed > 900);
  if (held && far > 3) {
    return other.map === s.map ? { id: `to:${other.x},${other.y}`, near: { map: s.map, x: other.x, y: other.y } } : { id: `map:${other.map}`, walk: (t) => t.map === other.map };
  }
  return other.ow && !other.free && far <= 6 && used - mate.changed < 600 ? null : want;
}

// `h`: { talk, onMap, tile, spot, center, world, look, synced }
export function leagueLegs(h) {
  const { onMap, tile, spot } = h;
  // The one to talk to, from wherever the walker is: the finder is asked for the spot itself. "Get to that map first" walks
  // back and forth where floors are joined by many warps (Lavaridge Gym)
  const talk = (s, map, lid) => h.talk(s.map === map ? s : { ...s, map, live: [] }, map, lid);
  const at = (map, x, y) => (s) => (s.map === map ? tile(map, x, y) : onMap(map));
  const speak = (map, lid) => (c, k, s) => talk(s, map, lid);
  const leg = (id, minutes, done, want) => ({ id, frames: 60 * 60 * minutes, league: true, together: true, done, want });
  // a machine taught from the bag to each player's first Pokemon
  // (a null slot: that player has no one to teach)
  // (`only`: the species that can learn it, asked of the slot. The two starters are drawn, B's may be any of the three)
  const lesson = (id, item, move, slots = [0, 0], only = null) => ({ id, run: async (ctx, d) => {
    await moveTable(d.A); // the move it takes the place of is the weakest, by the cartridge's own table
    for (const [k, e] of [d.A, d.B].entries()) if (slots[k] !== null && (!only || only.includes((await partyMon(e, slots[k])).species)) && !(await partyMoves(e))[slots[k]].includes(move)) await teach(d, e, { item, move, slot: slots[k] });
    return 0;
  } });
  // Petalburg Gym: a room is 13 rows; its trainer is beaten first, then the way to Norman leads through an opened door
  const ROOMS = { 7: [2, 0x559], 6: [3, 0x547], 3: [4, 0x548], 4: [5, 0x55A], 5: [6, 0x549], 1: [7, 0x55B], 2: [8, 0x54A] };
  const norman = (c, k, s) => {
    if (s.map !== '8.1') return onMap('8.1');
    const r = Math.floor(s.y / 13), room = ROOMS[r];
    if (room && !s.flag(room[1])) return talk(s, '8.1', room[0]);
    // one way through for both, so that they meet at each trainer: left, left, right, right
    const door = { 8: [1, 106], 6: [1, 80], 3: [7, 41], 1: [7, 15] }[r];
    if (door) return spot('8.1', door[0], door[1], 'UP');
    // a room is left by asking at its door (A, then yes), not by walking into it
    if ((s.x === 1 || s.x === 7) && (s.y - 1) % 13 === 1) return spot('8.1', s.x, s.y, 'UP');
    return talk(s, '8.1', 1);
  };
  // Sootopolis' gym: the ice is walked a tile at a time along its one way; a fall leads back in from below
  let ice = null;
  const juan = (c, k, s) => {
    if (s.map !== '15.0') return onMap('15.0');
    ice ??= iceWay(h.world.maps.get('15.0'));
    const i = ice.findIndex(([x, y]) => x === s.x && y === s.y);
    if (i < 0) return s.y <= 4 ? talk(s, '15.0', 1) : tile('15.0', ...ice[0]);
    return i < ice.length - 1 ? tile('15.0', ...ice[i + 1]) : talk(s, '15.0', 1);
  };
  // One room of the League (0 to 3 the Elite Four, 4 the Champion), from wherever the walker is: after a lost battle the
  // League is begun again from its first room, with more levels and new stock
  const gauntlet = (room) => (c, k, s) => {
    const me = c.me[k];
    // at the counter before the first room, healed and restocked: a try after training or a loss starts whole
    if (s.map === '16.10' && !s.flag(0x4FB) && me.nursed !== '16.10') return h.center('leaguecenter', '16.10', '0.8').want(c, k, s);
    if (s.map === '16.10' && !me.shopped) {
      const clerk = h.world.maps.get('16.10').objects.find((o) => o.lid === 2);
      return { id: 'clerk', buy: STOCK, spots: h.around('16.10', clerk.x, clerk.y) };
    }
    // the door takes both in: whoever has shopped stands by the guards until the other has too
    if (s.map === '16.10' && !s.flag(0x4FB) && !c.me[1 - k].shopped) {
      const guard = h.world.maps.get('16.10').objects.find((o) => o.lid === 3);
      // (only stands there: asked again and again, the guard kept this player in a talk and the other waited for its end)
      return { id: 'aside:league', spots: h.around('16.10', guard.x, guard.y).map(({ map, x, y }) => ({ map, x, y })) };
    }
    const next = [0, 1, 2, 3].find((r) => r < room && !s.flag(0x4FB + r)) ?? room;
    // two guards stand before the door until one of them has seen the badges
    if (next === 0 && s.map === '16.10' && !s.flag(0x107)) return talk(s, '16.10', 3);
    return talk(s, `16.${next}`, 1);
  };
  // in the League: a lead under 60% is healed in battle (most foes there would fell it in one more turn) and a fallen one
  // revived while a weaker is out. Between the rooms the hurt are healed from 90% and every status is cured; in battle
  // only sleep, freeze and bad poison are worth the turn. Leaf Blade and Surf
  // have 15 PP and no refill between the rooms: down to `spare`'s count they wait for the foes they hit twice as hard
  const inside = { heal: false, items: true, ground: VICTORY_ROAD, healAt: 0.6, revive: true, fieldAt: 0.9, cure: true };
  const member = (id, room, spare) => ({ ...leg(id, 240, (c, k, s) => s.flag(0x4FB + room), gauntlet(room)), ...inside, spare });
  // the Hall of Fame, the credits, the game's own save and both CONTINUE: A is pressed until both stand at home again
  const credits = { id: 'credits', run: async (ctx, d) => {
    let frames = 0, home = 0;
    for (; home < 10; frames += 60) {
      if (frames > 60 * 60 * 30) throw new Error('the two games are not both at home after the credits');
      let there = 0;
      for (const e of [d.A, d.B]) {
        const s = await h.look(e).catch(() => null);
        if (s?.map?.startsWith('1.') && s.free) there++;
        else await e.keys(1); // A
      }
      await d.step(4);
      await d.A.keys(0); await d.B.keys(0);
      await d.step(56);
      home = there === 2 ? home + 1 : 0;
      if (frames % 3600 === 0) console.log(`  [credits ${frames / 60} s] ${(await Promise.all([d.A, d.B].map((e) => h.look(e).catch(() => null)))).map((s) => (s ? `${s.map} (${s.x},${s.y}) ${s.ow ? 'field' : 'screen'}` : 'no game')).join(' | ')}`);
    }
    if ((await d.until(() => h.synced(d), { max: 3600 })) < 0) throw new Error('after the credits the two games do not find each other again');
    return frames;
  } };
  // the mart first, then the leg's own way, with the bag used in its battles and between them
  const stocked = (l, [mart, list]) => ({ ...l, items: true, want: (c, k, s) => {
    if (c.me[k].shopped || l.done(c, k, s)) return l.want(c, k, s);
    if (s.map !== mart) return { ...onMap(mart), errand: true };
    const clerk = h.world.maps.get(mart).objects.find((o) => o.lid === 1);
    return { id: 'clerk', buy: list, spots: h.around(mart, clerk.x, clerk.y) };
  } });
  const training = (before, ground) => ({ id: `train-${before}`, frames: 60 * 60 * 360, league: true, candy: ground[1],
    done: (c, k, s) => s.level >= ground[1], want: (c, k, s) => grind(onMap, s, ground) });
  // Mt. Chimney is only reached by the cable car, and the mod holds its clerk for a player alone. A player whose last Pokemon
  // fell up there woke in a town far below: both meet at the lower station, ride up and walk down again
  const top = (map) => map === '19.1' || map === '24.12' || map === '24.13' || map === '0.12' || map.startsWith('4.');
  const viaCar = (want) => (c, k, s) => {
    const other = c.me[1 - k].pos?.map, both = [s.map, other].filter(Boolean);
    if (both.some((m) => !top(m) && m !== '0.27')) c.car = true;
    else if (both.every(top)) c.car = false;
    if (!c.car) return want(c, k, s);
    if (s.map === '19.1') return null; // up already: wait for the partner
    if (s.map !== '19.0') return onMap('19.0');
    return other === '19.0' || other === '19.1' ? speak('19.0', 1)(c, k, s) : null;
  };
  const lavaridge = h.center('lavaridge', '4.5', '0.12');
  const legs = [
    leg('rocksmash', 30, (c, k, s) => s.f('smash'), speak('10.2', 1)),
    lesson('teachsmash', 344, MOVES.smash),
    leg('meteor', 45, (c, k, s) => s.v('METEOR') >= 1, (c, k, s) => at('24.0', 14, 18)(s)),
    // healed in Mauville before going up: whoever falls on the summit wakes in a town while the partner stays up there, and
    // the mod then holds both (the clerk below and the way down are story moments for a player alone)
    { ...h.center('mauvillecar', '10.5', '0.2'), frames: 60 * 60 * 45, league: true },
    // the cable car is a clerk's offer, not a door
    leg('cablecar', 30, (c, k, s) => s.map === '19.1' || s.map === '24.12', speak('19.0', 1)),
    leg('chimney', 45, (c, k, s) => s.f('chimney'), viaCar(speak('24.12', 2))),
    // Lavaridge ends at its nurse: a fight lost in the gym then comes back here, not to Mauville, which has no way on foot back
    // (not over for either while the partner is still to be brought back)
    { ...lavaridge, done: (c, k, s) => !c.car && lavaridge.done(c, k, s), want: viaCar(lavaridge.want), frames: 60 * 60 * 45, league: true, together: true },
    leg('flannery', 30, (c, k, s) => s.f('badge4'), speak('4.1', 1)),
    leg('goggles', 10, (c, k, s) => s.f('goggles'), (c, k, s) => onMap('0.12')),
    // back to Petalburg (Rusturf Tunnel on the way): a leg of its own, so that the gym starts from its door
    leg('togym', 45, (c, k, s) => s.map === '8.1', (c, k, s) => (s.map === '8.1' ? null : onMap('8.1'))),
    // no way to a Center from inside a room without giving the rooms up, so the gym's leg does not heal
    // Petalburg's Center first: a lost fight then comes back next door, not to a Center two caves away
    h.center('petalcenter', '8.4', '0.0'),
    { ...leg('norman', 75, (c, k, s) => s.f('badge5'), norman), heal: false },
    // Wally's father comes by himself and leads to his house
    leg('getsurf', 15, (c, k, s) => s.f('surf'), (c, k, s) => (s.map === '8.1' ? onMap('0.0') : null)),
    // The Surf, Strength, Waterfall and Dive of each player go on a Marill (A's first Pokemon cannot learn Surf, B's has no room
    // for all four): each catches one by keys on Route 104, one after the other, the other waiting out of the grass in Petalburg
    { id: 'marill', frames: 60 * 60 * 60, league: true, catch: [SPECIES.marill], done: (c, k, s) => s.count >= 2 && c.me[1 - k].pos?.count >= 2,
      want: (c, k, s) => {
        const turn = c.me[0].pos?.count >= 2 ? 1 : 0;
        if (k !== turn || s.count >= 2) return s.map === '0.0' ? null : onMap('0.0');
        return s.map === '0.19' ? { id: 'grass:0.19', grind: '0.19' } : onMap('0.19');
      } },
    lesson('teachsurf', 341, MOVES.surf, [1, 1]),
    // Wanda's boyfriend gives Strength when the rocks of Rusturf Tunnel are smashed beside him
    leg('strength', 45, (c, k, s) => s.f('strength'), speak('24.4', 1)),
    lesson('teachstrength', 342, MOVES.strength, [1, 1]),
    // Mauville's Center first: whoever blacks out on Routes 118 and 119 comes back there, not two routes further west
    { ...h.center('mauvillecenter', '10.5', '0.2'), frames: 60 * 60 * 45, league: true, together: true },
    leg('institute', 150, (c, k, s) => s.v('INSTITUTE') >= 1, speak('32.1', 3)),
    leg('scope', 45, (c, k, s) => s.f('scope'), speak('0.35', 31)),
    lesson('winonarock', 327, 317, [0, null]),
    leg('winona', 60, (c, k, s) => s.f('badge6'), (c, k, s) => {
      // gates turned into a dead end are set back by leaving the gym, as a player does
      const me = c.me[k];
      if (s.map !== '12.1') { me.gateStuck = 0; me.gateOut = false; } else if (me.gateStuck > 120) { me.gateOut = true; me.gateStuck = 0; }
      if (me.gateOut) {
        const door = h.world.maps.get('12.1').warps.map((w) => ({ map: '12.1', x: w.x, y: w.y - 1 }));
        return door.some((t) => t.x === s.x && t.y <= s.y) ? onMap('0.4') : { id: 'gymdoor', spots: door, gates: true };
      }
      if (s.map === '12.1') return { ...talk(s, '12.1', 1), gates: true };
      return s.flag(h.world.maps.get('0.4').objects.find((o) => o.lid === 7).flag) ? onMap('12.1') : talk(s, '0.4', 7);
    }),
    // Winona's prize is a new machine, and with it the guest's TM pocket lists its own again: Surf for the Swampert
    lesson('winonasurf', 341, MOVES.surf, [null, 0], MUDKIPS),
    // Fortree's nurse: whoever won with Winona's PP and HP spent met Route 121's trainers with them, alone
    { ...h.center('fortreecenter', '12.2', '0.4'), frames: 60 * 60 * 40, league: true, together: true },
    // Mt. Pyre's summit: Team Aqua leaves with the orb and the old lady gives the Magma Emblem
    leg('mtpyre', 90, (c, k, s) => s.f('orb'), speak('24.22', 3)),
    // healed first, and a loss then comes back two routes from the mountain
    { ...h.center('mauvilleback', '10.5', '0.2'), frames: 60 * 60 * 40, league: true, together: true },
    // (`flee`: these legs run from wild battles; the string of them on the way drained the PP the leader needs)
    // the emblem opens the hideout in Jagged Pass; at the bottom of it Maxie wakes Groudon
    // the hideout is a string of battles with no nurse, and a loss on the way means walking it again: medicines and time
    { ...leg('magma', 150, (c, k, s) => s.f('groudon'), (c, k, s) => {
      // the mountain is climbed by the cable car; a tile of the pass shakes the rock open and a guard stands before the door
      if (/^24\.(8[6-9]|9[0-3])$/.test(s.map)) return talk(s, '24.91', 6);
      if (s.map === '24.13') {
        if (s.v('JAGGED') <= 1) return tile('24.13', 14, 15);
        return s.flag(0x139) || s.flag(0x34F) ? talk(s, '24.91', 6) : talk(s, '24.13', 5);
      }
      return s.map === '19.1' || s.map === '24.12' ? onMap('24.13') : talk(s, '19.0', 1);
    }), items: true, flee: true },
    // Capt. Stern's interview outside the museum, then the harbor, where Team Aqua takes the submarine
    { ...leg('harbor', 60, (c, k, s) => s.f('harbor'), (c, k, s) => (s.v('SLATEPORT') === 1 ? talk(s, '0.1', 11) : s.v('HARBOR') === 1 ? tile('9.9', 8, 12) : talk(s, '9.9', 4))), flee: true },
    { ...leg('aqua', 90, (c, k, s) => s.flag(FLAG_AQUA_GONE), speak('24.25', 1)), flee: true },
    // Mossdeep's and Sootopolis' Centers before their leaders: attacks' PP restored, and a lost fight comes back next door
    // rather than to Mauville, across the sea
    { ...h.center('mossdeep', '14.3', '0.6'), frames: 60 * 60 * 60, league: true, together: true, flee: true },
    // Mossdeep's gym is walked to by its door first: a search from across the sea for a tile behind statues is dear
    // each game has its own statues, so one player's way back is the other's way on: the second starts when the first is through
    { ...leg('tate', 75, (c, k, s) => s.f('badge7'), (c, k, s) => {
      const a = c.me[0].pos, through = a?.map === '14.0' && Math.abs(a.x - 23) + Math.abs(a.y - 7) <= 4;
      if (s.map !== '14.0') return onMap('14.0'); // both come to town: a scene on the way holds one alone (Together)
      return k === 0 || through || s.f('badge7') ? talk(s, '14.0', 1) : null;
    }), flee: true },
    // the way out of the gym: the tile by the leaders throws the player back to the door's rooms, onto a dead-end tile. Both
    // there at once cannot leave (notes: faults of the mod), so the second goes when the first is off it and the tile below
    { ...leg('space', 45, (c, k, s) => s.f('space'), (c, k, s) => {
      // the door's rooms end at x 8: the small one of 11-13, 32-35 is a passage of the puzzle, still on the way out
      if (s.map === '14.0' && !(s.y >= 26 && s.x <= 9)) {
        // B hangs back while A finds the way, except beside A: standing still there it can fill the only way past
        const a = c.me[0].pos, behind = a?.map === '14.0' && !(a.y >= 32 && a.x <= 9) && Math.abs(a.x - s.x) + Math.abs(a.y - s.y) > 3;
        return k === 1 && behind ? null : { id: 'gym:out', spots: [{ map: '14.0', x: 21, y: 6 }] };
      }
      if (s.map !== '14.9') return talk(s, '14.10', 4); // Steven; lid 9 up there is Maxie, who only says to clear out
      if (!s.flag(0xBF)) return talk(s, '14.9', 9);
      // beaten, but still in the way (seen after a skipped second battle): out and in again, the map then puts him aside
      return s.live.some((o) => o.lid === 9 && o.x === 13 && o.y === 2) ? onMap('0.6') : onMap('14.10');
    // the battle beside Steven is each game's own, and the speech after it is read together: the first one done waits on
    // its first page for the other's whole battle
    }), lock: 60 * 240 },
    { ...leg('dive', 20, (c, k, s) => s.f('dive'), speak('14.7', 1)), flee: true },
    lesson('teachdive', 346, MOVES.dive, [1, 1]),
    // the trigger before the orb wakes Kyogre
    { ...leg('seafloor', 90, (c, k, s) => s.f('kyogre'), (c, k, s) => at('24.36', 17, 42)(s)), flee: true },
    // Sootopolis: Steven leads to the Cave of Origin, where Wallace asks where Rayquaza is (the third answer)
    { ...leg('sootsteven', 90, (c, k, s) => s.v('SOOT') >= 2, speak('0.7', 7)), flee: true },
    // Steven still waits on the shore (and in the only way) when `steven` ended on the legendaries' scene alone
    { ...leg('cave', 45, (c, k, s) => s.flag(0x137), (c, k, s) => (s.map === '0.7' && s.live.some((o) => o.lid === 7 && o.x === 20 && o.y === 36)
      ? talk(s, '0.7', 7) : speak('24.42', 1)(c, k, s))), pick: 2 },
    { ...leg('skydoor', 90, (c, k, s) => s.v('SOOT') >= 4, speak('24.78', 1)), flee: true },
    { ...leg('rayquaza', 60, (c, k, s) => s.v('SOOT') >= 5, (c, k, s) => at('24.85', 14, 9)(s)), flee: true },
    // Maxie and Archie leave once both were talked to; Wallace then gives Waterfall
    // Rayquaza comes down in a film of its own, far longer than the usual limit for a locked player
    { ...leg('calm', 90, (c, k, s) => s.flag(0x9E), (c, k, s) => talk(s, '0.7', s.flag(0x135) ? 17 : 16)), lock: 60 * 240, flee: true },
    { ...leg('wallace', 20, (c, k, s) => s.f('waterfall'), speak('0.7', 18)), flee: true },
    lesson('teachwaterfall', 345, MOVES.waterfall, [1, 1]),
    { ...h.center('sootopolis', '15.2', '0.7'), frames: 60 * 60 * 30, league: true, together: true },
    leg('juan', 75, (c, k, s) => s.f('badge8'), juan),
    // a long way on foot from Sootopolis, then Victory Road; no walking back to a nurse, the League's Center is at its end
    // (`items`: a lead hurt or fallen in the Road's trainer battles is healed from the bag, or its player blacks out alone)
    { ...leg('victory', 240, (c, k, s) => s.map === '16.10', (c, k, s) => (s.map === '16.10' ? null : onMap('16.10'))), heal: false, flee: true, items: true },
    { ...h.center('leaguecenter', '16.10', '0.8'), league: true, together: true, done: (c, k, s) => c.me[k].nursed === '16.10' && s.map === '16.10' && s.x > 5,
      // healed, out of the way: the partner comes to the same counter
      want: (c, k, s) => (c.me[k].nursed === '16.10' ? { id: `aside:${k}`, spots: [{ map: '16.10', x: 11 + k, y: 6 }] } : h.center('leaguecenter', '16.10', '0.8').want(c, k, s)) },
    // better moves for the two that lead, from the machines already in the bag
    lesson('leadsurf', 341, MOVES.surf, [null, 0], MUDKIPS), lesson('leadstrength', 342, 70), lesson('leadaerial', 328, 332, [0, null]),
    // Surf's 15 PP do not last the five rooms: Water Pulse (Juan's prize) over the Swampert's Water Gun
    lesson('leadpulse', 291, 352, [null, 0], MUDKIPS),
    member('sidney', 0, { 348: 9, 57: 6 }), member('phoebe', 1, { 348: 9, 57: 6 }), member('glacia', 2), member('drake', 3, { 348: 6 }),
    // the Champion's scene starts by itself; the leg ends in the Hall of Fame, still in its scene
    { ...leg('champion', 240, (c, k, s) => s.map === '16.11', gauntlet(4)), ...inside, locked: true },
    credits,
    leg('walkout', 15, (c, k, s) => s.map === '0.9', (c, k, s) => (s.map === '0.9' ? null : onMap('0.9'))),
  ];
  // a leader who wins is met again only after more training where the leg's own training was
  if (HELP) return legs;
  return legs.map((l) => (MARTS[l.id] ? stocked(l, MARTS[l.id]) : l))
    .flatMap((l) => (TRAIN[l.id] ? [training(l.id, TRAIN[l.id]), { ...l, ground: l.ground ?? TRAIN[l.id] }] : [l]));
}
