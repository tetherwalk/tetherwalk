// SPDX-License-Identifier: GPL-3.0-or-later

// pair-way-back: a pair that ended up in new saves goes back to its older ones, and forth again (lua/lib/coop/pairback.lua).
//   (1) A pair saved before pairs had a secret; both update, and the host says No to "Is this <name>?". They play in a pair of their own,
//       and the older checkpoints are as they were. The host then asks for the older saves: the partner is asked, nothing is saved or loaded
//       meanwhile, its No changes nothing, and with its yes both games are where the older checkpoint was taken. They go back to the newer
//       game the same way: both are where they left it.
//   (2) A pair with a secret, and one of the two devices loses it. The one that has it is told so when it is asked; the connection is cut
//       with the question open, and nothing has changed; with the yes both load their pair's checkpoint and both have a secret again.
// COOP_OLD_LUA: the coop_main.lua of an unpacked release without secrets (alpha 4 or before) makes the pair of (1); else this build does and
// its secret is taken out of the files.
import { LUA_MAIN } from '../lib/emu.mjs';
import { pos, posStr, inOverworld } from '../lib/game.mjs';
import { synced, lua } from './joint-save.mjs';
import { pairOn, reopen, newest, same, cps, quiet } from './old-checkpoint-loads.mjs';

export const title = 'the way back: a pair in new saves goes back to its older ones when both say yes, and nothing of either is lost';
export const unlocked = true;
export const skip = () => (process.env.COOP_LUA_A || process.env.COOP_LUA_B ? 'both games need this build (a friend on an older one: pair-one-updated)' : undefined);

const forget = (idx) => { for (const p of Object.values(idx.pairs ?? {})) { delete p.keys; delete p.nkeys; delete p.kt; } };
const ids = (e, p) => lua(e, `(function() local o = {}; local d = coop.client.cp.idx.pairs["${p}"]
  for _, x in ipairs(d and d.auto or {}) do o[#o + 1] = x.id end; return table.concat(o, " ") end)()`);
const who = async (e) => JSON.parse(await e.lua('local w = coop.client:_pp_who(); return require("lib.json").encode(w and { p = w.p, back = w.back or false, risk = w.risk or false } or { none = true })'));
const asked = (d, e, max = 900) => d.until(async () => !(await who(e)).none, { max });
const say = (e, yes) => e.lua(`return tostring(coop.cp_who(${yes}))`);
// The player of `e` says yes to whatever it is asked, until the other one is asked
const yesUntil = (d, e, other, max = 900) => d.until(async () => { if (!(await who(e)).none) await say(e, true); return !(await who(other)).none; }, { max });
const has = (list, want) => want.split(' ').every((id) => list.split(' ').includes(id));

async function saved(d) { // the newest checkpoint is one both have, of the pair they are in
  const n = await d.until(async () => (await newest(d.A)) !== '' && (await newest(d.A)) === (await newest(d.B)) && (await quiet(d)), { max: 2400 });
  return { n, id: await newest(d.A), p: (await cps(d.A)).pair, A: await pos(d.A), B: await pos(d.B) };
}
async function walkOff(d) { await d.walk(d.A, 'LEFT', 2); await d.walk(d.B, 'DOWN', 2); }
const arrived = (d, p, at) => d.until(async () => (await lua(d.A, 'coop.client.cp_pair')) === p && (await lua(d.B, 'coop.client.cp_pair')) === p &&
  (await inOverworld(d.A)) && (await inOverworld(d.B)) && same(await pos(d.A), at.A) && same(await pos(d.B), at.B) && (await quiet(d)), { max: 4800 });
const where = async (d, at) => `A ${posStr(await pos(d.A))} (want ${posStr(at.A)}), B ${posStr(await pos(d.B))} (want ${posStr(at.B)})`;

