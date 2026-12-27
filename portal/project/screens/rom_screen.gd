# SPDX-License-Identifier: GPL-3.0-or-later

# The ROM library on the lobby: picking a ROM or a patch, the ROM cards with their covers, badges and save summaries,
# deleting a game or a ROM, and the dialogs for files that cannot be used.
# A RefCounted controller owned by main.gd (the `*_ctl` members): `shell` is the main Control, and the state it works on is
# read and written as `shell.<member>`.

extends RefCounted

const SpeciesNames := preload("res://species_names.gd")
const BgThemes := preload("res://bg_themes.gd")
const CrashLog := preload("res://crash_log.gd")
const FileGuess := preload("res://file_guess.gd")
const BetaScope := preload("res://beta_scope.gd")
const GameFile := preload("res://game_file.gd")
const Lang := preload("res://lang.gd")
const ModifiedScreen := preload("res://screens/modified_screen.gd")
const Notices := preload("res://notices.gd")
const Portal := preload("res://portal.gd")
const RomCover := preload("res://rom_cover.gd")
const RomLibrary := preload("res://rom_library.gd")
const SavesScreen := preload("res://saves_screen.gd")
const Settings := preload("res://settings.gd")
const SlotStore := preload("res://slot_store.gd")
const UI := preload("res://ui.gd")
const UIScale := preload("res://ui_scale.gd")
const UITheme := preload("res://ui_theme.gd")
const UiPrefs := preload("res://ui_prefs.gd")

var shell # main.gd: owns this controller and holds the state it works on
var modified: ModifiedScreen # games whose content the app does not know: played alone (modified_library.gd)
var _unzip_run := 0 # the unpacking in progress; a newer pick or Cancel makes an older one's answer be thrown away


func _init(main) -> void:
	shell = main
	modified = ModifiedScreen.new(main)


func _label(text: String) -> Label:
	return UI.label(text)

func _button(text: String, on_press: Callable, kind := "") -> Button:
	return UI.button(text, on_press, kind)

func _browse() -> void:
	UI.native_open(shell, "*.gba,*.zip ; " + Lang.t("GBA ROM"), _picked_rom)

# The picked file (a path, or a content:// URI on Android: libmgba opens plain paths only) is copied into the library, so the
# original is never used in place; a file that is not the supported Emerald is refused and nothing is kept.
func _picked_rom(p: String) -> void:
	if GameFile.is_zip(p):
		_open_zip(p, "rom")
	else:
		_take_rom(p, p)

# `p` is what is read (the picked file, or the copy unpacked from the picked zip), `picked` what the player chose
func _take_rom(p: String, picked: String) -> void:
	var r = shell.library.import_file(p)
	if r.has("error"):
		if str(r.get("reason", "")) == "unsupported" and _take_patched(p, picked):
			return
		if str(r.get("reason", "")) != "unsupported" or not modified.take_rom(p):
			_rom_problem(r, p, picked)
		return
	shell.info_label.hide()
	var save = shell.library.save_path(r.sha1)
	var old = "%s/%s.sav" % [shell.library.saves_dir, _picked_name(picked).get_basename()] # saves made before the library were named after the file
	if r.new and not FileAccess.file_exists(save) and FileAccess.file_exists(old) and shell.library.looks_like_save(FileAccess.get_file_as_bytes(old)): # a file that is not a Gen 3 save is never taken for this game's
		DirAccess.copy_absolute(old, save)
	_select_rom(r.sha1)
	_fill_roms()
	if is_instance_valid(shell.setup_screen):
		shell.setup_screen.set_rom(shell.lobby_ctl._setup_rom_name()) # the assistant's ROM step shows the game just added
	shell.games_ctl._resume_join_if_ready()

# A ROM hack brought already patched: false when the file is not the exact game of a hack the app plays
func _take_patched(p: String, picked: String) -> bool:
	var r = shell.hacks.add_image(p, shell.library)
	if r.has("error"):
		_rom_problem(r, p, picked)
	elif not r.is_empty():
		_hack_added(r)
	return not r.is_empty()

# A ROM hack: the player picks the hack's own IPS/UPS/BPS patch; it is applied to the original ROM in memory and the result must
# be a hack the mod knows. Nothing is written unless it is. The hack then has its own card in the library, and its start goes
# through hacks.image() and MgbaCore.load_rom_bytes (_play).
func _browse_patch() -> void:
	UI.native_open(shell, "*.ips,*.ups,*.bps,*.zip ; " + Lang.t("ROM hack patch"), _picked_patch)

