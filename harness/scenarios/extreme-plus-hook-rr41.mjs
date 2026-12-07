// SPDX-License-Identifier: GPL-3.0-or-later

// extreme-plus-hook on Radical Red 4.1:
// Extreme+'s decision hook (lua/lib/aiplus_hook.lua, the doubles team of extreme-plus-hook's (D) rows) on CFRU's controller, in seeded pair (doubles)
// trainer battles. The hook parks the opponent battlers and answers CHOOSEACTION, CHOOSEMOVE and CHOOSEPOKEMON; its CHOOSEMOVE reply is
// CFRU's own 8 bytes (EmitMoveChosen: [0x21, 10, slot, target, mega, ultra, z, dmax], proven by a private spike) with
// the four side requests zero, and a battler whose request says it may Mega Evolve is handed back to CFRU's AI, which plays the Mega.
// Per battle (COOP_XRR2_N, default 50, seed COOP_XRR2_SEED, default 3142; the first battle is the Mega trainer of MEGA below):
//   - it ends (no crash, no timeout), the hook raised no error and the engine never asked a battler again in the same selection
//     (x3fb_asked: a refused reply);
//   - every move reply the hook wrote is CFRU's size (8 bytes), none the vanilla 4;
//   - CFRU's side state stays coherent: for the opponent battlers, no Ultra Burst, Z-move or Dynamax request is ever set, and a Mega
//     request is set only for a battler the hook handed to CFRU's AI with canMegaEvolve set (a stray byte of an earlier reply would show
//     here);
//   - in the Mega trainer's battle, CFRU's AI Mega Evolves an opponent battler (its species changes, same party slot) after the hook's
//     "mega" fallback.
// The fallbacks are counted by kind (notes). Invented memory setup: the arena's own (extreme-plus-hook's doubles rows).
import { arena } from '../arena.mjs';
import { sym, K, REC } from '../lib/addr.mjs';
import { BM } from '../lib/game.mjs';
import { EXTREME, x3DoublesLua, notesOf } from './extreme-plus-hook.mjs';

export const title = 'Extreme+ on Radical Red (bench only): the hook answers CFRU\'s controller in pair battles, its move reply is CFRU\'s 8 bytes, a Mega stays CFRU\'s';
export const unlocked = true;
export const ROMS = ['rr41'];
export function skip() {
  if (!K.CFRU_MOVE_REPLY || !K.CFRU_CMS_MEGA) return `no CFRU controller reply on ${REC.id} (Radical Red 4.1 only)`;
  if (!K.CFRU_ORACLE || !K.CFRU_NEW_BS) return `no damage oracle or CFRU battle struct on ${REC.id}`;
  return undefined;
}

const N = Number(process.env.COOP_XRR2_N ?? 50);
const SEED = Number(process.env.COOP_XRR2_SEED ?? 3142);
// a trainer whose two leads hold Mega Stones (read from the image's trainer parties and item names: trainer 22, Salamencite and
// Aggronite); the rest of the set is the default doubles draw. Trainer 21 (a Lopunnite lead) was tried and CFRU never offered it a Mega
// (canMegaEvolve stays 0 in its requests): CFRU's choice, not the hook's (X-RR2 notes)
const MEGA = [22];
// CFRU's battle struct (gNewBS, a pointer at K.CFRU_NEW_BS): the per-battler side requests its turn selection ORs bytes 4..7 of the move
// reply into (CFRU's reader at the B_ACTION_USE_MOVE case: megaData.chosen, ultraData.chosen, zMoveData.toBeUsed, dynamaxData.toBeUsed)
const SIDE = { mega: 0x174, ultra: 0x188, z: 0x190, dmax: 0x19E };

const WATCH = `
local NBS, MONS, PIDX = ${K.CFRU_NEW_BS}, ${sym('gBattleMons')}, ${sym('gBattlerPartyIndexes')}
local SIDE, BMB, BMS = { mega = ${SIDE.mega}, ultra = ${SIDE.ultra}, z = ${SIDE.z}, dmax = ${SIDE.dmax} }, ${BM.bytes}, ${BM.species}
local REPLY = ${K.CFRU_MOVE_REPLY}
local r8, r16, r32 = function(a) return emu:read8(a) end, function(a) return emu:read16(a) end, function(a) return emu:read32(a) end
local prev = ARENA.hook
local W = {}
ARENA.hook = function(S, ...)
  if prev then prev(S, ...) end
  local T = X3D and X3D.team
  if not T then return end
  if W.S ~= S then
    W.S, W.mon = S, {}
    -- each opponent hook's move replies, by size (the CHOOSEMOVE answer: TWORETURNVALUES, then 10)
    for _, h in pairs(T.hooks) do
      local orig = h.answer
      h.answer = function(self, bytes)
        if bytes[1] == 33 and bytes[2] == 10 then
          local k = #bytes == REPLY and "xrr8" or "xrrbad"
          S.notes[k] = (S.notes[k] or 0) + 1
          for i = 5, #bytes do if bytes[i] ~= 0 then S.notes.xrrside = (S.notes.xrrside or 0) + 1 end end
        end
        return orig(self, bytes)
      end
    end
  end
  local n = 0
  for _, h in pairs(T.hooks) do n = n + (h.stats.mega or 0) end
  if n > 0 then S.notes.xrrmegafb = n end
  local p = r32(NBS)
  for _, b in ipairs({ 1, 3 }) do
    local h = T.hooks[b]
    if p >> 24 == 2 then
      if r8(p + SIDE.ultra + b) ~= 0 or r8(p + SIDE.z + b) ~= 0 or r8(p + SIDE.dmax + b) ~= 0 then S.notes.xrrzmax = 1 end
      if r8(p + SIDE.mega + b) ~= 0 and (not h or (h.stats.mega or 0) == 0) then S.notes.xrrstray = 1 end
    end
    -- a native Mega: the battler's species changes while its party slot does not, after the hook handed it to CFRU's AI (any other
    -- species change, the battle's first fill of a slot that kept the last battle's species or a form change, is xrrform)
    local sp, pi = r16(MONS + b * BMB + BMS), r16(PIDX + b * 2)
    local m = W.mon[b]
    if sp ~= 0 then
      if m and m.pi == pi and m.sp ~= sp and not m.evolved then
        m.evolved = true
        local k = (h and (h.stats.mega or 0) > 0) and "xrrmega" or "xrrform"
        S.notes[k] = (S.notes[k] or 0) + 1
      end
      if not m or m.pi ~= pi then W.mon[b] = { pi = pi, sp = sp } end
    end
  end
end
return "ok"`;

