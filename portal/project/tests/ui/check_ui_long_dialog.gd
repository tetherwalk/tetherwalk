# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "long_dialog" (run by `node portal/check.mjs ui`): a question whose text is longer than the screen is read with the
# keyboard, the d-pad and the left stick too, not only with a finger: up from the buttons takes the text, down reads it and comes back.
extends "res://tests/ui/ui_base.gd"


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	Gamepad.ensure_ui_events()
	var long_text := "\n".join(range(60).map(func(i): return "Line %d" % i))
	for size: Vector2 in [Vector2(360, 780), Vector2(640, 360)]:
		var tag := "long_%d_" % int(size.x)
		var pv := probe_view(size)
		var vp: SubViewport = pv[0]
		var owner := Control.new()
		pv[1].add_child(owner)
		var d: Control = ChoiceDialog.open("Title", long_text, [{"text": "Go", "kind": "primary"}, {"text": "Cancel", "cancel": true}], {"owner": owner})
		await settle_layout()
		var scroll: ScrollContainer = d.find_child("scroll", true, false)
		var end := int(scroll.get_v_scroll_bar().max_value - scroll.size.y)
		ok(tag + "is_long", end > 0 and vp.gui_get_focus_owner() == d.buttons[0], "%d %s" % [end, vp.gui_get_focus_owner()])
		await key(vp, KEY_UP)
		if vp.gui_get_focus_owner() != scroll: # stacked buttons: one more up from the lower one
			await key(vp, KEY_UP)
		ok(tag + "up_takes_the_text", vp.gui_get_focus_owner() == scroll and scroll.has_focus(true) and scroll.scroll_vertical == 0, str(vp.gui_get_focus_owner()))
		await key(vp, KEY_DOWN)
		var one := scroll.scroll_vertical
		ok(tag + "down_reads", one > 0 and one <= scroll.size.y, "%d of page %d" % [one, scroll.size.y])
		await key(vp, KEY_UP)
		ok(tag + "up_reads_back", scroll.scroll_vertical == 0, str(scroll.scroll_vertical))
		for value in [0.6, 0.8, 1.0, 1.0]: # one push of the stick, as a pad reports it
			await stick(vp, value)
		ok(tag + "one_push_one_step", scroll.scroll_vertical == one and vp.gui_get_focus_owner() == scroll, "%d, one step %d" % [scroll.scroll_vertical, one])
		await stick(vp, 0.0)
		await stick(vp, 1.0)
		await stick(vp, 0.0)
		ok(tag + "next_push_next_step", scroll.scroll_vertical > one, str(scroll.scroll_vertical))
		for i in 60:
			if vp.gui_get_focus_owner() != scroll:
				break
			await key(vp, KEY_DOWN)
		ok(tag + "end_then_buttons", scroll.scroll_vertical >= end - 1 and vp.gui_get_focus_owner() in d.buttons, "%d of %d, %s" % [scroll.scroll_vertical, end, vp.gui_get_focus_owner()])
		clear_dialogs()
		await process_frame
		var short: Control = ChoiceDialog.open("Title", "One line", [{"text": "Go", "kind": "primary"}], {"owner": owner})
		await settle_layout()
		ok(tag + "short_text_takes_no_focus", (short.find_child("scroll", true, false) as ScrollContainer).focus_mode == Control.FOCUS_NONE)
		clear_dialogs()
		vp.queue_free()
		await process_frame
	finish_run()


func key(vp: SubViewport, code: int) -> void:
	vp.push_input(kk(code))
	vp.push_input(kk(code, false))
	await process_frame


func stick(vp: SubViewport, value: float) -> void:
	var m := InputEventJoypadMotion.new()
	m.axis = JOY_AXIS_LEFT_Y
	m.axis_value = value
	vp.push_input(m)
	await process_frame
