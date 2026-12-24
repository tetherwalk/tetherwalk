# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Lang := preload("res://lang.gd")
const Seats := preload("res://seats.gd")
const TwoPlayers := preload("res://two_players.gd")
const Layouts := preload("res://seat_layouts.gd")
const Router := preload("res://seat_router.gd")
const Portal := preload("res://portal.gd")
const BetaScope := preload("res://beta_scope.gd")
const BattleLink := preload("res://battle_link.gd")

var failed := 0
var checks := 0
var shell: Control = null


func _initialize() -> void:
	BetaScope.active = false
	run()


func ok(name: String, cond: bool, detail := "") -> void:
	checks += 1
	print("TP %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail.substr(0, 300)])
	if not cond:
		failed += 1


func pad_event(dev: int, pressed := true) -> InputEventJoypadButton:
	var e := InputEventJoypadButton.new()
	e.device = dev
	e.button_index = JOY_BUTTON_A
	e.pressed = pressed
	return e


func run() -> void:
	var scratch := ProjectSettings.globalize_path("user://w4-" + str(OS.get_process_id()))
	DirAccess.make_dir_recursive_absolute(scratch)
	Seats.base = scratch
	Seats.proc_dir = ""
	var first: Node = load("res://main.tscn").instantiate()
	root.add_child(first)
	await process_frame
	ok("opener_is_set_for_settings", TwoPlayers.opener.is_valid())
	var why := TwoPlayers.enter(first)
	ok("enter_starts", why == "", why)
	shell = TwoPlayers.active
	ok("shell_is_active", shell != null and is_instance_valid(shell))
	if shell == null:
		print("TP done (%d checks, %d failed)" % [checks, failed])
		quit(1)
		return
	await process_frame
	await process_frame
	ok("enter_twice_is_busy", TwoPlayers.enter(first) == "busy")
	ok("two_seats_hosted", shell.mains.size() == 2 and shell.mains[0] == first and shell.mains[1].seat == 2)
	ok("seat1_is_the_process_seat", first.seat == 0 and Seats.seat == 1 and Seats.cur() == 1, "%d %d %d" % [first.seat, Seats.seat, Seats.cur()])
	ok("seat2_holds_its_lock", Seats.taken(2))
	ok("seats_live_in_their_own_windows", first.get_window() == shell.ports[0] and shell.mains[1].get_window() == shell.ports[1] and shell.ports[0] != shell.ports[1])
	ok("current_seat_is_not_left_on_seat_2", Seats.current == 0, str(Seats.current))
	# the shell took over the root window's scaling
	ok("root_scale_is_the_shells", root.content_scale_mode == Window.CONTENT_SCALE_MODE_DISABLED and is_equal_approx(root.content_scale_factor, 1.0))
	layouts()
	one_view()
	pads()
	keyboard()
	audio()
	pairs()
	hosted_state()
	third_seat_hook()
	await trio()
	phone_inset()
	print("TP done (%d checks, %d failed)" % [checks, failed])
	for m in shell.mains:
		m.core = null
	Seats.release()
	quit(1 if failed > 0 else 0)


func layouts() -> void:
	for sz in [Vector2(1920, 1080), Vector2(2560, 1440), Vector2(1366, 768)]:
		var tag := "%dx%d" % [sz.x, sz.y]
		shell.show_split("auto", sz)
		var a: Rect2 = shell.rects[0]
		var b: Rect2 = shell.rects[1]
		ok("auto_%s_is_side_by_side" % tag, a == Rect2(0, 0, sz.x / 2, sz.y) and b == Rect2(sz.x / 2, 0, sz.x / 2, sz.y), "%s %s" % [a, b])
		ok("auto_%s_seat_windows_fill_their_views" % tag, shell.ports[0].size == Vector2i(a.size) and shell.ports[1].size == Vector2i(b.size))
		ok("auto_%s_views_are_placed" % tag, shell.views[0].position == a.position and shell.views[1].position == b.position and shell.views[1].size == b.size, "%s %s %s %s" % [shell.views[0].size, a, shell.views[1].position, shell.views[1].size])
		ok("auto_%s_both_shown" % tag, shell.views[0].visible and shell.views[1].visible)
		ok("auto_%s_ui_units_are_usable" % tag, shell.seat_units(0).x >= 300 and shell.seat_units(0).y >= 300, str(shell.seat_units(0)))
		shell.show_split("stacked", sz)
		a = shell.rects[0]
		b = shell.rects[1]
		ok("stacked_%s" % tag, a == Rect2(0, 0, sz.x, sz.y / 2) and b == Rect2(0, sz.y / 2, sz.x, sz.y / 2), "%s %s" % [a, b])
		shell.show_split("side", sz)
		ok("side_%s_forced" % tag, shell.rects[0].size == Vector2(sz.x / 2, sz.y))
	shell.show_split("auto", Vector2(1000, 800)) # a squarish window stacks by itself
	ok("auto_squarish_window_stacks", shell.rects[0].size == Vector2(1000, 400) and shell.rects[1].position == Vector2(0, 400))
	shell.apply([Rect2(0, 0, 800, 600), Rect2()])
	ok("empty_rect_hides_a_seat_but_it_keeps_running", not shell.views[1].visible and shell.inputs[1].render_target_update_mode == SubViewport.UPDATE_DISABLED and is_instance_valid(shell.mains[1]))
	shell.show_split("auto", Vector2(1920, 1080))
	ok("layout_comes_back", shell.views[1].visible and shell.inputs[1].render_target_update_mode == SubViewport.UPDATE_ALWAYS)
	ok("one_view_is_a_function_of_the_layouts_only", Layouts.one_view(Vector2(1920, 1080), 2, [1]).size() > 0)


func pads() -> void:
	shell.pads.clear()
	shell.router.pad_seat.clear()
	shell.add_pad(0, "Pad A", "00000000000000000000000000000000")
	shell.add_pad(1, "Pad B", "11111111111111111111111111111111")
	shell.auto_assign()
	var r: Router = shell.router
	ok("pads_go_to_seats_in_order", r.pad_seat.get(0) == 0 and r.pad_seat.get(1) == 1, str(r.pad_seat))
	ok("pad_event_routes_to_its_seat", r.target(pad_event(0)) == 0 and r.target(pad_event(1)) == 1)
	ok("unknown_pad_goes_nowhere", r.target(pad_event(7)) == Router.TARGET_NOBODY)
	var g1 = shell.mains[0].gamepad
	var g2 = shell.mains[1].gamepad
	ok("seat1_gamepad_lists_only_its_pad", g1.devices.keys() == [0], str(g1.devices.keys()))
	ok("seat2_gamepad_lists_only_its_pad", g2.devices.keys() == [1], str(g2.devices.keys()))
	ok("filters_are_per_seat", g1._takes(0) and not g1._takes(1) and g2._takes(1) and not g2._takes(0))
	# routed events reach only the seat's viewport
	var before: int = shell.routed
	shell._input(pad_event(1))
	ok("shell_pushes_the_event_into_one_seat", shell.routed == before + 1)
	# swap by the "press a button" queue
	shell.start_claims()
	ok("claim_queue_starts_with_player_1", shell.claiming_seat() == 0 and shell.router.pad_seat.is_empty() and g1.devices.is_empty() and g2.devices.is_empty())
	shell._input(pad_event(1)) # the pad B is pressed first: it becomes player 1's
	shell._process(0.016)
	ok("first_press_is_player_1", shell.router.pad_seat.get(1) == 0 and shell.claiming_seat() == 1, str(shell.router.pad_seat))
	shell._input(pad_event(0))
	shell._process(0.016)
	ok("second_press_is_player_2", shell.router.pad_seat.get(0) == 1 and shell.claiming_seat() == -1)
	ok("swapped_pads_follow", g1.devices.keys() == [1] and g2.devices.keys() == [0], "%s %s" % [g1.devices.keys(), g2.devices.keys()])
	ok("claiming_press_is_swallowed", shell.router.target(pad_event(0, false)) == 1 and shell.routed >= before + 1)
	shell.router.release(0) # a pad is unplugged
	shell.pads.erase(0)
	shell.sync_pads()
	ok("unplugged_pad_leaves_its_seat", g2.devices.is_empty() and g1.devices.keys() == [1], "%s %s" % [g1.devices.keys(), g2.devices.keys()])
	shell.add_pad(0, "Pad A", "00000000000000000000000000000000")
	shell.router.pad_seat[0] = 1
	shell.sync_pads()
	ok("current_seat_clean_after_sync", Seats.current == 0)
	# both controllers unplugged, player 2's plugged in first: each one goes back to its player
	r.pad_seat.clear()
	shell.auto_assign()
	shell.drop_pad(0)
	shell.drop_pad(1)
	shell.add_pad(0, "Pad B", "11111111111111111111111111111111")
	shell.auto_assign()
	ok("a_pad_that_comes_back_keeps_its_player", r.pad_seat == {0: 1}, str(r.pad_seat))
	shell.add_pad(1, "Pad A", "00000000000000000000000000000000")
	shell.auto_assign()
	ok("so_does_the_other", r.pad_seat == {0: 1, 1: 0}, str(r.pad_seat))
	# two of the same model: nothing tells them apart, they go in order as before
	shell.pads[1].guid = shell.pads[0].guid
	shell.drop_pad(0)
	shell.drop_pad(1)
	shell.add_pad(0, "Pad B", "11111111111111111111111111111111")
	shell.auto_assign()
	ok("two_of_a_model_go_in_order", r.pad_seat == {0: 0}, str(r.pad_seat))
	shell.pads.clear()
	r.pad_seat.clear()
	shell.add_pad(0, "Pad A", "00000000000000000000000000000000")
	shell.add_pad(1, "Pad B", "11111111111111111111111111111111")
	r.pad_seat[0] = 1
	r.pad_seat[1] = 0
	shell.sync_pads()


func keyboard() -> void:
	var k := InputEventKey.new()
	k.keycode = KEY_A
	k.pressed = true
	shell.set_keyboard_seat(0)
	ok("keyboard_to_player_1", shell.router.target(k) == 0 and shell.mains[0].gamepad.keyboard_owner and not shell.mains[1].gamepad.keyboard_owner)
	shell.set_keyboard_seat(1)
	var k2 := InputEventKey.new()
	k2.keycode = KEY_A
	k2.pressed = true
	ok("keyboard_to_player_2", shell.router.target(k2) == 1 and not shell.mains[0].gamepad.keyboard_owner and shell.mains[1].gamepad.keyboard_owner)
	shell.set_keyboard_seat(-1)
	var k3 := InputEventKey.new()
	k3.keycode = KEY_A
	ok("keyboard_to_nobody", shell.router.target(k3) == Router.TARGET_NOBODY and not shell.mains[0].gamepad.keyboard_owner and not shell.mains[1].gamepad.keyboard_owner)
	shell.set_keyboard_seat(0)


func audio() -> void:
	var i1 := AudioServer.get_bus_index("P1")
	var i2 := AudioServer.get_bus_index("P2")
	# each seat sends to the game volume bus (sound_prefs.gd), which sends to Master
	ok("buses_exist", i1 >= 0 and i2 >= 0 and AudioServer.get_bus_send(i1) == &"GameVol" and AudioServer.get_bus_send(i2) == &"GameVol")
	ok("seats_use_their_bus", shell.mains[0].audio_bus == "P1" and shell.mains[1].audio_bus == "P2")
	shell.set_audio("p1")
	ok("audio_p1_mutes_p2", not AudioServer.is_bus_mute(i1) and AudioServer.is_bus_mute(i2))
	shell.set_audio("p2")
	ok("audio_p2_mutes_p1", AudioServer.is_bus_mute(i1) and not AudioServer.is_bus_mute(i2))
	shell.set_audio("both")
	ok("audio_both_mutes_none", not AudioServer.is_bus_mute(i1) and not AudioServer.is_bus_mute(i2))
	shell.mains[1].set_audio_bus("P2")
	var p := AudioStreamPlayer.new()
	shell.mains[1].audio_player = p
	shell.mains[1].set_audio_bus("P2")
	ok("a_running_player_follows_the_bus", p.bus == &"P2")
	shell.mains[1].audio_player = null
	p.free()


# The menus: every pad has its own A / B pair (its seat's layout), nobody's menu answers to the other seat's pad
func pairs() -> void:
	var accept_devs := []
	for e in InputMap.action_get_events("ui_accept"):
		if e is InputEventJoypadButton or e is InputEventJoypadMotion:
			accept_devs.append(e.device)
	accept_devs.sort()
	ok("menu_pairs_one_event_per_device", accept_devs == [0, 1], str(accept_devs))
	var cancel_devs := []
	for e in InputMap.action_get_events("ui_cancel"):
		if e is InputEventJoypadButton or e is InputEventJoypadMotion:
			cancel_devs.append(e.device)
	cancel_devs.sort()
	ok("menu_pairs_cancel_per_device", cancel_devs == [0, 1], str(cancel_devs))
	ok("no_generic_pad_event_left", not InputMap.action_get_events("ui_accept").any(func(e): return (e is InputEventJoypadButton) and e.device == -1))


func hosted_state() -> void:
	var m2: Node = shell.mains[1]
	Seats.current = 0
	ok("seat2_files_differ_from_seat1", m2.config_path != shell.mains[0].config_path or OS.get_environment("COOP_PORTAL_CFG") != "")
	ok("play_together_needs_a_rom", shell.play_together() == "no_rom")
	ok("quit_both_exists", shell.has_method("quit_both"))


func third_seat_hook() -> void:
	ok("a_third_seat_is_one_more_entry", shell.MAX_SEATS >= 2 and Layouts.split(Vector2(1920, 1080), 3).size() == 3 and shell.BUSES.size() >= 3)


func need(why: String) -> void:
	shell.mains[1].status = {"ov": {"me": why}} if why != "" else {}


func one_view() -> void:
	var cases := {"1920x1080": ["column", Vector2(1920, 1080)], "2560x1440": ["column", Vector2(2560, 1440)], "1366x768": ["corner", Vector2(1366, 768)]}
	for tag in cases:
		var kind: String = cases[tag][0]
		var sz: Vector2 = cases[tag][1]
		need("")
		shell.show_one_view(sz)
		ok("ov_%s_alone_fills_the_window" % tag, shell.ov_kind == "alone" and shell.rects[0] == Rect2(Vector2.ZERO, sz) and not shell.views[1].visible and not shell.frames[1].visible, "%s %s" % [shell.ov_kind, shell.rects])
		ok("ov_%s_alone_seat2_keeps_running" % tag, is_instance_valid(shell.mains[1]) and shell.inputs[1].render_target_update_mode == SubViewport.UPDATE_DISABLED and not shell.shown_state[1])
		# a trigger arrives by status; the shell's own frame notices it
		need("busy")
		shell._process(0.016)
		var a: Rect2 = shell.rects[0]
		var b: Rect2 = shell.rects[1]
		ok("ov_%s_inset_kind" % tag, shell.ov_kind == kind, shell.ov_kind)
		ok("ov_%s_inset_is_shown_with_its_frame" % tag, shell.views[1].visible and shell.frames[1].visible and shell.frames[1].size == b.size and shell.shown_state[1])
		ok("ov_%s_inset_window_fills_its_view" % tag, shell.ports[1].size == Vector2i(b.size.round()) and shell.ports[0].size == Vector2i(a.size.round()), "%s %s" % [shell.ports[1].size, b])
		if kind == "column":
			ok("ov_%s_column_uses_the_whole_width" % tag, a.position == Vector2.ZERO and is_equal_approx(a.size.x + b.size.x, sz.x) and b.position.x == a.end.x and is_equal_approx(a.size.y, sz.y), "%s %s" % [a, b])
			ok("ov_%s_column_inset_is_at_least_x2" % tag, b.size.x >= 480.0 and is_equal_approx(b.size.x / b.size.y, 1.5) and Rect2(Vector2.ZERO, sz).encloses(b), str(b))
		else:
			ok("ov_%s_corner_overlays_player_1" % tag, a == Rect2(Vector2.ZERO, sz) and a.encloses(b) and b.size.x >= 360.0 and b.size.x <= 480.0, "%s %s" % [a, b])
			ok("ov_%s_corner_is_a_corner_away_from_the_centre" % tag, b.position.x > sz.x / 2.0 and b.end.x <= sz.x, str(b))
		ok("ov_%s_inset_ui_units_are_usable" % tag, shell.seat_units(1).x >= 240 and shell.seat_units(1).y >= 160, str(shell.seat_units(1)))
		# a pair battle (a seat in a battle): the equal split, then back
		need("battle")
		shell._process(0.016)
		var want: Array = Layouts.split(sz, 2, "auto")
		ok("ov_%s_battle_is_the_equal_split" % tag, shell.ov_kind == "split" and shell.rects[0] == want[0] and shell.rects[1] == want[1] and not shell.frames[1].visible, "%s %s" % [shell.ov_kind, shell.rects])
		need("busy")
		shell._process(0.016)
		ok("ov_%s_split_returns_to_the_inset" % tag, shell.ov_kind == kind and shell.frames[1].visible)
		shell.set_mode("split")
		ok("ov_%s_toggle_off_is_the_split" % tag, shell.mode == "split" and shell.rects[0] == want[0] and shell.rects[1] == want[1] and not shell.frames[1].visible)
		shell.set_mode("one_view")
		ok("ov_%s_toggle_on_is_one_view" % tag, shell.mode == "one_view" and shell.ov_kind == kind and shell.frames[1].visible)
		need("")
		shell._process(0.016)
		ok("ov_%s_inset_leaves_when_not_needed" % tag, shell.ov_kind == "alone" and not shell.views[1].visible and not shell.shown_state[1])
	# the toggle is in the shell's panel with an info button and no inline explanation
	var panel: Node = shell.find_child("ShellPanel", true, false)
	var texts := []
	for l in panel.find_children("*", "Label", true, false):
		texts.append(l.text)
	ok("ov_toggle_row_has_info_button_and_no_inline_text", panel.find_child("info_button", true, false) != null and not texts.any(func(t): return t.length() > 40), str(texts))
	ok("ov_toggle_buttons_exist", panel.find_children("*", "Button", true, false).any(func(b): return b.text == Lang.t("One view")))
	ok("ov_panel_lua_and_shown_lua_calls", Portal.panel_lua(true) == "coop.panel(true)" and Portal.shown_lua(false) == "coop.shown(false)")
	need("")
	shell.show_split("auto", Vector2(1920, 1080))
	ok("ov_back_to_split_for_the_rest", shell.mode == "split" and shell.views[1].visible)


class FakeCore:
	extends RefCounted
	func get_image() -> Image:
		return Image.create(240, 160, false, Image.FORMAT_RGBA8)


func fight(i: int, role: String, watch := -1) -> void:
	var b := {"on": true, "fight": role == "fight", "seat": i}
	if watch >= 0:
		b["watch"] = watch
	shell.mains[i].status = {"battle": b} if role != "" else {}


func trio() -> void:
	shell.show_split("auto", Vector2(1920, 1080))
	ok("trio_panel_offers_a_third_player", shell.find_child("ShellPanel", true, false).find_children("*", "Button", true, false).any(func(b): return b.text == Lang.t("Add a third player")))
	shell.stage = "hosting" # the room exists with two slots: it cannot grow, so a third seat is refused (rule: add it before Play together)
	ok("trio_third_seat_refused_once_the_room_exists", shell.add_third_seat() == "started" and shell.mains.size() == 2 and shell.free_phone_seat() == -1)
	shell.stage = ""
	ok("trio_third_seat_joins", shell.add_third_seat() == "" and shell.mains.size() == 3 and shell.mains[2].seat == 3 and Seats.taken(3))
	ok("trio_no_fourth_seat", shell.add_third_seat() == "full" and shell.mains.size() == 3)
	await process_frame
	await process_frame
	ok("trio_three_windows_and_buses", shell.ports.size() == 3 and shell.ports[2] != shell.ports[0] and shell.mains[2].get_window() == shell.ports[2] and shell.BUSES.size() >= 3)
	ok("trio_keyboard_stays_with_player_1", shell.router.keyboard_seat == 0)
	var panel: Node = shell.find_child("ShellPanel", true, false)
	var names := []
	for b in panel.find_children("*", "Button", true, false):
		names.append(b.text)
	ok("trio_panel_names_player_3", names.has(Lang.t("Player %d") % 3) and names.has(Lang.t("All")) and names.has(Lang.t("Quit all")) and not names.has(Lang.t("Add a third player")), str(names))
	var texts := []
	for l in panel.find_children("*", "Label", true, false):
		texts.append(l.text)
	ok("trio_panel_keeps_info_button_and_no_inline_text", panel.find_child("info_button", true, false) != null and not texts.any(func(t): return t.length() > 40), str(texts))
	var split3: Array = Layouts.split(Vector2(1920, 1080), 3, "auto")
	shell.show_split("auto", Vector2(1920, 1080))
	ok("trio_split_has_three_views", shell.rects.size() == 3 and shell.rects[2] == split3[2] and shell.views[2].visible)
	var cases := {"1920x1080": ["column", Vector2(1920, 1080)], "1366x768": ["corner", Vector2(1366, 768)]}
	for tag in cases:
		var kind: String = cases[tag][0]
		var sz: Vector2 = cases[tag][1]
		for m in shell.mains:
			m.status = {}
		shell.show_one_view(sz)
		ok("trio_%s_alone_fills_the_window" % tag, shell.ov_kind == "alone" and shell.rects[0] == Rect2(Vector2.ZERO, sz) and not shell.views[1].visible and not shell.views[2].visible)
		# two insets: both other seats need their own screen
		shell.mains[1].status = {"ov": {"me": "busy"}}
		shell.mains[2].status = {"ov": {"me": "map"}}
		shell._process(0.016)
		var a: Rect2 = shell.rects[0]
		var b1: Rect2 = shell.rects[1]
		var b2: Rect2 = shell.rects[2]
		ok("trio_%s_two_insets_kind" % tag, shell.ov_kind == kind, shell.ov_kind)
		ok("trio_%s_two_insets_are_shown" % tag, shell.views[1].visible and shell.views[2].visible and shell.frames[1].visible and shell.frames[2].visible)
		ok("trio_%s_insets_do_not_overlap_and_stay_inside" % tag, not b1.intersects(b2) and Rect2(Vector2.ZERO, sz).encloses(b1) and Rect2(Vector2.ZERO, sz).encloses(b2), "%s %s" % [b1, b2])
		ok("trio_%s_insets_are_usable" % tag, shell.seat_units(1).x >= 240 and shell.seat_units(2).x >= 240 and shell.ports[2].size == Vector2i(b2.size.round()), "%s %s" % [shell.seat_units(2), b2])
		if kind == "column":
			ok("trio_%s_column_holds_both_insets" % tag, is_equal_approx(a.size.x + b1.size.x, sz.x) and b2.position.x == b1.position.x and a.size.y == sz.y and b2.position.y >= b1.end.y - 0.01, "%s %s %s" % [a, b1, b2])
		else:
			ok("trio_%s_corner_insets_overlay_player_1" % tag, a == Rect2(Vector2.ZERO, sz) and a.encloses(b1) and a.encloses(b2) and b1.position.x > sz.x / 2.0 and b2.position.x > sz.x / 2.0)
		# a trio battle: seats 0 and 1 fight, seat 2 is the reserve and watches seat 0
		fight(0, "fight")
		fight(1, "fight")
		fight(2, "watch", 0)
		shell._process(0.016)
		var big: Rect2 = shell.rects[0]
		var big2: Rect2 = shell.rects[1]
		var res: Rect2 = shell.rects[2]
		var win := Rect2(Vector2.ZERO, sz)
		ok("trio_%s_battle_has_two_big_tiles_and_the_reserve_tile" % tag, shell.ov_kind in ["top_side", "top_stacked"] and big.size.x > 0 and big2.size.x > 0 and res.size.x > 0, shell.ov_kind)
		ok("trio_%s_battle_tiles_fill_the_window_without_overlap" % tag, not big.intersects(big2) and not big.intersects(res) and not big2.intersects(res) and win.encloses(big) and win.encloses(big2) and win.encloses(res), "%s %s %s" % [big, big2, res])
		ok("trio_%s_reserve_tile_is_smaller_and_readable" % tag, res.size.x < big.size.x and res.size.y < big.size.y + 0.01 and res.size.x >= 320.0 and is_equal_approx(res.size.x / res.size.y, 1.5) and res.end.y <= sz.y + 0.01, str(res))
		ok("trio_%s_battle_hides_the_insets" % tag, not shell.frames[1].visible and not shell.frames[2].visible and shell.views[0].visible and shell.views[1].visible and shell.views[2].visible)
		ok("trio_%s_battle_windows_fit_their_tiles" % tag, shell.ports[0].size == Vector2i(big.size.round()) and shell.ports[2].size == Vector2i(res.size.round()))
		# the reserve tile shows the fighter's game from the local core
		for i in 3:
			shell.mains[i].core = null
		shell.mains[0].core = FakeCore.new()
		if shell.mains[2].battle_link == null:
			shell.mains[2].battle_link = BattleLink.new()
			shell.add_child(shell.mains[2].battle_link)
			shell.add_child(shell.mains[2].battle_link.pic)
		var before: int = shell.fed
		shell._feed_ms = -100000
		shell._feed_reserve()
		ok("trio_%s_reserve_tile_takes_the_fighters_picture" % tag, shell.fed == before + 1 and shell.mains[2].battle_link.pic.visible)
		shell._feed_reserve() # inside the battle link's pace: no second frame
		ok("trio_%s_reserve_feed_keeps_the_link_pace" % tag, shell.fed == before + 1)
		shell.mains[0].core = null
		# the reserve may also be seat 1 or 2 of another pairing: seat 0 watching, seats 1 and 2 fighting
		fight(0, "watch", 1)
		fight(1, "fight")
		fight(2, "fight")
		shell._process(0.016)
		ok("trio_%s_reserve_can_be_player_1" % tag, shell.rects[0].size.x < shell.rects[1].size.x and shell.rects[0].size.x > 0 and shell.rects[2].size.x > 0 and shell.ov_kind in ["top_side", "top_stacked"])
		# two fighting with no reserve is not a trio battle: the equal split of player 1 and the fighters
		shell.mains[0].status = {}
		shell.mains[2].status = {"battle": {"on": true, "fight": true}, "ov": {"me": "battle"}}
		shell.mains[1].status = {"battle": {"on": true, "fight": true}, "ov": {"me": "battle"}}
		shell._process(0.016)
		ok("trio_%s_two_fighters_without_a_reserve_split_three_ways" % tag, shell.ov_kind == "split" and shell.rects.all(func(r): return r.size.x > 0), shell.ov_kind)
		# back to the two insets
		shell.mains[0].status = {}
		shell.mains[1].status = {"ov": {"me": "busy"}}
		shell.mains[2].status = {"ov": {"me": "map"}}
		shell._process(0.016)
		ok("trio_%s_back_to_the_two_insets" % tag, shell.ov_kind == kind and shell.frames[1].visible and shell.frames[2].visible)
		# the toggle
		shell.set_mode("split")
		ok("trio_%s_toggle_off_is_the_three_way_split" % tag, shell.mode == "split" and shell.rects[2].size.x > 0 and not shell.frames[2].visible)
		shell.set_mode("one_view")
		ok("trio_%s_toggle_on_is_one_view" % tag, shell.ov_kind == kind)
	# all three in the room
	for m in shell.mains:
		m.status = {"in_room": true}
	ok("trio_all_three_in_room", shell.all_in_room())
	shell.mains[2].status = {"in_room": false}
	ok("trio_two_of_three_is_not_all", not shell.all_in_room())
	for m in shell.mains:
		m.status = {}
	shell.show_split("auto", Vector2(1920, 1080))
	var lay := Layouts.trio_battle(Vector2(1000, 1000), 3, [0, 1], 2)
	ok("trio_square_window_stacks_the_big_tiles", lay.kind == "top_stacked" and lay.rects[0].position.y == 0 and is_equal_approx(lay.rects[1].position.y, lay.rects[0].end.y))


class FakePhoneSeat:
	extends Node
	var st := "pairing"
	func state() -> String:
		return st


func phone_inset() -> void:
	var real = shell.mains[2].phone_seat
	var fake := FakePhoneSeat.new()
	shell.mains[2].phone_seat = fake
	for tag in {"1920x1080": Vector2(1920, 1080), "1366x768": Vector2(1366, 768)}:
		var sz: Vector2 = Vector2(1920, 1080) if tag == "1920x1080" else Vector2(1366, 768)
		var whole := Rect2(Vector2.ZERO, sz)
		var p := "phone_%s_" % tag
		for m in shell.mains:
			m.status = {}
		shell.show_one_view(sz)
		ok(p + "is_a_phone_seat", shell.is_phone_seat(2) and not shell.is_phone_seat(1) and not shell.is_phone_seat(0))
		# nobody needs their own screen
		ok(p + "nobody_needs_a_screen_is_player_1_alone", shell.ov_kind == "alone" and shell.rects[0] == whole and not shell.views[1].visible and not shell.views[2].visible)
		# the phone player is in a menu: its view is on the phone, not on the shared screen
		shell.mains[2].status = {"ov": {"me": "busy"}}
		shell._process(0.016)
		ok(p + "phone_in_a_menu_gets_no_inset", shell.ov_kind == "alone" and shell.rects[0] == whole and not shell.views[2].visible and not shell.frames[2].visible)
		# pad 2 in a menu: its inset shows, the phone's still does not
		shell.mains[1].status = {"ov": {"me": "map"}}
		shell._process(0.016)
		ok(p + "pad_2_inset_with_a_phone_seat", shell.ov_kind in ["column", "corner"] and shell.views[1].visible and shell.frames[1].visible and not shell.views[2].visible and shell.rects[1].size.x > 0 and whole.encloses(shell.rects[1]), shell.ov_kind)
		ok(p + "inset_stays_usable", shell.seat_units(1).x >= 240, str(shell.seat_units(1)))
		# the phone mode (set by phone_seat.gd) keeps the same One view while three seats are in
		shell.mode = "phone"
		shell.relayout()
		ok(p + "phone_mode_with_three_seats_keeps_one_view", shell.base_mode == "one_view" and shell.ov_kind in ["column", "corner"] and shell.views[1].visible and not shell.views[2].visible and shell.rects[0].size.x > 0)
		shell._process(0.016)
		shell.mains[1].status = {}
		shell._process(0.016)
		ok(p + "phone_mode_relayouts_when_a_need_changes", shell.ov_kind == "alone" and not shell.views[1].visible)
		# trio battle: the phone is a fighter, then the reserve
		for fx in [[0, 2, 1], [0, 1, 2]]: # fighters a, b; reserve c
			for m in shell.mains:
				m.status = {}
			fight(fx[0], "fight")
			fight(fx[1], "fight")
			fight(fx[2], "watch", fx[0])
			shell.relayout()
			var r: Array = shell.rects
			var ts := "%s_%d" % [p + "trio_battle_phone_reserve" if fx[2] == 2 else p + "trio_battle_phone_fighter", fx[2]]
			ok(ts + "_three_tiles", shell.ov_kind in ["top_side", "top_stacked"] and r.all(func(x): return x.size.x > 0 and whole.encloses(x)), shell.ov_kind)
			ok(ts + "_no_overlap", not r[0].intersects(r[1]) and not r[0].intersects(r[2]) and not r[1].intersects(r[2]))
			ok(ts + "_reserve_is_the_small_one", r[fx[2]].size.x < r[fx[0]].size.x and r[fx[2]].size.x < r[fx[1]].size.x and shell.frames[2].visible == false)
			ok(ts + "_phone_tile_shown", shell.views[2].visible and shell.rects[2].size.x > 0)
		# a battle of the pads with the phone idle: the equal split of the fighters, the phone not in it
		for m in shell.mains:
			m.status = {}
		shell.mains[1].status = {"battle": {"on": true, "fight": true}, "ov": {"me": "battle"}}
		shell.mains[2].status = {"battle": {"on": true, "fight": true}, "ov": {"me": "battle"}}
		shell.relayout()
		ok(p + "phone_fighter_in_a_pair_battle_is_not_split_in", shell.ov_kind == "split" and shell.rects[2].size.x == 0 and shell.rects[0].size.x > 0 and shell.rects[1].size.x > 0 and not shell.rects[0].intersects(shell.rects[1]))
		# Split screen: three tiles, the phone seat's included
		for m in shell.mains:
			m.status = {}
		shell.set_mode("split")
		var split3: Array = Layouts.split(sz, 3, "auto")
		ok(p + "split_screen_has_the_phone_tile", shell.rects[2] == split3[2] and shell.views[2].visible and shell.rects[0] == split3[0] and shell.rects[1] == split3[1])
		shell.mode = "phone"
		shell.relayout()
		var split2: Array = Layouts.split(sz, 2, "auto")
		ok(p + "phone_mode_after_split_phone_seat_takes_no_tile", shell.base_mode == "split" and shell.rects[2].size == Vector2.ZERO and shell.rects[0] == split2[0] and shell.rects[1] == split2[1])
		# the phone leaves: its seat counts as an ordinary one again
		fake.st = "off"
		shell.set_mode("one_view")
		shell.mains[2].status = {"ov": {"me": "busy"}}
		shell._process(0.016)
		ok(p + "without_the_phone_the_seat_gets_its_inset", not shell.is_phone_seat(2) and shell.views[2].visible and shell.frames[2].visible)
		fake.st = "pairing"
	shell.mains[2].phone_seat = real
	fake.free()
	for m in shell.mains:
		m.status = {}
	shell.show_split("auto", Vector2(1920, 1080))
