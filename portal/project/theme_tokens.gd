# SPDX-License-Identifier: GPL-3.0-or-later

## The design tokens of the portal; the Tetherwalk brand): one palette
## for the dark theme, one for the light theme (ink, paper and tether gold; the focus ring is white on dark and ink on light), the accent
## family of each game, the high-contrast remap, the spacing scale and the corner sizes. Colours are plain hex strings (no "#") on purpose: portal/theme.test.mjs
## parses this file and checks every contrast pair of the spec in dark, light and high contrast, so keep the DARK and LIGHT blocks one
## "name": "RRGGBB" entry per line.
extends RefCounted

const DARK := {
	"bg": "0C0E12",
	"surface_1": "14171D",
	"surface_2": "1B1F27",
	"surface_3": "232833",
	"surface_3_hover": "2D3340",
	"border": "2E3542",
	"border_strong": "76808F",
	"text": "ECEFF4",
	"text_muted": "A7B0BD",
	"text_disabled": "717A88",
	"accent": "FFD45A",
	"accent_hover": "FFE08A",
	"accent_pressed": "E0B43A",
	"on_accent": "1A1300",
	"accent_text": "FFD45A",
	"accent_edge": "FFD45A",
	"success": "6EE7A0",
	"warning": "F2C14E",
	"danger": "F87171",
	"danger_fill": "C7353F",
	"danger_fill_hover": "A82C35",
	"danger_fill_pressed": "8F2129",
	"on_danger": "FFFFFF",
	"info": "7CC4FA",
	"highlight": "FFD45A",
	"focus": "FFFFFF",
	"scrim": "000000",
}

const LIGHT := {
	"bg": "F4F2EC",
	"surface_1": "FFFFFF",
	"surface_2": "FFFFFF",
	"surface_3": "ECE8DE",
	"surface_3_hover": "E0DBCE",
	"border": "D9D4C7",
	"border_strong": "7C776A",
	"text": "14171D",
	"text_muted": "4E5361",
	"text_disabled": "9296A0",
	"accent": "B98A0C",
	"accent_hover": "CB9A14",
	"accent_pressed": "A57908",
	"on_accent": "1A1300",
	"accent_text": "8A5300",
	"accent_edge": "14171D",
	"success": "117A37",
	"warning": "8A5300",
	"danger": "B42318",
	"danger_fill": "B42318",
	"danger_fill_hover": "9A1D14",
	"danger_fill_pressed": "7F1710",
	"on_danger": "FFFFFF",
	"info": "1D5FB8",
	"highlight": "8A5300",
	"focus": "0C0E12",
	"scrim": "14171D",
}

# The accent family of a game: the only tokens a game's look may replace, and only on a screen about that game
# (the website and a screen about no game keep the brand's own gold above). Same six names in every entry; portal/theme.test.mjs checks
# each family in dark, light and high contrast on every surface.
const GAME_DARK := {
	"emerald": {
		"accent": "34D399", "accent_hover": "5EE0AE", "accent_pressed": "22B07E",
		"on_accent": "04130C", "accent_text": "5EE0AE", "accent_edge": "34D399",
	},
	"firered": {
		"accent": "FF8736", "accent_hover": "FFA264", "accent_pressed": "E06A1C",
		"on_accent": "1F0B00", "accent_text": "FFA264", "accent_edge": "FF8736",
	},
	"leafgreen": {
		"accent": "A3D94A", "accent_hover": "BCE672", "accent_pressed": "85BC2F",
		"on_accent": "0F1A00", "accent_text": "BCE672", "accent_edge": "A3D94A",
	},
	"radicalred": {
		"accent": "FF4F7B", "accent_hover": "FF7A9B", "accent_pressed": "E83A68",
		"on_accent": "24000B", "accent_text": "FF7A9B", "accent_edge": "FF4F7B",
	},
}

const GAME_LIGHT := {
	"emerald": {
		"accent": "0D7A4F", "accent_hover": "0B6A45", "accent_pressed": "095A3A",
		"on_accent": "FFFFFF", "accent_text": "0B6B45", "accent_edge": "0D7A4F",
	},
	"firered": {
		"accent": "B84A0A", "accent_hover": "A03F07", "accent_pressed": "883505",
		"on_accent": "FFFFFF", "accent_text": "A03F07", "accent_edge": "B84A0A",
	},
	"leafgreen": {
		"accent": "456F0C", "accent_hover": "3A5E09", "accent_pressed": "304E07",
		"on_accent": "FFFFFF", "accent_text": "3A5E09", "accent_edge": "456F0C",
	},
	"radicalred": {
		"accent": "C41448", "accent_hover": "A80F3C", "accent_pressed": "8C0A31",
		"on_accent": "FFFFFF", "accent_text": "A80F3C", "accent_edge": "C41448",
	},
}

# Colours drawn over the game's own picture (touch keys, in-game bars, the editors' stand-in for the picture): the picture is not
# themed, so these do not change with the theme; one block, one place.
const PICTURE := {
	"ink": "FFFFFF", # light marks and key faces over the picture
	"ink_dark": "04210F", # the text and arrows on a classic key
	"shade": "000000", # outlines and shades
	"pad_edge": "03100A",
	"pad_face": "E6FFF1",
	"pad_rim": "A8D6BD",
	"pad_face_on": "57E39A",
	"pad_rim_on": "1F9A5C",
	"bar_ok": "40C759", # the extras bars: ok, mid, low, and the partner's story bar
	"bar_mid": "F2BF33",
	"bar_low": "E64033",
	"bar_other": "8CB3FF",
	"stage": "080A0F", # the editors' ground and the picture's stand-in
	"stage_picture": "1A2E26",
	"badge_extreme": "B81F1A", # the run badge on a cover: white text on it
	"badge_other": "8C661F",
}

const SCRIM_ALPHA_DARK := 0.64
const SCRIM_ALPHA_LIGHT := 0.48
const FOCUS_WIDTH := 2 # units; 3 in high contrast
const FOCUS_WIDTH_HIGH := 3
const FOCUS_GAP := 2 # units of the surface colour between the control and the ring

# spacing scale (units, 4-unit grid)
const XS := 4
const SM := 8
const MD := 12
const LG := 16
const XL := 24
const XXL := 32
const XXXL := 48

# corners: chamfered (corner_detail 1 = a 45-degree cut), one size for buttons, inputs and cards, a bigger one for dialogs and sheets
const RADIUS := 4
const RADIUS_DIALOG := 8


## The palette as name -> Color. High contrast (spec (c)): text-muted becomes text, border-strong becomes the standard text-muted and
## border becomes the standard border-strong.
## game: "" for the brand's own gold, or a key of GAME_DARK (the screens about that game wear its accent family).
static func palette(dark: bool, high := false, game := "") -> Dictionary:
	var src: Dictionary = (DARK if dark else LIGHT).duplicate()
	var fam: Dictionary = (GAME_DARK if dark else GAME_LIGHT).get(game, {})
	for k in fam:
		src[k] = fam[k]
	var out := {}
	for k in src:
		out[k] = Color(src[k])
	out["scrim"] = Color(src["scrim"], SCRIM_ALPHA_DARK if dark else SCRIM_ALPHA_LIGHT)
	if high:
		out["text_muted"] = out["text"]
		out["border_strong"] = Color(src["text_muted"])
		out["border"] = Color(src["border_strong"])
	return out


static func picture(name: String, alpha := 1.0) -> Color:
	return Color(PICTURE[name], alpha)
