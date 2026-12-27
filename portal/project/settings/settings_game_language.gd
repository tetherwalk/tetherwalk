# SPDX-License-Identifier: GPL-3.0-or-later

# The "Game language" card of the My game page (game_language.gd does the work), shown for an original game only: one button per other
# language the library holds, then the confirmation, the choice of save file when several hold a game, and the answer.
extends RefCounted

const Lang := preload("res://lang.gd")
const UI := preload("res://ui.gd")
const GameLanguage := preload("res://game_language.gd")
const SlotStore := preload("res://slot_store.gd")
const SlotScreen := preload("res://slot_screen.gd")


static func fill(scr, box: VBoxContainer) -> void:
	if scr.game_lib == null:
		return
	var info := GameLanguage.options(scr.game_lib, scr.game_sha1)
	if info.is_empty():
		return
	if info.targets.is_empty():
		var quiet := UI.label(Lang.t("Add your own copy of this game in another language to be able to switch."), "DimLabel", true)
		quiet.name = "game_language_one"
		box.add_child(quiet)
		return
	var card := UI.option_box(box)
	var panel: Control = card.get_parent()
	panel.name = "game_language"
	card.add_child(UI.option_name(Lang.t("Game language")))
	card.add_child(UI.label(Lang.t("This game is in %s. Your saved game can go on with your copy in another language.") % info.name, "DimLabel", true))
	var row := HFlowContainer.new()
	card.add_child(row)
	var busy: bool = scr.in_game or scr.game_busy
	for t: Dictionary in info.targets:
		var b := UI.button(Lang.t("Go on in %s") % t.name, func(): _pick(scr, t))
		b.name = "language_%s" % t.sha1.left(8)
		b.disabled = busy
		row.add_child(b)
	if busy:
		var why := UI.label(Lang.t("Leave the game or close the room to change the game language."), "DimLabel", true)
		why.name = "game_language_busy"
		card.add_child(why)
	scr._nav._reg("own_game_language", panel, Lang.t("Game language"), scr.PAGE_MYGAME)


# Which save file: the one whose settings are open, else the only one with a game, else the player says
static func _pick(scr, target: Dictionary) -> void:
	var saved := GameLanguage.saved_slots(scr.game_lib, scr.game_sha1)
	if scr.save_slot > 0:
		saved = saved.filter(func(n: int) -> bool: return n == scr.save_slot)
	if saved.is_empty():
		_say(scr, GameLanguage.error_text("nothing", target.name))
	elif saved.size() == 1:
		_confirm(scr, target, saved[0])
	else:
		var store := SlotStore.new(scr.game_lib)
		var actions: Array = []
		for n: int in saved:
			var rec: Dictionary = store.get_slot(scr.game_sha1, n, scr.cfg)
			var title := str(rec.get("name", ""))
			if title == "":
				title = SlotScreen.title_of(n, str(rec.get("kind", SlotStore.legacy_kind(n))))
			actions.append({"text": title, "kind": "", "name": "language_slot_%d" % n, "on": func(): _confirm(scr, target, n)})
		actions.append({"text": Lang.t("Cancel"), "cancel": true})
		UI.choice(Lang.t("Which save file?"), "", actions, {"name": "language_which", "owner": scr})


static func _confirm(scr, target: Dictionary, slot: int) -> void:
	var lines := PackedStringArray([
		Lang.t("The saved game is copied to your copy in %s. The original stays as it is.") % target.name,
		Lang.t("Checkpoints and autosaves do not come along. Box names and Pokémon names stay as they were."),
		Lang.t("To play together, you both need the same language.")])
	if not target.proven:
		lines.append(Lang.t("This pair of languages has not been tested. The original stays as it is, so you can go back to it."))
	UI.choice(Lang.t("Go on in %s?") % target.name, "\n\n".join(lines), [
		{"text": Lang.t("Copy and switch"), "kind": "primary", "name": "language_yes", "on": func(): _apply(scr, target, slot)},
		{"text": Lang.t("Cancel"), "cancel": true, "name": "language_no"}], {"name": "language_confirm", "owner": scr})


static func _apply(scr, target: Dictionary, slot: int) -> void:
	if scr.in_game or scr.game_busy:
		return
	var r := GameLanguage.apply(scr.game_lib, scr.game_sha1, slot, target.sha1, scr.cfg)
	if r.has("error"):
		_say(scr, GameLanguage.error_text(r.error, target.name))
		return
	# the notice belongs to no screen: main closes Settings and picks the other copy as it shows
	UI.choice(Lang.t("Done"), Lang.t("Your saved game is now on the copy in %s, in save file %d. The original was not touched.") % [target.name, r.slot],
		[{"text": Lang.t("OK"), "kind": "primary", "name": "language_done"}], {"name": "language_switched"})
	scr.game_switched.emit(target.sha1)


static func _say(scr, text: String) -> void:
	UI.choice(Lang.t("Game language"), text, [{"text": Lang.t("OK"), "kind": "primary", "cancel": true}], {"name": "language_problem", "owner": scr})
