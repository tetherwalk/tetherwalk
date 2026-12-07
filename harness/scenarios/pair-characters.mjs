// SPDX-License-Identifier: GPL-3.0-or-later

// pair-characters: both players' characters. Player 1 chose their character natively; Player 2 is the small version of it:
// on joining, Player 2 takes Player 1's gender (so the rival is the same in both games) and is drawn small in both games,
// Player 1 normal in both. Here A is a boy and B a girl: after connecting, B is a boy in their own game (save and avatar).
// The art (lib/art.lua, made from the ROM in memory) must equal the approved sheets of tools/sprite-small.mjs byte for
// byte: every sheet is read back through the game's own pointers in both games, and the partner's and B's own sprite
// tiles in VRAM are frames of the small sheet.
// Invented memory setup (it does not exist in the game): B's save is turned into a girl's and B's map reloaded (test warp).
import { execFileSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { Duo } from '../lib/duo.mjs';
import { ROOT, ROM } from '../lib/emu.mjs';
import { findRom, readRoms } from '../../tools/story-lib.mjs';
import { A, warpVia } from '../lib/game.mjs';
import { sym, REC, PLACE, K, dataFile } from '../lib/addr.mjs';

export const title = 'characters: Player 2 takes Player 1\'s character, drawn small in both games (the approved art, byte for byte)';

// Per game: the two characters (a boy and a girl), their own graphics ids, the spare ids the partner is drawn with, each sheet's
// [graphics id, frame table entry], the original sheets, the back pictures [own, spare] and the spare front pictures (Emerald's
// small rival), the tool's arguments and folder, and the two spots the test warps to (Route 101 / Route 1's grass). The original
// sheets are functions with the literal sym() call: tools/port-syms.mjs indexes only names written as sym('...') in harness/.
const EMERALD = {
  who: ['brendan', 'may'], gfx: [0, 89], spare: [76, 77], front: [91, 92], back: [[0, 4], [1, 5]], dir: '', tool: [],
  own: { brendan: { normal: [0, 0], running: [0, 9], machbike: [1, 0], surfing: [2, 0], fieldmove: [3, 0], acrobike: [63, 0], underwater: [111, 0], fishing: [137, 0] },
    may: { normal: [89, 0], running: [89, 9], machbike: [90, 0], acrobike: [91, 0], surfing: [92, 0], fieldmove: [93, 0], underwater: [112, 0], fishing: [138, 0] } },
  walk: ['normal', 'running'], spareKinds: ['normal', 'running'], originalWalk: () => sym('gObjectEventPic_BrendanNormal'), originalBack: () => sym('gTrainerBackPic_Brendan'),
  warpB: [0, 16, 8, 14], warpA: [0, 16, 7, 15], where: 'Route 101',
};
const FIRERED = {
  who: ['red', 'leaf'], gfx: [0, 7], spare: [14, 15], front: null, back: [[0, 2], [1, 3]], dir: `-${REC.id}`, tool: ['--game', REC.id],
  own: { red: { normal: [0, 0], surfrun: [2, 0], bike: [1, 0], fieldmove: [3, 0], fishing: [4, 0], vsbike: [6, 0] },
    leaf: { normal: [7, 0], surfrun: [9, 0], bike: [8, 0], fieldmove: [10, 0], fishing: [11, 0], vsbike: [13, 0] } },
  walk: ['normal', 'surfrun'], spareKinds: ['normal'],
  warpB: [PLACE.grass.group, PLACE.grass.map, PLACE.grass.x, PLACE.grass.y], warpA: [PLACE.grass.group, PLACE.grass.map, PLACE.grass.x, PLACE.grass.y + 1], where: 'Route 1',
};
const FRLG = REC.id === 'rr41' || REC.id === 'bpre' || REC.id === 'bpge' || REC.id === 'bpre1' || REC.id === 'bprs' || REC.id === 'bprf' || REC.id === 'bprd' || REC.id === 'bpri' || REC.id === 'bpgi' || REC.id === 'bpgd' || REC.id === 'bpgf' || REC.id === 'bpgs' || REC.id === 'bpge1'; // FireRed and LeafGreen: one source, one sprite set
// Radical Red 4.1: FireRed's pictures in its own moved tables (lua/data/rr41/sprites.lua): the walking sheet holds the
// 9 walking and the 11 running frames, the surf sheet is its own, and the Vs. Seeker picture is a separate copy of the field-move one
const RADICAL = { ...FIRERED,
  own: { red: { normal: [0, 0], surf: [2, 0], bike: [1, 0], fieldmove: [3, 0], fishing: [4, 0], vsseeker: [5, 0], vsbike: [6, 0] },
    leaf: { normal: [7, 0], surf: [9, 0], bike: [8, 0], fieldmove: [10, 0], fishing: [11, 0], vsseeker: [12, 0], vsbike: [13, 0] } },
  walk: ['normal'], spareKinds: ['normal'] };

const CFG = REC.id === 'rr41' ? RADICAL : FRLG ? FIRERED : EMERALD;
const [BOY, GIRL] = CFG.who, GFX_BOY = CFG.gfx[0], GFX_GIRL = CFG.gfx[1];
const SPARE = { [BOY]: CFG.spare[0], [GIRL]: CFG.spare[1] }, OWN = CFG.own, BACK = { [BOY]: CFG.back[0], [GIRL]: CFG.back[1] };
const FRONT = CFG.front && { [BOY]: CFG.front[0], [GIRL]: CFG.front[1] }; // own / spare back picture; spare front
const SPRITES_LUA = () => readFileSync(dataFile('sprites.lua'), 'utf8');
// a table of the generated sprites.lua: a number (the vanilla layout) or { base, stride, offset }
const luaTable = (name) => { const m = SPRITES_LUA().match(new RegExp(`\\b${name} = (?:\\{ (0x[0-9A-Fa-f]+), (0x[0-9A-Fa-f]+), (0x[0-9A-Fa-f]+) \\}|(0x[0-9A-Fa-f]+))`)); return m[4] ? [Number(m[4])] : m.slice(1, 4).map(Number); };
const LUA_TABLES = REC.id === 'rr41'; // Radical Red's generated sprites.lua names its tables (found by witnesses)
const GFX_PTRS = LUA_TABLES ? luaTable('GFX_INFO_PTRS')[0] : sym('gObjectEventGraphicsInfoPointers'), VRAM_OBJ = 0x06010000;
const BACK_TEMPLATES = LUA_TABLES ? luaTable('BACK_TEMPLATES')[0] : sym('sTrainerBackSpriteTemplates');
const [FRONT_PICS, FRONT_STRIDE, FRONT_OFF] = !FRONT ? [] : [sym('gTrainerFrontPicTable'), 8, 0];
// FireRed's sheets are read from the ROM's own generated lua/data/<rom>/sprites.lua (pret's names are not in the Emerald index)
const sheetAddr = (name) => Number(SPRITES_LUA().match(new RegExp(`name = "${name}", addr = (0x[0-9A-Fa-f]+)`))[1]);
const OWN_SHEETS = FRLG; // the sheets named in the generated sprites.lua
const ORIGINAL_WALK = OWN_SHEETS ? sheetAddr(`${BOY}-overworld-normal`) : CFG.originalWalk();
const ORIGINAL_BACK = OWN_SHEETS ? sheetAddr(`${BOY}-battle-back`) : CFG.originalBack(); // the boy's original sheets

const gender = async (e) => e.r8((await e.r32(A.gSaveBlock2Ptr)) + 8);
// struct ObjectEvent: the graphics id is a u8 at +5 and the sprite id a u8 at +4 in Emerald 1.0; in 1.9.2 a u16 at +4 and a u8 at +0x23
const GFX_AT = K.OBJ_GFX_AT ?? 5, GFX_BYTES = K.OBJ_GFX_BYTES ?? 1, SPRITE_AT = K.OBJ_SPRITE_AT ?? 4;
const objGfx = (e, id) => (GFX_BYTES === 2 ? e.r16 : e.r8).call(e, A.gObjectEvents + id * 0x24 + GFX_AT);
const avatarGfx = async (e) => objGfx(e, await e.r8(A.gPlayerAvatar + 5));
const partnerGfx = (e) => e.lua(`local c = coop.client; if not c.obj_id then return "none" end return tostring(emu:read${GFX_BYTES * 8}(${A.gObjectEvents} + c.obj_id * 0x24 + ${GFX_AT}))`);
const partnerObj = (e) => e.lua('return tostring(coop.client.obj_id or -1)').then(Number);

// The approved sheets (ROM-derived: made here if missing, never committed).
function sheets() {
  const dir = join(ROOT, '.local', `sprites-small${CFG.dir}`);
  if (!existsSync(join(dir, `${GIRL}-battle-back.4bpp`)) || (FRONT && !existsSync(join(dir, `${GIRL}-front.4bpp.lz`)))) {
    // Emerald's small sheets are made from the English Emerald dump (the tool's maps are bpee's addresses); a translation (bpes, bpef,
    // bped, bpei) draws the same sheets, so it is the BPEE dump that builds them, found by its SHA-1 like the story tools do
    const source = CFG === EMERALD && REC.id !== 'bpee' ? findRom(readRoms().find((r) => r.id === 'bpee')) : ROM;
    execFileSync(process.execPath, [join(ROOT, 'tools', 'sprite-small.mjs'), source, ...CFG.tool], { windowsHide: true, stdio: 'ignore' });
  }
  return (name) => readFileSync(join(dir, name));
}
const frameData = async (e, gfx, entry, into = 0) => (await e.r32((await e.r32((await e.r32(GFX_PTRS + gfx * 4)) + 0x1c)) + entry * 8)) + into;
const backData = async (e, pic) => e.r32(await e.r32(BACK_TEMPLATES + pic * 0x18 + 0x0c)); // Emerald 1.0 and 1.9.2 share the 0x18-byte templates
const same = async (e, addr, want) => (await e.rr(addr, want.length)).equals(want);
// The tiles in VRAM of an object event's sprite (one frame: 16x32, a game's 32x32) are one of the frames of `sheet`.
const FRAME = CFG.frame ?? 0x100;
async function drawnFrom(e, objId, sheet) {
  if (objId < 0) return false;
  const sprite = await e.r8(A.gObjectEvents + objId * 0x24 + SPRITE_AT);
  const tile = (await e.r16(sym('gSprites') + sprite * 0x44 + 4)) & 0x3ff; // gSprites[sprite].oam.tileNum
  const vram = await e.rr(VRAM_OBJ + tile * 32, FRAME);
  for (let f = 0; f < sheet.length; f += FRAME) if (sheet.subarray(f, f + FRAME).equals(vram)) return true;
  return false;
}

export default async function (t, states) {
  const file = sheets();
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.B.w8((await d.B.r32(A.gSaveBlock2Ptr)) + 8, 1);
    await warpVia(d.B, ...CFG.warpB, { adv: (n) => d.step(n) });
    await warpVia(d.A, ...CFG.warpA, { adv: (n) => d.step(n) });
    t.note(`invented setup: B\'s save turned into a girl\'s and both warped to ${CFG.where} (B\'s map loads as the girl\'s); A is a boy`);
    const before = `B gender ${await gender(d.B)}, avatar ${await avatarGfx(d.B)}`;
    t.check('before joining, B is the girl', (await gender(d.B)) === 1 && (await avatarGfx(d.B)) === GFX_GIRL, before);
    await d.connect();
    const used = await d.until(async () => (await gender(d.B)) === 0 && (await avatarGfx(d.B)) === GFX_BOY, { max: 600 });
    t.check('after joining, B takes A\'s character: a boy in their save, the boy\'s avatar', used >= 0,
      `${before} -> gender ${await gender(d.B)}, avatar ${await avatarGfx(d.B)} (${used} frames)`);
    const seen = await d.until(async () => (await partnerGfx(d.A)) === String(SPARE[BOY]), { max: 600 });
    t.check('A sees B with the spare graphics id of the small boy', seen >= 0, `A's partner object: ${await partnerGfx(d.A)}`);
    t.check('A keeps their own character', (await gender(d.A)) === 0 && (await avatarGfx(d.A)) === GFX_BOY, `A gender ${await gender(d.A)}, avatar ${await avatarGfx(d.A)}`);

    // every sheet through the game's pointers, against the approved files
    const bad = [];
    for (const who of CFG.who) {
      for (const [kind, [gfx, entry, into]] of Object.entries(OWN[who])) {
        const want = file(`${who}-overworld-${kind}.4bpp`);
        if (!(await same(d.B, await frameData(d.B, gfx, entry, into), want))) bad.push(`B ${who} ${kind}`);
        if (CFG.spareKinds.includes(kind) && !(await same(d.A, await frameData(d.A, SPARE[who], entry, into), want))) bad.push(`A spare ${who} ${kind}`);
      }
      const back = file(`${who}-battle-back.4bpp`), front = FRONT && file(`${who}-front.4bpp.lz`);
      if (!(await same(d.B, await backData(d.B, BACK[who][0]), back))) bad.push(`B ${who} back`);
      if (!(await same(d.A, await backData(d.A, BACK[who][1]), back))) bad.push(`A spare ${who} back`);
      if (FRONT) for (const [n, e] of [['A', d.A], ['B', d.B]]) if (!(await same(e, await e.r32(FRONT_PICS + FRONT[who] * FRONT_STRIDE + FRONT_OFF), front))) bad.push(`${n} ${who} front`);
    }
    t.check('the art in both games equals the approved sheets byte for byte (every sheet via the game\'s pointers)', bad.length === 0, bad.join(', ') || 'all equal');
    const orig = [await frameData(d.A, GFX_BOY, 0), await frameData(d.B, SPARE[BOY], 0), await backData(d.A, BACK[BOY][0]), await backData(d.B, BACK[BOY][1])];
    t.check('Player 1 stays normal: their own sheets in A, the spare ids in B', orig[0] === ORIGINAL_WALK && orig[1] === ORIGINAL_WALK &&
      orig[2] === ORIGINAL_BACK && orig[3] === ORIGINAL_BACK, orig.map((v) => v.toString(16)).join(' '));
    const walk = Buffer.concat(CFG.walk.map((k) => file(`${BOY}-overworld-${k}.4bpp`)));
    // the frame's tiles reach VRAM in a later vblank (the partner's object is made again when its graphics change)
    const inVram = async () => [await drawnFrom(d.A, await partnerObj(d.A), walk), await drawnFrom(d.B, await d.B.r8(A.gPlayerAvatar + 5), walk)];
    const drawn = await d.until(async () => (await inVram()).every(Boolean), { max: 300 });
    t.check('in VRAM: B drawn with a small frame in A\'s game (the partner) and in their own', drawn >= 0,
      `A, B: ${(await inVram()).join(', ')} (${drawn} frames)`);
  } finally { await d.close(); }
}
