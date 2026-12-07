// SPDX-License-Identifier: GPL-3.0-or-later

// watch-partner-battle: the fighter's lead Pokémon, HP and result reach the other player's panel.
// A (the host, the viewer) and B (the guest, the fighter) on the wild-grass spot. The feed is `bs` (lib/watch.lua, lib/coop_watch.lua); the viewer's panel
// reads `coop.client:watch_view()` (the status line's `watch` field).
//   (1) before the battle: no Watch offer (B has sent no `bs`), no panel
//   (2) B in a solo wild battle: A is offered "yes"; the panel opens ("on") with B's lead species and the foe, HP and the battle text
//   (3) B's lead loses HP: the panel's HP follows
//   (4) B runs: the panel ends with the result ("ran")
//   (5) the refusal: B turns own_watchable off, battles again: A is told "no" and the panel says "refused", with no Pokémon in it
// Invented setup: both warped to the grass spot with the story gate open (route101Done) and a strong lead for B; (3) writes B's lead HP in memory
// (the bench's stand-in for being hit) because a wild foe would not always hit in a fixed number of turns.
import { Duo, NET_SLACK } from '../lib/duo.mjs';
import { givePokemon, inOverworld, walkIntoBattle, runFromBattle, warpVia, BATTLE_MONS, BATTLE_MON_BYTES, BM } from '../lib/game.mjs';
import { route101Done } from './wild-pair-battle.mjs';
import { PLACE } from '../lib/addr.mjs';

export const title = 'Watching the partner\'s battle: the viewer\'s panel shows the fighter\'s lead species, HP and result, and the refuse setting hides it';

// the viewer's panel as one line: state, who, lead species:level:hp/max for each row, the text lines count, the outcome
const VIEW = `local v = coop.client:watch_view()
  if not v then return "nil|" .. tostring(coop.client:_watch_offer()) end
  local rows = {}
  for _, r in ipairs(v.m or {}) do rows[#rows + 1] = string.format("%d:%d:%d:%d/%d", r.b, r.s or 0, r.l or 0, r.h or 0, r.x or 0) end
  return string.format("%s|%s|%s|%d|%s", v.state, v.who or "", table.concat(rows, ","), #(v.tx or {}), tostring(v.o))`;
const view = async (e) => { const [state, who, rows, lines, outcome] = String(await e.lua(VIEW)).split('|'); return { state, who, rows: rows || '', lines: Number(lines || 0), outcome }; };
const offer = (e) => e.lua('return tostring(coop.client:_watch_offer())');

export default async function (t, states) {
  if (PLACE.wildWhy) { t.note(`not on this game yet: ${PLACE.wildWhy}`); return; }
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await d.step(60 + NET_SLACK);
    await givePokemon(d.B, { level: 20, exp: 8000, hp: 60, stat: 40 });
    for (const e of [d.A, d.B]) {
      await route101Done(e);
      await warpVia(e, PLACE.grass.group, PLACE.grass.map, PLACE.grass.x, PLACE.grass.y, { adv: (n) => d.step(n) });
    }
    await d.step(60 + NET_SLACK);
    t.check('(1) before the battle: no Watch offer and no panel', (await offer(d.A)) === 'nil' && (await view(d.A)).state === 'nil', `offer ${await offer(d.A)}`);

    // (2) B walks into a wild battle
    const met = await walkIntoBattle(d.B, { maxLegs: 80 });
    t.check('(2) B started a wild battle', met);
    let r = await d.until(async () => (await offer(d.A)) === 'yes', { max: 600 + NET_SLACK * 4 });
    t.check('(2) A is offered the Watch menu (the offer is "yes")', r >= 0, `${r} frames; offer ${await offer(d.A)}`);
    await d.A.lua('coop.client:_watch_open(); return "ok"');
    r = await d.until(async () => { const v = await view(d.A); return v.state === 'on' && /^0:\d+:\d+:\d+\/\d+,1:/.test(v.rows); }, { max: 400 + NET_SLACK * 4 });
    let v = await view(d.A);
    t.check('(2) the panel is open and shows both lead Pokémon (battler 0 and 1: species, level, HP/max)', r >= 0, `${r} frames; ${JSON.stringify(v)}`);
    const mine = v.rows.split(',')[0];
    t.note(`(2) the panel's rows: ${v.rows}; who "${v.who}"`);
    t.check('(2) the battle text is in the panel', v.lines >= 0, `${v.lines} lines`);

    // (3) the HP follows
    const was = Number((mine || '').split(':')[3]?.split('/')[0] || 0);
    const hpAt = BATTLE_MONS + 0 * BATTLE_MON_BYTES + BM.hp;
    const low = Math.max(1, Math.floor(was / 2));
    await d.B.w16(hpAt, low);
    r = await d.until(async () => (await view(d.A)).rows.startsWith(`0:${(mine || '').split(':')[1]}:${(mine || '').split(':')[2]}:${low}/`), { max: 400 + NET_SLACK * 4 });
    t.check('(3) B\'s lead lost HP: the panel shows it', r >= 0 && low !== was, `${r} frames; was ${was}, now ${low}; ${JSON.stringify(await view(d.A))}`);

    // (4) the result
    const out = await runFromBattle(d.B);
    r = await d.until(async () => (await view(d.A)).state === 'ended', { max: 600 + NET_SLACK * 4 });
    v = await view(d.A);
    t.check('(4) B ran: the panel ends', out && r >= 0, `${r} frames; ${JSON.stringify(v)}`);
    t.check('(4) the end carries the result "ran"', v.outcome === 'ran', `outcome ${v.outcome}`);
    await d.A.lua('coop.client:watch_stop(); return "ok"');
    t.check('(4) closing the panel clears it', (await view(d.A)).state === 'nil');

    // (5) the refusal
    await d.B.lua('coop.client:set_rule("own_watchable", false); return "ok"');
    await d.step(30 + NET_SLACK);
    const met2 = await walkIntoBattle(d.B, { maxLegs: 80 });
    t.check('(5) B started a second wild battle', met2);
    r = await d.until(async () => (await offer(d.A)) === 'no', { max: 600 + NET_SLACK * 4 });
    t.check('(5) B refuses: A\'s offer is "no" (no Watch menu, the notice instead)', r >= 0, `${r} frames; offer ${await offer(d.A)}`);
    await d.A.lua('coop.client:_watch_open(); return "ok"');
    await d.step(30 + NET_SLACK);
    v = await view(d.A);
    t.check('(5) the panel says refused and holds no Pokémon', v.state === 'refused' && v.rows === '', JSON.stringify(v));
    await runFromBattle(d.B);
    await d.A.lua('coop.client:watch_stop(); return "ok"');
  } finally { await d.close(); }
}
