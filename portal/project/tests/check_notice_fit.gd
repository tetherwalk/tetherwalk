# SPDX-License-Identifier: GPL-3.0-or-later

# Every in-game notice (note.* in lua/data/text/<lang>.lua), its holes filled with the longest real values, painted in the real
# notice bubble of the real game screen: nothing is cut by notice_filter.gd or by the bubble's line cap, the box stays in the view,
# off the touch keys and off the part of the picture where the game draws its text box and battle menu, and a long one is never
# drawn under 14 units.
# Run by portal/notice-fit.test.mjs; prints "NF ..." lines and "NF done (N failed)".
# With -- --shots=<dir> (a real renderer) it saves the worst cases as pictures.
extends "res://tests/check_shots.gd"

const NoticeFilter := preload("res://notice_filter.gd")

const LANGS := ["en", "es", "fr", "de", "it"]
# The longest names of the supported dumps, per language (the games' own tables, sizes checked against the verified ROMs):
# zone: gRegionMapEntries (Emerald) / sMapNames (FireRed, LeafGreen), lua/data/<id>/names.lua
# species: gSpeciesNames, 10 letters at most; item: gItems, 13 at most here
const ZONE := {"en": "Underground Path", "es": "Ciudad Colosalia", "fr": "Camp De Vacances", "de": "7-Schatzschlucht", "it": "Labirinto Marino"}
const SPECIES := {"en": "Butterfree", "es": "Jigglypuff", "fr": "Bulbizarre", "de": "Snobilikat", "it": "Charmander"}
const ITEM := {"en": "Energypowder", "es": "Restau. Todo", "fr": "Poudrenergie", "de": "Kuhmuh-Milch", "it": "Antiscottat."}
# [name, window px, dpi, handheld]: a phone upright (360x640 units), sideways (640x360), a small window, a Steam Deck sized one
const PROFILES := [["portrait", 1080, 1920, 480, true], ["landscape", 1920, 1080, 480, true], ["window", 800, 600, 96, false], ["deck", 1280, 800, 96, false]]
const SIZE_IDS := ["normal", "large", "xlarge"]
# the text box and the battle menu are the bottom 48 of the picture's 160 lines
const GAME_BOX_TOP := 112.0 / 160.0

var fails := {}
var shots := ""
var worst := {} # lang -> [lines, chars, key, text]
var smallest := 99


func lua_texts(lang: String) -> Dictionary:
	var path := ProjectSettings.globalize_path("res://").path_join("../../lua/data/text/%s.lua" % lang).simplify_path()
	var rx := RegEx.create_from_string("\\[\"([a-z_0-9.]+)\"\\]\\s*=\\s*\"((?:[^\"\\\\]|\\\\.)*)\"")
	var out := {}
	for m in rx.search_all(FileAccess.get_file_as_string(path)):
		out[m.get_string(1)] = m.get_string(2).replace("\\\"", "\"").replace("\\n", "\n")
	return out


func longest(values: Array) -> String:
	var best := ""
	for v in values:
		if str(v).length() > best.length():
			best = str(v)
	return best


