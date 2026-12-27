// SPDX-License-Identifier: GPL-3.0-or-later

// pair-way-back-missed: the way back to a pair's older saves that does not go straight there costs no save (lua/lib/coop/pairback.lua).
// Every case starts with two pairs of three autosaves each: the older one (offered), and the one the two play in, made by the host
// saying No to "Is this <name>?" after one device lost the secret.
//   (timeout) The host is in a new game that has saved nothing yet and asks for the older pair; the partner keeps a menu open, so there
//       is no moment to save both, and the question runs out after its minute. The new game goes on in a pair of its own: the three
//       autosaves of the pair it left are still there.
//   (retried) The partner resets as it says yes and then its app stalls, so the first load is never answered and is tried again once it
//       is back in the game. Nothing is filed into the older pair on the way: its three autosaves are still there.
//   (owed) Both apps close between a joint save and the pair's checkpoint of it, and the host picks CONTINUE before they join: a load of
//       both games stays owed while the partner is on its title screen. The host asks for the older pair; both say yes and both get there.
// Real flows except two things set by the bench: in (timeout) the "new game, nothing saved yet" state on the host (the flag NEW GAME
// leaves until the first checkpoint; the whole intro would have to be walked inside the answering time otherwise), and in (owed) the
// checkpoint the apps never filed is taken out of their files. A stalled app is an emulator that runs no frames while the other does.
import { KEY } from '../lib/emu.mjs';
import { pos, posStr, inOverworld, cb2 } from '../lib/game.mjs';
import { continueGame } from './reset-without-saving.mjs';
import { lua, saveFromMenu } from './joint-save.mjs';
import { pairOn, reopen, newest, cps, quiet } from './old-checkpoint-loads.mjs';
import { cases, softReset } from './reset-partner-waits.mjs';
import { titleCb2 } from '../lib/addr.mjs';

export const title = 'the way back that times out, is retried or finds a load owed pushes no save out and still gets there';
export const unlocked = true;

const OLDER = -3600; // seconds
const forget = (idx) => { for (const p of Object.values(idx.pairs ?? {})) { delete p.keys; delete p.nkeys; delete p.kt; } };
// the autosave ids of pair p on this device, sorted (a load moves the one loaded to the front)
const ids = (e, p) => lua(e, `(function() local o = {}; local d = coop.client.cp.idx.pairs["${p}"]
  for _, x in ipairs(d and d.auto or {}) do o[#o + 1] = x.id end; table.sort(o); return table.concat(o, " ") end)()`);
const both = async (d, p) => `${await ids(d.A, p)} | ${await ids(d.B, p)}`;
const who = async (e) => (await e.lua('return tostring(coop.client:_pp_who() ~= nil)')) === 'true';
const yes = (e) => e.lua('return tostring(coop.cp_who(true))');
const yesUntil = (d, e, other) => d.until(async () => { if (await who(e)) await yes(e); return who(other); }, { max: 1800 });
const inPair = async (d, p) => (await lua(d.A, 'coop.client.cp_pair')) === p && (await lua(d.B, 'coop.client.cp_pair')) === p;
const where = async (d) => `pair ${await lua(d.A, 'coop.client.cp_pair')} | ${await lua(d.B, 'coop.client.cp_pair')}; A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`;
const settled = (d, max = 2400) => d.until(async () => (await newest(d.A)) !== '' && (await newest(d.A)) === (await newest(d.B)) && (await quiet(d)), { max });
// one more joint autosave
async function more(d) {
  const before = await newest(d.A);
  await d.until(() => quiet(d), { max: 900 });
  await d.A.lua('coop.client:_cp_due("bench"); return "ok"');
  const n = await d.until(async () => (await newest(d.A)) !== before && (await newest(d.B)) === (await newest(d.A)) && (await quiet(d)), { max: 2400 });
  if (n < 0) throw new Error('no further autosave is made');
}
// frames that only the host runs: the partner's app is stalled
async function hostOnly(d, frames) { for (let left = frames; left > 0; left -= d.chunk) await d.solo(d.A, Math.min(d.chunk, left)); }
const hostUntil = async (d, pred, max) => { for (let used = 0; used <= max; used += d.chunk) { if (await pred()) return used; await d.solo(d.A, d.chunk); } return -1; };

