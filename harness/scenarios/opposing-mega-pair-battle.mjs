// SPDX-License-Identifier: GPL-3.0-or-later

// opposing-mega-pair-battle: an opposing Mega Evolution in a pair battle on a CFRU hack, the
// case that froze a game's double trainer battles (row 15.2, a rival's Mega Evolution and then a KO). CFRU starts its Mega
// script with BattleScriptExecute (no push) and ends it with end3 (a pop): an empty battle scripts stack wraps to 255 and a later
// `return` reads past the 8 slots. Two guards exist: Radical Red's stub replaces BattleScriptPop in the pair battle so an empty stack
// stays empty (bs_pop, patches/games/frlg.c), and the client puts a size past the slots back to 0 each battle frame on any
// CFRU game (Pair:watch_scripts_stack, lua/lib/pair.lua). mega-evolution-pair-battle covers the player's own Mega Evolution; this one the AI's.
// Checks: (1) the opponents' leads in the master's battle are the Mega-capable species holding its stone; (2) after turn 1 both are
// the Mega form (one per trainer); (3) at every frame's end from turn 1 to the end of the battle the master's battle scripts stack is
// within its 8 slots (a frame callback added after the client's, so it sees what the next frame starts from), with the count of
// underflows the client put right (a CFRU game 2, one per Mega; Radical Red 0: bs_pop never lets it wrap); (4) fought to the end, both
// games are back in the overworld with the pair closed, the same result and each its own team.
// COOP_OPPOSING_MEGA_PAIR_BATTLE_NOGUARD=1 switches the client's guard off in both games (the measurement): a CFRU game is then red at (3) and (4) (the master's
// battle never ends); Radical Red stays green, its stack never past 1 (bs_pop). With bs_pop's line also taken out of
// lua/data/rr41/expected.lua (not installed) Radical Red is red the same way; with only bs_pop out, the client's guard puts 2 right.
// Runs on a record with PLACE.mega (a CFRU hack); anywhere else it SKIPs.
//   COOP_ROM=<FireRed English rev0> COOP_PATCH=<"Radical Red v4.1.ups"> COOP_LOCAL=.local-rr41 node harness/run.mjs opposing-mega-pair-battle
// Invented memory setup (it does not exist in the game): A's level 50 Mudkip and B's Treecko (Growl, Tackle); every Pokémon of the
// opponents' party made PLACE.mega's species holding its stone while the battle is set up; the opponents only with Growl; the players
// use Growl on turn 1 so both Mega forms are on the field after it.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, BM, inOverworld, giveOwn } from '../lib/game.mjs';
import { PLACE, SPECIES, sym } from '../lib/addr.mjs';
import { strong, enemyMoves, waitTurn, chooseMove, fightToEnd, last, party, pairState, turnSelect, GROWL, TACKLE } from './pair-battle-switches.mjs';

export const title = 'an opposing Mega Evolution in a pair battle on a CFRU hack: the battle scripts stack stays within its slots and the battle ends in both games';
export const unlocked = true;
export function skip() {
  if (!PLACE.mega) return 'needs a game whose battle engine has Mega Evolution (PLACE.mega: CFRU hacks)';
  return undefined;
}

const RESOURCES = skip() ? 0 : sym('gBattleResources');
const BM_ITEM = 0x2e; // struct BattlePokemon: heldItem (pret's FireRed layout, CFRU's base)
// gBattleResources->battleScriptsStack (+8): 8 pointers, then the size byte (+0x20); struct Pokemon: CFRU keeps Growth in the clear
// at +32 (species, then held item) and the checksum of the 48 substructure bytes at +28
const SS_SIZE = 0x20, SS_SLOTS = 8, MON_BYTES = 100, GROWTH = 32, CHECKSUM = 28;
const { MUDKIP, TREECKO } = SPECIES;

// In the master: each frame of the battle, the largest stack size seen at a frame's end and how many frames ended past the slots
const probeLua = () => `
if not p262 then
  p262 = {}
  callbacks:add("frame", function()
    if not p262.on then return end
    p262.frames = p262.frames + 1
    local r = emu:read32(${RESOURCES})
    if r == 0 then return end
    local st = emu:read32(r + 8)
    if st == 0 then return end
    local n = emu:read8(st + ${SS_SIZE})
    if n > p262.max then p262.max = n end
    if n > ${SS_SLOTS} then p262.over = p262.over + 1 end
  end)
end
p262.on, p262.frames, p262.max, p262.over = false, 0, 0, 0
return "ok"`;
const fixed = (e) => e.lua('local p = coop.client.pair; return tostring(p and p.stack_fixed or 0)');

