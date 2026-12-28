# SPDX-License-Identifier: GPL-3.0-or-later

# Modified games on the lobby (modified_library.gd): taking a picked file, their rows in the library and their dialogs, and starting
# one. A RefCounted controller owned by rom_screen.gd; `shell` is main.gd.

extends RefCounted

const ModifiedLibrary := preload("res://modified_library.gd")
const ModifiedPlay := preload("res://screens/modified_play.gd")
const CrashLog := preload("res://crash_log.gd")
const Lang := preload("res://lang.gd")
const NameStep := preload("res://name_step.gd")
const PlayTime := preload("res://play_time.gd")
const RomLibrary := preload("res://rom_library.gd")
const SavesScreen := preload("res://saves_screen.gd")
const Notices := preload("res://notices.gd")
const Portal := preload("res://portal.gd")
const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")

var shell
var lib: ModifiedLibrary
var _first := "" # the entry whose verdict the first notice waits for
var _waiting := {} # the "cannot play together yet" dialog of an entry being checked: {"sha1", "dialog", "then"}


func _init(main) -> void:
	shell = main
	lib = ModifiedLibrary.new(main.library)
	lib.checked.connect(_on_checked)
	lib.running = _running


func any() -> bool:
	return not lib.list().is_empty()


# A picked ROM the library refused. False when it is not a modification of a supported game: today's message is shown then.
func take_rom(path: String) -> bool:
	var r := lib.import_rom(path, _file_title(path))
	match str(r.get("reason", "")):
		"":
			_added(r)
		"too_large":
			_problem(Lang.t("That file is too large to be a GBA game.") + " " + Lang.t("Choose the file that holds your game."))
		"damaged":
			_problem(Lang.t("That file is damaged or incomplete. Copy it to this device again, then choose it."))
		"save_failed":
			_problem(Lang.t("Could not save the ROM inside the app. Free some space and try again."), false)
		_:
			return false
	return true


# A picked patch that gave no version the app knows. False when it gives no modified game either.
func take_patch(path: String) -> bool:
	var found := lib.patch_candidates(path)
	if found.is_empty():
		return false
	if found.size() == 1:
		_keep_patched(found[0], path)
		return true
	var actions: Array = []
	for i in found.size():
		var c: Dictionary = found[i]
		actions.append({"text": c.base_name, "name": "base_%d" % i, "on": func(): _keep_patched(c, path)})
	actions.append({"text": Lang.t("Cancel"), "cancel": true})
	UI.choice(Lang.t("Which game is this patch for?"), "", actions, {"name": "modified_base", "owner": shell})
	return true


func _keep_patched(c: Dictionary, path: String) -> void:
	var r := lib.keep(c.data, _file_title(path), c.base)
	if r.has("reason"):
		_problem(Lang.t("Could not save the ROM inside the app. Free some space and try again."), false)
		return
	_added(r)


func _file_title(path: String) -> String:
	return shell.roms_ctl._picked_name(path).get_basename()


# `refused`: the file itself is the trouble, so the notice has a door to Help (rom_screen.gd _help_on_file)
func _problem(text: String, refused := true, from_help := false) -> void:
	var actions: Array = [{"text": Lang.t("OK"), "kind": "primary", "cancel": true, "name": "ok"}]
	var opts := {"name": "modified_problem", "owner": shell}
	if refused:
		actions.append({"text": Lang.t("Help"), "name": "help", "on": func(): shell.roms_ctl._help_on_file(func(): _problem(text, true, true))})
	if from_help:
		opts["start"] = "help"
	UI.choice(Lang.t("This file cannot be used"), text, actions, opts)


func _added(r: Dictionary) -> void:
	shell.roms_ctl._fill_roms()
	shell.info_label.text = Lang.t("%s added.") % lib.entry(r.sha1).name
	shell.info_label.show()
	lib.check_later(r.sha1)
	if not lib.is_radical(r.sha1): # that one is said every time: there is something to do about it
		if shell.cfg.get_value("portal", "modified_notice", false) == true:
			_offer_carry(r.sha1)
			return
		shell.cfg.set_value("portal", "modified_notice", true) # said once
		shell.roms_ctl._save_cfg()
	if lib.checking(r.sha1):
		_first = r.sha1 # said when the verdict is in
	else:
		_say_first(r.sha1)


func _say_first(sha1: String) -> void:
	if not lib.exists(sha1): # deleted while its first check ran
		return
	UI.choice(Lang.t("Modified game"), lib.coop_line(sha1),
		[{"text": Lang.t("OK"), "kind": "primary", "cancel": true, "name": "ok", "on": func(): _offer_carry(sha1)}], {"name": "modified_notice", "owner": shell})