// The older pair P and the pair N they play in, three autosaves each
async function twoPairs(t, states, keep) {
  const d = keep(await pairOn(states));
  await d.connect();
  if ((await settled(d)) < 0) throw new Error('the pair makes no first autosave');
  await more(d); await more(d);
  const P = (await cps(d.A)).pair;
  for (const w of ['A', 'B']) await reopen(d, w, { state: states.littleroot, edit: forget });
  await d.step(30);
  await d.walk(d.A, 'LEFT', 2); await d.walk(d.B, 'DOWN', 2);
  await d.connect();
  if ((await yesUntil(d, d.B, d.A)) < 0) throw new Error('nobody is asked "is this your partner?"');
  await d.A.lua('return tostring(coop.cp_who(false))');
  if ((await settled(d)) < 0) throw new Error('the new pair makes no autosave');
  await more(d); await more(d);
  const N = (await cps(d.A)).pair;
  const inP = await both(d, P), inN = await both(d, N);
  const three = (s) => s.split(' | ').every((x) => x.split(' ').length === 3);
  if (N === P || !three(inP) || !three(inN)) throw new Error(`not two pairs of three autosaves: ${P}: ${inP}; ${N}: ${inN}`);
  return { d, P, N, inP, inN };
}

const askBack = (d, P) => d.A.lua(`return tostring(coop.cp_back("${P}"))`);

