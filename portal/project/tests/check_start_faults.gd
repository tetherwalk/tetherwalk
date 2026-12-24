# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree
# Files that cannot be read or written around a game's start: nothing is taken for damaged, removed or left half done.
# Headless, no ROM. Run: node --test portal/start-faults.test.mjs   Prints "SF name=ok|FAIL" and "SF done failed=N".

const RomLibrary := preload("res://rom_library.gd")
const HackLibrary := preload("res://hack_library.gd")
const SlotStore := preload("res://slot_store.gd")
const Seats := preload("res://seats.gd")
const Lang := preload("res://lang.gd")

const OLD := "1111111111111111111111111111111111111111"
const NEW := "2222222222222222222222222222222222222222"

var failed := 0
var root_dir := ""
var seq := 0


func ok(name: String, cond: bool, detail := "") -> void:
	print("SF %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail.substr(0, 200)])
	if not cond:
		failed += 1


func put(path: String, data: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(data)
	f.close()


func sav(n: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(0x20000)
	b[0] = n
	b.encode_u32(0xFF8, 0x08012025)
	return b


func library() -> RomLibrary:
	seq += 1
	var base := root_dir.path_join(str(seq))
	var lib := RomLibrary.new()
	lib.dir = base.path_join("roms")
	lib.saves_dir = base.path_join("saves")
	lib.checkpoints_dir = base.path_join("cps")
	lib.backups_dir = base.path_join("backups")
	DirAccess.make_dir_recursive_absolute(lib.saves_dir)
	return lib


# False where a file cannot be made unreadable (Windows, root)
func hide(path: String) -> bool:
	FileAccess.set_unix_permissions(path, 0)
	return FileAccess.open(path, FileAccess.READ) == null


func show_again(path: String) -> void:
	FileAccess.set_unix_permissions(path, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER)


func _initialize() -> void:
	root_dir = ProjectSettings.globalize_path("user://sf-" + str(OS.get_process_id()))
	var probe := root_dir.path_join("probe")
	put(probe, sav(0))
	if hide(probe):
		sidecar()
		journal()
		unreadable_save()
		carry_unreadable()
	else:
		print("SF skip=ok a file cannot be made unreadable here")
	carry_cut()
	seats_message()
	load_note()
	print("SF done failed=%d" % failed)
	quit(1 if failed > 0 else 0)


func sidecar() -> void:
	var lib := library()
	var st := SlotStore.new(lib)
	st.create(OLD, SlotStore.KIND_ALONE, 3, {}, {"preset": "mine"})
	put(lib.save_path(OLD, 3), sav(3))
	var path: String = st.sidecar_path(OLD)
	hide(path)
	st.load_store(OLD)
	st.create(OLD, SlotStore.KIND_ALONE, 4, {}, {"preset": "other"})
	ok("unreadable_record_not_set_aside", FileAccess.file_exists(path) and not FileAccess.file_exists(path + ".bad"))
	show_again(path)
	ok("unreadable_record_keeps_its_values", str(st.get_slot(OLD, 3).get("preset", "")) == "mine", str(st.get_slot(OLD, 3)))


func journal() -> void:
	var lib := library()
	var note: String = lib.save_path(OLD) + RomLibrary.JOURNAL
	put(note, "[]".to_utf8_buffer())
	hide(note)
	lib.finish_swaps()
	ok("unreadable_journal_kept", FileAccess.file_exists(note))
	show_again(note)


func unreadable_save() -> void:
	var lib := library()
	var save: String = lib.save_path(OLD)
	put(save, sav(1))
	hide(save)
	ok("unreadable_save_no_backup_said", lib.backup_save(OLD, 1) != "")
	ok("unreadable_save_is_no_free_place", lib.slot_has_game(OLD, 1))
	ok("unreadable_save_stops_the_start", lib.save_busy(OLD, 1))
	var why := lib.delete_slot_game(OLD, 1)
	ok("unreadable_save_not_deleted", why != "" and FileAccess.file_exists(save), why)
	if FileAccess.file_exists(save):
		show_again(save)


func carry(lib: RomLibrary) -> Dictionary:
	var hl := HackLibrary.new()
	hl.index_dir = lib.saves_dir.get_base_dir().path_join("hacks")
	return hl.carry_save(lib, OLD, NEW)


func two_slots() -> RomLibrary:
	var lib := library()
	var st := SlotStore.new(lib)
	for n in [1, 3]:
		st.create(OLD, SlotStore.KIND_ALONE, n, {}, {"preset": "p%d" % n})
		put(lib.save_path(OLD, n), sav(n))
	return lib


func carry_cut() -> void:
	var lib := two_slots()
	DirAccess.make_dir_recursive_absolute(lib.save_path(NEW, 3).path_join("in_the_way")) # the second slot's write fails
	var r := carry(lib)
	ok("carry_cut_is_said", r.has("error"), str(r))
	ok("carry_cut_leaves_nothing_half", not FileAccess.file_exists(lib.save_path(NEW, 1)) and SlotStore.new(lib).get_slot(NEW, 1).is_empty())


func carry_unreadable() -> void:
	var lib := two_slots()
	hide(lib.save_path(OLD, 3))
	var r := carry(lib)
	ok("carry_unreadable_slot_is_said", r.has("error"), str(r))
	ok("carry_unreadable_leaves_nothing_half", not FileAccess.file_exists(lib.save_path(NEW, 1)))
	show_again(lib.save_path(OLD, 3))


func texts(n: Node) -> String:
	var out: String = str(n.get("text")) + "\n" if n is Label else ""
	for c in n.get_children():
		out += texts(c)
	return out


# No seat can be written down: the reason shown is the storage, not "open in 3 windows"
func seats_message() -> void:
	var file := root_dir.path_join("not_a_folder")
	put(file, sav(0))
	Seats.base = file
	ok("no_lock_no_seat", Seats.claim(0, false) == 0)
	var main: Control = load("res://main.gd").new()
	main._seats_full()
	var said := texts(main)
	ok("no_lock_says_storage", said.contains(Lang.t("The device may be out of space. Free some space and try again.")), said)
	main.free()


# Read from the source (the load needs a ROM): the crash trail a player pastes to others never gets the room code or its secret
func load_note() -> void:
	for line in FileAccess.get_file_as_string("res://screens/lobby_play.gd").split("\n"):
		if line.contains("CrashLog.note(\"game\", \"load ("):
			ok("load_note_leaves_the_room_out", not line.contains("else \"online\", room if"), line.strip_edges())
			return
	ok("load_note_leaves_the_room_out", false, "line not found")
