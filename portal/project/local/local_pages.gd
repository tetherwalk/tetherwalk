# SPDX-License-Identifier: GPL-3.0-or-later

# Page builders of the Local game screen that only the join side shows: the waiting card, the join-only page and the saved-pairing
# rejoin. Created by local_game.gd, which keeps the state and delegates here.
extends RefCounted

const CrashLog := preload("res://crash_log.gd")
const JoinGame := preload("res://join_game.gd")
const Lang := preload("res://lang.gd")
const Portal := preload("res://portal.gd")
const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")

var scr # the screen this helper works for


func _init(screen) -> void:
	scr = screen


func _build_waiting(parent: VBoxContainer) -> void:
	var card := UI.card("")
	scr.wait_box = card[0]
	scr.wait_box.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	scr.wait_box.hide()
	parent.add_child(scr.wait_box)
	var inner: VBoxContainer = card[1]
	inner.add_theme_constant_override("separation", 16)
	scr.wait_title = scr._label("", "HeadingLabel")
	scr.wait_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	inner.add_child(scr.wait_title)
	scr.wait_dots = UI.label(".", "TitleLabel", false)
	scr.wait_dots.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	inner.add_child(scr.wait_dots)
	scr.wait_note = scr._label("", "DimLabel")
	scr.wait_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	inner.add_child(scr.wait_note)
	scr.join_game = UI.button(Lang.t("Join game"), scr._enter, "primary")
	scr.join_game.custom_minimum_size.y = 88
	UITheme.sized(scr.join_game, 28)
	scr.join_game.hide()
	inner.add_child(scr.join_game)
	scr.look_again = UI.button(Lang.t("Look again"), scr._look_again, "primary")
	scr.look_again.hide()
	inner.add_child(scr.look_again)
	scr.scan_button = UI.button(Lang.t("Scan the code"), scr._scan, "primary")
	scr.scan_button.name = "continue_scan"
	scr.scan_button.hide()
	inner.add_child(scr.scan_button)
	scr.code_button = UI.button(Lang.t("Type a code instead"), scr._cont._type_code)
	scr.code_button.name = "continue_code"
	scr.code_button.hide()
	inner.add_child(scr.code_button)
	var cancel = UI.button(Lang.t("Cancel"), scr._cont._wait_cancel)
	cancel.name = "wait_cancel"
	inner.add_child(cancel)
	scr.wait_host = scr._label("", "DimLabel")
	scr.wait_host.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	inner.add_child(scr.wait_host)


# Rejoins the last game through the one way every route takes: the host is looked up by the game's pair id (its beacon answers with the room's
# current key; the key of the last session is never sent), and when nothing answers the card offers the scan or the code.
func _rejoin() -> void:
	if scr._blocked():
		return
	scr.continue_plan = JoinGame.rejoin_plan(scr.pairing)
	scr.continue_guest = true
	scr._rejoining = true
	CrashLog.note("local game", "rejoin: look for the last game")
	scr._cont._begin_continue()


# The join_only page: the code field at the very top, Scan the QR right under it, then what the code can and cannot find. The Host card and the
# server field stay out of sight (they are built, hidden, because the rest of this screen shares them).
func _build_join_only() -> void:
	scr.cards.hide()
	scr.intro.hide()
	scr.code_box = VBoxContainer.new()
	scr.code_box.add_theme_constant_override("separation", 12)
	scr.main_box.add_child(scr.code_box)
	scr.main_box.move_child(scr.code_box, 0)
	scr.code_box.add_child(UI.capped(UI.label(Lang.t("The game's code"), "HeadingLabel"), scr.TEXT_MAX))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	scr.room_edit = UI.edit(Lang.t("Code"))
	scr.room_edit.max_length = 8
	scr.room_edit.text_changed.connect(func(_t): scr._room_edited())
	scr.room_edit.text_submitted.connect(func(_t): scr._join_typed())
	scr.room_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scr.room_edit.custom_minimum_size.x = 0.0
	row.add_child(scr.room_edit)
	var join = UI.button(Lang.t("Join"), scr._join_typed, "primary")
	join.custom_minimum_size.x = scr.JOIN_MIN
	row.add_child(join)
	scr.code_row = row
	scr.code_box.add_child(UI.capped(row, scr.TEXT_MAX))
	if scr.hotspot:
		scr.code_box.add_child(UI.capped(UI.button(Lang.t("Scan the QR"), scr._scan), scr.TEXT_MAX))
	scr.code_box.add_child(UI.capped(UI.label(Lang.t("On the same home Wi-Fi, the code is enough. If the other phone made a hotspot, scan its QR: the code alone cannot find it."), "DimLabel"), scr.TEXT_MAX))
	scr.join_status = scr._label("", "DimLabel")
	scr.code_box.add_child(scr.join_status)
	scr.kb_spacer = Control.new()
	scr.page_box.add_child(scr.kb_spacer)
	scr.follow_focus = true
	scr.set_process(true)
