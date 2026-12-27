// SPDX-License-Identifier: GPL-3.0-or-later

// partner-skin-tone: each player's own skin tone (own_skin). With nobody choosing one, nothing of the game's changes: not one byte of its
// palettes and no new field in the messages. A tone changes the skin of this player's character and nothing else of it, at once and
// after a map change; the partner sees it, and each keeps their own colours when the two tones differ; it survives a lost
// connection; a partner on an older version, which says nothing about its tone, is drawn in the game's colours; in a pair battle both
// back pictures wear their own tone; and going back to the game's own puts every palette back.
export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { givePokemon, partnerObj, warpVia } from '../lib/game.mjs';
import { sym, REC, PLACE } from '../lib/addr.mjs';
import { startBattle, strong, GROWL, TACKLE } from './pair-battle-switches.mjs';

export const title = 'skin tone: mine, my partner\'s, in the world and in battle, after a drop and with an older partner';

const OBJ_PALETTES = 0x05000200; // the hardware's sprite palettes
const FRLG = /^BP[RG]/.test(REC.gameCode);
const SPOT = FRLG ? [PLACE.grass.group, PLACE.grass.map, PLACE.grass.x, PLACE.grass.y] : [0, 10, 10, 10]; // Route 1's grass; Oldale Town
const FULL = FRLG ? null : [0, 16, 8, 14]; // Route 101 before the first POKéMON: the wild one chasing the professor has the special palette place
// lib/skin.lua TONES: red, green, blue (of 32) and how far towards white
const TONES = { light: [32, 32, 32, 10], tan: [29, 26, 23, 0], brown: [24, 19, 16, 0], dark: [18, 14, 13, 0] };
const words = (buf) => Array.from({ length: buf.length / 2 }, (_, i) => buf.readUInt16LE(2 * i));
const toned = (pal, tone, skin) => pal.map((c, i) => {
  if (!tone || !skin.includes(i)) return c;
  const [r, g, b, lift] = TONES[tone];
  return [r, g, b].reduce((out, f, n) => { const v = (((c >> (5 * n)) & 31) * f) >> 5; return out | ((v + (((31 - v) * lift) >> 5)) << (5 * n)); }, 0);
});
const same = (a, b) => a.length === b.length && a.every((v, i) => v === b[i]);
const pal = async (e, slot) => words(await e.rr(OBJ_PALETTES + 32 * slot, 32));
const rule = (e, tone) => e.lua(`return tostring((coop.client:set_rule("own_skin", "${tone}")))`);
const skinOf = async (e) => JSON.parse(`[${await e.lua('local ok, s = pcall(require, "lib.skin"); return ok and table.concat(s.indices(coop.client) or {}, ",") or ""')}]`);
// The partner on this screen: its sprite's palette slot and the colours there
async function partner(e) {
  const at = await e.lua('local c = coop.client; return tostring(c.obj_id and c.save:object_addr(c.obj_id) or 0)');
  if (at === '0' || !(await partnerObj(e))?.active) return null;
  const slot = (await e.r16(sym('gSprites') + 0x44 * (await e.r8(Number(at) + 4)) + 4)) >> 12;
  return { slot, pal: await pal(e, slot) };
}
// Lua: the 16 colours of a trainer's back picture as the ROM of this game has them now (pic: the engine's index)
const backPal = async (e, pic) => (await e.lua(`local a, s = require("lib.art"), require("data.sprites")
  local p = coop.client.env.mem.read32(s.BACK_PALS + ${pic} * 8)
  local d = a.lz77(coop.client.env.mem.readRange(p, 80), 1); local o = {}
  for i = 1, 32, 2 do o[#o + 1] = d:byte(i) | d:byte(i + 1) << 8 end return table.concat(o, ",")`)).split(',').map(Number);
