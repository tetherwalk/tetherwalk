// SPDX-License-Identifier: GPL-3.0-or-later

// Forced battle loss for the walked playthroughs: FAINT=host|guest|both FAINT_LEG=<leg id> FAINT_MAP=<group.map>. While that
// leg is on that map and the player has not fought a trainer yet, its team keeps 1 HP, so the next trainer battle there is lost.
// With host or guest the other player's lead is made strong, so only the chosen one faints.
// The walk then goes on by key presses as usual, which shows whether the two players can still meet and play.
import { MON, PLAYER_PARTY } from './game.mjs';
import { sym } from './addr.mjs';

const WHO = process.env.FAINT, LEG = process.env.FAINT_LEG, MAP = process.env.FAINT_MAP;
// FAINT_NEAR=x,y,r: only within r tiles of (x, y), so a wild battle on the way is not lost instead
const NEAR = process.env.FAINT_NEAR?.split(',').map(Number);
export const faintTag = WHO ? `-faint-${WHO}-${LEG}` : '';
const TRAINER = 8; // BATTLE_TYPE_TRAINER

export async function faint(leg, k, e, s, me) {
  if (!WHO) return;
  // where each player is each time a battle is over (a whiteout shows as a Center or home, lead healed)
  if (!s.ow) me.sawBattle = true;
  else if (me.sawBattle && s.free) { me.sawBattle = false; console.log(`END ${e.name}: free at ${s.p.group}.${s.p.map} (${s.p.x},${s.p.y}) lead ${s.lead?.hp}/${s.lead?.maxHp}`); }
  const loses = WHO === 'both' || WHO === ['host', 'guest'][k];
  const stat = async (list, v) => { for (const i of list) await e.w16(PLAYER_PARTY + MON.hp + 2 * i, v); };
  // halfwords from the HP field (pret struct Pokemon): 0 HP, 1 max HP, 2 attack, 3 defense, 4 speed, 5 sp. attack, 6 sp. defense
  // the one that stays is kept strong for the whole leg (not its HP: a level-up would wrap it), so it does not lose by itself
  if (!loses && leg.id === LEG && s.ow && s.lead?.hp) { await stat([2, 3, 5, 6], Number(process.env.FAINT_STRONG ?? 250)); await stat([4], 1); }
  if (leg.id !== LEG || me.faced) return;
  if (!s.ow) {
    if ((me.weak || !loses) && `${s.p.group}.${s.p.map}` === MAP && (await e.r32(sym('gBattleTypeFlags'))) & TRAINER) { me.faced = true; leg.heal = undefined; console.log(`FAINT ${e.name}: trainer battle entered`); }
    return;
  }
  if (`${s.p.group}.${s.p.map}` !== MAP || !s.lead?.hp || !loses) return;
  if (NEAR && Math.max(Math.abs(s.p.x - NEAR[0]), Math.abs(s.p.y - NEAR[1])) > NEAR[2]) return;
  leg.heal = false; // Emerald's walk would go off to heal the 1 HP first
  // 1 HP, and nothing to win with
  for (let i = 0; i < s.count; i++) await stat([0, 2, 3, 4, 5, 6].map((h) => h + i * MON.bytes / 2), 1);
  me.weak = true;
}

// The two find each other again by walking: one stands, the other walks up to it (done for both within two tiles).
// FAINT_WALK=host: the host walks (when the guest is the one a story moment holds until its partner is there)
const W = process.env.FAINT_WALK === 'host' ? 0 : 1;
const near = (a, b) => a && b && a.map === b.map && Math.abs(a.x - b.x) + Math.abs(a.y - b.y) <= 2;
export const meet = {
  id: 'meet', title: 'one walks to the other', frames: 60 * 60 * 25, heal: false,
  want: (ctx, k, s) => {
    (ctx.seenAt ??= [])[k] = { map: s.map, x: s.x, y: s.y };
    const host = ctx.seenAt[1 - W], M = process.env.FAINT_MEET;
    // first both to one town (the walk cannot plan a path into someone's bedroom), then the guest up to the host
    if (M && !(host?.map === M && ctx.seenAt[W]?.map === M)) return s.map === M ? null : { walk: (t) => t.map === M, id: `map ${M}` };
    return k !== W || !host || near(host, ctx.seenAt[W]) ? null : { walk: (t) => near({ map: t.map, x: t.x, y: t.y }, host) && !(t.x === host.x && t.y === host.y), id: `meet ${host.map} ${host.x},${host.y}` };
  },
  done: (ctx) => near(ctx.seenAt?.[0], ctx.seenAt?.[1]),
};
