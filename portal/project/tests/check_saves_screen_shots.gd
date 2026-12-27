# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const SavesScreen := preload("res://saves_screen.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")

class FakeCore extends RefCounted:
	var picture: Image
	func get_audio_rate() -> int:
		return 44100
	func set_keys(_m: int) -> void:
		pass
	func run_frame() -> void:
		pass
	func get_image() -> Image:
		return picture
	func take_audio() -> PackedVector2Array:
		var a := PackedVector2Array()
		a.resize(738)
		return a
	func take_logs() -> PackedStringArray:
		return PackedStringArray()
	func run_lua(_code: String) -> bool:
		return true
	func unload() -> void:
		pass

var out_dir := ""
var tag := ""


func _initialize() -> void:
	out_dir = OS.get_environment("COOP_SHOTS_OUT")
	tag = OS.get_environment("COOP_SHOTS_TAG")
	DirAccess.make_dir_recursive_absolute(out_dir)
	for i in 10:
		await process_frame
	await game_saves(true)
	await game_saves(false)
	await older_saves()
	await before_saves()
	await first_run()
	print("SHOTS done")
	quit(0)


func shot(name: String) -> void:
	for i in 6:
		await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out_dir.path_join("%s-%s.png" % [name, tag]))


func game_main(slot: int) -> Node:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.touch = true
	main.cfg.set_value("portal", "last_slot", slot)
	var core := FakeCore.new()
	var p := Image.create(240, 160, false, Image.FORMAT_RGBA8)
	p.fill(Color(0.2, 0.4, 0.3))
	core.picture = p
	main.core = core
	main.lobby.hide()
	main._game_screen()
	await process_frame
	return main


func game_saves(together: bool) -> void:
	var main = await game_main(1 if together else 2)
	var st := {"in_room": true, "host": true, "partner": together, "room": "QK7P", "settings": {"guest": false, "shared": {}, "reqs": [], "mine": []}}
	var v := {"host": true, "together": together,
		"auto": [{"id": "0a1b2c3d-6", "t": 1791636740, "zone": "Littleroot Town", "both": true}, {"id": "0a1b2c3d-5", "t": 1791636000, "zone": "Route 101", "both": true}],
		"slots": [{"id": "0a1b2c3d-3", "t": 1791634500, "zone": "Oldale Town", "both": true}, false, false]}
	if not together:
		v["can_solo"] = true
		v["solo"] = {"id": "solo-4", "t": 1791636000, "zone": "Route 102"}
	st["saves"] = v
	main._on_status(st)
	main._open_saves()
	await shot("saves-together" if together else "saves-alone")
	main._close_saves()
	main.queue_free()
	await process_frame


# The way back to the saves of before: offered, asked about, waited for
func older_saves() -> void:
	var main = await game_main(1)
	var backs := [{"p": "aaaaaaaa", "name": "Maximiliano", "t": 1791636740, "zone": "Littleroot Town"}, {"p": "bbbbbbbb", "name": "", "t": 1791600000, "zone": "Route 101"}]
	var v := {"host": true, "together": true, "auto": [], "slots": [false, false, false], "backs": backs}
	main._on_status({"in_room": true, "host": true, "partner": true, "room": "QK7P", "settings": {"guest": false, "shared": {}, "reqs": [], "mine": []}, "saves": v})
	main._open_saves()
	await shot("saves-of-before")
	(main.saves_screen.find_child("Back aaaaaaaa", true, false) as Button).pressed.emit()
	await shot("saves-of-before-ask")
	ChoiceDialog.reset()
	main.saves_screen.refresh(v.merged({"together": false, "back": "asked", "backs": []}, true))
	await shot("saves-of-before-asked")
	main._close_saves()
	main.queue_free()
	await process_frame


func before_saves() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.lobby.hide()
	var s := SavesScreen.new()
	s.setup({"auto": [{"id": "0a1b2c3d-6", "t": 1791636740, "zone": "Littleroot Town"}], "slots": [{"id": "0a1b2c3d-3", "t": 1791634500, "zone": "Oldale Town"}, false, false]}, true, "")
	main.add_child(s) # after setup, as local_game._open_saves does
	await shot("saves-before-local")
	main.queue_free()
	await process_frame


func first_run() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main._show_setup()
	await shot("setup-1")
	for i in 2:
		main.setup_screen.next_button.pressed.emit()
		await process_frame
		await shot("setup-%d" % (i + 2))
	main.queue_free()
	await process_frame
