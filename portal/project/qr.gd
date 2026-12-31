# SPDX-License-Identifier: GPL-3.0-or-later

## QR codes (ISO/IEC 18004) for the Local game screen, generated here, with no network service: byte mode, error
## correction level M, versions 1-10 (up to 213 bytes, plenty for a Wi-Fi QR). Follows Project Nayuki's reference
## encoder; the mask is chosen by the standard's penalty rules 1, 2 and 4 (rule 3, finder-like runs, is left out: any
## mask is valid, the penalty only picks the easiest to read).
extends RefCounted

const Lang := preload("res://lang.gd")

# version -> [EC codewords per block, blocks in group 1, data codewords per group-1 block, blocks in group 2 (one more each)]
const BLOCKS := [[], [10, 1, 16, 0], [16, 1, 28, 0], [26, 1, 44, 0], [18, 2, 32, 0], [24, 2, 43, 0], [16, 4, 27, 0],
	[18, 4, 31, 0], [22, 2, 38, 2], [22, 3, 36, 2], [26, 4, 43, 1]]
const ALIGN := [[], [], [6, 18], [6, 22], [6, 26], [6, 30], [6, 34], [6, 22, 38], [6, 24, 42], [6, 26, 46], [6, 28, 50]]


## The standard Wi-Fi QR (what Android and iPhone cameras offer to join): WIFI:T:WPA;S:<ssid>;P:<password>;;
static func wifi_text(ssid: String, password: String) -> String:
	if password == "":
		return "WIFI:T:nopass;S:%s;;" % _esc(ssid)
	return "WIFI:T:WPA;S:%s;P:%s;;" % [_esc(ssid), _esc(password)]


# A QR field value: \ ; , : " get a backslash (the Wi-Fi QR's own escaping)
static func _esc(s: String) -> String:
	for c in ["\\", ";", ",", ":", "\""]:
		s = s.replace(c, "\\" + c)
	return s


# The one QR a host shows (docs/protocol.md, "The join QR"). A Wi-Fi QR with extra fields, so a phone's own camera still offers the
# Wi-Fi and an older portal still reads the Wi-Fi part: WIFI:T:WPA;S:<ssid>;P:<password>;V:1;A:<host:port>;R:<code>;K:<join secret>;I:<pair>;F:<find word>;G:<game>;N:<name>;;
# With no Wi-Fi to join (a PC on its own network) the same fields follow COOP: instead of the Wi-Fi ones.
# info: {ssid, password (the hotspot, "" ssid = none), server ("host:port"), room (the code), key (the room's join secret), game (the ROM's sha1, or the hack's id), name (the host)}.
# `L` is the host's name for the game (gname). Over the version-10 limit it goes first, then the host's name, then the game.
const JOIN_VERSION := 1
const MAX_BYTES := 213 # version 10, level M


# `O:` (own) is the last field added and the first to go: it is said only when it fits once the others are settled, so it never costs a
# name. A reader without it takes the host's switch for off.
static func join_text(info: Dictionary) -> String:
	var own: bool = info.get("own", false) == true
	info = info.duplicate()
	info["own"] = false
	var text := _join_text(info)
	for drop in ["gname", "name", "game"]:
		if text.to_utf8_buffer().size() <= MAX_BYTES:
			break
		info[drop] = ""
		text = _join_text(info)
	if own:
		info["own"] = true
		var said := _join_text(info)
		if said.to_utf8_buffer().size() <= MAX_BYTES:
			return said
	return text


static func _join_text(info: Dictionary) -> String:
	var ssid := str(info.get("ssid", ""))
	var out := wifi_text(ssid, str(info.get("password", ""))).left(-1) if ssid != "" else "COOP:" # the Wi-Fi record minus the ";" that closes it
	out += "V:%d;" % JOIN_VERSION
	if info.get("own", false) == true: # Each player in their own language; an older app leaves the letter unread
		out += "O:1;"
	for f in [["A", "server"], ["R", "room"], ["K", "key"], ["I", "pair"], ["F", "find"], ["G", "game"], ["N", "name"], ["L", "gname"]]:
		var v := str(info.get(f[1], ""))
		if v != "":
			out += "%s:%s;" % [f[0], _esc(v)]
	return out + ";"


