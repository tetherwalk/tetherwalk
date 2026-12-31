// SPDX-License-Identifier: GPL-3.0-or-later

// bag-full-gifts: what the mod gives to a full bag pocket. (1) A partner's gift (a gym leader's TM) to a partner whose TM
// pocket is full. (2) Cheat mode's "give item" with the items pocket full. Both are told and the bag stays as it was; the delivery
// is dropped, so that nothing waits in the queue and holds the joint save. (3) (4) A story giver's own thing, which is kept. Radical Red's engine says yes on a full pocket and
// writes the item just before it, over the last slot of the pocket before, so there the mod asks first.
// Invented memory setup (it does not exist in the game): the gift's own (shared-hm-tm-key-items), plus B's two pockets filled.
import { A, bagAt, bagAll, bagCount, bagSlots, faceNpc, flag, giveItem, runScript, pos, posStr } from '../lib/game.mjs';
import { FAMILY, K, PLACE } from '../lib/addr.mjs';
import { KEY } from '../lib/emu.mjs';
import { bothAt, giftSetup } from './shared-hm-tm-key-items.mjs';

export const title = 'a full bag pocket: what the mod gives never touches another item';
export const unlocked = true;

const TM01 = K.ITEM_TM01 ?? 289, POTION = K.ITEM_POTION ?? 13, FILL = K.ITEM_ANTIDOTE ?? 14;

const key = async (e) => (await e.r32((await e.r32(A.gSaveBlock2Ptr)) + K.SB2_KEY)) & 0xffff;
async function slot(e, pocket, i, id, n) {
  const at = (await bagAt(e, pocket)) + i * 4;
  await e.w16(at, id);
  await e.w16(at + 2, (n ^ (await key(e))) & 0xffff);
}
const fill = async (e, pocket, id) => { for (let i = 0; i < bagSlots(pocket); i++) await slot(e, pocket, i, id, 1); };
// every slot of the bag, as text: what a full pocket must leave exactly as it was
const bag = async (e) => JSON.stringify(await bagAll(e));
const state = (e) => e.lua('local c = coop.client return tostring(#c.gift_q) .. " " .. tostring(c:_qin())');
// what the game told the player since `listen`; told: how many of them are the string table's `key`, whatever its %s holds
const listen = (e) => e.lua(`_notes = {}
  local c = coop.client
  if not _heard then
    _heard = c.notify
    c.notify = function(self, text, ...) _notes[#_notes + 1] = text return _heard(self, text, ...) end
  end return "ok"`);
const told = async (e, k) => Number(await e.lua(`local want, n = require("lib.strings").get("${k}"), 0
  local head, tail = want:match("^(.-)%%s(.*)$")
  for _, x in ipairs(_notes) do
    if x == want or head and x:sub(1, #head) == head and x:sub(-#tail) == tail then n = n + 1 end
  end return tostring(n)`));

