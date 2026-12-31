# SPDX-License-Identifier: GPL-3.0-or-later

## The portal's look, built from the design tokens (theme_tokens.gd)): flat boxes with chamfered
## corners (StyleBoxFlat, corner radius 4, corner_detail 1, no anti-aliasing) in a dark or a light palette, a standard or a high
## contrast variant, and a focus ring drawn outside the control with a gap. Type (spec (d)): Atkinson Hyperlegible Next (fonts/,
## Regular and Bold) reads every UI token; the pixel font (pixel_font.gd) keeps display and title-l (TitleLabel, HeadingLabel) and is
## the whole UI when [ui] font = pixel (every size then snaps to a multiple of 8, at least 16). build makes the one shared Theme; rebuild refills it in place when the theme or the contrast changes
## (ui_prefs.gd), so every control restyles at once with no screen restart.
## Theme type variations: PrimaryButton (the one main action of a screen), DangerButton, ChoiceButton (a toggle of a group of choices,
## ui.gd choice_toggle), CardPanel, SelectedCard, DialogPanel,
## TitleLabel, HeadingLabel, DimLabel, ErrorLabel, CodeLabel, TagLabel (the "Experimental" mark). Nothing here imitates any game's
## or company's art.
extends RefCounted

const PixelFont := preload("res://pixel_font.gd")
const Tokens := preload("res://theme_tokens.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const BrandMark := preload("res://brand_mark.gd")

const PX := 2 # screen pixels per art pixel (the pixel art of the emblem, the arrows and the touch keys)
const FONT_REGULAR := "res://fonts/AtkinsonHyperlegibleNext-Regular.ttf"
const FONT_BOLD := "res://fonts/AtkinsonHyperlegibleNext-Bold.ttf"
# Atkinson has no Cyrillic: these draw it (Noto Sans cut down by tools/subset-font.py)
const FALLBACK_REGULAR := "res://fonts/NotoSansCyrillic-Regular.ttf"
const FALLBACK_BOLD := "res://fonts/NotoSansCyrillic-Bold.ttf"
# Korean (Noto Sans CJK KR cut down by tools/subset-hangul.py). Its line fits inside both faces, so it can sit behind either
const HANGUL_REGULAR := "res://fonts/NotoSansHangul-Regular.otf"
const HANGUL_BOLD := "res://fonts/NotoSansHangul-Bold.otf"
const MIN_BUTTON := 56 # touch-friendly height of a button or a text box

# No text of the portal is drawn under this many units; at UI size Normal a unit is about one dp
const MIN_TEXT := 16

static var _theme: Theme
static var _font: FontFile # the pixel font
static var _regular: Font # Atkinson Regular
static var _bold: Font # Atkinson Bold
static var _code: Font # Atkinson Bold with tabular figures (room codes, the local IP)
static var _pal: Dictionary = {}
static var _chevrons := {}
static var _ticks := {}
static var _sized := {} # variation name -> [base type, px]: the font-size variations made on demand by sized


## The palette of the look in force (name -> Color; the names of theme_tokens.gd)
static func palette() -> Dictionary:
	if _pal.is_empty():
		_pal = Tokens.palette(UiPrefs.is_dark(), UiPrefs.high_contrast())
	return _pal


static func color(name: String) -> Color:
	return palette()[name]


## The pixel font: the wordmark and screen titles, every token when the player picks [ui] font = pixel, the pixel look of the overlays
static func pixel_font() -> FontFile:
	if _font == null:
		_font = PixelFont.build(load(HANGUL_REGULAR)) # the pixel face has no Hangul
	return _font


## True when the UI reads in Atkinson (the default); false when the player picked the pixel font
static func clean() -> bool:
	return UiPrefs.font() == "clean"


# A size of the type scale as the font in force draws it: the pixel font only draws whole multiples of its 8 px cell
static func _px(px: int) -> int:
	return px if clean() else maxi(16, roundi(px / 8.0) * 8)


static func focus_width() -> int:
	return Tokens.FOCUS_WIDTH_HIGH if UiPrefs.high_contrast() else Tokens.FOCUS_WIDTH


static func build() -> Theme:
	if _theme != null:
		return _theme
	_theme = Theme.new()
	_fill(_theme)
	for n in _sized: # asked for before the first screen: left out, such a label was drawn in the default font, without its colour
		_add_sized(_theme, n)
	return _theme


## The look changed (theme, contrast): refill the shared Theme in place; the controls using it restyle themselves.
static func rebuild() -> void:
	_pal = {}
	_chevrons = {}
	_ticks = {}
	if _theme == null:
		return
	# Filled apart and merged: every value set on a Theme in use makes the whole tree restyle itself, and there are hundreds of them
	var fresh := Theme.new()
	_fill(fresh)
	for n in _sized:
		_add_sized(fresh, n)
	_theme.clear()
	_theme.merge_with(fresh)
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:
		for n in tree.get_nodes_in_group(BOUND):
			if is_instance_valid(n) and n.has_meta(BOUND):
				n.get_meta(BOUND).call(n)


# A node whose colour is set in code (a ColorRect ground, a Control with a one-off box) calls bind(node, fn): fn(node) runs now and
# again every time the look changes (theme or contrast), so it never keeps the old palette.
const BOUND := "ui_recolor"

static func bind(n: Node, fn: Callable) -> void:
	n.set_meta(BOUND, fn)
	if not n.is_in_group(BOUND):
		n.add_to_group(BOUND)
	fn.call(n)


## The opaque or dimmed ground of a full screen: the bg token at the given alpha, following the theme.
static func ground(r: ColorRect, alpha := 1.0) -> void:
	bind(r, func(n: ColorRect): n.color = Color(palette().bg, alpha))


## A colour drawn over the game picture (theme_tokens.gd PICTURE): the same in every theme.
static func picture(name: String, alpha := 1.0) -> Color:
	return Tokens.picture(name, alpha)


## The scrim behind a dialog or a sheet (token scrim: 64 % dark, 48 % light).
static func scrim() -> Color:
	return palette().scrim


## A font size from the type scale for one control, through a theme type variation of its current type (so the colours and boxes it has
## stay): no per-control font_size override anywhere (tools/colour-guard.mjs).
static func sized(c: Control, px: int) -> void:
	if not c.has_meta("ui_size_base"):
		c.set_meta("ui_size_base", c.theme_type_variation if c.theme_type_variation != "" else c.get_class())
	var base: String = c.get_meta("ui_size_base")
	var n := "%s%d" % [base, px]
	if not _sized.has(n):
		_sized[n] = [base, px]
		if _theme != null: # merged, so the tree restyles itself once
			var one := Theme.new()
			_add_sized(one, n)
			_theme.merge_with(one)
	c.theme_type_variation = n


## The size a label of kind `base` really draws at when asked for px: what must be measured to know whether its text fits
static func sized_px(base: String, px: int) -> int:
	if base in ["TitleLabel", "HeadingLabel"] and UiPrefs.pixel_titles(): # the pixel font only draws whole multiples of 8 and took the next one up: a title asked to be smaller was not
		return maxi(MIN_TEXT, floori(_px(px) / 8.0) * 8)
	return _px(px)


static func _add_sized(t: Theme, n: String) -> void:
	t.set_type_variation(n, _sized[n][0])
	t.set_font_size("font_size", n, sized_px(_sized[n][0], _sized[n][1]))


static func _fill(t: Theme) -> void:
	var p := palette()
	var dark := UiPrefs.is_dark()
	RenderingServer.set_default_clear_color(p.bg)
	var clean := clean()
	var pixel := pixel_font()
	if clean and _regular == null:
		_regular = load(FONT_REGULAR)
		_bold = load(FONT_BOLD)
		_regular.fallbacks = [load(FALLBACK_REGULAR), load(HANGUL_REGULAR)]
		_bold.fallbacks = [load(FALLBACK_BOLD), load(HANGUL_BOLD)]
		var tab := FontVariation.new()
		tab.base_font = _bold
		tab.opentype_features = {"tnum": 1}
		_code = tab
	t.default_font = _regular if clean else pixel
	t.default_font_size = 16

	# labels (a hard drop shadow keeps the pixel text readable over the dark backdrop only; the light theme and the reading font have none)
	t.set_color("font_color", "Label", p.text)
	var shadow := dark and not clean
	t.set_color("font_shadow_color", "Label", Color(0, 0, 0, 0.75 if shadow else 0.0))
	t.set_constant("shadow_offset_x", "Label", 2 if shadow else 0)
	t.set_constant("shadow_offset_y", "Label", 2 if shadow else 0)
	t.set_constant("line_spacing", "Label", 3 if clean else 4)
	_label_variation(t, "TitleLabel", 48, p.accent_text) # display
	_label_variation(t, "HeadingLabel", 32, p.text) # title-l
	for v in ["TitleLabel", "HeadingLabel"]:
		t.set_font("font", v, pixel if UiPrefs.pixel_titles() else _bold) # the Modern style keeps even the titles in Atkinson Bold
	_label_variation(t, "DimLabel", 16, p.text_muted)
	_label_variation(t, "ErrorLabel", 16, p.danger)
	_label_variation(t, "TagLabel", 16, p.warning) # The "Experimental" mark beside an entry point (ui.gd experimental_tag)
	_label_variation(t, "CodeLabel", 32 if clean else 48, p.highlight) # code: UI bold with tabular figures
	if clean:
		t.set_font("font", "CodeLabel", _code)
	_label_variation(t, "HighlightLabel", 16, p.highlight) # an unlocked achievement's title
	t.set_type_variation("ThinBar", "ProgressBar") # how far a locked achievement is
	t.set_stylebox("background", "ThinBar", _flat(p.border, Color(0, 0, 0, 0), 0, 3, 0, 0))
	t.set_stylebox("fill", "ThinBar", _flat(p.highlight, Color(0, 0, 0, 0), 0, 3, 0, 0))
	_label_variation(t, "WarnLabel", 16, p.warning) # a warning note (cheat mode is on)
	_label_variation(t, "BadgeLabel", 20, p.text) # the speed badge over the picture: text with a bg outline
	t.set_color("font_outline_color", "BadgeLabel", p.bg)
	t.set_constant("outline_size", "BadgeLabel", 5)
	# the room status and the notices over the game: a strip of surface-2, near opaque so any picture behind it keeps the text readable
	t.set_type_variation("HudLabel", "Label")
	t.set_stylebox("normal", "HudLabel", hud_box())
	t.set_type_variation("ToastPanel", "PanelContainer") # the toast (gamepad.gd): follows a live theme change with the Theme itself
	t.set_stylebox("panel", "ToastPanel", toast_box())
	# a quiet button (the "Why?" links): the muted text colour at rest
	t.set_type_variation("QuietButton", "Button")
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		t.set_color(c, "QuietButton", p.text_muted)

	# buttons: secondary (the default), primary, danger
	_button(t, "Button", p.surface_3, p.surface_3_hover, p.border, p.border_strong, p.text)
	_button(t, "PrimaryButton", p.accent, p.accent_hover, p.accent_pressed, p.accent_edge, p.on_accent, "Button")
	_button(t, "DangerButton", p.danger_fill, p.danger_fill_hover, p.danger_fill_pressed, p.danger_fill, p.on_danger, "Button")
	# the chosen one of a few choices (How will you play?): a secondary button with a 3-unit accent border, so it reads as chosen without
	# being a second primary and without colour (a thick edge against a 1-unit one)
	_button(t, "ChosenButton", p.surface_3, p.surface_3_hover, p.surface_3_hover, p.accent, p.text, "Button")
	t.set_stylebox("normal", "ChosenButton", _flat(p.surface_3, p.accent, 3, Tokens.RADIUS, 14, 10))
	t.set_stylebox("hover", "ChosenButton", _flat(p.surface_3_hover, p.accent, 3, Tokens.RADIUS, 14, 10))
	# a pick in a group of toggles (ui.gd choice_toggle): the one that is on has a 3-unit accent border and a tick, never a fill (a filled
	# button is the main action) and never a ring with a gap (that is the focus)
	_button(t, "ChoiceButton", p.surface_3, p.surface_3_hover, p.surface_3_hover, p.border, p.text, "Button")
	for state in ["pressed", "hover_pressed"]:
		t.set_stylebox(state, "ChoiceButton", _flat(p.surface_3, p.accent, 3, Tokens.RADIUS, 16, 12))
	t.set_constant("h_separation", "ChoiceButton", 8)
	for kind in ["CheckBox", "CheckButton"]: # their own types: otherwise the Button boxes would be drawn behind the tick
		for state in ["normal", "hover", "pressed", "disabled", "hover_pressed"]:
			var e := StyleBoxEmpty.new()
			e.content_margin_top = 16 # 52 units tall: 48 dp even where the 0.5 px step rounds a phone's density down (420 dpi: 2.5 px per unit)
			e.content_margin_bottom = 16
			e.content_margin_left = 4
			t.set_stylebox(state, kind, e)
		t.set_stylebox("focus", kind, focus_box())
		t.set_color("font_color", kind, p.text)
		t.set_color("font_hover_color", kind, p.accent_text)
		t.set_color("font_pressed_color", kind, p.text)
		t.set_color("font_hover_pressed_color", kind, p.accent_text)
		t.set_color("font_disabled_color", kind, p.text_disabled)
		t.set_constant("h_separation", kind, 14)
	_check_icons(t)

	# an option menu: the closed button is a secondary button with an arrow
	_button(t, "OptionButton", p.surface_3, p.surface_3_hover, p.surface_3_hover, p.border_strong, p.text)
	t.set_icon("arrow", "OptionButton", _tex(_arrow_image(p.text)))
	t.set_constant("arrow_margin", "OptionButton", 12)
	t.set_constant("h_separation", "OptionButton", 12)
	if clean: # body-strong: button and row labels are bold (a variation of a button type inherits it)
		for kind in ["Button", "OptionButton", "CheckBox", "CheckButton"]:
			t.set_font("font", kind, _bold)
	t.set_stylebox("panel", "PopupMenu", _elevated(2, 12))
	t.set_stylebox("hover", "PopupMenu", _flat(p.surface_3_hover, Color(0, 0, 0, 0), 0, Tokens.RADIUS, 10, 8))
	t.set_color("font_color", "PopupMenu", p.text)
	t.set_color("font_hover_color", "PopupMenu", p.text)
	t.set_color("font_disabled_color", "PopupMenu", p.text_disabled)
	t.set_constant("v_separation", "PopupMenu", 8)
	t.set_constant("item_start_padding", "PopupMenu", 8)
	t.set_constant("item_end_padding", "PopupMenu", 8)

	_components(t, p, clean)

	# panels: e1 cards, e2 dialogs and popups
	t.set_stylebox("panel", "PanelContainer", _elevated(1, 16))
	t.set_stylebox("panel", "Panel", _elevated(1, 16))
	t.set_type_variation("CardPanel", "PanelContainer")
	t.set_stylebox("panel", "CardPanel", _elevated(1, 10))
	# one option of the Settings (ui.gd option_box): its own box, its name in bold; thin margins, so that a phone page does not grow long
	t.set_type_variation("OptionBox", "PanelContainer")
	t.set_stylebox("panel", "OptionBox", _flat(p.surface_2, p.border, 1, Tokens.RADIUS, 8, 6))
	_label_variation(t, "OptionName", 16, p.text)
	t.set_type_variation("OptionCheck", "CheckBox")
	if clean: # Full pixel draws every text in the pixel face, the names too
		t.set_font("font", "OptionName", _bold)
		t.set_font("font", "OptionCheck", _bold)
	t.set_type_variation("SelectedCard", "PanelContainer")
	t.set_stylebox("panel", "SelectedCard", _flat(p.surface_1, p.accent, 2, Tokens.RADIUS, 14, 10))
	t.set_type_variation("DialogPanel", "PanelContainer") # the choice dialog's panel (choice_dialog.gd): opaque, over a scrim
	t.set_stylebox("panel", "DialogPanel", _elevated(2, 20))
	t.set_stylebox("embedded_border", "Window", _elevated(2, 20))
	t.set_stylebox("embedded_unfocused_border", "Window", _elevated(2, 20))
	t.set_color("title_color", "Window", p.text)
	t.set_constant("title_height", "Window", 40)
	t.set_constant("title_outline_size", "Window", 0)

	# text boxes: an input fill with a strong edge; the focus ring outside while focused
	var edit := _flat(p.surface_3, p.border_strong, 1, Tokens.RADIUS, 12, 14)
	for kind in ["LineEdit", "TextEdit"]:
		t.set_stylebox("normal", kind, edit)
		t.set_stylebox("read_only", kind, edit)
		t.set_stylebox("focus", kind, focus_box())
		t.set_color("font_color", kind, p.text)
		t.set_color("font_placeholder_color", kind, p.text_muted)
		t.set_color("caret_color", kind, p.accent_text)
		t.set_color("selection_color", kind, Color(p.accent, 0.45))
		t.set_color("font_selected_color", kind, p.text)
	t.set_color("font_readonly_color", "TextEdit", p.text_muted) # a code to copy: the engine's pale default was unreadable on the light theme
	t.set_color("font_uneditable_color", "LineEdit", p.text_muted)
	t.set_constant("caret_width", "LineEdit", 2) # at 4 it hid half of the first letter
	t.set_constant("minimum_character_width", "LineEdit", 4)

	# tabs of the settings pages
	t.set_stylebox("tab_unselected", "TabContainer", _flat(p.surface_3, p.border, 1, Tokens.RADIUS, 12, 12))
	t.set_stylebox("tab_hovered", "TabContainer", _flat(p.surface_3_hover, p.border, 1, Tokens.RADIUS, 12, 12))
	t.set_stylebox("tab_selected", "TabContainer", _flat(p.accent, p.accent, 1, Tokens.RADIUS, 12, 12))
	t.set_stylebox("tab_focus", "TabContainer", focus_box())
	t.set_stylebox("panel", "TabContainer", _elevated(1, 16))
	t.set_color("font_selected_color", "TabContainer", p.on_accent)
	t.set_color("font_unselected_color", "TabContainer", p.text)
	t.set_color("font_hovered_color", "TabContainer", p.text)
	t.set_constant("side_margin", "TabContainer", 0)

	# scroll bars: wide enough for a thumb, square like everything else
	for kind in ["VScrollBar", "HScrollBar"]:
		t.set_stylebox("scroll", kind, _flat(Color(p.border, 0.5), Color(0, 0, 0, 0), 0, 0))
		t.set_stylebox("grabber", kind, _flat(p.border_strong, Color(0, 0, 0, 0), 0, 0))
		t.set_stylebox("grabber_highlight", kind, _flat(p.text_muted, Color(0, 0, 0, 0), 0, 0))
		t.set_stylebox("grabber_pressed", kind, _flat(p.accent, Color(0, 0, 0, 0), 0, 0))
	t.set_constant("minimum_size", "VScrollBar", 0)
	var line := StyleBoxFlat.new()
	line.bg_color = p.border
	line.content_margin_top = 1
	line.content_margin_bottom = 1
	t.set_stylebox("separator", "HSeparator", line)
	t.set_constant("separation", "HSeparator", 14)
	var tight := UiPrefs.density() == "compact" # The spacing between controls shrinks by a third
	t.set_constant("separation", "VBoxContainer", 8 if tight else 12)
	t.set_constant("separation", "HBoxContainer", 8 if tight else 12)
	t.set_constant("h_separation", "HFlowContainer", 10 if tight else 16)
	t.set_constant("v_separation", "HFlowContainer", 10 if tight else 16)


# ---- components -------------------------------------------------------------------------------------------

# Type variations for the components built by ui.gd: ghost and danger-ghost buttons, the switch, the slider, the badge, the list row,
# the bottom sheet and the dialog title. Every colour is a token; the states are normal, hover, focus (the ring), pressed, disabled.
static func _components(t: Theme, p: Dictionary, clean: bool) -> void:
	var none := Color(0, 0, 0, 0)
	# ghost buttons: no fill; hover surface-3, pressed surface-3-hover; the text is accent-text (danger for the danger ghost)
	for spec in [["GhostButton", p.accent_text], ["DangerGhostButton", p.danger]]:
		var type: String = spec[0]
		t.set_type_variation(type, "Button")
		t.set_stylebox("normal", type, _flat(none, none, 0, Tokens.RADIUS, 16, 12))
		t.set_stylebox("hover", type, _flat(p.surface_3, none, 0, Tokens.RADIUS, 16, 12))
		# pressed goes darker than hover for the danger ghost: its text (danger) must keep 4.5:1 on the pressed fill
		var down: Color = p.surface_2 if type == "DangerGhostButton" else p.surface_3_hover
		t.set_stylebox("pressed", type, _flat(down, none, 0, Tokens.RADIUS, 16, 12))
		t.set_stylebox("hover_pressed", type, _flat(down, none, 0, Tokens.RADIUS, 16, 12))
		t.set_stylebox("disabled", type, _flat(none, none, 0, Tokens.RADIUS, 16, 12))
		for c in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
			t.set_color(c, type, spec[1])
	# a list row (ROMs, save files, partners, saves): a flat button 56 units tall that holds the row's own labels
	t.set_type_variation("ListRowButton", "Button")
	for state in ["normal", "disabled"]:
		t.set_stylebox(state, "ListRowButton", _flat(none, none, 0, Tokens.RADIUS, 12, 8))
	t.set_stylebox("hover", "ListRowButton", _flat(p.surface_3, none, 0, Tokens.RADIUS, 12, 8))
	for state in ["pressed", "hover_pressed"]:
		t.set_stylebox(state, "ListRowButton", _flat(p.surface_3_hover, none, 0, Tokens.RADIUS, 12, 8))
	# the settings rail: a flat entry, no fill; the one shown has a surface-3 fill, a 4-unit accent bar on its left and the accent text
	for type in ["RailButton", "RailButtonOn"]:
		t.set_type_variation(type, "Button")
		var on: bool = type == "RailButtonOn"
		var fills: Array = [p.surface_3 if on else none, p.surface_3, p.surface_3_hover, p.surface_3_hover, none]
		var k := 0
		for state in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
			var sb := _flat(fills[k], none, 0, Tokens.RADIUS, 16, 12)
			if on:
				sb.border_color = p.accent
				sb.border_width_left = 4
				sb.content_margin_left = 12
			t.set_stylebox(state, type, sb)
			k += 1
		for c in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
			t.set_color(c, type, p.accent_text if on else p.text)
	_label_variation(t, "RowTitleLabel", 16, p.text) # body-strong
	_label_variation(t, "CaptionLabel", MIN_TEXT, p.text_muted) # caption
	_label_variation(t, "DialogTitle", 22, p.text) # title-m
	if clean:
		t.set_font("font", "RowTitleLabel", _bold)
		t.set_font("font", "DialogTitle", _bold)
	_label_variation(t, "ValueChip", MIN_TEXT, p.text) # a slider's value: caption, tabular figures
	if clean:
		t.set_font("font", "ValueChip", _code)
	# a badge: caption text, a 1-unit border-strong edge, no fill; a status badge takes the status token for its text
	t.set_type_variation("BadgePanel", "PanelContainer")
	t.set_stylebox("panel", "BadgePanel", _flat(none, p.border_strong, 1, Tokens.RADIUS, 8, 2))
	for spec in [["BadgeText", p.text], ["BadgeSuccess", p.success], ["BadgeWarning", p.warning], ["BadgeDanger", p.danger], ["BadgeInfo", p.info]]:
		_label_variation(t, spec[0], MIN_TEXT, spec[1])
	# the bottom sheet (compact only): e2 with square-ish bottom, a handle bar; it is anchored to the bottom safe edge
	t.set_type_variation("SheetPanel", "PanelContainer")
	var sheet := _elevated(2, 16)
	sheet.corner_radius_bottom_left = 0
	sheet.corner_radius_bottom_right = 0
	t.set_stylebox("panel", "SheetPanel", sheet)
	t.set_type_variation("SheetHandle", "Panel")
	t.set_stylebox("panel", "SheetHandle", _flat(p.border_strong, none, 0, 2))
	# the switch: a track 44x24 (outline when off, accent when on) and a thumb; disabled is 0.38 opacity on the control only
	t.set_type_variation("SwitchButton", "CheckButton")
	for spec in [["unchecked", false, false], ["checked", true, false], ["unchecked_disabled", false, true], ["checked_disabled", true, true]]:
		var tex := _tex(_switch_image(spec[1], spec[2]))
		t.set_icon(spec[0], "SwitchButton", tex)
		t.set_icon(spec[0] + "_mirrored", "SwitchButton", tex)
	# the slider: a 4-unit track in border-strong, the fill in accent, a 20-unit chamfered square thumb (hover accent-hover)
	t.set_stylebox("slider", "HSlider", _flat(p.border_strong, none, 0, 0, 0, 2))
	t.set_stylebox("grabber_area", "HSlider", _flat(p.accent, none, 0, 0, 0, 2))
	t.set_stylebox("grabber_area_highlight", "HSlider", _flat(p.accent, none, 0, 0, 0, 2))
	t.set_stylebox("focus", "HSlider", focus_box())
	t.set_icon("grabber", "HSlider", _tex(_thumb_image(p.text, 1.0)))
	t.set_icon("grabber_highlight", "HSlider", _tex(_thumb_image(p.accent_hover, 1.0)))
	t.set_icon("grabber_disabled", "HSlider", _tex(_thumb_image(p.text, 0.38)))
	t.set_constant("center_grabber", "HSlider", 0)


# The switch art: a chamfered track (outline in border-strong when off, accent fill when on), a thumb at the left or right
static func _switch_image(on: bool, disabled: bool) -> Image:
	var p := palette()
	var w := 22
	var h := 12
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	var edge: Color = p.accent if on else p.border_strong
	var fill: Color = p.accent if on else Color(0, 0, 0, 0)
	for y in h:
		for x in w:
			var cx := mini(x, w - 1 - x)
			var cy := mini(y, h - 1 - y)
			if cx + cy <= 1:
				continue
			img.set_pixel(x, y, edge if mini(cx, cy) == 0 else fill)
	var thumb: Color = p.on_accent if on else p.border_strong
	var x0 := 12 if on else 3
	for y in range(3, 9):
		for x in range(x0, x0 + 7):
			var cx := mini(x - x0, x0 + 6 - x)
			var cy := mini(y - 3, 8 - y)
			if cx + cy > 0:
				img.set_pixel(x, y, thumb)
	if disabled:
		for y in h:
			for x in w:
				var c := img.get_pixel(x, y)
				img.set_pixel(x, y, Color(c, c.a * 0.38))
	img.resize(w * PX, h * PX, Image.INTERPOLATE_NEAREST)
	return img


# The slider's thumb: 10x10 art pixels (20 units), a chamfered square with a bg-coloured edge
static func _thumb_image(fill: Color, alpha: float) -> Image:
	var p := palette()
	var n := 10
	var img := Image.create_empty(n, n, false, Image.FORMAT_RGBA8)
	for y in n:
		for x in n:
			var cx := mini(x, n - 1 - x)
			var cy := mini(y, n - 1 - y)
			if cx + cy <= 0:
				continue
			img.set_pixel(x, y, Color(p.bg if mini(cx, cy) == 0 else fill, alpha))
	img.resize(n * PX, n * PX, Image.INTERPOLATE_NEAREST)
	return img


## The empty state's icon: a pixel tray, 16x16 art pixels (32 units), in text-muted
static func empty_icon() -> ImageTexture:
	var c: Color = palette().text_muted
	var img := Image.create_empty(16, 16, false, Image.FORMAT_RGBA8)
	for x in range(2, 14):
		img.set_pixel(x, 4, c)
		img.set_pixel(x, 12, c)
	for y in range(4, 13):
		img.set_pixel(2, y, c)
		img.set_pixel(13, y, c)
	for x in range(2, 6):
		img.set_pixel(x, 8, c)
	for x in range(10, 14):
		img.set_pixel(x, 8, c)
	for pt in [Vector2i(6, 9), Vector2i(7, 10), Vector2i(8, 10), Vector2i(9, 9)]:
		img.set_pixel(pt.x, pt.y, c)
	img.resize(16 * PX, 16 * PX, Image.INTERPOLATE_NEAREST)
	return _tex(img)


# ---- pieces ---------------------------------------------------------------------------------------------------------------

static func _label_variation(t: Theme, name: String, size: int, color: Color) -> void:
	t.set_type_variation(name, "Label")
	t.set_font_size("font_size", name, _px(size))
	t.set_color("font_color", name, color)


# A flat chamfered box: a fill, an optional edge of border_w units, one corner size (the chamfer: corner_detail 1 is a 45 degree cut)
static func _flat(fill: Color, edge: Color, border_w := 0, radius := Tokens.RADIUS, pad_x := 0, pad_y := -1) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.border_color = edge
	sb.set_border_width_all(border_w)
	sb.set_corner_radius_all(radius)
	sb.corner_detail = 1
	sb.anti_aliasing = false
	if pad_y < 0:
		pad_y = pad_x
	sb.content_margin_left = pad_x
	sb.content_margin_right = pad_x
	sb.content_margin_top = pad_y
	sb.content_margin_bottom = pad_y
	return sb


# The elevation of spec (c): e1 a card (surface-1, a 1 unit border), e2 a dialog, sheet or popup (surface-2; dark a strong border,
# light a soft shadow), e3 the toast (as e2, a deeper shadow). Dark relies on borders: shadows vanish on dark.
static func _elevated(level: int, pad: int) -> StyleBoxFlat:
	var p := palette()
	var dark := UiPrefs.is_dark()
	if level == 1:
		return _flat(p.surface_1, p.border, 1, Tokens.RADIUS, pad + 4, pad)
	var sb := _flat(p.surface_2, p.border_strong if dark else p.border, 1, Tokens.RADIUS_DIALOG, pad + 4, pad)
	if not dark:
		sb.shadow_color = Color(Tokens.LIGHT.text, 0.16 if level == 2 else 0.24)
		sb.shadow_size = 16
		sb.shadow_offset = Vector2(0, 4)
	return sb


## What marks the focused control (keyboard, gamepad, a tapped field): a ring of 2 units (3 in high contrast) drawn OUTSIDE the control
## with a gap of 2 units, no fill. It is always measured against the surface around the control, never against the control's own
## fill (a gold ring on the accent was 1.36:1), and it adds no tint that lowers the text's contrast.
static func focus_box() -> StyleBoxFlat:
	var w := focus_width()
	var sb := _flat(Color(0, 0, 0, 0), color("focus"), w, Tokens.RADIUS + Tokens.FOCUS_GAP + w)
	sb.draw_center = false
	var out := Tokens.FOCUS_GAP + w
	sb.expand_margin_left = out
	sb.expand_margin_right = out
	sb.expand_margin_top = out
	sb.expand_margin_bottom = out
	return sb


# One button type in five states. For a variation, base is the type it extends ("Button").
static func _button(t: Theme, type: String, fill: Color, hover: Color, pressed: Color, edge: Color, text: Color, base := "") -> void:
	var p := palette()
	if base != "":
		t.set_type_variation(type, base)
	t.set_stylebox("normal", type, _flat(fill, edge, 1, Tokens.RADIUS, 16, 12))
	t.set_stylebox("hover", type, _flat(hover, edge if edge != fill else hover, 1, Tokens.RADIUS, 16, 12))
	for state in ["pressed", "hover_pressed"]: # the content sits 1 unit lower while pressed (spec (e))
		var down := _flat(pressed, edge if edge != fill else pressed, 1, Tokens.RADIUS, 16, 12)
		down.content_margin_top = 13
		down.content_margin_bottom = 11
		t.set_stylebox(state, type, down)
	t.set_stylebox("disabled", type, _flat(p.surface_3, p.surface_3, 0, Tokens.RADIUS, 16, 12)) # surface-3 fill, no border
	t.set_stylebox("focus", type, focus_box())
	t.set_color("font_color", type, text)
	t.set_color("font_hover_color", type, text)
	t.set_color("font_pressed_color", type, text)
	t.set_color("font_hover_pressed_color", type, text)
	t.set_color("font_focus_color", type, text)
	t.set_color("font_disabled_color", type, p.text_disabled)
	t.set_color("font_outline_color", type, Color(0, 0, 0, 0))
	t.set_constant("outline_size", type, 0)
	t.set_constant("h_separation", type, 10)
	t.set_constant("align_to_largest_stylebox", type, 0)


static func _tex(img: Image) -> ImageTexture:
	return ImageTexture.create_from_image(img)


# The tick box of a CheckBox: 10x10 art pixels at PX. Off: an input fill with a strong edge; on: the accent with a tick.
static func _check_image(checked: bool, disabled: bool) -> Image:
	var p := palette()
	var n := 10
	var img := Image.create_empty(n, n, false, Image.FORMAT_RGBA8)
	var fill: Color = p.accent if checked else p.surface_3
	var edge: Color = p.accent if checked else p.border_strong
	for y in n:
		for x in n:
			var cx := mini(x, n - 1 - x)
			var cy := mini(y, n - 1 - y)
			if cx + cy <= 0:
				continue # the chamfer
			img.set_pixel(x, y, edge if mini(cx, cy) == 0 else fill)
	if checked:
		for pt in [Vector2i(2, 5), Vector2i(3, 6), Vector2i(4, 7), Vector2i(5, 6), Vector2i(6, 5), Vector2i(7, 4), Vector2i(7, 3)]:
			img.set_pixel(pt.x, pt.y, p.on_accent)
			img.set_pixel(pt.x, pt.y - 1, p.on_accent)
	if disabled:
		for y in n:
			for x in n:
				var c := img.get_pixel(x, y)
				img.set_pixel(x, y, Color(c, c.a * 0.45))
	img.resize(n * PX, n * PX, Image.INTERPOLATE_NEAREST)
	return img


static func _check_icons(t: Theme) -> void:
	t.set_icon("unchecked", "CheckBox", _tex(_check_image(false, false)))
	t.set_icon("checked", "CheckBox", _tex(_check_image(true, false)))
	t.set_icon("unchecked_disabled", "CheckBox", _tex(_check_image(false, true)))
	t.set_icon("checked_disabled", "CheckBox", _tex(_check_image(true, true)))


static func _arrow_image(color: Color) -> Image:
	var img := Image.create_empty(7 * PX, 4 * PX, false, Image.FORMAT_RGBA8)
	for y in 4:
		for x in range(y, 7 - y):
			img.fill_rect(Rect2i(x * PX, y * PX, PX, PX), color)
	return img


## The chevron of a collapsible section: pointing down when the section is open, right when it is closed. Drawn
## in the same pixel art as the option menu's arrow, so it needs no glyph from the font.
static func chevron(open: bool) -> Texture2D:
	if not _chevrons.has(open):
		var img := _arrow_image(color("text")) # a triangle pointing down
		if not open:
			img.rotate_90(COUNTERCLOCKWISE) # pointing right
		_chevrons[open] = _tex(img)
	return _chevrons[open]


## The tick of a chosen ChoiceButton; off, a blank of the same size, so the button keeps its width when picked.
static func tick(on: bool) -> Texture2D:
	if not _ticks.has(on):
		var img := Image.create_empty(8 * PX, 6 * PX, false, Image.FORMAT_RGBA8)
		if on:
			for at: Vector2i in [Vector2i(0, 2), Vector2i(1, 3), Vector2i(2, 4), Vector2i(3, 3), Vector2i(4, 2), Vector2i(5, 1), Vector2i(6, 0)]:
				img.fill_rect(Rect2i(at * PX, Vector2i(2, 2) * PX), color("accent_text"))
		_ticks[on] = _tex(img)
	return _ticks[on]


## The strip behind the room status and the notices drawn over the game (bitmap text has no outline to keep it readable).
static func hud_box() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(palette().surface_2, 0.92)
	sb.content_margin_left = 12
	sb.content_margin_right = 12
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	return sb


## The toast (e3): a short notice that comes and goes by itself (gamepad.gd). Opaque, on surface-2 with a strong edge (a soft shadow in
## the light theme), so it reads as a message and not as a part of the game's picture. It uses the one corner size, not a pill.
static func toast_box() -> StyleBoxFlat:
	var sb := _elevated(3, 10)
	sb.set_corner_radius_all(Tokens.RADIUS)
	sb.content_margin_left = 16
	sb.content_margin_right = 16
	return sb


# ---- the touch buttons of the game screen (touch_pad.gd) -------------------------------------------------------------------

## The style of an on-screen key: a round one (16x16 art pixels, stretched to the key's square) or a pill (a 9-slice that keeps its
## pixels square at any width). A dark outline for contrast on any picture, a light face, a bevel; pressed lights it up green.
static func pad_style(pill: bool, pressed: bool) -> StyleBoxTexture:
	var w := 12 if pill else 16
	var h := 8 if pill else 16
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	var face := picture("pad_face_on", 0.88) if pressed else picture("pad_face", 0.6)
	var rim := picture("pad_rim_on", 0.95) if pressed else picture("pad_rim", 0.85)
	var edge := picture("pad_edge", 0.92)
	for y in h:
		for x in w:
			var c := Color(0, 0, 0, 0)
			if pill:
				var cx := mini(x, w - 1 - x)
				var cy := mini(y, h - 1 - y)
				if cx + cy <= 1:
					continue
				var d := mini(cx, cy)
				c = edge if d == 0 or (cx == 1 and cy == 1) else (rim if d == 1 else face)
			else:
				var dx := x - (w - 1) / 2.0
				var dy := y - (h - 1) / 2.0
				var r := sqrt(dx * dx + dy * dy)
				if r <= 6.4:
					c = face if r <= 4.6 else rim
				elif r <= 7.9:
					c = edge
			img.set_pixel(x, y, c)
	img.resize(w * 4, h * 4, Image.INTERPOLATE_NEAREST)
	var sb := StyleBoxTexture.new()
	sb.texture = _tex(img)
	if pill:
		sb.set_texture_margin_all(12)
	return sb


## The portal's emblem: the Tetherwalk brand mark, 32x32 art pixels (tools/launcher-icons/mark-links.svg, via brand_mark.gd), on the
## brand's own ink tile with chamfered corners (the app icon's look), so that the pale mark reads on the light theme too. The mark's
## pixels are the SVG's, untouched; the tile's colour is the dark theme's ground, so on the dark theme the tile does not show.
## Draw it at 32 or 64 units (a whole multiple) and with nearest filtering to keep every pixel sharp.
const EMBLEM_GROUND := Color("0c0e12")
const EMBLEM_CUTS := [4, 3, 2, 1, 1] # tile pixels cut from each corner, row by row from the top and the bottom


static func emblem() -> ImageTexture:
	var n: int = BrandMark.SIZE
	var img := Image.create_empty(n, n, false, Image.FORMAT_RGBA8)
	for y in n:
		var row: String = BrandMark.ROWS[y]
		var edge := mini(y, n - 1 - y)
		var cut: int = EMBLEM_CUTS[edge] if edge < EMBLEM_CUTS.size() else 0
		for x in n:
			var key := row[x]
			if key != ".":
				img.set_pixel(x, y, BrandMark.PALETTE[key])
			elif x >= cut and x < n - cut:
				img.set_pixel(x, y, EMBLEM_GROUND)
	return _tex(img)