## The reverse, for what a scanner returns: {version, ssid, password, security, server, room, game, name} (the fields that are not there are
## ""; version 0 = a plain Wi-Fi QR, which is still read), or {error} (a sentence for the player).
static func join_parse(text: String) -> Dictionary:
	text = text.strip_edges()
	var upper := text.to_upper()
	var fields := _fields(text)
	var out := {"version": 0, "ssid": "", "password": "", "security": "", "server": "", "room": "", "key": "", "pair": "", "find": "", "game": "", "name": "", "gname": ""}
	if upper.begins_with("WIFI:"):
		var w := wifi_parse(text)
		if w.has("error"):
			return w
		out.ssid = w.ssid
		out.password = w.password
		out.security = w.security
	elif not upper.begins_with("COOP:"):
		return {"error": Lang.t("That QR code is not a game code. Scan the one on the other phone's screen.")}
	out.version = int(str(fields.get("V", "0")))
	if out.version > 0 or upper.begins_with("COOP:"):
		out.server = str(fields.get("A", ""))
		var code := ""
		for c in str(fields.get("R", "")).to_upper():
			if (c >= "A" and c <= "Z") or (c >= "0" and c <= "9"):
				code += c
		out.room = code
		var secret := ""
		for c in str(fields.get("K", "")).to_upper(): # the join secret: letters and digits, as the relay makes it
			if (c >= "A" and c <= "Z") or (c >= "0" and c <= "9"):
				secret += c
		out.key = secret
		out.pair = str(fields.get("I", "")).strip_edges().to_lower() if str(fields.get("I", "")).strip_edges().length() == 8 and str(fields.get("I", "")).strip_edges().is_valid_hex_number() else "" # the game pair id (8 hex)
		var word := str(fields.get("F", "")).strip_edges().to_lower()
		out.find = word if word.length() == 8 and word.is_valid_hex_number() else "" # the host's find word, only when it has one (8 hex)
		out.game = str(fields.get("G", ""))
		out.name = str(fields.get("N", ""))
		out.gname = str(fields.get("L", ""))
		if str(fields.get("O", "")) == "1":
			out["own"] = true
	if upper.begins_with("COOP:") and out.server == "" and out.room == "":
		return {"error": Lang.t("That QR code is not a game code. Scan the one on the other phone's screen.")}
	return out


# The "K:value;" records after the five-letter prefix, keys upper-cased; \ escapes the next character
static func _fields(text: String) -> Dictionary:
	var fields := {}
	var key := ""
	var val := ""
	var in_val := false
	var i := 5
	while i < text.length():
		var c := text[i]
		if c == "\\" and i + 1 < text.length(): # \; \: \, \" \\ stand for themselves
			i += 1
			if in_val:
				val += text[i]
			else:
				key += text[i]
		elif c == ";":
			if key != "":
				fields[key.to_upper()] = val
			key = ""
			val = ""
			in_val = false
		elif c == ":" and not in_val:
			in_val = true
		elif in_val:
			val += c
		else:
			key += c
		i += 1
	if key != "":
		fields[key.to_upper()] = val
	return fields


## The reverse of wifi_text, for the text a scanner returns: {ssid, password, security: "open" | "wpa2" | "wpa3"}, or
## {error} (a sentence for the player). Fields it does not know (H, I, E, V, A, R, ...) are ignored, as phones' cameras do.
static func wifi_parse(text: String) -> Dictionary:
	text = text.strip_edges()
	if not text.to_upper().begins_with("WIFI:"):
		return {"error": Lang.t("That QR code is not a Wi-Fi code. Scan the one on the other phone's screen.")}
	var fields := _fields(text)
	var ssid: String = fields.get("S", "")
	var password: String = fields.get("P", "")
	var type: String = fields.get("T", "").to_upper()
	if ssid == "":
		return {"error": Lang.t("That Wi-Fi code has no network name.")}
	if type in ["", "NOPASS"] and password == "":
		return {"ssid": ssid, "password": "", "security": "open"}
	if type in ["", "WPA", "WPA2"] and password != "":
		return {"ssid": ssid, "password": password, "security": "wpa2"}
	if type in ["SAE", "WPA3"] and password != "":
		return {"ssid": ssid, "password": password, "security": "wpa3"}
	return {"error": Lang.t("That Wi-Fi network (%s) is not one this app can join.") % type if type != "" else Lang.t("That Wi-Fi code has no password.")}


## The QR of text as an image: dark modules black, scale pixels each, with the standard 4-module quiet zone. null if too long.
static func image(text: String, scale := 8) -> Image:
	var m := encode(text)
	if m.is_empty():
		return null
	var n := m.size()
	var img := Image.create_empty((n + 8) * scale, (n + 8) * scale, false, Image.FORMAT_L8)
	img.fill(Color.WHITE)
	for y in n:
		for x in n:
			if m[y][x]:
				img.fill_rect(Rect2i((x + 4) * scale, (y + 4) * scale, scale, scale), Color.BLACK)
	return img


