# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "touch" (run by `node portal/check.mjs ui` with the other check_ui_*.gd files, no ROM and no emulation): the touch pad, its layout editor, touch scrolling and the reach probe.
# Prints "UI name=ok|FAIL detail" and "UI done failed=N". COOP_PORTAL_CFG must point to a scratch cfg: the checks write settings.
extends "res://tests/ui/ui_base.gd"

# The mask after one finger lands here and lifts
func landing_mask(pad: TouchPad, finger: int, p: Vector2) -> int:
	pad.press(finger, p, 0)
	var m: int = pad.mask
	pad.lift(finger)
	return m

func touch_prefs_logic() -> void:
	var p := TouchPrefs.new()
	ok("touch_defaults", p.value("kind") == "dpad" and p.value("floating") == false and p.value("deadzone") == 25 and p.value("diagonals") == true
		and p.value("style") == "pixel" and p.value("opacity") == 100 and p.value("color") == "white" and p.value("scale") == 100
		and p.value("haptic") == false and p.value("menu_double_tap") == true and p.value("menu_back") == true and p.value("menu_handle") == "fades")
	ok("touch_palette_complete", TouchPrefs.CATALOG.all(func(e): return e.id != "color" or e.values.all(func(v): return TouchPrefs.PALETTE.has(v[0]))))
	p.set_value("kind", "stick")
	p.set_value("opacity", 55)
	p.set_value("color", "rose")
	p.set_place("landscape", "A", 0.25, 0.5, 1.2)
	var cf := ConfigFile.new()
	p.save_to(cf)
	ok("touch_prefs_in_their_own_section", cf.get_sections() == PackedStringArray(["touch"]), str(cf.get_sections()))
	var q := TouchPrefs.new()
	q.load_from(cf)
	ok("touch_prefs_roundtrip", q.value("kind") == "stick" and q.value("opacity") == 55 and q.value("color") == "rose"
		and q.place("landscape", "A") == {"x": 0.25, "y": 0.5, "s": 1.2} and q.place("portrait", "A") == p.place("portrait", "A"))
	cf.set_value("touch", "style", "neon")
	cf.set_value("touch", "opacity", 5000)
	cf.set_value("touch", "haptic", "yes")
	cf.set_value("touch", "layout_landscape", {"A": {"x": "left", "y": 0.1, "s": 1.0}, "Nope": {"x": 0.1, "y": 0.1, "s": 1.0}, "B": {"x": 7.0, "y": -3.0, "s": 40.0}})
	q.load_from(cf)
	ok("touch_prefs_hand_edited", q.value("style") == "pixel" and q.value("opacity") == 100 and q.value("haptic") == false, str(q.values))
	ok("touch_layout_hand_edited", q.place("landscape", "A") == {"x": 1.0, "y": 0.55, "s": 1.0} and not q.layouts.landscape.has("Nope")
		and q.place("landscape", "B") == {"x": 1.0, "y": 0.0, "s": TouchPrefs.MAX_S}, str(q.layouts))
	cf.set_value("touch", "layout_landscape", {"A": {"x": 0, "y": 1, "s": 1}})
	q.load_from(cf)
	ok("touch_layout_with_whole_numbers", q.place("landscape", "A") == {"x": 0.0, "y": 1.0, "s": 1.0} and q.layouts.landscape.has("A"), str(q.layouts))
	ok("touch_orientation", TouchPrefs.orientation(Vector2(720, 1600)) == "portrait" and TouchPrefs.orientation(Vector2(1066, 480)) == "landscape" and TouchPrefs.orientation(Vector2(500, 500)) == "landscape")
	# the back button cannot be the only way lost: with the other two off it stays on
	var b := TouchPrefs.new()
	b.set_value("menu_back", false)
	ok("back_may_be_off_while_another_way_is_on", not b.back_opens_menu())
	b.set_value("menu_double_tap", false)
	ok("back_off_with_the_handle_still_on", not b.back_opens_menu())
	b.set_value("menu_handle", "off")
	ok("back_stays_on_when_it_is_the_last_way", b.back_opens_menu())

	# the stick's directions: dead zone, the 8 sectors, diagonals off
	var d := func(x: float, y: float, diag: bool) -> int: return TouchPad.dir_mask(Vector2(x, y), 0.25, diag)
	ok("stick_dead_zone", d.call(0.2, 0.0, true) == 0 and d.call(0.0, -0.24, true) == 0 and d.call(0.3, 0.0, true) == 16)
	ok("stick_four_directions", d.call(1, 0, true) == 16 and d.call(0, 1, true) == 128 and d.call(-1, 0, true) == 32 and d.call(0, -1, true) == 64)
	ok("stick_diagonals", d.call(0.7, 0.7, true) == 144 and d.call(-0.7, 0.7, true) == 160 and d.call(-0.7, -0.7, true) == 96 and d.call(0.7, -0.7, true) == 80)
	ok("stick_sector_edges", d.call(1.0, 0.4, true) == 16 and d.call(1.0, 0.5, true) == 144 and d.call(0.4, 1.0, true) == 128 and d.call(0.5, 1.0, true) == 144)
	ok("stick_without_diagonals", d.call(0.7, 0.6, false) == 16 and d.call(0.6, 0.7, false) == 128 and d.call(-0.7, -0.7, false) == 32 and d.call(0.7, 0.7, false) == 16)

	# every control inside the safe frame, whatever the screen, the sizes or the layout; the default layouts leave room between controls
	var frames := [Rect2(16, 16, 688, 448), Rect2(58, 16, 950, 448), Rect2(16, 16, 688, 1568)]
	var inside := true
	for safe: Rect2 in frames:
		for n in TouchPrefs.NAMES:
			for fx in [-0.5, 0.0, 0.37, 1.0, 3.0]:
				for fy in [-1.0, 0.0, 0.5, 1.0, 2.0]:
					inside = inside and safe.encloses(TouchPad.rect_in(fx, fy, TouchPad.base_size(n) * 1.2 * 1.5, safe))
	ok("controls_stay_inside_the_safe_frame", inside)
	var f := TouchPad.frac_of(Vector2(-900, 9000), Vector2(64, 64), frames[0])
	ok("a_drag_outside_stops_at_the_edge", f == Vector2(0.0, 1.0), str(f))
	var overlap := ""
	for view in [Vector2(720, 480), Vector2(1066, 480), Vector2(1280, 480), Vector2(720, 960), Vector2(720, 1280), Vector2(720, 1600)]:
		var safe := Rect2(16, 16, view.x - 32, view.y - 32)
		var orient := TouchPrefs.orientation(view)
		var rects := {}
		for n in TouchPrefs.NAMES:
			var dflt: Array = TouchPrefs.DEFAULTS[orient][n]
			rects[n] = TouchPad.rect_in(dflt[0], dflt[1], TouchPad.base_size(n), safe)
		for i in TouchPrefs.NAMES.size():
			for j in range(i + 1, TouchPrefs.NAMES.size()):
				if rects[TouchPrefs.NAMES[i]].grow(4).intersects(rects[TouchPrefs.NAMES[j]]):
					overlap = "%s and %s overlap at %s" % [TouchPrefs.NAMES[i], TouchPrefs.NAMES[j], view]
	ok("default_layouts_do_not_overlap", overlap == "", overlap)

