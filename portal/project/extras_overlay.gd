# SPDX-License-Identifier: GPL-3.0-or-later

## The extras drawn over the game: the story progress bar (you and your partner, the next milestone)
## and one small HP bar per Pokémon of the partner's party. One box, placed with the partner indicator (main.gd, `hint`'s place) and
## in the player's overlay look (overlay_prefs.gd). The client's status line holds the data (`x`); this only draws it.
extends PanelContainer

const OverlayPrefs := preload("res://overlay_prefs.gd")
const OverlayStyle := preload("res://overlay_style.gd")
const Lang := preload("res://lang.gd")
const UITheme := preload("res://ui_theme.gd")


# Horizontal bars: rows of {frac: 0..1, color}
class Bars extends Control:
	var rows: Array = []
	var unit := 1.0
	var width := 96.0
	var frame: Color = UITheme.picture("ink")

	func _get_minimum_size() -> Vector2:
		return Vector2(width * unit, rows.size() * 8.0 * unit)

	func _draw() -> void:
		var h := 6.0 * unit
		for i in rows.size():
			var r := Rect2(0, i * 8.0 * unit, size.x, h)
			draw_rect(r, UITheme.picture("shade", 0.45))
			var w := clampf(float(rows[i].frac), 0.0, 1.0) * r.size.x
			if w > 0.0:
				draw_rect(Rect2(r.position, Vector2(w, h)), rows[i].color)
			draw_rect(r, frame, false, 1.0)


var story_label: Label
var story_bars: Bars
var next_label: Label
var hp_label: Label
var hp_bars: Bars
var compact := false # Over the game picture the box is a narrow corner card (one number per player, shorter bars)
var last_lines := {}
var last_partner := ""
var tint: Color = UITheme.picture("ink") # the text colour of the look in force: the bar of "you"


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	story_label = _label(col)
	story_bars = Bars.new()
	story_bars.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(story_bars)
	next_label = _label(col)
	hp_label = _label(col)
	hp_bars = Bars.new()
	hp_bars.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(hp_bars)
	add_child(col)
	apply(OverlayPrefs.new())
	hide()


func _label(col: VBoxContainer) -> Label:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(l)
	return l


func apply(p: OverlayPrefs) -> void:
	OverlayStyle.skin_panel(self, p, 4.0)
	tint = OverlayStyle.text_color(p)
	for l in [story_label, next_label, hp_label]:
		OverlayStyle.skin_label(l, p)
		l.remove_theme_font_size_override("font_size") # skin_label set the look's size; the compact one comes from the type variation
		UITheme.sized(l, maxi(MIN_FONT, p.font_px() - 8)) # Never under the 16-unit floor (the compact panel stays under 150 wide)
	for b in [story_bars, hp_bars]:
		b.unit = p.factor()
		b.frame = tint
		b.update_minimum_size()
		b.queue_redraw()
	reset_size()


## The colour of an HP bar by the share left: green, amber, red
static func hp_color(frac: float) -> Color:
	if frac > 0.5:
		return UITheme.picture("bar_ok")
	return UITheme.picture("bar_mid") if frac > 0.2 else UITheme.picture("bar_low")


## The client's next milestone (lua/lib/hud.lua `progress`: English around the names of the ROM) in the app's language
static func milestone(text: String) -> String:
	match text:
		"Choose a starter":
			return Lang.t("Choose a starter")
		"The Elite Four":
			return Lang.t("The Elite Four")
		"The story is done":
			return Lang.t("The story is done")
	if not text.begins_with("Badge "):
		return text
	var n := text.substr(6, 1).to_int()
	var who := text.substr(9)
	if text.length() == 7:
		return Lang.t("Badge %d") % n
	var at := who.rfind(" in ")
	if at < 0:
		return Lang.t("Badge %d: %s") % [n, who]
	return Lang.t("Badge %d: %s in %s") % [n, who.left(at), who.substr(at + 4)]


