# SPDX-License-Identifier: GPL-3.0-or-later

# The picture taker (run by `node portal/streamer-panel-looks-shots.mjs`, never by hand): reuses check_streamer_panel_shots.gd's game frame and party to
# photograph the streamer panel under three looks of the OBS page (retro: light pixel box in the pixel font; neon: a skin with its own
# colours; default skin with the rose palette), at the UI sizes Small and Normal. Nothing here is shipped; the pictures may hold the
# game's own picture, so they stay outside the repository.
extends "res://tests/check_streamer_panel_shots.gd"

# [id, skin, palette]; an empty palette keeps the skin's own
const LOOKS := [["retro", "retro", ""], ["neon", "neon", ""], ["rose", "default", "rose"]]


func _initialize() -> void:
	out_dir = OS.get_environment("COOP_SHOTS_OUT")
	var parsed: Variant = JSON.parse_string(OS.get_environment("COOP_SHOTS_INFO"))
	if out_dir == "" or not parsed is Dictionary:
		printerr("check_streamer_panel_looks_shots: run it through node portal/streamer-panel-looks-shots.mjs")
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
		for look in LOOKS:
			await look_shots(id, look)
	print("MS2 done %d png in %s" % [count, out_dir])
	quit(0)


func look_shots(id: String, look: Array) -> void:
	var main = await game_main()
	await set_size(main, id)
	main.obs_ctl.set_skin(look[1])
	if look[2] != "":
		main.obs_ctl.set_value("palette", look[2])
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
	await shot("%s-%s-full" % [id, look[0]])
	print("MS2 %s %s full panel %s form %s pixel %s bg %s" % [id, look[0], main.stream_panel.get_global_rect(), main.stream_panel.form,
		main.stream_panel.pixel, (main.stream_panel.get_theme_stylebox("panel") as StyleBoxFlat).bg_color.to_html(false)])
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
	await shot("%s-%s-compact" % [id, look[0]])
	print("MS2 %s %s compact panel %s form %s" % [id, look[0], main.stream_panel.get_global_rect(), main.stream_panel.form])
	main.obs_ctl.set_panel(false)
	main.obs_ctl.set_skin("default")
	main.obs_ctl.set_value("palette", "textbox")
	await drop(main)
