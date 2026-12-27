// SPDX-License-Identifier: GPL-3.0-or-later

// trio-looks: three players and their clothes colours (own_clothes). With nobody choosing one, nothing of the game's changes. With
// three different colours each screen shows all three at once: its own character in the player's place, the first partner in the
// special characters' place and the second in their reflection's place, which the game itself fills. Near water the first partner
// has no reflection and the second has its own. Checked from each seat in a town, after a door, beside water, after a menu and after
// a battle; no palette of another character of the map changes. Notes say what each place 11 change of seat A held.
import { start, TANK } from './trio-reserve-replaces-fighter.mjs';
import { sym, REC, PLACE } from '../lib/addr.mjs';
import { warpVia, walkIntoBattle, runFromBattle, inOverworld, setVar } from '../lib/game.mjs';
import { KEY } from '../lib/emu.mjs';

export const title = 'three players: three clothes colours at once on the map, in memory, nobody else repainted';
export const unlocked = true;
export const skip = () => (REC.id === 'rr41' ? 'Radical Red has characters of its own: the mod leaves their clothes as they are (own_clothes is off there)' : undefined);

const OBJ_PALETTES = 0x05000200; // the hardware's sprite palettes
const FRLG = /^BP[RG]/.test(REC.gameCode);
const GARMENT = FRLG ? [11, 12] : [10, 11, 12, 13]; // lib/skin.lua M.GARMENT
const HUE = { red: [32, 3, 2], blue: [3, 12, 32], green: [4, 32, 6] }; // lib/skin.lua M.CLOTHES
const words = (buf) => Array.from({ length: buf.length / 2 }, (_, i) => buf.readUInt16LE(2 * i));
const dyed = (pal, colour) => pal.map((c, i) => {
  if (!colour || !GARMENT.includes(i)) return c;
  const rgb = [0, 5, 10].map((s) => (c >> s) & 31), hi = Math.max(...rgb), lo = Math.min(...rgb);
  return HUE[colour].reduce((out, h, n) => out | ((lo + (((hi - lo) * h) >> 5)) << (5 * n)), 0);
});
const same = (a, b) => a.length === b.length && a.every((v, i) => v === b[i]);
// a map with water under a row of three tiles of land: Petalburg City; Route 23
const POND = FRLG ? [3, 41, 22, 7] : [0, 0, 19, 2];
const NAMES = ['red', 'blue', 'green'];
const pals = async (e) => Promise.all(Array.from({ length: 16 }, async (_, s) => words(await e.rr(OBJ_PALETTES + 32 * s, 32))));
const rule = (e, v) => e.lua(`return tostring((coop.client:set_rule("own_clothes", "${v}")))`);
// The two partners on this screen: each sprite's palette place
const ghosts = async (e) => (await e.lua(`local c, o = coop.client, {} for _, id in ipairs({ 0xF1, 0xF2 }) do
  local s = c.save:objects_with(id)[1] o[#o + 1] = s and c.save:object_addr(s) or 0 end return table.concat(o, ",")`)).split(',').map(Number);
const slots = async (e) => Promise.all((await ghosts(e)).map(async (at) => (at ? (await e.r16(sym('gSprites') + 0x44 * (await e.r8(at + 4)) + 4)) >> 12 : -1)));
// the reflection of each partner's sprite: its palette place, or -1 with none
const reflections = async (e) => (await e.lua(`local c, A, o = coop.client, require("data.symbols").addr, {} local m = c.env.mem
  for _, lid in ipairs({ 0xF1, 0xF2 }) do local id, pal = c.save:objects_with(lid)[1], -1
    for i = 0, 63 do local at = A.gSprites + i * 0x44
      if id and m.read8(at + 0x3E) & 1 == 1 and m.read16(at + 4) & 0x0C00 == 0x0C00 and m.read16(at + 0x2E) == id
        and m.read16(at + 0x30) == lid then pal = m.read16(at + 4) >> 12 end end
    o[#o + 1] = pal end return table.concat(o, ",")`)).split(',').map(Number);