func touch_pad_behaviour() -> void:
	var prefs := TouchPrefs.new()
	var made: Array = await make_pad(prefs, Vector2(800, 480))
	var pad: TouchPad = made[1]
	var cross: Control = pad.controls["Dpad"]
	var c := cross.get_global_rect().get_center()
	# the D-pad: four directions, a diagonal, the dead zone, a second finger on a key
	pad.press(0, c + Vector2(0, -70), 0)
	var up := pad.mask
	pad.drag(0, c + Vector2(0, 70))
	var down := pad.mask
	pad.drag(0, c + Vector2(-70, 0))
	var left := pad.mask
	pad.drag(0, c + Vector2(70, 0))
	var right := pad.mask
	pad.drag(0, c + Vector2(55, -55))
	var diag := pad.mask
	pad.drag(0, c + Vector2(10, 10))
	var dead := pad.mask
	pad.lift(0)
	ok("dpad_directions", up == 64 and down == 128 and left == 32 and right == 16 and diag == 80, "%d %d %d %d %d" % [up, down, left, right, diag])
	ok("dpad_dead_zone_and_release", dead == 0 and pad.mask == 0)
	prefs.set_value("diagonals", false)
	var flat := landing_mask(pad, 0, c + Vector2(55, -45))
	prefs.set_value("diagonals", true)
	ok("dpad_without_diagonals", flat == 16, str(flat))
	ok("dpad_ignores_a_touch_outside_its_area", landing_mask(pad, 0, c + Vector2(0, -130)) == 0)

	# the stick, fixed: the same mapping around the control's centre, the thumb is followed wherever it goes
	prefs.set_value("kind", "stick")
	pad.apply()
	pad.press(0, c + Vector2(80, 0), 0)
	var s_right := pad.mask
	pad.drag(0, c + Vector2(60, 60))
	var s_diag := pad.mask
	pad.drag(0, c + Vector2(300, 0)) # past the area: a held stick keeps following the thumb
	var s_far := pad.mask
	pad.drag(0, c + Vector2(10, 5))
	var s_dead := pad.mask
	pad.lift(0)
	ok("stick_fixed_directions", s_right == 16 and s_diag == 144 and s_far == 16 and s_dead == 0 and pad.mask == 0, "%d %d %d %d" % [s_right, s_diag, s_far, s_dead])
	var landing := c + Vector2(-80, 60)
	var fixed_landing := landing_mask(pad, 0, landing)
	ok("stick_fixed_centre", fixed_landing == 160, str(fixed_landing))

	# the stick, floating: the centre is where the thumb lands, inside a slightly larger area
	prefs.set_value("floating", true)
	pad.press(0, landing, 0)
	var f_land := pad.mask
	pad.drag(0, landing + Vector2(70, 0))
	var f_right := pad.mask
	pad.drag(0, landing + Vector2(0, -70))
	var f_up := pad.mask
	pad.lift(0)
	ok("stick_floating_follows_the_landing", f_land == 0 and f_right == 16 and f_up == 64, "%d %d %d" % [f_land, f_right, f_up])
	pad.press(0, c + Vector2(120, 0), 0) # outside the drawn square (96 + 8) but inside the floating area (96 + 48)
	var wide := pad._dpad_finger
	pad.lift(0)
	prefs.set_value("floating", false)
	pad.press(0, c + Vector2(120, 0), 0)
	var narrow := pad._dpad_finger
	pad.lift(0)
	ok("stick_floating_area_is_larger", wide == 0 and narrow == -1, "%d %d" % [wide, narrow])
	prefs.set_value("kind", "dpad")
	pad.apply()

	# style: pixel art (default) and modern; pressed keys look different in both
	var a_key: Label = pad.controls["A"]
	var on_a := a_key.get_global_rect().get_center()
	var pixel_off := a_key.get_theme_stylebox("normal")
	pad.press(0, on_a, 0)
	var pixel_on := a_key.get_theme_stylebox("normal")
	pad.lift(0)
	prefs.set_value("style", "modern")
	pad.apply()
	var modern_off := a_key.get_theme_stylebox("normal")
	pad.press(0, on_a, 0)
	var modern_on := a_key.get_theme_stylebox("normal")
	pad.lift(0)
	ok("style_pixel_art_by_default", pixel_off is StyleBoxTexture and pixel_on is StyleBoxTexture and pixel_on != pixel_off)
	ok("style_modern_is_flat_and_translucent", modern_off is StyleBoxFlat and modern_on is StyleBoxFlat and modern_off.bg_color.a < 0.5 and modern_on.bg_color.a > modern_off.bg_color.a
		and a_key.get_theme_color("font_color") == Color.WHITE)
	prefs.set_value("style", "pixel")
	pad.apply()
	ok("style_back_to_pixel_art", a_key.get_theme_stylebox("normal") is StyleBoxTexture)

	# opacity, colour and size
	ok("opacity_and_colour_default", pad._layer.modulate == Color(1, 1, 1, 1))
	prefs.set_value("opacity", 40)
	prefs.set_value("color", "amber")
	pad.apply()
	var tint: Color = TouchPrefs.PALETTE.amber
	ok("opacity_and_colour_apply", is_equal_approx(pad._layer.modulate.a, 0.4) and pad._layer.modulate.r == tint.r and pad._layer.modulate.b == tint.b, str(pad._layer.modulate))
	var before: Vector2 = a_key.size
	prefs.set_value("scale", 150)
	pad.apply()
	ok("size_scale_applies", is_equal_approx(a_key.size.x, before.x * 1.5) and is_equal_approx(cross.size.x, 288.0), "%s %s" % [a_key.size, cross.size])
	ok("scaled_controls_stay_in_the_safe_frame", pad.controls.values().all(func(k): return pad.safe_rect().encloses(Rect2(k.position, k.size))))
	prefs.set_value("opacity", 100)
	prefs.set_value("color", "white")
	prefs.set_value("scale", 100)
	pad.apply()
	on_a = a_key.get_global_rect().get_center()
	c = cross.get_global_rect().get_center()

	# vibration only when asked for, once per new press
	landing_mask(pad, 0, on_a)
	var quiet := pad.buzzes
	prefs.set_value("haptic", true)
	pad.press(0, on_a, 0)
	pad.drag(0, on_a + Vector2(2, 2))
	pad.press(1, c + Vector2(0, -70), 0)
	pad.lift(0)
	pad.lift(1)
	ok("haptic_on_press_only_when_enabled", quiet == 0 and pad.buzzes == 2, "%d %d" % [quiet, pad.buzzes])
	prefs.set_value("haptic", false)

	# the Menu key is gone: seven controls, none of them a menu key, and the handle is no control
	ok("no_menu_key", pad.controls.size() == 8 and not pad.controls.has("Menu") and TouchPrefs.NAMES.all(func(n): return pad.controls.has(n)))

	# the menu by double tap on the picture (no control there), the handle, and when a panel covers the game
	var asked := [0]
	pad.menu_requested.connect(func(): asked[0] += 1)
	pad.picture = Rect2(100, 20, 600, 400)
	var spot := Vector2(400, 200)
	pad.press(0, spot, 1000)
	pad.lift(0)
	var one_tap: int = asked[0]
	pad.press(0, spot + Vector2(10, 5), 1200)
	pad.lift(0)
	ok("double_tap_opens_the_menu", one_tap == 0 and asked[0] == 1, str(asked))
	pad.press(0, spot, 1250) # a third tap close behind starts over
	pad.lift(0)
	ok("third_tap_starts_over", asked[0] == 1)
	pad.press(0, spot, 5000)
	pad.lift(0)
	pad.press(0, spot, 5600)
	pad.lift(0)
	ok("slow_taps_are_not_a_double_tap", asked[0] == 1)
	pad.press(0, spot, 9000)
	pad.lift(0)
	pad.press(0, spot + Vector2(150, 0), 9100)
	pad.lift(0)
	ok("far_apart_taps_are_not_a_double_tap", asked[0] == 1)
	pad.picture = Rect2(0, 0, 800, 480) # the picture reaches the keys: pressing a control is never a tap
	pad.press(0, on_a, 12000)
	pad.lift(0)
	pad.press(0, on_a, 12100)
	pad.lift(0)
	ok("controls_are_not_taps", asked[0] == 1)
	pad.picture = Rect2(100, 20, 600, 400)
	prefs.set_value("menu_double_tap", false)
	pad.press(0, spot, 20000)
	pad.lift(0)
	pad.press(0, spot, 20100)
	pad.lift(0)
	ok("double_tap_can_be_turned_off", asked[0] == 1)
	prefs.set_value("menu_double_tap", true)
	pad.covered = true
	var ev := InputEventScreenTouch.new()
	ev.index = 0
	ev.position = spot
	ev.pressed = true
	pad._input(ev)
	pad._input(ev)
	pad.covered = false
	ok("a_panel_over_the_game_takes_the_taps", asked[0] == 1 and pad.mask == 0)

	# the handle: shown for a few seconds then fading, always, or never; a press on it asks for the menu, only while it shows
	pad.wake(100000)
	pad.tick(100100)
	var shown := pad.handle_shown()
	pad.tick(100000 + TouchPad.HANDLE_MS + TouchPad.FADE_MS + 1)
	var gone := not pad.handle_shown()
	pad.wake(200000)
	pad.tick(200000)
	var handle_at: Vector2 = pad._handle.get_global_rect().get_center()
	var before_n: int = asked[0]
	pad.press(0, handle_at, 200000)
	pad.lift(0)
	ok("handle_fades", shown and gone and asked[0] == before_n + 1, "%s %s %s" % [shown, gone, asked])
	pad.tick(300000)
	pad.press(0, handle_at, 300000)
	pad.lift(0)
	ok("a_faded_handle_does_not_open_the_menu", not pad.handle_shown() and asked[0] == before_n + 1)
	prefs.set_value("menu_handle", "always")
	pad.tick(900000)
	var always := pad.handle_shown()
	prefs.set_value("menu_handle", "off")
	pad.wake(900000)
	pad.tick(900001)
	ok("handle_always_and_off", always and not pad.handle_shown())
	made[0].queue_free()
	await process_frame

