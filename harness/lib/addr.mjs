// SPDX-License-Identifier: GPL-3.0-or-later

// The active ROM ($COOP_ROM) and where its addresses live: its record of lua/data/roms.lua (game code + revision byte, as
// lua/lib/romselect.lua; the loader still checks the CRC32), its data folder, and the map of the BPEE addresses lua/ still
// hard-codes to this ROM (lua/data/<dir>/pinned.lua, tools/port-syms.mjs). The bench's address indirection (see docs for porting): a scenario never pastes an address, it asks `sym("pretName")`.
import { readFileSync, existsSync, openSync, readSync, closeSync } from 'node:fs';
import { join } from 'node:path';
import { createHash } from 'node:crypto';
import { ROM, ROOT, PATCH, BENCH_ROM_AS } from './emu.mjs';
import { gameImage } from './patch.mjs';

const DATA_ROOT = join(ROOT, 'lua', 'data');
// Trap: the record pattern ends at the first `}`, which in a record with a lacks list is that list's own: `lacks` comes
// from the matched text, but anything written after the list (rr41's `hack = true, playable = true`) is not seen, so rr41 parses as
// hack false and its FAMILY is 'frlg' (the FireRed family's scenarios run on it, and many pass on that). Left as it is: changing it
// moves rr41 out of the FireRed family in every scenario at once.
const roms = [...readFileSync(join(DATA_ROOT, 'roms.lua'), 'utf8')
  .matchAll(/\{\s*id = "(\w+)", gameCode = "(\w{4})", revision = (\d+),[^}]*?sha1 = "(\w+)",[^}]*?lang = "(\w+)",\s*dir = (?:nil|"(\w+)")[^}]*\}/g)]
  .map((m) => ({ id: m[1], gameCode: m[2], revision: Number(m[3]), sha1: m[4].toUpperCase(), lang: m[5], dir: m[6] ?? null,
    playable: !/playable = false/.test(m[0]), hack: /hack = true/.test(m[0]), engine: /engine = "(\w+)"/.exec(m[0])?.[1] ?? null,
    lacks: [.../lacks = \{([^}]*)/.exec(m[0])?.[1].matchAll(/"(\w+)"/g) ?? []].map((x) => x[1]) }));

function identify(path) {
  if (!existsSync(path)) return roms[0]; // run.mjs refuses a missing ROM; importing must not fail before that
  // a modified copy run as a record (COOP_BENCH_ROM_AS, emu.mjs): that record's addresses, whatever its header says
  const as = !PATCH && BENCH_ROM_AS && roms.find((r) => r.id === BENCH_ROM_AS);
  if (as) return as;
  if (PATCH) { // a ROM hack: its record is the one whose sha1 is the patched image's (several hacks share a game code)
    const sha1 = createHash('sha1').update(gameImage(path, PATCH)).digest('hex').toUpperCase();
    const rec = roms.find((r) => r.sha1 === sha1);
    if (!rec) throw new Error(`${PATCH} on ${path}: the patched image (sha1 ${sha1.toLowerCase()}) is not in lua/data/roms.lua`);
    // a record not playable yet runs only under the bench-only unlock (COOP_BENCH_UNLOCK=<its id>; harness/lib/emu.mjs)
    if (!rec.playable && process.env.COOP_BENCH_UNLOCK !== rec.id)
      throw new Error(`${rec.id}: recognised, but not playable yet (lua/data/roms.lua playable = false); the bench-only unlock is COOP_BENCH_UNLOCK=${rec.id}`);
    return rec;
  }
  return fileRec(path);
}
// the record of the file on disk, by game code and revision (a hack's base ROM under COOP_PATCH)
function fileRec(path) {
  const h = Buffer.alloc(0xC0), fd = openSync(path, 'r');
  try { readSync(fd, h, 0, 0xC0, 0); } finally { closeSync(fd); }
  const code = h.toString('latin1', 0xAC, 0xB0), rec = roms.find((r) => !r.hack && r.gameCode === code && r.revision === h[0xBC]);
  if (!rec) throw new Error(`${path}: ${code} rev${h[0xBC]} is not in lua/data/roms.lua`);
  return rec;
}

export const REC = identify(ROM);
// the ROM file on disk: the active record, or the base ROM a hack's patch applies to (patch-memory-only checks its SHA-1)
export const DISK_REC = PATCH && existsSync(ROM) ? fileRec(ROM) : REC;
// a ROM hack is active: its image is $COOP_ROM patched in memory by $COOP_PATCH (identify above). REC.hack is not this (the record
// pattern's trap at the top: rr41 parses as hack false), so a vanilla-only scenario asks HACK
export const HACK = Boolean(PATCH);
// The game family of the active record (a green run on a translated dump must mean what it means on English bpee / bpre): 'emerald'
// (bpee and its translations bpes bpef bped bpei), 'frlg' (FireRed and LeafGreen, every language and revision), else the record's own id
// (a hack). FAMILY_BASE is the English reference of the family ('bpee', 'bpre'), the key of per-family tables.
const familyOf = (r) => (r.hack ? r.id : /^BPE/.test(r.gameCode) ? 'emerald' : /^BP[RG]/.test(r.gameCode) ? 'frlg' : r.id);
export const FAMILY = familyOf(REC);
export const FAMILY_BASE = { emerald: 'bpee', frlg: 'bpre' }[FAMILY] ?? REC.id;
export const isFamily = (...names) => names.includes(FAMILY) || names.includes(REC.id);
// a data file of the active ROM: lua/data/<dir>/<file>, falling back to lua/data/<file> (lib/romselect.lua does the same)
export const dataFile = (f) => (REC.dir && existsSync(join(DATA_ROOT, REC.dir, f)) ? join(DATA_ROOT, REC.dir, f) : join(DATA_ROOT, f));

const pinnedMap = new Map(REC.dir ? [...readFileSync(join(DATA_ROOT, REC.dir, 'pinned.lua'), 'utf8')
  .matchAll(/\[0x([0-9A-F]{8})\] = 0x([0-9A-F]{8}),/g)].map((m) => [parseInt(m[1], 16), parseInt(m[2], 16)]) : []);
// the battle-engine symbols the Bench arena and the tune seats need (BattleControllerDummy is the probe): the English
// reference has them, a dump only where lua/data/<dir>/pinned.lua carries the oracle ports
export const ORACLE = !REC.dir || /-- (line \d+: )?BattleControllerDummy( \(pointer\))?$/m.test(readFileSync(join(DATA_ROOT, REC.dir, 'pinned.lua'), 'utf8'));
const index = JSON.parse(readFileSync(join(ROOT, 'tools', 'port-syms-index.json'), 'utf8'));
const names = index.items;

// symbols.lua `addr` (lua/data/ for BPEE, lua/data/<dir>/ for another ROM): read with a minimal regex, without duplicating
// the addresses in JS. The active ROM's own addresses, by pret name.
export const A = Object.fromEntries([...readFileSync(dataFile('symbols.lua'), 'utf8').matchAll(/^\s+(\w+) = (0x[0-9A-Fa-f]+),/gm)]
  .map((m) => [m[1], Number(m[2])]));

// symbols.lua `const` (decimal numbers): the per-game constants and SaveBlock offsets the client reads (SB1_FLAGS, MAILBOX...)
export const K = Object.fromEntries([...readFileSync(dataFile('symbols.lua'), 'utf8').matchAll(/^\s+([A-Z][A-Z0-9_]*) = (-?\d+),/gm)]
  .map((m) => [m[1], Number(m[2])]));
// Radical Red 4.1: its oracle calls CFRU's own estimator (symbols const CFRU_DMG_CALC), not the Gen 3 AI_CalcDmg + TypeCalc
// every scenario written for the vanilla oracle (K.ORACLE) assumes: those keep seeing no oracle there, and the CFRU one is K.CFRU_ORACLE
export const CFRU_ORACLE = K.CFRU_DMG_CALC !== undefined && K.ORACLE !== undefined;
if (CFRU_ORACLE) { K.CFRU_ORACLE = K.ORACLE; delete K.ORACLE; }
// the mod's mailbox in RAM (lua/lib/mailbox.lua ADDR): free EWRAM after the saveblocks, per ROM
export const MAILBOX = K.MAILBOX;
// a flag id by name (lua/data/<dir>/flags.lua `named`), for the flags a scenario reads that differ between games
const FLAGS_NAMED = Object.fromEntries([...readFileSync(dataFile('flags.lua'), 'utf8').matchAll(/^\s+(FLAG_\w+) = (0x[0-9A-Fa-f]+),/gm)]
  .map((m) => [m[1], Number(m[2])]));
export function flagId(name) {
  if (FLAGS_NAMED[name] === undefined) throw new Error(`${name} is not in ${dataFile('flags.lua')} named`);
  return FLAGS_NAMED[name];
}

