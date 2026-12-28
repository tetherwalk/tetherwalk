# SPDX-License-Identifier: GPL-3.0-or-later

# Modified games, run by portal/modified.test.mjs: what is taken and what is refused, the entry, its own save folder, patches, and the
# play screen on the plain core. No ROM and no save of any game: the images are built here (a valid GBA header around a few
# instructions that paint the screen), the "originals" are two of those, listed for this run in place of the real records.
# Prints "MODS name=ok|FAIL detail" and "MODS done failed=N".
extends SceneTree

const Portal := preload("res://portal.gd")
const RomLibrary := preload("res://rom_library.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")
const BetaScope := preload("res://beta_scope.gd")
const Lang := preload("res://lang.gd")
const ModCheck := preload("res://mod_check.gd")
const JoinGame := preload("res://join_game.gd")
const BuildInfo := preload("res://build_info.gd")

const BASE := "user://check_modified"

var failed := 0
var main
var mods
var checks := [0] # how often the stand-in check ran


# Stands in for mod_check.gd on these images: byte 0x1002 names the level
func judged(data: PackedByteArray) -> Dictionary:
	checks[0] += 1
	var level: String = ["C", "A", "B", "C", "S", "R"][data[0x1002]]
	return {"level": level, "why": "no_room" if level == "S" else "engine"}


func settle() -> void:
	for i in 600:
		await process_frame
		if mods.list().all(func(e): return not mods.checking(e.sha1)):
			break
	await frames(3)


func levelled(level: int) -> PackedByteArray:
	var b := rom("BPEE", 20 + level)
	b[0x1002] = level
	return b


func row_of(sha1: String) -> Control:
	for r in rows():
		if r.name == "Mod_" + sha1.left(8):
			return r
	return null


func badge_of(sha1: String) -> String:
	var row := row_of(sha1)
	var b: Node = null if row == null else row.find_child("coop_badge", true, false)
	var labels: Array = [] if b == null else b.find_children("*", "Label", true, false)
	return "" if labels.is_empty() else str(labels[0].text)


# The clean game's record id the client of the running game was given
func base_seen() -> String:
	if main.core == null:
		return "no core"
	main.core.take_logs()
	main.core.run_lua("console:log('BASE=' .. tostring(COOP_ROM_BASE))")
	for line in main.core.take_logs():
		if str(line).contains("BASE="):
			return str(line).get_slice("BASE=", 1).strip_edges()
	return "not said"


func start(sha1: String) -> void:
	main.selected_rom = sha1
	main.play_ctl._play("", "127.0.0.1:1", true, true)
	await frames(10)