func _on_checked(sha1: String) -> void:
	shell.roms_ctl._fill_roms()
	shell.lobby_ctl._refresh_play()
	if _first == sha1:
		_first = ""
		_say_first(sha1)
	var waited := _waiting
	if waited.get("sha1", "") == sha1:
		_waiting = {}
		if is_instance_valid(waited.dialog):
			waited.dialog.dismiss()
		else:
			waited = {}
	shell.games_ctl._resume_join_if_ready() # a join that waited for this file
	if waited.get("sha1", "") == sha1 and waited.then.is_valid():
		waited.then.call()


## A game this device has but cannot play together with: the true reason and what can be done, instead of "You do not have this
## game". While it is still being checked, `then` runs once the answer arrives, unless the dialog was closed by then.
func say_not_together(sha1: String, then := Callable(), cancel := Callable()) -> void:
	lib.check_later(sha1)
	var wait := lib.checking(sha1)
	if wait and _waiting.get("sha1", "") == sha1 and is_instance_valid(_waiting.dialog):
		return
	var close := func():
		if _waiting.get("sha1", "") == sha1: # a second card, of another game being checked, keeps its own wait
			_waiting = {}
		if cancel.is_valid():
			cancel.call()
	var actions: Array = []
	if not wait:
		actions.append({"text": Lang.t("Play alone"), "kind": "primary", "name": "PlayModified", "on": func():
			close.call()
			play(sha1)})
	actions.append({"text": Lang.t("Cancel"), "cancel": true, "on": close})
	var dialog = UI.choice(Lang.t("Modified game"), lib.coop_line(sha1), actions, {"name": "modified_no_coop", "owner": shell})
	if wait:
		_waiting = {"sha1": sha1, "dialog": dialog, "then": then}


## True while a game or a room is open here: no save is put back then
func _running() -> bool:
	return shell.roms_ctl._slot_busy() or shell.screens.entries.any(func(e: Dictionary) -> bool: return is_instance_of(e.screen, ModifiedPlay))


func _say(title: String, body: String, id: String) -> void:
	UI.choice(title, body, [{"text": Lang.t("Close"), "cancel": true}], {"name": id, "owner": shell})


## The copies kept of an entry's saved games, to put one back
func _earlier(sha1: String) -> void:
	var box := VBoxContainer.new()
	var opened: Array = [] # the list dialog, for the rows to close it
	for c: Dictionary in lib.copies(sha1):
		var lines := PackedStringArray()
		for place: Dictionary in c.places:
			var words := PackedStringArray([Lang.t("Save file %d") % place.slot])
			if place.minutes >= 0:
				words.append(PlayTime.text(place.minutes))
			if place.team != "":
				words.append(place.team)
			lines.append(" · ".join(words))
		var row := UI.list_row(SavesScreen.date_text(c.time), "\n".join(lines), func():
			if not opened.is_empty() and is_instance_valid(opened[0]):
				opened[0].dismiss()
			_ask_restore(sha1, c))
		row.name = "Copy_" + str(c.name)
		box.add_child(row)
		SavesScreen.fit_row(row)
	opened.append(UI.choice(Lang.t("Earlier saves"), Lang.t("Copies of your saved games, kept before playing together and before putting one back."),
		[{"text": Lang.t("Cancel"), "cancel": true}], {"content": box, "name": "modified_copies", "owner": shell}))


func _ask_restore(sha1: String, c: Dictionary) -> void:
	if _running():
		_say(Lang.t("Close the game first"), Lang.t("A save cannot be put back while a game or a room is open on this device."), "modified_restore_busy")
		return
	var files := PackedStringArray()
	for place: Dictionary in c.places:
		files.append(Lang.t("Save file %d") % place.slot)
	var body := Lang.t("This replaces %s with the copy from %s. Your saved games of now are kept first, in this same list. Other save files stay as they are.") % [", ".join(files), SavesScreen.date_text(c.time)]
	UI.choice(Lang.t("Put this copy back?"), body, [
		{"text": Lang.t("Restore"), "kind": "primary", "name": "restore_ok", "on": func():
			var why := lib.restore_copy(sha1, c.name)
			shell.roms_ctl._fill_roms()
			_say(Lang.t("Earlier saves"), why if why != "" else Lang.t("Your saved games were put back."), "modified_restored")},
		{"text": Lang.t("Cancel"), "cancel": true}], {"name": "modified_restore", "start": "cancel", "owner": shell})