// what keeps a player's own character from being painted again, noted when a screen is wrong
const PAINT = `local c = coop.client return "busy " .. tostring(c.skin_taken) .. " " .. tostring(c.skin_taken_third) .. ", to paint " .. tostring(c.skin_paint)
  .. ", free " .. tostring(c:_free_for_pair()) .. ", avatar " .. c.env.mem.read8(require("data.symbols").addr.gPlayerAvatar)`;
const written = (e) => e.lua('local s = require("lib.skin") return tostring(coop.client.env.mem.readRange(s.BASE, s.SIZE) == ("\\xFF"):rep(s.SIZE))');
// The 16 colours of a trainer's back picture as this game has them now
const backPal = async (e, pic) => (await e.lua(`local a, s = require("lib.art"), require("data.sprites")
  local p = coop.client.env.mem.read32(s.BACK_PALS + ${pic} * 8)
  local d = a.lz77(coop.client.env.mem.readRange(p, 80), 1); local o = {}
  for i = 1, 32, 2 do o[#o + 1] = d:byte(i) | d:byte(i + 1) << 8 end return table.concat(o, ",")`)).split(',').map(Number);
const pics = async (e) => (await e.lua('local s = require("data.sprites"); local c = s.chars[(coop.client.save:position().gender or 0) + 1]; return c.back.pic .. "," .. c.spare_back.pic')).split(',').map(Number);

