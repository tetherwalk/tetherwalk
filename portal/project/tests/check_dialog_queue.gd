# SPDX-License-Identifier: GPL-3.0-or-later

## A question queued behind another one belongs to a screen: when that screen is freed before its turn, it is never shown.
extends SceneTree


func _initialize() -> void:
	await process_frame
	var ui: Script = load("res://ui.gd")
	var screen := Control.new()
	root.add_child(screen)
	var first: Control = ui.choice("one", "", [{"text": "OK", "cancel": true}])
	var second: Control = ui.choice("two", "", [{"text": "OK", "cancel": true}], {"owner": screen, "name": "second"})
	var third: Control = ui.choice("three", "", [{"text": "OK", "cancel": true}])
	await process_frame
	screen.free()
	first.cancel()
	await process_frame
	await process_frame
	var dropped: bool = not is_instance_valid(second) or not second.is_inside_tree()
	print("DQ owner_gone=%s" % ("ok" if dropped else "FAIL"))
	print("DQ next_shown=%s" % ("ok" if is_instance_valid(third) and third.is_inside_tree() else "FAIL"))

	# The showing question's screen is taken away (the parent is busy removing it): the next one in line must still show
	third.cancel()
	await process_frame
	var left := Control.new()
	root.add_child(left)
	var owned: Control = ui.choice("four", "", [{"text": "OK", "cancel": true}], {"owner": left})
	var waiting: Control = ui.choice("five", "", [{"text": "OK", "cancel": true}])
	await process_frame
	root.remove_child(left)
	await process_frame
	await process_frame
	print("DQ after_owner_left=%s" % ("ok" if is_instance_valid(waiting) and waiting.is_inside_tree() and not is_instance_valid(owned) else "FAIL"))
	left.free()

	# A question freed while it waited in line is passed over
	var gone: Control = ui.choice("six", "", [{"text": "OK", "cancel": true}])
	var last: Control = ui.choice("seven", "", [{"text": "OK", "cancel": true}])
	await process_frame
	gone.free()
	waiting.cancel()
	await process_frame
	await process_frame
	print("DQ freed_in_line_is_passed_over=%s" % ("ok" if is_instance_valid(last) and last.is_inside_tree() else "FAIL"))

	# A long list in the body (the games of a zip file): the pad's focus stays in view
	last.cancel()
	await process_frame
	var box := VBoxContainer.new()
	for i in 30:
		var b := Button.new()
		b.text = "game %d" % i
		box.add_child(b)
	var list: Control = ui.choice("list", "", [{"text": "Cancel", "cancel": true}], {"name": "list", "content": box})
	for i in 4:
		await process_frame
	var bottom: Button = box.get_child(29)
	bottom.grab_focus()
	for i in 4:
		await process_frame
	var scroll: ScrollContainer = list.find_child("scroll", true, false)
	print("DQ list_focus_seen=%s" % ("ok" if scroll.get_global_rect().grow(1).encloses(bottom.get_global_rect()) else "FAIL"))

	# A long text put in as the content (what an import replaces): a keyboard or a pad can read it, as a long body
	list.cancel()
	await process_frame
	var words := Label.new()
	words.text = "\n".join(range(60).map(func(i: int) -> String: return "line %d" % i))
	var told: Control = ui.choice("text", "", [{"text": "Cancel", "cancel": true}], {"name": "text", "content": words})
	for i in 4:
		await process_frame
	scroll = told.find_child("scroll", true, false)
	var takes: bool = scroll.focus_mode == Control.FOCUS_ALL
	if takes:
		scroll.grab_focus()
	var down := InputEventAction.new()
	down.action = "ui_down"
	down.pressed = true
	root.push_input(down)
	for i in 2:
		await process_frame
	print("DQ text_content_is_read_with_keys=%s" % ("ok" if takes and scroll.scroll_vertical > 0 else "FAIL focus %s at %d" % [takes, scroll.scroll_vertical]))
	quit(0)
