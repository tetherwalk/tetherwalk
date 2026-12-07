# SPDX-License-Identifier: GPL-3.0-or-later

# The picture taker (run by `node portal/streamer-panel-shots.mjs`, never by hand): reuses check_shots.gd's helpers to photograph, for one
# device profile and at the UI sizes Small and Normal, the streamer panel over a real game frame (full with its texts under the extras
# box and a notice, then compact) and the Streamer panel rows of the Overlays page. Nothing here is shipped; the pictures may hold the
# game's own picture, so they stay outside the repository.
extends "res://tests/check_shots.gd"

const SIZES := ["small", "normal"]
# a party icon's species and the colour its stand-in ball is drawn in (BGR555)
const ICON_COLOURS := {"4": 0x027F, "12": 0x7DEF, "25": 0x03FF, "1": 0x2EE5, "7": 0x7E06}


func _initialize() -> void:
	out_dir = OS.get_environment("COOP_SHOTS_OUT")
	var parsed: Variant = JSON.parse_string(OS.get_environment("COOP_SHOTS_INFO"))
	if out_dir == "" or not parsed is Dictionary:
		printerr("check_streamer_panel_shots: run it through node portal/streamer-panel-shots.mjs")
		quit(2)
		return
	info = parsed
	DirAccess.make_dir_recursive_absolute(out_dir)
	ppi = sqrt(float(info.w) * float(info.w) + float(info.h) * float(info.h)) / float(info.inches)
	for i in 10:
		await process_frame
	window_px = Vector2(DisplayServer.window_get_size())
	picture = game_picture()
	for id in SIZES:
		await panel_shots(id)
		await page_shot(id)
	print("MS1 done %d png in %s" % [count, out_dir])
	quit(0)


func shot(name: String) -> void:
	for i in SETTLE_FRAMES:
		await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out_dir.path_join(name + ".png"))
	count += 1


func set_size(main: Node, id: String) -> void:
	Settings.set_ui_size(main.cfg, id)
	main._fit_scale()
	await process_frame


# A stand-in party icon in the game's own format (lib/obs.lua O:icon): a ball with an outline on a 32x32 frame of 4bpp tiles, then
# its 16 colours. The real icons come from the ROM's tables; on a hack without them the panel draws its placeholder squares.
func icon_hex(colour: int) -> String:
	var px := PackedByteArray()
	px.resize(512)
	for y in 32:
		for x in 32:
			var d := Vector2(x - 15.5, y - 17.5).length()
			var c := 1 if d < 10.5 else (2 if d < 12.5 else 0)
			var at := (y / 8 * 4 + x / 8) * 32 + (y % 8) * 4 + (x % 8) / 2
			px[at] = px[at] | (c << (4 if x % 2 == 1 else 0))
	var pal := PackedByteArray()
	pal.resize(32)
	pal.encode_u16(2, colour)
	pal.encode_u16(4, 0x0842)
	return (px + pal).hex_encode()


# Both teams with a fallen Pokémon, a graveyard and the lives rule, as the status line carries them (lib/obs.lua O:snapshot)
func stream_status() -> Dictionary:
	var nm := {"1": "Bulbasaur", "4": "Charmander", "7": "Squirtle", "12": "Butterfree", "25": "Pikachu"}
	var me := {"p": [{"s": 12, "l": 14, "h": 30, "m": 40, "n": "Wing"}, {"s": 25, "l": 9, "h": 0, "m": 22, "n": "Zap"},
		{"s": 4, "l": 11, "h": 8, "m": 31}], "b": 7, "t": 90, "a": 16, "d": [[25, 4, 18, "Sparky", 77, 0, 0]], "nm": nm, "am": {},
		"lives": 2, "lives_max": 3}
	var peer := {"p": [{"s": 1, "l": 12, "h": 31, "m": 33}, {"s": 7, "l": 10, "h": 14, "m": 29}, {"s": 25, "l": 8, "h": 20, "m": 21}],
		"b": 3, "t": 80, "a": 17, "d": [], "nm": nm, "am": {}}
	var ic := {}
	for sp in ICON_COLOURS:
		ic[sp] = icon_hex(ICON_COLOURS[sp])
	var st := status_line(true, true)
	st["x"] = {"ob": {"me": me, "peer": peer, "ic": ic}, "peer": {"hp": [31, 33, 14, 29, 20, 21]}}
	return st


func panel_shots(id: String) -> void:
	var main = await game_main()
	await set_size(main, id)
	main.stream_prefs.set_value("on", true)
	main.stream_prefs.set_value("title", "Soul Link Nuzlocke")
	main.stream_prefs.set_value("plate", "Ash")
	main.stream_prefs.set_value("cta", "Subscribe!")
	main.obs_ctl.set_panel(true)
	main.extras_prefs.set_value("party_hp", true)
	main._on_status(stream_status())
	main._refresh_extras()
	main._notice(Lang.t("Your Wi-Fi is back. Your partner reconnects by itself."))
	for i in 3:
		main._update_partner(false)
		await process_frame
	await shot("%s-game-full" % id)
	print("MS1 %s full panel %s form %s pic %s extras %s notice %s view %s" % [id, main.stream_panel.get_global_rect(), main.stream_panel.form,
		main._picture_rect(), main.extras_box.get_global_rect(), main.notice.get_global_rect(), view()])
	main._dismiss_notice()
	main.extras_prefs.set_value("party_hp", false)
	main._refresh_extras()
	main.stream_prefs.set_value("form", "compact")
	main.stream_prefs.set_value("title", "")
	main.stream_prefs.set_value("cta", "")
	main._refresh_stream()
	for i in 3:
		main._update_partner(false)
		await process_frame
	await shot("%s-game-compact" % id)
	print("MS1 %s compact panel %s form %s view %s" % [id, main.stream_panel.get_global_rect(), main.stream_panel.form, view()])
	main.obs_ctl.set_panel(false)
	await drop(main)


# The Overlays page scrolled to the Streamer panel rows
func page_shot(id: String) -> void:
	var main = await game_main()
	await set_size(main, id)
	main._open_game_settings()
	await process_frame
	var tabs: TabContainer = main.game_settings.tabs
	tabs.current_tab = 6
	await process_frame
	var page: Node = tabs.get_child(6)
	var title: LineEdit = page.find_child("stream_title", true, false)
	var sc: ScrollContainer = null
	var n: Node = title
	while n != null and sc == null:
		n = n.get_parent()
		if n is ScrollContainer:
			sc = n
	for i in 3:
		await process_frame
	if sc != null and title != null:
		var y: float = title.global_position.y - (sc.get_child(0) as Control).global_position.y
		sc.scroll_vertical = int(y - sc.size.y * 0.55)
	await shot("%s-overlays-page" % id)
	print("MS1 %s page title %s scroll %s" % [id, title != null, sc.scroll_vertical if sc != null else -1])
	await drop(main)
