// SPDX-License-Identifier: GPL-3.0-or-later

// shared-gift-pokemon (.1): gift Pokémon for both. A takes the Beldum Poké Ball in Steven's house (Mossdeep City): yes, and no to the
// nickname. The Ball is a story moment, one scene in both games or none: B is busy (its controls
// held) when A presses, so A waits; once B is free the scene starts in both and B's own script gives B their own Beldum
// (ScriptGiveMon), a different one (another personality) whose original trainer is B, marked "caught" in their Pokédex. A does
// not get two, the Poké Ball also disappears in B's game, and nothing is delivered over the network.
// Invented memory setup (it does not exist in the game): the Poké Ball visible (in the original it appears after the 8th badge),
// a Pokémon in each team, and B with another trainer id and another name (both start from the same save).
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, givePokemon, partyMon, trainer, dexOwned, dexT, nationalOf, objActive, runScript, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { bothAt, holdB, releaseB } from './shared-hm-tm-key-items.mjs';
import { PLACE, K } from '../lib/addr.mjs';

// the gift per ROM (PLACE.giftMon): Emerald's Beldum, FireRed's Eevee
// (PLACE.giftMonWhy: why this game has no such place yet; the scenario returns with it)
const G = PLACE.giftMon ?? {};
export const title = `gift Pokémon (${G.name ?? 'none here'}) for both, each their own with their original trainer`;
export const unlocked = true;

const BELDUM = G.species, BALL_FLAG = G.flag, BALL_LID = G.lid;

async function clearFlag(e, id) {
  const a = (await e.r32(A.gSaveBlock1Ptr)) + K.SB1_FLAGS + (id >> 3);
  await e.w8(a, (await e.r8(a)) & ~(1 << (id & 7)));
}

export default async function (t, states) {
  if (PLACE.giftMonWhy) { t.note(`no gift Poké Ball on this game: ${PLACE.giftMonWhy}`); return; }
  const d = await bothAt(states, G.group, G.map, G.a, G.b, async (x) => {
    for (const e of [x.A, x.B]) { await givePokemon(e); await clearFlag(e, BALL_FLAG); }
    const sb2 = await x.B.r32(A.gSaveBlock2Ptr);
    for (const [i, v] of [0x1C, 0xD4, 0x67, 0x2B].entries()) await x.B.w8(sb2 + 0x0A + i, v); // id 0x2B67D41C (unaligned)
    await x.B.w8(sb2, 0xBD); // first letter of the name: "C"
  });
  try {
    t.note(`invented setup: ${G.name} Poké Ball visible, a Treecko in each team, B with their own trainer id and name`);
    const tA = await trainer(d.A), tB = await trainer(d.B);
    t.check(`setup: both in ${G.where}, the Poké Ball in both games, one Pokémon each, different trainers`,
      (await objActive(d.A, BALL_LID)) && (await objActive(d.B, BALL_LID)) && (await d.A.r8(PLAYER_PARTY_COUNT)) === 1 &&
      (await d.B.r8(PLAYER_PARTY_COUNT)) === 1 && tA.id !== tB.id && tA.name !== tB.name,
      `A ${posStr(await pos(d.A))} B ${posStr(await pos(d.B))}; id A ${tA.id.toString(16)} B ${tB.id.toString(16)}`);

    // A: yes to taking it (A) and, once they have it, no to the nickname (B)
    const fromA = d.A.logs.length, fromB = d.B.logs.length;
    await holdB(d);
    await d.A.keys(KEY[G.face]); await d.step(4); await d.A.keys(0); await d.step(16);
    t.check("B is busy, so A's Ball waits (nothing starts in either game)", await releaseB(d, fromA),
      `A: ${d.A.logs.slice(fromA).filter((l) => !l.startsWith('@@')).slice(-6).join(' / ')}`);
    // the menus wait for both. The script counts as started only once the scene starts in both games (as shared-hm-tm-key-items and reset-without-saving do): while
    // B walks to A's tile first A can look free for a frame, and runScript then ended after 3 presses with the scene not yet begun
    //
    const presses = await runScript(d, d.A, { key: async () => ((await d.A.r8(PLAYER_PARTY_COUNT)) === 2 ? KEY.B : KEY.A), also: d.B,
      wait: () => d.A.hasLog(/starts in both games/, fromA) });
    const got = await d.until(async () => (await d.B.r8(PLAYER_PARTY_COUNT)) === 2, { max: 600 });
    await d.step(120);
    const nA = await d.A.r8(PLAYER_PARTY_COUNT), nB = await d.B.r8(PLAYER_PARTY_COUNT);
    const mA = await partyMon(d.A, 1), mB = await partyMon(d.B, 1);
    t.check(`A receives their ${G.name} from the game and B theirs, in the team; A does not get two`,
      nA === 2 && nB === 2 && mA.species === BELDUM && mB.species === BELDUM && got >= 0,
      `teams A ${nA} B ${nB}; species ${mA.species} ${mB.species} (script ${presses} presses, B at ${got} frames)${got >= 0 ? ''
        : `; A: ${d.A.logs.slice(fromA).filter((l) => !l.startsWith('@@')).slice(-8).join(' / ')} | B: ${d.B.logs.slice(fromB).filter((l) => !l.startsWith('@@')).slice(-8).join(' / ')}`}`);
    t.check('each is their own Pokémon: original trainer = each game\'s player (id and name), different personalities',
      mA.ot === tA.id && mB.ot === tB.id && mA.otName === tA.name && mB.otName === tB.name && mA.pid !== mB.pid,
      `A: ot ${mA.ot.toString(16)} ${mA.otName} pid ${mA.pid.toString(16)} | B: ot ${mB.ot.toString(16)} ${mB.otName} pid ${mB.pid.toString(16)}`);
    // the game's own Pokédex number (G.dex, the national one, where the game numbers its Pokédex so; an expansion hack has its own)
    const dexNo = await nationalOf(d.A, BELDUM);
    dexT(t, `Pokédex: ${G.name} caught in both games`, (await dexOwned(d.A, dexNo)) === 1 && (await dexOwned(d.B, dexNo)) === 1,
      `number ${dexNo} (national ${G.dex})`);
    const gone = await d.until(async () => !(await objActive(d.B, BALL_LID)), { max: 300 });
    t.check('the Poké Ball also disappears in B\'s game (it is not taken twice)', gone >= 0 && !(await objActive(d.A, BALL_LID)),
      d.B.logs.filter((l) => /removed/.test(l)).join(' / ') || 'no log');
    const recv = d.B.logs.filter((l) => /partner delivery/.test(l)), sent = d.A.logs.filter((l) => /delivery for both/.test(l));
    t.check("one scene in both games, each game's own script gives it (no delivery)", recv.length === 0 && sent.length === 0
      && d.A.logs.slice(fromA).some((l) => l.includes(`gives its own (type 3, ${BELDUM})`)), [...sent, ...recv].join(' / ') || 'no delivery');
  } finally { await d.close(); }
}