# A game a join asks for that is a ROM hack: the player may have it as the original and its patch, or already patched. One picker takes any
# of them, so nobody has to know which button is which.
func _browse_game() -> void:
	UI.native_open(shell, "*.gba,*.ips,*.ups,*.bps,*.zip ; " + Lang.t("GBA ROM"), _picked_game)

func _picked_game(p: String) -> void:
	if GameFile.is_zip(p):
		var got := GameFile.entries(p)
		_open_zip(p, "rom" if got.has("error") or GameFile.candidates(got.entries, "patch").is_empty() else "patch")
	elif FileGuess.of_file(p) == "patch":
		_take_patch(p, p)
	else:
		_take_rom(p, p)

func _picked_patch(p: String) -> void:
	if GameFile.is_zip(p):
		_open_zip(p, "patch")
	else:
		_take_patch(p, p)

func _take_patch(p: String, picked: String) -> void:
	if _take_patched(p, picked): # the game already patched, picked where the patch goes
		return
	var r = shell.hacks.add_patch(shell.library, p)
	if r.has("error"):
		if str(r.get("reason", "")) != "unsupported_hack" or not modified.take_patch(p):
			_patch_problem(r, picked)
		return
	_hack_added(r)

func _hack_added(r: Dictionary) -> void:
	_select_rom(r.sha1)
	_fill_roms()
	shell.info_label.text = Lang.t("%s added.") % r.record.name
	shell.info_label.show()
	if is_instance_valid(shell.setup_screen):
		shell.setup_screen.set_rom(shell.lobby_ctl._setup_rom_name())
	shell.games_ctl._resume_join_if_ready()
	var carry = shell.hacks.carry_candidates(shell.library, r.sha1) # an older version of this hack has a saved game
	if not carry.is_empty():
		Notices.open("D40", shell, {"from": carry[0].name, "to": r.record.name}, {"carry": _carry_save.bind(carry[0], r.sha1)})

func _carry_save(from: Dictionary, to: String) -> void:
	var c = shell.hacks.carry_save(shell.library, from.sha1, to)
	shell.info_label.text = Lang.t("Saved game carried over from %s.") % from.name if c.has("ok") else str(c.error)
	shell.info_label.show()
	_fill_roms()

# A zip is opened here, so that nobody has to extract anything: its only game (or patch) is taken, several are offered as a list
func _open_zip(path: String, want: String) -> void:
	_unzip_run += 1
	var got := GameFile.entries(path)
	if got.has("error"):
		if got.error == "unreadable":
			_refused("D5", {}, {"other": _browse if want == "rom" else _browse_patch})
		else:
			_zip_problem(got.error, want)
		return
	var found := GameFile.candidates(got.entries, want)
	if found.is_empty():
		_zip_problem(GameFile.holds(got.entries), want, GameFile.names(got.entries))
	elif found.size() == 1:
		_unzip(path, found[0], want)
	else:
		_ask_entry(path, found, want)

func _ask_entry(path: String, found: Array, want: String) -> void:
	var box := VBoxContainer.new()
	var title := Lang.t("This zip file holds several games. Which one?") if want == "rom" else Lang.t("This zip file holds several patches. Which one?")
	var dialog := UI.choice(title, "", [{"text": Lang.t("Cancel"), "cancel": true, "name": "cancel"}], {"name": "zip_entries", "owner": shell, "content": box})
	for i in found.size():
		var entry: Dictionary = found[i]
		var b := _button(GameFile.shown_name(entry.name), func():
			dialog.dismiss()
			_unzip(path, entry, want))
		b.name = "entry_%d" % i
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED # a file's name
		b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		box.add_child(b)

