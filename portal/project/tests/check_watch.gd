# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const State := preload("res://watch_state.gd")
const WatchPanel := preload("res://watch_panel.gd")
const Lang := preload("res://lang.gd")

var failed := 0
var count := 0


class FakeCore extends RefCounted:
	var lua: Array[String] = []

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

	func run_lua(code: String) -> bool:
		lua.append(code)
		return true

	func unload() -> void:
		pass


const MID := {"who": "Ana", "state": "on",
	"m": [{"b": 0, "n": "MUDKIP", "s": 277, "l": 20, "h": 31, "x": 60, "t": "psn"}, {"b": 1, "n": "ZIGZAGOON", "s": 16, "l": 2, "h": 13, "x": 13, "t": ""}],
	"tx": ["Wild ZIGZAGOON appeared!", "Go! MUDKIP!", "MUDKIP used TACKLE!"]}
const ENDED := {"who": "Ana", "state": "ended", "o": "won",
	"m": [{"b": 0, "n": "MUDKIP", "s": 277, "l": 20, "h": 31, "x": 60, "t": ""}, {"b": 1, "n": "ZIGZAGOON", "s": 16, "l": 2, "h": 0, "x": 13, "t": ""}],
	"tx": ["Wild ZIGZAGOON fainted!", "MUDKIP gained 40 EXP. Points!"]}
const REFUSED := {"who": "Ana", "state": "refused"}


