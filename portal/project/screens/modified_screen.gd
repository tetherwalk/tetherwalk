# SPDX-License-Identifier: GPL-3.0-or-later

# Modified games on the lobby (modified_library.gd): taking a picked file, their rows in the library and their dialogs, and starting
# one. A RefCounted controller owned by rom_screen.gd; `shell` is main.gd.

extends RefCounted

const ModifiedLibrary := preload("res://modified_library.gd")
const ModifiedPlay := preload("res://screens/modified_play.gd")
const CrashLog := preload("res://crash_log.gd")
const Lang := preload("res://lang.gd")
const NameStep := preload("res://name_step.gd")
const Notices := preload("res://notices.gd")
const Portal := preload("res://portal.gd")
const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")

var shell
var lib: ModifiedLibrary
var _first := "" # the entry whose verdict the first notice waits for


func _init(main) -> void:
	shell = main
	lib = ModifiedLibrary.new(main.library)
	lib.checked.connect(_on_checked)


func any() -> bool:
	return not lib.list().is_empty()


# A picked ROM the library refused. False when it is not a modification of a supported game: today's message is shown then.
func take_rom(path: String) -> bool:
	var r := lib.import_rom(path, _file_title(path))
	match str(r.get("reason", "")):
		"":
			_added(r)
		"too_large":
			_problem(Lang.t("That file is too large to be a GBA game."))
		"damaged":
			_problem(Lang.t("That file is damaged or incomplete."))
		"save_failed":
			_problem(Lang.t("Could not save the ROM inside the app."))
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
		_problem(Lang.t("Could not save the ROM inside the app."))
		return
	_added(r)


func _file_title(path: String) -> String:
	return shell.roms_ctl._picked_name(path).get_basename()


func _problem(text: String) -> void:
	UI.choice(Lang.t("This file cannot be used"), text, [{"text": Lang.t("OK"), "kind": "primary", "cancel": true, "name": "ok"}], {"name": "modified_problem", "owner": shell})


func _added(r: Dictionary) -> void:
	shell.roms_ctl._fill_roms()
	shell.info_label.text = Lang.t("%s added.") % lib.entry(r.sha1).name
	shell.info_label.show()
	lib.check_later(r.sha1)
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
	UI.choice(Lang.t("Modified game"), lib.coop_line(sha1),
		[{"text": Lang.t("OK"), "kind": "primary", "cancel": true, "name": "ok", "on": func(): _offer_carry(sha1)}], {"name": "modified_notice", "owner": shell})


func _on_checked(sha1: String) -> void:
	shell.roms_ctl._fill_roms()
	shell.lobby_ctl._refresh_play()
	if _first == sha1:
		_first = ""
		_say_first(sha1)
	shell.games_ctl._resume_join_if_ready() # a join that waited for this file


# The ways to play together are the clean games': the game is chosen, and their own screens take over
func play_together(sha1: String) -> void:
	shell.roms_ctl._select_rom(sha1)
	shell.roms_ctl._fill_roms()
	shell.play_ctl._play_menu()


func join(sha1: String) -> void:
	shell.roms_ctl._select_rom(sha1)
	shell.roms_ctl._fill_roms()
	shell.games_ctl._join_with_code()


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
	var full := lib.full_coop(sha1)
	var actions: Array = []
	if full:
		actions.append({"text": Lang.t("Play together"), "kind": "primary", "name": "PlayTogether", "on": func(): play_together(sha1)})
		actions.append({"text": Lang.t("Join with a code"), "name": "JoinModified", "on": func(): join(sha1)})
	actions.append_array([
		{"text": Lang.t("Play alone"), "name": "PlayModified", "on": func(): play(sha1)},
		{"text": Lang.t("Rename"), "name": "RenameModified", "on": func(): _rename(sha1)},
		{"text": Lang.t("Delete"), "kind": "danger", "name": "DeleteModified", "on": func(): _ask_delete(sha1)},
		{"text": Lang.t("Cancel"), "cancel": true}])
	var menu := func(): UI.choice(e.name, "", actions, {"name": "modified_menu", "menu": true, "owner": shell})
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
		var badge := UI.badge(Lang.t("Full co-op") if full else Lang.t("Play alone"), "success" if full else "")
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
		_problem(Lang.t("The game could not be started. The file may be damaged."))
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