# The ways to play together are the clean games': the game is chosen, and their own screens take over
func play_together(sha1: String) -> void:
	if lib.on_trial(sha1) and not lib.full_coop(sha1):
		_ask_trial(sha1, play_together)
		return
	shell.roms_ctl._select_rom(sha1)
	shell.roms_ctl._fill_roms()
	shell.play_ctl._play_menu()


func join(sha1: String) -> void:
	if lib.on_trial(sha1) and not lib.full_coop(sha1):
		_ask_trial(sha1, join)
		return
	shell.roms_ctl._select_rom(sha1)
	shell.roms_ctl._fill_roms()
	shell.games_ctl._join_with_code()


# The ordinary games' own list of save files: the library already reads and writes this entry's folder
func save_files(sha1: String) -> void:
	shell.roms_ctl._select_rom(sha1)
	shell.roms_ctl._fill_roms()
	shell.play_ctl._open_slots()


# Asked once per verdict, before a version on trial is played together: what may go wrong, and the copy made before
func _ask_trial(sha1: String, then: Callable) -> void:
	UI.choice(Lang.t("Play it together on trial?"), Lang.t("This version changes how the game works inside, so playing together may freeze or behave oddly, and you could lose what you play. Your saved game is copied before. If something looks wrong at the start, co-op stops on its own."),
		[{"text": Lang.t("Try it"), "kind": "primary", "name": "try", "on": func():
			var why := lib.accept_trial(sha1)
			if why != "":
				_problem(why)
				return
			shell.roms_ctl._fill_roms()
			then.call(sha1)},
		{"text": Lang.t("Play alone"), "name": "alone", "on": func(): play(sha1)},
		{"text": Lang.t("Cancel"), "cancel": true, "name": "cancel"}], {"name": "modified_trial", "owner": shell})


func _offer_carry(sha1: String) -> void:
	var from := lib.carry_candidates(sha1)
	if from.is_empty():
		return
	var other: Dictionary = from[0]
	UI.choice(Lang.t("Copy a saved game?"), Lang.t("Start %s with a copy of the save of %s. The original save stays as it is.") % [lib.entry(sha1).name, other.name],
		[{"text": Lang.t("Copy the save"), "kind": "primary", "name": "copy", "on": func(): _carry(other, sha1)},
		{"text": Lang.t("Start fresh"), "cancel": true, "name": "fresh"}], {"name": "modified_carry", "owner": shell})


func _carry(from: Dictionary, to: String) -> void:
	var why := lib.carry_save(from.sha1, to)
	shell.info_label.text = Lang.t("Saved game carried over from %s.") % from.name if why == "" else why
	shell.info_label.show()


# One row per entry, under the known games: pressing it plays
func fill(box: Control) -> void:
	for e: Dictionary in lib.list():
		box.add_child(_row(e))


func _row(e: Dictionary) -> Button:
	var sha1: String = e.sha1
	lib.check_later(sha1) # none yet, or reached with an older manifest
	var trial := lib.on_trial(sha1)
	var full := lib.full_coop(sha1) or trial
	var actions: Array = []
	if full:
		actions.append({"text": Lang.t("Play together (on trial)") if trial else Lang.t("Play together"), "kind": "primary", "name": "PlayTogether", "on": func(): play_together(sha1)})
		actions.append({"text": Lang.t("Join with a code"), "name": "JoinModified", "on": func(): join(sha1)})
	actions.append({"text": Lang.t("Play alone"), "name": "PlayModified", "on": func(): play(sha1)})
	# the six places are co-op's and the clean games' screen serves them; a game only played alone has one save. What a game played
	# together once keeps in the others stays in reach when a newer check no longer accepts it: it can be exported or deleted there
	if lib.full_coop(sha1) or range(2, RomLibrary.MAX_SLOTS + 1).any(func(n: int) -> bool: return shell.library.slot_has_game(sha1, n)):
		actions.append({"text": Lang.t("Save files"), "name": "OpenSlots", "on": func(): save_files(sha1)})
	actions.append_array([
		{"text": Lang.t("Rename"), "name": "RenameModified", "on": func(): _rename(sha1)},
		{"text": Lang.t("Delete"), "kind": "danger", "name": "DeleteModified", "on": func(): _ask_delete(sha1)},
		{"text": Lang.t("Cancel"), "cancel": true}])
	var menu := func():
		var shown := actions.duplicate()
		if not lib.copies(sha1).is_empty(): # asked when the menu opens: a copy may have been made since the row was built
			shown.insert(shown.size() - 2, {"text": Lang.t("Earlier saves"), "name": "CopiesModified", "on": func(): _earlier(sha1)})
		UI.choice(e.name, "", shown, {"name": "modified_menu", "menu": true, "owner": shell})
	var row := UI.list_row(e.name, lib.coop_line(sha1), menu if full else func(): play(sha1),
		shell.play_ctl._overflow_button(Lang.t("More"), menu))
	row.name = "Mod_" + sha1.left(8)
	row.set_meta("sha1", sha1)
	var thumb := TextureRect.new()
	thumb.name = "cover"
	thumb.custom_minimum_size = Vector2(60, 40)
	thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	thumb.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	thumb.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	thumb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	thumb.texture = UITheme.empty_icon()
	var cover: String = shell.library.cover_path(sha1)
	if FileAccess.file_exists(cover):
		var img := Image.load_from_file(cover)
		if img != null:
			thumb.texture = ImageTexture.create_from_image(img)
			thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	row.get_child(0).add_child(thumb)
	row.get_child(0).move_child(thumb, 0)
	row.custom_minimum_size.y = 56.0
	preload("res://saves_screen.gd").fit_row(row) # the sentence wraps and the row grows
	if not lib.checking(sha1): # added after fit_row, which would wrap the badge's own word letter by letter
		var badge := UI.badge(Lang.t("On trial") if trial else Lang.t("Full co-op") if full else Lang.t("Play alone"), "warning" if trial else "success" if full else "")
		badge.name = "coop_badge"
		var words: Node = row.find_child("title", true, false).get_parent()
		words.add_child(badge)
		words.move_child(badge, 1)
	return row


