// SPDX-License-Identifier: GPL-3.0-or-later

// pair-loose-trainer-alone: a loose one-Pokémon trainer (Josh; FireRed: Calvin) whose pair is already beaten is fought 2 against 1.
// The opponent without a Pokémon must not be drawn: no healthbox and no sprite for the empty place (battler 1 or 3), with a send-out
// text that names one Pokémon; both get experience and half of the prize.
// Invented memory setup (it does not exist in the game): each player's Pokémon, Tommy's defeated flag in both games and the
// test warp to the Rustboro City gym.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { BM, givePokemon, warpVia, setFlag, posStr, pos, partyMon } from '../lib/game.mjs';
import { sym, K, PLACE, REC, FAMILY, SPECIES } from '../lib/addr.mjs';
import { loneFoeCheck, money } from './first-rival-battle.mjs';

export const title = 'a one-Pokémon trainer fought alone against the pair: the empty opponent is not drawn';
export const unlocked = true;

// FireRed, LeafGreen (every language) and Radical Red have no PLACE.loose: Calvin (one Pokémon) on Route 3, whose pair is Greg; he faces left, so
// A is warped below his line of sight and steps up into it.
const FRLG = FAMILY === 'frlg' || REC.id === 'rr41';
const CALVIN = { group: 3, map: 21, a: [27, 11], b: [26, 11], id: 90, partner: 106, step: 'UP' };

export default async function (t, states) {
  const L = PLACE.loose ?? (FRLG ? CALVIN : null);
  if (!L) { t.note('not on this game\'s bench (no PLACE.loose)'); return; }
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[57, 15]] };
    await givePokemon(d.A, { ...strong, species: SPECIES.TREECKO });
    await givePokemon(d.B, { ...strong, species: SPECIES.MUDKIP });
    for (const e of [d.A, d.B]) await setFlag(e, K.TRAINER_FLAGS_START + L.partner);
    await warpVia(d.B, L.group, L.map, L.b[0], L.b[1], { adv: (n) => d.step(n) });
    const from = d.A.logs.length;
    await warpVia(d.A, L.group, L.map, L.a[0], L.a[1], { adv: (n) => d.step(n) });
    for (let i = 0; i < 3 && !d.A.hasLog(/trainer battle/, from); i++) await d.walk(d.A, L.step ?? 'DOWN', 1);
    for (let i = 0; i < 60 && !d.A.hasLog(/trainer battle/, from); i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    t.check('the trainer battles the pair on his own', d.A.hasLog(new RegExp(`trainer battle ${L.id}: pair battle with 0|trainer battle ${L.id}: .*alone`), from),
      `${posStr(await pos(d.A))} ${d.A.logs.slice(from).filter((l) => /trainer battle/.test(l)).join(' | ')}`);
    // the intro's messages go on by themselves in a link battle: at the end of these frames the first turn's menu is open
    const exp = async () => [(await partyMon(d.A, 0)).exp, (await partyMon(d.B, 0)).exp];
    const m0 = [await money(d.A), await money(d.B)], x0 = await exp();
    await loneFoeCheck(t, d, { shots: process.env.LONER_SHOTS });
    const own = (await d.A.rr(sym('gBattleMons') + BM.hp, 2)).readUInt16LE(0);
    t.check('the battle is on', own > 0, `first battler hp ${own}`);
    const last = (e) => e.lua('local r = coop.client.last_pair; return r and tostring(r.outcome) or "nil"');
    for (let n = 0; n < 900 && ((await last(d.A)) === 'nil' || (await last(d.B)) === 'nil'); n++) {
      await d.A.keys(KEY.A); await d.B.keys(KEY.A); await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
    }
    t.check('the battle ends won for both', (await last(d.A)) === '1' && (await last(d.B)) === '1', `A ${await last(d.A)}, B ${await last(d.B)}`);
    await d.step(60);
    const m1 = [await money(d.A), await money(d.B)], x1 = await exp();
    t.check('both get experience and the same share of the prize', x1[0] > x0[0] && x1[1] > x0[1] && m1[0] - m0[0] > 0 && m1[0] - m0[0] === m1[1] - m0[1],
      `exp A ${x0[0]} -> ${x1[0]}, B ${x0[1]} -> ${x1[1]}; money A ${m0[0]} -> ${m1[0]}, B ${m0[1]} -> ${m1[1]}`);
  } finally { await d.close(); }
}