func touch_layout_editing() -> void:
	TouchPrefs.key_comp = 1.0
	var path := "user://check_ui_touch.cfg"
	var cf := ConfigFile.new()
	var prefs := TouchPrefs.new()
	var holder := Control.new()
	holder.size = Vector2(800, 480)
	root.add_child(holder)
	var ed := LayoutEditor.new()
	ed.setup(prefs, cf, path)
	holder.add_child(ed)
	await process_frame
	ok("editor_knows_the_orientation", ed.orient == "landscape" and ed.pad.editing and ed.pad.controls.size() == 8)
	var a: Control = ed.pad.controls["A"]
	ed.grab(a.get_global_rect().get_center())
	ed.drag_to(Vector2(300, 200))
	ed.release()
	ok("drag_moves_a_control", a.get_global_rect().get_center().distance_to(Vector2(300, 200)) < 1.0 and ed.selected == "A", str(a.get_global_rect()))
	ok("drag_is_saved_for_this_orientation_only", cf.has_section_key("touch", "layout_landscape") and prefs.layouts.landscape.has("A") and prefs.layouts.portrait.is_empty())
	var again := TouchPrefs.new()
	var file := ConfigFile.new()
	ok("saved_file_reads_back", file.load(path) == OK)
	again.load_from(file)
	ok("layout_survives_a_reload", again.place("landscape", "A") == prefs.place("landscape", "A") and again.place("landscape", "A").x != TouchPrefs.DEFAULTS.landscape.A[0])
	var m2: Array = await make_pad(again, Vector2(800, 480))
	ok("reloaded_pad_puts_it_back", m2[1].controls["A"].get_global_rect().get_center().distance_to(Vector2(300, 200)) < 1.0)
	m2[0].queue_free()
	# dragged far outside: held at the edge of the safe frame
	ed.grab(a.get_global_rect().get_center())
	ed.drag_to(Vector2(-4000, 9000))
	ed.release()
	ok("drag_stays_in_the_safe_frame", ed.pad.safe_rect().encloses(Rect2(a.position, a.size)) and is_equal_approx(a.position.x, ed.pad.safe_rect().position.x), str(a.get_global_rect()))
	# resize around the centre, within limits and inside the frame
	ed.grab(a.get_global_rect().get_center())
	ed.release()
	ed.resize(0.1)
	ok("resize_grows_the_selected_control", is_equal_approx(a.size.x, 64.0 * 1.1) and ed.pad.safe_rect().encloses(Rect2(a.position, a.size)), str(a.size))
	ed.resize(5.0)
	ok("resize_has_limits", is_equal_approx(a.size.x, 64.0 * TouchPrefs.MAX_S))
	ed.resize(-9.0)
	ok("resize_has_a_floor", is_equal_approx(a.size.x, 64.0 * TouchPrefs.MIN_S))
	# portrait is a layout of its own
	var holder2 := Control.new()
	holder2.size = Vector2(480, 800)
	root.add_child(holder2)
	var ed2 := LayoutEditor.new()
	ed2.setup(prefs, cf, path)
	holder2.add_child(ed2)
	await process_frame
	# two editors at once: the one on top has the focus (they took it from each other for ever, and Godot fell)
	var top_done: Control = ed2.find_child("done", true, false)
	ed.find_child("done", true, false).grab_focus()
	await process_frame
	ok("the_top_editor_keeps_the_focus", root.gui_get_focus_owner() == top_done, str(root.gui_get_focus_owner()))
	var b: Control = ed2.pad.controls["B"]
	var landscape_a: Dictionary = prefs.place("landscape", "A").duplicate()
	ed2.grab(b.get_global_rect().get_center())
	ed2.drag_to(Vector2(240, 400))
	ed2.release()
	ok("portrait_is_kept_apart", ed2.orient == "portrait" and prefs.layouts.portrait.has("B") and not prefs.layouts.portrait.has("A") and not prefs.layouts.landscape.has("B")
		and prefs.place("landscape", "A") == landscape_a)
	ed2.reset()
	ok("reset_leaves_the_other_orientation_alone", prefs.layouts.portrait.is_empty() and prefs.layouts.landscape.has("A") and b.get_global_rect().get_center() != Vector2(240, 400))
	ed.reset()
	var dflt: Dictionary = ed.pad.place_of("A") # UI2e: the default spot comes from the picture-aware layout (was TouchPrefs.DEFAULTS.landscape.A)
	var want := TouchPad.rect_in(dflt.x, dflt.y, Vector2(64, 64), ed.pad.safe_rect())
	ok("reset_to_default", prefs.layouts.landscape.is_empty() and a.position.is_equal_approx(want.position) and a.size == Vector2(64, 64))
	var fresh := ConfigFile.new()
	fresh.load(path)
	var reread := TouchPrefs.new()
	reread.load_from(fresh)
	ok("reset_is_saved", reread.layouts.landscape.is_empty() and reread.layouts.portrait.is_empty())
	# while the reset question is up, a finger moves nothing under it
	ed._ask_reset()
	var tap := InputEventScreenTouch.new()
	tap.pressed = true
	tap.position = a.get_global_rect().get_center()
	var slide := InputEventScreenDrag.new()
	slide.position = Vector2(300, 200)
	var before := a.position
	ed._input(tap)
	ed._input(slide)
	ok("a_touch_on_the_reset_question_moves_nothing", ChoiceDialog.current() != null and a.position == before and prefs.layouts.landscape.is_empty(), "%s -> %s" % [before, a.position])
	ed.release()
	ChoiceDialog.reset()
	ed._input(tap)
	ed._input(slide)
	ok("a_touch_moves_a_control_once_the_question_is_gone", a.position != before)
	ed.release()
	ed.reset()
	holder.queue_free()
	holder2.queue_free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	await process_frame

