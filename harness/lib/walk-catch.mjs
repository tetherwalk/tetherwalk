// A second and a third Pokemon by keys: walked for in the wild and caught with a ball out of the bag, as a player does.
// Reads only; every press goes through the battle's own menus (FireRed's bag, which Radical Red keeps).
import { KEY } from './emu.mjs';
import { BM, cb2, partyMon, bagAll, BATTLERS_COUNT, PLAYER_PARTY_COUNT } from './game.mjs';
import { sym } from './addr.mjs';
import { train, go, onMap, CANDY, candied, CAPPED } from './walk-field.mjs';

const BALLS_POCKET = 2; // items, key items, balls (struct BagStruct.pocket, pret)

export async function partyShown(e, count) {
  const out = [];
  for (let i = 0; i < Math.min(count, 6); i++) { const m = await partyMon(e, i); out.push({ species: m.species, level: m.level, hp: m.hp, effort: m.effort }); }
  return out;
}

export function drill(name, center, level, { count = 6, here = false } = {}) {
  if (CANDY) return candied(count, level, center);
  // (`inside`: the grass of that map alone; the nearest one may lie past a gatehouse, in and out of which the two walked for ever)
  const walk = here ? aroundHere(train(name, center, 101)) : train(name, center, 101, { inside: true });
  const step = { ...walk,
    until: (s, k, ctx) => {
      const me = ctx.me[k], levels = s.party?.slice(0, count).map((m) => m.level) ?? [];
      if (!levels.length) return false;
      const sig = levels.join(' ');
      if (me.drilled?.step !== step || me.drilled.sig !== sig) {
        me.drilled = { step, sig, tick: ctx.tick };
        console.log(`  ${'AB'[k]} trains towards ${level}: ${sig}`);
      }
      return (levels.every((l) => l >= level) || ctx.tick - me.drilled.tick > CAPPED) && !me.low;
    },
    want: (ctx, k, s) => {
      const me = ctx.me[k];
      if (s.party?.some((m) => !m.hp)) me.low = true;
      return walk.want(ctx, k, s);
    } };
  return step;
}

// Wild battles in the grass of `name` until each of the six has `total` effort points (510 is the most there is), healed as soon as one has fallen.
// A level had by candy brings none, and a team of a whole game has them all: so what a person does with one raised that way
export function season(name, center, total) {
  const walk = train(name, center, null, { inside: true }), step = { ...walk,
    until: (s, k, ctx) => {
      const me = ctx.me[k], has = s.party?.map((m) => m.effort) ?? [];
      if (!has.length) return false;
      const sum = has.reduce((a, b) => a + b, 0);
      if (me.seasoned?.step !== step) me.seasoned = { step, sum: -1, said: 0, tick: ctx.tick };
      if (me.seasoned.sum !== sum) Object.assign(me.seasoned, { sum, tick: ctx.tick });
      if (sum >= me.seasoned.said + 200) { me.seasoned.said = sum; console.log(`  ${'AB'[k]} trains for effort points: ${has.join(' ')}`); }
      return (has.every((n) => n >= total) || ctx.tick - me.seasoned.tick > CAPPED) && !me.low;
    },
    want: (ctx, k, s) => {
      if (s.party?.some((m) => !m.hp)) ctx.me[k].low = true;
      return walk.want(ctx, k, s);
    } };
  return step;
}

// A training walk whose wild ones come out of any floor: to and fro around where the player came in
function aroundHere(walk) {
  return { ...walk, want: (ctx, k, s) => {
    const me = ctx.me[k], want = walk.want(ctx, k, s);
    if (!want?.grind) return want;
    if (want.on && s.map !== want.on) return onMap(want.on); // (`train` aims at that floor from anywhere: a spot taken here would be the center's)
    if (me.spot?.map !== s.map) me.spot = { map: s.map, x: s.x, y: s.y, r: 3 };
    return { grind: me.spot };
  } };
}