## What the overlay says: {story: [[who, percent], ...], next: [[who, text], ...], hp: [frac, ...]} from the status line's x, the
## progress mode (off / story / next / both) and whether the HP bars are on. Pure, so the checks read it without drawing.
static func lines(x: Variant, mode: String, hp_on: bool, partner: String) -> Dictionary:
	var out := {"story": [], "next": [], "hp": []}
	if not x is Dictionary:
		return out
	var me: Variant = x.get("me")
	var peer: Variant = x.get("peer")
	if not peer is Dictionary:
		peer = {}
	if me is Dictionary:
		if mode == "story" or mode == "both":
			out.story.append([Lang.t("You"), int(me.get("g", 0))])
			if peer.has("g"):
				out.story.append([partner, int(peer.g)])
		if mode == "next" or mode == "both":
			var mine := str(me.get("m", ""))
			out.next.append([Lang.t("Next"), milestone(mine)])
			# the same badge in a partner's game of another language has other names: it is still the same step
			if peer.has("m") and str(peer.m).get_slice(":", 0) != mine.get_slice(":", 0):
				out.next.append([partner, milestone(str(peer.m))])
	if hp_on and peer.get("hp") is Array:
		var hp: Array = peer.hp
		for i in range(0, hp.size() - 1, 2):
			out.hp.append(float(hp[i]) / maxf(float(hp[i + 1]), 1.0))
	return out


# The box over the game picture is a narrow card in a corner (compact), in the strip under the picture the full one. Redraws when it changes.
const MIN_FONT := 16
const COMPACT_WIDTH := 92.0
const COMPACT_BAR := 92.0
const FULL_BAR := 96.0


func set_compact(on: bool) -> void:
	if on == compact:
		return
	compact = on
	for b in [story_bars, hp_bars]:
		b.width = COMPACT_BAR if on else FULL_BAR
		b.update_minimum_size()
	if not last_lines.is_empty():
		show_lines(last_lines, last_partner)


## Draws `lines`. Returns whether there is anything to show.
func show_lines(l: Dictionary, partner: String) -> bool:
	last_lines = l
	last_partner = partner
	var story: Array = l.story
	story_label.visible = not story.is_empty()
	story_bars.visible = not story.is_empty()
	if not story.is_empty():
		if compact: # "Story 40% / 55%": you first, the partner's bar is the blue one
			story_label.text = Lang.t("Story") + " " + " / ".join(story.map(func(r): return "%d%%" % r[1]))
		else:
			story_label.text = Lang.t("Story") + "  " + "  ".join(story.map(func(r): return "%s %d%%" % r))
		story_bars.rows = story.map(func(r): return {"frac": r[1] / 100.0, "color": tint if r[0] == Lang.t("You") else UITheme.picture("bar_other")})
		story_bars.update_minimum_size()
		story_bars.queue_redraw()
	var nxt: Array = l.next
	next_label.visible = not nxt.is_empty()
	next_label.text = "\n".join(nxt.map(func(r): return "%s: %s" % r))
	next_label.autowrap_mode = TextServer.AUTOWRAP_WORD if compact else TextServer.AUTOWRAP_OFF
	next_label.custom_minimum_size.x = COMPACT_WIDTH * story_bars.unit if compact else 0.0
	var hp: Array = l.hp
	hp_label.visible = not hp.is_empty()
	hp_bars.visible = not hp.is_empty()
	if not hp.is_empty():
		hp_label.text = Lang.t("%s's party") % partner
		hp_label.autowrap_mode = TextServer.AUTOWRAP_WORD if compact else TextServer.AUTOWRAP_OFF
		hp_label.custom_minimum_size.x = COMPACT_WIDTH * story_bars.unit if compact else 0.0
		hp_bars.rows = hp.map(func(f): return {"frac": f, "color": hp_color(f)})
		hp_bars.update_minimum_size()
		hp_bars.queue_redraw()
	var any := not (story.is_empty() and nxt.is_empty() and hp.is_empty())
	visible = any
	reset_size()
	return any