// The active ROM's address of a symbol lua/ hard-codes, by its pret name (tools/port-syms-index.json); a code symbol comes
// with its Thumb bit, as callbacks are stored.
export function romSym(name, { soft = false } = {}) {
  const hits = Object.entries(names).filter(([, it]) => it.n === name).map(([h, it]) => [parseInt(h, 16), it]);
  const [bpee] = hits.find(([v, it]) => it.k !== 'fn' || v & 1) ?? hits[0] ?? [];
  if (bpee === undefined) throw new Error(`${name} is not an address lua/ uses (tools/port-syms-index.json)`);
  return pin(name, bpee, soft);
}
// the same, or null where the active ROM's data have no address for it yet (a closed build's name still false)
export const romSymOr = (name) => romSym(name, { soft: true });
function pin(name, bpee, soft = false, rec = REC, map = pinnedMap) {
  if (!rec.dir) return bpee;
  // a field of a variable ("gPaletteFade+0x7"): the variable relocated plus the same offset (pret's struct is shared)
  const it = names[bpee.toString(16).toUpperCase().padStart(8, '0')];
  const v = it?.k === 'site' && names[it.c]?.k === 'data' && map.has(parseInt(it.c, 16))
    ? map.get(parseInt(it.c, 16)) + it.o : map.get(bpee);
  if (v === undefined && soft) return null;
  if (v === undefined) throw new Error(`${name} (0x${bpee.toString(16)}) is not in lua/data/${rec.dir}/pinned.lua`);
  return v;
}

// The active ROM's address of any pret symbol the bench reads, `sym("gPlayerParty")`, or of a field / offset inside one,
// `sym("gPaletteFade+0x7")`. Order: symbols.lua (what the client itself uses, per ROM), then the names tools/port-syms.mjs
// indexed from harness/ and relocated into pinned.lua. A name missing from both is not pasted: write `sym("Name")` and run
// `node tools/port-syms.mjs --index <pokeemerald.sym>`. A code symbol comes WITHOUT its Thumb bit, as in symbols.lua:
// `fn()` is the callback value the game stores (Thumb bit set); compare a stored pointer with `sym() === ptr & ~1`.
export function sym(name) {
  if (A[name] !== undefined) return A[name];
  const h = index.names?.[name];
  if (h === undefined) throw new Error(`${name} is not in tools/port-syms-index.json; rebuild it (node tools/port-syms.mjs --index <pokeemerald.sym>)`);
  const v = pin(name, parseInt(h, 16));
  return index.items[h]?.k === 'fn' ? v & ~1 : v;
}
export const fn = (name) => sym(name) | 1;