async function refusedPair(t, states) {
  const old = process.env.COOP_OLD_LUA;
  const d = await pairOn(states, [old ?? LUA_MAIN]);
  try {
    await d.connect();
    const was = await saved(d), P = was.p;
    for (const w of ['A', 'B']) await reopen(d, w, { state: states.littleroot, scripts: [LUA_MAIN], edit: old ? undefined : forget });
    await d.step(30);
    await walkOff(d);
    const oldA = await ids(d.A, P), oldB = await ids(d.B, P);
    await d.connect();
    const q = await yesUntil(d, d.B, d.A); // the guest is asked first
    await say(d.A, false);
    const now = await saved(d), N = now.p;
    t.check('(1) the host says No: a pair of their own, and the older checkpoints are as they were', was.n >= 0 && q >= 0 && now.n >= 0 && N !== P &&
      (await ids(d.A, P)) === oldA && (await ids(d.B, P)) === oldB, `older ${was.id}, now ${now.id}`);
    t.check('(1) the older saves are offered to both players', (await lua(d.A, 'coop.client.pp.backs[1]')) === P && (await lua(d.B, 'coop.client.pp.backs[1]')) === P);

    // the partner says No first: they stay, and are where they were
    await d.walk(d.A, 'LEFT', 1);
    const here = { A: await pos(d.A), B: await pos(d.B) };
    const ok1 = await d.A.lua(`return tostring(coop.cp_back("${P}"))`);
    const q1 = await asked(d, d.B), w1 = await who(d.B);
    const refused = [await d.A.lua('return tostring(coop.cp_save(1))'), await d.B.lua('return tostring(coop.cp_save(1))')];
    await say(d.B, false);
    const stay = await d.until(async () => (await lua(d.A, 'coop.client.cp_pair')) === N && (await lua(d.B, 'coop.client.cp_pair')) === N, { max: 600 });
    t.check('(1) the partner is asked; nothing can be saved meanwhile; its No changes nothing', ok1 === 'true' && q1 >= 0 && w1.back === true && w1.p === P &&
      refused.every((r) => r === 'false') && stay >= 0 && same(here.A, await pos(d.A)) && same(here.B, await pos(d.B)) && (await ids(d.A, P)) === oldA, `${JSON.stringify(w1)}; ${await where(d, here)}`);

    // and then yes: after a while the same player may be asked again
    await d.A.lua('coop.client.pp.back_at = {}; return "ok"'); await d.B.lua('coop.client.pp.back_at = {}; coop.client:_wb_unrefuse(coop.client.pp.backs[1]); return "ok"');
    const ok2 = await d.A.lua(`return tostring(coop.cp_back("${P}"))`);
    const q2 = await asked(d, d.B);
    await say(d.B, true);
    const back = await arrived(d, P, was);
    t.check('(1) with two yeses both games are where the older checkpoint was taken', ok2 === 'true' && q2 >= 0 && back >= 0 && !d.A.crashed && !d.B.crashed, `${back} frames; ${await where(d, was)}`);
    const inN = [await ids(d.A, N), await ids(d.B, N)];
    t.check('(1) the game they left is saved in both, newest, and nothing of the older pair is gone', inN[0] === inN[1] && has(inN[0], now.id) && !inN[0].startsWith(now.id) &&
      has(await ids(d.A, P), oldA) && has(await ids(d.B, P), oldB), `${N}: ${inN[0]}`);
    const from = await pos(d.B), to = await d.walk(d.B, 'DOWN', 1);
    t.check('(1) they play on together', (await synced(d)) && !same(from, to), `${posStr(from)} -> ${posStr(to)}`);

    // and forth: the guest asks this time
    await d.until(() => quiet(d), { max: 900 });
    await d.until(async () => (await d.B.lua(`return tostring(coop.cp_back("${N}"))`)) === 'true', { max: 900 });
    const q3 = await asked(d, d.A), w3 = await who(d.A);
    await say(d.A, true);
    const forth = await arrived(d, N, here);
    t.check('(1) back to the newer game the same way, where they left it; both had shown their proof', q3 >= 0 && w3.back === true && w3.risk === false && forth >= 0, `${JSON.stringify(w3)}; ${forth} frames; ${await where(d, here)}`);
  } finally { await d.close(); }
}

async function lostProof(t, states, which) {
  const holder = which === 'A' ? 'B' : 'A', name = `(2) the ${which === 'A' ? 'host' : 'guest'} lost its proof`;
  const d = await pairOn(states);
  try {
    await d.connect();
    const was = await saved(d), P = was.p;
    await d.until(async () => (await lua(d.A, `#coop.client.cp:keys("${P}")`)) === '1' && (await lua(d.B, `#coop.client.cp:keys("${P}")`)) === '1', { max: 600 });
    await reopen(d, which, { state: states.littleroot, edit: forget });
    await reopen(d, holder, { state: states.littleroot });
    await d.step(30);
    await walkOff(d);
    const h = d[holder], l = d[which];
    const kept = await ids(h, P);
    await d.connect();
    const q = await yesUntil(d, l, h), w = await who(h);
    const here = { A: await pos(d.A), B: await pos(d.B) };
    t.check(`${name}: the one that has it is asked, and told so; no pair is made in silence`, q >= 0 && w.risk === true && w.p === P &&
      (await lua(h, 'coop.client.cp_pair')) === 'nil' && (await ids(h, P)) === kept, JSON.stringify(w));

    d.net.cut(d.B); // the connection goes with the question open
    await d.step(120);
    t.check(`${name}: a cut with the question open changes nothing`, (await ids(h, P)) === kept && same(here.A, await pos(d.A)) && same(here.B, await pos(d.B)) &&
      (await lua(h, `#coop.client.cp:keys("${P}")`)) === '1', await where(d, here));
    const again = await yesUntil(d, l, h, 3600);
    await say(h, true);
    await d.until(async () => { if (!(await who(l)).none) await say(l, true); return (await lua(d.A, 'coop.client.cp_pair')) === P; }, { max: 900 }); // a host without it is asked last
    const back = await arrived(d, P, was);
    const keys = await d.until(async () => (await lua(d.A, `coop.client.cp:keys("${P}")[1]`)) === (await lua(d.B, `coop.client.cp:keys("${P}")[1]`)) && (await lua(d.A, `coop.client.cp:keys("${P}")[1]`)) !== 'nil', { max: 900 });
    t.check(`${name}: with the yes both load their checkpoint, and both have one secret again`, again >= 0 && back >= 0 && keys >= 0 && has(await ids(h, P), kept),
      `asked again ${again}; ${back} frames; ${await where(d, was)}; secret ${keys}`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  await refusedPair(t, states);
  for (const which of ['B', 'A']) await lostProof(t, states, which);
}
