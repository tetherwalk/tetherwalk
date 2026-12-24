# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const State := preload("res://watch_state.gd")
const WatchPanel := preload("res://watch_panel.gd")
const UIScale := preload("res://ui_scale.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const Settings := preload("res://settings.gd")
const SetupAssistant := preload("res://setup.gd")

# name, window pixels, density (dpi), a touch device
const SCREENS := [["upright", 412, 915, 160, true], ["lying", 915, 412, 160, true], ["tablet", 1024, 768, 160, true],
	["desk720", 1280, 720, 96, false], ["desk1080", 1920, 1080, 96, false]]
# name, the "UI size" setting, the text size in %
const TEXTS := [["normal", "normal", 100], ["largest", "large", 130]]
const LONG := {"who": "Maximilian", "state": "on",
	"m": [{"b": 0, "n": "CRAWDAUNTS", "s": 327, "l": 100, "h": 301, "x": 360, "t": "tox"}, {"b": 1, "n": "MASQUERAIN", "s": 312, "l": 100, "h": 113, "x": 313, "t": "par"}],
	"tx": ["Go! CRAWDAUNTS!", "Wild MASQUERAIN used STRING SHOT! CRAWDAUNTS's SPEED harshly fell!"]}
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

	func get_image() -> Image: # a stand-in picture: grass, a figure, and the game's text box over its bottom 48 lines
		var p := Image.create(240, 160, false, Image.FORMAT_RGBA8)
		p.fill(Color(0.35, 0.6, 0.35))
		p.fill_rect(Rect2i(112, 64, 16, 24), Color(0.8, 0.3, 0.2))
		p.fill_rect(Rect2i(0, 112, 240, 48), Color(0.95, 0.95, 0.95))
		for i in 2:
			p.fill_rect(Rect2i(12, 122 + i * 16, 160 - i * 50, 6), Color(0.2, 0.2, 0.25))
		return p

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
		elif mode == "layout":
			await layout_rows()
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
	ok("the_partners_name_is_the_tag", _text_of(ov, "watch_tag_0") == "Ana" and _text_of(ov, "watch_tag_1") == "Foe", str(all))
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
	ok("ended_shows_the_result", "Won the battle" in all, str(all))
	main._on_status(base.merged({"watch": REFUSED}))
	await process_frame
	all = texts(ov, [])
	ok("refused_says_so_and_has_no_mons", "Ana does not want to be watched." in all.map(func(t): return (t as String).replace("\n", " ")) and find_named(ov, "watch_mon_0", []).size() == 0, str(all))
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
	var codes := Lang.CODES.slice(1)
	for c in codes:
		Lang.set_code(c)
		var s := State.new()
		s.take_status({"watch": ENDED})
		var t := texts(WatchPanel.build(s, func(): pass), [])
		ok("translated_" + c, not ("Won the battle" in t) and not ("The battle is over." in t) and not ("Small card" in t and c != "en") and t.size() >= 4, str(t))
	Lang.set_code("en")


func _text_of(n: Node, nm: String) -> String:
	var found := find_named(n, nm, [])
	return (found[0] as Label).text if not found.is_empty() else ""


func _wait(frames: int) -> void:
	for i in frames:
		await process_frame


## The game screen as on one of SCREENS, with one of TEXTS
func screen_main(sc: Array, tx: Array) -> Node:
	await _wait(10) # a window that has just started takes its size late
	UIScale.fake = UIScale.parse_fake("w=%d,h=%d,dpi=%d,handheld=%d" % [sc[1], sc[2], sc[3], 1 if sc[4] else 0])
	root.size = Vector2i(sc[1], sc[2])
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	if main.setup_screen != null:
		main.setup_screen.finished.emit(SetupAssistant.DONE)
		await process_frame
	Settings.set_ui_size(main.cfg, tx[1])
	UiPrefs.set_value("text_scale", tx[2])
	UiPrefs.apply()
	main.core = FakeCore.new()
	main.touch = sc[4]
	main.playing_local = true
	main.lobby.hide()
	main._game_screen()
	main._fit_scale()
	await _wait(4)
	return main


func drop(main: Node) -> void:
	main.queue_free()
	await _wait(2)


func card_of(main: Node) -> Control:
	var found := find_named(main.watch_overlay, "watch_card", [])
	return found[0] if not found.is_empty() else null


func status(main: Node, watch: Variant) -> void:
	var st := {"in_room": true, "room": "AB12", "host": true, "partner": true}
	if watch != null:
		st["watch"] = watch
	main._on_status(st)
	await _wait(3)


## What the card covers that it must not: the game's text box (the bottom 48 of its 160 lines), a touch control, outside the safe frame
func covered(main: Node) -> String:
	var card := card_of(main)
	if card == null:
		return "no card"
	var r := card.get_global_rect()
	var pic: Rect2 = main.screen.get_global_rect()
	var out: Array = []
	if r.intersects(Rect2(pic.position.x, pic.position.y + pic.size.y * 0.7, pic.size.x, pic.size.y * 0.3)):
		out.append("text box")
	if main.pad != null and main.pad.visible:
		for n in main.pad.controls:
			var c: Control = main.pad.controls[n]
			if c.visible and r.intersects(c.get_global_rect()):
				out.append(n)
	if not main.game_ctl._safe().grow(0.5).encloses(r):
		out.append("safe frame")
	return "" if out.is_empty() else "%s card=%s picture=%s view=%s" % [out, r, pic, main.watch_overlay.size]


## The Control of the watch overlay under the pointer at `at` (a mouse move there), null when the game keeps the pointer
func hovered(main: Node, at: Vector2) -> Control:
	var ev := InputEventMouseMotion.new()
	ev.position = at
	ev.global_position = at
	root.push_input(ev, true)
	var c := root.gui_get_hovered_control()
	return c if c != null and (c == main.watch_overlay or main.watch_overlay.is_ancestor_of(c)) else null


func click(at: Vector2) -> void:
	for down in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = down
		ev.position = at
		ev.global_position = at
		root.push_input(ev, true)
	await _wait(4)


func joy(button: int) -> void:
	for down in [true, false]:
		var ev := InputEventJoypadButton.new()
		ev.button_index = button
		ev.pressed = down
		Input.parse_input_event(ev)
		await _wait(2)


## The joypad button that is the menus' A (ui_accept) or back (ui_cancel): the GBA's A and B as the controller settings have them
func pad_button(action: String) -> int:
	for e in InputMap.action_get_events(action):
		if e is InputEventJoypadButton:
			return (e as InputEventJoypadButton).button_index
	return -1


func layout_rows() -> void:
	(WatchPanel as GDScript).set("result_seconds", 30.0)
	for sc: Array in SCREENS:
		for tx: Array in TEXTS:
			var main = await screen_main(sc, tx)
			var tag := "%s_%s" % [sc[0], tx[0]]
			for c: String in ["en", "de", "ru"]:
				Lang.set_code(c)
				for f: Array in [["mid", MID], ["long", LONG], ["ended", ENDED], ["refused", REFUSED], ["waiting", {"who": "Maximilian", "state": "waiting"}]]:
					await status(main, null)
					await status(main, f[1])
					var why := covered(main)
					ok("free_%s_%s_%s" % [tag, c, f[0]], why == "", why)
			Lang.set_code("en")
			await status(main, MID)
			var card := card_of(main)
			var small: float = card.size.x * card.size.y / (main.watch_overlay.size.x * main.watch_overlay.size.y)
			ok("the_card_is_small_" + tag, small < 0.3, "%.2f %s" % [small, card.get_global_rect()])
			ok("the_partners_name_is_the_tag_" + tag, _text_of(main.watch_overlay, "watch_tag_0") == "Ana")
			if (sc[0] as String).begins_with("desk"): # the band beside the picture is narrow and tall: the line wraps, it is not cut
				var said: String = (MID.tx as Array).back()
				var shown := _text_of(main.watch_overlay, "watch_line_%d" % ((MID.tx as Array).size() - 1)).replace("\n", " ")
				ok("the_battle_line_reads_whole_" + tag, shown == said, shown)
				await status(main, REFUSED)
				var no := _text_of(main.watch_overlay, "watch_headline").replace("\n", " ")
				ok("the_refusal_reads_whole_" + tag, no == "Ana does not want to be watched.", no)
				await status(main, MID)
			var pic: Rect2 = main.screen.get_global_rect()
			var free_point := Vector2(pic.get_center().x, pic.position.y + pic.size.y * 0.85)
			ok("the_pointer_passes_outside_the_card_" + tag, hovered(main, free_point) == null, str(hovered(main, free_point)))
			if main.pad != null:
				var a: Control = main.pad.controls["A"]
				main.pad.press(7, a.get_global_rect().get_center(), Time.get_ticks_msec())
				ok("a_touch_key_works_under_the_watch_" + tag, main.pad.mask != 0)
				main.pad.lift(7)
			await drop(main)
	await behaviour_rows()


func behaviour_rows() -> void:
	var main = await screen_main(SCREENS[0], TEXTS[0])
	var core: FakeCore = main.core
	Lang.set_code("en")
	await status(main, MID)
	var takes: Array = main.watch_overlay.find_children("*", "Control", true, false).filter(func(c): return (c as Control).focus_mode != Control.FOCUS_NONE)
	ok("nothing_in_the_card_takes_the_focus", takes.is_empty(), str(takes))
	await joy(pad_button("ui_accept"))
	ok("a_pads_a_does_not_close_it", main.watch_state.active and not core.lua.has("coop.watch_stop()"), str(core.lua))
	await status(main, null)
	await status(main, MID)
	var card := card_of(main)
	await click(card.get_global_rect().position + Vector2(20, 20))
	card = card_of(main)
	ok("a_tap_opens_the_full_card", card != null and card.size.is_equal_approx(main.watch_overlay.size) and find_named(card, "watch_smaller", []).size() == 1, str(card.size if card else null))
	await status(main, null)
	await status(main, MID)
	card = card_of(main)
	ok("the_full_card_is_remembered", card != null and card.size.is_equal_approx(main.watch_overlay.size))
	await click(Vector2(30, 30))
	card = card_of(main)
	ok("another_tap_brings_the_small_one", card != null and card.size.y < main.watch_overlay.size.y * 0.5 and find_named(card, "watch_smaller", []).is_empty(), str(card.size if card else null))
	await joy(pad_button("ui_cancel"))
	ok("back_under_the_small_card_is_the_games", main.watch_state.active and not core.lua.has("coop.watch_stop()"), str(core.lua))
	main.watch_state.full = true
	await joy(pad_button("ui_cancel"))
	ok("back_makes_the_full_card_small", main.watch_state.active and not main.watch_state.full and not core.lua.has("coop.watch_stop()"), str(core.lua))
	main.menu_ctl._toggle_menu()
	await _wait(2)
	var stop: Array = main.menu_box.find_children("*", "Button", true, false).filter(func(b): return b.text == "Stop watching")
	ok("the_menu_can_stop_it", stop.size() == 1)
	if stop.size() == 1:
		stop[0].pressed.emit()
	await _wait(2)
	ok("the_menu_stops_it", not main.watch_state.active and not main.menu.visible and core.lua.has("coop.watch_stop()"), str(core.lua))
	core.lua.clear()
	(WatchPanel as GDScript).set("result_seconds", 0.3)
	await status(main, ENDED)
	ok("the_result_is_shown_first", main.watch_overlay.visible and _text_of(main.watch_overlay, "watch_result") == "Won the battle")
	await create_timer(0.8).timeout
	await _wait(2)
	ok("it_closes_by_itself_after_the_result", not main.watch_overlay.visible and core.lua.has("coop.watch_stop()"), str(core.lua))
	await drop(main)


# One PNG per screen, theme, text size and state: <screen>-<theme>-<text>-<state>-<lang>.png. COOP_SHOTS_INFO = {"screen": <name in SCREENS>}
func shots() -> void:
	var out_dir := OS.get_environment("COOP_SHOTS_OUT")
	var parsed: Variant = JSON.parse_string(OS.get_environment("COOP_SHOTS_INFO"))
	var found := SCREENS.filter(func(e): return parsed is Dictionary and e[0] == parsed.get("screen"))
	if out_dir == "" or found.is_empty():
		printerr("check_watch: run it through node portal/watch-shots.mjs")
		failed += 1
		return
	DirAccess.make_dir_recursive_absolute(out_dir)
	(WatchPanel as GDScript).set("result_seconds", 600.0)
	var sc: Array = found[0]
	var fixtures := [["mid", MID], ["long", LONG], ["ended", ENDED], ["refused", REFUSED]]
	for tx: Array in TEXTS:
		var main = await screen_main(sc, tx)
		for theme: String in ["dark", "light"]:
			UiPrefs.choose_theme(theme)
			for f: Array in fixtures + ([["full", MID]] if tx[0] == "normal" else []):
				main.watch_state.full = f[0] == "full"
				await status(main, null)
				await status(main, f[1])
				await RenderingServer.frame_post_draw
				root.get_texture().get_image().save_png(out_dir.path_join("%s-%s-%s-%s-%s.png" % [sc[0], theme, tx[0], f[0], Lang.code]))
				count += 1
		await drop(main)
