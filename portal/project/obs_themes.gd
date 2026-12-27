# SPDX-License-Identifier: GPL-3.0-or-later

extends RefCounted

const PAGE := [1920, 1080]
const MARGIN := 4 # pixels of their page kept around the box

const SMALL_OR_BROKEN: Array[String] = ["basic-card", "default", "letsgo", "mass-multiplayer", "friday", "trozei", "pokeball", "simple-circles",
	"jezzabel-personal", "fading-card-art", "sports-game-scores"]

const THEMES := {
	"gameboy": {"box": [7, 25, 239, 198], "slot": "column", "plate": true},
	"sword-shield-team": {"box": [8, 8, 386, 579], "slot": "column", "plate": false},
	"big-numbers": {"box": [8, 8, 260, 939], "slot": "column", "plate": false},
	"twitch-plays-pokemon": {"box": [13, 8, 580, 1072], "slot": "column", "plate": false},
	"bdsp-battle-style-hud": {"box": [8, 8, 463, 753], "slot": "column", "plate": false},
	"stick-it-down": {"box": [0, 4, 388, 574], "slot": "column", "plate": false},
	"sprite-only": {"box": [45, 61, 840, 42], "slot": "strip", "plate": false},
	"rescue-team-dx": {"box": [51, 168, 1016, 105], "slot": "strip", "plate": false},
	"digital-hex": {"box": [11, 8, 675, 377], "slot": "column", "plate": false},
}


static func offered(id: Variant) -> bool:
	return id is String and THEMES.has(id)