# Android's back button as the engine sends it: down the tree from the window, which takes no new node until it is over
func _android_back() -> void:
	root.propagate_notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	await process_frame

# The menu is hidden: it opens by double tap, the back button or Esc; the request count shows for a few seconds
func touch_menu_ways() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main._open_local() # a host is asked before the game ends: the question has to show
	var host: Node = main.find_children("*", "", true, false).filter(func(n): return n is LocalGame)[0]
	host.host_box.add_child(Control.new())
	host.host_only = false
	await _android_back()
	ok("back_asks_a_host_before_leaving", ChoiceDialog.current() != null and host.is_inside_tree(), str(ChoiceDialog.current()))
	await _android_back()
	ok("back_closes_the_question", ChoiceDialog.current() == null and host.is_inside_tree())
	host.closed.emit()
	await process_frame
	var core := FakeCore.new()
	main.core = core
	main.touch = true
	main._game_screen()
	await process_frame
	var prefs: TouchPrefs = main.touch_prefs
	var pad: TouchPad = main.pad
	ok("menu_starts_closed_with_no_menu_key", not main.menu.visible and not pad.controls.has("Menu"))
	var centre: Vector2 = main._picture_rect().get_center()
	pad.picture = main._picture_rect()
	pad.press(0, centre, 1000)
	pad.lift(0)
	pad.press(0, centre, 1150)
	pad.lift(0)
	ok("menu_opens_by_double_tap", main.menu.visible)
	main._process(0.016) # a panel is over the game now
	ok("pad_is_covered_by_the_menu", pad.covered)
	await _android_back()
	ok("back_closes_the_menu", not main.menu.visible)
	await _android_back()
	ok("menu_opens_by_back", main.menu.visible)
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	main._input(esc)
	ok("esc_closes_the_menu", not main.menu.visible)
	main._input(esc)
	ok("menu_opens_by_esc", main.menu.visible)
	main._input(esc)
	prefs.set_value("menu_back", false)
	await _android_back()
	ok("back_can_be_turned_off_while_another_way_remains", not main.menu.visible)
	main._input(esc)
	await _android_back()
	ok("back_still_closes_an_open_menu", not main.menu.visible)
	prefs.set_value("menu_double_tap", false)
	prefs.set_value("menu_handle", "off")
	await _android_back()
	ok("back_is_forced_on_when_it_is_the_last_way", main.menu.visible)
	main._toggle_menu()
	prefs.set_value("menu_back", true)
	prefs.set_value("menu_double_tap", true)

	# the request count: a small number at the top for a few seconds when a request arrives, and again when another does
	var shared := {"capture": "free", "exp": "original", "legendaries": "each", "free_mode": false}
	var one := {"guest": false, "shared": shared, "reqs": [{"id": 3, "k": "capture", "v": "one"}], "mine": []}
	var two := {"guest": false, "shared": shared, "reqs": [{"id": 3, "k": "capture", "v": "one"}, {"id": 4, "k": "free_mode", "v": true}], "mine": []}
	var calm := {"guest": false, "shared": shared, "reqs": [], "mine": []}
	prefs.set_value("menu_handle", "off")
	pad.tick(0)
	main._on_status(status_line(true, calm))
	ok("badge_hidden_without_requests_on_a_touch_screen", not main.menu_badge.visible)
	main._on_status(status_line(true, one))
	var t0: int = main.badge_until
	ok("badge_shows_when_a_request_arrives", main.menu_badge.visible and main.menu_badge.text == "1" and t0 > Time.get_ticks_msec())
	main._show_badge(t0 - 1)
	var still: bool = main.menu_badge.visible
	main._show_badge(t0 + 1)
	ok("badge_fades_after_a_few_seconds", still and not main.menu_badge.visible)
	main._on_status(status_line(true, one))
	ok("badge_stays_hidden_for_the_same_request", main.badge_until == t0)
	main._on_status(status_line(true, two))
	ok("badge_shows_again_for_a_new_request", main.menu_badge.visible and main.menu_badge.text == "2" and main.badge_until >= t0)
	main._show_badge(main.badge_until + 1)
	prefs.set_value("menu_handle", "always")
	pad.tick(0)
	main._show_badge(main.badge_until + 1)
	ok("badge_shows_with_the_handle", main.menu_badge.visible)
	prefs.set_value("menu_handle", "off")
	pad.tick(0)
	main._show_badge(main.badge_until + 1)
	ok("badge_hides_with_the_handle_gone", not main.menu_badge.visible)
	main._on_status(status_line(true, calm))
	ok("badge_gone_with_the_requests", not main.menu_badge.visible)
	main.game.queue_free()
	main.core = null
	main.queue_free()
	await process_frame

