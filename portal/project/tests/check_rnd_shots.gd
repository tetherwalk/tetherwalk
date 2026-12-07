# SPDX-License-Identifier: GPL-3.0-or-later

# The randomizer presets' picture taker (run by `node portal/randomizer-presets-shots.mjs`, never by hand): for one device profile and language, at UI Small and
# Normal, the Settings > Profiles list opened by a finger tap and scrolled to the randomizer presets, then the card of "Random Nuzlocke"
# selected (description, credit and the honor rules); then the spoiler log: Settings > Common with the "Spoiler log" button, the warning,
# and the log after the confirmation (a sample in the exact format of lib/randomizer.lua M.log). Nothing here is shipped.
extends "res://tests/check_shots.gd"

const Sheet := preload("res://option_sheet.gd")

var finger_at := Vector2.ZERO


func _initialize() -> void:
	out_dir = OS.get_environment("COOP_SHOTS_OUT")
	var parsed: Variant = JSON.parse_string(OS.get_environment("COOP_SHOTS_INFO"))
	if out_dir == "" or not parsed is Dictionary:
		printerr("check_rnd_shots: run it through node portal/randomizer-presets-shots.mjs")
		quit(2)
		return
	info = parsed
	DirAccess.make_dir_recursive_absolute(out_dir)
	ppi = sqrt(float(info.w) * float(info.w) + float(info.h) * float(info.h)) / float(info.inches)
	for i in 10:
		await process_frame
	window_px = Vector2(DisplayServer.window_get_size())
	for id in ["small", "normal"]:
		await presets(id)
		await spoiler(id)
	print("RNDS done %d png in %s" % [count, out_dir])
	quit(0)


func shot(name: String) -> void:
	for i in SETTLE_FRAMES:
		await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out_dir.path_join(name + ".png"))
	count += 1


func finger(p: Vector2, kind: String) -> void:
	var at: Vector2 = root.get_final_transform() * p
	var t := InputEventScreenTouch.new()
	t.position = at
	t.pressed = kind == "down"
	Input.parse_input_event(t)
	finger_at = at
	Input.flush_buffered_events()
	await process_frame


const SAMPLE_LOG := """Randomizer spoiler log
Seed 123456

Starters
Starter 1: Treecko -> Ponyta
Starter 2: Torchic -> Marill
Starter 3: Mudkip -> Gligar

Trades
Trade 1: gives Wooper (was Seedot), wants Zigzagoon (was Ralts)
Trade 2: gives Mareep (was Plusle), wants Taillow (was Volbeat)
Trade 3: gives Slowpoke (was Horsea), wants Poochyena (was Bagon)
Trade 4: gives Spinda (was Meowth), wants Lotad (was Skitty)

Wild Pokémon, by encounter table
Table 1: Rattata, Pidgey, Spearow, Zubat, Geodude, Venonat, Psyduck, Natu, Ledyba, Hoppip, Sentret, Poliwag
Table 2: Magnemite, Oddish, Nidoran, Machop, Eevee, Mankey, Seel, Goldeen, Wooper, Slugma, Sunkern, Snubbull

Trainers' parties, by trainer
Trainer 1: Marill
Trainer 2: Sandshrew, Corsola
Trainer 3: Houndour, Pineco, Remoraid

Types
Treecko: Grass -> Fire/Flying
Torchic: Fire/Fighting -> Water
Mudkip: Water -> Rock/Ground

Evolutions
Wurmple evolves into Pikachu (was Silcoon)
Poochyena evolves into Slowbro (was Mightyena)
"""


func spoiler(id: String) -> void:
	var main = await new_main()
	Settings.set_ui_size(main.cfg, id)
	main._fit_scale()
	await process_frame
	main._open_slot_settings()
	await process_frame
	var s = settings_screen_of(main)
	s.view = {"guest": false, "rnd_log": SAMPLE_LOG}
	s.show_page("Common")
	s._fill(Settings.PAGE_COMMON, s.pages[Settings.PAGE_COMMON].box)
	for i in 6:
		await process_frame
	var open_btn: Button = s.find_child("spoiler_open", true, false)
	print("RNDS %s spoiler button %s" % [id, "found" if open_btn != null else "MISSING"])
	if open_btn != null:
		var sc := open_btn.get_parent()
		while sc != null and not sc is ScrollContainer:
			sc = sc.get_parent()
		if sc != null:
			(sc as ScrollContainer).ensure_control_visible(open_btn)
		for i in 4:
			await process_frame
		await shot("spoiler-%s-button" % id)
		open_btn.pressed.emit()
		for i in 6:
			await process_frame
		await shot("spoiler-%s-warning" % id)
		var sp = root.find_child("spoiler_log", true, false)
		if sp != null:
			(sp.find_child("spoiler_show", true, false) as Button).pressed.emit()
			for i in 6:
				await process_frame
			await shot("spoiler-%s-log" % id)
	await drop(main)


func presets(id: String) -> void:
	var main = await new_main()
	Settings.set_ui_size(main.cfg, id)
	main._fit_scale()
	await process_frame
	main._open_slot_settings()
	await process_frame
	var s = settings_screen_of(main)
	s.show_page("Common")
	for i in 4:
		await process_frame
	var pick: OptionButton = s.find_child("profile_pick", true, false)
	var sc := pick.get_parent()
	while sc != null and not sc is ScrollContainer:
		sc = sc.get_parent()
	if sc != null:
		(sc as ScrollContainer).ensure_control_visible(pick)
	await process_frame
	await process_frame
	var c := pick.get_global_rect().get_center()
	await finger(c, "down")
	await finger(c + Vector2(1, 1), "up")
	for i in 4:
		await process_frame
	var sheet := Sheet.current()
	print("RNDS %s sheet %s" % [id, "open" if sheet != null else "NOT OPEN"])
	if sheet != null:
		var want := -1
		for i in pick.item_count:
			if pick.get_item_text(i) == Lang.t("Random Nuzlocke"):
				want = i
		var last := -1
		for i in pick.item_count:
			if pick.get_item_text(i) == Lang.t("Scaled randomizer"):
				last = i
		for it: Array in sheet.items:
			if it[0] == last: # the last preset shows the four above it
				sheet.scroll.ensure_control_visible(it[1])
		for i in 6:
			await process_frame
		await shot("presets-%s-list" % id)
		Sheet.back()
		for i in 4:
			await process_frame
		pick.select(want)
		pick.item_selected.emit(want)
		if sc != null:
			(sc as ScrollContainer).ensure_control_visible(pick)
		for i in 4:
			await process_frame
		var desc: Node = s.find_child("profile_desc", true, false)
		if desc != null and sc != null:
			(sc as ScrollContainer).ensure_control_visible(desc)
		await shot("presets-%s-card" % id)
	await drop(main)