# Unpacks on a worker thread (a 16 MB game takes a while on a phone), with Cancel on screen
func _unzip(path: String, entry: Dictionary, want: String) -> void:
	_unzip_run += 1
	var run := _unzip_run
	var ext := GameFile.shown_name(entry.name).get_extension().to_lower()
	if want == "rom":
		ext = "gba"
	# a folder per unpacking: a cancelled one, cleaning up late, cannot take the next one's copy away
	var folder := "user://unzip%s-%d" % [preload("res://seats.gd").tmp_suffix(), run]
	var dest := folder.path_join(GameFile.temp_name(_picked_name(path), ext))
	var wait := UI.choice(Lang.t("Opening the zip file..."), "", [{"text": Lang.t("Cancel"), "cancel": true, "name": "cancel", "on": func(): _unzip_run += 1}],
		{"name": "zip_opening", "owner": shell})
	var wait_id := wait.get_instance_id() # Cancel frees the question before the thread is done
	var task := []
	var done := func(why: String):
		WorkerThreadPool.wait_for_task_completion(task[0])
		if run == _unzip_run:
			if is_instance_id_valid(wait_id):
				instance_from_id(wait_id).dismiss()
			if why == "save_failed":
				Notices.open("D6", shell, {}, {"retry": _unzip.bind(path, entry, want)})
			elif why != "":
				_zip_problem(why, want)
			elif want == "rom":
				_take_rom(dest, path)
			else:
				_take_patch(dest, path)
		DirAccess.remove_absolute(dest)
		DirAccess.remove_absolute(folder)
	task.append(WorkerThreadPool.add_task(func(): done.call_deferred(GameFile.extract(path, entry, dest))))

func _zip_problem(what: String, want: String, names := "") -> void:
	var p := {"why": FileGuess.zip_sentence(what, want, names)}
	if want == "rom":
		_refused("D4", p, {"other": _browse, "list": _show_supported})
	else:
		_refused("D7", p, {"other": _browse_patch})

# The notice of a refused file or patch, with a door to Help's topic about it; Back there brings the notice again, on that button
func _refused(id: String, p: Dictionary, handlers: Dictionary, from_help := false) -> void:
	var with_help := handlers.duplicate()
	with_help["help"] = _help_on_file.bind(func(): _refused(id, p, handlers, true))
	Notices.open(id, shell, p.merged({"start": "help"}) if from_help else p, with_help)

# Help at its topic about refused files, over the lobby or the setup assistant; `back` runs once the page is gone
func _help_on_file(back: Callable) -> void:
	var over: Control = shell.setup_screen if is_instance_valid(shell.setup_screen) else null
	shell.lobby_ctl._show_topic("file", over, back)

func _rom_problem(r: Dictionary, path: String, picked := "") -> void:
	var raw := str(r.get("error", ""))
	match str(r.get("reason", "")):
		"unsupported":
			_refused("D4", {"why": FileGuess.why(path)}, {"other": _browse, "list": _show_supported})
		"save_failed":
			Notices.open("D6", shell, {"details": raw}, {"retry": _picked_rom.bind(path if picked == "" else picked)})
		_:
			_refused("D5", {"details": raw}, {"other": _browse})

func _patch_problem(r: Dictionary, path: String) -> void:
	var raw := str(r.get("error", ""))
	match str(r.get("reason", "")):
		"unreadable":
			_refused("D5", {"details": raw}, {"other": _browse_patch})
		"save_failed":
			Notices.open("D6", shell, {"details": raw}, {"retry": _picked_patch.bind(path)})
		"no_rom":
			_refused("D8", {}, {"add": _browse})
		"other_rom":
			_refused("D9", {}, {"add": _browse, "other": _browse_patch})
		"unsupported_hack":
			_refused("N1", {"text": raw}, {"other": _browse_patch})
		_:
			_refused("D7", {}, {"other": _browse_patch})

func _show_supported() -> void:
	var names := PackedStringArray()
	for r in RomLibrary.offered():
		names.append("%s (%s)" % [r.name, r.code])
	for h in shell.hacks.hacks:
		if h.get("playable", true) and BetaScope.hack_offered(h):
			names.append(Lang.t("%s: the patched game, or its patch added over %s") % [h.name, shell.hacks.base_label(h.base)])
	UI.choice(Lang.t("Supported dumps"), "\n".join(names), [{"text": Lang.t("OK"), "kind": "primary", "cancel": true, "name": "ok"}], {"name": "supported_dumps", "owner": shell})

func _picked_name(p: String) -> String:
	var file := p.uri_decode().get_file() if p.begins_with("content://") else p.get_file()
	return file.get_slice(":", file.get_slice_count(":") - 1)

