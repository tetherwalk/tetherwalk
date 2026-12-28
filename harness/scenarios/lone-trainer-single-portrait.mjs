// SPDX-License-Identifier: GPL-3.0-or-later

// lone-trainer-single-portrait: a lone trainer against the pair shows one portrait at the intro, as the game's own single battle
// does; a real pair of trainers still shows two. The pair battle is the game's link multi battle, whose intro draws a trainer
// picture for each of the two opponent battlers: with one trainer that was the same portrait twice. The stub's draw-trainer-pic
// hooks (Emerald: OpponentHandleDrawTrainerPic and LinkOpponentHandleDrawTrainerPic; FireRed: its own draw_as_trainer) hide the
// flank battler's picture and put the other at the single battle's x (176) when the pair battle has one trainer (PB_LONE).
// Read in both games, frame by frame from the battle's start (a recorder in each emulator): each opponent battler's trainer
// sprite the frame it is created (x2 at -240, off screen, before it slides in) and the frame it has slid in (x2 0): x, the
// invisible bit, the battler's position. Not pixels: the sprite's own state.
// (1) each case of PLACE.lonePic (a route trainer, a leader, Steven or the Elite Four, the Champion): one portrait at 176 in both
// games, the flank one hidden, the battle reaches its first turn in both; the route trainer's battle is also fought to its end
//     and every battle line that names that trainer (the intro, the send-out, the closing line) names them once, the closing one the
//     same in both games; after the closing line their defeat speech is said at most once, the same in both games (the prints are read
//     from the battlers' command buffers every frame, as the same text twice leaves the displayed one unchanged)
// (2) the route pair (two trainers): two portraits, at 200 and 152, both visible, the battle reaches its first turn
// COOP_LONE_TRAINER_SINGLE_PORTRAIT_SHOTS=<dir>: a screenshot of each game when the portraits have slid in (the preview; never committed).
// Invented memory setup (it does not exist in the game): each player's own level 50 Pokémon, the test warps.
// Single sections: COOP_P104=1,2; COOP_LONE_TRAINER_SINGLE_PORTRAIT_CASES=Allen,Wallace
export const unlocked = true;
import { join } from 'node:path';
import { mkdirSync, readFileSync } from 'node:fs';
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, giveOwn, inOverworld, pos } from '../lib/game.mjs';
import { sym, K, PLACE, REC, dataFile } from '../lib/addr.mjs';
import { text, GDISPLAYED_STRING_BATTLE } from './pair-trainer-battle-trigger.mjs';
import { teleport } from '../lib/story-case.mjs';
import { look } from '../lib/bot.mjs';
import { startBattle, waitTurn, turnSelect, fightToEnd, strong, pairState, last, GROWL, TACKLE } from './pair-battle-switches.mjs';