# The "Touch controls" page: a row per option, applied and saved at once; "Edit layout" opens the editor, back closes it
func touch_settings_page() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main._open_slot_settings()
	await process_frame
	var screen: Node = null
	for ch in main.get_children():
		if ch.get_script() != null and ch.get_script().resource_path.ends_with("settings_screen.gd"):
			screen = ch
	var page: Node = screen.tabs.get_child(3)
	var kinds := {"bool": 0, "choice": 0, "range": 0}
	for e in TouchPrefs.CATALOG:
		kinds[e.kind] += 1
	var boxes := find_all(page, "CheckBox", [])
	var opts := find_all(page, "OptionButton", [])
	var sliders := find_all(page, "HSlider", [])
	ok("touch_page_has_a_row_per_option", boxes.size() == kinds.bool and opts.size() == kinds.choice and sliders.size() == kinds.range, "%d %d %d" % [boxes.size(), opts.size(), sliders.size()])
	var choices := TouchPrefs.CATALOG.filter(func(e): return e.kind == "choice").map(func(e): return e.id)
	var at: int = choices.find("style")
	opts[at].select(1)
	opts[at].item_selected.emit(1)
	var saved := ConfigFile.new()
	saved.load(main.config_path)
	ok("touch_option_applies_and_is_saved", main.touch_prefs.value("style") == "modern" and saved.get_value("touch", "style", "") == "modern")
	ok("touch_option_stays_out_of_the_shared_settings", not main.settings.values.has("style") and not saved.has_section_key("settings", "style"))
	var ranges := TouchPrefs.CATALOG.filter(func(e): return e.kind == "range").map(func(e): return e.id)
	sliders[ranges.find("opacity")].value = 60
	ok("touch_slider_applies", main.touch_prefs.value("opacity") == 60, str(main.touch_prefs.value("opacity")))
	main.touch_prefs.set_value("style", "pixel")
	main.touch_prefs.set_value("opacity", 100)
	button(page, "Edit layout").pressed.emit()
	await process_frame
	ok("edit_layout_opens_the_editor", main.layout_editor != null and main.layout_editor.is_inside_tree())
	main._back()
	await process_frame
	ok("back_closes_the_editor", main.layout_editor == null)
	main.queue_free()
	await process_frame


# ---- game controllers (gamepad.gd) ---------------------------------------------------------------------------------------------

func drag_by(from: Vector2, to: Vector2, steps := 8) -> void:
	await finger(0, from, "down")
	for i in range(1, steps + 1):
		await finger(0, from.lerp(to, float(i) / steps), "drag")
	await finger(0, to, "up")