# The option ids the selected game cannot offer: its record's "lacks" (rom_library.gd, or rom_hacks.gd for a hack's patched image).
# a hack does not offer the FireRed-and-LeafGreen-only rows (Settings.FRLG_ONLY, e.g. `siblings`: the hack has its own intro and
# Settings.unavailable_for already switches them off), so they are a `lacks` row there; the settings page shows it explained, and a hack where it passed
# (Settings.SIBLINGS_OK, Radical Red) offers it.
func _lacks_of(sha1: String) -> Array:
	var rec = shell.library._record_of(sha1)
	var hack := bool(rec.get("hack", false)) # a changed copy of a shipped hack that plays together
	if rec.is_empty():
		for h in shell.hacks.hacks:
			if h.sha1 == sha1:
				rec = h
				hack = true
	var out: Array = rec.get("lacks", []).duplicate()
	if hack:
		for id in Settings.FRLG_ONLY:
			if id == "siblings" and Settings.SIBLINGS_OK.has(str(rec.get("id", ""))):
				continue
			if not out.has(id):
				out.append(id)
	return out

# the first launch of this build gives every game that has saves its slot records, from the cfg sections as they
# are now, before anything edits them (a game with a sidecar already is only read)
func _migrate_slots() -> void:
	var store := _slot_store()
	var seen := {}
	if not DirAccess.dir_exists_absolute(shell.library.saves_dir): # a seat that has not saved yet has no folder: nothing to migrate (and no engine error)
		return
	for f in DirAccess.get_files_at(shell.library.saves_dir):
		if f.ends_with(".sav") and f.length() > 40 and SlotStore.sha_ok(f.substr(0, 40)) and not seen.has(f.substr(0, 40)):
			seen[f.substr(0, 40)] = true
			store.load_store(f.substr(0, 40), shell.cfg)

# the slot store of the library's current folders (cheap: it holds only the library)
func _slot_store() -> SlotStore:
	return SlotStore.new(shell.library)

# The options the selected game shows switched off, with why (settings.gd unavailable_for): none while no game is selected
func _unavailable_of(sha1: String) -> Dictionary:
	var rec = shell.library._record_of(sha1)
	var hack := bool(rec.get("hack", false)) # a changed copy of a shipped hack that plays together
	if rec.is_empty():
		for h in shell.hacks.hacks:
			if h.sha1 == sha1:
				rec = h
				hack = true
	var hack_id := str(rec.get("id", "")) if hack else ""
	shell.settings.scopes = Settings.scope_of(str(rec.get("code", "")), hack_id) # where the explaining texts are looked up
	shell.settings.game_name = str(rec.get("name", rec.get("title", "")))
	shell.settings.rom_game = "" if hack else SpeciesNames.game_of(rec)
	shell.settings.rom_file = "" if hack or sha1 == "" else shell.library.rom_path(sha1)
	return shell.settings.with_slot_limits(Settings.unavailable_for(str(rec.get("code", "")), hack, hack_id))

func _select_rom(sha1: String) -> void:
	shell.selected_rom = sha1
	shell.library.select(shell.cfg, sha1)
	if shell.cfg.has_section_key("portal", "rom"):
		shell.cfg.erase_section_key("portal", "rom") # the old setting held a path outside the app
	_save_cfg()

# One list row per saved ROM and per stored hack: the cover, the real name, a check on the selected one, the save files as the caption
# and an overflow with "Save files" and "Delete". A hack missing its original ROM or its patch says what is missing and cannot be used
# until it is added again (it keeps its Delete). One brought already patched needs only its own file.
func _fill_roms() -> void:
	for c in shell.roms_box.get_children():
		shell.roms_box.remove_child(c)
		c.queue_free()
	_ensure_cover() # before the rows, so the one being made says so
	for r in shell.library.list():
		shell.roms_box.add_child(_rom_row(r.sha1, _rom_name(r), r.cover, _save_summary(r.sha1, true), true, func(): _ask_delete(r.sha1, r.title)))
	for h in shell.hacks.list():
		var st = shell.hacks.status(shell.library, h.sha1)
		var caption := _save_summary(h.sha1, true)
		if st.whole:
			if not st.ok:
				caption = Lang.t("The game could not be started. The file may be damaged: add it again.")
		elif not st.has_base:
			caption = Lang.t("Missing the original ROM: %s") % shell.hacks.base_label(st.base)
		elif not st.has_patch:
			caption = Lang.t("Missing the patch file. Add it again.")
		shell.roms_box.add_child(_rom_row(h.sha1, h.name, shell.library.cover_path(h.sha1) if shell.library.has_cover(h.sha1) else "", caption, st.ok,
			func(): _ask_delete(h.sha1, h.name, st.has_patch)))
	modified.fill(shell.roms_box)
	shell.lobby_ctl._refresh_play()
	_refresh_backdrop()

