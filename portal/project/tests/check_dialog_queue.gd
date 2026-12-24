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
	quit(0)
