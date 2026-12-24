// SPDX-License-Identifier: GPL-3.0-or-later

// randomizer-gifts-statics: the randomizer's gifts and statics (rnd_statics) in both games. Their species are
// arguments in map-script bytecode; the routed ROM's lua/data/<rom>/statics.lua lists every site (the give or battle command, the scene's
// cry, picture and name buffers), lib/randomizer.lua draws one species per scene and original species (stream 311).
// (1) the defaults: the same original sites in both games; (2) gifts: every gift and egg site holds its new species, the same in both
// games, the statics as they were; (3) the gift Poké Ball (shared-gift-pokemon's: Emerald's Beldum, FireRed's Eevee) gives the drawn species in both
// games, each their own (no shared scene: B is sent the drawn species once); (4) all: the one-of-a-kind legendary (legendaries-rule's: Emerald's Regirock,
// FireRed's Zapdos) is another species in both games, A battles and beats it, its flag closes A's and B's is still there ("each");
// (5) off: the originals back in both games.
import { KEY } from '../lib/emu.mjs';
import { A as SYM, givePokemon, partyMon, objActive, runScript, inOverworld, flag, setFlag, setVar, battleMons, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { bothAt } from './shared-hm-tm-key-items.mjs';
import { rule, setStarted, absentWhy } from './randomizer-scaled-wild.mjs';
import { PLACE, K } from '../lib/addr.mjs';

const G = PLACE.giftMon ?? {}, L0 = PLACE.legendary ?? {};
// the legendary's species (PLACE.legendary names it only): Emerald's Regirock, FireRed's Zapdos
const L = { ...L0, species: { Regirock: 401, Zapdos: 145 }[L0.name] };
export const title = `randomizer gifts and statics: ${G.name ?? 'no gift'} and ${L.name ?? 'no legendary'} become the same other species in both games`;
export const unlocked = true;
export const skip = () => absentWhy(['rnd_statics']);

const SEED = 123, POKEMON_GET = K.FLAG_SYS_POKEMON_GET ?? 0x860;

// One game's sites: [{ a: address, g: entry, k: kind (1 gift, 2 egg, 3 static), s: species now }]
const sites = async (e) => JSON.parse(await e.lua(`local rnd = require("lib.randomizer"); local m = coop.client.env.mem
  local addrs, grp = rnd.static_addrs(m)
  local o = {}
  for i, a in ipairs(addrs) do
    o[#o + 1] = string.format('{"a":%d,"g":%d,"k":%d,"s":%d}', a, grp[i], rnd.STATICS[grp[i]][1], m.read8(a) | m.read8(a + 1) << 8)
  end
  return "[" .. table.concat(o, ",") .. "]"`));
const key = (l) => l.map((x) => `${x.a}:${x.s}`).join(',');
// the new species of the entry whose original is `species` among the sites of kind `kind`
const drawn = (now, def, kind, species) => {
  const i = def.findIndex((x) => x.k === kind && x.s === species);
  return i < 0 ? null : now[i].s;
};

async function unstart(t, d) {
  for (const e of [d.A, d.B]) {
    if ((await e.lua(`return tostring(coop.client.save:flag(${POKEMON_GET}))`)) === '1') { t.note('the state has the game started: FLAG_SYS_POKEMON_GET cleared by hand'); await setStarted(e, 0); }
  }
  await d.step(40);
}

async function clearFlag(e, id) {
  const a = (await e.r32(SYM.gSaveBlock1Ptr)) + K.SB1_FLAGS + (id >> 3);
  await e.w8(a, (await e.r8(a)) & ~(1 << (id & 7)));
}

export default async function (t, states) {
  if (PLACE.giftMonWhy || PLACE.legendaryWhy) { t.note(`no gift or legendary place on this game: ${PLACE.giftMonWhy ?? PLACE.legendaryWhy}`); return; }
  // (1)-(3): the gift
  let d = await bothAt(states, G.group, G.map, G.a, G.b, async (x) => {
    for (const e of [x.A, x.B]) { await givePokemon(e); await clearFlag(e, G.flag); }
  });
  let def, X;
  try {
    t.note(`invented setup: ${G.name} Poké Ball visible, a Treecko in each team; FLAG_SYS_POKEMON_GET cleared so the rules can change`);
    await unstart(t, d);
    def = await sites(d.A);
    const giftAt = def.filter((x) => x.k === 1 && x.s === G.species).length;
    t.check(`(1) defaults: the same sites in both games, ${G.name}'s among them, a static besides`,
      def.length >= 10 && key(def) === key(await sites(d.B)) && giftAt >= 2 && def.some((x) => x.k === 3 && x.s === L.species),
      `${def.length} sites, ${new Set(def.map((x) => x.g)).size} entries; ${G.name} at ${giftAt}`);

    await rule(d, 'rnd_seed', SEED);
    await rule(d, 'rnd_statics', 'gifts');
    await d.step(60);
    const on = [await sites(d.A), await sites(d.B)];
    X = drawn(on[0], def, 1, G.species);
    const groupsSame = on[0].every((x) => on[0].filter((y) => y.g === x.g).every((y) => y.s === x.s));
    const giftsMoved = on[0].filter((x, i) => x.k !== 3 && x.s !== def[i].s).length, giftsAll = def.filter((x) => x.k !== 3).length;
    t.check('(2) gifts: the same new species in both games at every gift and egg site (one per entry), the statics as they were',
      key(on[0]) === key(on[1]) && groupsSame && X !== G.species && giftsMoved >= giftsAll - 2
      && on[0].every((x, i) => x.k !== 3 || x.s === def[i].s),
      `${G.name} -> ${X}; ${giftsMoved}/${giftsAll} gift sites changed`);

    // A takes the Poké Ball: A's own script gives the drawn species, and B is sent their own of it
    const fromB = d.B.logs.length;
    await d.A.keys(KEY[G.face]); await d.step(4); await d.A.keys(0); await d.step(16);
    const presses = await runScript(d, d.A, { key: async () => ((await d.A.r8(PLAYER_PARTY_COUNT)) === 2 ? KEY.B : KEY.A), also: d.B });
    const got = await d.until(async () => (await d.B.r8(PLAYER_PARTY_COUNT)) === 2, { max: 600 });
    await d.step(120);
    const mA = await partyMon(d.A, 1), mB = await partyMon(d.B, 1);
    const sent = d.B.logs.slice(fromB).filter((l) => /partner delivery: type/.test(l));
    t.check(`(3) the ${G.name} Poké Ball gives the drawn species in both games, each their own (another personality)`,
      (await d.A.r8(PLAYER_PARTY_COUNT)) === 2 && (await d.B.r8(PLAYER_PARTY_COUNT)) === 2 && mA.species === X && mB.species === X
      && mA.pid !== mB.pid && got >= 0 && presses >= 0
      && sent.length === 1 && sent[0].includes(`type 3, ${X} -> 0`),
      `species A ${mA.species} B ${mB.species} (drawn ${X}); script ${presses} presses, B at ${got} frames; ${sent.join(' / ') || 'no delivery'}`);
  } finally { await d.close(); }

  // (4)-(5): the legendary, with every static on
  const strong = { species: 283, level: 100, exp: 1059860, hp: 999, stat: 999, moves: [[57, 15]], ...L.lead };
  d = await bothAt(states, L.group, L.map, L.a, L.b, async (x) => {
    for (const e of [x.A, x.B]) { await givePokemon(e, strong); await setFlag(e, K.FLAG_BADGE08_GET); await setVar(e, K.VAR_REPEL_STEP_COUNT - 0x4000, 250); }
  });
  try {
    await unstart(t, d);
    await rule(d, 'rnd_seed', SEED);
    await rule(d, 'rnd_statics', 'all');
    await d.step(60);
    const all = [await sites(d.A), await sites(d.B)];
    const Y = drawn(all[0], def, 3, L.species);
    const gifts = drawn(all[0], def, 1, G.species);
    let seen = '';
    await d.A.keys(KEY[L.aFace]); await d.step(4); await d.A.keys(0); await d.step(16);
    const n = await runScript(d, d.A, { max: 600, key: async () => {
      if (!(await inOverworld(d.A))) { const b = await battleMons(d.A); if (/^[1-9]\d*:\d+ [1-9]/.test(b)) seen = b; }
      return KEY.A;
    } });
    await d.step(300);
    const foe = Number(seen.split(' ')[1]?.split(':')[0]); // the last battle state seen: the foe is battler 1
    t.check(`(4) all: ${L.name} is the same other species in both games (gifts as with "gifts"); A battles it, its flag closes A's and B's is still there`,
      key(all[0]) === key(all[1]) && Y !== L.species && gifts === X && foe === Y && n >= 0
      && (await flag(d.A, L.flag)) === 1 && !(await objActive(d.A, L.lid)) && (await flag(d.B, L.flag)) === 0 && (await objActive(d.B, L.lid)),
      `${L.name} -> ${Y}, ${G.name} -> ${gifts}; battle "${seen}"; ${n} presses; flag A ${await flag(d.A, L.flag)} B ${await flag(d.B, L.flag)}`);

    await rule(d, 'rnd_statics', 'off');
    await d.step(60);
    t.check('(5) off: the original species at every site in both games', key(await sites(d.A)) === key(def) && key(await sites(d.B)) === key(def));
  } finally { await d.close(); }
}