const pics = async (e) => (await e.lua('local s = require("data.sprites"); local c = s.chars[(coop.client.save:position().gender or 0) + 1]; return c.back.pic .. "," .. c.spare_back.pic')).split(',').map(Number);

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    const game = await pal(d.A, 0);
    await d.connect();
    await d.step(150);
    const p0 = await partner(d.A);
    t.check('(0) nobody chose: the game\'s colours, one shared place, and no new field in what is sent', same(await pal(d.A, 0), game) && same(await pal(d.B, 0), game)
      && p0?.slot === 0 && (await d.A.lua('return tostring(coop.client.last_sent.k)')) === 'nil', `partner in slot ${p0?.slot}`);

    t.check('(1) A chooses the dark tone', (await rule(d.A, 'dark')) === 'true', '');
    await d.step(120);
    const skin = await skinOf(d.A);
    const want = (tone) => toned(game, tone, skin);
    const looks = async (e, own, other) => { // this screen: its own character's tone and the partner's
      const o = await pal(e, 0), p = await partner(e);
      return [skin.length > 1 && same(o, want(own)) && p !== null && same(p.pal, want(other)), `own ${o.slice(0, 5)}; partner ${p?.slot}: ${p?.pal.slice(0, 5)}`];
    };
    t.check('(1) A\'s own character wears it without leaving the map, and B keeps the game\'s', ...(await looks(d.A, 'dark', null)));
    t.check('(1) B sees A dark and its own character as it was', ...(await looks(d.B, null, 'dark')));

    await rule(d.B, 'light');
    await d.step(120);
    t.check('(2) B chooses the light tone: A sees dark and light', ...(await looks(d.A, 'dark', 'light')));
    t.check('(2) and B light and dark', ...(await looks(d.B, 'light', 'dark')));

    await rule(d.B, 'dark');
    await d.step(120);
    t.check('(3) the same tone for both, on A\'s screen', ...(await looks(d.A, 'dark', 'dark')));
    t.check('(3) and on B\'s', ...(await looks(d.B, 'dark', 'dark')));
    await rule(d.B, 'tan');
    await d.step(60);

    await d.A.lua('coop.client:disconnect()');
    await d.step(120);
    t.check('(4) with the connection gone A keeps its tone', skin.length > 1 && same(await pal(d.A, 0), want('dark')), '');
    await d.B.lua('coop.client:disconnect()');
    await d.step(60);
    await d.connect();
    await d.step(150);
    t.check('(4) back in a room: A sees dark and tan', ...(await looks(d.A, 'dark', 'tan')));
    t.check('(4) and B tan and dark', ...(await looks(d.B, 'tan', 'dark')));

    const adv = (n) => d.step(n);
    await warpVia(d.B, ...SPOT, { adv });
    await warpVia(d.A, SPOT[0], SPOT[1], SPOT[2] - (FRLG ? 0 : 1), SPOT[3] + 1, { adv });
    await d.step(120);
    t.check('(5) on another map: A sees dark and tan', ...(await looks(d.A, 'dark', 'tan')));
    t.check('(5) and B tan and dark', ...(await looks(d.B, 'tan', 'dark')));

    // B as an older version: it neither sends its tone nor reads A's
    await d.B.lua(`local C = coop.client; local send = C.send; C.send = function(self, m) if m.t == "pos" then m.k = nil end return send(self, m) end; C.last_sent = nil`);
    await rule(d.B, 'game');
    await d.step(150);
    t.check('(6) a partner who says nothing about a tone: A stays dark and sees the game\'s colours', ...(await looks(d.A, 'dark', null)));

    await rule(d.A, 'game');
    await d.step(150);
    const p1 = await partner(d.A);
    t.check('(7) back to the game\'s own: its colours, and the partner in the shared place again', same(await pal(d.A, 0), game) && p1?.slot === 0 && same(p1.pal, game), `partner in slot ${p1?.slot}`);
  } finally { await d.close(); }

  if (FULL) {
    const g = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await g.connect();
      await rule(g.A, 'dark');
      await g.step(60);
      const adv = (n) => g.step(n);
      await warpVia(g.B, ...FULL, { adv });
      await warpVia(g.A, FULL[0], FULL[1], FULL[2] - 1, FULL[3] + 1, { adv });
      await g.step(120);
      const own = await pal(g.A, 0), p = await partner(g.A);
      t.check('(7) where another character has that palette place, the partner is drawn in my colours, never in another\'s', p?.slot === 0 && same(p.pal, own), `partner in slot ${p?.slot}`);
    } finally { await g.close(); }
  }

  const f = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    const [own, spare] = await pics(f.A);
    const back = await backPal(f.A, own);
    await f.connect();
    const mv = [[PLACE.harmlessMove ?? GROWL, 40], [PLACE.finishMove ?? TACKLE, 35]];
    await givePokemon(f.A, strong(PLACE.evolve.from, mv));
    await givePokemon(f.B, strong(PLACE.evolveB.from, mv));
    await rule(f.A, 'dark'); await rule(f.B, 'light');
    await f.step(150);
    const skin = await skinOf(f.A);
    const dark = toned(back, 'dark', skin), light = toned(back, 'light', skin);
    const rom = async (e) => [await backPal(e, own), await backPal(e, spare)];
    const [a, b] = [await rom(f.A), await rom(f.B)];
    t.check('(8) the back pictures: mine and my partner\'s in both games', skin.length > 1 && same(a[0], dark) && same(a[1], light) && same(b[0], light) && same(b[1], dark), `A ${a.map((x) => x.slice(1, 4))}`);
    // seen: the frames in which the hardware holds both pictures' colours at once (they leave when the Pokémon come out)
    const seen = [0, 0];
    const between = f.between.bind(f);
    f.between = async () => {
      for (const [i, e] of [f.A, f.B].entries()) {
        const all = await Promise.all(Array.from({ length: 4 }, (_, s) => pal(e, s)));
        if (all.some((x) => same(x, dark)) && all.some((x) => same(x, light))) seen[i]++;
      }
      return between();
    };
    t.check('(8) a pair battle starts and reaches its turn menu', await startBattle(f), '');
    t.check('(8) and its opening shows one dark and one light in both games', skin.length > 1 && seen[0] > 5 && seen[1] > 5, `A ${seen[0]}, B ${seen[1]} looks`);
  } finally { await f.close(); }
}
