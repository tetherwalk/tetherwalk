# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "games_move" (run by `node portal/check.mjs ui`): the two buttons that move every game, at the foot of the Save
# files list, in every language on a 360-wide phone and on 640x360: inside the page, their text whole, reached by a pad from the card above.
# Then the question of "Bring my games from a file..." and its closing card, with two games and with nine of six save files each, also on
# 1280x720: inside the screen, its buttons visible, the list read to its end by finger, pad and keyboard, and left without a change.
extends "res://tests/ui/ui_base.gd"

const SlotScreen := preload("res://slot_screen.gd")
const SlotStore := preload("res://slot_store.gd")
const GamesMove := preload("res://games_move.gd")


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	var before: String = Lang.code
	var lib := RomLibrary.new()
	lib.dir = "user://check_ui_roms"
	lib.saves_dir = "user://check_ui_roms/saves"
	lib.checkpoints_dir = "user://check_ui_roms/checkpoints"
	DirAccess.make_dir_recursive_absolute(lib.saves_dir)
	for code in Lang.CODES:
		Lang.set_code(code)
		for size: Vector2 in [Vector2(360, 780), Vector2(640, 360)]:
			var tag := "move_%s_%d_" % [code, int(size.x)]
			var pv := probe_view(size)
			var s := SlotScreen.new()
			s.busy = func(): return false
			s.setup(SlotStore.new(lib), "f3ae088181bf583e55daf962a92bb46f4f1d07b7", "Emerald", Settings.new(), ConfigFile.new())
			pv[1].add_child(s)
			await settle_layout()
			var out: Button = s.find_child("games_copy", true, false)
			var back: Button = s.find_child("games_bring", true, false)
			ok(tag + "there", out != null and back != null)
			if out != null and back != null:
				for b: Button in [out, back]:
					var r := b.get_global_rect()
					ok(tag + str(b.name) + "_fits", r.position.x >= -0.5 and r.end.x <= size.x + 0.5 and r.size.y >= 48.0, str(r))
				out.grab_focus()
				await process_frame
				var down := out.find_valid_focus_neighbor(SIDE_BOTTOM)
				var up := out.find_valid_focus_neighbor(SIDE_TOP)
				ok(tag + "pad", down == back and up != null and up != out and back.find_valid_focus_neighbor(SIDE_TOP) == out, "%s %s" % [down, up])
			pv[0].queue_free()
			await process_frame
	Gamepad.ensure_ui_events() # B, the d-pad and the stick move the menus, as in the app
	for code in Lang.CODES:
		Lang.set_code(code)
		for size: Vector2 in [Vector2(360, 780), Vector2(640, 360), Vector2(1280, 720)]:
			for long in [false, true]:
				await cards(lib, "%s_%d_%s_" % [code, int(size.x), "nine" if long else "two"], size, long, code == "en" or code == "de")
	Lang.set_code(before)
	finish_run()


# What games_file.plan() answers: `n` games of `slots` save files, with one place taken and, in the last game, the game missing here
func a_plan(long: bool) -> Dictionary:
	var games: Array = []
	for i in (9 if long else 2):
		var slots: Array = []
		for n in range(1, (7 if long else 3)):
			slots.append({"state": "new", "title": "Save file %d, the long walk with my partner" % n, "n": n, "to": n, "clash": 0})
		games.append({"name": "Pokemon Emerald Version, the copy of the living room %d" % (i + 1), "slots": slots, "have": true, "modified": false, "sha1": str(i)})
	games[0].slots[0].to = 7 # its place is taken
	games[0].slots[0].clash = 2
	games[-1].have = false
	return {"games": games}


func what_came_in(p: Dictionary) -> Dictionary:
	var came: Array = []
	for g: Dictionary in p.games:
		came.append([g, {"pair": "x", "role": "host"}])
		g.have = false
	return {"in": came, "failed": [p.games[0].name], "cfg_failed": true}