export default async function (t, states) {
  const M = PLACE.mega;
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const mv = [[GROWL, 40], [TACKLE, 35]]; // Tackle in slot 1: fightToEnd's move cursor
    await giveOwn(d.A, strong(MUDKIP, mv));
    await giveOwn(d.B, strong(TREECKO, mv));
    t.note(`invented setup: A with a level 50 Mudkip, B with a level 50 Treecko (Growl, Tackle); every opponent a ${M.names}, only with Growl`);
    await d.A.lua(probeLua());
    // the opponents' party is built and then split into the trainers' halves while the battle is set up: each Pokémon in it is made
    // the Mega-capable species holding its stone, again at each look, until the battle's own copy (gBattleMons) holds it
    let writes = 0;
    const megaParty = async () => {
      for (let k = 0; k < 6; k++) {
        const at = A.gEnemyParty + k * MON_BYTES, m = Buffer.from(await d.A.rr(at, MON_BYTES));
        const sp = m.readUInt16LE(GROWTH);
        if (!sp || (sp === M.species && m.readUInt16LE(GROWTH + 2) === M.item)) continue;
        m.writeUInt16LE(M.species, GROWTH); m.writeUInt16LE(M.item, GROWTH + 2);
        let sum = 0;
        for (let i = GROWTH; i < GROWTH + 48; i += 2) sum = (sum + m.readUInt16LE(i)) & 0xffff;
        m.writeUInt16LE(sum, CHECKSUM);
        for (let i = 0; i < MON_BYTES; i += 4) await d.A.w32(at + i, m.readUInt32LE(i));
        writes++;
      }
    };
    const onField = async (b) => [await d.A.r16(A.gBattleMons + b * BM.bytes), await d.A.r16(A.gBattleMons + b * BM.bytes + BM_ITEM)];
    for (const [dir, k] of PLACE.trainer.sight) await d.walk(d.A, dir, k); // startBattle's walk (pair-battle-switches), the party written meanwhile
    for (let i = 0; i < 60 && (await pairState(d.A)) !== 'battle'; i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    await d.until(async () => { await megaParty(); return (await onField(1))[0] === M.species || turnSelect(d); }, { max: 3600 });
    const ok = await waitTurn(d);
    await enemyMoves(d, GROWL);
    const lead1 = await onField(1), lead3 = await onField(3);
    t.check(`(1) the opponents' leads in the master's battle are ${M.names}`,
      ok && [lead1, lead3].every(([s, it]) => s === M.species && it === M.item),
      `battler 1 ${lead1.join('/')}, battler 3 ${lead3.join('/')} (species/item; want ${M.species}/${M.item}); party writes ${writes}`);
    if (process.env.COOP_OPPOSING_MEGA_PAIR_BATTLE_NOGUARD) for (const e of [d.A, d.B]) await e.lua('coop.client.pair.watch_scripts_stack = function() end; return "ok"');
    await d.A.lua('opposing-mega-pair-battle.on = true; return "ok"');
    await chooseMove(d, d.A, 0, 0); // Growl: both opponents are still on the field after turn 1
    await chooseMove(d, d.B, 2, 0);
    await waitTurn(d, { fresh: true });
    const mega1 = (await onField(1))[0], mega3 = (await onField(3))[0], n0 = await fixed(d.A);
    t.check('(2) after turn 1 both opponents are the Mega form in the master\'s battle', mega1 === M.into && mega3 === M.into,
      `battler 1 ${mega1}, battler 3 ${mega3} (want ${M.into}); underflows the client put right so far ${n0}`);
    const n = await fightToEnd(d, { max: 3000 });
    const probe = await d.A.lua('opposing-mega-pair-battle.on = false; return string.format("%d %d %d", p262.max, p262.over, p262.frames)');
    const [max, over, frames] = probe.split(' ').map(Number);
    t.check(`(3) at every frame's end of the battle the master's battle scripts stack is within its ${SS_SLOTS} slots`, frames > 0 && over === 0,
      `largest size ${max}, frames past the slots ${over} of ${frames}; underflows the client put right ${n0} by turn 2${process.env.COOP_OPPOSING_MEGA_PAIR_BATTLE_NOGUARD ? '; client guard OFF (COOP_OPPOSING_MEGA_PAIR_BATTLE_NOGUARD)' : ''}`);
    const owA = await inOverworld(d.A), owB = await inOverworld(d.B), sA = await pairState(d.A), sB = await pairState(d.B);
    const rA = await last(d.A), rB = await last(d.B), pA = await party(d.A), pB = await party(d.B);
    t.check('(4) both back in the overworld with the pair closed, the same result (won) and each its own team',
      owA && owB && sA === 'nil' && sB === 'nil' && rA === '1' && rB === '1' && pA === String(MUDKIP) && pB === String(TREECKO),
      `overworld A ${owA}, B ${owB}; pair A ${sA}, B ${sB}; result A ${rA}, B ${rB} (${n} presses); teams A ${pA}, B ${pB}${rA === '1' && rB === '1' ? '' : '; ' + await d.diag()}`);
  } finally { await d.close(); }
}
