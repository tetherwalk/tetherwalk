// SPDX-License-Identifier: GPL-3.0-or-later

// extreme-plus-two-trainers: with Extreme+, in a pair battle against TWO trainers each opposing battler sends in only its own
// trainer's Pokémon (the half of gEnemyParty, slots 0-2 or 3-5, of the Pokémon it has on the field), and a trainer with none left
// leaves its battler empty while the other one goes on (lib/aiplus_hook.lua H:split_parties, H:valid_pick). A real battle: the
// route pair, Extreme+ switched on by the host's rules and driven by the game's own path (Coop:_aiplus_tick).
// Two cases, one per battler whose trainer runs out first (1, then 3), so both battlers are tried while the other trainer still
// has Pokémon to take: the other trainer's bench is made far stronger, so a choice that ignores the halves takes it at the first
// replacement. In each: the sequence of (battler, slot) stays in each battler's half; the exhausted battler sends nobody while the
// other replaces; every change of slot is a choice of Extreme+'s hook with no fallback, except on a turn whose Pokémon has no damaging
// move, which is the game's own AI's by design (Growl is all they have here; Radical Red's AI switches on some); both games win.
// Invented memory setup (it does not exist in the game): each player's own level 50 Pokémon with only Growl; after the first turn
// menu, in both games, two more Pokémon in each trainer's half of gEnemyParty; at each turn, in the master (A), the opponents on the
// field only with Growl, the players' HP refilled and the battler to faint left at 1 HP and poisoned.
// One case: COOP_EXTREME_TWO=1 or 3.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, inOverworld, giveOwn, givePokemon, BM, MON } from '../lib/game.mjs';
import { sym, PLACE, K, REC, ORACLE, SPECIES } from '../lib/addr.mjs';
import {
  startBattle, pairState, last, strong, enemyMoves, turnSelect, inMain, ABSENT, ACTION_CURSOR, MOVE_CURSOR, GROWL, TACKLE,
} from './pair-battle-switches.mjs';

export const title = 'Extreme+ against two trainers: each opposing battler sends in only its own trainer\'s Pokémon';
export const unlocked = true;
export function skip() {
  if (!ORACLE) return `the battle-engine symbols are not pinned for ${REC.id} (lua/data/${REC.dir}/pinned.lua)`;
  return PLACE.pairWhy;
}

const ENEMY = sym('gEnemyParty'), OUTCOME = sym('gBattleOutcome'), TYPE_FLAGS = sym('gBattleTypeFlags');
const STATUS1 = K.BM_STATUS1 ?? 0x4C, POISON = 8, TURNS = 16;
const SPLIT = K.BT_TOWER_LINK_MULTI ?? ((K.BT_LINK ?? 2) | (K.BT_MULTI ?? 64));
const FOES = [1, 3];

const half = (slot) => Math.floor(slot / 3);
// whose half: Emerald's battlers lead with their own; a plain link multi gives battler 1 the second half, battler 3 the first, as
// the game's own switching does (Radical Red leads each with the other trainer's Pokémon)
const ownHalves = (lead) => (K.BT_TOWER_LINK_MULTI ? { 1: half(lead[1]), 3: half(lead[3]) } : { 1: 1, 3: 0 });
// a half's HPs without the slot the other trainer's battler started with
const benched = (hp, h, other) => hp.filter((_, i) => 3 * h + i !== other);
const slotOf = (e, b) => e.r16(A.gBattlerPartyIndexes + 2 * b);
const enemyHp = async (e, slot) => (await e.rr(ENEMY + slot * MON.bytes + MON.hp, 2)).readUInt16LE(0);
const halfHp = async (e, h) => { const out = []; for (let i = 0; i < 3; i++) out.push(await enemyHp(e, 3 * h + i)); return out; };
const bmon = (b) => A.gBattleMons + b * BM.bytes;
const lua = (e, code) => e.lua(code);
// the hook's own record of one battler: "slot slot ...|fallbacks|answered" while the team is up, 'none' (and why) otherwise. The fallbacks
// leave out the turns without a damaging move
const hookLua = (b) => `local a = coop.client.aiplus; local h = a and a.team and a.team.hooks[${b}]; if not h then return "none" .. (a and a.failed and " (not started)" or "") end; `
  + 'local out = {}; for _, x in ipairs(h.log) do if x.kind == "pick" then out[#out + 1] = tostring(x.idx) end end; '
  + 'local why, bad = {}, h.stats.fallback; for k, n in pairs(h.stats.whyd) do why[#why + 1] = k .. " x" .. n; if k == "search_no_damaging_move" then bad = bad - n end end; '
  + 'return table.concat(out, " ") .. "|" .. bad .. " " .. table.concat(why, ", ") .. "|" .. h.stats.answered';

