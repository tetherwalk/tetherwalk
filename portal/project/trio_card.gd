# SPDX-License-Identifier: GPL-3.0-or-later

## The room card of a trio room (docs/protocol.md "Trio rooms"). Three
## players, each with two pills (where they are; "in a battle" from the `bb` message), "Waiting for <name>", "<name> is away: the story
## waits", the split play setting (off by default) and, when a dropped reserve holds a battle, "Go on without <name>". The state is
## trio_room.gd's; this builds the controls. Every button is a native, focusable one (a pad moves and presses them as it does anywhere).
## A duo room never reaches this: main.gd shows its card (the partner line) when the room is not a trio.
extends RefCounted

const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")
const Lang := preload("res://lang.gd")
const TrioRoom := preload("res://trio_room.gd")


## One pill: a short text in a small panel. `lit` marks the one that matters (a battle, a dropped player).
static func pill(text: String, lit: bool, node_name: String) -> PanelContainer:
	var p := PanelContainer.new()
	p.name = node_name
	p.theme_type_variation = "SelectedCard" if lit else "CardPanel"
	var l := UI.label(text, "DimLabel", false)
	p.add_child(l)
	return p


## The text of the first pill: where the player is
static func where_text(room: TrioRoom, seat: int) -> String:
	var s: Dictionary = room.seats[seat]
	match s.state:
		TrioRoom.AWAY:
			return Lang.t("Away")
		TrioRoom.EMPTY:
			return Lang.t("Not here yet")
	return s.place if s.place != "" else Lang.t("In the game")


## The text of the second pill: the `bb` flag
static func battle_text(room: TrioRoom, seat: int) -> String:
	var s: Dictionary = room.seats[seat]
	if not s.battle:
		return Lang.t("Not in a battle")
	if int(s["with"]) >= 0:
		return Lang.t("In a battle with %s") % room.name_of(int(s["with"]))
	return Lang.t("In a battle")


## The lines under the seats: "<name> is away: the story waits", "Waiting for <name>", one per seat that is not here
static func waiting_lines(room: TrioRoom) -> Array:
	var out: Array = []
	for i in room.away_seats():
		out.append(Lang.t("%s is away: the story waits") % room.name_of(i))
	for i in room.empty_seats():
		out.append(Lang.t("Waiting for %s") % room.name_of(i))
	return out


## The whole card. `on_go_on(seat)` is called by "Go on without <name>"; `on_split(on)` by the split play switch.
static func build(room: TrioRoom, on_go_on: Callable, on_split: Callable) -> Control:
	var card := UI.card(Lang.t("Your trio"))
	var box: VBoxContainer = card[1]
	box.name = "trio_card_box"
	for i in TrioRoom.SEATS:
		var row := VBoxContainer.new()
		row.name = "trio_seat_%d" % i
		var who := room.name_of(i)
		if i == room.you:
			who = Lang.t("%s (you)") % who
		row.add_child(UI.label(who))
		var pills := HFlowContainer.new()
		pills.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		pills.add_child(pill(where_text(room, i), room.seats[i].state == TrioRoom.AWAY, "pill_where"))
		pills.add_child(pill(battle_text(room, i), room.seats[i].battle, "pill_battle"))
		row.add_child(pills)
		box.add_child(row)
	var n := 0
	for line: String in waiting_lines(room):
		var l := UI.label(line, "TagLabel")
		l.name = "trio_waiting_%d" % n
		box.add_child(l)
		n += 1
	var go := room.go_on_seat()
	if go >= 0:
		var b := UI.button(Lang.t("Go on without %s") % room.name_of(go), func(): on_go_on.call(go), "primary")
		b.name = "trio_go_on"
		box.add_child(b)
		var cost := UI.label(Lang.t("If you go on, the fighters command %s's Pokémon. That player gets them back as the battle leaves them, and a defeat counts for them too.") % room.name_of(go), "DimLabel")
		cost.name = "trio_go_on_cost"
		box.add_child(cost)
	var split_row := HBoxContainer.new()
	var split := CheckButton.new()
	split.name = "trio_split"
	split.text = Lang.t("Split play")
	split.button_pressed = room.split
	split.custom_minimum_size.y = UITheme.MIN_BUTTON
	split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.toggled.connect(func(on: bool): on_split.call(on))
	split_row.add_child(split)
	split_row.add_child(UI.info_button(Lang.t("Split play"), Lang.t("Off: the story moves only while all three players are together. On: two players together may go on without the third.")))
	box.add_child(split_row)
	return card[0]