## The QR of text as a texture for a TextureRect (the phone pairing screen), nearest-neighbour sharp; null if too long.
static func texture(text: String, scale := 6) -> ImageTexture:
	var img := image(text, scale)
	return null if img == null else ImageTexture.create_from_image(img)


## The module matrix (rows of bools, true = dark), or [] when text does not fit in version 10.
static func encode(text: String) -> Array:
	var data := text.to_utf8_buffer()
	var ver := 0
	for v in range(1, 11):
		var b: Array = BLOCKS[v]
		var capacity: int = (b[1] * b[2] + b[3] * (b[2] + 1)) * 8
		if 4 + (8 if v < 10 else 16) + data.size() * 8 <= capacity:
			ver = v
			break
	if ver == 0:
		return []
	var codewords := _codewords(data, ver)
	var n := ver * 4 + 17
	var q := {"n": n, "dark": [], "fixed": []}
	for y in n:
		q.dark.append([])
		q.fixed.append([])
		for x in n:
			q.dark[y].append(false)
			q.fixed[y].append(false)
	_function_patterns(q, ver)
	_place(q, codewords)
	var best := -1
	var best_score := 0
	for mask in 8:
		_apply_mask(q, mask)
		_format_bits(q, mask)
		var score := _penalty(q.dark)
		if best < 0 or score < best_score:
			best = mask
			best_score = score
		_apply_mask(q, mask) # XOR again: undo
	_apply_mask(q, best)
	_format_bits(q, best)
	return q.dark


static func _codewords(data: PackedByteArray, ver: int) -> PackedByteArray:
	var b: Array = BLOCKS[ver]
	var total_data: int = b[1] * b[2] + b[3] * (b[2] + 1)
	var bits: Array[int] = []
	var put := func(value: int, count: int) -> void:
		for i in range(count - 1, -1, -1):
			bits.append((value >> i) & 1)
	put.call(4, 4) # byte mode
	put.call(data.size(), 8 if ver < 10 else 16)
	for byte in data:
		put.call(byte, 8)
	put.call(0, mini(4, total_data * 8 - bits.size()))
	put.call(0, (8 - bits.size() % 8) % 8)
	var bytes := PackedByteArray()
	for i in range(0, bits.size(), 8):
		var v := 0
		for j in 8:
			v = (v << 1) | bits[i + j]
		bytes.append(v)
	var pad := 0xEC
	while bytes.size() < total_data:
		bytes.append(pad)
		pad ^= 0xEC ^ 0x11
	# split into blocks, add each block's Reed-Solomon codewords, interleave
	var divisor := _rs_divisor(b[0])
	var blocks: Array[PackedByteArray] = []
	var ecs: Array[PackedByteArray] = []
	var k := 0
	for i in b[1] + b[3]:
		var size: int = b[2] + (1 if i >= b[1] else 0)
		var block := bytes.slice(k, k + size)
		k += size
		blocks.append(block)
		ecs.append(_rs_remainder(block, divisor))
	var out := PackedByteArray()
	for i in b[2] + 1:
		for block in blocks:
			if i < block.size():
				out.append(block[i])
	for i in b[0]:
		for ec in ecs:
			out.append(ec[i])
	return out


static func _gf_mul(x: int, y: int) -> int: # GF(2^8) with the polynomial 0x11D
	var z := 0
	for i in range(7, -1, -1):
		z = (z << 1) ^ ((z >> 7) * 0x11D)
		z ^= ((y >> i) & 1) * x
	return z


static func _rs_divisor(degree: int) -> PackedByteArray:
	var r := PackedByteArray()
	r.resize(degree)
	r[degree - 1] = 1
	var root := 1
	for i in degree:
		for j in degree:
			r[j] = _gf_mul(r[j], root)
			if j + 1 < degree:
				r[j] ^= r[j + 1]
		root = _gf_mul(root, 2)
	return r


static func _rs_remainder(data: PackedByteArray, divisor: PackedByteArray) -> PackedByteArray:
	var r := PackedByteArray()
	r.resize(divisor.size())
	for byte in data:
		var factor := byte ^ r[0]
		r.remove_at(0)
		r.append(0)
		for i in divisor.size():
			r[i] ^= _gf_mul(divisor[i], factor)
	return r


static func _put(q: Dictionary, x: int, y: int, dark: bool) -> void:
	q.dark[y][x] = dark
	q.fixed[y][x] = true