# "2 save files" / "No save files", then the badge of the hardest game when there is one
func _save_summary(sha1: String, with_badge := false) -> String:
	var n := 0
	for slot in range(1, RomLibrary.MAX_SLOTS + 1):
		if shell.library.slot_has_game(sha1, slot):
			n += 1
	var text := Lang.t("No save files") if n == 0 else (Lang.t("1 save file") if n == 1 else Lang.t("%d save files") % n)
	if with_badge and cover_badge_text(sha1) != "":
		text += " · " + cover_badge_text(sha1)
	return text

func cover_badge_text(sha1: String) -> String:
	var b := _cover_badge(sha1)
	return RomCover.badge_text(b) if b != "" else ""

# A library row: the thumbnail, name, caption and, at the end, the check of the selected game and the overflow. Pressing the row selects
# the game (usable false: nothing to select).
func _rom_row(sha1: String, rom_title: String, cover_file: String, caption: String, usable: bool, on_delete: Callable) -> Button:
	var on: bool = sha1 == shell.selected_rom
	var trailing := HBoxContainer.new()
	trailing.add_theme_constant_override("separation", 4)
	var mark: Control = null
	if on:
		mark = UI.badge(Lang.t("Selected"), "success")
		trailing.add_child(mark)
	var actions: Array = []
	if usable:
		actions.append({"text": Lang.t("Save files"), "name": "OpenSlots", "on": func():
			if sha1 != shell.selected_rom:
				_select_rom(sha1)
				_fill_roms()
			shell.play_ctl._open_slots()})
	actions.append({"text": Lang.t("Delete"), "kind": "danger", "name": "DeleteRom", "on": on_delete})
	actions.append({"text": Lang.t("Cancel"), "cancel": true})
	trailing.add_child(shell.play_ctl._overflow_button(Lang.t("More"), func(): UI.choice(rom_title, "", actions, {"name": "rom_menu", "menu": true})))
	var row := UI.list_row(rom_title, caption, func():
		if usable and sha1 != shell.selected_rom:
			_select_rom(sha1)
			_fill_roms(), trailing)
	row.name = "Rom_" + sha1.left(8)
	row.set_meta("sha1", sha1)
	if mark != null: # on a phone the badge left the name some 70 units ("POKEMO"): there the mark goes at the end of the caption line
		var line: Label = row.find_child("caption", true, false)
		UI.on_class(row, func(cls: Dictionary):
			var narrow: bool = cls.width == UIScale.COMPACT
			mark.visible = not narrow
			if line != null:
				line.text = (caption + " · " + Lang.t("Selected")) if narrow and caption != "" else caption)
	var thumb := TextureRect.new()
	thumb.name = "cover"
	thumb.custom_minimum_size = Vector2(60, 40) # the cover is 240x160: a quarter, so its pixels stay square
	thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	thumb.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	thumb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	thumb.texture = UITheme.empty_icon()
	thumb.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	if cover_file != "":
		var img := Image.load_from_file(cover_file)
		if img != null:
			thumb.texture = ImageTexture.create_from_image(img)
			thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	row.get_child(0).add_child(thumb)
	row.get_child(0).move_child(thumb, 0)
	row.custom_minimum_size.y = 56.0
	SavesScreen.fit_row(row) # a name or a caption longer than the row wraps and the row grows: on a phone "2 save files · Selected" in Spanish was cut before the mark
	return row

# The lobby's background shows the selected ROM's cover (made from the player's own ROM), or the original pattern when there is none.
# What a library row calls its game: the known dump's name (no cartridge code beside it), else the header's title and code
func _rom_name(r: Dictionary) -> String:
	var known: String = r.record.get("name", "")
	return known if known != "" else "%s (%s)" % [r.title, r.code]

func _refresh_backdrop() -> void:
	if shell.backdrop != null:
		shell.backdrop.set_theme_id(_backdrop_theme())