# The values of a note's holes, as lua/lib/coop passes them
func args_of(t: Dictionary, lang: String, key: String) -> Array:
	var one: String = t["note.player"] % 2
	var two: String = t["note.players_two"] % [2, 3]
	var signals := [t["signal.1"], t["signal.2"], t["signal.3"], t["signal.4"], t["signal.5"]]
	var labels := [t["note.cp_slot_label"] % 3, t["note.cp_auto_label"] % t["cp.date"].replace("%Y", "2026").replace("%m", "12").replace("%d", "23").replace("%H", "23").replace("%M", "59"), t["note.cp_own_label"], t["note.cp_some_label"]]
	var gifts := [SPECIES[lang], ITEM[lang]]
	for k in t:
		if str(k).begins_with("gift.what_"):
			gifts.append(t[k])
	match key.trim_prefix("note."):
		"npc.busy": return [longest([one, t["note.your_partner"]])]
		"player": return [2]
		"players_two": return [2, 3]
		"room_wait", "room_ready": return ["QK7P"]
		"wait_accept", "wait_screen", "wait_through": return [two]
		"trainer_at", "together_at", "invite_ask_zone", "invite_crossed_at": return [one, ZONE[lang]]
		"switch_taken", "partner_caught": return [longest([one, t["note.your_partner"]]), SPECIES[lang]]
		"partner_used": return [longest([one, t["note.your_partner"]]), ITEM[lang]]
		"others_fighting": return [one, t["note.player"] % 3]
		"partner_picks": return ["%s, %s, %s" % [SPECIES[lang], SPECIES[lang], SPECIES[lang]]]
		"rival_keeps": return [SPECIES[lang]]
		"cp_asks": return [one, longest(labels)]
		"cp_loaded": return [longest(labels)]
		"cp_slot", "cp_slot_label": return [3]
		"cp_auto_label": return [t["cp.date"].replace("%Y", "2026").replace("%m", "12").replace("%d", "23").replace("%H", "23").replace("%M", "59")]
		"cp_differ": return [88, 88]
		"per_player": return [88, 88]
		"duel_won", "duel_lost", "duel_draw": return [6, 6]
		"rnd_locked": return ["4294967295"]
		"signal_sent": return [longest(signals)]
		"leash_held": return [88, one]
		"boxed_many", "heal_wait": return [88]
		"cap_half", "cap_quarter", "cap_hard": return [100]
	if key.begins_with("note.gift_") or key.begins_with("note.story_item"):
		return [longest(gifts)]
	return [one]


func filled(t: Dictionary, lang: String, key: String) -> String:
	var s: String = t[key]
	var holes := RegEx.create_from_string("%[ds]").search_all(s).size()
	if holes == 0:
		return s
	var a := args_of(t, lang, key)
	if a.size() < holes:
		fails["%s %s has no values for its holes" % [lang, key]] = true
		return s
	return s % a.slice(0, holes)


func bad(what: String, detail: String) -> void:
	if not fails.has(what):
		fails[what] = detail


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shots="):
			shots = a.trim_prefix("--shots=")
	var cfg_path := OS.get_environment("COOP_PORTAL_CFG")
	if cfg_path == "":
		cfg_path = OS.get_user_data_dir().path_join("notice_fit.cfg")
		OS.set_environment("COOP_PORTAL_CFG", cfg_path)
	var cfg := ConfigFile.new()
	cfg.set_value("portal", "ui_size", "large") # the biggest text: 360x640 units on a 1080p phone upright
	cfg.save(cfg_path)
	out_dir = shots
	picture = game_picture()
	var texts := {}
	for lang in LANGS:
		texts[lang] = lua_texts(lang)
	var painted := 0
	for i in 10: # the headless window reaches its own size before it is given another
		await process_frame
	for p in PROFILES:
		UIScale.fake = {"w": p[1], "h": p[2], "dpi": p[3], "handheld": 1 if p[4] else 0}
		info = {"handheld": p[4], "touch": p[4]}
		root.size = Vector2i(p[1], p[2])
		var main: Node = await game_main()
		root.size = Vector2i(p[1], p[2])
		for i in 8:
			await process_frame
		main.set_process(false)
		main.overlay_prefs.set_value("notice_secs", 0)
		main.gamepad.devices.clear()
		if main.gamepad.toast_panel != null:
			main.gamepad.toast_panel.hide()
		print("NF profile %s view %s ppu %s screen %s safe %s" % [p[0], str(view()), root.content_scale_factor, main.screen.get_global_rect(), main._picture_rect()])
		if main.pad != null:
			for k: Control in main.pad.controls.values():
				if k.visible:
					print("NF key %s %s %s" % [p[0], k.name, k.get_global_rect()])
			print("NF keys_top %s" % main.pad.keys_top())
		for size_id in SIZE_IDS:
			main.overlay_prefs.set_value("size", size_id)
			main._restyle_overlays()
			var top := {} # the tallest text of this profile and size, for its picture
			for lang in LANGS:
				var t: Dictionary = texts[lang]
				for key in t:
					if not str(key).begins_with("note.") and key != "npc.busy":
						continue
					var raw := filled(t, lang, key)
					paint(main, raw)
					painted += 1
					judge(main, raw, "%s %s %s %s" % [p[0], size_id, lang, key], lang, key)
					var h: float = main.notice.size.y
					if top.is_empty() or h > top.h:
						top = {"h": h, "raw": raw, "lang": lang, "key": key}
			print("NF tallest %s %s: %s %s %.0f units" % [p[0], size_id, top.lang, top.key, top.h])
			if shots != "" and size_id != "normal" and (size_id == "xlarge" or p[0] in ["portrait", "landscape"]):
				paint(main, top.raw)
				for i in 4:
					await process_frame
				if main.gamepad.toast_panel != null:
					main.gamepad.toast_panel.hide()
				await process_frame
				await RenderingServer.frame_post_draw
				DirAccess.make_dir_recursive_absolute(shots)
				root.get_texture().get_image().save_png(shots.path_join("notice-%s-%s.png" % [p[0], size_id]))
		await drop(main)
	for lang in worst:
		print("NF worst %s: %s, %d lines, %d chars: %s" % [lang, worst[lang][2], worst[lang][0], worst[lang][1], worst[lang][3].replace("\n", " / ")])
	for f in fails:
		print("NF FAIL %s | %s" % [f, fails[f]])
	print("NF painted %d, smallest text %d px" % [painted, smallest])
	print("NF done (%d failed)" % fails.size())
	quit(1 if fails.size() > 0 else 0)