export default async function (t, states) {
  const draw = (table, r) => { const ok = table.filter((x) => x.party && x.size >= 2 && x.size <= 4); return ok[Math.floor(r() * ok.length)].id; };
  let i = 0;
  const pick = (table, r) => (i < MEGA.length ? MEGA[i++] : draw(table, r));
  const r = await arena({ state: states.littleroot, mode: 'doubles', n: N, seed: SEED, maxParty: 4, pick, enemy: { flags: EXTREME },
    player: { flags: EXTREME }, lua: [x3DoublesLua({}), WATCH], name: 'extreme-plus-hook-rr41' });
  const ns = r.results.map((x) => notesOf(x.notes));
  const sum = (k) => ns.reduce((s, x) => s + (x[k] || 0), 0);
  for (const x of r.results) t.note(`#${x.i} trainer ${x.trainer}: ${x.res} in ${x.turns} turns (${x.notes})`);
  const ended = r.results.filter((x) => x.res === 'won' || x.res === 'lost' || x.res === 'drew').length;
  const kinds = {};
  for (const x of ns) for (const [k, v] of Object.entries(x)) if (k.startsWith('x3fb_')) kinds[k.slice(5)] = (kinds[k.slice(5)] || 0) + v;
  const fb = Object.entries(kinds).map(([k, v]) => `${k} ${v}`).join(', ') || 'none';
  t.note(`${r.n} battles: ${ended} ended, ${r.crashes} crashed, ${r.timeouts} timed out, ${r.stalls} stalled; ${sum('x3ans')} answers, ${sum('x3fb')} fallbacks (${fb}); ` +
    `move replies ${sum('xrr8')} of ${K.CFRU_MOVE_REPLY} bytes, ${sum('xrrbad')} of another size; Mega fallbacks ${sum('xrrmegafb')}, native Megas ${sum('xrrmega')}, other species changes ${sum('xrrform')}`);
  t.check(`${r.n} pair battles end: no crash, no timeout`, r.n === N && r.crashes === 0 && r.timeouts === 0 && ended + r.stalls === r.n,
    `${ended} ended, ${r.stalls} stalled, ${r.crashes} crashed, ${r.timeouts} timed out`);
  t.check('the hook answers on CFRU\'s controller, with no hook error and no refused reply (asked again in the same selection)',
    sum('x3ans') > 0 && sum('x3err') === 0 && (kinds.asked || 0) === 0, `${sum('x3ans')} answers, ${sum('x3err')} errors, ${kinds.asked || 0} refused`);
  t.check(`every move reply is CFRU's ${K.CFRU_MOVE_REPLY} bytes with the side requests zero`,
    sum('xrr8') > 0 && sum('xrrbad') === 0 && sum('xrrside') === 0, `${sum('xrr8')} ok, ${sum('xrrbad')} other size, ${sum('xrrside')} with a side byte`);
  t.check('CFRU\'s side state stays coherent: no Ultra Burst, Z-move or Dynamax request on the opponent side, no Mega request the hook did not hand over',
    sum('xrrzmax') === 0 && sum('xrrstray') === 0, `${sum('xrrzmax')} battles with a Z/Ultra/Dynamax request, ${sum('xrrstray')} with a stray Mega request`);
  const mega = r.results.slice(0, MEGA.length).map((x) => notesOf(x.notes));
  t.check(`the Mega trainer's battle (${MEGA.join(', ')}) plays its Mega through CFRU's AI: the hook hands the choice over, the species changes`,
    mega.length === MEGA.length && mega.every((x) => (x.xrrmegafb || 0) > 0 && (x.xrrmega || 0) > 0),
    mega.map((x, k) => `trainer ${MEGA[k]}: ${x.xrrmegafb || 0} handed over, ${x.xrrmega || 0} Mega`).join('; '));
}
