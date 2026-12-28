# SPDX-License-Identifier: GPL-3.0-or-later

## What a Gen 3 battery save says about its game, read without starting it: play time, badges, the party and the caught Pokédex bits. The flash image holds two
## rotating copies of 14 sectors of 4 KiB; each sector's footer carries its section id, a checksum, the signature and the copy's counter.
## Section 0 is SaveBlock2; sections 1 to 4 hold SaveBlock1 in pieces of 0xF80 bytes, 0xFF0 in a CFRU hack (the party is in the
## first; the badge flags in the second, or at the end of a CFRU hack's first). Anything odd reads as unknown: no error, no line.
extends RefCounted

const Lang := preload("res://lang.gd")
const RomLibrary := preload("res://rom_library.gd")

const SECTOR := 0x1000
const COPY_SECTORS := 14
const FILE_BYTES := 2 * COPY_SECTORS * SECTOR
const DATA := 0xF80
# The bytes section 0's checksum covers: Ruby/Sapphire, FireRed/LeafGreen, Emerald, and the whole data area (a hack may use more). The
# games zero the rest of the sector, a CFRU hack keeps extra data there: so each size is tried.
const SUM_SIZES := [0xF2C, 0xF24, 0x890, DATA]
# Any sector of a copy: the game clears its buffer before filling it, so a sum over the whole data is the sum over what it wrote; a CFRU
# hack sums up to the footer, and its last pieces of SaveBlock1 and of the boxes over their own sizes, with bytes of its own after them
const WHOLE_SIZES := [DATA, 0xFF0, 0xF2C, 0xF24, 0x890, 0xD98, 0x450]

# Where SaveBlock1 keeps what is shown, per layout. `flags` and `badge1` are SB1_FLAGS and BADGE1_FLAG of lua/data/<id>/symbols.lua
# (save-peek.test.mjs compares every game with them); the party count and party offsets are the two layouts' own.
# `dex` and `dex_bytes` are the Pokédex's caught bits (SB2_DEX_OWNED): in SaveBlock2 (section 0), or with `dex_in_sb1` in SaveBlock1.
# `piece` is how much of SaveBlock1 one sector holds: a CFRU hack fills (and sums) the sector up to its footer.
const EMERALD := {"party_count": 0x234, "party": 0x238, "flags": 4720, "badge1": 2151, "piece": DATA, "dex": 0x28, "dex_bytes": 52, "dex_in_sb1": false}
const FRLG := {"party_count": 0x34, "party": 0x38, "flags": 3808, "badge1": 2080, "piece": DATA, "dex": 0x28, "dex_bytes": 52, "dex_in_sb1": false}
const CFRU := {"party_count": 0x34, "party": 0x38, "flags": 3808, "badge1": 2080, "piece": 0xFF0, "dex": 0x3B4, "dex_bytes": 164, "dex_in_sb1": true}
const GAMES := {
	"bpee": EMERALD, "bpes": EMERALD, "bpef": EMERALD, "bped": EMERALD, "bpei": EMERALD,
	"bpre": FRLG, "bpre1": FRLG, "bprs": FRLG, "bprf": FRLG, "bprd": FRLG, "bpri": FRLG,
	"bpge": FRLG, "bpge1": FRLG, "bpgs": FRLG, "bpgf": FRLG, "bpgd": FRLG, "bpgi": FRLG,
	"rr41": CFRU,
}

const PARTY_MAX := 6
const MON_BYTES := 100
const NICK_AT := 0x08
const NICK_BYTES := 10
const LANGUAGE_AT := 0x12
const FLAGS_AT := 0x13 # bit 0 bad egg, bit 1 has a species, bit 2 egg
const LEVEL_AT := 0x54
const WESTERN := [2, 3, 4, 5, 7] # English, French, Italian, German, Spanish: the other languages use other characters
const NAME_END := 0xFF

# The Western charset's bytes besides the digits (0xA1 on) and the letters (0xBB "A" on, 0xD5 "a" on)
const PUNCTUATION := {0x00: " ", 0xAB: "!", 0xAC: "?", 0xAD: ".", 0xAE: "-", 0xB0: "…", 0xB1: "“", 0xB2: "”", 0xB3: "‘", 0xB4: "'", 0xB5: "♂",
	0xB6: "♀", 0xB8: ",", 0xBA: "/", 0xF0: ":"}
# The accented characters, as lua/data/charset.lua lists them (the same test compares every entry)
const ACCENTS := {0x01: "À", 0x02: "Á", 0x05: "È", 0x06: "É", 0x0E: "Ó", 0x12: "Ú", 0x14: "Ñ", 0x15: "ß", 0x16: "à", 0x17: "á", 0x19: "ç", 0x1A: "è",
	0x1B: "é", 0x1C: "ê", 0x1E: "ì", 0x20: "î", 0x21: "ï", 0x22: "ò", 0x23: "ó", 0x24: "ô", 0x25: "œ", 0x26: "ù", 0x27: "ú", 0x28: "û",
	0x29: "ñ", 0x51: "¿", 0x52: "¡", 0x5A: "Í", 0x68: "â", 0x6F: "í", 0xF1: "Ä", 0xF2: "Ö", 0xF3: "Ü", 0xF4: "ä", 0xF5: "ö", 0xF6: "ü"}