static func _function_patterns(q: Dictionary, ver: int) -> void:
	var n: int = q.n
	for i in n: # timing
		_put(q, 6, i, i % 2 == 0)
		_put(q, i, 6, i % 2 == 0)
	for c in [[3, 3], [n - 4, 3], [3, n - 4]]: # finders with their separators
		for dy in range(-4, 5):
			for dx in range(-4, 5):
				var x: int = c[0] + dx
				var y: int = c[1] + dy
				if x >= 0 and x < n and y >= 0 and y < n:
					var d := maxi(absi(dx), absi(dy))
					_put(q, x, y, d != 2 and d != 4)
	var a: Array = ALIGN[ver]
	for i in a.size():
		for j in a.size():
			if (i == 0 and j == 0) or (i == 0 and j == a.size() - 1) or (i == a.size() - 1 and j == 0):
				continue
			for dy in range(-2, 3):
				for dx in range(-2, 3):
					_put(q, a[i] + dx, a[j] + dy, maxi(absi(dx), absi(dy)) != 1)
	_format_bits(q, 0) # reserves the format areas (and draws the dark module)
	if ver >= 7:
		var rem := ver
		for i in 12:
			rem = (rem << 1) ^ ((rem >> 11) * 0x1F25)
		var bits := ver << 12 | rem
		for i in 18:
			var bit := (bits >> i) & 1 == 1
			_put(q, n - 11 + i % 3, i / 3, bit)
			_put(q, i / 3, n - 11 + i % 3, bit)


static func _format_bits(q: Dictionary, mask: int) -> void:
	var n: int = q.n
	var data := 0 << 3 | mask # level M = 0b00
	var rem := data
	for i in 10:
		rem = (rem << 1) ^ ((rem >> 9) * 0x537)
	var bits := (data << 10 | rem) ^ 0x5412
	var bit := func(i: int) -> bool: return (bits >> i) & 1 == 1
	for i in 6:
		_put(q, 8, i, bit.call(i))
	_put(q, 8, 7, bit.call(6))
	_put(q, 8, 8, bit.call(7))
	_put(q, 7, 8, bit.call(8))
	for i in range(9, 15):
		_put(q, 14 - i, 8, bit.call(i))
	for i in 8:
		_put(q, n - 1 - i, 8, bit.call(i))
	for i in range(8, 15):
		_put(q, 8, n - 15 + i, bit.call(i))
	_put(q, 8, n - 8, true)


static func _place(q: Dictionary, codewords: PackedByteArray) -> void:
	var n: int = q.n
	var i := 0
	var right := n - 1
	while right >= 1:
		if right == 6:
			right = 5
		for vert in n:
			for j in 2:
				var x := right - j
				var y := n - 1 - vert if ((right + 1) & 2) == 0 else vert
				if not q.fixed[y][x] and i < codewords.size() * 8:
					q.dark[y][x] = (codewords[i >> 3] >> (7 - (i & 7))) & 1 == 1
					i += 1
		right -= 2


static func _apply_mask(q: Dictionary, mask: int) -> void:
	var n: int = q.n
	for y in n:
		for x in n:
			if q.fixed[y][x]:
				continue
			var flip: bool
			match mask:
				0: flip = (x + y) % 2 == 0
				1: flip = y % 2 == 0
				2: flip = x % 3 == 0
				3: flip = (x + y) % 3 == 0
				4: flip = (x / 3 + y / 2) % 2 == 0
				5: flip = x * y % 2 + x * y % 3 == 0
				6: flip = (x * y % 2 + x * y % 3) % 2 == 0
				_: flip = ((x + y) % 2 + x * y % 3) % 2 == 0
			if flip:
				q.dark[y][x] = not q.dark[y][x]


# Penalty rules 1 (runs of 5+ same-colour modules in a row or column), 2 (2x2 blocks) and 4 (dark/light balance).
static func _penalty(m: Array) -> int:
	var n := m.size()
	var score := 0
	var dark := 0
	for a in n:
		var run_row := 1
		var run_col := 1
		for b in n:
			if m[a][b]:
				dark += 1
			if b > 0:
				run_row = run_row + 1 if m[a][b] == m[a][b - 1] else 1
				run_col = run_col + 1 if m[b][a] == m[b - 1][a] else 1
				score += (3 if run_row == 5 else 1 if run_row > 5 else 0) + (3 if run_col == 5 else 1 if run_col > 5 else 0)
			if a > 0 and b > 0 and m[a][b] == m[a - 1][b] and m[a][b] == m[a][b - 1] and m[a][b] == m[a - 1][b - 1]:
				score += 3
	score += absi(dark * 20 - n * n * 10) / (n * n) * 10
	return score