func touch_scrolling() -> void:
	# a list of buttons, a slider and a toggle, built the way the screens build them
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.position = Vector2(100, 100)
	sc.size = Vector2(300, 300)
	root.add_child(sc)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(box)
	var presses := [0, 0]
	for i in 3:
		var b := UI.button("row %d" % i, func(): presses[0] += 1)
		b.custom_minimum_size.y = 56
		box.add_child(b)
	var slider := HSlider.new()
	slider.custom_minimum_size.y = 56
	slider.min_value = 0
	slider.max_value = 100
	slider.value = 20
	slider.value_changed.connect(func(_v): presses[1] += 1)
	box.add_child(slider)
	UI.touch_scroll(sc)
	var late := CheckBox.new() # added after the helper, the way a rebuilt list is
	late.text = "late"
	late.custom_minimum_size.y = 56
	box.add_child(late)
	for i in 14:
		box.add_child(UI.button("tail %d" % i, func(): presses[0] += 1))
	await process_frame
	await process_frame
	ok("scroll_buttons_press_on_release", box.get_child(0).action_mode == BaseButton.ACTION_MODE_BUTTON_RELEASE and late.action_mode == BaseButton.ACTION_MODE_BUTTON_RELEASE)
	ok("scroll_builtin_drag_is_off", sc.scroll_deadzone > 100000)
	var row2: Vector2 = box.get_child(2).get_global_rect().get_center()
	# 1. a drag that starts on a button scrolls the list and does not press the button
	await drag_by(row2, row2 + Vector2(0, -120))
	var moved := sc.scroll_vertical
	ok("scroll_drag_from_a_button_scrolls", moved > 80, str(moved))
	ok("scroll_drag_from_a_button_presses_nothing", presses[0] == 0, str(presses))
	# it keeps flying after the finger lifts, then stops by itself
	var ts: Node = sc.get_child(sc.get_child_count() - 1)
	var flew: bool = ts.fling != 0.0 or sc.scroll_vertical > moved
	await settle(ts)
	ok("scroll_fling_ends", flew and ts.fling == 0.0 and sc.scroll_vertical >= moved, "%s %d %d" % [flew, sc.scroll_vertical, moved])
	# 2. a tap presses
	sc.scroll_vertical = 0
	await process_frame
	row2 = box.get_child(2).get_global_rect().get_center()
	await finger(0, row2, "down")
	await finger(0, row2 + Vector2(2, 1), "up")
	ok("scroll_tap_presses", presses[0] == 1 and sc.scroll_vertical == 0, str(presses) + " " + str(sc.scroll_vertical))
	# the press did not stay stuck: the next tap presses again, and a drag after a drag still cancels
	await drag_by(row2, row2 + Vector2(0, -60))
	await settle(ts)
	var after_drag: int = presses[0]
	sc.scroll_vertical = 0
	await process_frame
	await finger(0, row2, "down")
	await finger(0, row2, "up")
	ok("scroll_tap_after_a_drag_presses", after_drag == 1 and presses[0] == 2, "%d %d" % [after_drag, presses[0]])
	# 3. a horizontal drag on a slider moves the slider and does not scroll
	sc.scroll_vertical = 0
	await process_frame
	var sr: Rect2 = slider.get_global_rect()
	var from := Vector2(sr.position.x + sr.size.x * 0.2, sr.get_center().y)
	var scrolled_before := sc.scroll_vertical
	await drag_by(from, Vector2(sr.position.x + sr.size.x * 0.8, sr.get_center().y + 3))
	ok("scroll_slider_still_drags", slider.value > 60 and sc.scroll_vertical == scrolled_before, "%s %d" % [slider.value, sc.scroll_vertical])
	# ... and a vertical drag that starts on it scrolls and leaves it where it was
	slider.value = 20
	presses[1] = 0
	await process_frame
	sr = slider.get_global_rect()
	from = Vector2(sr.position.x + sr.size.x * 0.7, sr.get_center().y)
	await drag_by(from, from + Vector2(2, -100))
	ok("scroll_vertical_drag_from_a_slider_scrolls", sc.scroll_vertical > 60 and is_equal_approx(slider.value, 20.0), "%s %d" % [slider.value, sc.scroll_vertical])
	await settle(ts)
	# touching a list that is still flying stops it and presses nothing
	sc.scroll_vertical = 0
	await process_frame
	var r0: Vector2 = box.get_child(0).get_global_rect().get_center()
	var pressed_before: int = presses[0]
	await drag_by(r0 + Vector2(0, 100), r0 + Vector2(0, -20), 4)
	var flying: float = ts.fling
	await finger(0, r0, "down")
	await finger(0, r0, "up")
	ok("scroll_touch_stops_a_fling_and_presses_nothing", flying != 0.0 and ts.fling == 0.0 and presses[0] == pressed_before, "%s %s" % [flying, presses[0]])
	# a toggle: a drag does not flip it, a tap does
	sc.scroll_vertical = 0
	await process_frame
	var lc: Vector2 = late.get_global_rect().get_center()
	await drag_by(lc, lc + Vector2(0, 90))
	ok("scroll_drag_from_a_toggle_does_not_flip_it", not late.button_pressed)
	sc.scroll_vertical = 0
	await process_frame
	lc = late.get_global_rect().get_center()
	await finger(0, lc, "down")
	await finger(0, lc, "up")
	ok("scroll_tap_flips_a_toggle", late.button_pressed)
	# a drag the other way, down, scrolls back up
	sc.scroll_vertical = 200
	await process_frame
	var p3: Vector2 = Vector2(200, 250)
	await drag_by(p3, p3 + Vector2(0, 100))
	ok("scroll_drag_down_scrolls_up", sc.scroll_vertical < 140, str(sc.scroll_vertical))
	await settle(ts)
	sc.scroll_vertical = 0
	await process_frame
	ts.hold_ms = 3600000 # the finger moves before the hold time: the frames of a loaded machine must not turn it into a resting finger
	var row1: Button = box.get_child(1)
	var r1: Vector2 = row1.get_global_rect().get_center() # a row no check above gave the focus to
	var count_before: int = presses[0]
	await finger(0, r1, "down")
	var lit_down := lit(box)
	var lit_drag := []
	for i in range(1, 9):
		await finger(0, r1 + Vector2(0, -15.0 * i), "drag")
		for n in lit(box):
			if not lit_drag.has(n):
				lit_drag.append(n)
	await finger(0, r1 + Vector2(0, -120), "up")
	var lit_up := lit(box)
	await settle(ts)
	ok("scroll_touch_down_lights_nothing_yet", lit_down.is_empty(), str(lit_down))
	ok("scroll_drag_lights_no_row", lit_drag.is_empty() and sc.scroll_vertical > 80, "%s %d" % [lit_drag, sc.scroll_vertical])
	ok("scroll_nothing_stays_lit_after_the_finger_lifts", lit_up.is_empty() and lit(box).is_empty(), "%s %s" % [lit_up, lit(box)])
	ok("scroll_drag_gives_no_focus_and_presses_nothing", not row1.has_focus() and presses[0] == count_before, "%s %d" % [row1.has_focus(), presses[0] - count_before])
	# a tap still presses, once, and leaves nothing hovered behind (a finger that is gone hovers over nothing)
	sc.scroll_vertical = 0
	await process_frame
	r1 = row1.get_global_rect().get_center()
	await finger(0, r1, "down")
	await finger(0, r1 + Vector2(1, 2), "up")
	ok("scroll_tap_still_presses_once", presses[0] == count_before + 1, str(presses[0] - count_before))
	ok("scroll_tap_leaves_no_hover", lit(box).is_empty(), str(lit(box)))
	# a finger that rests on a row shows it pressed (the row answers the touch), and a scroll that starts after that takes it back
	ts.hold_ms = 0
	await finger(0, r1, "down")
	for i in 3:
		await process_frame
	var resting: bool = row1.get_draw_mode() == BaseButton.DRAW_PRESSED or row1.get_draw_mode() == BaseButton.DRAW_HOVER_PRESSED
	for i in range(1, 5):
		await finger(0, r1 + Vector2(0, -15.0 * i), "drag")
	var lit_late := lit(box)
	await finger(0, r1 + Vector2(0, -60), "up")
	await settle(ts)
	ok("scroll_resting_finger_shows_the_press", resting)
	ok("scroll_after_a_rest_takes_the_press_back", lit_late.is_empty() and lit(box).is_empty() and presses[0] == count_before + 1, "%s %s %d" % [lit_late, lit(box), presses[0] - count_before])
	ts.hold_ms = ts.HOLD_MS
	# a real mouse keeps its hover and its click, and the keyboard and the controller keep the focus (the desktop is as before)
	sc.scroll_vertical = 0
	await process_frame
	r1 = row1.get_global_rect().get_center()
	var mm := InputEventMouseMotion.new()
	mm.position = r1
	mm.global_position = r1
	root.push_input(mm, true)
	await process_frame
	ok("scroll_mouse_still_hovers", row1.is_hovered())
	for down in [true, false]:
		var mb := InputEventMouseButton.new()
		mb.button_index = MOUSE_BUTTON_LEFT
		mb.pressed = down
		mb.position = r1
		mb.global_position = r1
		root.push_input(mb, true)
		await process_frame
	ok("scroll_mouse_still_clicks", presses[0] == count_before + 2, str(presses[0] - count_before))
	row1.grab_focus()
	for down in [true, false]:
		var key := InputEventKey.new()
		key.keycode = KEY_DOWN
		key.physical_keycode = KEY_DOWN
		key.pressed = down
		root.push_input(key, true)
		await process_frame
	ok("scroll_keyboard_still_moves_the_focus", box.get_child(2).has_focus(), str(root.gui_get_focus_owner()))
	sc.queue_free()
	await process_frame
	await text_field_touch()
	await touch_several_lists()

	# every scrolling list of the portal has it: the lobby, the settings pages, the local game and the in-game menu
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var lists := []
	for s in find_all(main.lobby, "ScrollContainer", []):
		lists.append(s)
	main._open_slot_settings()
	await process_frame
	var screen: Node = null
	for ch in main.get_children():
		if ch.get_script() != null and ch.get_script().resource_path.ends_with("settings_screen.gd"):
			screen = ch
	var pages := find_all(screen.tabs, "ScrollContainer", []).filter(func(s): return not s.name.begins_with("profile_")) # the profile strip scrolls sideways
	ok("scroll_settings_pages_have_it", pages.size() == 15 and pages.all(func(s): return has_touch_scroll(s)), str(pages.size()))
	var lobby_scrolls := find_all(main.lobby, "ScrollContainer", [])
	ok("scroll_lobby_has_it", lobby_scrolls.size() >= 1 and lobby_scrolls.all(func(s): return has_touch_scroll(s)))
	main.core = FakeCore.new()
	main._game_screen()
	await process_frame
	ok("scroll_game_menu_has_it", has_touch_scroll(main.menu_scroll))
	main.queue_free()
	await process_frame
	var main2 = load("res://main.tscn").instantiate()
	root.add_child(main2)
	await process_frame
	main2._open_local()
	await process_frame
	var lg: Node = null
	for ch in main2.get_children():
		if ch.get_script() != null and ch.get_script().resource_path.ends_with("local_game.gd"):
			lg = ch
	ok("scroll_local_game_has_it", lg != null and has_touch_scroll(lg))
	main2.queue_free()
	await process_frame

