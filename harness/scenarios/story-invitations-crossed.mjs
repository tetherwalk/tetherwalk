// SPDX-License-Identifier: GPL-3.0-or-later

// story-invitations-crossed: each player triggers a different story moment, in a different place, at the same time. Each is
// blocked and waits for the other, so neither would ever move: both are told once, with the place where the other one waits
// (note.invite_crossed_at), and never the form without a place.
// Invented setup (it does not exist in the game): each row's variable (tools/story-pre.mjs) written in both games, and each
// player put beside its trigger by the bench's teleport (story-case.mjs) before the two connect; then both step on the same frame.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { pos, posStr } from '../lib/game.mjs';
import { REC } from '../lib/addr.mjs';
import { msg, msgFmt, playerName } from '../lib/msg.mjs';
import { applyPre, teleport } from '../lib/story-case.mjs';
import { luaErrors } from '../lib/invariants.mjs';

export const title = 'crossed story invitations: two moments in two places, each player is told once where the other one waits';

// Coordinate triggers of the static story scan: map, tile, the variables that arm it, and the place's name as the game writes it
const EMERALD = [
  { group: 0, map: 9, tile: [11, 1], vars: { 0x4050: 1 }, zone: 'Littleroot Town' },
  { group: 0, map: 3, tile: [23, 20], vars: { 0x405a: 1 }, zone: 'Rustboro City' },
];
const FIRERED = [
  { group: 3, map: 0, tile: [12, 1], vars: { 0x4050: 0 }, zone: 'Pallet Town' },
  { group: 3, map: 3, tile: [22, 6], vars: { 0x4052: 0 }, zone: 'Cerulean City' },
];
// Radical Red: its own scene in Viridian City (PLACE.inviteScene's row) as the second moment
const RADICAL = [FIRERED[0], { group: 3, map: 1, tile: [21, 30], vars: { 0x507e: 0 }, zone: 'Viridian City' }];
const MOMENTS = { bpee: EMERALD, bpre: FIRERED, bpge: FIRERED, rr41: RADICAL }[REC.id];

export const skip = () => (MOMENTS ? undefined : `no pair of story moments is written for ${REC.id}`);

const NEIGH = [[0, 1, 'UP'], [0, -1, 'DOWN'], [1, 0, 'LEFT'], [-1, 0, 'RIGHT']]; // from (tx+dx, ty+dy) the key that steps onto the trigger

// Puts a player on a free tile beside its moment's trigger; returns the key that steps onto it
async function beside(d, e, m) {
  const [tx, ty] = m.tile;
  await teleport(d, e, m.group, m.map, tx, ty);
  for (const [dx, dy, key] of NEIGH) {
    if ((await e.lua(`return tostring(require("lib.follow").walkable(coop.client.env.mem, ${tx + dx}, ${ty + dy}))`)) !== 'true') continue;
    await teleport(d, e, m.group, m.map, tx + dx, ty + dy);
    return KEY[key];
  }
  throw new Error(`no walkable tile beside the trigger ${tx},${ty} of ${m.group}:${m.map}`);
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot, checkpoints: false });
  try {
    await Promise.all([d.A.lua('coop.client:install()'), d.B.lua('coop.client:install()')]);
    await d.step(30);
    const plan = { flags: {}, vars: { ...MOMENTS[0].vars, ...MOMENTS[1].vars } };
    await Promise.all([applyPre(d.A, plan), applyPre(d.B, plan)]);
    const keyA = await beside(d, d.A, MOMENTS[0]), keyB = await beside(d, d.B, MOMENTS[1]);
    await d.connect(); await d.step(90);
    const la = d.A.logs.length, lb = d.B.logs.length;
    // what each player must read: the other one's name and place
    const want = [msgFmt('note.invite_crossed_at', playerName(2), MOMENTS[1].zone), msgFmt('note.invite_crossed_at', playerName(1), MOMENTS[0].zone)];
    const flat = (s) => s.replace(/\s+/g, ' ');
    const count = (e, from, text) => e.logsSince(from).filter((l) => flat(l).includes(flat(text))).length;
    const bare = msg('note.invite_crossed').split('%s')[1];

    await Promise.all([d.A.keys(keyA), d.B.keys(keyB)]);
    await d.step(22);
    await Promise.all([d.A.keys(0), d.B.keys(0)]);
    const got = await d.until(async () => count(d.A, la, want[0]) > 0 && count(d.B, lb, want[1]) > 0, { max: 400 });
    const sent = (e, from) => e.hasLog(/story invitation sent/, from);
    const where = `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`;
    t.check('both moments are blocked and both players invite the other', sent(d.A, la) && sent(d.B, lb), where);
    const tail = (e, from) => e.logsSince(from).slice(-4).join(' | ');
    t.check(`A is told that Player 2 waits in ${MOMENTS[1].zone}`, got >= 0 && count(d.A, la, want[0]) === 1, tail(d.A, la));
    t.check(`B is told that Player 1 waits in ${MOMENTS[0].zone}`, got >= 0 && count(d.B, lb, want[1]) === 1, tail(d.B, lb));
    await d.step(600);
    t.check('each is told once: ten seconds later there is no second notice', count(d.A, la, want[0]) === 1 && count(d.B, lb, want[1]) === 1,
      `A ${count(d.A, la, want[0])}, B ${count(d.B, lb, want[1])}`);
    t.check('neither reads the form without a place', ![...d.A.logsSince(la), ...d.B.logsSince(lb)].some((l) => flat(l).includes(flat(bare))), '');
    // for the eye: A's notice as the game's own text box draws it (the setting "texts in the game's box", off by default)
    if (process.env.COOP_SHOTS) {
      await d.A.lua(`coop.client:textbox(true); coop.client:notify(${JSON.stringify(want[0])})`);
      for (let i = 0; i < 4; i++) { await d.step(60); await d.A.shot(`${process.env.COOP_SHOTS}/crossed-A-${i}.png`).catch(() => {}); }
    }
    const errs = [...luaErrors(d.A), ...luaErrors(d.B)];
    t.check('no Lua error', errs.length === 0, errs.slice(0, 2).join(' | '));
  } finally { await d.close(); }
}