func ok(name: String, cond: bool, detail: String = "") -> void:
	count += 1
	print("WATCH %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _initialize() -> void:
	var mode := "state"
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		mode = args[0]
	var lang := OS.get_environment("COOP_PORTAL_LANG")
	Lang.set_code(lang if lang != "" else "en")
	if mode == "state":
		state_rows()
	else:
		if OS.get_environment("COOP_PORTAL_CFG") == "":
			printerr("check_watch: set COOP_PORTAL_CFG to a scratch cfg")
			quit(2)
			return
		if mode == "card":
			await card_rows()
		else:
			await shots()
	print("WATCH done failed=%d" % failed)
	quit(failed)


func state_rows() -> void:
	var s := State.new()
	ok("starts_inactive", not s.active and s.take_status({}) == false)
	ok("a_status_without_watch_changes_nothing", not s.take_status({"in_room": true}) and s.rev == 0)
	ok("on_is_taken", s.take_status({"watch": MID}) and s.active and s.state == "on" and s.who == "Ana" and s.mons.size() == 2 and s.lines.size() == 3)
	ok("the_same_status_is_no_change", not s.take_status({"watch": MID}))
	var r := s.rev
	var hp := MID.duplicate(true)
	hp["m"][0]["h"] = 10
	ok("an_hp_change_redraws", s.take_status({"watch": hp}) and s.rev == r + 1 and int(s.mons[0].h) == 10)
	ok("hp_fraction", absf(State.frac(s.mons[0]) - 10.0 / 60.0) < 0.001)
	ok("ended_keeps_the_last_view_and_result", s.take_status({"watch": ENDED}) and s.state == "ended" and s.outcome == "won")
	ok("refused_state", s.take_status({"watch": REFUSED}) and s.state == "refused" and s.mons.is_empty())
	ok("no_watch_closes_it", s.take_status({}) and not s.active and s.mons.is_empty())
	var bad := {"watch": {"who": "X", "state": "zzz", "m": [{"b": 9, "n": "A", "l": -4, "h": 999, "x": 5}, 7, {"b": 1}, {"b": 0}], "tx": ["a", 3, null, "b", "c", "d", "e", "f"]}}
	s.take_status(bad)
	ok("an_unknown_state_waits", s.state == "waiting")
	ok("hostile_rows_are_bounded", s.mons.size() <= 2 and int(s.mons[0].b) <= 1 and int(s.mons[0].l) >= 0 and int(s.mons[0].h) <= int(s.mons[0].x), JSON.stringify(s.mons))
	ok("text_lines_are_bounded", s.lines.size() <= 4, str(s.lines.size()))


func find_named(n: Node, nm: String, out: Array) -> Array:
	if n.name == nm:
		out.append(n)
	for c in n.get_children():
		find_named(c, nm, out)
	return out


func texts(n: Node, out: Array) -> Array:
	if n is Label:
		out.append((n as Label).text)
	elif n is Button:
		out.append((n as Button).text)
	for c in n.get_children():
		texts(c, out)
	return out


func new_main() -> Node:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.core = FakeCore.new()
	main.touch = true
	main.playing_local = true # no voice chat node in a check (its extension is not loaded headless)
	main._game_screen()
	await process_frame
	return main


func card_rows() -> void:
	var main = await new_main()
	var ov: Control = main.watch_overlay
	ok("no_panel_without_a_watch", ov != null and not ov.visible and ov.get_child_count() == 0)
	var base := {"in_room": true, "room": "AB12", "host": true, "partner": true}
	main._on_status(base.merged({"watch": MID}))
	await process_frame
	ok("panel_shows_on_a_watch", ov.visible and find_named(ov, "watch_card", []).size() == 1)
	var all := texts(ov, [])
	ok("title_names_the_fighter", "Watching Ana's battle" in all, str(all))
	ok("both_mons_and_their_hp", find_named(ov, "watch_mon_0", []).size() == 1 and find_named(ov, "watch_mon_1", []).size() == 1 and "HP 31 / 60" in all and "HP 13 / 13" in all, str(all))
	ok("names_and_levels", "MUDKIP  Lv 20" in all and "ZIGZAGOON  Lv 2" in all, str(all))
	ok("status_tag", "Poisoned" in all, str(all))
	ok("battle_text_lines", find_named(ov, "watch_line_2", []).size() == 1 and "MUDKIP used TACKLE!" in all, str(all))
	var bar: ProgressBar = find_named(ov, "watch_hp_0", [])[0]
	ok("hp_bar_value", int(bar.value) == 31 and int(bar.max_value) == 60)
	var shown := ov.get_child(0)
	var hp := MID.duplicate(true)
	hp["m"][0]["h"] = 12
	main._on_status(base.merged({"watch": hp}))
	await process_frame
	ok("an_hp_change_rebuilds_the_card", ov.get_child(0) != shown and int((find_named(ov, "watch_hp_0", [])[0] as ProgressBar).value) == 12)
	var again := ov.get_child(0)
	main._on_status(base.merged({"watch": hp}))
	await process_frame
	ok("the_same_status_keeps_the_card", ov.get_child(0) == again)
	main._on_status(base.merged({"watch": ENDED}))
	await process_frame
	all = texts(ov, [])
	ok("ended_shows_the_result", "Won the battle" in all and "The battle is over." in all, str(all))
	main._on_status(base.merged({"watch": REFUSED}))
	await process_frame
	all = texts(ov, [])
	ok("refused_says_so_and_has_no_mons", "Ana does not want to be watched." in all and find_named(ov, "watch_mon_0", []).size() == 0, str(all))
	var core: FakeCore = main.core
	var btn: Button = find_named(ov, "watch_close", [])[0]
	btn.pressed.emit()
	await process_frame
	ok("close_runs_watch_stop", core.lua.has("coop.watch_stop()"), str(core.lua))
	ok("close_hides_the_panel", not ov.visible and ov.get_child_count() == 0)
	main._on_status(base.merged({"watch": MID}))
	main._on_status(base)
	await process_frame
	ok("a_status_without_watch_closes_it", not ov.visible)
	var codes := ["es", "fr", "de", "it"]
	for c in codes:
		Lang.set_code(c)
		var s := State.new()
		s.take_status({"watch": ENDED})
		var t := texts(WatchPanel.build(s, func(): pass), [])
		ok("translated_" + c, not ("Won the battle" in t) and not ("The battle is over." in t) and t.size() >= 4, str(t))
	Lang.set_code("en")


func shots() -> void:
	var out_dir := OS.get_environment("COOP_SHOTS_OUT")
	var parsed: Variant = JSON.parse_string(OS.get_environment("COOP_SHOTS_INFO"))
	if out_dir == "" or not parsed is Dictionary:
		printerr("check_watch: run it through node portal/watch-shots.mjs")
		failed += 1
		return
	DirAccess.make_dir_recursive_absolute(out_dir)
	var tag := "%s-%s" % [parsed.get("tag", "shot"), Lang.code]
	var main = await new_main()
	var base := {"in_room": true, "room": "AB12", "host": true, "partner": true}
	var fixtures := [["1-no-battle", {}], ["2-mid-battle", {"watch": MID}], ["3-ended", {"watch": ENDED}], ["4-refused", {"watch": REFUSED}]]
	for f in fixtures:
		main._on_status(base.merged(f[1]))
		for i in 6:
			await process_frame
		await RenderingServer.frame_post_draw
		var rw := find_named(main.watch_overlay, "watch_mons", [])
		if not rw.is_empty():
			print("WATCH row %s vertical=%s w=%s" % [f[0], rw[0].vertical, rw[0].size.x])
		root.get_texture().get_image().save_png(out_dir.path_join("watch-%s-%s.png" % [f[0], tag]))
		count += 1