# A touch that starts on a text field: a drag scrolls the list and leaves the field alone, a tap focuses it (and so opens the keyboard)
func text_field_touch() -> void:
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.position = Vector2(100, 100)
	sc.size = Vector2(300, 300)
	root.add_child(sc)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(box)
	var field := UI.edit("room")
	field.text = "ABCD"
	box.add_child(field)
	var other := UI.edit("other")
	box.add_child(other)
	for i in 14:
		box.add_child(UI.button("tail %d" % i, func(): pass))
	UI.touch_scroll(sc)
	await process_frame
	await process_frame
	var ts: Node = sc.get_child(sc.get_child_count() - 1)
	var at: Vector2 = field.get_global_rect().get_center()
	# 1. a drag that starts on the field scrolls, and the field never takes focus
	await drag_by(at, at + Vector2(0, -120))
	ok("field_drag_scrolls", sc.scroll_vertical > 80, str(sc.scroll_vertical))
	ok("field_drag_does_not_focus", not field.has_focus() and get_root_focus() == null, str(get_root_focus()))
	await settle(ts)
	# 2. a tap focuses it, with the caret where the finger was
	sc.scroll_vertical = 0
	await process_frame
	at = field.get_global_rect().get_center()
	await finger(0, at, "down")
	ok("field_waits_for_the_release", not field.has_focus())
	await finger(0, at + Vector2(2, 1), "up")
	ok("field_tap_focuses", field.has_focus())
	# 3. the same on a field that is already focused: the page still scrolls, the field keeps its text
	sc.scroll_vertical = 0
	await process_frame
	at = field.get_global_rect().get_center()
	await drag_by(at, at + Vector2(0, -100))
	ok("field_focused_drag_scrolls", sc.scroll_vertical > 60 and field.text == "ABCD", str(sc.scroll_vertical))
	await settle(ts)
	# 4. a tap on the other field moves the focus there; a drag after a drag still works
	sc.scroll_vertical = 0
	await process_frame
	at = other.get_global_rect().get_center()
	await finger(0, at, "down")
	await finger(0, at, "up")
	ok("field_tap_moves_focus", other.has_focus() and not field.has_focus())
	# 5. a real mouse (not the one made from a touch) is not held back
	field.release_focus()
	sc.scroll_vertical = 0
	await process_frame
	at = field.get_global_rect().get_center()
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = root.get_final_transform() * at
	press.device = 0
	Input.parse_input_event(press)
	Input.flush_buffered_events()
	await process_frame
	ok("field_mouse_focuses_at_once", field.has_focus())
	var up := press.duplicate()
	up.pressed = false
	Input.parse_input_event(up)
	Input.flush_buffered_events()
	await process_frame
	sc.queue_free()
	await process_frame

func get_root_focus() -> Control:
	return root.gui_get_focus_owner()

func save_rows_show_their_text() -> void:
	var sv = load("res://saves_screen.gd").new()
	root.add_child(sv)
	sv.setup({"host": true, "together": true, "auto": [{"id": "a-6", "t": 1791636740, "zone": "Littleroot Town", "from": "slot:1", "both": true}],
		"slots": [{"id": "a-3", "t": 1791634500, "zone": "Oldale Town", "both": true}, false, false], "solo": false}, false, "", 1)
	for i in 4:
		await process_frame
	var flat := []
	var n := 0
	for l in sv.find_children("title", "Label", true, false) + sv.find_children("caption", "Label", true, false):
		n += 1
		if l.size.y < 14.0 or l.get_visible_line_count() < 1 or l.get_global_rect().end.y > l.get_parent().get_parent().get_parent().get_global_rect().end.y + 1.0: # drawn, and inside its row
			flat.append(l.text)
	ok("save_rows_show_their_text", n >= 6 and flat.is_empty(), "%d %s" % [n, flat])
	sv.queue_free()
	await process_frame

# The buttons of a list that draw themselves hovered or pressed (their text)
func lit(box: Node) -> Array:
	var out := []
	for b in box.get_children():
		if not (b is BaseButton):
			continue
		var held: bool = not b.toggle_mode and (b.get_draw_mode() == BaseButton.DRAW_PRESSED or b.get_draw_mode() == BaseButton.DRAW_HOVER_PRESSED) # a toggle that is on is not a touch
		if b.is_hovered() or held:
			out.append(b.text)
	return out

# A finger as a hand makes it, at the real hold time: down, resting for `ms` while it trembles under the dead zone, up
func hand_tap(p: Vector2, ms: int, tremble := 2.0) -> void:
	await finger(0, p, "down")
	var t0 := Time.get_ticks_msec()
	var i := 0
	while Time.get_ticks_msec() - t0 < ms:
		i += 1
		await finger(0, p + Vector2(tremble * sin(i), tremble * cos(i)), "drag")
	await finger(0, p, "up")
	for k in 2:
		await process_frame

func touch_several_lists() -> void:
	var holder := Control.new()
	holder.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(holder)
	var counts := {"rail": 0, "page": 0, "back": 0}
	var rows := {}
	var helpers := {}
	var x := 60.0
	for name: String in ["rail", "page"]:
		var sc := ScrollContainer.new()
		sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		sc.follow_focus = true
		sc.position = Vector2(x, 120)
		sc.size = Vector2(200, 260)
		holder.add_child(sc)
		var box := VBoxContainer.new()
		box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sc.add_child(box)
		rows[name] = []
		for i in 12:
			var b := UI.button("%s %d" % [name, i], func(): counts[name] += 1)
			b.custom_minimum_size.y = 56
			box.add_child(b)
			rows[name].append(b)
		UI.touch_scroll(sc)
		helpers[name] = sc.get_child(sc.get_child_count() - 1)
		x += 240.0
	var back := UI.button("Back there", func(): counts.back += 1)
	back.position = Vector2(60, 40)
	back.size = Vector2(120, 48)
	holder.add_child(back)
	for i in 3:
		await process_frame
	var free := func() -> bool: return helpers.values().all(func(h): return h.finger == -1 and not h.scrolling and not h.touch_held and h.held_field == null)
	for ms in [10, 200]: # sooner and later than HOLD_MS
		for name: String in ["rail", "page"]:
			var was: int = counts[name]
			for i in 3:
				await hand_tap(rows[name][i].get_global_rect().get_center(), ms)
			ok("lists_every_tap_presses_%s_%dms" % [name, ms], counts[name] == was + 3 and free.call(), "%d of 3, free %s" % [counts[name] - was, free.call()])
		var was_back: int = counts.back
		await hand_tap(back.get_global_rect().get_center(), ms)
		ok("lists_a_button_outside_them_presses_%dms" % ms, counts.back == was_back + 1, str(counts.back - was_back))
	# a scroll of one list leaves the other where it was, and a tap after it presses
	var from: Vector2 = rows.rail[3].get_global_rect().get_center()
	await drag_by(from, from + Vector2(0, -90))
	await settle(helpers.rail)
	ok("lists_a_drag_scrolls_its_own_list_only", helpers.rail.scroll.scroll_vertical > 50 and helpers.page.scroll.scroll_vertical == 0 and free.call(), "%d %d" % [helpers.rail.scroll.scroll_vertical, helpers.page.scroll.scroll_vertical])
	helpers.rail.scroll.scroll_vertical = 0
	await process_frame
	var was_rail: int = counts.rail
	await hand_tap(rows.rail[1].get_global_rect().get_center(), 200)
	ok("lists_a_tap_after_a_drag_presses", counts.rail == was_rail + 1, str(counts.rail - was_rail))
	# a tap that hides its own list (a category of the compact view opens its page): the list is free when it comes back
	rows.rail[0].pressed.connect(func(): helpers.rail.scroll.hide())
	for ms in [10, 200]:
		await hand_tap(rows.rail[0].get_global_rect().get_center(), ms)
		ok("lists_a_list_hidden_by_its_tap_is_free_%dms" % ms, not helpers.rail.scroll.visible and free.call(), str(free.call()))
		helpers.rail.scroll.show()
		for i in 2:
			await process_frame
	ok("lists_nothing_stays_lit", lit(holder).is_empty(), str(lit(holder)))
	holder.queue_free()
	await process_frame

