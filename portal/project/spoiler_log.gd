# SPDX-License-Identifier: GPL-3.0-or-later

## The randomizer's spoiler log screen: the text lib/randomizer.lua M.log builds from the
## rules in force, the same for both players. It opens over Settings from the "Spoiler log" button, which shows only while the client
## hands the portal a log (view.rnd_log). The warning comes first and the log is not even in the scene until the player confirms: a
## screen opened by mistake, or left open on a stream, shows nothing.
extends ColorRect

const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")
const Lang := preload("res://lang.gd")

signal closed

var text := ""               # the log; kept here, never drawn before confirmed
var confirmed := false
var box: VBoxContainer       # the page, rebuilt when the warning is answered
var log_view: TextEdit       # null until the player has confirmed


func setup(log_text: String) -> void:
	text = log_text
	UITheme.ground(self)
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var p := UI.page(900, 8)
	add_child(p[0])
	box = p[1]
	_warning()


func _clear() -> void:
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()
	log_view = null


func _head() -> void:
	var back := UI.button(Lang.t("Back"), func(): closed.emit())
	back.name = "spoiler_back"
	box.add_child(UI.sub_header(back, UI.label(Lang.t("Spoiler log"), "TitleLabel", false)))


func _warning() -> void:
	_clear()
	confirmed = false
	_head()
	var card := UI.card(Lang.t("Read this first"))
	card[0].name = "spoiler_warning"
	var cap := HBoxContainer.new() # one caption; the long explanation sits behind the ⓘ
	var cl := UI.label(Lang.t("Reading the log spoils the game."), "CaptionLabel")
	cl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cap.add_child(cl)
	cap.add_child(UI.info_button(Lang.t("Spoiler log"), Lang.t("The log lists what the randomizer did to this game: the starters, the wild Pokémon, the trainers' parties, the trades, the types and the evolutions. Reading it spoils the game's surprises, and the same text is the one your partner can read.")))
	card[1].add_child(cap)
	var show := UI.button(Lang.t("Show the log"), _confirm, "danger")
	show.name = "spoiler_show"
	card[1].add_child(show)
	box.add_child(card[0])


func _confirm() -> void:
	confirmed = true
	_clear()
	_head()
	var copy := UI.copies(UI.button(Lang.t("Copy the log"), func(): pass), func(): return text)
	copy.name = "spoiler_copy"
	box.add_child(copy)
	log_view = TextEdit.new() # read-only but selectable
	log_view.name = "spoiler_text"
	UI.speak(log_view, Lang.t("Spoiler log"))
	log_view.editable = false
	log_view.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY # a table of twelve species is one long line
	log_view.custom_minimum_size.y = 520
	log_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	log_view.text = text
	box.add_child(log_view)
