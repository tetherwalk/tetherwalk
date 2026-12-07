# SPDX-License-Identifier: GPL-3.0-or-later

## Watching the partner's battle: the read-only panel (state in watch_state.gd). A card over the game: who is watched, the two Pokemon on
## the field with their HP bars and status, the last lines of battle text, and the result at the end. Nothing here is clickable but Close.
## What it shows is only what the fighter's game sent: the two Pokemon on the field, never a trainer's party.
extends RefCounted

const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")
const Lang := preload("res://lang.gd")
const State := preload("res://watch_state.gd")
const Extras := preload("res://extras_overlay.gd")


static func status_text(code: String) -> String:
	match code:
		"slp": return Lang.t("Asleep")
		"psn": return Lang.t("Poisoned")
		"tox": return Lang.t("Badly poisoned")
		"brn": return Lang.t("Burned")
		"frz": return Lang.t("Frozen")
		"par": return Lang.t("Paralyzed")
	return ""


static func outcome_text(o: String) -> String:
	match o:
		"won": return Lang.t("Won the battle")
		"lost": return Lang.t("Lost the battle")
		"draw": return Lang.t("The battle was a draw")
		"ran": return Lang.t("Ran away from the battle")
		"foe_ran": return Lang.t("The foe ran away")
		"caught": return Lang.t("Caught the Pokémon")
	return ""


## The line under the heading for the panel's state
static func headline(s: State) -> String:
	match s.state:
		State.REFUSED: return Lang.t("%s does not want to be watched.") % s.who
		State.WAITING: return Lang.t("Waiting for the battle...")
		State.ENDED: return Lang.t("The battle is over.")
	return ""


static func _mon_box(m: Dictionary, mine: bool) -> PanelContainer:
	var p := PanelContainer.new()
	p.name = "watch_mon_%d" % int(m.b)
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.theme_type_variation = "CardPanel"
	var v := VBoxContainer.new()
	p.add_child(v)
	v.add_child(UI.label(Lang.t("Fighter") if mine else Lang.t("Foe"), "TagLabel", false))
	var nm := UI.label("%s  %s" % [m.n, Lang.t("Lv %d") % int(m.l)], "HeadingLabel", true)
	nm.name = "watch_name_%d" % int(m.b)
	v.add_child(nm)
	var bar := ProgressBar.new()
	bar.name = "watch_hp_%d" % int(m.b)
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0, 14)
	bar.max_value = maxf(float(m.x), 1.0)
	bar.value = float(m.h)
	var fill := StyleBoxFlat.new()
	fill.bg_color = Extras.hp_color(State.frac(m))
	bar.add_theme_stylebox_override("fill", fill)
	v.add_child(bar)
	var hp := UI.label(Lang.t("HP %d / %d") % [int(m.h), int(m.x)], "", false)
	hp.name = "watch_hptext_%d" % int(m.b)
	v.add_child(hp)
	var st := status_text(str(m.t))
	if st != "":
		var tag := UI.label(st, "TagLabel", false)
		tag.name = "watch_status_%d" % int(m.b)
		v.add_child(tag)
	return p


## The whole card. `on_close` is called by the Close button.
static func build(s: State, on_close: Callable) -> Control:
	var card := UI.card("")
	var panel: PanelContainer = card[0]
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel.name = "watch_card"
	var box: VBoxContainer = card[1]
	box.name = "watch_card_box"
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var title := UI.label(Lang.t("Watching %s's battle") % s.who, "HeadingLabel")
	title.name = "watch_title"
	box.add_child(title)
	var head := headline(s)
	if head != "":
		var h := UI.label(head, "DimLabel" if s.state == State.WAITING else "TagLabel")
		h.name = "watch_headline"
		box.add_child(h)
	if s.state != State.REFUSED and not s.mons.is_empty():
		var row := BoxContainer.new() # side by side when wide, stacked when the card is narrow
		row.name = "watch_mons"
		row.add_theme_constant_override("separation", 10)
		row.resized.connect(func(): row.vertical = row.size.x < 760.0) # a narrow card (a phone upright): one under the other
		for m: Dictionary in s.mons:
			row.add_child(_mon_box(m, int(m.b) == 0))
		box.add_child(row)
	if s.state != State.REFUSED and not s.lines.is_empty():
		var tp := PanelContainer.new()
		tp.name = "watch_text"
		tp.theme_type_variation = "CardPanel"
		var tv := VBoxContainer.new()
		tp.add_child(tv)
		var i := 0
		for l: String in s.lines:
			var ll := UI.label(l, "" if i == s.lines.size() - 1 else "DimLabel")
			ll.name = "watch_line_%d" % i
			tv.add_child(ll)
			i += 1
		box.add_child(tp)
	var res := outcome_text(s.outcome)
	if s.state == State.ENDED and res != "":
		var r := UI.label(res, "HeadingLabel")
		r.name = "watch_result"
		box.add_child(r)
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(spacer)
	var close := UI.button(Lang.t("Close"), func(): on_close.call(), "primary")
	close.name = "watch_close"
	box.add_child(close)
	return panel