func settle(ts: Node) -> void:
	for i in 200:
		if ts.fling == 0.0:
			return
		await process_frame

func has_touch_scroll(s: Node) -> bool:
	for c in s.get_children():
		if c.get_script() != null and c.get_script().resource_path.ends_with("touch_scroll.gd"):
			return true
	return false

# The verdict of a probe, polled a frame at a time like the portal does; "" when it did not come in time
func verdict_of(p: ReachProbe, limit_ms := 4000) -> String:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < limit_ms:
		var v := p.poll()
		if v != "":
			return v
		await process_frame
	return ""

# The portal's frame loop for the probe, until cond or 5 s (a refused connection to localhost takes about 2 s to be told on Windows)
func poll_reach_until(main: Node, cond: Callable) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 5000:
		main._poll_reach()
		if cond.call():
			return
		await process_frame

# How long start() takes, the best of three addresses it has not seen; the last one stays under way. A start that waits for the answer
# is slow every time, while a machine that stalls for a moment (220 ms once, in a full check) spoils one measure only.
func best_start_ms(p: ReachProbe, hosts: Array) -> int:
	var best := 1 << 30
	for h: String in hosts:
		var t0 := Time.get_ticks_msec()
		p.start(h, 7777)
		best = mini(best, Time.get_ticks_msec() - t0)
	return best

func reach_checks() -> void:
	# the probe itself: a listening port answers, a closed one and a silent address do not, and starting never waits
	var srv := TCPServer.new()
	srv.listen(0, "127.0.0.1")
	var open_port := srv.get_local_port()
	var p := ReachProbe.new()
	var t0 := Time.get_ticks_msec()
	p.start("127.0.0.1", open_port)
	ok("reach_start_does_not_wait", Time.get_ticks_msec() - t0 < 100 and p.busy())
	ok("reach_open_port_is_yes", await verdict_of(p) == "yes" and not p.busy())
	srv.stop()
	p.start("127.0.0.1", open_port)
	ok("reach_closed_port_is_no", await verdict_of(p) == "no")
	p.timeout_ms = 400
	t0 = Time.get_ticks_msec()
	var started_in := best_start_ms(p, ["10.255.255.1", "10.255.255.2", "10.255.255.3"]) # nobody is there: it must neither block nor hang
	var v := await verdict_of(p)
	ok("reach_silent_address_is_no_without_blocking", started_in < 150 and v == "no" and Time.get_ticks_msec() - t0 < 2500, "%d ms, %s, total %d ms" % [started_in, v, Time.get_ticks_msec() - t0])
	var started_name := best_start_ms(p, ["no-such-host-a.invalid", "no-such-host-b.invalid", "no-such-host.invalid"])
	ok("reach_unknown_name_is_no_without_blocking", started_name < 150 and await verdict_of(p) == "no", "%d ms" % started_name)
	p.start("127.0.0.1", open_port)
	p.cancel()
	ok("reach_cancel", not p.busy())

	# the portal: a create/join waits for the verdict; a reconnecting client gets one every REACH_EVERY_MS
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var core := FakeCore.new()
	main.core = core
	main._game_screen()
	await process_frame
	var live := TCPServer.new()
	live.listen(0, "127.0.0.1")
	var live_port := live.get_local_port()
	main.server_text = "127.0.0.1:%d" % live_port
	main._connect("")
	ok("reach_connect_waits_for_the_probe", core.lua.is_empty() and main.probe_kind == "first")
	await poll_reach_until(main, func(): return not core.lua.is_empty())
	ok("reach_connect_goes_ahead_when_reachable", core.lua == ['coop.host("127.0.0.1", %d)' % live_port], str(core.lua))
	core.lua.clear()
	live.stop()
	main._connect("AB12")
	await poll_reach_until(main, func(): return main.probe_kind == "")
	ok("reach_connect_not_sent_when_unreachable", core.lua.is_empty() and dlg_named("D13") != null and dlg_text(dlg_named("D13")).contains("127.0.0.1:%d" % live_port), str(core.lua) + " " + dlg_text(dlg_named("D13")))
	clear_dialogs()
	# reconnecting: the client is told whether the host answers, and told again later
	main.status = {"reconnecting": true}
	main.again_at = 0
	await poll_reach_until(main, func(): return not core.lua.is_empty())
	ok("reach_reconnect_told_unreachable", core.lua == ["coop.reach(false)"], str(core.lua))
	core.lua.clear()
	ok("reach_reconnect_waits_between_probes", main.again_at > Time.get_ticks_msec())
	live.listen(live_port, "127.0.0.1")
	main.again_at = 0
	await poll_reach_until(main, func(): return not core.lua.is_empty())
	ok("reach_reconnect_told_reachable", core.lua == ["coop.reach(true)"], str(core.lua))
	core.lua.clear()
	main.status = {"in_room": true, "room": "AB12"}
	main.again_at = 0
	main._poll_reach()
	ok("reach_no_probe_when_not_reconnecting", main.probe_kind == "")
	live.stop()
	main.queue_free()
	await process_frame

func _initialize() -> void:
	if not start_run():
		return
	await process_frame # the main loop is running before the first test builds nodes
	touch_prefs_logic()
	await touch_pad_behaviour()
	await touch_layout_editing()
	await touch_menu_ways()
	await touch_settings_page()
	await touch_scrolling()
	await save_rows_show_their_text()
	await reach_checks()
	finish_run()
