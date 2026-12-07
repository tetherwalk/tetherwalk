# SPDX-License-Identifier: GPL-3.0-or-later

## The data of the portal's pixel-art background (backdrop.gd draws it): five themes, one per game, as plain data:
## engine. A theme is data only: a palette, a motif
## tile (a small pixel pattern that repeats and scrolls), particle emitters and a motion vector. Nothing here is a game's art: every
## pixel comes from a rule below (gem, ember, leaf and speed are generic nouns; no creature, ball, logo or box-art layout).
## 
## Which game wears which look: a ROM hack takes its base game's look, Radical Red is the one exception, and every
## language and revision of a game shares its look. No game chosen (or a ROM the portal does not know) shows `brand`.
extends RefCounted

const IDS: Array[String] = ["brand", "emerald", "firered", "leafgreen", "radicalred"]
const DEFAULT := "brand"

# Particle shapes: rows of cells, "#" a lit art pixel, "+" a brighter core (drawn white), "." empty.
const SHAPES := {
	"dot": ["#"],
	"big": ["##", "##"],
	"plus": [".#.", "#+#", ".#."],
	"glint": ["..#..", "..#..", "##+##", "..#..", "..#.."],
	"leaf1": [".##", "##."],
	"leaf2": ["#.", "##", ".#"],
	"dash3": ["###"],
	"dash6": ["#####+"],
	"tall": ["#", "#"],
}

# palette: deep/mid = the ground ramp; motif = the line colour (mixed into the ground, never full strength); node/node2 = the lit
# dots of the tile. glow: where the mid tone sits (0 top .. 1 bottom). line: how much motif reaches the faint and the plain line
# (0..1). node_mix: the same for a lit node. scroll: tile motion in art pixels per second. An emitter: n = count on a 1280x720 view,
# vx/vy = art pixels per second (a negative vy rises), sway = [art pixels, hertz], alpha = [low, high]; blink (a glint that flashes
# that many times a second), cool (an ember: it fades and dies as it climbs), flutter (a leaf's two frames), pair (the brand's tether:
# a second dot in the partner colour joined by a dotted link).
const THEMES := {
	"brand": {
		"palette": {"deep": "#080a0e", "mid": "#161b26", "motif": "#76808f", "node": "#eceff4", "node2": "#ffd45a"},
		"tile": "tether", "line": [0.2, 0.42], "node_mix": 0.8, "glow": 0.55, "scroll": [-3.0, -2.0],
		"emitters": [
			{"shape": "dot", "n": 20, "colors": ["#eceff4"], "vx": [-0.6, 0.6], "vy": [-4.0, -1.5], "sway": [3.0, 0.07], "alpha": [0.25, 0.75], "pair": "#ffd45a"},
			{"shape": "dot", "n": 16, "colors": ["#9aa3b2"], "vx": [-0.4, 0.4], "vy": [-2.5, -1.0], "sway": [2.0, 0.05], "alpha": [0.1, 0.4]},
		],
	},
	"emerald": {
		"palette": {"deep": "#04110b", "mid": "#0a2a1b", "motif": "#2fd37a", "node": "#2fd37a", "node2": "#2fd37a"},
		"tile": "diamonds", "line": [0.2, 0.3], "node_mix": 0.85, "glow": 0.45, "scroll": [-6.0, -4.0],
		"emitters": [
			{"shape": "dot", "n": 32, "colors": ["#7bf5b0", "#2fd37a"], "vx": [0.0, 0.0], "vy": [-6.0, -2.2], "sway": [0.0, 0.0], "alpha": [0.2, 0.6]},
			{"shape": "big", "n": 13, "colors": ["#2fd37a"], "vx": [0.0, 0.0], "vy": [-4.0, -2.0], "sway": [0.0, 0.0], "alpha": [0.15, 0.4]},
			{"shape": "glint", "n": 7, "colors": ["#d8ffe9"], "vx": [0.0, 0.0], "vy": [-1.5, -0.6], "sway": [0.0, 0.0], "alpha": [0.0, 0.9], "blink": 0.35},
			{"shape": "dot", "n": 4, "colors": ["#ffd76a"], "vx": [0.0, 0.0], "vy": [-3.0, -1.5], "sway": [0.0, 0.0], "alpha": [0.2, 0.7]},
		],
	},
	"firered": {
		"palette": {"deep": "#140403", "mid": "#4a1108", "motif": "#ff5a2a", "node": "#ff9a3c", "node2": "#ff9a3c"},
		"tile": "carets", "line": [0.16, 0.28], "node_mix": 0.75, "glow": 1.0, "scroll": [0.0, -7.0],
		"emitters": [
			{"shape": "dot", "n": 90, "colors": ["#fff1a8", "#ffc24a", "#ff7a2a", "#c8321a"], "vx": [-1.5, 1.5], "vy": [-22.0, -9.0], "sway": [5.0, 0.5], "alpha": [0.7, 1.0], "cool": true},
			{"shape": "tall", "n": 18, "colors": ["#ffe08a", "#ff9a3c", "#ff5a2a", "#a82a14"], "vx": [-1.0, 1.0], "vy": [-30.0, -18.0], "sway": [3.0, 0.7], "alpha": [0.5, 0.95], "cool": true},
			{"shape": "big", "n": 5, "colors": ["#ff7a2a", "#ff7a2a", "#c8321a", "#7a1c0e"], "vx": [-1.0, 1.0], "vy": [-8.0, -5.0], "sway": [6.0, 0.3], "alpha": [0.3, 0.6], "cool": true},
		],
	},
	"leafgreen": {
		"palette": {"deep": "#0b1505", "mid": "#27400f", "motif": "#9bd94e", "node": "#d4f27a", "node2": "#d4f27a"},
		"tile": "leaves", "line": [0.15, 0.26], "node_mix": 0.6, "glow": 0.0, "scroll": [3.0, 2.0],
		"emitters": [
			{"shape": "leaf", "n": 36, "colors": ["#a8e05a", "#6fbf3a", "#d9f07a"], "vx": [5.0, 11.0], "vy": [3.0, 7.0], "sway": [7.0, 0.22], "alpha": [0.55, 0.95], "flutter": 1.6},
			{"shape": "dot", "n": 16, "colors": ["#fff6b0"], "vx": [1.5, 4.0], "vy": [-1.0, 1.5], "sway": [4.0, 0.12], "alpha": [0.1, 0.55]},
		],
	},
	"radicalred": {
		"palette": {"deep": "#07030c", "mid": "#2a0626", "motif": "#ff2e63", "node": "#ff8fb0", "node2": "#ff8fb0"},
		"tile": "slashes", "line": [0.2, 0.36], "node_mix": 0.75, "glow": 0.5, "scroll": [-12.0, 0.0],
		"emitters": [
			{"shape": "dash6", "n": 18, "colors": ["#ff2e63", "#ff2e63", "#b06bff"], "vx": [-70.0, -34.0], "vy": [0.0, 0.0], "sway": [0.0, 0.0], "alpha": [0.45, 0.95]},
			{"shape": "dash3", "n": 24, "colors": ["#ff2e63", "#7a3cff", "#ffd0dc"], "vx": [-28.0, -12.0], "vy": [0.0, 0.0], "sway": [0.0, 0.0], "alpha": [0.25, 0.7]},
			{"shape": "plus", "n": 5, "colors": ["#ffffff"], "vx": [-3.0, -1.0], "vy": [0.0, 0.0], "sway": [0.0, 0.0], "alpha": [0.0, 0.95], "blink": 1.3},
		],
	},
}