func leave() -> void:
	main.flow_ctl._quit_to_lobby()
	await frames(5)
	await close_dialogs()


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("MODS %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func rom(code: String, seed: int, size := RomLibrary.SIZE) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(size)
	b.encode_u32(0, 0xEA00002E) # b 0xC0
	for i in 12:
		b[0xA0 + i] = "HOMEBREW    ".unicode_at(i)
	for i in 4:
		b[0xAC + i] = code.unicode_at(i)
	b[0xB2] = 0x96
	var prog := [0xE3A00301, 0xE3A01B01, 0xE2811003, 0xE1C010B0, 0xEAFFFFFE] # mode 3, BG2 on, loop
	for i in prog.size():
		b.encode_u32(0xC0 + i * 4, prog[i])
	b[0x1000] = seed
	return b


func write(name: String, data: PackedByteArray) -> String:
	var path := BASE + "/pick/" + name
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(data)
	f.close()
	return path


func ips(at: int, value: int) -> PackedByteArray:
	var p := "PATCH".to_ascii_buffer()
	p.append_array(PackedByteArray([(at >> 16) & 0xFF, (at >> 8) & 0xFF, at & 0xFF, 0, 1, value]))
	p.append_array("EOF".to_ascii_buffer())
	return p


# Every file under a folder with its hash: "nothing left behind" and "saves never cross" compare these
func tree(dir: String) -> Dictionary:
	var out := {}
	if not DirAccess.dir_exists_absolute(dir):
		return out
	for f in DirAccess.get_files_at(dir):
		out[dir + "/" + f] = FileAccess.get_md5(dir + "/" + f)
	for d in DirAccess.get_directories_at(dir):
		out.merge(tree(dir + "/" + d))
	return out


func app_files() -> Dictionary:
	var out := tree(BASE + "/roms")
	for d in ["mods", "saves", "backups"]:
		out.merge(tree(BASE + "/" + d))
	return out


func wipe(dir: String) -> void:
	for f in tree(dir):
		DirAccess.remove_absolute(f)


func dialog_name() -> String:
	var d := ChoiceDialog.current(main.get_window())
	return "" if d == null else str(d.name)


func press(button: String) -> bool:
	var d := ChoiceDialog.current(main.get_window())
	var b: Node = null if d == null else d.find_child(button, true, false)
	if b == null:
		return false
	b.pressed.emit()
	return true


func close_dialogs() -> void:
	for i in 6:
		var d := ChoiceDialog.current(main.get_window())
		if d == null:
			return
		if not press("ok") and not press("fresh"):
			d.queue_free()
		await process_frame
		await process_frame


func frames(n: int) -> void:
	for i in n:
		await process_frame


func rows() -> Array:
	return main.roms_box.get_children().filter(func(c): return str(c.name).begins_with("Mod_") and not c.is_queued_for_deletion())


func _initialize() -> void:
	OS.set_environment("COOP_PORTAL_ROMS", BASE + "/roms")
	wipe(BASE)
	BetaScope.active = false
	var seed_cfg := ConfigFile.new()
	Lang.save_to(seed_cfg, "en")
	Portal.save_cfg(seed_cfg, OS.get_environment("COOP_PORTAL_CFG"))
	Lang.set_code("en")
	await frames(3)
	if not ClassDB.class_exists("MgbaCore"):
		print("MODS no_extension")
		quit(2)
		return
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await frames(5)
	main.library.dir = BASE + "/roms"
	main.library.saves_dir = BASE + "/saves"
	main.library.backups_dir = BASE + "/backups"
	mods = main.roms_ctl.modified.lib
	mods.checker = judged

	var base_a := rom("BPEE", 1)
	var base_b := rom("BPEE", 2)
	var records := [
		{"code": "BPEE", "revision": 0, "sha1": RomLibrary.sha1_of(base_a), "name": "Original A"},
		{"code": "BPEE", "revision": 0, "sha1": RomLibrary.sha1_of(base_b), "name": "Original B"}]
	mods.offered = records
	main.hacks.bases = records
	main.library.validator = func(d): return "" if records.any(func(r): return r.sha1 == RomLibrary.sha1_of(d)) else "not one of these"

	# a known ROM takes today's path: the library holds it, no modified entry, no notice
	main.roms_ctl._picked_rom(write("a.gba", base_a))
	await frames(3)
	var sha_a: String = records[0].sha1
	ok("known_in_library", main.library.list().any(func(e): return e.sha1 == sha_a) and main.selected_rom == sha_a)
	ok("known_not_modified", mods.list().is_empty() and rows().is_empty() and dialog_name() == "")
	ok("real_hashes_known", mods._known(RomLibrary.SUPPORTED[0].sha1) and mods._known(mods.RomHacks.HACKS[0].sha1))
	await close_dialogs()
	var known_save := FileAccess.open(main.library.save_path(sha_a, 1), FileAccess.WRITE) if DirAccess.make_dir_recursive_absolute(BASE + "/saves") == OK else null
	known_save.store_string("the known game's save")
	known_save.close()

	# refusals leave nothing
	var huge := rom("BPEE", 3, mods.MAX_ROM + 4)
	var no_header := rom("BPEE", 4)
	no_header[0xB2] = 0
	var cases := {
		"other_cartridge": rom("ZZZZ", 5), "cut_short": rom("BPEE", 6, 5000), "bad_header": no_header, "huge": huge, "not_a_rom": "hello".to_ascii_buffer()}
	var before := app_files()
	for k in cases:
		main.roms_ctl._picked_rom(write(k + ".gba", cases[k]))
		await frames(3)
		ok("refused_" + k, app_files() == before and dialog_name() != "", "dialog=%s" % dialog_name())
		ok("refused_" + k + "_dialog", (dialog_name() == "modified_problem") == (k in ["cut_short", "bad_header", "huge"]), dialog_name())
		await close_dialogs()

	# an unknown one: an entry, the notice once
	var mod1 := rom("BPEE", 7)
	var sha1 := RomLibrary.sha1_of(mod1)
	var source := write("My Version.gba", mod1)
	main.roms_ctl._picked_rom(source)
	await settle()
	ok("added", mods.exists(sha1) and mods.entry(sha1).name == "My Version" and rows().size() == 1)
	ok("source_untouched", FileAccess.get_md5(source) == FileAccess.get_md5(mods.image_path(sha1)))
	ok("first_notice", dialog_name() == "modified_notice", dialog_name())
	ok("card_shown", main.library_card.visible)
	ok("coop_reason", not mods.full_coop(sha1) and mods.coop_block(sha1) != "" and badge_of(sha1) == "Play alone", mods.coop_block(sha1))
	await close_dialogs()
	main.roms_ctl._picked_rom(write("Another name.gba", mod1))
	await frames(3)
	ok("same_file_one_entry", mods.list().size() == 1 and mods.entry(sha1).name == "My Version" and dialog_name() == "")
	ok("rename", mods.rename(sha1, "Mine") and mods.entry(sha1).name == "Mine")

	# play: the plain core, a folder of its own, the known save untouched
	var shown: Control = main.roms_ctl.modified.play(sha1)
	await frames(30)
	ok("play_starts", shown != null and shown.core != null and shown.frames > 0 and shown.screen.texture != null)
	ok("no_coop_core", main.core == null and not main.lobby.visible)
	# held Space fast-forwards here as in any game, on top of the speed that stays; letting go is all it takes
	var hold := func(down: bool) -> void:
		var e := InputEventKey.new()
		e.keycode = KEY_SPACE
		e.physical_keycode = KEY_SPACE
		e.pressed = down
		Input.parse_input_event(e)
		Input.flush_buffered_events()
	var stays: String = shown.speed_button.text
	hold.call(true)
	await frames(3)
	ok("hold_runs_fast", shown.speed_badge.visible and shown.speed_badge.text == "x4" and shown.speed_button.text == stays, shown.speed_badge.text)
	hold.call(false)
	await frames(3)
	ok("hold_let_go", not shown.speed_badge.visible and shown.speed_button.text == stays and not shown.menu.visible)
	var source_text := FileAccess.get_file_as_string("res://screens/modified_play.gd") + FileAccess.get_file_as_string("res://screens/modified_screen.gd")
	ok("no_script_loaded", not source_text.contains("load_script(") and not source_text.contains("run_lua(") and not source_text.contains("lua_main"))
	shown.back()
	await frames(2)
	ok("menu_says_why", shown.menu.visible and shown.menu.find_child("Why", true, false).text == mods.coop_line(sha1))
	ok("save_path_own", mods.save_path(sha1) == main.library.save_path(sha1, 1) and mods.save_path(sha1).begins_with(BASE + "/saves/modified/" + sha1))
	main.picture_dir = BASE + "/pictures"
	shown.save_picture()
	var first: int = shown._said_n
	shown.save_picture()
	shown._unsay(first) # the first notice's time is up while the second one is on the screen
	ok("later_notice_stays", shown.said.visible and shown._said_n == first + 1, str(shown._said_n))
	shown._unsay(shown._said_n)
	ok("notice_goes_in_its_time", not shown.said.visible)
	shown.close()
	await frames(3)
	ok("back_to_lobby", main.lobby.visible and not is_instance_valid(shown))
	ok("known_save_untouched", FileAccess.get_file_as_string(main.library.save_path(sha_a, 1)) == "the known game's save")

	# a new version of a mod: its own entry, the save offered as a copy
	var flash := PackedByteArray()
	flash.resize(0x20000)
	flash.fill(0xFF)
	for s in 14: # one save block's sector signatures (rom_library.holds_game)
		flash.encode_u32(s * 0x1000 + 0xFF8, 0x08012025)
		flash.encode_u16(s * 0x1000 + 0xFF4, s)
	DirAccess.make_dir_recursive_absolute(mods.save_path(sha1).get_base_dir())
	Portal.write_atomic(mods.save_path(sha1), flash)
	ok("has_game", mods.has_game(sha1))
	var mod2 := rom("BPEE", 8)
	var sha2 := RomLibrary.sha1_of(mod2)
	main.roms_ctl._picked_rom(write("Mine 2.gba", mod2))
	await frames(3)
	ok("carry_offered", dialog_name() == "modified_carry", dialog_name())
	press("copy")
	await frames(3)
	ok("carry_copied", FileAccess.get_file_as_bytes(mods.save_path(sha2)) == flash and FileAccess.get_file_as_bytes(mods.save_path(sha1)) == flash
		and FileAccess.file_exists(mods.save_path(sha1) + ".bak"))

	# patches over an original: several fit an IPS, so the player is asked; nothing is written until then
	main.roms_ctl._picked_rom(write("b.gba", base_b))
	await frames(3)
	await close_dialogs()
	before = app_files()
	main.roms_ctl._picked_patch(write("Change.ips", ips(0x2000, 9)))
	await frames(3)
	ok("patch_asks", dialog_name() == "modified_base" and app_files() == before, dialog_name())
	press("base_0")
	await frames(3)
	var made: Array = mods.list().filter(func(e): return e.base != "")
	ok("patch_entry", made.size() == 1 and made[0].name == "Change" and made[0].base in [sha_a, records[1].sha1])
	ok("patch_keeps_original", FileAccess.get_file_as_bytes(main.library.rom_path(sha_a)) == base_a)
	await close_dialogs()
	await settle() # the patched entry's verdict is written off the main thread
	# its save no longer reads: the same question as a game of the portal, and the copy goes back before the start
	var good := PackedByteArray()
	good.resize(0x20000)
	for id in 14:
		var at: int = id * 0x1000
		good.encode_u16(at + 0xFF4, id)
		good.encode_u32(at + 0xFF8, 0x08012025)
	var bad := good.slice(0, 0x3000)
	var own: RomLibrary = mods.saves(sha1)
	DirAccess.make_dir_recursive_absolute(own.slot_backups_dir(sha1, 1))
	Portal.write_atomic(own.slot_backups_dir(sha1, 1).path_join("1000-0.sav"), good)
	Portal.write_atomic(mods.save_path(sha1), bad)
	ok("damaged_save_asks", main.roms_ctl.modified.play(sha1) == null and dialog_name() == "D55" and FileAccess.get_file_as_bytes(mods.save_path(sha1)) == bad, dialog_name())
	press("use")
	var restored := FileAccess.get_file_as_bytes(mods.save_path(sha1)) == good
	await frames(5)
	var running: Array = main.get_children().filter(func(c): return c.get("core") != null and c.get_script() != null and str(c.get_script().resource_path).ends_with("modified_play.gd"))
	ok("damaged_save_restored_and_starts", restored and running.size() == 1)
	ok("damaged_save_kept", own.list_backups(sha1, 1).any(func(n): return FileAccess.get_file_as_bytes(own.slot_backups_dir(sha1, 1).path_join(n)) == bad))
	if running.size() == 1:
		var play_screen: Control = running[0]
		var view := Rect2(Vector2.ZERO, main.get_viewport_rect().size)
		if play_screen.menu_button != null:
			ok("game_menu_button_on_screen", view.encloses(play_screen.menu_button.get_global_rect()) and absf(play_screen.menu_button.get_global_rect().get_center().x - view.size.x / 2.0) < 2.0, str(play_screen.menu_button.get_global_rect()))
		play_screen.back()
		await frames(3)
		ok("game_menu_in_the_middle", view.encloses(play_screen.menu.get_global_rect()) and play_screen.menu.get_global_rect().get_center().distance_to(view.get_center()) < 3.0, str(play_screen.menu.get_global_rect()))
		play_screen.close()
	await frames(3)
	await close_dialogs()
	before = app_files()
	for bad_name in {"broken.ups": "UPS1 nonsense".to_ascii_buffer(), "broken.ips": "PATCH".to_ascii_buffer()}.keys():
		main.roms_ctl._picked_patch(write(bad_name, {"broken.ups": "UPS1 nonsense".to_ascii_buffer(), "broken.ips": "PATCH".to_ascii_buffer()}[bad_name]))
		await frames(3)
		ok("refused_" + bad_name, app_files() == before and dialog_name() != "", dialog_name())
		await close_dialogs()

	# a damaged copy does not start; removal keeps the save
	Portal.write_atomic(mods.image_path(sha2), rom("BPEE", 99))
	ok("damaged_copy", main.roms_ctl.modified.play(sha2) == null and dialog_name() == "modified_problem", dialog_name())
	await close_dialogs()
	mods.delete(sha1)
	ok("delete", not mods.exists(sha1) and not FileAccess.file_exists(mods.image_path(sha1)) and FileAccess.file_exists(mods.save_path(sha1)))

	await broken_entry()
	await coop(sha_a, flash)

	wipe(BASE)
	print("MODS done failed=%d" % failed)
	quit(1 if failed else 0)


# An entry's file that cannot be read, and a rename the disk refuses
func broken_entry() -> void:
	var image := rom("BPEE", 77)
	var sha := RomLibrary.sha1_of(image)
	var path := write("Broken entry.gba", image)
	main.roms_ctl._picked_rom(path)
	await settle()
	await close_dialogs()
	var f := FileAccess.open(mods._cfg_path(sha), FileAccess.WRITE)
	f.store_string("[game]\nname=\"cut")
	f.close()
	main.roms_ctl._picked_rom(path)
	await settle()
	await close_dialogs()
	ok("broken_entry_made_again", str(mods.entry(sha).get("name", "")) == "Broken entry" and row_of(sha) != null, str(mods.entry(sha)))
	DirAccess.make_dir_recursive_absolute(mods._cfg_path(sha) + ".tmp") # the next write of the entry fails
	main.info_label.text = ""
	main.roms_ctl.modified._rename(sha)
	await frames(3)
	var dialog: Control = ChoiceDialog.current(main.get_window())
	if dialog != null:
		(dialog.find_child("rename_field", true, false) as LineEdit).text = "Another name"
	press("RenameSave")
	await frames(3)
	ok("rename_not_saved_is_said", main.info_label.text == "The change could not be saved on this device.", main.info_label.text)
	DirAccess.remove_absolute(mods._cfg_path(sha) + ".tmp")
	await close_dialogs()
	mods.delete(sha)


# Playing together: what the check's verdict opens, and what it keeps apart
func open_menu(sha1: String) -> Control:
	if row_of(sha1) != null:
		row_of(sha1).pressed.emit()
	return ChoiceDialog.current(main.get_window())


# Level B: offered on trial, asked once per verdict, and never started before the yes
func trial(flash: PackedByteArray) -> void:
	var data := levelled(2)
	var sha := RomLibrary.sha1_of(data)
	main.roms_ctl._picked_rom(write("Trial.gba", data))
	await settle()
	await close_dialogs()
	ok("trial_offered", mods.on_trial(sha) and badge_of(sha) == "On trial" and not mods.full_coop(sha) and main.library.modified_record(sha) == ""
		and mods.coop_line(sha).contains("You can try playing it together"), badge_of(sha))
	var menu := open_menu(sha)
	var together: Button = null if menu == null else menu.find_child("PlayTogether", true, false)
	ok("trial_menu", together != null and together.text == "Play together (on trial)" and menu.find_child("JoinModified", true, false) != null, dialog_name())
	await close_dialogs()
	await start(sha)
	ok("trial_not_started_unasked", main.core == null and dialog_name() == "modified_problem", dialog_name())
	await close_dialogs()
	open_menu(sha)
	press("JoinModified")
	await frames(3)
	ok("trial_join_asks", dialog_name() == "modified_trial", dialog_name())
	press("alone")
	await frames(10)
	ok("trial_alone", not mods.full_coop(sha) and main.library.modified_record(sha) == "")
	var alone: Variant = main.screens.top().get("screen")
	ok("trial_alone_plays", alone != null and alone.has_method("close"))
	if alone != null:
		alone.close()
	await frames(5)
	await close_dialogs()
	main.roms_ctl._fill_roms()
	await settle()
	open_menu(sha)
	press("PlayTogether")
	await frames(3)
	ok("trial_asks", dialog_name() == "modified_trial", dialog_name())
	press("try")
	await frames(5)
	ok("trial_accepted", mods.full_coop(sha) and main.library.modified_record(sha) == "bpee" and badge_of(sha) == "On trial"
		and main.games_ctl._sha1_of_game(sha) == sha, badge_of(sha))
	await close_dialogs()
	var own: String = main.library.save_path(sha, 1)
	Portal.write_atomic(own, flash)
	await start(sha)
	ok("trial_starts_with_copy", base_seen() == "bpee" and FileAccess.get_file_as_bytes(own.get_base_dir().path_join("before-coop").path_join(own.get_file())) == flash, base_seen())
	await leave()
	open_menu(sha)
	press("PlayTogether")
	await frames(3)
	ok("trial_asked_once", dialog_name() != "modified_trial", dialog_name())
	await close_dialogs()
	# a second yes (the check changed its verdict in between) copies the game as it is now, and leaves the first copy alone
	var first: String = own.get_base_dir().path_join("before-coop").path_join(own.get_file())
	var second: String = own.get_base_dir().path_join("before-coop-2").path_join(own.get_file())
	var later: PackedByteArray = flash.duplicate()
	later[later.size() - 1] = later[later.size() - 1] ^ 0xFF
	Portal.write_atomic(own, later)
	ok("trial_same_yes_keeps_no_new_copy", mods.before_coop(sha).get("copied") == false and not FileAccess.file_exists(second))
	ok("trial_new_yes_copies_again", mods.accept_trial(sha) == "" and mods.before_coop(sha).get("copied") == true
		and FileAccess.get_file_as_bytes(second) == later and FileAccess.get_file_as_bytes(first) == flash)
	ok("trial_new_yes_copies_once", mods.before_coop(sha).get("copied") == false)
	Portal.write_atomic(own, flash)
	var cfg := ConfigFile.new()
	var path: String = mods._cfg_path(sha)
	cfg.load(path)
	cfg.set_value("coop", "manifest", "stale")
	cfg.save(path)
	main.roms_ctl._fill_roms()
	await settle()
	await close_dialogs()
	ok("trial_asked_again", mods.on_trial(sha) and not main.library.trial_accepted(sha) and not mods.full_coop(sha))
	await trial_answers(sha, path)


func close_screens() -> void:
	for i in 6:
		if main.screens.top().is_empty():
			return
		main.screens.back()
		await frames(5)


# Deleted and added again: the copies made before stay, a join that waited asks the trial, a check left without answer is asked again
func added_again(sha: String) -> void:
	var own: String = main.library.save_path(sha, 1)
	var first: String = own.get_base_dir().path_join("before-coop").path_join(own.get_file())
	var good := FileAccess.get_file_as_bytes(first)
	var damaged: PackedByteArray = good.duplicate()
	damaged[0] = damaged[0] ^ 0xFF
	Portal.write_atomic(own, damaged)
	mods.delete(sha)
	main.join_resume = {"game": sha, "server": "", "room": "ABCD"}
	main.roms_ctl._picked_rom(write("Trial.gba", levelled(2)))
	await settle()
	ok("waiting_join_asks_trial", dialog_name() == "modified_trial", dialog_name())
	press("cancel")
	await close_dialogs()
	main.join_resume = {}
	ok("again_keeps_old_copy", mods.accept_trial(sha) == "" and mods.before_coop(sha).get("copied") == true
		and FileAccess.get_file_as_bytes(first) == good)
	# a saved place that cannot be read is not "no saved game": the start is refused, and trying again leaves no half copy behind
	var place: String = main.library.save_path(sha, 2)
	var before := DirAccess.get_directories_at(own.get_base_dir()).size()
	Portal.write_atomic(place, good)
	FileAccess.set_unix_permissions(place, 0)
	var again: bool = mods.accept_trial(sha) == ""
	var told: bool = mods.before_coop(sha).has("error") and mods.before_coop(sha).has("error")
	FileAccess.set_unix_permissions(place, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER)
	DirAccess.remove_absolute(place)
	ok("unreadable_place_is_said", again and told, "%s %s" % [again, told])
	ok("failed_copy_leaves_no_folder", DirAccess.get_directories_at(own.get_base_dir()).size() == before)
	var data := rom("BPEE", 88)
	data[0x1002] = 1
	var gone := RomLibrary.sha1_of(data)
	main.roms_ctl._picked_rom(write("Gone.gba", data))
	mods.delete(gone) # before the check answers
	for i in 600:
		if not mods.checking(gone):
			break
		await process_frame
	main.roms_ctl._picked_rom(write("Gone.gba", data))
	await settle()
	ok("added_again_is_checked", not mods.verdict(gone).is_empty())
	await close_dialogs()
	mods.delete(gone)
	# two versions of one mod come with the same file name: the list must tell them apart, and a long name keeps its number
	var long_name := "A name that fills the row" # 25 characters: one more than fits
	var made: Array[String] = []
	for pair in [["Same mod", 91], ["same mod", 92], ["Same mod", 93], [long_name, 94], [long_name, 95]]:
		made.append(str(mods.keep(rom("BPEE", int(pair[1])), str(pair[0]), "").get("sha1", "")))
	var names := made.map(func(one): return str(mods.entry(one).get("name", "")))
	ok("same_names_told_apart", names == ["Same mod", "same mod (2)", "Same mod (3)", "A name that fills the ro", "A name that fills th (2)"], str(names))
	for one in made:
		mods.delete(one)


# The question itself: Back only closes it, and who joins (a code, a QR, a link) is asked it too, not told the game is missing
func trial_answers(sha: String, path: String) -> void:
	await close_screens()
	open_menu(sha)
	press("PlayTogether")
	await frames(3)
	ChoiceDialog.back(main.get_window())
	await frames(10)
	ok("trial_back_starts_nothing", main.screens.top().is_empty() and dialog_name() == "" and not mods.full_coop(sha), dialog_name())
	await close_screens()
	var went := [0]
	main.games_ctl._prepare_join({"game": sha, "server": "", "room": "ABCD"}, func(): went[0] += 1)
	await frames(3)
	ok("trial_code_join_asks", dialog_name() == "modified_trial", dialog_name())
	press("try")
	await frames(5)
	ok("trial_code_join_goes_on", mods.full_coop(sha) and (went[0] > 0 or not main.screens.top().is_empty()), str(went))
	main.screens.back()
	await frames(5)
	await close_dialogs()
	var cfg := ConfigFile.new()
	cfg.load(path)
	cfg.set_value("coop", "manifest", "stale")
	cfg.save(path)
	main.roms_ctl._fill_roms()
	await settle()
	await close_dialogs()
	var taken: bool = main.play_ctl._invite_game({"game": sha, "room": "ABCD", "relay": ""})
	await frames(3)
	ok("trial_invite_asks", not taken and dialog_name() == "modified_trial", dialog_name())
	press("try")
	await frames(5)
	ok("trial_invite_selects", mods.full_coop(sha) and main.selected_rom == sha, main.selected_rom.left(8))
	await close_dialogs()
	main.roms_ctl.modified._say_first("0".repeat(40)) # deleted while its first check ran
	await frames(3)
	ok("deleted_entry_says_nothing", dialog_name() == "", dialog_name())
	await close_dialogs()
	await added_again(sha)


func dialog_says(text: String) -> bool:
	var d := ChoiceDialog.current(main.get_window())
	return d != null and d.find_children("*", "Label", true, false).any(func(l: Node) -> bool: return l.text == text)


func forget_verdict(sha1: String) -> void:
	var cfg := ConfigFile.new()
	var path: String = mods._cfg_path(sha1)
	cfg.load(path)
	cfg.erase_section("coop")
	cfg.save(path)


# Joined or invited while the check is still running: it says so, and goes on with the answer
func still_checking(sha: String) -> void:
	forget_verdict(sha)
	main.games_ctl._ask_missing_game(sha, {"game": sha})
	ok("checking_join_says_so", dialog_name() == "modified_no_coop" and dialog_says(Lang.t("Checking whether you can play it together...")) and not main.join_resume.is_empty(), dialog_name())
	await settle()
	await frames(3)
	ok("checking_join_answers", dialog_says(mods.coop_line(sha)) and mods.verdict(sha).get("level", "") == "C" and main.join_resume.is_empty(), dialog_name())
	await close_dialogs()
	forget_verdict(sha)
	main.play_ctl._invite_game({"game": sha})
	ok("checking_invite_says_so", dialog_says(Lang.t("Checking whether you can play it together...")), dialog_name())
	await settle()
	await frames(3)
	ok("checking_invite_answers", dialog_says(mods.coop_line(sha)) and mods.verdict(sha).get("level", "") == "C", dialog_name())
	await close_dialogs()
	forget_verdict(sha)
	main.play_ctl._invite_game({"game": sha})
	main.roms_ctl.modified._waiting = {"sha1": "another", "dialog": null, "then": Callable()}
	ChoiceDialog.current(main.get_window()).cancel()
	await frames(3)
	ok("checking_two_games_keep_their_waits", main.roms_ctl.modified._waiting.get("sha1", "") == "another")
	main.roms_ctl.modified._waiting = {}
	await settle()
	var how: Callable = mods.checker
	forget_verdict(sha)
	mods.checker = func(_data: PackedByteArray) -> Dictionary: return {}
	main.play_ctl._invite_game({"game": sha})
	await settle()
	await frames(3)
	ok("unchecked_says_so", dialog_says(Lang.t("The app could not check this version, so you play it alone.")), dialog_name())
	await close_dialogs()
	mods.checker = how
	mods._failed.erase(sha)
	mods.check_later(sha)
	await settle()
	await close_dialogs()


# Going back to a copy of the saved places. Starts with before-coop/ holding `flash` in place 1, and leaves a later save there
func restored(sha: String, flash: PackedByteArray) -> void:
	var own: String = mods.lib.save_path(sha, 1)
	var second: String = mods.lib.save_path(sha, 2)
	var folder := own.get_base_dir()
	var copy := folder.path_join("before-coop").path_join(own.get_file())
	var later := flash.duplicate()
	later[0] = 9
	Portal.write_atomic(own, later)
	var other := flash.duplicate()
	other[0] = 3
	Portal.write_atomic(folder.path_join("before-coop").path_join(second.get_file()), other)
	var cp: String = mods.lib.checkpoints_path(sha, 1)
	DirAccess.make_dir_recursive_absolute(cp)
	Portal.write_atomic(cp.path_join("mark"), flash)
	var list: Array = mods.copies(sha)
	ok("copies_listed", list.size() == 1 and list[0].name == "before-coop" and list[0].places.size() == 2 and list[0].time > 0, str(list))

	var backups: String = str(mods.lib.backups_dir)
	var files := tree(folder)
	var saved := tree(backups)
	var untouched := func(was: Dictionary) -> bool:
		return tree(folder) == was and tree(backups) == saved and FileAccess.file_exists(cp.path_join("mark"))
	Portal.write_atomic(copy, PackedByteArray([1]))
	var damaged := tree(folder)
	ok("restore_damaged_copy", mods.restore_copy(sha, "before-coop") != "" and tree(folder) == damaged and tree(backups) == saved)
	Portal.write_atomic(copy, flash)
	FileAccess.set_unix_permissions(own, 0)
	var unread: String = mods.restore_copy(sha, "before-coop")
	FileAccess.set_unix_permissions(own, 384) # 0600
	ok("restore_unreadable_save", unread != "" and untouched.call(files), unread)
	var block := own + RomLibrary.RESTORING + ".tmp" # the staged file cannot be written
	DirAccess.make_dir_recursive_absolute(block)
	Portal.write_atomic(block.path_join("x"), flash)
	files = tree(folder)
	ok("restore_unwritable", mods.restore_copy(sha, "before-coop") != "" and untouched.call(files))
	DirAccess.remove_absolute(block.path_join("x"))
	DirAccess.remove_absolute(block)

	await start(sha)
	var mid := tree(backups)
	var refused: String = mods.restore_copy(sha, "before-coop")
	ok("restore_refused_running", refused == Lang.t("A save cannot be put back while a game or a room is open on this device.") and tree(backups) == mid and FileAccess.get_file_as_bytes(copy) == flash, refused)
	await leave()
	Portal.write_atomic(own, later)

	open_menu(sha)
	await frames(3)
	ok("menu_earlier", press("CopiesModified"))
	await frames(3)
	ok("list_shown", dialog_name() == "modified_copies" and press("Copy_before-coop"), dialog_name())
	await frames(3)
	ok("asks_first", dialog_name() == "modified_restore" and FileAccess.get_file_as_bytes(own) == later, dialog_name())
	press("restore_ok")
	await frames(3)
	ok("restored", dialog_says(Lang.t("Your saved games were put back.")) and FileAccess.get_file_as_bytes(own) == flash and FileAccess.get_file_as_bytes(second) == other, dialog_name())
	await close_dialogs()
	var now := folder.path_join("before-coop-2").path_join(own.get_file())
	ok("present_kept", FileAccess.get_file_as_bytes(now) == later and FileAccess.get_file_as_bytes(copy) == flash and mods.copies(sha).size() == 2)
	ok("checkpoints_kept_aside", not FileAccess.file_exists(cp.path_join("mark")) and tree(backups).keys().any(func(k: String) -> bool: return k.ends_with("/checkpoints/mark")))
	ok("restore_undone", mods.restore_copy(sha, "before-coop-2") == "" and FileAccess.get_file_as_bytes(own) == later)


# The status line as lua/coop_main.lua writes it once the self-test is settled ("" = the key is absent)
func said_by_client(state: String) -> void:
	var st := {"v": 1, "room": "", "host": false, "connected": false, "in_room": false, "partner": false, "silent": false, "paused": false, "reconnecting": false}
	if state != "":
		st["selftest"] = state
	main._on_core_line(Portal.STATUS_PREFIX + JSON.stringify(st))


# A try that ended on the client's self-test is said on the game's row until a try works, another app version or a new check
func failed_try(sha: String, manifests: String) -> void:
	var words := Lang.t("The last try at playing together stopped because this game behaved differently. You can try again.")
	var usual: String = mods.coop_line(sha)
	main.roms_ctl._select_rom(sha)
	main.status = {}
	said_by_client("") # a partner who left, a lost connection: nothing of the test in the line
	ok("other_failures_not_kept", mods.coop_line(sha) == usual, mods.coop_line(sha))
	said_by_client("failed")
	await frames(3)
	var caption: Label = null if row_of(sha) == null else row_of(sha).find_child("caption", true, false)
	ok("failed_try_is_said", mods.coop_line(sha) == words and caption != null and caption.text == words, mods.coop_line(sha))
	ok("failed_try_can_try_again", mods.full_coop(sha) and main.games_ctl._sha1_of_game(sha) == sha)
	BuildInfo._cached = {"build": 7, "hash": "abc1234", "dev": false}
	ok("another_version_forgets_it", mods.coop_line(sha) == usual, mods.coop_line(sha))
	BuildInfo._cached = {}
	main.status = {}
	said_by_client("passed")
	ok("working_try_clears_it", mods.coop_line(sha) == usual, mods.coop_line(sha))
	said_by_client("failed")
	var f := FileAccess.open(manifests + "bpee.bin", FileAccess.WRITE)
	f.store_buffer("manifest three, then twenty bytes of checksum 3".to_ascii_buffer())
	f.close()
	main.roms_ctl._fill_roms()
	await settle()
	ok("new_check_forgets_it", mods.full_coop(sha) and mods.coop_line(sha) == usual, mods.coop_line(sha))
	main.status = {}


# Accepted by an earlier version, and played together in the third place: the way to that save does not go with the verdict
func places_of_an_earlier_check(sha: String, flash: PackedByteArray) -> void:
	var third: String = main.library.save_path(sha, 3)
	DirAccess.make_dir_recursive_absolute(third.get_base_dir())
	Portal.write_atomic(third, flash)
	main.roms_ctl._fill_roms()
	await settle()
	var more: Array = [] if row_of(sha) == null else row_of(sha).find_children("*", "Button", true, false)
	if not more.is_empty():
		more[0].pressed.emit()
	var d := ChoiceDialog.current(main.get_window())
	ok("not_accepted_now_save_files", d != null and d.find_child("OpenSlots", true, false) != null and d.find_child("PlayTogether", true, false) == null)
	if d != null and d.find_child("OpenSlots", true, false) != null:
		press("OpenSlots")
		await frames(3)
		ok("not_accepted_now_save_seen", main.slots_screen != null and main.slots_screen.sha1 == sha and main.slots_screen.lib.slot_has_game(sha, 3))
		await close_screens()
	await close_dialogs()
	DirAccess.remove_absolute(third)
	main.roms_ctl._fill_roms()
	await settle()


func coop(sha_a: String, flash: PackedByteArray) -> void:
	var manifests := BASE + "/manifests/"
	DirAccess.make_dir_recursive_absolute(manifests)
	var f := FileAccess.open(manifests + "bpee.bin", FileAccess.WRITE)
	f.store_buffer("manifest one, then twenty bytes of checksum 1".to_ascii_buffer())
	f.close()
	ModCheck.manifest_dir = manifests

	var said := {}
	for level in [3, 4, 5]:
		var name: String = ["C", "S", "R"][level - 3]
		var data := levelled(level)
		var sha := RomLibrary.sha1_of(data)
		main.roms_ctl._picked_rom(write(name + ".gba", data))
		await settle()
		await close_dialogs()
		said[mods.coop_block(sha)] = name
		ok("level_%s_alone" % name, mods.verdict(sha).get("level", "") == name and not mods.full_coop(sha) and badge_of(sha) == "Play alone"
			and main.library.modified_record(sha) == "" and main.games_ctl._sha1_of_game(sha) == "", badge_of(sha))
		var more: Array = [] if row_of(sha) == null else row_of(sha).find_children("*", "Button", true, false)
		if not more.is_empty():
			more[0].pressed.emit()
		var d := ChoiceDialog.current(main.get_window())
		ok("level_%s_menu" % name, d != null and d.find_child("PlayModified", true, false) != null and d.find_child("PlayTogether", true, false) == null
			and d.find_child("OpenSlots", true, false) == null)
		await close_dialogs()
		if name == "C":
			await places_of_an_earlier_check(sha, flash)
		await start(sha)
		ok("level_%s_no_start" % name, main.core == null and dialog_name() == "modified_problem", dialog_name())
		await close_dialogs()
		main.games_ctl._ask_missing_game(sha, {"game": sha}) # joining with its code: the true reason, not "You do not have this game"
		await frames(2)
		ok("level_%s_join_says_why" % name, dialog_name() == "modified_no_coop" and dialog_says(mods.coop_line(sha)) and main.join_resume.is_empty(), dialog_name())
		await close_dialogs()
		ok("level_%s_invite_says_why" % name, not main.play_ctl._invite_game({"game": sha}) and dialog_name() == "modified_no_coop" and dialog_says(mods.coop_line(sha)), dialog_name())
		await close_dialogs()
		if name == "C":
			await still_checking(sha)
	ok("each_level_says_why", said.size() == 3 and not said.has(""), str(said.keys()))
	await trial(flash)

	var data := levelled(1)
	var sha := RomLibrary.sha1_of(data)
	main.roms_ctl._picked_rom(write("Full.gba", data))
	await settle()
	await close_dialogs()
	ok("level_A_offers", mods.coop_block(sha) == "" and badge_of(sha) == "Full co-op" and mods.verdict(sha).record == "bpee"
		and main.games_ctl._sha1_of_game(sha) == sha and main.games_ctl._game_list().any(func(g): return g.sha1 == sha), badge_of(sha))
	await frames(3)
	var chip: Control = null if row_of(sha) == null else row_of(sha).find_child("coop_badge", true, false)
	ok("badge_on_one_line", chip != null and chip.size.x > chip.size.y, "" if chip == null else str(chip.size))
	if row_of(sha) != null:
		row_of(sha).pressed.emit()
	var menu := ChoiceDialog.current(main.get_window())
	ok("level_A_menu", menu != null and menu.find_child("PlayTogether", true, false) != null and menu.find_child("JoinModified", true, false) != null
		and menu.find_child("PlayModified", true, false) != null, dialog_name())
	ok("level_A_menu_save_files", menu != null and menu.find_child("OpenSlots", true, false) != null)
	press("OpenSlots")
	await frames(3)
	var slots: Variant = main.slots_screen
	ok("save_files_of_this_entry", slots != null and slots.sha1 == sha and slots.lib.save_path(sha, 1) == mods.save_path(sha))
	await close_screens()
	await close_dialogs()
	ok("same_file_needed", str(JoinGame.missing_steps(sha)).contains("get the same file your partner plays"), str(JoinGame.missing_steps(sha)))

	var before: int = checks[0]
	main.roms_ctl._fill_roms()
	await settle()
	ok("verdict_kept", checks[0] == before)
	f = FileAccess.open(manifests + "bpee.bin", FileAccess.WRITE)
	f.store_buffer("manifest two, then twenty bytes of checksum 2".to_ascii_buffer())
	f.close()
	ok("new_manifest_stale", mods.verdict(sha).is_empty() and not mods.full_coop(sha))
	main.roms_ctl._fill_roms()
	await settle()
	ok("new_manifest_rechecked", checks[0] > before and mods.full_coop(sha), "%d %d" % [before, checks[0]])
	# "play alone" saved before the comparison itself changed, same manifest: nobody should have to remove the game and add it again
	var old := ConfigFile.new()
	old.load(mods._cfg_path(sha))
	old.set_value("coop", "level", "S")
	old.set_value("coop", "why", "loader_refuses")
	old.set_value("coop", "manifest", "%d:%s" % [ModCheck.VERSION, ModCheck._manifest_sum("bpee")])
	old.save(mods._cfg_path(sha))
	before = checks[0]
	ok("old_rules_stale", mods.verdict(sha).is_empty())
	main.roms_ctl._fill_roms()
	await settle()
	ok("old_rules_rechecked", checks[0] > before and mods.full_coop(sha), "%d %d %s" % [before, checks[0], mods.verdict(sha)])
	await failed_try(sha, manifests)

	# saves apart, and a copy made once before the first start together
	var own: String = main.library.save_path(sha, 1)
	ok("saves_apart", own == mods.save_path(sha) and own.begins_with(BASE + "/saves/modified/" + sha)
		and main.library.save_path(sha, 2).begins_with(BASE + "/saves/modified/" + sha), own)
	Portal.write_atomic(own, flash)
	var kept: String = own.get_base_dir().path_join("before-coop").path_join(own.get_file())
	await start(sha)
	ok("A_starts", base_seen() == "bpee", base_seen())
	ok("backup_made", FileAccess.get_file_as_bytes(kept) == flash)
	await leave()
	var later := flash.duplicate()
	later[0] = 7
	Portal.write_atomic(own, later)
	await start(sha)
	ok("backup_once", FileAccess.get_file_as_bytes(kept) == flash and base_seen() == "bpee")
	await leave()
	await restored(sha, flash)
	await start(sha_a)
	ok("clean_game_no_base", base_seen() == "nil", base_seen())
	await leave()
	ok("clean_save_apart", FileAccess.get_file_as_string(main.library.save_path(sha_a, 1)) == "the known game's save")
	ModCheck.manifest_dir = ModCheck.DIR
