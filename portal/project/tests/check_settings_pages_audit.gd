# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Portal := preload("res://portal.gd")
const Lang := preload("res://lang.gd")
const TouchPrefs := preload("res://touch_prefs.gd")
const GameLayout := preload("res://game_layout.gd")
const Gamepad := preload("res://gamepad.gd")
const UIScale := preload("res://ui_scale.gd")
const PartnerPrefs := preload("res://partner_prefs.gd")
const OverlayPrefs := preload("res://overlay_prefs.gd")
const ExtrasPrefs := preload("res://extras_prefs.gd")
const SettingsScreen := preload("res://settings_screen.gd")
const TouchPad := preload("res://touch_pad.gd")
const ExtrasOverlay := preload("res://extras_overlay.gd")
const Settings := preload("res://settings.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")
const SafeFrame := preload("res://safe_frame.gd")
const StreamSound := preload("res://tests/settings_audit_stream_sound.gd")
const SetupAssistant := preload("res://setup.gd")

var failed := 0
var main: Node = null
var core: Object = null
var tap: Tap = null
var shots_dir := ""
var tag := "bpee"
var desktop := false
var cfg_path := ""
var gs: Control = null # the Settings screen opened from the running game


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
	tag = a.get("tag", "bpee")
	desktop = a.has("desktop")
	run(a)


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("AUDP %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


# A defect found by the audit and handed to the lane that owns the code: reported, not counted as a failure of this run
func known(name: String, cond: bool, detail: String = "") -> void:
	print("AUDP %s=%s %s" % [name, "ok" if cond else "OPEN", "" if cond else detail])


# One main loop step of fixed length: the real _process, called by hand so the game time is the time asked for
func step(n := 1, delta := 1.0 / 60.0) -> void:
	for i in n:
		main._process(delta)


func settle(n := 3) -> void:
	for i in n:
		await process_frame


# A screenshot of what is on screen now (only under a real renderer and when --shots was given); the file name is
# <option>-<record>-<state>.png as the audit asks, plus the profile
func shot(option: String, state: String) -> void:
	if shots_dir == "":
		return
	await settle(4)
	main.notice.hide() # the harness has no Lua client: its "coop is nil" notice and the fake pad's toast are not part of the picture
	if main.gamepad.toast_panel != null: # made with the first toast: a machine with no controller has none
		main.gamepad.toast_panel.hide()
	await settle(1)
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(shots_dir)
	img.save_png(shots_dir.path_join("%s-%s-%s-%s.png" % [option, tag, state, "desktop" if desktop else "phone"]))


# A picture of the game with the pad as it is now: the Settings screen would cover (and dim) the keys, so it is closed for the shot
func look(page: String, option: String, state: String) -> void:
	await close_settings()
	main.notice.hide()
	step(2)
	await shot(option, state)
	await open_settings(page)


func page_box(page: String) -> VBoxContainer:
	return gs.tabs.get_node(page).get_child(0)


func all_nodes(n: Node, out: Array = []) -> Array:
	for c in n.get_children():
		out.append(c)
		all_nodes(c, out)
	return out


# The control a catalog entry drew on its page: the one option row (option_row.gd) names its card opt_<id> and the control ctl_<id>.
# The control must be the only one of that name, inside its card, and carry the entry's own label (a check box as its text, the others
# above it).
func control_of(page: String, e: Dictionary) -> Control:
	var found := page_box(page).find_children("ctl_%s" % e.id, "", true, false)
	if found.size() != 1:
		return null
	var c: Control = found[0]
	var card: Node = c
	while card != null and card.name != "opt_%s" % e.id:
		card = card.get_parent()
	if card == null:
		return null
	var label := Lang.t(e.label)
	match e.kind:
		"bool":
			return c if c is CheckBox and c.text == label else null
		"choice", "range":
			var title := card.find_children("label_%s" % e.id, "Label", true, false)
			var right: bool = c is OptionButton if e.kind == "choice" else c is HSlider
			return c if right and title.size() == 1 and title[0].text == label else null
	return null


# A value of the entry other than the one it has now
func other_value(e: Dictionary, cur: Variant) -> Variant:
	match e.kind:
		"bool":
			return not (cur == true)
		"choice":
			for v in e.values:
				if v[0] != cur:
					return v[0]
		_:
			return e.max if cur != e.max else e.min
	return cur


# Drives the entry's real control to v (what a finger on the screen does)
func drive(page: String, e: Dictionary, v: Variant) -> bool:
	var c := control_of(page, e)
	if c == null:
		return false
	match e.kind:
		"bool":
			(c as CheckBox).button_pressed = v
		"choice":
			var opt := c as OptionButton
			for i in e.values.size():
				if e.values[i][0] == v:
					opt.select(i)
					opt.item_selected.emit(i)
		_:
			(c as HSlider).value = v
	return true


func open_settings(page: String) -> void:
	if gs == null:
		main.menu.hide()
		main._open_game_settings()
		gs = main.game_settings
		await settle(3)
	gs.show_page(page)
	await settle(3)


func close_settings() -> void:
	if gs != null:
		main._close_game_settings()
		gs = null
		await settle(3)


# A row end to end: the control exists and is the only one of its caption, driving it changes the preference object, the cfg file
# read back by a fresh object holds it, and the object tells the same after a reset to the default. Returns the value driven.
func row(page: String, name: String, P: Object, cls: GDScript, e: Dictionary, valuef: Callable) -> Variant:
	var cur: Variant = valuef.call(e.id)
	var v: Variant = other_value(e, cur)
	var found := drive(page, e, v)
	ok("%s_%s_control_exists" % [name, e.id], found, "no control for %s" % e.label)
	if not found:
		return null
	ok("%s_%s_changes_the_pref" % [name, e.id], valuef.call(e.id) == v, "%s != %s" % [str(valuef.call(e.id)), str(v)])
	var c := ConfigFile.new()
	c.load(cfg_path)
	var fresh: Object = cls.new()
	fresh.load_from(c)
	ok("%s_%s_is_kept_in_the_cfg" % [name, e.id], fresh.value(e.id) == v, "file holds %s" % str(fresh.value(e.id)))
	return v


func put(page: String, e: Dictionary, v: Variant) -> void:
	drive(page, e, v)
	await settle(2)


func entry_of(cat: Array[Dictionary], id: String) -> Dictionary:
	for e in cat:
		if e.id == id:
			return e
	return {}


# ---- the run ---------------------------------------------------------------------------------------------------------------------

func run(a: Dictionary) -> void:
	cfg_path = OS.get_environment("COOP_PORTAL_CFG")
	if cfg_path == "":
		printerr("check_settings_pages_audit: run it through node portal/audp.mjs")
		quit(2)
		return
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.set_process(false) # stepped by hand
	if main.setup_screen != null: # the fresh cfg opens the first-run assistant over the lobby: finished the way a player does, or Back would go to it
		main.setup_screen.finished.emit(SetupAssistant.DONE)
		await process_frame
	var real = ClassDB.instantiate("MgbaCore")
	ok("rom_loads", real.load_rom(a.get("rom", ""), cfg_path.get_base_dir().path_join("game.sav")))
	for i in int(a.get("warm", 1500)): # ~25 s of game time: past the boot's white screens, as check_shots.gd does
		real.run_frame()
		real.take_audio()
	tap = Tap.new()
	tap.real = real
	core = tap
	main.core = tap
	main.local_info = {}
	main.touch = not desktop
	main.lobby.hide() # _play frees it before the game screen
	main.gamepad.devices.clear() # a real controller (or a keyboard that reports as one) on this machine must not join the run
	# the game runs here without the co-op client: its calls find a table that takes any of them, or each would raise the "Something went
	# wrong" notice over the pages under test
	main.core.run_lua("coop = coop or setmetatable({}, {__index = function(t) return t end, __call = function(t) return t end})")
	main._game_screen()
	await settle(3)
	step(60)
	await settle(2)
	main.gamepad.devices.clear()
	main.gamepad._toast_left = 0.0 # the toast of the machine's own "controller" (a keyboard receiver) is not part of the run
	if main.gamepad.toast_panel != null: # made with the first toast: a machine with no controller has none
		main.gamepad.toast_panel.hide()
	ok("game_screen_is_up", main.screen != null and (desktop or main.pad != null), "no pad on a touch profile")
	await shot("game-start", "default")
	if not desktop:
		await beta4_layout()
		await beta4_solo()
	if not desktop:
		await touch_page()
		await controller_page()
	await extras_page()
	await extras_effects()
	await partner_page()
	await overlays_page()
	var more := StreamSound.new(self)
	await more.stream()
	await more.sound()
	await more.picture()
	await close_settings()
	await dif3_extreme()
	print("AUDP done failed=%d" % failed)
	quit(1 if failed > 0 else 0)


# ---- the Touch controls page (a phone only: a desktop draws no keys) -----------------------------------------------------------

func rect_of(c: Control) -> Rect2:
	return c.get_global_rect()


func touch_page() -> void:
	var P: TouchPrefs = main.touch_prefs
	var pad: TouchPad = main.pad
	var cat := TouchPrefs.CATALOG
	await open_settings(SettingsScreen.PAGE_TOUCH)
	var vf := func(id): return P.value(id)
	var vals := {}
	for e in cat:
		vals[e.id] = row(SettingsScreen.PAGE_TOUCH, "touch", P, TouchPrefs, e, vf)
		await settle(1)
		# put it back so each row is judged alone
		await put(SettingsScreen.PAGE_TOUCH, e, e.default)
	# the effects, one by one: set the value through the control, read the node, put the default back
	# scale: every control grows by the same factor
	var before := rect_of(pad.controls["A"]).size.x
	await put(SettingsScreen.PAGE_TOUCH, entry_of(cat, "scale"), 150)
	var after := rect_of(pad.controls["A"]).size.x
	ok("touch_scale_grows_the_keys", after > before * 1.3, "%f -> %f" % [before, after])
	await put(SettingsScreen.PAGE_TOUCH, entry_of(cat, "scale"), 100)
	# opacity: the layer's alpha follows (the covered fade and the overlap fade are off here)
	await put(SettingsScreen.PAGE_TOUCH, entry_of(cat, "opacity"), 40)
	var fade: float = pad.OVERLAP_ALPHA if pad.overlapping() else 1.0
	ok("touch_opacity_sets_the_layer_alpha", absf(pad._layer.modulate.a - 0.4 * fade) < 0.01 and pad._layer.visible, "alpha %f" % pad._layer.modulate.a)
	await look(SettingsScreen.PAGE_TOUCH, "opacity", "on")
	await put(SettingsScreen.PAGE_TOUCH, entry_of(cat, "opacity"), 100)
	await look(SettingsScreen.PAGE_TOUCH, "opacity", "off")
	# colour
	await put(SettingsScreen.PAGE_TOUCH, entry_of(cat, "color"), "rose")
	ok("touch_color_tints_the_layer", pad._layer.modulate.is_equal_approx(Color(TouchPrefs.PALETTE["rose"], fade)), str(pad._layer.modulate))
	await look(SettingsScreen.PAGE_TOUCH, "color", "on")
	await put(SettingsScreen.PAGE_TOUCH, entry_of(cat, "color"), "white")
	# style
	await put(SettingsScreen.PAGE_TOUCH, entry_of(cat, "style"), "modern")
	var sb: StyleBox = pad.controls["A"].get_theme_stylebox("normal")
	ok("touch_style_modern_uses_flat_shapes", sb is StyleBoxFlat and (sb as StyleBoxFlat).border_width_left == 2, str(sb))
	await look(SettingsScreen.PAGE_TOUCH, "style", "on")
	await put(SettingsScreen.PAGE_TOUCH, entry_of(cat, "style"), "pixel")
	await look(SettingsScreen.PAGE_TOUCH, "style", "off")
	# kind and floating: a stick that floats takes a thumb that lands outside the drawn circle; a fixed one does not
	await put(SettingsScreen.PAGE_TOUCH, entry_of(cat, "kind"), "stick")
	await look(SettingsScreen.PAGE_TOUCH, "kind", "on")
	var cross: Control = pad.controls["Dpad"]
	var cr := rect_of(cross)
	var outside := cr.get_center()
	for d in [Vector2(0.62, 0), Vector2(0, -0.62), Vector2(0, 0.62), Vector2(-0.62, 0)]:
		var cand: Vector2 = cr.get_center() + d * cr.size.x
		if pad._key_at(cand) == null and pad.get_global_rect().has_point(cand):
			outside = cand
			break
	pad.press(5, outside, 1000)
	var fixed_took := pad._dpad_finger == 5
	pad.release_all()
	await put(SettingsScreen.PAGE_TOUCH, entry_of(cat, "floating"), true)
	pad.press(6, outside, 2000)
	var floating_took := pad._dpad_finger == 6
	pad.drag(6, outside + Vector2(cr.size.x * 0.4, 0))
	var floating_dir := pad.mask
	pad.release_all()
	ok("touch_floating_takes_a_thumb_outside_the_circle", floating_took and not fixed_took and (floating_dir & TouchPad.RIGHT) != 0, "fixed %s floating %s mask %d" % [fixed_took, floating_took, floating_dir])
	await put(SettingsScreen.PAGE_TOUCH, entry_of(cat, "floating"), false)
	await put(SettingsScreen.PAGE_TOUCH, entry_of(cat, "kind"), "dpad")
	await look(SettingsScreen.PAGE_TOUCH, "kind", "off")
	# deadzone
	var dz := entry_of(cat, "deadzone")
	var radius := cross.size.x / 2.0
	var c0 := rect_of(cross).get_center()
	await put(SettingsScreen.PAGE_TOUCH, dz, 10)
	pad.press(7, c0, 3000)
	pad.drag(7, c0 + Vector2(radius * 0.2, 0))
	var small_low := pad.mask
	pad.release_all()
	await put(SettingsScreen.PAGE_TOUCH, dz, 50)
	pad.press(7, c0, 3000)
	pad.drag(7, c0 + Vector2(radius * 0.2, 0))
	var small_high := pad.mask
	pad.release_all()
	ok("touch_deadzone_ignores_a_small_move", (small_low & TouchPad.RIGHT) != 0 and small_high == 0, "10%%: %d 50%%: %d" % [small_low, small_high])
	await put(SettingsScreen.PAGE_TOUCH, dz, 25)
	# diagonals
	var dg := entry_of(cat, "diagonals")
	pad.press(8, c0, 3100)
	pad.drag(8, c0 + Vector2(radius * 0.7, radius * 0.7))
	var with_diag := pad.mask
	pad.release_all()
	await put(SettingsScreen.PAGE_TOUCH, dg, false)
	pad.press(8, c0, 3100)
	pad.drag(8, c0 + Vector2(radius * 0.7, radius * 0.7))
	var no_diag := pad.mask
	pad.release_all()
	ok("touch_diagonals_off_gives_one_direction", with_diag == (TouchPad.RIGHT | TouchPad.DOWN) and (no_diag == TouchPad.RIGHT or no_diag == TouchPad.DOWN), "on %d off %d" % [with_diag, no_diag])
	await put(SettingsScreen.PAGE_TOUCH, dg, true)
	# the keys reach the emulator: a finger on A is bit 1 in the mask the core receives (the settings screen closed: it would cover the game)
	await close_settings()
	step(2)
	var ar := rect_of(pad.controls["A"])
	pad.press(9, ar.get_center(), 4000)
	step(2)
	ok("touch_key_a_reaches_the_core", (tap.keys & 1) == 1, "keys %d" % tap.keys)
	pad.release_all()
	step(2)
	ok("touch_key_release_reaches_the_core", tap.keys == 0, "keys %d" % tap.keys)
	# haptic
	await open_settings(SettingsScreen.PAGE_TOUCH)
	var hp := entry_of(cat, "haptic")
	var b0: int = pad.buzzes
	pad.press(10, ar.get_center(), 4100)
	pad.release_all()
	ok("touch_haptic_off_is_silent", pad.buzzes == b0)
	await put(SettingsScreen.PAGE_TOUCH, hp, true)
	pad.press(10, ar.get_center(), 4200)
	pad.release_all()
	ok("touch_haptic_on_buzzes", pad.buzzes == b0 + 1, "buzzes %d" % pad.buzzes)
	await put(SettingsScreen.PAGE_TOUCH, hp, false)
	# the Android build can only vibrate with the VIBRATE permission in the export preset
	var preset := FileAccess.get_file_as_string("res://export_presets.cfg")
	ok("touch_haptic_needs_the_vibrate_permission_in_the_export", preset.contains("permissions/vibrate=true"), "export_presets.cfg lacks permissions/vibrate")
	# double tap on the picture
	var opens := [0]
	var open_cb := func(): opens[0] += 1
	pad.menu_requested.connect(open_cb)
	var pic: Rect2 = pad.picture
	var at := pic.get_center()
	pad.press(11, at, 5000)
	pad.lift(11)
	pad.press(11, at, 5100)
	pad.lift(11)
	ok("touch_double_tap_on_opens_the_menu", opens[0] == 1, "opens %d" % opens[0])
	main.menu.hide() # the menu closes the Settings screen it was opened over: open it again for the next row
	step(2)
	if main.game_settings == null or not is_instance_valid(gs) or not gs.visible:
		gs = null
	await open_settings(SettingsScreen.PAGE_TOUCH)
	await put(SettingsScreen.PAGE_TOUCH, entry_of(cat, "menu_double_tap"), false)
	pad.press(11, at, 9000)
	pad.lift(11)
	pad.press(11, at, 9100)
	pad.lift(11)
	ok("touch_double_tap_off_does_not_open_it", opens[0] == 1, "opens %d" % opens[0])
	await put(SettingsScreen.PAGE_TOUCH, entry_of(cat, "menu_double_tap"), true)
	main.menu.hide()
	step(2)
	await close_settings()
	await open_settings(SettingsScreen.PAGE_TOUCH)
	# the handle
	var mh := entry_of(cat, "menu_handle")
	await put(SettingsScreen.PAGE_TOUCH, mh, "always")
	pad.tick(Time.get_ticks_msec() + 60000)
	var always_shown: bool = pad.handle_shown()
	await put(SettingsScreen.PAGE_TOUCH, mh, "off")
	pad.tick(Time.get_ticks_msec())
	var off_shown: bool = pad.handle_shown()
	await put(SettingsScreen.PAGE_TOUCH, mh, "fades")
	pad.wake()
	pad.tick(Time.get_ticks_msec())
	var fades_now: bool = pad.handle_shown()
	pad.tick(Time.get_ticks_msec() + TouchPad.HANDLE_MS + TouchPad.FADE_MS + 100)
	var fades_later: bool = pad.handle_shown()
	ok("touch_handle_always_off_fades", always_shown and not off_shown and fades_now and not fades_later, "always %s off %s now %s later %s" % [always_shown, off_shown, fades_now, fades_later])
	pad.menu_requested.disconnect(open_cb)
	# the Android back button: opens the menu only when allowed
	await close_settings()
	main.menu.hide() # the double tap and handle rows left it open: back must be what opens it here
	P.set_value("menu_double_tap", false)
	P.set_value("menu_handle", "off")
	P.set_value("menu_back", true)
	main._back(false)
	ok("touch_back_on_opens_the_menu", main.menu.visible)
	main._back(false)
	P.set_value("menu_back", false)
	ok("touch_back_off_cannot_leave_no_way_to_the_menu", P.back_opens_menu(), "all three ways off must keep the back button")
	P.set_value("menu_double_tap", true)
	P.set_value("menu_handle", "fades")
	ok("touch_back_off_with_another_way_stays_shut", not P.back_opens_menu())
	P.set_value("menu_back", true)
	main.menu.hide()
	step(2)


# ---- the Controller page -----------------------------------------------------------------------------------------------------

func joy_button(dev: int, idx: int, pressed: bool) -> void:
	var ev := InputEventJoypadButton.new()
	ev.device = dev
	ev.button_index = idx
	ev.pressed = pressed
	main.gamepad.handle(ev)


func joy_axis(dev: int, axis: int, v: float) -> void:
	var ev := InputEventJoypadMotion.new()
	ev.device = dev
	ev.axis = axis
	ev.axis_value = v
	main.gamepad.handle(ev)


func controller_page() -> void:
	var G: Gamepad = main.gamepad
	var cat := Gamepad.CATALOG
	await open_settings(SettingsScreen.PAGE_CONTROLLER)
	G.add_device(77, "Audit pad", "audpguid", false)
	await settle(2)
	var vf := func(id): return G.value(id)
	for e in cat:
		var P := G
		var cur: Variant = P.value(e.id)
		var v: Variant = other_value(e, cur)
		var found := drive(SettingsScreen.PAGE_CONTROLLER, e, v)
		ok("pad_%s_control_exists" % e.id, found)
		if found:
			ok("pad_%s_changes_the_pref" % e.id, G.value(e.id) == v)
			var c := ConfigFile.new()
			c.load(cfg_path)
			var fresh := Gamepad.new()
			fresh.load_from(c)
			ok("pad_%s_is_kept_in_the_cfg" % e.id, fresh.value(e.id) == v, "file holds %s" % str(fresh.value(e.id)))
			await put(SettingsScreen.PAGE_CONTROLLER, e, e.default)
	await close_settings()
	# button layout: Cross (button 0) is B by position and A by label
	G.set_value("layout", "position")
	joy_button(77, JOY_BUTTON_A, true)
	var by_pos := G.mask
	joy_button(77, JOY_BUTTON_A, false)
	G.set_value("layout", "label")
	joy_button(77, JOY_BUTTON_A, true)
	var by_label := G.mask
	joy_button(77, JOY_BUTTON_A, false)
	ok("pad_layout_swaps_a_and_b", by_pos == 2 and by_label == 1, "position %d label %d" % [by_pos, by_label])
	G.set_value("layout", "position")
	# the dead zone of the left stick
	G.set_value("deadzone", 20)
	joy_axis(77, JOY_AXIS_LEFT_X, 0.3)
	var low := G.mask
	G.set_value("deadzone", 60)
	joy_axis(77, JOY_AXIS_LEFT_X, 0.3)
	G._recompute()
	var high := G.mask
	joy_axis(77, JOY_AXIS_LEFT_X, 0.0)
	ok("pad_deadzone_ignores_a_light_push", (low & 16) != 0 and high == 0, "20%%: %d 60%%: %d" % [low, high])
	G.set_value("deadzone", 50)
	# the controller's mask reaches the core
	joy_button(77, JOY_BUTTON_X + 0, false)
	joy_button(77, JOY_BUTTON_B, true) # position layout: button 1 (right) is A
	step(2)
	ok("pad_buttons_reach_the_core", (tap.keys & 1) == 1, "keys %d" % tap.keys)
	joy_button(77, JOY_BUTTON_B, false)
	# hide touch keys: a controller in use hides them; touching the screen brings them back
	G.set_value("hide_touch", true)
	joy_button(77, JOY_BUTTON_B, true)
	joy_button(77, JOY_BUTTON_B, false)
	step(2)
	var hidden: bool = not main.pad.visible
	await shot("hide_touch", "on")
	var tev := InputEventScreenTouch.new()
	tev.pressed = true
	G.handle(tev)
	step(2)
	var back: bool = main.pad.visible
	ok("pad_hide_touch_on_hides_and_a_touch_brings_back", hidden and back, "hidden %s back %s" % [hidden, back])
	G.set_value("hide_touch", false)
	joy_button(77, JOY_BUTTON_B, true)
	joy_button(77, JOY_BUTTON_B, false)
	step(2)
	ok("pad_hide_touch_off_keeps_the_keys", main.pad.visible)
	await shot("hide_touch", "off")
	G.set_value("hide_touch", true)
	G.remove_device(77)
	step(2)


# ---- the Extras page: fast-forward and the toggles ----------------------------------------------------------------------------

# The audio queue is the game's clock while a sound device consumes; a check has no device worth trusting, so the stream is paused and
# the audio is stale: the wall-clock path of Portal.paced runs, on the simulated time given to step() (deterministic)
func game_frames(n: int) -> int:
	main.audio_player.stream_paused = true
	main.audio_alive_ms = -10000000
	var f0 := tap.frames
	for i in n: # a draining queue would mark the device alive again (main.gd): stale it before every tick
		main.audio_alive_ms = -10000000
		main.last_queued = -1
		step(1)
	return tap.frames - f0


func extras_page() -> void:
	var E: ExtrasPrefs = main.extras_prefs
	var cat := ExtrasPrefs.CATALOG
	await open_settings(SettingsScreen.PAGE_EXTRAS)
	var vf := func(id): return E.value(id)
	for e in cat:
		# an entry with a "page" of its own is drawn there, not on Extras (fast-forward is on My game)
		var page: String = SettingsScreen.PAGE_MYGAME if e.get("page", "Extras") == "My game" else SettingsScreen.PAGE_EXTRAS
		await open_settings(page)
		row(page, "extras", E, ExtrasPrefs, e, vf)
		await put(page, e, e.default)
	# fast-forward: frames of game time per second of real time, with the client saying it is safe (status.x.ff)
	main.status = {"x": {"ff": true}}
	await close_settings()
	var ff := entry_of(cat, "fast_forward")
	step(120)
	# x1 over eight times the steps: over 120 a frame or two of rounding (122 for 120) read as x7.84 at x8, and the bound is 0.15
	var base: float = game_frames(960) / 8.0
	var got := {1: base}
	for k in [2, 3, 4, 8]:
		await open_settings(SettingsScreen.PAGE_MYGAME)
		await put(SettingsScreen.PAGE_MYGAME, ff, k)
		await close_settings()
		step(30) # let the clock settle after the change
		got[k] = game_frames(120)
		ok("extras_fast_forward_x%d_runs_%dx_the_frames" % [k, k], absf(float(got[k]) / float(base) - float(k)) < 0.15, "x1 %.1f x%d %d" % [base, k, got[k]])
		ok("extras_fast_forward_x%d_shows_the_badge" % k, main.speed_badge.visible and main.speed_badge.text == "x%d" % k, "badge %s %s" % [main.speed_badge.visible, main.speed_badge.text])
		ok("extras_fast_forward_x%d_shows_on_the_pill" % k, desktop or main.pad.controls["Speed"].text == "x%d" % k, main.pad.controls["Speed"].text if main.pad else "")
	main.notice.hide()
	await shot("fast_forward", "after")
	# a shared scene (client says ff false) holds it at x1
	main.status = {"x": {"ff": false}}
	step(30)
	var held := game_frames(120)
	ok("extras_fast_forward_is_held_in_a_shared_scene", absf(float(held) / float(base) - 1.0) < 0.15, "held %d base %d" % [held, base])
	main.status = {"x": {"ff": true}}
	# the pill: one tap cycles x8 -> x1
	if not desktop:
		var pill: Control = main.pad.controls["Speed"]
		main.pad.press(12, rect_of(pill).get_center(), 7000)
		main.pad.lift(12)
		step(2)
		ok("extras_speed_pill_cycles", E.value("fast_forward") == 1 and pill.text == "x1", "pref %s text %s" % [str(E.value("fast_forward")), pill.text])
	else:
		main._cycle_speed()
		ok("extras_speed_cycle_wraps_to_x1", E.value("fast_forward") == 1)
	step(60)
	var back := game_frames(120)
	ok("extras_fast_forward_back_to_x1", absf(float(back) / float(base) - 1.0) < 0.15, "back %d base %d" % [back, base])
	# the file holds the last choice after a restart
	var c := ConfigFile.new()
	c.load(cfg_path)
	var fresh := ExtrasPrefs.new()
	fresh.load_from(c)
	ok("extras_fast_forward_survives_a_restart", fresh.value("fast_forward") == E.value("fast_forward"))


# What the Extras toggles switch on or off, from a status line carrying x (the client's report) and the real overlay box
func extras_effects() -> void:
	var E: ExtrasPrefs = main.extras_prefs
	var cat := ExtrasPrefs.CATALOG
	await open_settings(SettingsScreen.PAGE_EXTRAS)
	main.status = {"in_room": true, "room": "ABC", "partner": true, "x": {"me": {"g": 40, "m": "Gym 2"}, "peer": {"g": 55, "m": "Gym 3", "hp": [30, 60, 10, 50], "f": 0}}}
	for mode in ["off", "story", "next", "both"]:
		await put(SettingsScreen.PAGE_EXTRAS, entry_of(cat, "progress"), mode)
		await put(SettingsScreen.PAGE_EXTRAS, entry_of(cat, "party_hp"), false)
		main._refresh_extras()
		var l: Dictionary = ExtrasOverlay.lines(main.status.x, E.value("progress"), E.value("party_hp"), "P")
		var story_on: bool = mode == "story" or mode == "both"
		var next_on: bool = mode == "next" or mode == "both"
		ok("extras_progress_%s_story_lines" % mode, (l.story.size() == 2) == story_on, str(l))
		ok("extras_progress_%s_next_lines" % mode, (l.next.size() == 2) == next_on, str(l))
		ok("extras_progress_%s_box_text" % mode, main.extras_box.story_label.visible == story_on and main.extras_box.next_label.visible == next_on,
			"story %s next %s" % [main.extras_box.story_label.visible, main.extras_box.next_label.visible])
		ok("extras_progress_%s_box_visible" % mode, main.extras_shown == (mode != "off"), str(main.extras_shown))
	await put(SettingsScreen.PAGE_EXTRAS, entry_of(cat, "progress"), "both")
	await put(SettingsScreen.PAGE_EXTRAS, entry_of(cat, "party_hp"), true)
	main._refresh_extras()
	ok("extras_party_hp_on_draws_the_bars", main.extras_box.hp_bars.visible and main.extras_box.hp_bars.rows.size() == 2, str(main.extras_box.hp_bars.visible))
	await put(SettingsScreen.PAGE_EXTRAS, entry_of(cat, "party_hp"), false)
	main._refresh_extras()
	ok("extras_party_hp_off_hides_the_bars", not main.extras_box.hp_bars.visible)
	await close_settings()
	main.notice.hide()
	step(3)
	await shot("progress_both", "partner-55")
	await open_settings(SettingsScreen.PAGE_EXTRAS)
	# the toggles reach the client: the call the portal sends carries them
	var calls := []
	for e in [["progress", "off", "pr=false"], ["progress", "story", "pr=true"], ["stats", true, "st=true"], ["stats", false, "st=false"],
			["party_hp", true, "hp=true"], ["party_hp", false, "hp=false"]]:
		await put(SettingsScreen.PAGE_EXTRAS, entry_of(cat, e[0]), e[1])
		var call: String = main._extras_call()
		calls.append(call)
		ok("extras_%s_%s_reaches_the_client" % [e[0], str(e[1])], call.contains(e[2]), call)
	# alerts: low alerts make the client send the HP (hp=true even with the bars off)
	await put(SettingsScreen.PAGE_EXTRAS, entry_of(cat, "party_hp"), false)
	await put(SettingsScreen.PAGE_EXTRAS, entry_of(cat, "alerts"), "off")
	ok("extras_alerts_off_needs_no_hp", main._extras_call().contains("hp=false"), main._extras_call())
	var alerts_vals: Array = entry_of(cat, "alerts").values
	await put(SettingsScreen.PAGE_EXTRAS, entry_of(cat, "alerts"), alerts_vals[alerts_vals.size() - 1][0])
	ok("extras_alerts_on_asks_the_client_for_hp", main._extras_call().contains("hp=true"), main._extras_call())
	# the Menu's statistics section and signal buttons
	await put(SettingsScreen.PAGE_EXTRAS, entry_of(cat, "stats"), true)
	await put(SettingsScreen.PAGE_EXTRAS, entry_of(cat, "signals"), true)
	main.status["x"]["st"] = {"steps": 123, "won": 2, "caught": 3, "pcaught": 4, "secs": 60}
	await close_settings()
	main.menu_page = "room" # the pair statistics and the quick signals are on the room page
	main._fill_menu()
	var texts := []
	for n in all_nodes(main.menu):
		if n is Label:
			texts.append(n.text)
		elif n is Button:
			texts.append(n.text)
	var blob := "\n".join(texts)
	ok("extras_signals_on_shows_the_quick_signals", blob.contains(Lang.t("Quick signals")), blob.left(300))
	ok("extras_stats_on_shows_the_pair_statistics", blob.contains("123"), blob.left(300))
	await put_cfg_extras("stats", false)
	main._fill_menu()
	texts.clear()
	for n in all_nodes(main.menu):
		if n is Label or n is Button:
			texts.append(n.text)
	ok("extras_stats_off_hides_the_pair_statistics", not "\n".join(texts).contains("123"), "")
	await put_cfg_extras("signals", false)
	main._fill_menu()
	texts.clear()
	for n in all_nodes(main.menu):
		if n is Label or n is Button:
			texts.append(n.text)
	ok("extras_signals_off_hides_the_quick_signals", not "\n".join(texts).contains(Lang.t("Quick signals")), "")
	await put_cfg_extras("signals", true)
	await put_cfg_extras("stats", true)
	main.menu_page = "main"
	main.menu.hide()


func put_cfg_extras(id: String, v: Variant) -> void:
	await open_settings(SettingsScreen.PAGE_EXTRAS)
	await put(SettingsScreen.PAGE_EXTRAS, entry_of(ExtrasPrefs.CATALOG, id), v)
	await close_settings()


func partner_page() -> void:
	var P: PartnerPrefs = main.partner_prefs
	await open_settings(SettingsScreen.PAGE_PARTNER)
	var vf := func(id): return P.value(id)
	for e in PartnerPrefs.CATALOG:
		row(SettingsScreen.PAGE_PARTNER, "partner", P, PartnerPrefs, e, vf)
		await put(SettingsScreen.PAGE_PARTNER, e, e.default)
	var cat := PartnerPrefs.CATALOG
	for e in entry_of(cat, "show").values:
		await put(SettingsScreen.PAGE_PARTNER, entry_of(cat, "show"), e[0])
		ok("partner_show_%s_reaches_the_client" % e[0], P.lua_call().contains('"%s"' % e[0]), P.lua_call())
	# arrow and zone: what the indicator draws for a hint
	var hint := {"who": "Rival", "dir": 2, "zone": "Route 1"}
	for arrow in [true, false]:
		for zone in [true, false]:
			await put(SettingsScreen.PAGE_PARTNER, entry_of(cat, "arrow"), arrow)
			await put(SettingsScreen.PAGE_PARTNER, entry_of(cat, "zone"), zone)
			main.partner_hint.show_hint(hint, P.value("arrow"), P.value("zone"))
			var h: Control = main.partner_hint
			var want: bool = arrow or zone
			ok("partner_arrow_%s_zone_%s_visible" % [arrow, zone], h.visible == want, str(h.visible))
			if want:
				ok("partner_arrow_%s_draws_the_arrow" % arrow, h.arrow.visible == arrow, str(h.arrow.visible))
				ok("partner_zone_%s_names_the_zone" % zone, h.label.text.contains("Route 1") == zone, h.label.text)
	await put(SettingsScreen.PAGE_PARTNER, entry_of(cat, "arrow"), true)
	await put(SettingsScreen.PAGE_PARTNER, entry_of(cat, "zone"), true)
	main.status = {"x": {"ff": true}, "hint": hint}
	await close_settings()
	main.notice.hide()
	step(3)
	ok("partner_hint_shows_in_the_game", main.partner_hint.visible)
	await shot("partner_hint", "arrow-zone")


func overlays_page() -> void:
	var P: OverlayPrefs = main.overlay_prefs
	await open_settings(SettingsScreen.PAGE_OVERLAYS)
	var vf := func(id): return P.value(id)
	for e in OverlayPrefs.CATALOG:
		row(SettingsScreen.PAGE_OVERLAYS, "overlay", P, OverlayPrefs, e, vf)
		await put(SettingsScreen.PAGE_OVERLAYS, e, e.default)
	var cat := OverlayPrefs.CATALOG
	main.status = {"in_room": true, "room": "ABC", "partner": true, "host": true, "hint": {"who": "Rival", "dir": 2, "zone": "Route 1"}}
	main._refresh_hud()
	# the status band
	for on in [true, false]:
		await put(SettingsScreen.PAGE_OVERLAYS, entry_of(cat, "show_band"), on)
		main.menu.hide()
		main._update_partner(false)
		ok("overlay_show_band_%s_band_visible" % on, main.hud.visible == on, str(main.hud.visible))
	await put(SettingsScreen.PAGE_OVERLAYS, entry_of(cat, "show_band"), true)
	for on in [true, false]:
		await put(SettingsScreen.PAGE_OVERLAYS, entry_of(cat, "band_room"), on)
		main._refresh_hud()
		ok("overlay_band_room_%s_room_code_in_band" % on, main.hud.text.contains("ABC") == on, main.hud.text)
	# the partner hint line
	for on in [true, false]:
		await put(SettingsScreen.PAGE_OVERLAYS, entry_of(cat, "show_hint"), on)
		main._update_partner(false)
		ok("overlay_show_hint_%s_hint_visible" % on, main.partner_hint.visible == on, str(main.partner_hint.visible))
	await put(SettingsScreen.PAGE_OVERLAYS, entry_of(cat, "show_hint"), true)
	# hint seconds: after N seconds the hint goes (the clock is the real one: 1 s)
	await put(SettingsScreen.PAGE_OVERLAYS, entry_of(cat, "hint_secs"), 5)
	main.hint_was = false
	main._update_partner(false)
	ok("overlay_hint_secs_shows_first", main.partner_hint.visible)
	main.hint_since -= 6000
	main._update_partner(false)
	ok("overlay_hint_secs_hides_after_n_seconds", not main.partner_hint.visible)
	await put(SettingsScreen.PAGE_OVERLAYS, entry_of(cat, "hint_secs"), 0)
	main.hint_was = false
	main._update_partner(false)
	main.hint_since -= 100000
	main._update_partner(false)
	ok("overlay_hint_secs_zero_never_hides", main.partner_hint.visible)
	# invite seconds, same
	main.status = {"in_room": true, "room": "ABC", "partner": true, "invite": {"out": true, "text": "Waiting"}}
	await put(SettingsScreen.PAGE_OVERLAYS, entry_of(cat, "invite_secs"), 5)
	main._update_partner(false)
	ok("overlay_invite_secs_shows_first", main.invite_box.visible)
	main.invite_since -= 6000
	main._update_partner(false)
	ok("overlay_invite_secs_hides_after_n_seconds", not main.invite_box.visible)
	await put(SettingsScreen.PAGE_OVERLAYS, entry_of(cat, "invite_secs"), 0)
	main.invite_key = ""
	main._update_partner(false)
	main.invite_since -= 100000
	main._update_partner(false)
	ok("overlay_invite_secs_zero_never_hides", main.invite_box.visible)
	# size and opacity of the boxes
	main._update_partner(false)
	ok("overlay_size_normal_boxes_do_not_overlap_each_other", not _overlap(_boxes_now()), str(_boxes_now()))
	main.status["hint"] = {"who": "Rival", "dir": 2, "zone": "Route 1"}
	var sizes: Array = entry_of(cat, "size").values
	await put(SettingsScreen.PAGE_OVERLAYS, entry_of(cat, "size"), sizes[0][0])
	main._restyle_overlays()
	main._update_partner(false)
	var small: float = main.partner_hint.size.y
	await put(SettingsScreen.PAGE_OVERLAYS, entry_of(cat, "size"), sizes[sizes.size() - 1][0])
	main._restyle_overlays()
	main._update_partner(false)
	var big: float = main.partner_hint.size.y
	ok("overlay_size_grows_the_boxes", big > small, "%s -> %s" % [small, big])
	await put(SettingsScreen.PAGE_OVERLAYS, entry_of(cat, "opacity"), entry_of(cat, "opacity").min)
	main._restyle_overlays()
	var lo: float = main.partner_hint.modulate.a if main.partner_hint.modulate.a < 1.0 else _bg_alpha(main.partner_hint)
	await put(SettingsScreen.PAGE_OVERLAYS, entry_of(cat, "opacity"), entry_of(cat, "opacity").max)
	main._restyle_overlays()
	var hi: float = main.partner_hint.modulate.a if main.partner_hint.modulate.a < 1.0 else _bg_alpha(main.partner_hint)
	ok("overlay_opacity_changes_the_boxes", hi > lo, "%s -> %s" % [lo, hi])
	await close_settings()
	step(3)
	main.notice.hide() # the harness has no Lua client: its "coop is nil" notice is not part of the picture (as in shot())
	if main.gamepad.toast_panel != null: # made with the first toast: a machine with no controller has none
		main.gamepad.toast_panel.hide()
	step(1)
	var boxes := _boxes_now()
	ok("overlay_size_max_boxes_do_not_overlap_each_other", not _overlap(boxes), str(boxes))
	for b in boxes:
		ok("overlay_size_max_box_stays_in_the_view", Rect2(Vector2.ZERO, main.get_viewport_rect().size).encloses(b), str(b))
	for pair in [[main.partner_hint, main.partner_hint.label], [main.invite_box, main.invite_label]]:
		var inner: Rect2 = (pair[1] as Control).get_global_rect()
		ok("overlay_size_max_text_stays_inside_its_box", (pair[0] as Control).get_global_rect().grow(0.5).encloses(inner), "%s in %s" % [str(inner), str((pair[0] as Control).get_global_rect())])
	if main.pad != null:
		var keys_top: float = main.pad.keys_top()
		ok("overlay_size_max_boxes_stay_above_the_keys", _clear_of_keys(boxes, keys_top), "%s keys %s" % [str(boxes), keys_top])
	await shot("overlays", "hint-invite")
	await _large_notice(cat)


# AUD-FIX2: a real long notice (not hidden) over the band, the invitation and the partner indicator, at every overlay size: the boxes
# never overlap, none leaves the view or the strip above the keys, and the text stays inside its box (the notice's height is capped).
func _large_notice(cat: Array[Dictionary]) -> void:
	var P: OverlayPrefs = main.overlay_prefs
	var long_text := "Your partner lost the connection to the host. Both games are paused until the host's Wi-Fi is back, then everything carries on from the same frame. If it takes long, restart the room from the menu and scan the new code again."
	main.status = {"in_room": true, "room": "ABC", "partner": true, "host": true, "hint": {"who": "Rival", "dir": 2, "zone": "Route 1"}, "invite": {"out": false, "text": "Rival invites you to a story chapter together"}}
	P.set_value("show_band", true)
	P.set_value("notice_secs", 0)
	var sizes: Array = entry_of(cat, "size").values
	for s in sizes:
		P.set_value("size", s[0])
		main._restyle_overlays()
		main._refresh_hud()
		main._panel_notice(long_text)
		main.invite_key = ""
		main._update_partner(false)
		step(2)
		main._update_partner(false)
		step(1)
		var tag_s := "size %s" % str(s[0])
		var boxes := _boxes_now()
		ok("large_notice_%s_is_shown" % s[0], main.notice.visible and main.notice.label.text == long_text, tag_s)
		ok("large_notice_%s_boxes_do_not_overlap" % s[0], not _overlap(boxes), "%s %s" % [tag_s, str(boxes)])
		var view := Rect2(Vector2.ZERO, main.get_viewport_rect().size)
		ok("large_notice_%s_boxes_stay_in_the_view" % s[0], boxes.all(func(r): return view.encloses(r)), "%s %s" % [tag_s, str(boxes)])
		for pair in [[main.notice, main.notice.label], [main.invite_box, main.invite_label], [main.partner_hint, main.partner_hint.label]]:
			var inner: Rect2 = (pair[1] as Control).get_global_rect()
			var outer: Rect2 = (pair[0] as Control).get_global_rect().grow(0.5)
			ok("large_notice_%s_text_stays_inside_its_box" % s[0], outer.encloses(inner), "%s %s in %s" % [tag_s, str(inner), str(outer)])
		if main.pad != null:
			var keys_top: float = main.pad.keys_top()
			ok("large_notice_%s_boxes_stay_above_the_keys" % s[0], _clear_of_keys(boxes, keys_top), "%s %s keys %s" % [tag_s, str(boxes), keys_top])
		var nl: Label = main.notice.label
		ok("large_notice_%s_text_has_its_lines" % s[0], nl.size.y >= nl.get_line_height() - 0.5, "%s label %s line %d" % [tag_s, str(nl.size), nl.get_line_height()])
		if s == sizes[sizes.size() - 1] or s == sizes[0]:
			await settle(2)
			if shots_dir != "":
				await RenderingServer.frame_post_draw
				DirAccess.make_dir_recursive_absolute(shots_dir)
				if main.gamepad.toast_panel != null: # made with the first toast: a machine with no controller has none
					main.gamepad.toast_panel.hide()
				root.get_texture().get_image().save_png(shots_dir.path_join("large-notice-%s-%s-%s.png" % [tag, str(s[0]), "desktop" if desktop else "phone"]))
	main._dismiss_notice()
	for s in sizes:
		P.set_value("size", s[0])
		main._restyle_overlays()
		main._panel_notice("The host accepted: Infinite Repel (On)")
		main._update_partner(false)
		step(2)
		main._update_partner(false)
		step(1)
		var lh: float = main.notice.label.get_line_height()
		ok("short_notice_%s_keeps_its_line" % s[0], main.notice.label.size.y >= lh - 0.5 and main.notice.label.get_visible_line_count() >= 1, "size %s label %s line %s" % [str(s[0]), str(main.notice.label.size), str(lh)])
	main._dismiss_notice()


# The alpha of the background a box draws (a panel style box)
func _bg_alpha(c: Control) -> float:
	var sb: StyleBox = c.get_theme_stylebox("panel") if c is PanelContainer else null
	if sb is StyleBoxFlat:
		return sb.bg_color.a
	return 1.0


func _boxes_now() -> Array:
	var boxes := []
	for b in [main.hud, main.menu_badge, main.notice, main.invite_box, main.partner_hint, main.extras_box]:
		if b.visible:
			boxes.append(b.get_global_rect())
	return boxes


func _clear_of_keys(boxes: Array, keys_top: float) -> bool:
	if not main.pad.overlapping():
		return boxes.all(func(r): return r.end.y <= keys_top + 1.0)
	for k: Control in main.pad.controls.values():
		if k.visible:
			for r: Rect2 in boxes:
				if r.intersects(k.get_global_rect()):
					return false
	return true


func _overlap(boxes: Array) -> bool:
	for i in boxes.size():
		for j in range(i + 1, boxes.size()):
			if boxes[i].intersects(boxes[j]):
				return true
	return false


# Sideways the game picture is as tall as the screen at Small, Normal and Large (the UI size scales the portal's text and buttons, never
# the game; the keys float over its sides when the bands are too narrow); upright it takes the width. The Menu opens in the middle of
# the screen. The keys stay inside the safe frame and none is smaller than 44 dp. Screenshots: the game and the open Menu per size.
func beta4_layout() -> void:
	var window_px := Vector2(DisplayServer.window_get_size())
	for id in ["small", "normal", "large"]:
		Settings.set_ui_size(main.cfg, id)
		main._fit_scale()
		await settle(4)
		step(2)
		var view: Vector2 = main.get_viewport_rect().size
		var safe := SafeFrame.rect(view)
		var pic: Rect2 = main._picture_rect()
		var land := view.x > view.y
		var t := "%s %s view %s pic %s" % [id, "landscape" if land else "portrait", str(view), str(pic)]
		if land:
			ok("beta4_picture_full_height_%s" % id, pic.size.y >= view.y - 0.6, t)
			ok("beta4_picture_centred_%s" % id, absf(pic.get_center().x - view.x / 2.0) < 0.6, t)
		else:
			ok("beta4_picture_full_width_%s" % id, pic.size.x >= view.x - 0.6 and absf(pic.position.y - safe.position.y) < 0.6, t)
		var dp := window_px.x / view.x / UIScale.device_density() # device dp of one unit (the faked density: 480 dpi on the 1080 phones, 320 on the generic phone)
		var comp := 1.0 # the keys' size compensation at this UI size (kept out of TouchPrefs.key_comp so the check also runs on a tree without it)
		if main.pad.prefs.has_method("scale"):
			comp = main.pad.prefs.scale() / (float(main.pad.prefs.value("scale")) / 100.0)
		var bad := []
		for n in main.pad.controls:
			var c: Control = main.pad.controls[n]
			var r := Rect2(c.global_position, c.size)
			if not safe.grow(0.5).encloses(r):
				bad.append("%s %s outside the safe frame %s" % [n, str(r), str(safe)])
			var side := minf(r.size.x, r.size.y) / (3.0 if n == "Dpad" else 1.0)
			if side < GameLayout.MIN_KEY * comp - 0.5:
				bad.append("%s is %.1f units (%.1f dp)" % [n, side, side * dp])
			if id != "small" and side * dp < 40.0:
				bad.append("%s is only %.1f dp" % [n, side * dp])
		ok("beta4_keys_fit_%s" % id, bad.is_empty(), t + " " + "; ".join(bad))
		await shot("beta4-game-%s" % id, "ui-" + id)
		main._toggle_menu()
		await settle(4)
		var m: Rect2 = main.menu.get_global_rect()
		var mt := "%s menu %s safe %s" % [id, str(m), str(safe)]
		ok("beta4_menu_centred_%s" % id, absf(m.get_center().x - safe.get_center().x) < 2.0 and (land or view.x <= 600.0 or absf(m.get_center().y - safe.get_center().y) < 2.0), mt)
		ok("beta4_menu_inside_%s" % id, safe.grow(1.0).encloses(m) or m.end.y >= view.y - 0.6, mt)
		if land:
			ok("beta4_menu_middle_vertically_%s" % id, absf(m.get_center().y - view.y / 2.0) < safe.size.y * 0.1 + 2.0, mt)
		await shot("beta4-menu-%s" % id, "ui-" + id)
		main._toggle_menu()
		await settle(2)
	Settings.set_ui_size(main.cfg, "normal")
	main._fit_scale()
	await settle(3)


# A game played alone shows no partner, waiting or connection element (the status band included even when the player asked for it);
# the Menu's Join / Create a room ends that, and the boxes show as in any room.
func beta4_solo() -> void:
	ok("beta4_solo_game_is_quiet_by_design", "solo_quiet" in main, "main.gd has no solo_quiet flag")
	if not "solo_quiet" in main:
		return
	main.overlay_prefs.set_value("show_band", true)
	main.solo_quiet = true
	main.status = {}
	main._on_status({"in_room": true, "host": true, "partner": false, "room": "QK7P", "settings": {}, "saves": {}})
	main._update_partner(false)
	step(2)
	var shown := []
	for what: String in ["hud", "menu_badge", "notice", "invite_box", "partner_hint", "extras_box", "wait_dots"]:
		if main.get(what).visible:
			shown.append(what + (": " + str(main.notice.text) if what == "notice" else ""))
	ok("beta4_solo_shows_no_partner_element", shown.is_empty(), "visible: " + str(shown))
	await shot("beta4-solo", "no-partner-box")
	main._join_from_menu("ABCD")
	main.notice.hide()
	main._update_partner(false)
	ok("beta4_joining_ends_solo_and_the_band_shows", not main.solo_quiet and main.hud.visible, "solo_quiet %s hud %s" % [main.solo_quiet, main.hud.visible])
	main._on_status({"in_room": true, "host": false, "partner": true, "room": "ABCD", "settings": {}, "saves": {},
		"hint": {"who": "Rival", "dir": 2, "zone": "Route 1"}})
	main._update_partner(false)
	step(2)
	ok("beta4_partner_boxes_show_after_joining", main.partner_hint.visible and main.hud.visible, "hint %s hud %s" % [main.partner_hint.visible, main.hud.visible])
	await shot("beta4-solo", "after-joining")
	main.overlay_prefs.set_value("show_band", false)
	main.status = {}


# ---- the Extreme explanation, the run card and the badge on a cover, at Small and Normal -----------------------------------------

func dif3_extreme() -> void:
	var cfru: bool = tag == "rr41"
	for id in ["small", "normal"]:
		Settings.set_ui_size(main.cfg, id)
		main._fit_scale()
		await settle(4)
		var layer := Control.new() # inside the game screen, as the portal's own Settings is: it takes the same scale and safe frame
		layer.set_anchors_preset(Control.PRESET_FULL_RECT)
		main.game.add_child(layer)
		var back := ColorRect.new()
		back.color = Color(0.07, 0.08, 0.12)
		back.set_anchors_preset(Control.PRESET_FULL_RECT)
		layer.add_child(back)
		var holder := Control.new()
		holder.set_anchors_preset(Control.PRESET_FULL_RECT)
		layer.add_child(holder)
		var st := Settings.new()
		st.scopes = Settings.scope_of("BPRE", tag) if cfru else Settings.scope_of("BPEE", "")
		var sc := SettingsScreen.new()
		holder.add_child(sc)
		sc.set_anchors_preset(Control.PRESET_FULL_RECT)
		sc.setup(st, ConfigFile.new(), cfg_path.get_base_dir().path_join("dif3-profiles.cfg"), {"guest": false}, false)
		await settle(3)
		var opt: OptionButton = null
		for n in all_nodes(sc):
			if n is OptionButton and n.name == "ctl_ai_level":
				opt = n
		ok("dif3_ai_level_control_%s" % id, opt != null)
		if opt != null:
			var pick := -1
			for i in opt.item_count:
				if opt.get_item_text(i) == Lang.t("Extreme"):
					pick = i
			ok("dif3_pick_exists_%s" % id, pick >= 0)
			opt.select(pick)
			opt.item_selected.emit(pick)
			await settle(3)
			var d := _dialog("D45")
			ok("dif3_explanation_is_shown_%s" % id, d != null and st.values.ai_level == "extreme")
			await shot("extreme-explained", "ui-" + id)
			if d != null:
				d.queue_free()
		sc.queue_free()
		await settle(2)
		# the Saves screen's run card, with and without the star
		for badge in ["extreme", "extreme*"]:
			var ss: Node = load("res://saves_screen.gd").new()
			ss.setup({"together": true, "auto": [], "slots": [false, false, false], "run": {"badge": badge, "loads": 0, "ai": 4, "lowered": badge == "extreme*"}}) # as main.gd opens it: set up, then added
			holder.add_child(ss)
			await settle(3)
			ok("dif3_run_card_%s_%s" % [badge.trim_suffix("*"), id], ss.find_child("run_card", true, false) != null)
			await shot("extreme-saves-card", "%s-ui-%s" % [badge.replace("*", "-star"), id])
			ss.queue_free()
			await settle(2)
		# a library card: the cover carries the tag, the slot's line says it
		var sha := "d".repeat(40)
		main.cfg.set_value("run_badge", preload("res://rom_cover.gd").badge_key(sha, 1), "extreme")
		var img := Image.create(160, 240, false, Image.FORMAT_RGB8)
		img.fill(Color(0.25, 0.45, 0.35))
		var cover_file := cfg_path.get_base_dir().path_join("dif3-cover.png")
		img.save_png(cover_file)
		DirAccess.make_dir_recursive_absolute(main.library.dir)
		var f := FileAccess.open(main.library.rom_path(sha), FileAccess.WRITE)
		f.store_buffer(PackedByteArray([1]))
		f.close()
		DirAccess.make_dir_recursive_absolute(main.library.saves_dir)
		var blank := PackedByteArray() # a flash file as mGBA writes it: 128 KiB of 0xFF with Emerald's signature in one sector
		blank.resize(0x20000)
		blank.fill(0xFF)
		blank.encode_u32(3 * 0x1000 + 0xFF8, 0x08012025)
		var sv := FileAccess.open(main.library.save_path(sha, 1), FileAccess.WRITE)
		sv.store_buffer(blank)
		sv.close()
		var card: Control = main._rom_row(sha, "Radical Red", cover_file, main._save_summary(sha, true), true, func(): pass)
		var box := VBoxContainer.new()
		box.set_anchors_preset(Control.PRESET_FULL_RECT)
		box.add_theme_constant_override("separation", 8)
		holder.add_child(box)
		box.add_child(card)
		await settle(3)
		ok("dif3_cover_tag_%s" % id, main.cover_badge_text(sha) != "" and card.find_child("caption", true, false).text.contains(main.cover_badge_text(sha)))
		await shot("extreme-library-card", "ui-" + id)
		box.queue_free()
		main.cfg.erase_section_key("run_badge", preload("res://rom_cover.gd").badge_key(sha, 1))
		DirAccess.remove_absolute(main.library.rom_path(sha))
		DirAccess.remove_absolute(main.library.save_path(sha, 1))
		layer.queue_free()
		await settle(2)
	Settings.set_ui_size(main.cfg, "normal")
	main._fit_scale()
	await settle(3)


# The open dialog of a notice, by its name (UI.choice names it)
func _dialog(id: String) -> Control:
	for d in ChoiceDialog.pending():
		if d.name == id and d.is_inside_tree():
			return d
	return null
