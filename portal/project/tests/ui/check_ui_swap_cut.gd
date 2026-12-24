# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree
# A slot's game being replaced (kept copy, deleted game, imported file) with the app closed before each single rename: after the next
# start the slot holds one whole game, the one it had, or the new one once the change was recorded. Prints "UI name=ok|FAIL".
const RomLibrary := preload("res://rom_library.gd")
const ROOT := "user://swap_cut"
const SHA := "0123456789abcdef0123456789abcdef01234567"

var failed := 0


# Keeps the files as they are before each rename: what a kill at that moment leaves
class Cut extends RomLibrary:
	var shots: Array = []

	func _move(from: String, to: String) -> int:
		shot()
		return super._move(from, to)

	func shot() -> void:
		var to := "user://swap_cut_shots/%d" % shots.size()
		_copy_tree(ROOT, to)
		shots.append(to)


func _init() -> void:
	for first in [true, false]:
		check("restore_deleted", first, func(l, c): return l.restore_deleted(SHA, 1, l.list_deleted(SHA, 1)[0], c))
		check("restore_backup", first, func(l, c): return l.restore_backup(SHA, 1, l.list_backups(SHA, 1)[0], c))
		check("import", first, func(l, c): return l.import_save(SHA, 1, bytes("new"), c))
	old_version()
	bad_journal()
	played_since()
	print("UI done failed=%d" % failed)
	quit(1 if failed else 0)


func ok(name: String, good: bool) -> void:
	if not good:
		failed += 1
	print("UI %s=%s" % [name, "ok" if good else "FAIL"])


func bytes(text: String) -> PackedByteArray:
	return text.to_utf8_buffer()


func put(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()


func setup(l: RomLibrary) -> RomLibrary:
	l.saves_dir = ROOT + "/saves"
	l.checkpoints_dir = ROOT + "/checkpoints"
	l.backups_dir = ROOT + "/backups"
	return l


# The slot as the player sees it: save, checkpoint and diary, and nothing left half done beside them
func state(l: RomLibrary) -> String:
	var out: Array = []
	for p in [l.save_path(SHA), l.checkpoints_path(SHA) + "/autosave.ss", l.diary_path(SHA), record(l)]:
		out.append(FileAccess.get_file_as_string(p) if FileAccess.file_exists(p) else "-")
	return " ".join(out)


# The slot's record (slot_store.gd's sidecar), which the caller's commit writes: it goes with the game
func record(l: RomLibrary) -> String:
	return str(l.saves_dir).path_join(SHA + ".slots.json")


func leftovers() -> Array:
	var all := Array(DirAccess.get_files_at(ROOT + "/saves"))
	if DirAccess.dir_exists_absolute(ROOT + "/checkpoints"):
		all += Array(DirAccess.get_directories_at(ROOT + "/checkpoints"))
	return all.filter(func(n): return n.contains(RomLibrary.RESTORING) or n.contains(RomLibrary.REPLACED) or n.contains(".swap"))


func check(what: String, holds: bool, act: Callable) -> void:
	var tag := "%s_%s" % [what, "over_a_game" if holds else "empty_slot"]
	RomLibrary._remove_tree(ROOT)
	RomLibrary._remove_tree("user://swap_cut_shots")
	var l := setup(Cut.new()) as Cut
	var trash := l.slot_backups_dir(SHA, 1).path_join("deleted-1000000000-1")
	put(trash + "/game.sav", "new")
	put(trash + "/checkpoints/autosave.ss", "new")
	put(trash + "/diary.json", "new")
	put(l.slot_backups_dir(SHA, 1).path_join("1000000000-1.sav"), "new")
	if holds:
		put(l.save_path(SHA), "old")
		put(l.checkpoints_path(SHA) + "/autosave.ss", "old")
		put(l.diary_path(SHA), "old")
		put(record(l), "old")
	var before := state(l)
	var why: String = act.call(l, func(): put(record(l), "new"); l.shot(); return true) # closed right after the record is written
	var after := state(l)
	ok(tag + "_works", why == "" and after.begins_with("new") and leftovers().is_empty() and l.shots.size() >= 2)
	var wrong: Array = []
	for i in l.shots.size():
		RomLibrary._remove_tree(ROOT)
		RomLibrary._copy_tree(l.shots[i], ROOT)
		var next := setup(RomLibrary.new())
		if next.has_method("finish_swaps"):
			next.call("finish_swaps")
		if state(next) != before or not leftovers().is_empty():
			wrong.append("%d: %s %s" % [i, state(next), leftovers()])
	ok("%s_cut_at_%d_points" % [tag, l.shots.size()], wrong.is_empty())
	if not wrong.is_empty():
		print("  had: %s; wrong: %s" % [before, wrong])


# Closed between the two renames of the save by a version that wrote no journal
func old_version() -> void:
	RomLibrary._remove_tree(ROOT)
	var l := setup(RomLibrary.new())
	put(l.save_path(SHA) + ".replaced", "old")
	put(l.save_path(SHA) + ".restoring", "new")
	ok("old_version_gets_its_game_back", l.has_method("finish_swaps") and l.call("finish_swaps") == 1 and FileAccess.get_file_as_string(l.save_path(SHA)) == "old" and leftovers().is_empty())
	put(l.save_path(SHA, 2) + ".replaced", "gone") # set aside on purpose, only its cleaning was missing: not brought back
	ok("a_finished_swap_stays_finished", l.has_method("finish_swaps") and l.call("finish_swaps") == 0 and not FileAccess.file_exists(l.save_path(SHA, 2)))


func bad_journal() -> void:
	RomLibrary._remove_tree(ROOT)
	var l := setup(RomLibrary.new())
	put(ROOT + "/outside.txt", "keep")
	put(l.save_path(SHA), "old")
	for text in ["", "{", "[1]", JSON.stringify([{"from": l.save_path(SHA) + ".restoring", "to": ROOT + "/outside.txt", "had": false}]),
			JSON.stringify([{"from": l.save_path(SHA) + ".restoring", "to": ROOT + "/saves/../outside.txt", "had": false}])]:
		put(l.save_path(SHA) + ".swap", text)
		if l.has_method("finish_swaps"):
			l.call("finish_swaps")
	ok("a_bad_journal_touches_nothing", FileAccess.get_file_as_string(ROOT + "/outside.txt") == "keep" and FileAccess.get_file_as_string(l.save_path(SHA)) == "old" and leftovers().is_empty())


# The undo failed (a file held by another program) and the player went on: what was saved since is not put back to the older game
func played_since() -> void:
	RomLibrary._remove_tree(ROOT)
	var l := setup(RomLibrary.new())
	put(l.save_path(SHA) + ".replaced", "old")
	put(l.save_path(SHA) + ".swap", JSON.stringify([{"from": l.save_path(SHA) + ".restoring", "to": l.save_path(SHA), "had": true}]))
	OS.delay_msec(2500) # file times have whole seconds
	put(l.save_path(SHA), "played")
	l.finish_swaps()
	ok("played_since_stays", FileAccess.get_file_as_string(l.save_path(SHA)) == "played" and not FileAccess.file_exists(l.save_path(SHA) + ".swap"))