func _rename(sha1: String) -> void:
	NameStep.rename_dialog(shell, Lang.t("Rename"), str(lib.entry(sha1).get("name", "")), func(text: String):
		if not lib.rename(sha1, text):
			shell.info_label.text = Lang.t("The change could not be saved on this device.")
			shell.info_label.show()
		shell.roms_ctl._fill_roms(),
		{"dialog": "rename_dialog", "field": "rename_field", "save": "RenameSave"})


func _ask_delete(sha1: String) -> void:
	var e := lib.entry(sha1)
	Notices.open("D12", shell, {"name": e.get("name", ""), "hack": str(e.get("base", "")) != ""}, {"delete": func():
		shell.library.forget(shell.cfg, sha1)
		if shell.selected_rom == sha1:
			shell.selected_rom = ""
			shell.roms_ctl._save_cfg()
		lib.delete(sha1)
		shell.roms_ctl._fill_roms()})


## Starts an entry on the plain core. Returns the screen, or null when the game cannot start (a dialog says why).
func play(sha1: String, anyway := false) -> Control:
	if not ClassDB.class_exists("MgbaCore"):
		shell.play_ctl._cannot_play("no_core")
		return null
	var got := lib.image(sha1)
	if got.has("error"):
		_problem(str(got.error))
		return null
	var own := lib.saves(sha1)
	DirAccess.make_dir_recursive_absolute(own.saves_dir)
	if not Portal.can_write(own.saves_dir):
		Notices.open("D53", shell, {}, {"retry": func(): play(sha1, anyway)})
		return null
	if own.save_busy(sha1, 1):
		Notices.open("D53", shell, {"why": "busy"}, {"retry": func(): play(sha1, anyway)})
		return null
	var offer: String = "" if anyway else own.damaged_save_offer(sha1, 1)
	if offer != "":
		shell.play_ctl.ask_damaged_save(own, sha1, 1, offer, false, func(skip: bool): play(sha1, skip))
		return null
	shell.roms_ctl._cancel_cover() # one core at a time
	var kept := own.backup_save(sha1, 1) # mGBA writes the save in place: the last good copy is kept first
	if kept != "":
		CrashLog.note("game", "save backup: " + kept)
	CrashLog.note("game", "load (modified)")
	var screen := ModifiedPlay.new()
	screen.shell = shell
	screen.title = str(lib.entry(sha1).name)
	screen.why = lib.coop_line(sha1)
	screen.cover_file = shell.library.cover_path(sha1)
	if not screen.start(got.data, ProjectSettings.globalize_path(own.save_path(sha1))):
		screen.free()
		_problem(Lang.t("The game could not be started. The file may be damaged: add it again."))
		return null
	shell.lobby.hide()
	shell.backdrop.set_active(false)
	shell.add_child(screen)
	shell.screens.push(screen, screen.back, false, true) # Esc, Android back and the pad's menu button open its menu; B stays the game's
	screen.closed.connect(func():
		screen.queue_free()
		shell.backdrop.set_active(true)
		shell.lobby.show()
		shell.roms_ctl._fill_roms())
	return screen
