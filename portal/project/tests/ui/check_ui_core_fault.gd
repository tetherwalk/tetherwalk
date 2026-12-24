# SPDX-License-Identifier: GPL-3.0-or-later

extends "res://tests/ui/ui_base.gd"

const VIEWS := {"phone": Vector2i(360, 800), "low": Vector2i(640, 360)}
const DLL := "libmgba_godot.windows.template_release.x86_64.dll"
const SO := "libmgba_godot.linux.template_release.x86_64.so"
const ARM := "libmgba_godot.linux.template_release.arm64.so"

var empty := "user://check_core_fault/empty"
var full := "user://check_core_fault/full"
var arm := "user://check_core_fault/arm"


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	for d in [empty, full, arm]:
		DirAccess.make_dir_recursive_absolute(d)
	for f in [full + "/" + DLL, full + "/" + SO, arm + "/" + ARM]:
		FileAccess.open(f, FileAccess.WRITE).store_8(0)
	faults()
	words()
	await fits()
	for f in [full + "/" + DLL, full + "/" + SO, arm + "/" + ARM, empty, full, arm, "user://check_core_fault"]:
		DirAccess.remove_absolute(f)
	finish_run()


func faults() -> void:
	var n: GDScript = Notices
	ok("fault_function", n.has_method("core_fault"))
	if not n.has_method("core_fault"):
		return
	for row in [["Windows", empty, "missing"], ["Windows", full, "blocked"], ["Windows", arm, "missing"], ["Linux", empty, "missing"],
			["Linux", full, "blocked"], ["Linux", arm, "blocked"], ["Android", empty, "other"], ["Android", full, "other"]]:
		var got: String = n.call("core_fault", row[1], row[0])
		ok("fault_%s_%s" % [row[0], str(row[1]).get_file()], got == row[2], got)


func said(os_name: String, dir: String) -> String:
	var sp := Notices.spec("N2", {"os": os_name, "dir": dir})
	return sp.body + "\n".join(PackedStringArray(sp.steps))


func words() -> void:
	var seen := {}
	for row in [["Windows", empty], ["Windows", full], ["Linux", empty], ["Linux", full], ["Android", empty]]:
		var tag := "%s_%s" % [row[0], str(row[1]).get_file()]
		var sp := Notices.spec("N2", {"os": row[0], "dir": row[1]})
		var text := said(row[0], row[1])
		seen[text] = true
		ok("words_%s_three_steps_at_most" % tag, sp.steps.size() <= 3 and text != "", str(sp.steps.size()))
		# every "turn off" in the English text is a "do not"
		ok("words_%s_never_asks_to_turn_off" % tag, text.to_lower().count("turn ") == text.to_lower().count("do not turn "), text)
	ok("words_each_case_has_its_own", seen.size() == 5, str(seen.size()))
	ok("words_missing_says_so", said("Windows", empty).contains("not beside"), said("Windows", empty))
	ok("words_blocked_is_not_certain", said("Windows", full).contains("may have blocked"), said("Windows", full))


func fits() -> void:
	var was := root.size
	var was_mode := root.content_scale_mode # one UI unit a pixel, so VIEWS are what the dialog sees
	var was_factor := root.content_scale_factor
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	for code in Lang.CODES:
		Lang.set_code(code)
		for v: String in VIEWS:
			root.content_scale_factor = 1.0
			root.size = VIEWS[v]
			await settle_layout()
			ok("%s_%s_view_is_resized" % [code, v], Vector2i(root.get_visible_rect().size) == VIEWS[v], str(root.get_visible_rect().size))
			for row in [["Windows", empty], ["Windows", full], ["Linux", empty], ["Linux", full], ["Android", empty]]:
				var tag := "%s_%s_%s_%s" % [code, v, row[0], str(row[1]).get_file()]
				var d := Notices.open("N2", root, {"os": row[0], "dir": row[1]})
				await settle_layout()
				await create_timer(0.4).timeout
				var view := Rect2(Vector2.ZERO, d.get_viewport_rect().size).grow(0.5)
				var okb := button(d, Lang.t("OK"))
				ok(tag + "_fits", okb != null and view.encloses(d.panel.get_global_rect()) and view.encloses(okb.get_global_rect()) and clipped(d).is_empty()
					and too_wide(d, view.size.x, view.size.x, view.size.x).is_empty(), "%s in %s, %s" % [d.panel.get_global_rect(), view.size, clipped(d)])
				clear_dialogs()
				await process_frame
	Lang.set_code("en")
	root.size = was
	root.content_scale_mode = was_mode
	root.content_scale_factor = was_factor
