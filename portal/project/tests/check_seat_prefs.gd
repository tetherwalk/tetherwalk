# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Seats := preload("res://seats.gd")
const TwoPlayers := preload("res://two_players.gd")
const PhoneSeat := preload("res://phone_seat.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const VideoPrefs := preload("res://video_prefs.gd")
const AudioPrefs := preload("res://audio_prefs.gd")
const BetaScope := preload("res://beta_scope.gd")
const UITheme := preload("res://ui_theme.gd")
const LayoutEditor := preload("res://touch_layout_editor.gd")
const OverlayEditor := preload("res://overlay_editor.gd")
const TouchPrefs := preload("res://touch_prefs.gd")
const OverlayPrefs := preload("res://overlay_prefs.gd")

var failed := 0


class FakeCore extends RefCounted:
	func get_audio_rate() -> int:
		return 44100
	func set_keys(_m: int) -> void:
		pass
	func run_frame() -> void:
		pass
	func get_image() -> Image:
		return Image.create(240, 160, false, Image.FORMAT_RGBA8)
	func take_audio() -> PackedVector2Array:
		var a := PackedVector2Array()
		a.resize(738)
		return a
	func take_logs() -> PackedStringArray:
		return PackedStringArray()
	func run_lua(_c: String) -> bool:
		return true
	func unload() -> void:
		pass


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("N9 %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _initialize() -> void:
	BetaScope.active = false
	run()


# whether any seat still wants the screen held (the process-wide lock the seats share)
func _lock_wanted(m: Node) -> bool:
	return VideoPrefs._wants.values().has(true)


func cfg_value(path: String, section: String, key: String) -> Variant:
	var c := ConfigFile.new()
	if c.load(path) != OK:
		return "<no file>"
	return c.get_value(section, key, "<unset>")


# A main in a seat-like window: `win_px` pixels, the project's canvas_items expand stretch, content scale factor `factor`
func hosted_main(win_px: Vector2i, factor: float) -> Node:
	var sv := SubViewport.new()
	sv.gui_embed_subwindows = true
	sv.size = win_px
	root.add_child(sv)
	var win := Window.new()
	win.borderless = true
	win.transient = false
	win.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	win.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	win.content_scale_size = Vector2i(720, 480)
	win.size = win_px
	win.content_scale_factor = factor
	sv.add_child(win)
	var host := Control.new()
	host.theme = UITheme.build()
	host.set_anchors_preset(Control.PRESET_FULL_RECT)
	win.add_child(host)
	var main: Node = load("res://main.tscn").instantiate()
	host.add_child(main)
	return main


func run() -> void:
	var scratch := ProjectSettings.globalize_path("user://n9-" + str(OS.get_process_id()))
	DirAccess.make_dir_recursive_absolute(scratch)
	Seats.base = scratch
	Seats.proc_dir = ""
	PhoneSeat.lan_ip = "127.0.0.1"

	# ---- #1: two seats in one process keep their own prefs ----
	var first: Node = load("res://main.tscn").instantiate()
	root.add_child(first)
	await process_frame
	var p1_path: String = first.config_path
	TwoPlayers.enter(first)
	var shell: Control = TwoPlayers.active
	await process_frame
	await process_frame
	var second: Node = shell.mains[1]
	var p2_path: String = second.config_path
	ok("n9_1_seats_have_distinct_files", p1_path != p2_path, "%s vs %s" % [p1_path, p2_path])
	first._as_seat()
	ok("n9_1_seat1_reads_its_own_cfg", UiPrefs.path == p1_path, "UiPrefs.path=%s seat1=%s" % [UiPrefs.path, p1_path])
	VideoPrefs.set_value("scale", "fit")
	UiPrefs.set_value("confirm_quit", false)
	AudioPrefs.set_value("mute_background", false)
	var s1_scale: Variant = cfg_value(p1_path, "video", "scale")
	var s2_scale: Variant = cfg_value(p2_path, "video", "scale")
	ok("n9_1_seat1_video_saved_in_seat1_file", str(s1_scale) == "fit" and str(s2_scale) != "fit", "seat1 file=%s seat2 file=%s" % [s1_scale, s2_scale])
	ok("n9_1_seat1_confirm_quit_saved_in_seat1_file", str(cfg_value(p1_path, "portal", "confirm_quit")) == "false" and str(cfg_value(p2_path, "portal", "confirm_quit")) != "false",
		"seat1 file=%s seat2 file=%s" % [cfg_value(p1_path, "portal", "confirm_quit"), cfg_value(p2_path, "portal", "confirm_quit")])
	ok("n9_1_seat1_video_follows_seat1_only", VideoPrefs.value("scale") == "fit", str(VideoPrefs.value("scale")))
	ok("n9_1_video_on_change_is_seat1s", VideoPrefs.on_change.get_object() == first.game_ctl) # the callback is its seat's own game screen controller (main.gd binds game_ctl._apply_video)
	ok("n9_1_audio_on_change_is_seat1s", AudioPrefs.on_change.get_object() == first.game_ctl)
	second._as_seat()
	ok("n9_1_seat2_keeps_its_own_values", UiPrefs.path == p2_path and VideoPrefs.value("scale") != "fit" and VideoPrefs.on_change.get_object() == second.game_ctl,
		"path=%s scale=%s" % [UiPrefs.path, VideoPrefs.value("scale")])
	for m in shell.mains:
		m.core = null
	Seats.release()
	shell.queue_free()
	first.queue_free()
	Seats.current = 0
	await process_frame

	# ---- #6, #7, #8 need a game screen: a fake core is enough ----
	UiPrefs.cfg = ConfigFile.new()
	UiPrefs.path = ""
	var main: Node = hosted_main(Vector2i(683, 768), 683.0 / 720.0 / 1.0) # a half of a 1366x768 shell: 0.949 px per unit
	for i in 5:
		await process_frame
	main.core = FakeCore.new()
	main.local_info = {}
	main.touch = false
	VideoPrefs.on_change = Callable()
	VideoPrefs.set_value("scale", "integer")
	VideoPrefs.set_value("keep_screen_on", true)
	main._game_screen()
	for i in 3:
		await process_frame
	ok("n9_6_menu_scroll_follows_focus", main.menu_scroll.follow_focus)
	var win: Window = main.get_window()
	var ppu: float = minf(win.size.x / 720.0, win.size.y / 480.0) * win.content_scale_factor
	var real: float = main.screen.size.x * ppu
	ok("n9_7_sharp_whole_multiple_in_shell_seat", absf(real / 240.0 - roundf(real / 240.0)) < 0.01 and real >= 240.0, "picture is %.1f real px wide (%.3f x)" % [real, real / 240.0])
	ok("n9_8_project_default_does_not_keep_screen_on", ProjectSettings.get_setting("display/window/energy_saving/keep_screen_on", true) == false)
	# the headless display server cannot report the lock, so the rule and the game's running state are checked instead
	ok("n9_8_rule_only_while_playing", VideoPrefs.keep_screen_on(true) and not VideoPrefs.keep_screen_on(false))
	ok("n9_8_game_running_in_game", main._game_running())
	main._quit_to_lobby()
	ok("n9_8_game_not_running_in_lobby", not main._game_running())
	for i in 3:
		await process_frame

	# 125 % UI scale on a 1920x1080 window: 1.25 px per unit
	var big: Node = hosted_main(Vector2i(1920, 1080), 1.25 / 1.5)
	for i in 5:
		await process_frame
	big.core = FakeCore.new()
	big.local_info = {}
	big.touch = false
	big._game_screen()
	for i in 3:
		await process_frame
	var bw: Window = big.get_window()
	var bppu: float = minf(bw.size.x / 720.0, bw.size.y / 480.0) * bw.content_scale_factor
	var breal: float = big.screen.size.x * bppu
	ok("n9_7_sharp_whole_multiple_at_125_percent", absf(breal / 240.0 - roundf(breal / 240.0)) < 0.01 and breal >= 240.0, "ppu %.3f, picture is %.1f real px wide (%.3f x)" % [bppu, breal, breal / 240.0])

	# ---- #8 in a shell: the lock stays while any seat still plays ----
	var sa: Node = hosted_main(Vector2i(720, 480), 1.0)
	var sb: Node = hosted_main(Vector2i(720, 480), 1.0)
	for i in 3:
		await process_frame
	sa.seat = 1
	sb.seat = 2
	sa.game = Control.new()
	sb.game = Control.new()
	sa.add_child(sa.game)
	sb.add_child(sb.game)
	sa._sync_keep_on()
	sb._sync_keep_on()
	ok("n9_8_shell_both_playing_keeps_on", sa._game_running() and sb._game_running() and _lock_wanted(sa))
	sb.game.free()
	sb.game = null
	sb._sync_keep_on()
	sa._as_seat()
	ok("n9_8_shell_one_seat_leaves_other_still_plays_keeps_on", sa._game_running() and not sb._game_running() and _lock_wanted(sa))
	ok("power_one_seat_plays_the_screen_keeps_its_rhythm", not VideoPrefs.saves_power())
	sa.game.free()
	sa.game = null
	sa._sync_keep_on()
	ok("n9_8_shell_last_seat_leaves_releases", not _lock_wanted(sa))
	ok("power_nobody_plays_the_screen_rests", VideoPrefs.saves_power())
	Seats.current = 0

	# ---- #7 in the editors: the picture they outline is the game's (whole multiple in real pixels) ----
	VideoPrefs.set_value("scale", "integer")
	var ehost: Node = hosted_main(Vector2i(1920, 1080), 1.25 / 1.5)
	for i in 3:
		await process_frame
	var ewin: Window = ehost.get_window()
	var eppu: float = minf(ewin.size.x / 720.0, ewin.size.y / 480.0) * ewin.content_scale_factor
	var ed := LayoutEditor.new()
	ed.setup(TouchPrefs.new(), ConfigFile.new(), "user://n9_layout.cfg")
	ewin.add_child(ed)
	var oed := OverlayEditor.new()
	oed.setup(OverlayPrefs.new(), ConfigFile.new(), "user://n9_overlay.cfg")
	oed.touch = false
	ewin.add_child(oed)
	for i in 4:
		await process_frame
	var lreal: float = ed._picture.size.x * eppu
	ok("n9_7_layout_editor_picture_whole_multiple", absf(lreal / 240.0 - roundf(lreal / 240.0)) < 0.01 and lreal >= 240.0, "ppu %.3f, %.1f real px (%.3f x)" % [eppu, lreal, lreal / 240.0])
	var oreal: float = oed._rooms()[0].size.x * eppu
	ok("n9_7_overlay_editor_picture_whole_multiple", absf(oreal / 240.0 - roundf(oreal / 240.0)) < 0.01 and oreal >= 240.0, "ppu %.3f, %.1f real px (%.3f x)" % [eppu, oreal, oreal / 240.0])
	print("N9 done failed=%d" % failed)
	quit(1 if failed > 0 else 0)
