# SPDX-License-Identifier: GPL-3.0-or-later

extends ColorRect
## The naming step of a co-op game's first start. The host names the game and the partner; a guest joining a pair it has no save file for names only
## the partner, and sees the host's game name, read-only. Neither can be skipped or left empty: the button stays disabled and the line under the
## fields says why (slot_store.gd name_problem is the one set of rules). `done(game, partner)` carries the cleaned names; `back` leaves the step.

const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")
const Lang := preload("res://lang.gd")
const SlotStore := preload("res://slot_store.gd")

signal done(game_name: String, partner: String)
signal back

var is_host := true # the host edits the game name; a guest sees it as the host named it
var game_edit: LineEdit
var partner_edit: LineEdit
var hint: Label
var save: Button
var _game_shown := "" # a guest's read-only game name


## `game`: the suggestion (host) or the host's game name (guest); `partner`: the suggestion for the partner's name (the other player's profile
## name when it is known)
func setup(p_host: bool, game: String, partner: String) -> void:
	is_host = p_host
	UITheme.ground(self)
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var p := UI.page(720, 8)
	add_child(p[0])
	var box: VBoxContainer = p[1]
	var back_button := UI.button(Lang.t("Back"), func(): back.emit())
	back_button.name = "ns_back"
	box.add_child(UI.sub_header(back_button, UI.label(Lang.t("Name your game") if is_host else Lang.t("Name your partner"), "TitleLabel", false)))
	var intro := UI.label(Lang.t("Both names are needed before the game starts. You can change them later.") if is_host
		else Lang.t("The host named this game. Say who you are playing with."), "DimLabel")
	intro.name = "ns_intro"
	box.add_child(intro)
	box.add_child(UI.label(Lang.t("Game name"), "HeadingLabel"))
	if is_host:
		game_edit = UI.edit("", SlotStore.clean_name(game))
		game_edit.name = "ns_game"
		UI.speak(game_edit, Lang.t("Game name"))
		game_edit.max_length = SlotStore.NAME_MAX * 2 # a longer paste is told it is too long instead of being cut silently
		game_edit.text_changed.connect(func(_t: String): _refresh())
		box.add_child(game_edit)
	else:
		_game_shown = SlotStore.clean_name(game)
		var shown := UI.label(_game_shown, "BodyLabel")
		shown.name = "ns_game_shown"
		box.add_child(shown)
	box.add_child(UI.label(Lang.t("Partner's name"), "HeadingLabel"))
	partner_edit = UI.edit("", SlotStore.clean_name(partner))
	partner_edit.name = "ns_partner"
	UI.speak(partner_edit, Lang.t("Partner's name"))
	partner_edit.max_length = SlotStore.NAME_MAX * 2
	partner_edit.text_changed.connect(func(_t: String): _refresh())
	box.add_child(partner_edit)
	hint = UI.label("", "DimLabel")
	hint.name = "ns_hint"
	box.add_child(hint)
	save = UI.button(Lang.t("Start") if is_host else Lang.t("Join"), _save, "primary")
	save.name = "ns_save"
	box.add_child(save)
	_refresh()
	tree_entered.connect(func(): _take_focus.call_deferred(), CONNECT_ONE_SHOT)


# A pad or a keyboard was on the screen underneath (its button still has the focus): it moves to what this step asks for
func _take_focus() -> void:
	if is_inside_tree() and get_viewport().gui_get_focus_owner() != null:
		(partner_edit if save.disabled else save).grab_focus()


## The sentence that says why the names cannot be saved yet, "" when they can
func problem_text() -> String:
	if is_host:
		var g := SlotStore.name_problem(game_edit.text)
		if g != "":
			return Lang.t("Game name: %s") % SlotStore.name_problem_text(g)
	var w := SlotStore.name_problem(partner_edit.text)
	if w != "":
		return Lang.t("Partner's name: %s") % SlotStore.name_problem_text(w)
	return ""


func _refresh() -> void:
	var why := problem_text()
	hint.text = why
	save.disabled = why != ""


func _save() -> void:
	if problem_text() != "":
		return
	done.emit(SlotStore.clean_name(game_edit.text) if is_host else _game_shown, SlotStore.clean_name(partner_edit.text))


## A "Rename" dialog under the same rules: a field and, under it, the reason Save is disabled. `on_save` is called with the field's text once the
## name is valid. `names`: {dialog, field, save} node names for the checks. Returns the dialog.
static func rename_dialog(owner: Node, title: String, current: String, on_save: Callable, names := {}) -> Control:
	var col := VBoxContainer.new()
	var field := UI.edit("", current)
	field.name = str(names.get("field", "rename_field"))
	field.max_length = SlotStore.NAME_MAX * 2
	UI.speak(field, title)
	col.add_child(field)
	var why := UI.label("", "DimLabel")
	why.name = "rename_why"
	col.add_child(why)
	var dialog := UI.choice(title, "", [
		{"text": Lang.t("Save"), "kind": "primary", "name": str(names.get("save", "rename_save")), "on": func(): on_save.call(field.text)},
		{"text": Lang.t("Cancel"), "cancel": true}], {"name": str(names.get("dialog", "rename_dialog")), "content": col, "owner": owner})
	var save: Button = dialog.get("buttons")[0]
	var refresh := func(_t := ""):
		var problem := SlotStore.name_problem(field.text)
		why.text = SlotStore.name_problem_text(problem)
		save.disabled = problem != ""
	field.text_changed.connect(refresh)
	refresh.call()
	return dialog
