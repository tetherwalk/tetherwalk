# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const KEYS := ["note.heal_done", "note.heal_wait", "note.conv_off", "note.pc_fail", "note.repel", "note.bag_full", "note.cheat_on", "note.cheat_partner"]

var main: Node = null
var tap: Tap = null
var shots_dir := ""
var tag := ""
var count := 0


# Stands between main.gd and the real core: counts the frames run and keeps the last key mask sent
class Tap extends RefCounted:
	var real: Object
	var frames := 0
	var keys := 0

	func get_audio_rate() -> int:
		return real.get_audio_rate()

	func set_keys(m: int) -> void:
		keys = m
		real.set_keys(m)

	func run_frame() -> void:
		frames += 1
		real.run_frame()

	func get_image() -> Image:
		return real.get_image()

	func take_audio() -> PackedVector2Array:
		return real.take_audio()

	func take_logs() -> PackedStringArray:
		return real.take_logs()

	func run_lua(code: String) -> bool:
		return real.run_lua(code)

	func flush() -> void:
		real.flush()

	func unload() -> void:
		real.unload()

	func has_method_named(_n: String) -> bool:
		return true



func _init() -> void:
	var a := {}
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		a[kv[0]] = kv[1] if kv.size() > 1 else ""
	shots_dir = a.get("shots", "")
	tag = a.get("tag", "")
	run(a)


func settle(n := 3) -> void:
	for i in n:
		await process_frame


func step(n := 1) -> void:
	for i in n:
		main._process(1.0 / 60.0)


func shot(name: String) -> void:
	await settle(4)
	if main.gamepad.toast_panel != null: # made with the first toast: a machine with no controller has none
		main.gamepad.toast_panel.hide()
	await settle(1)
	await RenderingServer.frame_post_draw
	count += 1
	DirAccess.make_dir_recursive_absolute(shots_dir)
	root.get_texture().get_image().save_png(shots_dir.path_join("%s-%s-%02d.png" % [name, tag, count]))


# key -> text of the Lua string table
func texts() -> Dictionary:
	var f := FileAccess.open(ProjectSettings.globalize_path("res://").path_join("../../lua/data/text/en.lua"), FileAccess.READ)
	var body := f.get_as_text()
	f.close()
	var out := {}
	var rx := RegEx.new()
	rx.compile("\\[\"(note\\.[a-z_]+)\"\\]\\s*=\\s*\"((?:[^\"\\\\]|\\\\.)*)\"")
	for m in rx.search_all(body):
		out[m.get_string(1)] = m.get_string(2).replace("\\\"", "\"")
	return out


func run(a: Dictionary) -> void:
	var cfg_path := OS.get_environment("COOP_PORTAL_CFG")
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.set_process(false)
	var real = ClassDB.instantiate("MgbaCore")
	var ok: bool = real.load_rom(a.get("rom", ""), cfg_path.get_base_dir().path_join("game.sav"))
	print("C5NOTICES rom_loads=%s" % ok)
	for i in int(a.get("warm", 1500)):
		real.run_frame()
		real.take_audio()
	tap = Tap.new()
	tap.real = real
	main.core = tap
	main.local_info = {}
	main.touch = true
	main.lobby.hide()
	main.gamepad.devices.clear()
	main._game_screen()
	await settle(3)
	step(60)
	await settle(2)
	main.gamepad.devices.clear()
	main.gamepad._toast_left = 0.0
	main.notice.hide()
	# the Menu with the two conveniences off (the default) and on
	main._toggle_menu()
	await shot("menu-conveniences-off")
	main._toggle_menu()
	main.settings.set_value("heal", true, "")
	main.settings.set_value("pc", true, "")
	main._toggle_menu()
	await shot("menu-conveniences-on")
	main._toggle_menu()
	await settle(2)
	main._restyle_overlays()
	main.overlay_prefs.set_value("notice_secs", 0) # a notice that stays until tapped: the shot never races the timer that clears it
	var t := texts()
	for k in KEYS:
		var text: String = t.get(k, "")
		if text == "":
			print("C5NOTICES missing %s" % k)
			continue
		if "%d" in text:
			text = text % 5
		if "%s" in text:
			text = text % "ABCDE"
		main._panel_notice(text)
		main.invite_key = ""
		main._update_partner(false) # lays the boxes out (a notice left unplaced is squeezed into a sliver at the corner)
		step(2)
		await settle(3) # real frames: a wrapped label learns its height a frame late
		main._update_partner(false)
		step(1)
		await settle(2)
		await shot(k.trim_prefix("note."))
		main._dismiss_notice()
	print("C5NOTICES done %d png" % count)
	quit(0)