export default async function (t, states) {
  await cases(t, [['timeout', async (keep) => {
    const { d, P, N, inN } = await twoPairs(t, states, keep);
    await d.until(() => quiet(d), { max: 900 });
    // the host: a new game that has saved nothing yet, in the START menu so nothing is saved before it asks
    await d.A.press(KEY.START, 4, 40);
    await d.A.lua('coop.client.cp_fresh = true; return "ok"');
    await d.B.press(KEY.START, 4, 40); // the partner keeps its menu open
    const ok = await askBack(d, P);
    const asked = await d.until(() => who(d.B), { max: 900 });
    await yes(d.B);
    await d.step(30);
    await d.A.press(KEY.B, 4, 40);
    const gone = await d.until(async () => (await lua(d.A, 'coop.client.pp.turn == nil and coop.client.pp.back == nil')) === 'true', { max: 6000 });
    t.check('timeout: the partner said yes, there is no moment to save both, and the question runs out', ok === 'true' && asked >= 0 && gone >= 0 && !(await inPair(d, P)), `asked ${asked}; over after ${gone}; ${await where(d)}`);
    await d.B.press(KEY.B, 4, 40);
    // the new game plays on: three autosaves of it, or as many as it makes
    for (let i = 0; i < 3; i++) await more(d);
    const now = await both(d, N), mine = (await cps(d.A)).pair;
    t.check('timeout: the three autosaves of the pair the new game left are untouched', now === inN, `${N}: ${inN} -> ${now}; the new game is in ${mine}`);
    return d;
  }], ['retried', async (keep) => {
    const { d, P, inP } = await twoPairs(t, states, keep);
    // a save from the menu, so that the host has a game to CONTINUE after its reset
    if ((await saveFromMenu(d, d.A)).frames < 0) throw new Error('A cannot save');
    if ((await settled(d)) < 0) throw new Error('no autosave after the save');
    const ok = await askBack(d, P);
    const asked = await d.until(() => who(d.B), { max: 900 });
    await softReset(d, d.A); // the host is at its title screen when the partner answers
    const title = await d.until(async () => (await cb2(d.A)) === titleCb2, { max: 6000 });
    await d.step(120);
    await yes(d.B);
    const sent = await (async () => { for (let i = 0; i < 600; i++) { if ((await lua(d.A, 'coop.client.cp_load_out ~= nil')) === 'true') return i; await d.step(1); } return -1; })();
    // the partner's app stalls; the host picks CONTINUE meanwhile and is back in its game
    const press = async (k, after) => { await d.A.keys(KEY[k]); await hostOnly(d, 4); await d.A.keys(0); await hostOnly(d, after); };
    await press('START', 60);
    for (let i = 0; i < 5 && !(await inOverworld(d.A)); i++) await press('A', 120);
    const lost = await hostUntil(d, async () => (await lua(d.A, 'coop.client.cp_load_out == nil')) === 'true', 900);
    await hostOnly(d, 300);
    t.check('retried: the load sent from the title screen is not answered while the host goes back into its game', ok === 'true' && asked >= 0 && title >= 0 && sent >= 0 && lost >= 0 && (await inOverworld(d.A)), `asked ${asked}; title ${title}; sent ${sent}; given up ${lost}; ${await where(d)}`);
    const arrived = await d.until(async () => (await inPair(d, P)) && (await lua(d.A, 'coop.client.pp.turn == nil')) === 'true' && (await quiet(d)), { max: 6000 });
    t.check('retried: with the partner back, both get to the older pair', arrived >= 0, `${arrived} frames; ${await where(d)}`);
    const now = await both(d, P);
    t.check('retried: the three autosaves of the older pair are untouched', now === inP, `${P}: ${inP} -> ${now}`);
    return d;
  }], ['owed', async (keep) => {
    const { d, P, N } = await twoPairs(t, states, keep);
    // a joint save from the menu, and the app of each closes before the pair's checkpoint of it: its entry is taken out of the files
    const before = await newest(d.A);
    if ((await saveFromMenu(d, d.A)).frames < 0) throw new Error('A cannot save');
    if ((await d.until(async () => (await newest(d.A)) !== before && (await newest(d.B)) === (await newest(d.A)) && (await quiet(d)), { max: 2400 })) < 0) throw new Error('no autosave of the save');
    const late = await newest(d.A);
    // The older pair's files are also dated an hour back, as they would be: the host offers the common pair saved last, to the second,
    // and the bench makes both pairs within one or two, so it now and then offered the older one and only asked "is this your partner?"
    const lose = (idx) => {
      for (const x of [...idx.pairs[P].auto, ...Object.values(idx.pairs[P].slots ?? {})]) x.t += OLDER;
      const p = idx.pairs[N]; p.auto = p.auto.filter((x) => x.id !== late);
    };
    for (const w of ['A', 'B']) await reopen(d, w, { edit: lose });
    // the host picks CONTINUE before they join; the partner stays on its title screen: the host's game is of the save, the
    // checkpoint is older, and nothing loads until the partner's game is in
    if ((await continueGame(d, d.A)) < 0) throw new Error('A does not get back into its game');
    await d.connect();
    const held = await d.until(async () => (await lua(d.A, 'coop.client.cp_hold ~= nil')) === 'true', { max: 900 });
    await d.step(300);
    const stays = (await lua(d.A, 'coop.client.cp_hold ~= nil')) === 'true';
    // never seen held: say what each client had instead (a pair not recognised, a question left open, a game refused)
    const seen = held >= 0 ? '' : (await Promise.all([d.A, d.B].map(async (e) => `; ${e.name} pair ${await lua(e, 'coop.client.cp_pair')}, asked ${await who(e)}, refused ${await lua(e, 'coop.client.peer_bad')}, ${e.logs.filter((l) => !l.startsWith('@@') && !l.startsWith('__')).slice(-8).join(' / ')}`))).join('');
    const ok = await askBack(d, P);
    t.check('owed: a load of both games is still owed while the partner is on its title screen, and the host may ask for the older pair', held >= 0 && stays && ok === 'true', `held ${held}; still owed ${stays}; asked ${ok}; ${await where(d)}${seen}`);
    const asked = await d.until(() => who(d.B), { max: 900 });
    await yes(d.B);
    const arrived = await d.until(async () => (await inPair(d, P)) && (await lua(d.A, 'coop.client.pp.turn == nil and coop.client.cp_expect == nil')) === 'true' &&
      (await inOverworld(d.A)) && (await inOverworld(d.B)) && (await quiet(d)), { max: 6000 });
    t.check('owed: with both yeses both get to the older pair', asked >= 0 && arrived >= 0, `asked ${asked}; ${arrived} frames; ${await where(d)}`);
    return d;
  }]]);
}