// The addresses of a second ROM of the same family, for the other seat of a bench that runs two games (Duo.start `romB`; the
// harness/lib/game.mjs helpers read them from the emulator's `syms`): its record, its symbols.lua `A` and its `sym`. Everything
// else exported here (A, K, PLACE, TEXT...) stays the first ROM's; the family's `const` and map places are shared.
export function symsOf(path) {
  const rec = fileRec(path);
  if (familyOf(rec) !== FAMILY) throw new Error(`${path}: ${rec.id} is not of the family of ${REC.id}`);
  const dir = rec.dir ? join(DATA_ROOT, rec.dir) : DATA_ROOT;
  const file = (f) => (existsSync(join(dir, f)) ? join(dir, f) : join(DATA_ROOT, f));
  const A2 = Object.fromEntries([...readFileSync(file('symbols.lua'), 'utf8').matchAll(/^\s+(\w+) = (0x[0-9A-Fa-f]+),/gm)]
    .map((m) => [m[1], Number(m[2])]));
  const map = new Map(rec.dir ? [...readFileSync(file('pinned.lua'), 'utf8').matchAll(/\[0x([0-9A-F]{8})\] = 0x([0-9A-F]{8}),/g)]
    .map((m) => [parseInt(m[1], 16), parseInt(m[2], 16)]) : []);
  const sym2 = (name) => {
    if (A2[name] !== undefined) return A2[name];
    const h = index.names?.[name];
    if (h === undefined) throw new Error(`${name} is not in tools/port-syms-index.json`);
    const v = pin(name, parseInt(h, 16), false, rec, map);
    return index.items[h]?.k === 'fn' ? v & ~1 : v;
  };
  return { rec, A: A2, sym: sym2 };
}
// The title screen's callback2 (the value gMain.callback2 holds while it waits for START), from the active ROM's generated
// lua/data/<id>/intro.lua: the first callback of the stage 3 entry (Emerald's MainCB2 is not FireRed's title)
const INTRO_LUA = readFileSync(dataFile('intro.lua'), 'utf8');
const hexAfter = (from, key) => Number(new RegExp(`${key} = (0x[0-9A-Fa-f]+)`).exec(INTRO_LUA.slice(from))[1]);
const stage3 = INTRO_LUA.indexOf('stage = 3,');
// The intro movie's callback2 (the screen after the copyright one, which one key skips): the expansion's own intro screen where the
// build has one (EXPANSION_INTRO builds: CB2_ExpansionIntro, then the old movie's MainCB2_Intro for a few frames), else MainCB2_Intro
export const introCb2In = (text, name) => { const m = new RegExp(`\\[(0x[0-9A-Fa-f]+)\\] = true, -- ${name}\\b`).exec(text); return m && Number(m[1]); };
export const introMenuAuto = /\bauto = true\b/.test(INTRO_LUA); // the main menu starts a new game without being shown
export const introMovieCb2 = introCb2In(INTRO_LUA, 'CB2_ExpansionIntro') ?? introCb2In(INTRO_LUA, 'MainCB2_Intro');
export const titleCb2 = Number(/\[(0x[0-9A-Fa-f]+)\]/.exec(INTRO_LUA.slice(stage3))[1]);
// ... the task that runs once the title waits for START, the main menu's callback2 and its input task (same file)
export const titleTask = hexAfter(stage3, 'task');
export const menuCb2 = hexAfter(INTRO_LUA.indexOf('menu = {'), 'cb2');
export const menuInput = hexAfter(INTRO_LUA.indexOf('menu = {'), 'input');
// A tweak site by Emerald's name, `site("Cmd_getexp+0x33e")`: the active ROM's address from its own names.lua (generated, so a site that
// moved on another game is the one its data says), or null where the game has no such site
const NAMES = Object.fromEntries([...readFileSync(dataFile('names.lua'), 'utf8').matchAll(/^\s+\["([^"]+)"\] = (0x[0-9A-Fa-f]+|false),/gm)]
  .map((m) => [m[1], m[2] === 'false' ? null : Number(m[2])]));
export function site(name) {
  if (NAMES[name] === undefined) throw new Error(`${name} is not in ${dataFile('names.lua')}`);
  return NAMES[name];
}
// An address as the client log prints it: 0x08292781
export const hex8 = (v) => `0x${(v >>> 0).toString(16).toUpperCase().padStart(8, '0')}`;
// The defeat text pointer of the pair-battle trainer `id` (lua/data/pairs.lua of the active ROM: the tool relocates it through
// the trainerbattle command, a text has no content a port could search for). A game whose rows end with a level offset after the
// text (a rebuilt game: the battle's level is the player's highest plus it) has that number after the pointer.
export const pairText = (id) => Number(readFileSync(dataFile('pairs.lua'), 'utf8')
  .match(new RegExp(String.raw`^  \[${id}\] = \{[^}]*, (0x[0-9a-fA-F]{8})(?:, -?\d+)? \}`, 'm'))[1]);
// The game's own name of Littleroot Town in the active ROM's language, in the title case the client gives the portal (a region map
// entry, lib/invite.lua): what the invitation and the indicator say. Text of the game, not an address; add a ROM's name here.
export const ZONE_LITTLEROOT = { bpee: 'Littleroot Town', bpes: 'Villa Raíz', bpef: 'Bourg-En-Vol', bped: 'Wurzelheim', bpei: 'Albanova' }[REC.id];
// Game text the bench compares, per ROM (the game's own text, in its language). A character the bench's text() cannot decode shows
// as '·' (accents, ¡ ¿), so the Spanish patterns use '.' there. Name = what the link-battle player slots show.
const TEXT = {
  bpee: {
    calvinRick: 'CALVIN/RICK', calvinRickIntro: /YOUNGSTER CALVIN and BUG CATCHER RICK/,
    wattsonIntro: /^LEADER WATTSON would like to battle/, wattsonOut: /^LEADER WATTSON sent out \S+ and \S+/, wattsonTwice: /WATTSON.*WATTSON/,
  },
  bpes: {
    calvinRick: 'CALIXTO/JANO', calvinRickIntro: /JOVEN CALIXTO y CAZABICHOS JANO/, // "Derrota para ..." / the challenge: the class names are in both
    wattsonIntro: /A luchar contra L.DER ERICO/, wattsonOut: /son la opci.n de L.DER ERICO/, wattsonTwice: /ERICO.*ERICO/,
  },
  // the bench's text() shows an accent as '·', so the patterns use '.' there
  bpef: {
    calvinRick: 'CALVIN/OMAR', calvinRickIntro: /GAMIN CALVIN et SCOUT OMAR/,
    wattsonIntro: /^Un combat est lanc. par CHAMPION VOLTERE/, wattsonOut: /sont envoy.s par CHAMPION VOLTERE/, wattsonTwice: /VOLTERE.*VOLTERE/,
  },
  bped: {
    calvinRick: 'ANSGAR/BALDUR', calvinRickIntro: /TEENAGER ANSGAR und K.FERSAMMLER BALDUR/,
    wattsonIntro: /^Eine Herausforderung von LEITER WALTER/, wattsonOut: /von LEITER WALTER in den Kampf geschickt/, wattsonTwice: /WALTER.*WALTER/,
  },
  bpei: {
    calvinRick: 'MATTEO/RICK', calvinRickIntro: /MATTEO, BULLO, e RICK, PIGLIAMOSCHE/,
    wattsonIntro: /^Parte la sfida di WALTER, CAPOPALESTRA/, wattsonOut: /mandati in campo da WALTER, CAPOPALESTRA/, wattsonTwice: /WALTER.*WALTER/,
  },
  // FireRed: the route pair is Ben + Colton (PLACE.pair); the names keys keep Emerald's for the scenarios that read them
  // design A: gLinkPlayers [2] is trainer B and [3] trainer A; the intro names both with their classes in
  // one order on both machines; there is no trainer defeat text: the link text names both, in the intro's
  // order on both machines (the stub's show_intro_text)
  bpre: { calvinRick: 'COLTON/BEN', calvinRickIntro: /YOUNGSTER BEN and BUG CATCHER COLTON/,
    calvinRickLose: /beat BEN and COLTON!/,
    // leader-alone-vs-pair: Koga alone with four Pokémon (PLACE.big)
    wattsonIntro: /LEADER KOGA would like to battle/, wattsonOut: /LEADER KOGA sent out \S+ and \S+/, wattsonTwice: /KOGA.*KOGA/ },
};
// LeafGreen is FireRed's source: the same maps, trainers and texts (the version-exclusive Pokemon are not what a scenario reads)
TEXT.bpge = TEXT.bpre;
TEXT.bpre1 = TEXT.bpre;
TEXT.bpge1 = TEXT.bpge;
// FireRed in Spanish: read from the BPRS dump (a bench frame of pair-trainer-battle-trigger and leader-alone-vs-pair); the bench's text() shows an accent as a dot
TEXT.bprs = { calvinRick: 'CORNELI/BEN', calvinRickIntro: /JOVEN BEN y CAZABICHOS CORNELIO quieren luchar/, calvinRickLose: /Derrotaste a CORNELI y BEN!/,
  wattsonIntro: /A luchar contra L.DER KOGA/, wattsonOut: /son la opci.n de L.DER KOGA/, wattsonTwice: /KOGA.*KOGA/ };
// FireRed in French: read from a bench frame of pair-trainer-battle-trigger and leader-alone-vs-pair
TEXT.bprf = { calvinRick: 'PIOTR/BEN', calvinRickIntro: /GAMIN BEN et SCOUT PIOTR veulent se battre/, calvinRickLose: /PIOTR et BEN ont perdu!/,
  wattsonIntro: /Un combat est lanc. par CHAMPION KOGA/, wattsonOut: /sont envoy.s par CHAMPION KOGA/, wattsonTwice: /KOGA.*KOGA/ };
// FireRed in German
TEXT.bprd = { calvinRick: 'ATTILA/EGON', calvinRickIntro: /TEENAGER EGON und K.FERSAMMLER ATTILA m.chten k.mpfen/, calvinRickLose: /Spieler besiegt ATTILA und EGON!/,
  wattsonIntro: /Eine Herausforderung von LEITER KOGA/, wattsonOut: /werden von LEITER KOGA in den Kampf geschickt/, wattsonTwice: /KOGA.*KOGA/ };
// FireRed in Italian
TEXT.bpri = { calvinRick: 'RENATO/BEN', calvinRickIntro: /Parte la sfida di BULLO BEN e PIGLIAMOSCHE RENATO/, calvinRickLose: /RENATO e BEN hanno perso la sfida!/,
  wattsonIntro: /Parte la sfida di KOGA, CAPOPALESTRA/, wattsonOut: /mandati in campo da KOGA, CAPOPALESTRA/, wattsonTwice: /KOGA.*KOGA/ };
// LeafGreen in Spanish, French, German and Italian: FireRed's script text is LeafGreen's (same Ben/Colton, same Koga); each is
// set equal to the FireRed language's and the bench frames of pair-trainer-battle-trigger and leader-alone-vs-pair on that ROM confirm it
TEXT.bpgs = TEXT.bprs;
TEXT.bpgf = TEXT.bprf;
TEXT.bpgd = TEXT.bprd;
TEXT.bpgi = TEXT.bpri;
const imageName = (id) => {
  const at = (A.gTrainers + K.TRAINER_SIZE * id + K.TRAINER_NAME) & 0x1FFFFFF; // the offset in the image
  return gameText(gameImage(ROM, PATCH).subarray(at, at + 7));
};
const reEsc = (x) => x.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
// The image's own trainer names, in FireRed's design A order (gLinkPlayers [2] is trainer B, [3] trainer A; the link text names both,
// A first): the base of Radical Red's texts
const FR_HACK_TEXT = {
  get calvinRick() { return `${imageName(PLACE.pair.b)}/${imageName(PLACE.pair.a)}`; },
  get calvinRickIntro() { return new RegExp(`\\S ${reEsc(imageName(PLACE.pair.a))}\\S* and \\S.* ${reEsc(imageName(PLACE.pair.b))}`); },
  get calvinRickLose() { return new RegExp(`beat ${reEsc(imageName(PLACE.pair.a))}\\S* and ${reEsc(imageName(PLACE.pair.b))}`); },
  // leader-alone-vs-pair: the big leader (PLACE.big) by the image's own name; CFRU's own intro line: "You are challenged by Leader Leader T!"
};
// Pokémon Radical Red 4.1 (rr41, bench-only unlock): the image's own names, in FireRed's design A order; leader-alone-vs-pair's
// lone leader is Brock (PLACE.big), in the image's mixed case. Radical Red rewrote the trainer intro (read in
// gDisplayedStringBattle): "You are challenged by Leader Brock!" where FireRed says "LEADER BROCK would like to battle!"
TEXT.rr41 = Object.defineProperties({ wattsonIntro: /You are challenged by Leader Brock!/, wattsonOut: /Brock sent out \S+ and \S+/, wattsonTwice: /Brock.*Brock/ },
  Object.getOwnPropertyDescriptors(FR_HACK_TEXT));
export const TEXTS = TEXT[REC.id];
// Game text (the Gen 3 character set) to a string: the letters, digits and the punctuation names and phrases use (pair-trainer-battle-trigger.mjs's text())
function gameText(b) {
  let s = '';
  for (let i = 0; i < b.length && b[i] !== 0xff; i++) {
    const c = b[i];
    s += c >= 0xbb && c <= 0xd4 ? String.fromCharCode(65 + c - 0xbb) : c >= 0xd5 && c <= 0xee ? String.fromCharCode(97 + c - 0xd5)
      : c >= 0xa1 && c <= 0xaa ? String(c - 0xa1) : c === 0 ? ' ' : ({ 0xab: '!', 0xac: '?', 0xad: '.', 0xae: '-', 0xb4: "'", 0xb8: ',' })[c] ?? '·';
  }
  return s.trim();
}
// The places and story pieces the core scenarios (smoke, partner-avatar-follows to rom-identity) use, per game: maps, tiles, a trainer, a one-time scene. Read
// from pret's map JSON (data/maps/<Map>/map.json); never an address.
// the bag's pockets as [offset in SaveBlock1 + K.SB1_BAG, slots], from the game's generated constants (K.BAG_*, tools/games/*.mjs)
const POCKETS = { items: [K.BAG_ITEMS_AT, K.BAG_ITEMS_N], key: [K.BAG_KEY_AT, K.BAG_KEY_N], balls: [K.BAG_BALLS_AT, K.BAG_BALLS_N],
  tms: [K.BAG_TMS_AT, K.BAG_TMS_N], berries: [K.BAG_BERRIES_AT, K.BAG_BERRIES_N] };
const EMERALD_PLACE = {
    // the home town the boot leaves the player in (state "littleroot"), its house door (the tile in front of it: warpVia's way
    // in) and the house's map group
    home: { group: 0, map: 9 }, door: [5, 9], house: 1,
    // a readable sign in the home town: the walk from the boot position to the tile below it, then the key that faces it (screen-sync-shared-scene)
    // goto: the tile to read it from, for a scenario that walks by position (a one-tile hold only turns the player on Emerald)
    sign: { walk: [['DOWN', 1], ['RIGHT', 3], ['UP', 1]], goto: [7, 9], face: 'UP' }, // Littleroot's sign at (7,8), read from (7,9)
    // a wild-grass spot (Route 101, next to the grass) and the var that keeps its opening scene from holding the player
    grass: { group: 0, map: 16, x: 10, y: 11, done: [0x60, 3],
      // its species as [first, last, internal - national] (Route 101: Poochyena 286, Zigzagoon 288, Wurmple 290) and whether the
      // game has mass outbreaks (wild-pair-battle (3))
      nat: [277, 290, 25], outbreak: true, name: 'Route 101' },
    // the bag (SaveBlock1 + K.SB1_BAG): each pocket's [offset, slots] (pret include/global.h); balls = the pocket the bench's
    // Master Ball goes in and ballsUi its index in the battle bag's pocket order; ballsUiAt() = where the open bag keeps its
    // pocket (gBagPosition.pocket). A function with the literal sym() call: tools/port-syms.mjs indexes only the names written
    // as sym('...') / fn('...') in harness/, so a name kept in a string is never indexed (nor relocated for BPES)
    bag: { pockets: POCKETS,
      balls: 'balls', ballsUi: 1, ballsUiAt: () => sym('gBagPosition+0x5') },
    // the trainer the "together" rule is checked on (state "route102"): Calvin on Route 102, facing south, sight 3. The
    // player starts 3 tiles east of his line; sight = the walk into it (stops at stopX), talk = the walk to his side facing him
    trainer: { group: 0, map: 17, x: 36, y: 16, flag: 0x63e, name: 'Calvin', prize: 80, // prize: what he pays alone (free-story-mode: 4 x 5 x 4)
      sight: [['LEFT', 3]], stopX: 33, arrive: [33, 16],
      talk: [['UP', 2], ['LEFT', 2]] },
    // a one-time story scene: Littleroot Town's (11,1) with VAR_LITTLEROOT_TOWN_STATE = 1; path = from the home state to the
    // tile before it, near = the partner's walk to 4 tiles from it
    scene: { tile: [11, 1], var: [0x50, 1], path: [['DOWN', 1], ['RIGHT', 7], ['UP', 8]], near: [['DOWN', 1], ['RIGHT', 7], ['UP', 5]] },
    storyFlag: 82, // FLAG_RESCUED_BIRCH, a shared story flag
    // busy maps for the NPC sync's long runs (npc-sync-busy-maps, harness/lib/boot.mjs BUSY_MAPS): Slateport's market square and Route 110
    busy: [{ name: 'slateport', group: 0, map: 1, x: 30, y: 29 }, { name: 'route110', group: 0, map: 25, x: 10, y: 11 }],
    // the NPC npc-sync-talk talks to: Route 101's look-around man, local id 1 at (x, y); A stands below him, B to his right
    talk: { group: 0, map: 16, lid: 1, x: 16, y: 8, name: "Route 101's look-around man" },
    // npc-animation-sync: Oldale Town's Pokémon Center 1F (2:2): the nurse stands behind the counter at (7,2); A at (7,4) talks to her over the counter,
    // B beside A at (8,4) in her view
    nurse: { group: 2, map: 2, a: [7, 4], b: [8, 4], x: 7, y: 2, name: "Oldale Town's Pokémon Center's nurse" },
    menuSave: 5,   // MENU_ACTION_SAVE, the start menu's SAVE action (src/start_menu.c)
    // pair battles (pair-trainer-battle-trigger to ko-own-half): the route pair the "route102" state walks into (trainer above sees A; lua/data/pairs.lua) and
    // their prize share; the first gym (first-gym-pair): the warp spots in front of the leader and behind, ids, Pokémon per trainer
    pair: { a: 318, b: 615, names: 'Calvin + Rick', levels: [5, 4], party: '5,4,4', share: 72, prize: '(80 from Calvin + 64 from Rick) / 2 = 72' },
    // a loose one-Pokémon trainer and the trainer of his map he is paired with (pair-trainer-battle-trigger): Josh + Tommy, Rustboro City gym
    loose: { group: 11, map: 3, a: [5, 10], b: [4, 10], id: 320, partner: 321 },
    gym: { group: 11, map: 3, a: [5, 3], b: [5, 4], leader: 265, partner: 571, names: 'Roxanne + Marc', mons: [3, 2],
      share: 910, prize: '(1500 from Roxanne + 320 from Marc) / 2 = 910' },
    // a leader with 4 or more Pokémon who battles alone with his full team (leader-alone-vs-pair): Wattson in the Mauville City gym, A in front of
    // him and B next to A; his trainer id, the prize of the original battle, the line the party is split in (BT_MULTI) and his name
    big: { group: 10, map: 0, a: [5, 3], b: [4, 3], id: 267, prize: 2400, name: 'Wattson', mons: 4 },
    // pair-battle-elite-again: the first Elite Four member, his mark (the flag his script sets) and the League's scene var (1: already walked in)
    elite: { group: 16, map: 0, a: [6, 6], b: [5, 6], id: 261, name: 'Sidney', flag: 0x4FB, state: 0x9C },
    // balance-leader-ai: the leaders who battle the pair alone with their full team (pairs.lua kind 4), read off pret's map events (each
    // leader's object, A on the tile below, B beside A): Wattson (big), Flannery (LavaridgeTown_Gym_1F 4:1, at (13,9)) and Juan
    // (SootopolisCity_Gym_1F 15:0, at (8,2)); and the game's own double battle beside them, Tate & Liza (MossdeepCity_Gym 14:0,
    // at (23,7) and (24,7)), met by A alone with two Pokémon
    aiLeaders: [
      { group: 10, map: 0, a: [5, 3], b: [4, 3], id: 267, name: 'Wattson' },
      { group: 4, map: 1, a: [13, 10], b: [12, 10], id: 268, name: 'Flannery' },
      { group: 15, map: 0, a: [8, 3], b: [7, 3], id: 272, name: 'Juan' },
    ],
    aiDouble: { group: 14, map: 0, a: [23, 8], id: 271, name: 'Tate & Liza' },
    // lone-trainer-single-portrait: lone trainers whose intro shows one portrait, read off pret's map events: a route trainer (Allen, Route 102,
    // at (19,4) facing down: A on his left, B behind A), the big leader, Steven (MeteorFalls_StevensCave 24:107, at (19,3)) and
    // the Champion (EverGrandeCity_ChampionsRoom 16:4: both arrive through warp 0 and the room's own scene starts the battle)
    lonePic: [
      { what: 'a route trainer', name: 'Allen', ids: [333], group: 0, map: 17, a: [18, 4], b: [17, 4], face: 'RIGHT' },
      { what: 'a leader', name: 'Wattson', ids: [267], group: 10, map: 0, a: [5, 3], b: [4, 3], face: 'UP' },
      { what: 'Steven', name: 'Steven', ids: [804], group: 24, map: 107, a: [19, 4], b: [18, 4], face: 'UP' },
      { what: 'the final battle', name: 'Wallace', ids: [335], group: 16, map: 4, door: 0 },
    ],
    // a level-16 evolver for wild-pair-run-and-evolve (4) (medium-slow growth, 2535 EXP at 16)
    evolve: { from: 277, to: 278, names: 'Treecko into Grovyle' },
    // B's evolver for wild-pair-run-and-evolve (3) (the one B cancels; medium-slow too)
    evolveB: { from: 283, to: 284, names: 'Mudkip into Marshtomp' },
    // shared-hm-tm-key-items's gifts: an HM from a story NPC (scene), a gym leader's TM after the battle (trainer flag set by the bench) and a key
    // item from a story NPC with a yes/no; A at `a` facing the giver (`face`), B at `b`
    gifts: [
      { what: 'HM01 from the Cutter', group: 11, map: 11, a: [7, 6], b: [3, 6], item: 339, face: 'UP', scene: true, got: 0x89 }, // he is at (7,5); got = FLAG_RECEIVED_HM_CUT
      { what: 'TM39 from Roxanne', who: 'Roxanne', group: 11, map: 3, a: [5, 3], b: [5, 4], item: 327, face: 'UP', flag: 0x500 + 265 },
      // Dewford Town; the fisherman is at (12,14) and asks yes/no (yes)
      { what: 'Old Rod (key item) from the fisherman', group: 0, map: 11, a: [12, 15], b: [14, 15], item: 262, face: 'UP', scene: true },
    ],
    // bag-full-gifts's story givers; `stays` has both players beside it and keeps the thing of a player with no room, `goes`
    // gives a thing that comes by itself, its flag with it; flag = the giver's "received" flag
    fullGifts: {
      stays: { what: 'the Cleanse Tag from Mt. Pyre\'s old lady', group: 24, map: 15, a: [21, 3], b: [20, 2], item: 190, flag: 0x11A, pocket: 'items' },
      // no `goes`: Emerald's givers of key items and HMs never ask whether there was room, they set their own flag
    },
    // ground-items-per-player's own items: a ground item's Poke Ball (object `lid` at `at`, its hide flag; A at `a` faces it with `face`, then steps
    // `aside` for B, who starts at `b`) and a hidden item found facing down from `at`. repel: walk without wild battles
    items: {
      ball: { name: 'Potion', where: 'Route 102', group: 0, map: 17, a: [10, 15], b: [8, 14], face: 'RIGHT', aside: 'LEFT', item: 13, flag: 0x3E8, lid: 6 },
      hidden: { name: 'Rare Candy', where: 'Petalburg City', group: 0, map: 0, at: [11, 28], item: 68, flag: 0x253 },
      repel: false,
    },
    // shared-gift-pokemon's gift Pokemon: a Poke Ball object (`lid`, its hide flag) that a story script gives; A at `a` faces it with `face`
    // the one-time gifts given by an NPC (late-gift-pokemon, shared-gift-pokemon, beside the giftMon Ball): npc = the object's
    // local id on that map, `a` = the tile the taker stands on facing `face`, `b` = where the other player stands meanwhile
    // (reached on foot from there once A stands at `away`), `c` = the third player's (trio-gift-drop; by default the tile right of `b`)
    onceGifts: [
      { key: 'castform', name: 'Castform', species: 385, where: 'the Weather Institute 2F', group: 32, map: 1, a: [5, 6], b: [6, 6], away: [5, 7], face: 'LEFT', done: 0x97, set: [0x37A, 0x3E0], vars: [[0xB3, 1]] },
      { key: 'egg', name: 'Lavaridge Egg', species: 360, egg: true, where: 'Lavaridge Town', group: 0, map: 12, a: [4, 8], b: [4, 9], away: [3, 8], face: 'UP', done: 0x10A },
    ],
    giftMon: { name: 'Beldum', away: [4, 2], species: 398, dex: 374, where: "Steven's house", group: 14, map: 7, a: [3, 3], b: [2, 5], face: 'RIGHT',
      flag: 0x3C8, lid: 2, done: 0x12A },
    // legendaries-rule's one-of-a-kind legendary: object `lid` at the place, the flag that closes it (beaten or caught); A at `a` faces it
    // with `aFace`, B at `b` with `bFace`
    legendary: { name: 'Regirock', where: 'the Desert Ruins', group: 24, map: 6, a: [8, 8], b: [9, 7], aFace: 'UP', bFace: 'LEFT', flag: 0x1BB, lid: 1 },
    // pair-trade to pair-trade-network-failure's trades: both side by side indoors, A on the left (it faces B with RIGHT)
    trade: { where: "the Cutter's house in Rustboro City", group: 11, map: 11, a: [4, 6], b: [5, 6] },
    // the Final Duel (final-duel-link-battle, final-duel-invitation): the species of A's strong pair, B's weak pair, A's weak single and B's strong single
    duel: { strongA: [277, 278], weakB: [283, 265], weakA: 252, strongB: 280, town: 'Littleroot Town' },
    // convenience-features and cheat-mode-effects: the wild grass next to the open map (Route 101), the repel var; free-story-mode: the first trainer the story gate holds back
    // (the same one together-rule-trainer-sight uses: PLACE.trainer) and a lead strong enough to beat him
    lead: { species: 277 },
  };
const PLACES = {
  bpee: EMERALD_PLACE, bpes: EMERALD_PLACE, bpef: EMERALD_PLACE, bped: EMERALD_PLACE, bpei: EMERALD_PLACE,
  bpre: {
    // Pallet Town (3:0) outside the player's house (door (6,7); the house is group 4); grass on Route 1 (3:19)
    home: { group: 3, map: 0 }, door: [6, 8], house: 4,
    sign: { walk: [['DOWN', 4], ['RIGHT', 3]], face: 'DOWN' }, // the town sign at (9,11), read from (9,10)
    grass: { group: 3, map: 19, x: 12, y: 8, done: null, nat: [1, 151, 0], outbreak: false, name: 'Route 1' },
    // FireRed's pockets: items 42, key items 30, Poke Balls 13, TMs 58, berries 43 (pret pokefirered include/global.h). The
    // bench's Master Ball goes in the Poke Balls pocket, the third in the battle bag's order (gBagMenuState.pocket, a u16 at +6)
    bag: { pockets: POCKETS,
      balls: 'balls', ballsUi: 2, ballsUiAt: () => A.gBagMenuState + 6, // (a FireRed name: symbols.lua, not the Emerald index)
      // the key items that open a screen of their own from the bag (ITEM_TM_CASE, ITEM_BERRY_POUCH): pair-gifts (4) and (5)
      cases: { tm: 364, berry: 365 } },
    // Youngster Ben on Route 3 (3:21) at (17,4), facing south, sight 2 (TRAINER_YOUNGSTER_BEN = 89). Approached from the west:
    // from the east the walk crosses Lass Janice's column (19,9; range 5), and the stub's warning is row/column only (coop.c)
    trainer: { group: 3, map: 21, x: 14, y: 5, flag: 0x500 + 89, name: 'Ben', prize: 176, sight: [['RIGHT', 3]], stopX: 17, arrive: [17, 5],
      // aside: how B and then C leave his row. Never DOWN: (13,6) is in front of Bug Catcher Greg, at (12,6) looking right, range 3
      talk: [['UP', 1], ['RIGHT', 2]], aside: { B: ['UP', 'LEFT'], C: ['UP'] } },
    // Oak's trigger at Pallet Town's north exit, (12,1) with VAR_MAP_SCENE_PALLET_TOWN_OAK 0 (a new game's value)
    scene: { tile: [12, 1], var: null, path: [['RIGHT', 6], ['UP', 6]], near: [['RIGHT', 6], ['UP', 3]] },
    storyFlag: 0x258, // FLAG_BEAT_RIVAL_IN_OAKS_LAB
    // NPC sync on FireRed: Viridian City (3:1) between its two walkers, the boy (lid 7, wander
    // around from (16,22)) and the youngster (lid 6, up and down from (33,26)): (24,27) keeps both inside the object view
    // (x - 9 .. x + 10, y - 7 .. y + 9, pret RemoveObjectEventIfOutsideView); its looker (lid 4) is the old man, far north
    busy: [{ name: 'viridian', group: 3, map: 1, x: 24, y: 27 }],
    // npc-sync-talk's NPC: Pewter City's lass (3:2, lid 1, look around at (6,15), a plain msgbox); (6,16) and (7,15) are free floor
    talk: { group: 3, map: 2, lid: 1, x: 6, y: 15, name: "Pewter City's lass" },
    // npc-animation-sync: Pewter City's Pokémon Center 1F (6:5): the nurse stands behind the counter at (7,2); A at (7,4) talks to her over the counter,
    // B beside A at (8,4) in her view; (8,5) below B is free floor (B's walk test)
    nurse: { group: 6, map: 5, a: [7, 4], b: [8, 4], x: 7, y: 2, name: "the Pewter Pokémon Center's nurse" },
    menuSave: 4,      // STARTMENU_SAVE (src/start_menu.c)
    // leader-alone-vs-pair: Koga (TRAINER_LEADER_KOGA 418, 4 Pokémon, prize 4300) in the Fuchsia City Gym (11:3), at (7,13) facing down; A below him
    // Swift (129, 20 PP), not Tackle: Koga stalls (Toxic, Smokescreen, Minimize, Acid Armor), so Tackle missed and was halved until Toxic
    // won the battle on some runs (LeafGreen Spanish at 80/30: lost after 1288 presses, outcome 2, the prize paid out as the loss).
    // Swift never misses, is special and hits both foes
    big: { group: 11, map: 3, a: [7, 14], b: [6, 14], id: 418, prize: 4300, name: 'Koga', mons: 4, moves: [[129, 20]] },
    // pair-battle-elite-again: as Emerald's, with FLAG_DEFEATED_LORELEI and VAR_MAP_SCENE_POKEMON_LEAGUE
    elite: { group: 1, map: 75, a: [6, 6], b: [5, 6], id: 410, name: 'Lorelei', flag: 0x4B8, state: 0x68 },
    // balance-leader-ai: Koga is FireRed's lone leader there; FireRed's own double battles are left to the notes (its doubles script is empty)
    aiLeaders: [{ group: 11, map: 3, a: [7, 14], b: [6, 14], id: 418, name: 'Koga' }],
    aiDouble: null,
    // lone-trainer-single-portrait: lone trainers at the intro: Lass Crissy (Route 4 3:22, at (75,3) facing right: A on her right, B behind A),
    // the big leader, Lorelei (PokemonLeague_LoreleisRoom 1:75, at (6,5)) and the Champion (PokemonLeague_ChampionsRoom 1:79: both
    // arrive through warp 0 and the room's own scene starts the battle; the id follows the starter)
    lonePic: [
      { what: 'a route trainer', name: 'Crissy', ids: [119], group: 3, map: 22, a: [76, 3], b: [77, 3], face: 'LEFT' },
      { what: 'a leader', name: 'Koga', ids: [418], group: 11, map: 3, a: [7, 14], b: [6, 14], face: 'UP' },
      { what: 'the Elite Four', name: 'Lorelei', ids: [410], group: 1, map: 75, a: [6, 6], b: [5, 6], face: 'UP' },
      { what: 'the final battle', name: 'the Champion', ids: [438, 439, 440], group: 1, map: 79, door: 0 },
    ],
    // Ben (2 Pokémon, 176) + Colton (3, 120), Route 3's pair (lua/data/bpre/pairs.lua [89])
    pair: { a: 89, b: 105, names: 'Ben + Colton', levels: [11, 10], party: '11,11,10,10,10', tame: 2, share: 148, prize: '(176 from Ben + 120 from Colton) / 2 = 148' },
    loose: null,
    // Pewter City Gym (6:2): Brock at (6,5) facing south, Liam at (3,8) facing east (sight: row 8); B behind A, out of his row
    gym: { group: 6, map: 2, a: [6, 6], b: [6, 7], leader: 414, partner: 142, names: 'Brock + Liam', mons: [2, 2],
      share: 810, prize: '(1400 from Brock + 220 from Liam) / 2 = 810' },
    // FireRed cancels by itself an evolution into a species above Mew while the National Pokédex is off (pret
    // evolution_scene.c): Treecko would never become Grovyle, so the evolver is Kanto's Bulbasaur
    evolve: { from: 1, to: 2, names: 'Bulbasaur into Ivysaur' },
    evolveB: { from: 7, to: 8, names: 'Squirtle into Wartortle' },
    // shared-hm-tm-key-items's gifts on FireRed (pret map.json and scripts): the SS Anne captain (1:11, at (5,4) facing up) gives HM01 Cut; Brock
    // (TRAINER_LEADER_BROCK 414) gives TM39 Rock Tomb when his flag is set and FLAG_GOT_TM39_FROM_BROCK is not; Vermilion's
    // Fishing Guru (9:0, at (4,5) facing down) gives the Old Rod after a yes. The captain and the guru are story scripts
    // (onetime.lua type 2), Brock a trainer (type 1): the same shapes as Emerald's three
    gifts: [
      { what: 'HM01 from the SS Anne captain', group: 1, map: 11, a: [5, 5], b: [3, 6], item: 339, face: 'UP', scene: true, got: 0x237 }, // got = FLAG_GOT_HM01
      { what: 'TM39 from Brock', who: 'Brock', group: 6, map: 2, a: [6, 6], b: [6, 7], item: 327, face: 'UP', flag: 0x500 + 414 },
      { what: 'Old Rod (key item) from the Fishing Guru', group: 9, map: 0, a: [4, 6], b: [5, 6], item: 262, face: 'UP', scene: true },
    ],
    fullGifts: {
      stays: { what: 'the Potion from Route 1\'s clerk', group: 3, map: 19, a: [5, 28], b: [7, 28], item: 13, flag: 0x230, pocket: 'items' },
      goes: { what: 'HM03 from the Secret House', group: 1, map: 71, a: [6, 6], b: [4, 7], item: 341, flag: 0x239, pocket: 'tms' },
    },
    // ground-items-per-player in Viridian Forest (1:0): the Potion's Poke Ball (object 8 at (21,34), FLAG_HIDE_VIRIDIAN_FOREST_POTION 0x158) and the
    // hidden Potion at (3,22) (FLAG_HIDDEN_ITEM_VIRIDIAN_FOREST_POTION, 1000 + 0). The forest is tall grass: both with Repel
    items: {
      ball: { name: 'Potion', where: 'Viridian Forest', group: 1, map: 0, a: [20, 34], b: [18, 33], face: 'RIGHT', aside: 'LEFT', item: 13, flag: 0x158, lid: 8 },
      hidden: { name: 'Potion', where: 'Viridian Forest', group: 1, map: 0, at: [3, 21], item: 13, flag: 0x3E8 },
      repel: true,
    },
    // shared-gift-pokemon: the Eevee Poke Ball on the Celadon Condominiums roof (10:11, object 2 at (7,3), FLAG_HIDE_EEVEE_BALL 0x57): a story
    // script (onetime.lua type 2) that gives it without a yes/no, then asks for the nickname
    onceGifts: [
      { key: 'lapras', name: 'Lapras', species: 131, where: 'Silph Co. 7F', group: 1, map: 53, a: [1, 7], b: [2, 8], away: [1, 8], face: 'LEFT', done: 0x246 },
      { key: 'magikarp', name: 'Magikarp (sold)', species: 129, price: 500, where: 'the Route 4 Pokemon Center', group: 16, map: 0, a: [1, 4], b: [3, 4], away: [1, 5], face: 'UP', done: 0x249 },
      { key: 'togepi', name: "Togepi Egg", species: 175, egg: true, friendship: 255, where: 'Five Island Water Labyrinth', group: 3, map: 55, a: [14, 12], b: [13, 12], c: [14, 13], away: [15, 12], face: 'UP', done: 0x2DA },
    ],
    giftMon: { name: 'Eevee', away: [5, 3], species: 133, dex: 133, where: 'the Celadon Condominiums roof', group: 10, map: 11, a: [6, 3], b: [6, 5],
      face: 'RIGHT', flag: 0x57, lid: 2, done: 0x263 },
    // legendaries-rule: Zapdos in the Power Plant (1:95, object 6 at (5,11); FLAG_FOUGHT_ZAPDOS 0x2BF, set when beaten or caught)
    legendary: { name: 'Zapdos', where: 'the Power Plant', group: 1, map: 95, a: [5, 12], b: [4, 11], aFace: 'UP', bFace: 'RIGHT', flag: 0x2BF, lid: 6 },
    // trades: Vermilion City's Fishing Guru house (9:0), on the free row above him
    // national: pair-trade-evolution's Steelix needs the National Pokédex on FireRed
    trade: { where: "the Fishing Guru's house in Vermilion City", group: 9, map: 0, a: [2, 4], b: [3, 4], national: true },
    // the Final Duel (final-duel-link-battle, final-duel-invitation): Bulbasaur and Ivysaur against Squirtle and Caterpie; the singles Charmander and Abra
    duel: { strongA: [1, 2], weakB: [7, 10], weakA: 4, strongB: 63, town: 'Pallet Town' },
    lead: { species: 1 },
    // Oak's lab (4:3), the starters as one exclusive pick in the field (npc-sync-walkers, npc-sync-talk). entry = the door's warp
    // tile; scene = VAR_MAP_SCENE_PALLET_TOWN_PROFESSOR_OAKS_LAB (index) and its values: 1 the "choose one" scene (ON_FRAME), 3 both
    // picked, 4 the rival beaten; oak = FLAG_HIDE_OAK_IN_HIS_LAB (Pallet's Oak scene clears it); balls = the tile below each ball
    // (talked to facing up), in the pick's order (Bulbasaur 0, Squirtle 1, Charmander 2) with their species; counter = the
    // rival's species for each (his type advantage); around = the free tile by the table's left end (the way behind it);
    // rival = the trigger tile of the first rival battle (var 3), beatenFlag its flag; rivalGone = FLAG_HIDE_RIVAL_IN_LAB;
    // dexFlag = FLAG_SYS_POKEDEX_GET (Oak's Pokedex scene, the parcel delivered)
    lab: { group: 4, map: 3, entry: [6, 12], scene: 0x55, picked: 3, beaten: 4, oak: 0x2B,
      balls: [[8, 5], [9, 5], [10, 5]], species: [1, 7, 4], names: ['Bulbasaur', 'Squirtle', 'Charmander'], counter: [4, 1, 7],
      around: [7, 4], starterVar: 0x31, rival: [6, 8], beatenFlag: 0x258, rivalGone: 0x2D, dexFlag: 0x829 },
    // Viridian City's Poke Mart (5:3): the parcel scene (ON_FRAME on VAR_MAP_SCENE_VIRIDIAN_CITY_MART 0, a shared story scene)
    // gives ITEM_OAKS_PARCEL and sets the lab's var to 5; entry = the door's warp tile
    parcel: { group: 5, map: 3, entry: [3, 7], var: 0x57, item: 349, labValue: 5 },
    // Two more exclusive picks in the field (frlg-dojo-pick, frlg-fossil-pick): the Fighting Dojo
    // (14:2) and Mt. Moon B2F (1:3). a / b = each player's tile and facing for each object, in the group's order (b talks to
    // both from one tile in the dojo, from the row above in the cave); scene = the map's VAR_MAP_SCENE_* (index), set to 1 so
    // the master's / Miguel's trigger stays off; done = the shared flag that closes the choice; hide = the objects' hide flags
    // (shared); own = the per-player flag each fossil sets; species / items = what each one gives; beaten = the trainer flag of
    // the one who stands by (the master turns to the balls and would see a player beside them, as before his battle)
    dojo: { group: 14, map: 2, scene: 0x81, a: [[5, 4, 'UP'], [7, 4, 'UP']], b: [[6, 3, 'LEFT'], [6, 3, 'RIGHT']],
      species: [106, 107], names: ['Hitmonlee', 'Hitmonchan'], done: 0x278, hide: [0x60, 0x61], beaten: 0x63D },
    fossils: { group: 1, map: 3, scene: 0x8B, a: [[13, 8, 'UP'], [14, 8, 'UP']], b: [[13, 6, 'DOWN'], [14, 6, 'DOWN']],
      items: [358, 357], names: ['Dome Fossil', 'Helix Fossil'], done: 0x232, own: [0x272, 0x273], hide: [0x2F, 0x30], beaten: 0x5AA },
  },
};
PLACES.bprs = PLACES.bpre;
PLACES.bprf = PLACES.bpre;
PLACES.bprd = PLACES.bpre;
PLACES.bpri = PLACES.bpre;
PLACES.bpgi = PLACES.bpre;
PLACES.bpgd = PLACES.bpre;
PLACES.bpgf = PLACES.bpre;
PLACES.bpgs = PLACES.bpre;
PLACES.bpge1 = PLACES.bpre;
PLACES.bpre1 = PLACES.bpre;
PLACES.bpge = PLACES.bpre; // LeafGreen shares FireRed's maps, ids and coordinates
// Pokémon Radical Red 4.1 (rr41, bench-only unlock): FireRed's maps (the scripted new game ends in
// the player's house 4:1, the stairs and Pallet Town are FireRed's); the rest of FireRed's places stand until a scenario shows one differs
PLACES.rr41 = { ...PLACES.bpre,
  elite: null, // its Elite Four are other trainers, never read for this
  onceGifts: undefined, // its own NPCs, not played
  // CFRU keeps flags 0x900..0x18FF in their own EWRAM array (its GetFlagPointer: byte n>>3 of the array for flag 0x900 + n), not in
  // SaveBlock1: the mode, randomizer and cheat flags live there. cheatFlags: the cheat menu's
  extFlags: 0x0203B174, extVars: 0x0203B374, cheatFlags: [0x1040, 0x109D, 0x10D5, 0x1056, 0x103F],
  // CFRU trainers do not engage a player with an empty party: together-rule-trainer-sight gives both hosts a Pokémon
  // free-story-mode: Ben alone pays Radical Red's prize, 288 (pairs.lua [89]; measured 3000 -> 3288), not FireRed's 176
  trainer: { ...PLACES.bpre.trainer, needsMon: true, prize: 288 },
  inviteScene: { group: 3, map: 1, tile: [21, 30] },
  far: [{ group: 3, map: 2, x: 6, y: 16 }, { group: 3, map: 0, x: 6, y: 8 }],
  // Route 3's pair as on FireRed, with Radical Red's own rows of gTrainers: Ben (2 Pokémon,
  // levels 11 and 12, prize 288) + Colton (3: 11, 10, 11, prize 220)
  pair: { ...PLACES.bpre.pair, rounds: 1000 /* CFRU turns take 55-69 s of game time: link-multi-battle ran out of its 700 rounds */, levels: [11, 11], party: '11,12,11,10,11', share: 254, prize: '(288 from Ben + 220 from Colton) / 2 = 254',
    // pair-battle-levelup: the replacements enter at 10-12 too, so the level-up setup lowers the whole enemy party (pair-battle-levelup.mjs)
    tameParty: true,
    // rr41-rival-ai: Radical Red's GetAIFlags gives every trainer flags 7 and its trainer ids 917-921 flags 5, whatever the
    // trainers' table says (measured); the probe shows trainer A as 917 while the battle runs
    aiProbe: { id: 917, flags: 5 },
    // link-multi-battle's press rounds until both are back: Radical Red's battle takes 24 s to the first selection and three turns of
    // 56-69 s (CFRU's longer texts), so FireRed's 700 rounds (210 s) ran out before the end; measured 17/17 with a larger bound
    rounds: 1000 },
  // Radical Red's Brock (row 414) has 4 Pokémon: the pair rule (a leader with 4 or more battles alone with their full party,
  // pairs.lua kind 4) leaves the first gym without a pair; his lone battle is leader-alone-vs-pair's (PLACE.big below)
  gym: null,
  gymWhy: "Radical Red's Brock has 4 Pokémon (gTrainers row 414), so by the pairing rule he battles alone with his full party (pairs.lua kind 4) and the first gym has no pair: leader-alone-vs-pair runs that battle",
  // the bag: CFRU's five pockets are EWRAM arrays reached through K.BAG_PTR (lib/game.mjs bagAt); the
  // battle bag keeps FireRed's pocket order (balls third) and gBagMenuState.pocket (a u16 at +6)
  // otherBall: a Ball whose id is past the first twelve (Quick Ball, read in the hack's item table)
  bag: { pockets: POCKETS, balls: 'balls', ballsUi: 2, ballsUiAt: () => A.gBagMenuState + 6, otherBall: 242 },
  // the wild pair: Route 1's grass as on FireRed, Radical Red's own species (national numbers up to its forms)
  // (every internal species below SPECIES_COUNT 1376: Route 1 also rolls Smoliv, internal 1324, national 928; wild-pair-battle (2) read it as
  // outside the range, `seen -1`)
  grass: { ...PLACES.bpre.grass, nat: [1, 1375, 0] },
  // the Pokédex flag index is the national number read from sSpeciesToNationalPokedexNum, not the internal one (wild-pair-battle's dex helper)
  natTable: true,
  blocksStay: 'measured in save-block-pointers: three wild battles in a row kept SaveBlock1 and SaveBlock2 where they were',
  // the battle's party screen is CFRU's two-column multi layout, as on other CFRU builds (own 0, 2, 3; partner 1, 4, 5): RIGHT walks every slot
  partyNext: 'RIGHT',
  uTurn: 442, // MOVE_UTURN (CFRU): a damaging move after which the user leaves
  // NPC sync: Radical Red moved Pallet Town's fat man to (19,17) (lid 2, wander 6 x 2), out of the object view at the
  // start tile (6,8), so npc-sync-walkers walks both players to (10,12), which holds him and the sign lady (lid 1, (3,10)); Viridian City's youngster
  // (lid 6) faces down here and its looker (lid 4, (21,6)) and boy (lid 7, (16,22)) are never in one view, so npc-sync-busy-maps's busy map is
  // Cerulean City (3:3), between its two walkers (lid 3 up and down from (16,21), lid 4 around (9,23))
  walkers: [['DOWN', 1], ['RIGHT', 4], ['DOWN', 3]],
  busy: [{ name: 'cerulean', group: 3, map: 3, x: 12, y: 21 }],
  // lone-trainer-single-portrait: Radical Red's Lorelei is trainer 77 (78 her second party), both in her room's rows of lua/data/rr41/pairs.lua;
  // FireRed's 410 is not used there. The other lone trainers keep FireRed's ids (Crissy 119, Koga 418, the Champion 438-440)
  lonePic: PLACES.bpre.lonePic.map((c) => (c.name === 'Lorelei' ? { ...c, ids: [77, 78] } : c)),
  // CFRU's trainer-picture draw is slow enough that the frame callback can fire inside it, after the picture is made and before
  // the hook places it (x 200 visible, then 176 or hidden in the same call): lone-trainer-single-portrait reads the sprite one frame after it appears
  picSettle: 1,
  // legendaries-rule: Zapdos is object 6 of the Power Plant as on FireRed (its script starts with lock and faceplayer, paired by its flag 0x2BF);
  // Radical Red's level cap makes a level 100 Pokemon of another trainer disobey (CFRU's obedience: its Surf never ran, PP untouched),
  // so the bench lead is level 14 with stats 999 (measured: level 10 won but the post-battle screen (a callback of the party-experience screen) never ended; level 14 passes: the cause of that stall was not isolated)
  legendary: { ...PLACES.bpre.legendary, lead: { level: 14, exp: 2744 } },
  // frlg-starters-pick to frlg-fossil-pick: Radical Red's lab balls are its own scripts (tools/games/rr41.mjs picks).
  // The boot answers the new-game questions with A, and the "other region's starters" question's default leads to Johto (the region var
  // 0x5123 = 2), so the balls give Chikorita (ball 0), Totodile (1) and Cyndaquil (2); the rival's counter species are measured (frlg-story-after-starters: ball 0 gives 4, ball 2 gives 7; ball 1 follows FireRed's pattern)
  lab: { ...PLACES.bpre.lab, species: [152, 158, 155], names: ['Chikorita', 'Totodile', 'Cyndaquil'], counter: [4, 1, 7],
    regionVar: 0x5123 }, // regionVar: the new-game question's starter region (2 = Johto: the bench boot's answer); each game sets its own
  // frlg-dojo-pick: Radical Red's dojo balls sit at FireRed's tiles but give Paldean Tauros (Aqua Breed
  // 1235 on the left, Blaze Breed 1240 on the right) and use CFRU's own flags: 0x952 closes the choice, the left ball hides on 0x953,
  // the right one on 0x952; beaten = the flag the master's own script tests first (0x950). All of them live in PLACE.extFlags
  dojo: { ...PLACES.bpre.dojo, species: [1235, 1240], names: ['Aqua Breed Tauros', 'Blaze Breed Tauros'], done: 0x952, hide: [0x953, 0x952], beaten: 0x950 },
  // pair-battle-levelup: CFRU moves gLevelUpLearnsets to its own table of 3-byte entries ({ u16 move, u8 level }, ends at level 0xFF,
  // read on the image): Radical Red's Mudkip learns Water Gun at 4 and Mud-Slap at 7 (FireRed's table, still in the image, says 6)
  learnAt: 7,
  // shared-hm-tm-key-items: Brock gives TM39 in his trainerbattle's continue script (6:2, local id 1; the bench runs it as a scene, as on
  // other rebuilt games), and the old man in the Fishing Guru's house (9:0) gives the Good Rod (item 263, FLAG_GOT_GOOD_ROD 0x244) where FireRed
  // gives the Old Rod
  gifts: PLACES.bpre.gifts.map((g, i) => i === 1 ? { ...g, defeat: 'LEADER_DEFEAT', trainer: 'LEADER_DEFEAT_TRAINER' }
    : i === 2 ? { ...g, what: 'Good Rod (key item) from the Fishing Guru\'s brother', item: 263 } : g),
  // bag-full-gifts: the key items and the HMs have a slot each here (75 and 128), so only a stack at its limit is ever refused
  fullGifts: { stays: PLACES.bpre.fullGifts.stays },
  // ground-items-per-player: the map keeps its events but not its size: the ball is object 8 (hide flag 0x158) at (50,45) with the Potion in
  // its script (setvar 0x8004 13), the hidden Potion (bg event kind 7, hidden id 0, flag 0x3E8) at (3,22) as on FireRed
  items: { ...PLACES.bpre.items, ball: { ...PLACES.bpre.items.ball, a: [49, 45], b: [47, 44] } },
  big: { group: 6, map: 2, a: [6, 6], b: [6, 7], id: 414, prize: 1920, name: 'Brock', mons: 4 },
  // Venusaur holding Venusaurite (item 0x215 here) Mega Evolves into species 869
  mega: { species: 3, item: 0x215, into: 869, names: 'Venusaur holding Venusaurite' },
  // CFRU's struct Pokemon is not encrypted: giveOwn sets the OT id without re-encrypting)
  monPlain: true,
  // CFRU splits physical and special by move (Razor Leaf is physical): wild-pair-catch-one-rule pins the wall's defense too, as on the expansion
  splitByMove: true,
  // Radical Red's wild Meowth on Route 1 knows Fake Out: its turn-1 flinch stopped A's Razor Leaf in wild-pair-catch-one-rule (3) in 3 runs of 9
  // (gLastMoves 0xFFFF, 0x00FC); wild-pair-catch-one-rule's pinTurnRolls gives the wild pair Growl only
  calmWild: true,
  // pair-battle-switches (4): the fight to the end after the Roars takes 1569 presses on CFRU (the dragged-in Pokémon and the opponents' replacements
  // cost turns; measured), over fightToEnd's 1500
  fightMax: 3000,
  // Radical Red checks obedience for the player's own Pokémon too: pair-trainer-battle-trigger (1b)'s level 50 lead with the player's OT "won't obey" with no
  // badge and the original battle is never won (measured); a lead at level 10 obeys
  obeyLevel: 10,
  // ... and the badges raise it as in FireRed (IsMonDisobedient reads FLAG_BADGE08/02/04/06: all, 30, 50, 70; read in the image):
  // the story sweep's lead takes the level of the highest badge the case's state holds. That is vanilla's reading, which
  // this hack's battles never call: obeyCap below sets the lead's level; obeyBadges still names the badges the sweep lends
  obeyBadges: [[0x827, 100], [0x825, 70], [0x823, 50], [0x821, 30]],
  // CFRU's own obedience check (read in the image: the hack's attack canceler). It has
  // no OT test and no badge-8 exemption: a player-side Pokémon whose battle level is above levels[n] disobeys every turn, where n is
  // 17 once FLAG_SYS_GAME_CLEAR is set, else how many of the 16 `flags` (the badges and eight story flags) are set. Any `off` flag
  // set skips the check, and so does a battle whose type has a skipTypes bit (link, the battle facilities, Pokédude, the hack's frontier bits: the
  // mod's pair battle is a link battle). The story sweep's lead fights at levels[n] of its own game (lib/story-case.mjs)
  obeyCap: {
    clear: 0x82C,
    skipTypes: 0x6010102,
    flags: [0x991, 0x827, 0x982, 0x981, 0x826, 0x998, 0x825, 0x824, 0x053, 0x955, 0x038, 0x823, 0x822, 0x821, 0x201, 0x820],
    levels: [16, 24, 29, 37, 45, 48, 57, 58, 60, 69, 74, 77, 80, 81, 82, 83, 86, 100],
    off: [0x104B, 0x1042, 0x1033],
  },
  // the sweep's lead fights with its stat stages at +6 and Scrappy (id 83: the hack reorders the ability names, 17-byte rows
  // read in the image; the u8 at +0x20 of the battle copy, pret's BattlePokemon.ability) so its Tackle hits
  // Ghosts (lib/story-case.mjs leadInBattle: the hack's optional bosses)
  leadBoost: { ability: [0x20, 83] },
  // the sweep's items go to the pocket of the game's own item table (struct Item: 44 bytes, pocket at +26; a TM at 438)
  itemPocket: [44, 26],
  // pair-battle-items: CFRU's X items are Gen 7+ (+2 stages), and Radical Red's trainers hit B's Mudkip after the Potion, so pair-battle-items checks B's HP
  // against the last one the game running the battle had (measured: 6 -> 8; healed to 70, back with 31)
  xStages: 2,
  hpFromA: true,
  // the wild set's parts that wait for the Pokédex tables: each scenario notes its leg and goes on
  // CFRU's getexp scales the experience by both levels as 1.9.2's does (Gen 5, +1): wild-pair-exp puts the wild pair at level 50 too
  // CFRU's packed PC layout: 25 boxes behind a pointer table of the hack's code (the one GetBoxMonDataAt's body loads), slots of 58 bytes (measured)
  pc: { table: 0x09148930, boxes: 25, slots: 30, size: 58, speciesAt: 28 },
  // Radical Red's party screen is a grid of two columns (slots 0 1 / 2 3 / 4 5): DOWN from slot 0 is slot 2 (measured:
  // pair-gifts (1) gave the Egg in slot 2 for the Zigzagoon in slot 1)
  partyKeys: [[], ['RIGHT'], ['DOWN'], ['DOWN', 'RIGHT'], ['DOWN', 'DOWN'], ['DOWN', 'DOWN', 'RIGHT']],
  scaledExp: true,
  // ... and caps the experience of a Pokémon at its level cap (the badges': 1 EXP at or above it, getexp's check): wild-pair-exp's three are level 10 (560 EXP, medium slow)
  expMons: { level: 10, exp: 560 },
};
export const PLACE = PLACES[REC.id];
// the home town and the house behind PLACE.door: house is a map group (the vanilla games: the houses have a group of their own) or
// { group, map } (a rebuilt game: the town and its houses share group 0)
export const inHouse = (p) => !!p && (typeof PLACE.house === 'object' ? p.group === PLACE.house.group && p.map === PLACE.house.map : p.group === PLACE.house);
export const inHome = (p) => !!p && p.group === PLACE.home.group && p.map === PLACE.home.map;

// The species ids the scenarios give or expect, by national number: pret's internal ids put the Hoenn species 25 above it (the
// vanilla games), 1.9.2's are the national numbers (an "expansion" record of lua/data/roms.lua)
const NATIONAL = { TREECKO: 252, GROVYLE: 253, SCEPTILE: 254, TORCHIC: 255, COMBUSKEN: 256, MUDKIP: 258, MARSHTOMP: 259, SWAMPERT: 260,
  POOCHYENA: 261, ZIGZAGOON: 263, WURMPLE: 265, SEEDOT: 273 };
export const SPECIES = Object.fromEntries(Object.entries(NATIONAL).map(([k, n]) => [k, REC.engine === 'expansion' ? n : n + 25]));