## The key of GAMES for a game of the portal: the hack's record id when it has one, else the supported dump with this hash. "" = unknown.
static func game_of(sha1: String, hack_id: String) -> String:
	if hack_id != "":
		return hack_id if GAMES.has(hack_id) else ""
	for r: Dictionary in RomLibrary.SUPPORTED:
		if r.sha1 == sha1:
			return str(r.code).to_lower() + ("" if int(r.revision) == 0 else str(r.revision))
	return ""


## {minutes: -1 when unknown, badges: 0..8, party: [{name, level, egg}]} of the save file, from one read of it
static func of_file(path: String, game: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	return peek(PackedByteArray() if f == null else f.get_buffer(FILE_BYTES), game)


static func peek(data: PackedByteArray, game: String) -> Dictionary:
	var out := {"minutes": minutes(data), "badges": 0, "party": []}
	if not GAMES.has(game):
		return out
	var at: Dictionary = GAMES[game]
	var sb1 := _sb1(data, at.piece)
	if sb1.is_empty():
		return out
	var count := sb1.decode_u8(at.party_count)
	if count > PARTY_MAX:
		return out
	for i in 8:
		var flag: int = at.badge1 + i
		out.badges += (sb1.decode_u8(at.flags + (flag >> 3)) >> (flag & 7)) & 1
	for i in count:
		var mon := _mon(sb1, at.party + i * MON_BYTES)
		if not mon.is_empty():
			out.party.append(mon)
	return out


## Which games a save says it is from: "frlg", "rs", "emerald", or "" (no sound section 0, so it cannot be said). The word at 0xAC of
## SaveBlock2 is 1 in FireRed and LeafGreen; Ruby and Sapphire have nothing at all where Emerald's longer block goes on. A 0 at 0xAC says
## nothing by itself: Emerald's key is still 0 in a game saved right after it begins.
static func family(data: PackedByteArray) -> String:
	var head := _head(data)
	if head < 0:
		return ""
	if data.decode_u32(head + 0xAC) == 1:
		return "frlg"
	return "rs" if data.slice(head + 0x890, head + 0xF2C).count(0) == 0xF2C - 0x890 else "emerald"


## The same for a game of GAMES; "" for a CFRU hack and a game not in it, whose saves are never questioned
static func family_of(game: String) -> String:
	var at: Dictionary = GAMES.get(game, {})
	return "emerald" if at == EMERALD else "frlg" if at == FRLG else ""


## Minutes played, -1 when the save does not say (no file, no readable copy, a value no game writes). The newer good copy wins.
static func minutes(data: PackedByteArray) -> int:
	var best := _head(data)
	if best < 0:
		return -1
	var hours := data.decode_u16(best + 0x0E)
	var mins := data.decode_u8(best + 0x10)
	return hours * 60 + mins if hours <= 999 and mins <= 59 else -1


## Whose game the save is: its trainer's id, which a new game draws at random. "" when the save does not say.
static func trainer(data: PackedByteArray) -> String:
	var head := _head(data)
	return "" if head < 0 else "%08x" % data.decode_u32(head + 0x0A)


## Whether the save's badges and party can be read at all (false: peek's zero badges and empty party say nothing)
static func readable(data: PackedByteArray, game: String) -> bool:
	if not GAMES.has(game):
		return false
	var sb1 := _sb1(data, GAMES[game].piece)
	return not sb1.is_empty() and sb1.decode_u8(GAMES[game].party_count) <= PARTY_MAX


## The Pokédex's caught bits, one per national number; empty when the save does not say
static func caught(data: PackedByteArray, game: String) -> PackedByteArray:
	if not GAMES.has(game):
		return PackedByteArray()
	var at: Dictionary = GAMES[game]
	if at.dex_in_sb1:
		var sb1 := _sb1(data, at.piece)
		return PackedByteArray() if sb1.is_empty() else sb1.slice(at.dex, at.dex + at.dex_bytes)
	var head := _head(data)
	return PackedByteArray() if head < 0 else data.slice(head + at.dex, head + at.dex + at.dex_bytes)


## The second line of a save's card: "3 badges · TREECKO Lv. 14, RALTS Lv. 9". "" without badges or a party to show.
static func text(info: Dictionary) -> String:
	var party: Array = info.get("party", [])
	var team := PackedStringArray()
	for mon: Dictionary in party:
		team.append(Lang.t("Egg") if mon.egg else Lang.t("%s Lv. %d") % [mon.name, mon.level])
	var line := ", ".join(team)
	var badges := int(info.get("badges", 0))
	if badges > 0:
		line = (Lang.t("1 badge") if badges == 1 else Lang.t("%d badges") % badges) + ("" if line == "" else " · " + line)
	return line


# Where the newest sound SaveBlock2 starts, -1 when no copy has one
static func _head(data: PackedByteArray) -> int:
	var best := -1
	var best_counter := 0
	for copy in 2:
		var at := _section(data, copy, 0, SUM_SIZES)
		if at >= 0 and (best < 0 or _newer(data.decode_u32(at + 0xFFC), best_counter)):
			best = at
			best_counter = data.decode_u32(at + 0xFFC)
	return best


## Whether one of the two copies is complete: its 14 sectors, each signed, numbered with that copy's counter and with a sum that matches
## (a sector cut while it was written keeps neither). Needs no game, so a version this file does not know is judged the same way; false
## says "not proved good", never "damaged".
static func whole(data: PackedByteArray) -> bool:
	for copy in 2:
		var head := _section(data, copy, 0, SUM_SIZES)
		if head < 0:
			continue
		var seen := {}
		for i in COPY_SECTORS:
			var at: int = (copy * COPY_SECTORS + i) * SECTOR
			if data.size() >= at + SECTOR and data.decode_u32(at + 0xFFC) == data.decode_u32(head + 0xFFC) \
					and data.decode_u16(at + 0xFF4) < COPY_SECTORS and _sound(data, at, WHOLE_SIZES):
				seen[data.decode_u16(at + 0xFF4)] = true
		if seen.size() == COPY_SECTORS:
			return true
	return false


# The first two pieces of SaveBlock1, from the newest copy whose SaveBlock2 and both pieces are sound and of one save; empty when none is
static func _sb1(data: PackedByteArray, piece: int) -> PackedByteArray:
	var best := PackedByteArray()
	var best_counter := 0
	for copy in 2:
		var head := _section(data, copy, 0, SUM_SIZES)
		var first := _section(data, copy, 1, [piece])
		var second := _section(data, copy, 2, [piece])
		if head < 0 or first < 0 or second < 0:
			continue
		var counter := data.decode_u32(head + 0xFFC)
		if data.decode_u32(first + 0xFFC) != counter or data.decode_u32(second + 0xFFC) != counter:
			continue
		if best.is_empty() or _newer(counter, best_counter):
			best = data.slice(first, first + piece)
			best.append_array(data.slice(second, second + piece))
			best_counter = counter
	return best


# Where section `id` of a copy starts, -1 when the copy has no sound one
static func _section(data: PackedByteArray, copy: int, id: int, sizes: Array) -> int:
	for i in COPY_SECTORS:
		var at: int = (copy * COPY_SECTORS + i) * SECTOR
		if data.size() >= at + SECTOR and data.decode_u16(at + 0xFF4) == id and _sound(data, at, sizes):
			return at
	return -1


# One party member, {} when it is not one to show: a bad egg, no species, a level no game gives, a name this charset cannot read
static func _mon(sb1: PackedByteArray, at: int) -> Dictionary:
	var flags := sb1.decode_u8(at + FLAGS_AT)
	if flags & 1 != 0 or flags & 2 == 0:
		return {}
	if flags & 4 != 0: # an egg's own name and language are not the player's
		return {"name": "", "level": 0, "egg": true}
	var level := sb1.decode_u8(at + LEVEL_AT)
	if level < 1 or level > 100 or not WESTERN.has(sb1.decode_u8(at + LANGUAGE_AT)):
		return {}
	var name := _name(sb1.slice(at + NICK_AT, at + NICK_AT + NICK_BYTES))
	return {} if name == "" else {"name": name, "level": level, "egg": false}


static func _name(bytes: PackedByteArray) -> String:
	var out := ""
	for b in bytes:
		if b == NAME_END:
			break
		if b >= 0xA1 and b <= 0xAA:
			out += String.chr(48 + b - 0xA1)
		elif b >= 0xBB and b <= 0xD4:
			out += String.chr(65 + b - 0xBB)
		elif b >= 0xD5 and b <= 0xEE:
			out += String.chr(97 + b - 0xD5)
		elif PUNCTUATION.has(b):
			out += str(PUNCTUATION[b])
		elif ACCENTS.has(b):
			out += str(ACCENTS[b])
		else:
			return ""
	return out.strip_edges()


# The counter wraps: 0 comes after 0xFFFFFFFF
static func _newer(a: int, b: int) -> bool:
	if a == 0 and b == 0xFFFFFFFF:
		return true
	if a == 0xFFFFFFFF and b == 0:
		return false
	return a > b


static func _sound(data: PackedByteArray, at: int, sizes: Array) -> bool:
	if not RomLibrary.SAVE_SIGNATURES.has(data.decode_u32(at + 0xFF8)):
		return false
	var want := data.decode_u16(at + 0xFF6)
	for size: int in sizes:
		var sum := 0
		for o in range(0, size, 4):
			sum = (sum + data.decode_u32(at + o)) & 0xFFFFFFFF
		if ((sum >> 16) + sum) & 0xFFFF == want:
			return true
	return false