async function extremePlus(d) {
  for (const [k, v] of [['ai_plus', 'true'], ['ai_level', '"extreme"']]) {
    const ok = await lua(d.A, `return tostring((coop.client:set_rule("${k}", ${v})))`);
    if (ok !== 'true') throw new Error(`set_rule ${k} = ${v}: ${ok}`);
  }
  return (await d.until(async () => (await lua(d.B, 'return tostring(coop.client:_rules().ai_level)')) === 'extreme', { max: 600 })) >= 0;
}

// The turns of one battle, `first` being the battler whose trainer runs out first. Returns what was seen in the master.
async function play(d, first) {
  const second = 4 - first;
  const now = { 1: await slotOf(d.A, 1), 3: await slotOf(d.A, 3) };
  const own = ownHalves(now);
  const seen = { own, lead: { ...now }, seq: [], hook: { 1: 'none', 3: 'none' }, held: [], emptied: null, turns: 0 };
  let hold = 0, was = false;
  for (let n = 0; n < 3000 && seen.turns <= TURNS; n++) {
    const outcome = await d.A.r8(OUTCOME);
    if ((await inOverworld(d.A)) && (await inOverworld(d.B)) && (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil') break;
    if (outcome === 0 && (await pairState(d.A)) === 'battle' && (await inMain(d.A))) {
      for (const b of FOES) {
        const slot = await slotOf(d.A, b);
        if (slot !== now[b]) { seen.seq.push({ b, slot }); now[b] = slot; }
        const h = await lua(d.A, hookLua(b));
        if (h !== 'none') seen.hook[b] = h;
      }
      const is = await turnSelect(d);
      if (is && !was) { // a new turn: nobody has chosen yet
        seen.turns++;
        const absent = await d.A.r8(ABSENT);
        const left = benched(await halfHp(d.A, own[first]), own[first], seen.lead[second]);
        const firstOut = left.every((hp) => hp === 0);
        if (firstOut) {
          seen.emptied ??= { turn: seen.turns, otherHp: benched(await halfHp(d.A, own[second]), own[second], seen.lead[first]) };
          seen.held.push({ slot: await slotOf(d.A, first), absent: (absent >> first) & 1 });
        }
        await enemyMoves(d, GROWL);
        for (const b of [0, 2]) await d.A.w16(bmon(b) + BM.hp, await d.A.r16(bmon(b) + BM.maxHp));
        // two quiet turns with the first trainer out and the second untouched, then the second one's
        const victim = !firstOut ? first : hold++ < 2 ? null : second;
        if (victim !== null && !((absent >> victim) & 1)) {
          await d.A.w16(bmon(victim) + BM.hp, 1);
          await d.A.w32(bmon(victim) + STATUS1, POISON);
        }
      }
      was = is;
    }
    for (const e of [d.A, d.B]) {
      if (await inOverworld(e)) continue;
      for (const b of [0, 2]) { await e.w8(ACTION_CURSOR + b, 0); await e.w8(MOVE_CURSOR + b, 1); }
      await e.keys(KEY.A);
    }
    await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
  }
  await d.step(60);
  return seen;
}

async function run(t, states, first) {
  const second = 4 - first, tag = `(battler ${first} first)`;
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const mv = [[GROWL, 40], [GROWL, 40]];
    await giveOwn(d.A, strong(SPECIES.TREECKO, mv)); await giveOwn(d.B, strong(SPECIES.MUDKIP, mv));
    const synced = await extremePlus(d);
    const turn = await startBattle(d);
    const flags = await d.A.r32(TYPE_FLAGS);
    const lead = { 1: await slotOf(d.A, 1), 3: await slotOf(d.A, 3) };
    const ids = await lua(d.A, 'return coop.client.box:u16("PB_SHOW_A") .. " " .. coop.client.box:u16("PB_SHOW_B")');
    const two = turn && (flags & SPLIT) === SPLIT && half(lead[1]) !== half(lead[3]) && new Set(ids.split(' ')).size === 2;
    t.check(`${tag} a pair battle against two trainers, the two opponents in different halves of gEnemyParty`, synced && two,
      `turn ${turn}, flags 0x${flags.toString(16)}, battler 1 slot ${lead[1]}, battler 3 slot ${lead[3]}, trainers ${ids}, rules in B ${synced}`);
    if (!two) return;

    // two more Pokémon per trainer, in both games: the second trainer's far stronger than anything of the first
    const own = ownHalves(lead);
    for (const b of FOES) {
      const weak = b === first;
      for (let slot = 3 * own[b]; slot < 3 * own[b] + 3; slot++) {
        if (slot === lead[1] || slot === lead[3]) continue;
        for (const e of [d.A, d.B]) {
          await givePokemon(e, { species: SPECIES.TREECKO, slot, base: ENEMY, moves: [[TACKLE, 35]], ...(weak
            ? { level: 5, exp: 135, hp: 20, stat: 10 } : { level: 100, exp: 1059860, hp: 300, stat: 500 }) });
        }
      }
    }
    const hpA = [...await halfHp(d.A, 0), ...await halfHp(d.A, 1)], hpB = [...await halfHp(d.B, 0), ...await halfHp(d.B, 1)];
    t.check(`${tag} invented setup: six opposing Pokémon alive, the same in both games`, hpA.every((h) => h > 0) && hpA.join() === hpB.join(),
      `A ${hpA.join(',')}; B ${hpB.join(',')}`);

    const s = await play(d, first);
    const seq = s.seq.map((x) => `(${x.b},${x.slot})`).join(' ') || 'none';
    const context = `battler 1 half ${s.own[1]} (lead ${s.lead[1]}), battler 3 half ${s.own[3]} (lead ${s.lead[3]}); (battler, slot): ${seq}; ${s.turns} turns`;
    const of = (b) => s.seq.filter((x) => x.b === b).map((x) => x.slot);
    const bench = (b) => [0, 1, 2].map((i) => 3 * s.own[b] + i).filter((i) => i !== s.lead[1] && i !== s.lead[3]).join(',');

    // every Pokémon of its own bench came in; with Radical Red's crossed leads the one the other battler led with may come too, and the
    // opponents' own AI may switch one back and forth
    const sentBench = (sent, b) => bench(b).split(',').every((i) => sent.includes(Number(i))) && sent.every((i) => half(i) === s.own[b]);

    // (the check the library without H:split_parties fails: battler `first` takes the stronger trainer's bench)
    const strays = s.seq.filter((x) => half(x.slot) !== s.own[x.b]);
    t.check(`${tag} every Pokémon sent in is of its battler's own trainer`, s.seq.length > 0 && strays.length === 0,
      `${strays.length ? `OF THE OTHER TRAINER: ${strays.map((x) => `(${x.b},${x.slot})`).join(' ')}; ` : ''}${context}`);
    t.check(`${tag} battler ${first}'s trainer runs out while battler ${second}'s still has its Pokémon`,
      !!s.emptied && s.emptied.otherHp.every((h) => h > 0) && sentBench(of(first), first),
      `emptied ${JSON.stringify(s.emptied)}; battler ${first} sent ${of(first).join(',')}, own bench ${bench(first)}; ${context}`);
    const stayed = s.held.length >= 3 && s.held.every((h) => h.absent === 1 && h.slot === s.held[0].slot);
    t.check(`${tag} then battler ${first} stays empty while battler ${second} replaces its own`, stayed && sentBench(of(second), second),
      `at each later turn (slot/absent): ${s.held.map((h) => `${h.slot}/${h.absent}`).join(' ')}; battler ${second} sent ${of(second).join(',')}, own bench ${bench(second)}; ${context}`);

    const picks = {}, falls = {};
    for (const b of FOES) {
      const [p = '', f = ''] = s.hook[b].startsWith('none') ? [] : s.hook[b].split('|');
      picks[b] = p; falls[b] = f.trim();
    }
    // on a turn with no damaging move the game's own AI plays, and Radical Red's may switch: at most one change of slot per such turn is its own
    const decided = FOES.every((b) => {
      const sent = of(b).map(String), mine = picks[b].split(' ').filter(Boolean);
      let k = 0; for (const x of sent) if (x === mine[k]) k++;
      return !s.hook[b].startsWith('none') && k === mine.length && sent.length - mine.length <= Number(/no_damaging_move x(\d+)/.exec(falls[b])?.[1] ?? 0) &&
        Number(falls[b].split(' ')[0]) === 0;
    });
    t.check(`${tag} Extreme+ chose every one of them but the game's own on turns with no damaging move, with no other fallback`, s.seq.length > 0 && decided,
      FOES.map((b) => `battler ${b}: hook (picks|fallbacks|answered) ${s.hook[b]}, seen ${of(b).join(' ') || 'none'}`).join('; '));

    const a = await last(d.A), b = await last(d.B);
    t.check(`${tag} the battle ends normally: won in both games, both in the world`,
      a === '1' && b === '1' && (await inOverworld(d.A)) && (await inOverworld(d.B)), `result A ${a}, B ${b}${a === '1' ? '' : `; ${await d.diag()}`}`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  for (const first of FOES) {
    if (process.env.COOP_EXTREME_TWO && process.env.COOP_EXTREME_TWO !== String(first)) continue;
    await run(t, states, first);
  }
}