export default async function (t, states) {
  let d = await start({ route102: states.littleroot }, { a: TANK, b: TANK, c: TANK }); // the app's own three: every seat walks
  try {
    let { A, B, C } = d, all = [A, B, C];
    await d.step(240);
    const [own, spare] = await pics(A);
    const game = (await pals(A))[0], back = await backPal(A, own);
    const slot0 = await slots(A);
    t.check('(0) nobody chose: the game\'s colours, the partners in the shared place, not a byte written and no new field sent',
      (await Promise.all(all.map(async (e) => same((await pals(e))[0], game) && (await written(e)) === 'true' && (await e.lua('return tostring(coop.client.last_sent.c)')) === 'nil'))).every(Boolean)
      && same(slot0, [0, 0]), `partners in places ${slot0}`);

    // what A's place 11 holds, noted each time it changes
    let last = '';
    const holds = async (label) => {
      const p = words(await A.rr(OBJ_PALETTES + 32 * 11, 32));
      const who = NAMES.find((c) => same(p, dyed(game, c))) ?? `${p[10]},${p[11]}`;
      if (who !== last) t.note(`place 11 of A, ${label}: ${who}`);
      last = who;
    };
    const watch = (label) => async (n) => { for (let i = 0; i < n; i++) { await d.step(1); await holds(label); } };

    const colour = new Map();
    const dress = async (a, b, c) => {
      for (const [i, e] of all.entries()) { colour.set(e, [a, b, c][i]); await rule(e, [a, b, c][i]); }
      await watch('on new colours')(150);
    };
    // one screen: its own character and both partners' colours, in the places the look of each calls for
    const screen = async (e, was, pond) => {
      const p = await pals(e), g = await slots(e), r = await reflections(e);
      const mine = colour.get(e), theirs = all.filter((x) => x !== e).map((x) => colour.get(x)); // by ghost slot
      const apart = theirs.filter((c) => c !== mine);
      const three = apart.length === 2 && apart[0] !== apart[1];
      const want = theirs.map((c, i) => (c === mine ? 0 : three && i === 1 ? 11 : 10));
      const others = [1, 2, 3, 4, 5, 6, 7, 8, 9].filter((s) => was && !same(p[s], was[s]) && s !== 1);
      const ok = same(p[0], dyed(game, mine)) && same(g, want) && theirs.every((c, i) => same(p[g[i]], dyed(game, c))) && others.length === 0
        && (!pond || (three ? r[0] === -1 && r[1] === 11 : r.every((v) => v >= 0)));
      const why = async () => ` (colours ${g.map((s) => p[s]?.slice(10, 12))}; own ${p[0].slice(10, 12)} wants ${dyed(game, mine).slice(10, 12)}), places changed ${others}, ${await e.lua(PAINT)}`;
      return [ok, `${mine}; partners ${theirs} in places ${g}${ok ? '' : await why()}${pond ? `, reflections ${r}` : ''}`];
    };
    const each = async (label, was, pond = false) => {
      for (const [i, e] of all.entries()) t.check(`${label} (${e.name})`, ...(await screen(e, was?.[i], pond)));
    };
    const shots = async (name) => { if (process.env.TRIO_SHOT) for (const e of all) await e.shot(`${process.env.TRIO_SHOT}-${name}-${e.name}.png`); };

    let was = await Promise.all(all.map(pals));
    await dress('red', 'blue', 'green');
    await each('(1) three colours seen at once', was);
    for (const e of all) {
      const mine = await backPal(e, own), ally = await backPal(e, spare);
      const allies = NAMES.filter((c) => c !== colour.get(e));
      t.check(`(1) ${e.name}'s back pictures: its own colour and the ally's`, same(mine, dyed(back, colour.get(e))) && allies.some((c) => same(ally, dyed(back, c))), `own ${mine.slice(10, 14)}; ally ${ally.slice(10, 14)}`);
    }

    // through a door, to water
    const [group, map, x, y] = POND;
    for (const i of [2, 1, 0]) await warpVia(all[i], group, map, x + i, y, { adv: watch('through a door') });
    await watch('beside water')(240);
    await each('(2) after a door and beside water', null, true);
    was = await Promise.all(all.map(pals));
    await shots('water');

    for (const e of all) {
      await e.press(KEY.START, 4, 30); await holds('start menu');
      await e.press(KEY.A, 4, 120); await holds('a full screen menu');
      for (let i = 0; i < 4; i++) await e.press(KEY.B, 4, 60);
      t.check(`(3) ${e.name} is back from the menu`, await inOverworld(e));
    }
    await watch('after the menus')(150);
    await each('(3) after a menu', was, true);

    await dress('red', 'blue', 'blue');
    await each('(4) two choose the same, both wear it', null, true);

    // battles, in a room made again: the next route's wild grass, which a player by the water has no way to
    await d.close();
    d = await start({ route102: states.littleroot }, { a: TANK, b: TANK, c: TANK });
    all = [A, B, C] = [d.A, d.B, d.C];
    // Emerald: Route 102's (a character of Route 101 takes the special palette, which is the fallback); FireRed: PLACE.grass
    const grass = FRLG ? PLACE.grass : { group: 0, map: 17, x: 18, y: 9, done: PLACE.grass.done };
    for (const i of [2, 1, 0]) {
      if (grass.done) await setVar(all[i], ...grass.done);
      await warpVia(all[i], grass.group, grass.map, grass.x + i, grass.y, { adv: watch('to the grass') });
    }
    await dress('red', 'blue', 'green');
    was = await Promise.all(all.map(pals));
    for (const e of all) {
      t.check(`(5) ${e.name} gets a wild battle`, await walkIntoBattle(e));
      await holds('in a battle');
      await runFromBattle(e);
      t.check(`(5) ${e.name} is back from it`, await inOverworld(e));
      await watch('after a battle')(150);
    }
    await each('(5) after a battle', was);
    await shots('grass');

    await dress('game', 'game', 'game');
    const end = await Promise.all(all.map(async (e) => ({ p: (await pals(e))[0], g: await slots(e), b: await backPal(e, own) })));
    t.check('(6) back to the game\'s own: its colours, and the partners in the shared place', end.every((r) => same(r.p, game) && same(r.g, [0, 0]) && same(r.b, back)), end.map((r) => r.g).join(' / '));
  } finally { await d.close(); }
}