# The pixel-art look the background wears: the chosen game's (a hack takes its base game's look, Radical Red has its own); the
# brand's own when no game is chosen or the ROM is not one the portal knows (bg_themes.gd).
func _backdrop_theme() -> String:
	if shell.selected_rom == "":
		return BgThemes.DEFAULT
	for h in shell.hacks.hacks:
		if h.sha1 == shell.selected_rom:
			return BgThemes.for_game(str(h.code), str(h.id))
	return BgThemes.for_game(str(shell.library._record_of(shell.selected_rom).get("code", "")))

func _slot_lines(sha1: String, title := "") -> Array:
	var out: Array = []
	var records := {} # slot -> true for the slots that have a record, from one read of the store
	for r: Dictionary in _slot_store().list(sha1, shell.cfg):
		if r.configured:
			records[int(r.slot)] = true
	for slot in range(1, RomLibrary.MAX_SLOTS + 1):
		var has_game = shell.library.slot_has_game(sha1, slot)
		if slot > RomLibrary.SLOT_ALONE and not has_game and not records.has(slot):
			continue # an empty place 3 to 6 is not listed
		var kind = str(_slot_store().get_slot(sha1, slot, shell.cfg).get("kind", SlotStore.legacy_kind(slot))) # the record's kind; a place with no record keeps its old label
		var l: Array = [_save_text(shell.library.save_info(sha1, slot), slot, kind), "DimLabel"]
		if slot > RomLibrary.SLOT_ALONE:
			l[0] = Lang.t("Game %d") % slot + " · " + l[0]
		if has_game and _slot_badge(sha1, slot) != "":
			l[0] += " · " + RomCover.badge_text(_slot_badge(sha1, slot))
		if has_game:
			l.append(_ask_delete_slot.bind(sha1, slot, title))
			l.append(slot)
		out.append(l)
	return out

func _ask_delete_slot(sha1: String, slot: int, title: String) -> void:
	if _slot_busy():
		Notices.open("D43", shell)
		return
	var kind = str(_slot_store().get_slot(sha1, slot, shell.cfg).get("kind", SlotStore.legacy_kind(slot)))
	Notices.open("D42", shell, {"slot": slot, "kind": kind, "name": title}, {"delete": func(): delete_slot_game(sha1, slot)})

# A game runs, or this device's Local relay holds a room
func _slot_busy() -> bool:
	# a room reserved for a partner who has not joined (hosting) holds no game: only a room somebody sits in is busy
	return shell.core != null or (shell.relay != null and shell.relay.rooms.values().any(func(r: Dictionary) -> bool: return not r.get("seats", [true]).all(func(x) -> bool: return x == null)))

# Deletes that slot's game (rom_library.gd delete_slot_game) and redraws the cards. "" when done, else why.
func delete_slot_game(sha1: String, slot: int) -> String:
	if _slot_busy():
		return "busy"
	var why = shell.library.delete_slot_game(sha1, slot)
	if why != "":
		CrashLog.note("game", "delete slot %d failed: %s" % [slot, why])
	else:
		CrashLog.note("game", "slot %d game deleted" % slot)
	_fill_roms()
	return why

# The badge the game being played says it holds (status x.run.badge), kept per ROM and slot for the library card (rom_cover.gd)
func _keep_run_badge(st: Dictionary) -> void:
	if shell.core == null or shell.selected_rom == "":
		return
	var x: Variant = st.get("x")
	var key = RomCover.badge_key(shell.selected_rom, int(shell.cfg.get_value("portal", "last_slot", RomLibrary.SLOT_TOGETHER)))
	var badge := str(x.run.get("badge", "")) if x is Dictionary and x.get("run") is Dictionary else "" # no run view: not an Extreme run
	if str(shell.cfg.get_value(RomCover.BADGE_SECTION, key, "")) == badge:
		return
	if badge == "":
		shell.cfg.erase_section_key(RomCover.BADGE_SECTION, key)
	else:
		shell.cfg.set_value(RomCover.BADGE_SECTION, key, badge)
	_save_cfg()

# The badge for the cover: among the games present (any place, either kind) that have one, the game started last; with no start recorded
# (older games), the lowest place
func _cover_badge(sha1: String) -> String:
	var found: Array = []
	for n in range(1, RomLibrary.MAX_SLOTS + 1):
		if shell.library.slot_has_game(sha1, n) and _slot_badge(sha1, n) != "":
			found.append(n)
	if found.size() <= 1: # nothing to choose between: the store is not read
		return _slot_badge(sha1, int(found[0])) if found.size() == 1 else ""
	var best := int(found[0])
	var top := -1
	for r: Dictionary in _slot_store().list(sha1, shell.cfg):
		if found.has(int(r.slot)) and int(r.played) > top:
			top = int(r.played)
			best = int(r.slot)
	return _slot_badge(sha1, best)

