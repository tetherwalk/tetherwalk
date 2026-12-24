// SPDX-License-Identifier: GPL-3.0-or-later

// mixed-replace: a pair battle in which a Pokemon faints and is replaced, won to its end, then START > SAVE, both games closed and
// two fresh ones CONTINUE from the .sav files. With three Pokemon in all (one player with a reserve, the other with one) and with
// a full pair (three each), wild and trainer. Each player's party after the Continue is byte for byte the one they saved, and is
// their own Pokemon, none twice or lost. Meant for two builds (COOP_LUA_A / COOP_LUA_B).
// Invented memory setup: each player's Pokemon, HP of leads and foes, poison. Single cases: COOP_MXR=three-wild,full-trainer,...
// In a wild battle where one active faints the game first asks "Use next POKeMON?"; only the host's screen has the YES/NO box
// (also for the guest's Pokemon). The scenario checks that the guest cannot answer it, then the host answers YES (NO in *-no:
// "Can't escape!", and the party screen opens anyway, as in the original game's wild double battles).
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { Duo } from '../lib/duo.mjs';
import { A, BM, MON, givePokemon, inOverworld } from '../lib/game.mjs';
import { startBattle, enemyMoves, chooseMove, fightToEnd, waitTurn, pickInMenu, speciesAt, both, strong, pairState, last, CB2_PARTY_MENU, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { bothToRoute101, encounter } from './wild-pair-battle.mjs';
import { team, settle } from './all-fainted-no-battle.mjs';
import { saveFromMenu } from './joint-save.mjs';
import { continueGame } from './reset-without-saving.mjs';
import { readMon } from './pair-trade.mjs';
import { PLACE, SPECIES, K, sym } from '../lib/addr.mjs';
import { KEY } from '../lib/emu.mjs';

export const title = 'two builds: a faint and its replacement in a pair battle (three Pokemon in all, and six), saved and continued';
export const unlocked = true;
export const skip = () => (process.env.COOP_LUA_A || process.env.COOP_LUA_B || process.env.COOP_MIXED ? undefined
  : 'two builds: set COOP_LUA_A / COOP_LUA_B (or COOP_MIXED=1 to run it with one build)');

const { TREECKO, GROVYLE, TORCHIC, MUDKIP, MARSHTOMP, COMBUSKEN } = SPECIES;
const HARMLESS = PLACE.harmlessMove ?? GROWL, KO_MOVE = PLACE.finishMove ?? TACKLE, WON = '1';
const bm = (b) => A.gBattleMons + b * BM.bytes;
// "Use next POKeMON?" in the game's text encoding, up to the accented letter
const PROMPT = [0xcf, 0xe7, 0xd9, 0x00, 0xe2, 0xd9, 0xec, 0xe8, 0x00, 0xca, 0xc9, 0xc5];
const prompted = async (e) => {
  for (let i = 0; i < PROMPT.length; i++) if ((await e.r8(sym('gDisplayedStringBattle') + i)) !== PROMPT[i]) return false;
  return true;
};
const tap = async (d, e, key, after = 40) => { await e.keys(key); await d.step(4); await e.keys(0); await d.step(after); };
const shot = async (d, name) => { if (process.env.SHOTS) for (const e of [d.A, d.B]) await e.shot(`${process.env.SHOTS}/${name}-${e.name}.png`); };
const inMenu = async (e) => (await e.r32(A.gMain + 4)) === CB2_PARTY_MENU;
const sorted = (l) => [...l].sort((a, b) => a - b).join(',');
const bytes = async (e) => {
  const out = [];
  for (let i = 0; i < (await team(e)).length; i++) out.push(Buffer.from((await readMon(e, i)).raw).toString('hex'));
  return out.join(' ');
};

async function run(t, states, name, wild, sides, no = false) {
  const tag = `(${name})`, state = wild ? states.littleroot : states.route102;
  const dir = mkdtempSync(join(tmpdir(), 'mxr-')), sav = { savA: join(dir, 'A.sav'), savB: join(dir, 'B.sav') };
  const lead = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[HARMLESS, 40]], ...PLACE.pair?.strong };
  const reserve = [[HARMLESS, 40], [KO_MOVE, 35]];
  try {
    let d = await Duo.start({ stateA: state, stateB: state, ...sav }), before, saved;
    try {
      await d.connect();
      const es = [d.A, d.B], battler = [0, 2];
      // a player with reserves has a lead set to 1 HP and poisoned in the battle; a player with one Pokemon keeps it standing
      for (const [i, e] of es.entries()) {
        const list = sides[i], n = list.length;
        // a player with one Pokemon also needs the finishing move (fightToEnd takes the second slot), or the fight cannot end
        await givePokemon(e, { ...lead, species: list[0], slot: 0, count: n, moves: n > 1 ? lead.moves : reserve });
        for (let s = 1; s < n; s++) await givePokemon(e, strong(list[s], reserve, { slot: s, count: n }));
      }
      const ok = wild ? (await bothToRoute101(d), (await encounter(d, d.A)) >= 0 && (await waitTurn(d))) : await startBattle(d);
      t.check(`${tag} the pair battle starts`, !!ok && (await pairState(d.A)) === 'battle', `A ${await pairState(d.A)}, B ${await pairState(d.B)}`);
      const faint = es.map((_, i) => sides[i].length > 1);
      for (const i of [0, 1]) if (faint[i]) { await d.A.w32(bm(battler[i]) + (K.BM_STATUS1 ?? 0x4c), 8); await d.A.w16(bm(battler[i]) + BM.hp, 1); }
      await enemyMoves(d, HARMLESS);
      await chooseMove(d, d.A, 0, 0); await chooseMove(d, d.B, 2, 0);
      const menus = async () => (await Promise.all(es.map(async (e, i) => !faint[i] || (await inMenu(e))))).every(Boolean);
      let asked = false;
      if (wild && faint.filter(Boolean).length === 1) {
        asked = (await d.until(async () => (await prompted(d.A)) && (await prompted(d.B)), { max: 6000 })) >= 0;
        await d.step(120);
        await shot(d, `${name}-prompt`);
        t.check(`${tag} "Use next POKeMON?" is on both screens`, asked, `A ${await prompted(d.A)}, B ${await prompted(d.B)}`);
        await tap(d, d.B, KEY.A, 600); await tap(d, d.B, KEY.B, 600);
        t.check(`${tag} the guest's A and B do not answer it`, (await prompted(d.A)) && (await prompted(d.B)) && !(await inMenu(d.A)) && !(await inMenu(d.B)), await d.diag());
        await tap(d, d.A, no ? KEY.B : KEY.A);
      }
      const open = await d.until(menus, { max: 6000 });
      await d.step(120);
      await shot(d, `${name}-menu`);
      if (no) {
        let cant = 0;
        const CANT = [0xbd, 0xd5, 0xe2]; // "Can" of "Can't escape!"
        for (let i = 0; i < CANT.length; i++) if ((await d.A.r8(sym('gDisplayedStringBattle') + i)) === CANT[i]) cant++;
        t.check(`${tag} the host's NO does not flee: "Can't escape!", then the party screen`, asked && cant === CANT.length && open >= 0, `open ${open}; ${await d.diag()}`);
      }
      const picks = [];
      for (const [i, e] of es.entries()) {
        if (!faint[i]) continue;
        const shown = [];
        for (let s = 0; s < 6; s++) shown.push(await speciesAt(e, s));
        const count = sides[0].length + sides[1].length;
        t.note(`${tag} ${e.name}'s party screen: ${shown}`);
        t.check(`${tag} ${e.name}: the party screen shows ${count} Pokemon with no empty slot before one`, shown.slice(0, count).every(Boolean) && !shown.slice(count).some(Boolean), `${shown}`);
        picks.push((await inMenu(e)) ? await pickInMenu(d, e, sides[i][1]) : { found: false });
      }
      await waitTurn(d);
      const f = await both(d);
      t.check(`${tag} the reserve comes out, the same in both games`, open >= 0 && picks.every((x) => x.found) && f[0] === f[1], `open ${open}, picks ${JSON.stringify(picks)}; A ${f[0]}, B ${f[1]}`);
      for (const b of [1, 3]) await d.A.w16(bm(b) + BM.hp, 1);
      for (let i = 0; i < 6; i++) await d.A.w16(A.gEnemyParty + i * MON.bytes + MON.hp, 1);
      const n = await fightToEnd(d, { max: PLACE.fightMax ?? 1500, each: () => enemyMoves(d, HARMLESS) });
      const out = [await last(d.A), await last(d.B)];
      await settle(d, d.A); await settle(d, d.B); await d.step(120);
      t.check(`${tag} the pair wins and both are back in the world`, n < (PLACE.fightMax ?? 1500) && out[0] === WON && out[1] === WON && (await inOverworld(d.A)) && (await inOverworld(d.B)),
        `presses ${n}, outcome A ${out[0]} B ${out[1]}; ${await d.diag()}`);
      saved = await saveFromMenu(d, d.A);
      await d.step(400);
      before = [await bytes(d.A), await bytes(d.B)];
    } finally { await d.close(); }
    d = await Duo.start(sav);
    try {
      const back = [await continueGame(d, d.A), await continueGame(d, d.B)];
      const p = [await team(d.A), await team(d.B)].map((x) => sorted(x.map((m) => m.sp))), after = [await bytes(d.A), await bytes(d.B)];
      t.check(`${tag} after Continue each party is the player's own Pokemon, none twice or lost`, p.every((x, i) => x === sorted(sides[i])), `A ${p[0]}, B ${p[1]}; expected A ${sorted(sides[0])}, B ${sorted(sides[1])}`);
      t.check(`${tag} both parties are byte for byte as saved`, saved.frames >= 0 && after[0] === before[0] && after[1] === before[1],
        `save ${JSON.stringify(saved)}, continue ${JSON.stringify(back)}; same A ${after[0] === before[0]}, B ${after[1] === before[1]}`);
    } finally { await d.close(); }
  } finally { rmSync(dir, { recursive: true, force: true }); }
}

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  const cases = [
    ['three-wild', true, [[TREECKO], [MUDKIP, MARSHTOMP]]],
    ['three-wild-host', true, [[TREECKO, GROVYLE], [MUDKIP]]],
    ['three-wild-no', true, [[TREECKO], [MUDKIP, MARSHTOMP]], true],
    ['three-wild-host-no', true, [[TREECKO, GROVYLE], [MUDKIP]], true],
    ['three-trainer', false, [[TREECKO, GROVYLE], [MUDKIP]]],
    ['full-wild', true, [[TREECKO, GROVYLE, TORCHIC], [MUDKIP, MARSHTOMP, COMBUSKEN]]],
    ['full-trainer', false, [[TREECKO, GROVYLE, TORCHIC], [MUDKIP, MARSHTOMP, COMBUSKEN]]],
  ];
  const want = process.env.COOP_MXR?.split(',');
  for (const [name, wild, sides, no] of cases) {
    if ((want && !want.includes(name)) || (wild && PLACE.wildWhy)) continue;
    await run(t, states, name, wild, sides, no);
  }
}