// The steps after which each party holds one of `species`, met on `name` and healed at `center` as a training player is; every
// other wild Pokemon there is run from. One after the other: with the partner on the map the wild ones come in twos, and no
// ball is thrown at two. A goes first while B waits at the center, then the other way round. With the last ball gone the story goes on
// without it, as a person's would (seen: nineteen thrown at a Talonflame, and an hour of walking after it with none)
export function recruit(name, center, species, spot = { inside: true }, { here = false, who = null } = {}) {
  // (`who`: that player alone; the partner waits at the center all along)
  const off = (k) => who !== null && k !== who;
  // (`inside`: the grass of that map alone, not the nearer one through a door)
  const walk = here ? aroundHere(train(name, center, 101, spot)) : train(name, center, 101, spot), home = go(center), hunt = `${name} ${species.join()}`, got = `got ${hunt}`, back = `back ${hunt}`;
  // (with the species: another one hunted on the same map in an earlier leg would have the second player's turn begun at once)
  // the one who waits stands up at the counter's side of the room, clear of the doormat and of the PC at its right end: who has
  // just left a Pokemon there would stand in the way of the partner's turn
  const wait = (ctx, k, s) => { const key = ctx.at.by(center).key; return s.map !== key ? home.want(ctx, k, s) : { walk: (t) => t.map === key && t.y <= 4 && t.x < 10, id: `wait in ${key}` }; };
  return [
    { until: (s, k, ctx) => k === (who ?? 0) || !!ctx.me[who ?? 0][back], want: wait },
    { ...walk, fights: false, catch: species, want: walk.want,
      until: (s, k, ctx) => off(k) || (ctx.me[k][got] = (!!s.party?.some((m) => species.includes(m.species)) || !!ctx.me[k].noBalls) && !ctx.me[k].low) },
    { until: (s, k, ctx) => { ctx.me[k][back] ||= s.map === ctx.at.by(center).key; return !!ctx.me[who ?? 1][got] && ctx.me[k][back]; }, want: wait },
  ];
}

// The key in a wild battle of a recruiting step, or null where the battle's own keys (and the flight) serve
export async function catchKey(e, me, { choose, cursor, controllers, mons, text, inBattle, weaken = null }) {
  if (!inBattle) return null;
  // the nickname's question after a catch is answered No
  if (/nickname/i.test(text)) return KEY.B;
  const screen = await cb2(e);
  if (me.bag !== undefined && screen !== me.battleScreen) {
    const n = me.bag++;
    // the bag opens with a fade; then the balls' pocket, the first ball, USE
    if (n < 16 || n % 4) return 0;
    const pocket = await e.r16(sym('gBagMenuState') + 6);
    if (pocket !== BALLS_POCKET) return pocket < BALLS_POCKET ? KEY.RIGHT : KEY.LEFT;
    return KEY.A;
  }
  for (let i = 0; i < 4; i++) {
    if (((await e.r32(controllers + 4 * i)) & ~1) !== (choose & ~1)) continue;
    me.battleScreen = screen;
    me.bag = undefined;
    const foe = await e.r16(mons + BM.bytes + BM.species);
    if (me.metFoe !== `${foe} ${me.throws}`) { me.metFoe = `${foe} ${me.throws}`; console.log(`  ${e.name} meets species ${foe}, ${me.throws} balls thrown at it, ${await e.r8(BATTLERS_COUNT)} in the battle`); }
    // no throw with two foes, at a Pokemon that is not wanted, or with the team full
    if ((await e.r8(BATTLERS_COUNT)) !== 2 || !me.catching.includes(foe) || (await e.r8(PLAYER_PARTY_COUNT)) >= 6 || me.noBalls) return null;
    if (!(await bagAll(e)).some(([pocket]) => pocket === 'balls')) {
      me.noBalls = true;
      console.log(`  ${e.name}: the last ball is gone after ${me.throws} thrown, it goes on without ${me.catching.join(' or ')}`);
      return null;
    }
    const cur = await e.r8(cursor + i);
    // (`weaken`: an attack that leaves it standing comes first; three turns of it at most, and none with the own one half down)
    me.softer = weaken && (me.softened ?? 0) < 3 ? await weaken(i) : null;
    if (me.softer) return cur ? (cur & 1 ? KEY.LEFT : KEY.UP) : KEY.A;
    if (cur !== 1) return cur > 1 ? KEY.UP : KEY.RIGHT;
    me.bag = 0;
    me.throws++;
    return KEY.A;
  }
  if (me.softer) return null; // (the move's menu is the battle's own)
  return (await e.r8(BATTLERS_COUNT)) === 2 && me.catching.includes(await e.r16(mons + BM.bytes + BM.species)) ? KEY.A : null;
}
