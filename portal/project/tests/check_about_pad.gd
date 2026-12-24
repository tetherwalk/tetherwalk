# SPDX-License-Identifier: GPL-3.0-or-later

## Help and about on a wide window with arrows or a D-pad only: every button of the page is reached from its category. The page
## begins with long text, so by geometry alone "right" from the category went to the level picker at the top and no key led down.
## Caller: about-pad.test.mjs
extends SceneTree


func _initialize() -> void:
	await process_frame
	var main: Node = load("res://main.tscn").instantiate()
	root.add_child(main)
	await _frames(8)
	for size: Vector2i in [Vector2i(1280, 720), Vector2i(640, 360)]:
		root.size = size
		await _frames(8)
		main.call("_open_settings")
		await _frames(8)
		var cat: BaseButton = main.find_child("cat_Help and about", true, false)
		cat.grab_focus()
		cat.pressed.emit()
		await _frames(8)
		var seen := {cat: true}
		var queue: Array = [cat]
		while not queue.is_empty():
			var c: Control = queue.pop_front()
			for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
				var n := c.find_valid_focus_neighbor(side)
				if n != null and not seen.has(n):
					seen[n] = true
					queue.append(n)
		var box: Control = main.find_child("about_notices", true, false).get_parent().get_parent()
		var buttons := box.find_children("*", "BaseButton", true, false).filter(func(b: BaseButton): return b.is_visible_in_tree() and not b.disabled and b.focus_mode == Control.FOCUS_ALL)
		var lost := buttons.filter(func(b: Control): return not seen.has(b)).map(func(b: Button): return b.text)
		print("ABOUT reached_%d=%s %d buttons %s" % [size.x, "ok" if lost.is_empty() and buttons.size() >= 3 else "FAIL", buttons.size(), lost])
		main.call("_back", true)
		await _frames(8)
	quit(0)


func _frames(n: int) -> void:
	for i in n:
		await process_frame
