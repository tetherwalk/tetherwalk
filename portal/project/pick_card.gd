# SPDX-License-Identifier: GPL-3.0-or-later

## The X-order pick card of a trio battle. VS style: the
## two fighters on the left, "VS", the foe as "?" on the right, and the reserve in a large band under them, so a player sees at a glance
## which place is theirs. The state is trio_pick.gd's; this builds the controls. Every button is native and focusable (a pad moves and
## presses them as it does anywhere); main.gd also routes the controller setting's back button to "leave".
extends RefCounted

const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")
const Lang := preload("res://lang.gd")
const TrioPick := preload("res://trio_pick.gd")
const Gamepad := preload("res://gamepad.gd")

const FONT_SMALL := 26
const FONT_BIG := 40


## The printed word of a face button (SDL index 0 bottom, 1 right) for a pad family, "" when the family is unknown (then the buttons say
## only "Join" and "Leave"). Sony words are translated, the letters of the other families are not.
static func face_word(family: String, index: int) -> String:
	if family == "sony":
		return [Lang.t("Cross"), Lang.t("Circle"), Lang.t("Square"), Lang.t("Triangle")][index]
	if Gamepad.FACE_LETTERS.has(family):
		return Gamepad.FACE_LETTERS[family][index]
	return ""


## What the join and leave buttons name, from the controller setting (Gamepad "layout": "position" accepts with the right button, "label"
## with the bottom one; the back button is the other one) and the family of the pad in use. {accept, back}: "" when there is no pad.
static func hints(layout: String, family: String) -> Dictionary:
	var acc := 1 if layout == "position" else 0
	return {"accept": face_word(family, acc), "back": face_word(family, 1 - acc)}


static func _big(l: Label, size: int) -> Label:
	UITheme.sized(l, size)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	return l


## One place: its title ("First"), who holds it. `you` marks the player's own place.
static func place_panel(pick: TrioPick, place: int, size: int) -> PanelContainer:
	var seat := pick.seat_at(place)
	var mine := seat >= 0 and seat == pick.you
	var p := PanelContainer.new()
	p.name = "pick_place_%d" % place
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.size_flags_vertical = Control.SIZE_EXPAND_FILL
	p.theme_type_variation = "SelectedCard" if mine else "CardPanel"
	var v := VBoxContainer.new()
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	p.add_child(v)
	var title := _big(UI.label([Lang.t("First"), Lang.t("Second"), Lang.t("Reserve")][place], "TagLabel", false), size)
	title.name = "pick_title_%d" % place
	v.add_child(title)
	var who := ""
	if seat < 0:
		who = Lang.t("Free")
	else:
		who = pick.name_of(seat)
		if mine:
			who = Lang.t("%s (you)") % who
	var nm := _big(UI.label(who, "" if seat >= 0 else "DimLabel", true), size)
	nm.name = "pick_name_%d" % place
	v.add_child(nm)
	return p


static func foe_panel() -> PanelContainer:
	var p := PanelContainer.new()
	p.name = "pick_foe"
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.size_flags_vertical = Control.SIZE_EXPAND_FILL
	p.theme_type_variation = "CardPanel"
	var v := VBoxContainer.new()
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	p.add_child(v)
	v.add_child(_big(UI.label(Lang.t("Foe"), "TagLabel", false), FONT_SMALL))
	var q := _big(UI.label("?", "", false), FONT_BIG * 2)
	q.name = "pick_foe_mark"
	v.add_child(q)
	return p


## The lines under the places: "Waiting for <name>" for every busy seat
static func waiting_lines(pick: TrioPick) -> Array:
	var out: Array = []
	for i in pick.busy_seats():
		out.append(Lang.t("Waiting for %s") % pick.name_of(i))
	return out


static func join_text(h: Dictionary) -> String:
	return Lang.t("Join (%s)") % h.accept if h.get("accept", "") != "" else Lang.t("Join")


static func leave_text(h: Dictionary) -> String:
	return Lang.t("Leave (%s)") % h.back if h.get("back", "") != "" else Lang.t("Leave")


## The whole card. `h` is hints; `on_join` / `on_leave` are called by the two buttons.
static func build(pick: TrioPick, h: Dictionary, on_join: Callable, on_leave: Callable) -> Control:
	var card := UI.card("")
	var panel: PanelContainer = card[0]
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel.name = "pick_card"
	var box: VBoxContainer = card[1]
	box.name = "pick_card_box"
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var head := HBoxContainer.new()
	var title := UI.label(Lang.t("Pick your place"), "HeadingLabel")
	head.add_child(title)
	head.add_child(UI.info_button(Lang.t("Pick your place"), Lang.t("Join to take the next place: the first player fights first, the second fights second and the third stays in reserve. Nothing starts until all three are in. Leave gives your place back. There is no time limit.")))
	box.add_child(head)
	# the VS row: the two fighters, VS, the foe
	var vs := HBoxContainer.new()
	vs.name = "pick_vs_row"
	vs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vs.size_flags_stretch_ratio = 2.0
	vs.add_child(place_panel(pick, 0, FONT_SMALL))
	vs.add_child(place_panel(pick, 1, FONT_SMALL))
	var vs_label := _big(UI.label("VS", "HeadingLabel", false), FONT_BIG)
	vs_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	vs.add_child(vs_label)
	vs.add_child(foe_panel())
	box.add_child(vs)
	# the reserve, large
	var res := place_panel(pick, 2, FONT_BIG)
	res.size_flags_stretch_ratio = 1.5
	box.add_child(res)
	var n := 0
	for line: String in waiting_lines(pick):
		var l := UI.label(line, "TagLabel")
		l.name = "pick_waiting_%d" % n
		box.add_child(l)
		n += 1
	if pick.phase == TrioPick.REVEAL:
		var go := UI.label(Lang.t("All three are in. The battle starts..."), "TagLabel")
		go.name = "pick_starting"
		box.add_child(go)
		return panel
	var row := HBoxContainer.new()
	row.name = "pick_buttons"
	row.add_theme_constant_override("separation", 12)
	var join := UI.button(join_text(h), func(): on_join.call(), "primary")
	join.name = "pick_join"
	join.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	join.disabled = not pick.can_join()
	row.add_child(join)
	var leave := UI.button(leave_text(h), func(): on_leave.call())
	leave.name = "pick_leave"
	leave.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	leave.disabled = not pick.can_leave()
	row.add_child(leave)
	box.add_child(row)
	return panel
