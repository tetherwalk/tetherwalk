// SPDX-License-Identifier: GPL-3.0-or-later

// partner-new-looks: hair colour (own_hair) and the newer clothes colours, on the map, as each of the two games shows them. Both play
// the girl (May, Leaf: the characters whose hair has palette places of its own). With nobody choosing, not one colour changes and the
// message carries no hair field; each player's choice changes those places of their own character and nothing else, the partner sees
// it, numbers a game does not know are drawn in the game's colours, and going back puts every colour back.
export const unlocked = true;
import { join } from 'node:path';
import { Duo } from '../lib/duo.mjs';
import { partnerObj, warpVia } from '../lib/game.mjs';
import { sym, REC, PLACE } from '../lib/addr.mjs';

export const title = 'hair and clothes colours: mine and my partner\'s, on both screens';

const OBJ_PALETTES = 0x05000200; // the hardware's sprite palettes
const FRLG = /^BP[RG]/.test(REC.gameCode);
const SPOT = FRLG ? [PLACE.grass.group, PLACE.grass.map, PLACE.grass.x, PLACE.grass.y] : [0, 10, 10, 10]; // Route 1's grass; Oldale Town
// lib/skin.lua M.CLOTHES and M.HAIRS
const HUES = { orange: [32, 16, 0], teal: [2, 28, 25] };
const HAIRS = { blond: [31, 26, 11], blue: [9, 14, 30] };
const words = (buf) => Array.from({ length: buf.length / 2 }, (_, i) => buf.readUInt16LE(2 * i));
const rgb = (c) => [c & 31, (c >> 5) & 31, (c >> 10) & 31];
const join15 = (v) => v[0] | (v[1] << 5) | (v[2] << 10);
const dyed = (pal, hue, places) => pal.map((c, i) => {
  if (!places.includes(i)) return c;
  const v = rgb(c), hi = Math.max(...v), lo = Math.min(...v);
  return join15(hue.map((h) => lo + (((hi - lo) * h) >> 5)));
});
const haired = (pal, hair, places) => {
  const top = Math.max(1, ...places.map((i) => Math.max(...rgb(pal[i]))));
  return pal.map((c, i) => (places.includes(i) ? join15(hair.map((h) => Math.floor((h * Math.max(...rgb(c))) / top))) : c));
};
const same = (a, b) => a.length === b.length && a.every((v, i) => v === b[i]);
const pal = async (e, slot) => words(await e.rr(OBJ_PALETTES + 32 * slot, 32));
const rule = (e, name, v) => e.lua(`return tostring((coop.client:set_rule("${name}", "${v}")))`);
const places = async (e, what) => JSON.parse(`[${await e.lua(`return table.concat(require("lib.skin").indices(coop.client, "${what}", 1) or {}, ",")`)}]`);
const gender = async (e) => e.r8((await e.r32(sym('gSaveBlock2Ptr'))) + 8);
// The partner on this screen: its sprite's palette slot and the colours there
async function partner(e) {
  const at = await e.lua('local c = coop.client; return tostring(c.obj_id and c.save:object_addr(c.obj_id) or 0)');
  if (at === '0' || !(await partnerObj(e))?.active) return null;
  const slot = (await e.r16(sym('gSprites') + 0x44 * (await e.r8(Number(at) + 4)) + 4)) >> 12;
  return { slot, pal: await pal(e, slot) };
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    for (const e of [d.A, d.B]) await e.w8((await e.r32(sym('gSaveBlock2Ptr'))) + 8, 1);
    await warpVia(d.B, ...SPOT);
    await warpVia(d.A, SPOT[0], SPOT[1], SPOT[2] - (FRLG ? 0 : 1), SPOT[3] + 1);
    const game = await pal(d.A, 0);
    await d.connect();
    await d.step(150);
    const p0 = await partner(d.A);
    t.check('(0) two girls, nobody chose: the game\'s colours, one shared place, no hair field sent', (await gender(d.A)) === 1 && (await gender(d.B)) === 1
      && same(await pal(d.B, 0), game) && same(await pal(d.A, 0), game) && p0?.slot === 0 && (await d.A.lua('return tostring(coop.client.last_sent.h)')) === 'nil', `partner in slot ${p0?.slot}`);

    t.check('(1) A chooses blond hair and teal clothes, B blue hair and orange clothes', [
      await rule(d.A, 'own_hair', 'blond'), await rule(d.A, 'own_clothes', 'teal'),
      await rule(d.B, 'own_hair', 'blue'), await rule(d.B, 'own_clothes', 'orange')].every((r) => r === 'true'), '');
    await d.step(150);
    const hair = await places(d.A, 'hair'), garment = await places(d.A, 'garment');
    const want = (hue, h) => haired(dyed(game, HUES[hue], garment), HAIRS[h], hair);
    const a = want('teal', 'blond'), b = want('orange', 'blue');
    t.check('(1) this character has hair places of its own, and the two looks differ from the game\'s and each other', hair.length > 1 && !same(a, game) && !same(b, game) && !same(a, b), `hair ${hair}; garment ${garment}`);
    const looks = async (e, own, other) => { // this screen: its own character's colours and the partner's
      const o = await pal(e, 0), p = await partner(e);
      return [same(o, own) && p !== null && same(p.pal, other), `own ${o}; partner ${p?.slot}: ${p?.pal}`];
    };
    t.check('(1) A\'s screen: its own look and B\'s', ...(await looks(d.A, a, b)));
    t.check('(1) B\'s screen: its own look and A\'s', ...(await looks(d.B, b, a)));
    if (process.env.COOP_SHOTS) for (const e of [d.A, d.B]) await e.shot(join(process.env.COOP_SHOTS, `new-looks-${REC.gameCode}-${e.name}.png`));

    // B as a newer game, with numbers this one does not have
    await d.B.lua(`local C = coop.client; local send = C.send; C.send = function(self, m) if m.t == "pos" then m.c, m.h = 99, 99 end return send(self, m) end; C.last_sent = nil`);
    await d.step(150);
    t.check('(2) numbers A does not know: B in the game\'s colours on A\'s screen, A\'s look stays', ...(await looks(d.A, a, game)));

    await rule(d.A, 'own_hair', 'game'); await rule(d.A, 'own_clothes', 'game');
    await d.step(150);
    const p1 = await partner(d.A);
    t.check('(3) back to the game\'s own: its colours, and the partner in the shared place again', same(await pal(d.A, 0), game) && p1?.slot === 0 && same(p1.pal, game), `partner in slot ${p1?.slot}`);
  } finally { await d.close(); }

  if (!FRLG) return;
  // FireRed with each keeping their own character: Red (A) and Leaf (B). Red's hair stays; Leaf's colour shows on Red's screen too.
  const m = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await m.B.w8((await m.B.r32(sym('gSaveBlock2Ptr'))) + 8, 1);
    await warpVia(m.B, ...SPOT);
    await warpVia(m.A, SPOT[0], SPOT[1], SPOT[2], SPOT[3] + 1);
    const game = await pal(m.A, 0);
    await rule(m.A, 'siblings', 'mixed');
    await m.connect();
    await m.step(150);
    await rule(m.A, 'own_hair', 'blond'); await rule(m.B, 'own_hair', 'blue');
    await m.step(150);
    const leaf = haired(game, HAIRS.blue, await places(m.A, 'hair'));
    const a = await partner(m.A), b = await partner(m.B);
    t.check('(4) Red and Leaf, both with a hair colour chosen: Red\'s stays, Leaf wears hers on her screen and on Red\'s', (await gender(m.A)) === 0 && (await gender(m.B)) === 1
      && !same(leaf, game) && same(await pal(m.A, 0), game) && a !== null && same(a.pal, leaf) && same(await pal(m.B, 0), leaf) && b !== null && same(b.pal, game),
      `A own ${await pal(m.A, 0)}; A partner ${a?.slot}: ${a?.pal}; B partner ${b?.slot}: ${b?.pal}`);
    if (process.env.COOP_SHOTS) for (const e of [m.A, m.B]) await e.shot(join(process.env.COOP_SHOTS, `new-looks-mixed-${REC.gameCode}-${e.name}.png`));
  } finally { await m.close(); }
}