## The look a game wears. `code` is the header code of the ROM the player picked (the patched image's code for a hack), `hack_id` the
## hack's data folder name ("" for an original ROM). A hack of Radical Red has its own look; any other game takes its base game's.
static func for_game(code: String, hack_id := "") -> String:
	if hack_id.begins_with("rr"):
		return "radicalred"
	if code.length() >= 3:
		match code.substr(0, 3):
			"BPE":
				return "emerald"
			"BPR":
				return "firered"
			"BPG":
				return "leafgreen"
	return DEFAULT


static func theme(id: String) -> Dictionary:
	return THEMES[id if THEMES.has(id) else DEFAULT]


## The level of one tile pixel: 0 nothing, 1 a faint line, 2 a line, 3 a lit node, 4 the second node colour.
static func tile_size(name: String) -> Vector2i:
	match name:
		"diamonds", "tether":
			return Vector2i(32, 32)
		"carets":
			return Vector2i(16, 16)
		"leaves":
			return Vector2i(24, 24)
	return Vector2i(16, 32) # slashes


static func tile_at(name: String, x: int, y: int) -> int:
	match name:
		"diamonds": # the portal's original lattice: diamond outlines, a lit dot where the lines cross
			if (x % 16 == 8 and y % 16 == 0) or (x % 16 == 0 and y % 16 == 8):
				return 3
			if (x + y) % 16 == 0 or (x - y + 32) % 16 == 0:
				return 2 if ((x >> 4) + (y >> 4)) % 2 == 0 else 1
			return 0
		"tether": # brand: a wide dotted lattice; each centre holds two nodes joined by a short link
			for k in 2:
				var dx := posmod(x - (0 if k == 1 else 16) + 16, 32) - 16
				var dy := posmod(y - (16 if k == 1 else 0) + 16, 32) - 16
				if dy == 0 and dx == -3:
					return 3
				if dy == 0 and dx == 3:
					return 4
				if dy == 0 and absi(dx) < 3:
					return 1
			if ((x + y) % 32 == 0 or (x - y + 32) % 32 == 0) and x % 2 == 0:
				return 2
			return 0
		"carets": # FireRed: staggered carets, each a small flame tip with a lit apex
			var row := y >> 3
			var ly := y % 8
			var d := absi((x + (8 if row % 2 == 1 else 0)) % 16 - 8)
			if d == 0 and ly == 0:
				return 3
			if d == ly and ly <= 5:
				return 1 if row % 2 == 1 else 2
			return 0
		"leaves": # LeafGreen: staggered slanted lozenges with a midrib, a woven canopy
			var best := 0
			for k in 2:
				var dx := posmod(x - (18 if k == 1 else 6) + 12, 24) - 12
				var dy := posmod(y - (18 if k == 1 else 6) + 12, 24) - 12
				if not _in_leaf(dx, dy):
					continue
				var a := dx - dy
				var c := dx + dy
				if c == 0 and a == 10:
					best = maxi(best, 3)
				elif c == 0 and absi(a) <= 6:
					best = maxi(best, 1)
				elif not _in_leaf(dx + 1, dy) or not _in_leaf(dx - 1, dy) or not _in_leaf(dx, dy + 1) or not _in_leaf(dx, dy - 1):
					best = maxi(best, 1 if k == 1 else 2)
			return best
		"slashes": # Radical Red: steep broken slashes, a lit pixel at the head of each dash
			var v := 2 * x + y
			var s := v % 16
			var stripe := v >> 4
			var seg := posmod(y + stripe * 5, 8)
			if s > 1 or seg > 5:
				return 0
			if seg == 0:
				return 3
			return 1 if stripe % 2 == 1 else 2
	return 0


static func _in_leaf(dx: int, dy: int) -> bool:
	return absf(dx - dy) / 11.0 + absf(dx + dy) / 4.5 <= 1.0