# Both cards of one language, size and list; `deep`: also read to the end by finger, pad and keyboard (two languages are enough: the input is the same)
func cards(lib: RomLibrary, tag: String, size: Vector2, long: bool, deep: bool) -> void:
	var pv := probe_view(size)
	var s := SlotScreen.new()
	s.busy = func(): return false
	s.setup(SlotStore.new(lib), "f3ae088181bf583e55daf962a92bb46f4f1d07b7", "Emerald", Settings.new(), ConfigFile.new())
	pv[1].add_child(s)
	await settle_layout()
	var changes := [0]
	s.changed.connect(func(): changes[0] += 1)
	var p := a_plan(long)
	for kind in ["plan", "done"]:
		var t: String = tag + kind + "_"
		if kind == "plan":
			GamesMove.ask(s, p)
		else:
			GamesMove.done(s, what_came_in(p))
		await settle_layout()
		var d: Control = dlg_named("games_plan_dialog" if kind == "plan" else "games_done_dialog")
		ok(t + "there", d != null)
		if d == null:
			continue
		var screen := Rect2(Vector2.ZERO, size).grow(0.5)
		ok(t + "inside", screen.encloses(d.panel.get_global_rect()), "%s in %s" % [d.panel.get_global_rect(), size])
		for b: Button in d.buttons:
			var holder: ScrollContainer = d.find_child("button_scroll", true, false)
			ok(t + str(b.name) + "_visible", screen.encloses(b.get_global_rect()) and holder.get_global_rect().grow(0.5).encloses(b.get_global_rect()), "%s in %s" % [b.get_global_rect(), holder.get_global_rect()])
		ok(t + "focus", pv[0].gui_get_focus_owner() == d.buttons[0], str(pv[0].gui_get_focus_owner()))
		var scroll: ScrollContainer = d.find_child("scroll", true, false)
		var end := int(scroll.get_v_scroll_bar().max_value - scroll.size.y)
		ok(t + "text_fits_wide", d.body_label.size.x <= scroll.size.x + 0.5, "%s %s" % [d.body_label.size.x, scroll.size.x])
		if long:
			ok(t + "is_long", end > 0 and scroll.size.y >= 80.0, "end %d of height %s" % [end, scroll.size.y])
		if deep and end > 0:
			await read_it_all(pv[0], d, scroll, end, t)
		if kind == "plan":
			if long:
				ChoiceDialog.back(s) # Android's back
			else:
				pv[0].push_input(kk(KEY_ESCAPE))
		else:
			pv[0].push_input(jb(0, ui_cancel_button()))
		await settle_layout()
		ok(t + "left", open_dialogs().is_empty() and changes[0] == 0, "%d dialogs, %d changes" % [open_dialogs().size(), changes[0]])
		clear_dialogs()
	pv[0].queue_free()
	await process_frame


func read_it_all(vp: SubViewport, d: Control, scroll: ScrollContainer, end: int, t: String) -> void:
	# a finger dragging the text up
	var x := scroll.get_global_rect().get_center().x
	for swipe in 60:
		if scroll.scroll_vertical >= end:
			break
		await drag(vp, Vector2(x, scroll.get_global_rect().end.y - 8), Vector2(x, scroll.get_global_rect().position.y + 8))
	ok(t + "finger_reads_to_end", scroll.scroll_vertical >= end - 1, "%d of %d" % [scroll.scroll_vertical, end])
	for way in ["pad", "stick", "keys"]:
		scroll.scroll_vertical = 0
		(d.buttons[0] as Button).grab_focus()
		await process_frame
		await nudge(vp, way, -1) # up from the buttons: the text
		for i in 300:
			if scroll.scroll_vertical >= end:
				break
			await nudge(vp, way, 1)
		ok(t + way + "_reads_to_end", scroll.scroll_vertical >= end - 1, "%d of %d, focus %s" % [scroll.scroll_vertical, end, vp.gui_get_focus_owner()])
		for i in 6:
			if vp.gui_get_focus_owner() in d.buttons:
				break
			await nudge(vp, way, 1)
		ok(t + way + "_back_to_the_buttons", vp.gui_get_focus_owner() in d.buttons, str(vp.gui_get_focus_owner()))


func nudge(vp: SubViewport, way: String, dir: int) -> void:
	if way == "pad":
		var b := JOY_BUTTON_DPAD_UP if dir < 0 else JOY_BUTTON_DPAD_DOWN
		vp.push_input(jb(0, b))
		vp.push_input(jb(0, b, false))
	elif way == "keys":
		var k := KEY_UP if dir < 0 else KEY_DOWN
		vp.push_input(kk(k))
		vp.push_input(kk(k, false))
	else:
		for value in [float(dir), 0.0]:
			var m := InputEventJoypadMotion.new()
			m.axis = JOY_AXIS_LEFT_Y
			m.axis_value = value
			Input.parse_input_event(m) # the menus move on a stick only once Input has seen it go past the dead zone
			Input.flush_buffered_events()
			vp.push_input(m)
	await process_frame


func drag(vp: SubViewport, from: Vector2, to: Vector2) -> void:
	var down := InputEventScreenTouch.new()
	down.position = from
	down.pressed = true
	vp.push_input(down, true)
	await process_frame
	var last := from
	for i in range(1, 7):
		var m := InputEventScreenDrag.new()
		m.position = from.lerp(to, i / 6.0)
		m.relative = m.position - last
		last = m.position
		vp.push_input(m, true)
		await process_frame
	var up := InputEventScreenTouch.new()
	up.position = to
	vp.push_input(up, true)
	for i in 3:
		await process_frame