# The badge of the slot (the library card's line), "" for none
func _slot_badge(sha1: String, slot: int) -> String:
	return str(shell.cfg.get_value(RomCover.BADGE_SECTION, RomCover.badge_key(sha1, slot), ""))

func _save_text(info: Dictionary, slot := 1, kind := "") -> String:
	var own := (kind == SlotStore.KIND_ALONE) if kind != "" else slot == 2
	if not info.saved:
		return Lang.t("Alone: empty") if own else Lang.t("Together: empty")
	var when := UiPrefs.format_date(int(info.time))
	if own:
		return Lang.t("Alone: saved game (%s)") % when
	return Lang.t("Together: saved game (%s)") % when

# Starts the cover of the first ROM that has none (one job at a time; a ROM the core cannot load is not retried).
func _ensure_cover() -> void:
	if shell.cover_job != null or not ClassDB.class_exists("MgbaCore") or shell.core != null:
		return
	for r in shell.library.list():
		if r.cover == "" and not shell.cover_failed.has(r.sha1):
			var job := RomCover.new()
			shell.add_child(job)
			if job.start(shell.library, r.sha1):
				shell.cover_job = job
				job.finished.connect(_on_cover_done)
			else:
				shell.cover_failed[r.sha1] = true
				job.queue_free()
				continue
			return
	_ensure_hack_cover()

# The same for the first stored hack with both pieces and no cover: its cover comes from the patched image, held in memory for the job.
func _ensure_hack_cover() -> void:
	if shell.cover_job != null or not ClassDB.class_exists("MgbaCore") or shell.core != null:
		return
	for h in shell.hacks.list():
		if shell.library.has_cover(h.sha1) or shell.cover_failed.has(h.sha1) or not shell.hacks.status(shell.library, h.sha1).ok:
			continue
		var built = shell.hacks.image(shell.library, h.sha1)
		var job := RomCover.new()
		shell.add_child(job)
		if not built.has("error") and job.start_image(shell.library, h.sha1, built.data):
			shell.cover_job = job
			job.finished.connect(_on_cover_done)
			return
		shell.cover_failed[h.sha1] = true
		job.queue_free()

func _on_cover_done(sha1: String, ok: bool) -> void:
	if not ok:
		shell.cover_failed[sha1] = true
	shell.cover_job.queue_free()
	shell.cover_job = null
	if is_instance_valid(shell.roms_box) and shell.roms_box.is_inside_tree():
		_fill_roms()

func _cancel_cover() -> void:
	if shell.cover_job != null:
		shell.cover_job.cancel()
		shell.cover_job.queue_free()
		shell.cover_job = null

func _ask_delete(sha1: String, title: String, hack := false) -> void:
	Notices.open("D12", shell, {"name": title, "hack": hack}, {"delete": func(): _delete_rom(sha1)})

func _delete_rom(sha1: String) -> void:
	if shell.cover_job != null and shell.cover_job.sha1 == sha1:
		_cancel_cover()
	if shell.hacks.exists(sha1): # a hack: its index and patch copy go, the original ROM and the save stay
		shell.hacks.delete(sha1)
		DirAccess.remove_absolute(shell.library.cover_path(sha1))
	else:
		shell.library.delete(sha1)
	shell.library.forget(shell.cfg, sha1)
	if shell.selected_rom == sha1:
		shell.selected_rom = ""
	_save_cfg()
	_fill_roms()

func _save_cfg() -> void:
	shell.friends.save_to(shell.cfg)
	shell.settings.save_to(shell.cfg)
	shell.touch_prefs.save_to(shell.cfg)
	shell.partner_prefs.save_to(shell.cfg)
	shell.overlay_prefs.save_to(shell.cfg)
	shell.extras_prefs.save_to(shell.cfg)
	shell.sound_prefs.save_to(shell.cfg)
	shell.cfg.set_value("achievements", "on", shell.ach_on)
	Portal.save_cfg(shell.cfg, shell.config_path) # atomic: a crash never leaves it half-written