// (3) and (4): a story giver both have in front, with no room in one of the bags. The flag that closes the giver is the player's own:
// whoever had no room keeps it clear, so a giver who stays gives it later to that one alone, and a key item or an HM comes by itself
// with its flag. Never two. In Radical Red "no room" is a stack of 999 of the thing itself: with no free slot its engine says yes.
const STACK = FAMILY === 'frlg' && K.BAG_ITEMS_N > 100;
async function full(e, g) {
  if (STACK) return slot(e, g.pocket, 0, g.item, 999);
  return fill(e, g.pocket, g.pocket === 'tms' ? TM01 : FILL);
}
const room = (e, g) => slot(e, g.pocket, 0, 0, 0);
// how many the player got, whatever the stack that fills the pocket
const own = async (e, g) => { const n = await bagCount(e, g.item); return STACK && n >= 999 ? n - 999 : n; };
async function talk(d, who, other) {
  const from = who.logs.length;
  const npc = await faceNpc(d, who);
  const n = await runScript(d, who, { also: other, max: 120 });
  // the last press may have begun another talk in either game: B ends it, and never begins one
  const busy = async (e) => (await e.r8(A.sGlobalScriptContextStatus)) !== 2 || (await e.r8(A.sLockFieldControls)) !== 0;
  for (let i = 0, still = 0; i < 90 && still < 6; i++) {
    still = (await busy(who)) || (await busy(other)) ? 0 : still + 1;
    await who.keys(KEY.B); await other.keys(KEY.B); await d.step(4); await who.keys(0); await other.keys(0); await d.step(16);
  }
  await d.step(300);
  return `${npc ? npc.dir : 'nobody beside'}, ${n} presses; ${who.logs.slice(from).filter((l) => /lock-step/.test(l)).slice(-2).join(' / ')}`;
}
async function storyGift(t, states, n, g, who) {
  const d = await bothAt(states, g.group, g.map, g.a, g.b);
  try {
    const { A: a, B: b } = d, P = { A: a, B: b };
    for (const x of who) await full(P[x], g);
    await d.step(30);
    const said = await talk(d, a, b);
    await d.step(600);
    const now = async () => [await own(a, g), await own(b, g), await flag(a, g.flag), await flag(b, g.flag)].map(Number);
    const text = ([x, y, fx, fy]) => `A has ${x}, flag ${fx}; B has ${y}, flag ${fy}`;
    const has = (x) => (who.includes(x) ? 0 : 1);
    const want = [has('A'), has('B'), has('A'), has('B')];
    const one = await now();
    t.check(`(${n}) ${g.what}, no room in the bag of ${who.join(' and ')}: the flag goes in only where the thing did`, `${one}` === `${want}`, `${text(one)}; ${said}`);
    for (const x of who) await room(P[x], g);
    let again = '';
    if (g.stays) {
      for (const x of who) {
        if ((await now())[x === 'A' ? 0 : 1] === 1) continue; // both had no room: one talk is enough for the two
        again += `${x} talks: ${await talk(d, P[x], P[x === 'A' ? 'B' : 'A'])}; `;
      }
    } else await d.step(900);
    const two = await now();
    t.check(`(${n}) ${g.what}: with room ${g.stays ? 'the giver has it for whoever is missing it' : 'it comes by itself'}`, `${two}` === '1,1,1,1', `${text(two)}; ${again}`);
    const last = who[who.length - 1];
    if (g.stays) again = await talk(d, P[last], P[last === 'A' ? 'B' : 'A']);
    await d.step(900);
    const three = await now();
    t.check(`(${n}) ${g.what}: ${g.stays ? 'asked again' : 'later'}, nobody gets a second one`, three[0] <= 1 && three[1] <= 1, `${text(three)}; ${again}`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  // the first gift sent as a delivery: after a talk, or after a leader's own defeat script (run as a scene, as the gift scenarios do)
  const found = PLACE.gifts.find((x) => !x.scene);
  const g = found.defeat ? { ...found, go: K[found.defeat], flag: K.TRAINER_FLAGS_START + K[found.trainer] } : found;
  const setup = giftSetup(g);
  const d = await bothAt(states, g.group, g.map, g.a, g.b, setup);
  try {
    const { A: a, B: b } = d;
    // filled on the gift's own map, right before the gift
    // FireRed's family hands the TM Case over with the first TM: a player whose TM pocket is full already has it
    if (FAMILY === 'frlg' && (await bagCount(b, K.ITEM_TM_CASE ?? 364)) === 0) await giveItem(b, K.ITEM_TM_CASE ?? 364, 1, 'key');
    await fill(b, 'tms', TM01);
    await d.step(30);
    const used = (await bagAll(b)).filter((s) => s[0] === 'tms').length;
    t.check(`invented setup: ${g.who} already defeated in both, B's TM pocket full`, used === bagSlots('tms'), `${used} of ${bagSlots('tms')} slots used`);
    await listen(b);
    const before = await bag(b), qin = Number((await state(b)).split(' ')[1]);
    if (g.go) await a.lua(`local mb = require("lib.mailbox"); coop.client.box:send({ cmd = mb.CMD.SCENE, go = ${g.go} })`);
    else { await a.keys(KEY[g.face]); await d.step(4); await a.keys(0); await d.step(16); }
    await runScript(d, a, {});
    await d.step(900);
    t.check('(1) A gets the TM from the game', (await bagCount(a, g.item)) === 1, `A ${await bagCount(a, g.item)}; A ${posStr(await pos(a))}`);
    t.check('(1) no room: B\'s bag is untouched and B is told once', (await bag(b)) === before && (await told(b, 'note.gift_add_full')) === 1,
      `bag ${(await bag(b)) === before ? 'as before' : 'changed'}; told ${await told(b, 'note.gift_add_full')}`);
    const held = await state(b);
    t.check('(1) refused: the delivery is counted and gone', held === `0 ${qin + 1}`, `queue and count ${held}, count before ${qin}`);
    await slot(b, 'tms', 5, 0, 0);
    await d.step(900);
    const n = await bagCount(b, g.item);
    t.check('(1) a slot is free: nothing more happens', n === 0 && (await told(b, 'note.gift_add')) === 0, `B has ${n}`);

    // (2) cheat mode's "give item"
    await fill(b, 'items', FILL);
    await b.lua('return tostring(coop.client:enable_cheat_mode("enable cheat mode", true))');
    await d.step(120);
    await listen(b);
    const full = await bag(b);
    const give = () => b.lua(`return tostring(coop.client:cheat_give_item(${POTION}, 3))`);
    const asked = await give();
    await d.step(600);
    t.check('(2) no room: the bag is untouched and the player is told', asked === 'true' && (await bag(b)) === full && (await told(b, 'note.bag_full')) === 1,
      `asked ${asked}; bag ${(await bag(b)) === full ? 'as before' : 'changed'}; told ${await told(b, 'note.bag_full')}`);
    await slot(b, 'items', 7, 0, 0);
    await d.step(300);
    await give();
    await d.step(600);
    t.check('(2) a slot is free: asked again, the three arrive', (await bagCount(b, POTION)) === 3 && (await told(b, 'note.bag_full')) === 1,
      `B has ${await bagCount(b, POTION)}; told ${await told(b, 'note.bag_full')}`);
  } finally { await d.close(); }
  const s = PLACE.fullGifts;
  if (!s) { t.note('(3) (4) a story giver and a full pocket: no place written down for this game'); return; }
  const stays = { ...s.stays, stays: true };
  await storyGift(t, states, '3a', stays, ['B']);
  await storyGift(t, states, '3b', stays, ['A']);
  await storyGift(t, states, '3c', stays, ['A', 'B']);
  if (s.goes) await storyGift(t, states, '4', s.goes, ['B']);
}