func paint(main: Node, raw: String) -> void:
	main._panel_notice(raw)
	main.invite_key = ""
	main._update_partner(false)


func judge(main: Node, raw: String, where: String, lang: String, key: String) -> void:
	var l: Label = main.notice.label
	var wanted := NoticeFilter.clean(raw)
	if wanted.replace("****", "QK7P") != raw:
		bad("filter " + where, "%d chars: %s" % [raw.length(), wanted])
	if not main.notice.visible or l.text != wanted:
		bad("shown " + where, l.text)
		return
	var lines := l.get_line_count()
	var px := l.get_theme_font_size("font_size")
	smallest = mini(smallest, px)
	if px < 14:
		bad("small " + where, "%d px" % px)
	if not worst.has(lang) or raw.length() > worst[lang][1]:
		worst[lang] = [lines, raw.length(), key, raw]
	var box: Rect2 = main.notice.get_global_rect()
	if l.get_visible_line_count() < lines:
		bad("lines " + where, "%d of %d shown" % [l.get_visible_line_count(), lines])
	if not box.grow(0.5).encloses(l.get_global_rect()):
		bad("inside " + where, "%s in %s" % [l.get_global_rect(), box])
	if not Rect2(Vector2.ZERO, view()).grow(0.5).encloses(box):
		bad("view " + where, "%s in %s" % [box, view()])
	if main.pad != null and main.pad.visible:
		for k: Control in main.pad.controls.values():
			if k.visible and k.get_global_rect().grow(-0.5).intersects(box):
				bad("keys " + where, "%s on %s %s" % [box, k.name, k.get_global_rect()])
	var r: Rect2 = main.screen.get_global_rect()
	var s := minf(r.size.x / 240.0, r.size.y / 160.0)
	var shown := Rect2(r.position + (r.size - Vector2(240, 160) * s) / 2.0, Vector2(240, 160) * s)
	var game_box := Rect2(shown.position.x, shown.position.y + shown.size.y * GAME_BOX_TOP, shown.size.x, shown.size.y * (1.0 - GAME_BOX_TOP))
	if game_box.grow(-0.5).intersects(box):
		bad("gamebox " + where, "%s over %s" % [box, game_box])