const PRINTSTRING = 16, BATTLEEND = 5; // pret: CONTROLLER_PRINTSTRING and STRINGID_BATTLEEND, the same in both engines
const SPEECH = /^BPE/.test(REC.gameCode) ? 1 : 0; // the games on FireRed's engine print none after the closing line
export const title = 'one portrait for a lone trainer at the intro, two for a real pair of trainers';
// An expansion image runs lone-trainer-single-portrait once its data names the two draw-trainer-pic entries (a game: symbols.lua's
// pic_draw_opp and pic_draw_link rows, the stub's hooks in patches/games/expansion21.c)
const PIC_HOOKS = REC.engine !== 'expansion' || /\{ "pic_draw_opp", "entry"/.test(readFileSync(dataFile('symbols.lua'), 'utf8'));
export const skip = () => (PIC_HOOKS ? null
  : `not yet on this game: ${REC.id} runs the expansion engine, whose controllers draw the trainer pictures in other functions (new entry hooks located per image; a later phase)`);

// pair-battle-switches's fightToEnd keeps the cursor on the second move (PLACE.finishMove where the route trainer brings a Pokemon no Normal move touches, a game)
const MV = [[GROWL, 40], [PLACE.finishMove ?? TACKLE, 35]];
const MINE = PLACE.evolve.from, THEIRS = PLACE.evolveB.from;
const S = (name) => (skip() ? 0 : sym(name));
const SPRITES = S('gSprites'), IDS = S('gBattlerSpriteIds'), POSITIONS = S('gBattlerPositions');
// struct Sprite (0x44 bytes): x +0x20, x2 +0x24, flags +0x3E (inUse bit 0, invisible bit 2); B_POSITION flank bit 2
const SPRITE_BYTES = 0x44, X = 0x20, X2 = 0x24, FLAGS = 0x3e, FLANK = 2;
const LONE_X = 176, LEFT_X = 200, FLANK_X = 152;

// Every frame from now on: battlers 1 and 3, the frame their trainer sprite is created (x2 at -240: the slide starts off screen)
// and the frame it has slid in (x2 back at 0). `shot`: a screenshot path taken once both have slid in (or the visible one has).
const recLua = (shot) => `
p104 = { seen = {}, full = {}, pre = {}, prints = {}, printing = {}, frame = 0, shot = ${shot ? JSON.stringify(shot) : 'nil'} }
if not p104cb then
  p104cb = callbacks:add("frame", function()
    local r = p104
    r.frame = r.frame + 1
    for b = 0, 3 do -- the string ids this game is told to print, in order
      local at = ${S('gBattleBufferA')} + 0x200 * b
      local id = emu:read8(at) == ${PRINTSTRING} and emu:read16(at + 2)
      if id and id ~= r.printing[b] then r.prints[#r.prints + 1] = id end
      r.printing[b] = id
    end
    for _, b in ipairs({ 1, 3 }) do
      local id = emu:read8(${IDS} + b)
      local s = ${SPRITES} + id * ${SPRITE_BYTES}
      local x2 = emu:read16(s + ${X2}); if x2 >= 0x8000 then x2 = x2 - 0x10000 end
      local fl = emu:read16(s + ${FLAGS})
      local st = { id = id, x = emu:read16(s + ${X}), inv = (fl >> 2) & 1, pos = emu:read8(${POSITIONS} + b), f = r.frame }
      if fl & 1 == 1 then
        -- PLACE.picSettle: the state one frame after the picture appears (a slow draw can be caught half done)
        if not r.seen[b] and x2 <= -200 then
          if ${PLACE.picSettle ? 'r.pre[b] == id' : 'true'} then r.seen[b] = st else r.pre[b] = id end
        end
        if r.seen[b] and not r.full[b] and r.seen[b].id == id and x2 == 0 then r.full[b] = st end
      end
    end
    if r.shot and r.seen[1] and r.seen[3] and r.full[1] and r.full[3] then
      emu:screenshot(r.shot); r.shotAt = r.frame; r.shot = nil
    end
  end)
end
return "ok"`;
async function recorded(e) {
  const s = await e.lua(`local o = {}
    for _, b in ipairs({ 1, 3 }) do for _, k in ipairs({ "seen", "full" }) do local v = p104[k][b]
      o[#o + 1] = v and string.format("%d,%d,%d,%d,%d", v.id, v.x, v.inv, v.pos, v.f) or "-" end end
    return table.concat(o, "|") .. "|" .. tostring(p104.shotAt)`);
  const p = s.split('|'), one = (v) => (v === '-' ? null : (([id, x, inv, ps, f]) => ({ id, x, inv, pos: ps, f }))(v.split(',').map(Number)));
  return { 1: { seen: one(p[0]), full: one(p[1]) }, 3: { seen: one(p[2]), full: one(p[3]) }, shotAt: p[4] };
}
// what one game drew, against one portrait (lone) or two (pair); the flank battler by its own position (FireRed swaps them)
function judge(r, lone) {
  const bs = [1, 3].map((b) => ({ b, ...r[b] }));
  const text = bs.map(({ b, seen, full }) => (seen
    ? `b${b} pos ${seen.pos} x ${seen.x}${seen.inv ? ' hidden' : ''}${full ? ` -> in at frame ${full.f}: x ${full.x}${full.inv ? ' hidden' : ''}` : ' (never slid in)'}`
    : `b${b} no trainer sprite`)).join('; ');
  const ok = bs.every(({ seen, full }) => {
    if (!seen || !full) return false;
    const flank = (seen.pos & FLANK) !== 0;
    if (lone) return flank ? seen.inv === 1 && full.inv === 1 : seen.inv === 0 && full.inv === 0 && seen.x === LONE_X && full.x === LONE_X;
    return seen.inv === 0 && full.inv === 0 && seen.x === (flank ? FLANK_X : LEFT_X) && full.x === seen.x;
  });
  const shown = bs.filter(({ seen }) => seen && !seen.inv).length;
  return { ok, text, shown };
}

async function settle(d) {
  for (let i = 0; i < 200; i++) {
    const fa = (await look(d.A)).free, fb = (await look(d.B)).free;
    if (fa && fb) return i;
    if (!fa) await d.A.keys(KEY.A);
    if (!fb) await d.B.keys(KEY.A);
    await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
  }
  return -1;
}
// A faces the trainer and talks until the pair battle starts (a leader's or the Champion's intro runs to several pages)
async function talkTo(d, e, face) {
  if (face) { await e.press(KEY[face], 4, 4); await d.step(20); }
  for (let i = 0; i < 300 && (await pairState(e)) === 'nil'; i++) { await e.press(KEY.A, 4, 4); await d.step(14); }
}
// both games press through their own lines until both battle: the Champion's arrival scene, and a leader whose script is a shared
// story scene that runs in both games in lock-step (L.lockStep, a game's Leader T)
async function pressBoth(d) {
  for (let i = 0; i < 400 && ((await pairState(d.A)) !== 'battle' || (await pairState(d.B)) !== 'battle'); i++) {
    for (const e of [d.A, d.B]) if ((await pairState(e)) === 'nil' && !(await look(e)).free) await e.keys(KEY.A);
    await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
  }
}
function shotPath(tag, e) {
  if (!process.env.COOP_LONE_TRAINER_SINGLE_PORTRAIT_SHOTS) return null;
  mkdirSync(process.env.COOP_LONE_TRAINER_SINGLE_PORTRAIT_SHOTS, { recursive: true });
  return join(process.env.COOP_LONE_TRAINER_SINGLE_PORTRAIT_SHOTS, `${REC.id}-${tag}-${e.name}.png`);
}
// the shown trainer of the pair battle (mailbox PB_SHOW_A): the battle's own opponent id is not kept in a link battle
const shownTrainer = (e) => e.lua('return tostring(coop.client.box:u16("PB_SHOW_A"))').then(Number);

export default async function (t, states) {
  if (skip()) return;
  const want = (n) => !process.env.COOP_P104 || process.env.COOP_P104.split(',').includes(String(n));
  const only = process.env.COOP_LONE_TRAINER_SINGLE_PORTRAIT_CASES ? process.env.COOP_LONE_TRAINER_SINGLE_PORTRAIT_CASES.split(',') : null;

  if (want(1)) for (const L of PLACE.lonePic.filter((c) => !only || only.includes(c.name))) { // ---- (1) a lone trainer
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    const tag = L.name.replace(/[^A-Za-z]/g, '').toLowerCase();
    try {
      await d.connect();
      await giveOwn(d.A, strong(MINE, MV)); await giveOwn(d.B, strong(THEIRS, MV));
      await settle(d);
      for (const e of [d.A, d.B]) await e.lua(recLua(shotPath(tag, e)));
      if (L.door !== undefined) {
        // both walk in through the room's door: its arrival scene walks each one to the Champion, who talks and battles
        await teleport(d, d.B, L.group, L.map, 0, 0, { door: L.door });
        await teleport(d, d.A, L.group, L.map, 0, 0, { door: L.door });
        await pressBoth(d);
      } else if (L.lockStep) {
        await teleport(d, d.B, L.group, L.map, L.b[0], L.b[1]);
        await teleport(d, d.A, L.group, L.map, L.a[0], L.a[1]);
        await d.A.press(KEY[L.face], 4, 4); await d.step(20); await d.A.keys(KEY.A); await d.step(4); await d.A.keys(0);
        await pressBoth(d);
      } else {
        await teleport(d, d.B, L.group, L.map, L.b[0], L.b[1]);
        await teleport(d, d.A, L.group, L.map, L.a[0], L.a[1]);
        if ((await pairState(d.A)) === 'nil') await talkTo(d, d.A, L.face);
      }
      const started = await d.until(async () => (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle', { max: 1200 });
      const opp = await shownTrainer(d.A);
      // the route trainer's battle: every line each game shows, in order, from its start to its end
      const route = L.ids[0] === PLACE.lonePic[0].ids[0];
      const lines = { A: [], B: [] };
      const watch = async () => { for (const k of ['A', 'B']) { const s = text(await d[k].rr(GDISPLAYED_STRING_BATTLE, 0x12c)); if (s !== lines[k].at(-1)) lines[k].push(s); } };
      if (route) await d.until(async () => { await watch(); return turnSelect(d); }, { max: 3 * 3600 });
      const turn = await waitTurn(d, { max: 3 * 3600 });
      const rA = judge(await recorded(d.A), true), rB = judge(await recorded(d.B), true);
      t.check(`(1) ${L.what} (${L.name}) alone against the two: one portrait at x ${LONE_X} in both games, the flank one hidden, the battle reaches its first turn`,
        started >= 0 && L.ids.includes(opp) && turn && rA.ok && rB.ok && rA.shown === 1 && rB.shown === 1,
        `A: ${rA.text}; B: ${rB.text}; opponent ${opp}; started ${started}, turn ${turn}, A at ${JSON.stringify(await pos(d.A))}`);
      if (route) { // the route trainer's battle to its end: the hidden picture changes nothing after
        const n = await fightToEnd(d, { each: watch });
        const a = await last(d.A), b = await last(d.B);
        t.check(`(1) ${L.name}: the battle goes on as before and ends won in both games`, a === '1' && b === '1' && (await inOverworld(d.A)) && (await inOverworld(d.B)),
          `results A ${a}, B ${b}; ${n} presses`);
        const name = text(await d.A.rr(A.gTrainers + (K.TRAINER_SIZE ?? 40) * opp + (K.TRAINER_NAME ?? 4), 12));
        const named = (k) => lines[k].filter((s) => s.includes(name));
        const once = (k) => named(k).length >= 2 && named(k).every((s) => s.split(name).length === 2);
        t.check(`(1) ${L.name}: every line that names the trainer names them once, and the closing one is the same in both games`,
          name !== '' && once('A') && once('B') && named('A').at(-1) === named('B').at(-1) && !/ sent out /.test(named('A').at(-1)), // the last naming line is the closing one
          `name ${name}; A ${JSON.stringify(named('A'))}; B ${JSON.stringify(named('B'))}`);
        const prints = {};
        for (const k of ['A', 'B']) prints[k] = (await d[k].lua('return table.concat(p104.prints, ",")')).split(',').map(Number);
        const after = (k) => { const i = prints[k].indexOf(BATTLEEND); return i < 0 ? null : prints[k].slice(i + 1); };
        t.check(`(1) ${L.name}: after the closing line the defeat speech is said ${SPEECH ? 'once' : 'by neither game'}`,
          after('A') !== null && after('B') !== null && after('A').length === SPEECH && JSON.stringify(after('A')) === JSON.stringify(after('B')),
          `string ids printed after it: A ${JSON.stringify(after('A'))}; B ${JSON.stringify(after('B'))}`);
      }
      const shot = (await recorded(d.A)).shotAt;
      if (process.env.COOP_LONE_TRAINER_SINGLE_PORTRAIT_SHOTS) t.note(`(1) ${L.name}: screenshots at frame ${shot} in ${process.env.COOP_LONE_TRAINER_SINGLE_PORTRAIT_SHOTS}`);
    } finally { await d.close(); }
  }

  if (want(2)) { // ---- (2) the route pair: two trainers, two portraits
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      await giveOwn(d.A, strong(MINE, MV)); await giveOwn(d.B, strong(THEIRS, MV));
      for (const e of [d.A, d.B]) await e.lua(recLua(shotPath('pair', e)));
      let turn;
      if (PLACE.pair.sight) { // the route pair's first trainer is not PLACE.trainer: both beside him, A walks into his sight
        await teleport(d, d.B, ...PLACE.pair.sight.b); await teleport(d, d.A, ...PLACE.pair.sight.at);
        for (const [dir, n] of PLACE.pair.sight.walk) await d.walk(d.A, dir, n);
        for (let i = 0; i < 60 && (await pairState(d.A)) !== 'battle'; i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
        turn = await waitTurn(d);
      } else turn = await startBattle(d);
      const rA = judge(await recorded(d.A), false), rB = judge(await recorded(d.B), false);
      t.check(`(2) ${PLACE.pair.names}, a real pair: two portraits in both games, at x ${LEFT_X} and ${FLANK_X}, both visible, the battle reaches its first turn`,
        !!turn && rA.ok && rB.ok && rA.shown === 2 && rB.shown === 2, `A: ${rA.text}; B: ${rB.text}; turn ${turn}`);
    } finally { await d.close(); }
  }
}
