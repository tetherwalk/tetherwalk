# SPDX-License-Identifier: GPL-3.0-or-later

# UI4 headless check, run by portal/check.mjs: the UI size default and its three distinct steps, the drop-down maximum size and the story
# panel's placement. Prints "UI4 name=ok|FAIL detail" and "UI4 done failed=N".
extends SceneTree

const Settings := preload("res://settings.gd")
const UIScale := preload("res://ui_scale.gd")
const UI := preload("res://ui.gd")
const GameLayout := preload("res://game_layout.gd")
const OverlayStyle := preload("res://overlay_style.gd")
const ExtrasOverlay := preload("res://extras_overlay.gd")

var failed := 0


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("UI4 %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func steps(px: Vector2, density: float) -> Array:
	return [UIScale.handheld_px_per_unit(px, density, 0.75), UIScale.handheld_px_per_unit(px, density, 1.0), UIScale.handheld_px_per_unit(px, density, 1.5)]


func _initialize() -> void:
	# the default and what a stored value keeps
	var cfg := ConfigFile.new()
	ok("default_is_small", Settings.ui_size(cfg) == "small" and Settings.ui_size_factor(cfg) == 0.75)
	cfg.set_value("portal", "ui_size", "normal")
	ok("stored_normal_stays", Settings.ui_size(cfg) == "normal" and Settings.ui_size_factor(cfg) == 1.0)
	cfg.set_value("portal", "ui_size", "nonsense")
	ok("unknown_is_default", Settings.ui_size(cfg) == "small")
	# "Extra large": offered only on a PC screen where it draws bigger than Large, and never a default
	var was_fake: Dictionary = UIScale.fake
	var offered := []
	for screen in [[1366, 768, 96, 0], [1920, 1080, 96, 0], [2560, 1440, 96, 0], [3840, 2160, 96, 0], [3840, 2160, 192, 0], [2400, 1080, 420, 1]]:
		UIScale.fake = {"w": float(screen[0]), "h": float(screen[1]), "dpi": float(screen[2]), "handheld": screen[3]}
		offered.append(Settings.ui_sizes(ConfigFile.new()).size() == 4)
	ok("xlarge_only_on_a_big_pc_screen", offered == [false, false, true, true, false, false], str(offered))
	var big := ConfigFile.new()
	Settings.set_ui_size(big, "xlarge")
	UIScale.fake = {"w": 1366.0, "h": 768.0, "dpi": 96.0, "handheld": 0}
	ok("xlarge_stored_stays_listed", Settings.ui_size(big) == "xlarge" and Settings.ui_sizes(big).size() == 4 and Settings.ui_size_factor(big) == 2.0)
	var uhd := Vector2(3840, 2160)
	ok("xlarge_is_bigger_on_4k_and_fits_a_laptop", UIScale.desktop_px_per_unit(uhd, 1.0, 2.0) == 2.0 and UIScale.desktop_px_per_unit(uhd, 1.0, 1.5) == 1.5
		and UIScale.desktop_px_per_unit(Vector2(1366, 768), 1.0, 2.0) == UIScale.desktop_px_per_unit(Vector2(1366, 768), 1.0, 1.5))
	UIScale.fake = was_fake
	# three distinct factors on every phone class; Large is what it was (the 320-unit limit)
	var bad := []
	for dpi in [240, 280, 320, 360, 400, 420, 440, 480, 560]:
		for px in [Vector2(720, 1600), Vector2(1080, 2400), Vector2(1440, 3200), Vector2(1080, 2340)]:
			var s := steps(px, dpi / 160.0)
			var old_large := minf(UIScale.round_half(dpi / 160.0 * 1.5), floorf(px.x / 320.0 / 0.5) * 0.5)
			var distinct: bool = s[0] < s[1] and (s[1] < s[2] or s[2] < 2.5) # a 720 px phone cannot have three (UI_scale NORMAL_FLOOR)
			if not distinct or not is_equal_approx(s[2], maxf(old_large, 0.5)):
				bad.append("%d dpi %s: %s" % [dpi, px, s])
	ok("phone_three_distinct_large_unchanged", bad.is_empty(), str(bad.slice(0, 6)))
	var owner_phone := steps(Vector2(1080, 2400), 3.0) # 360 dp wide (density 3.0)
	ok("owner_phone_numbers", owner_phone == [2.0, 2.5, 3.0], str(owner_phone))
	ok("normal_halfway", is_equal_approx(owner_phone[1], (owner_phone[0] + owner_phone[2]) / 2.0))
	ok("normal_unchanged_where_not_clamped", steps(Vector2(1080, 2400), 2.625)[1] == 2.5 and steps(Vector2(1440, 3200), 3.5)[1] == 3.5)
	# a font pixel stays whole device pixels
	ok("steps_whole_pixels", steps(Vector2(1080, 2400), 3.0).all(func(v): return is_equal_approx(fmod(v * 2.0, 1.0), 0.0)))
	# the drop-down gets a maximum size from the view when it opens
	var win := Window.new()
	win.size = Vector2i(800, 360)
	root.add_child(win)
	await process_frame
	var opt := OptionButton.new()
	win.add_child(opt)
	for i in 30:
		opt.add_item("item %d" % i, i)
	UI.scroll_popup(opt)
	var pm := opt.get_popup()
	pm.about_to_popup.emit()
	ok("popup_max_size_follows_view", pm.max_size.y > 0 and pm.max_size.y < 360 and pm.max_size.x < 800, str(pm.max_size))
	# the story panel: over the picture the default top slot becomes the corner and the card stays out of the picture's top-centre
	ok("extras_slot_rules", GameLayout.extras_slot("top", false) == "corner" and GameLayout.extras_slot("top", true) == "top"
		and GameLayout.extras_slot("bottom", false) == "bottom" and GameLayout.extras_slot("custom", false) == "custom")
	var box := ExtrasOverlay.new()
	var plain := Theme.new() # the check tree has no app theme: the compact font size (a UITheme.sized variation) falls back to its base type, so pin that at 14
	plain.set_font_size("font_size", "Label", 14)
	box.theme = plain
	root.add_child(box)
	box.set_compact(true)
	box.show_lines({"story": [["You", 40], ["Player 2", 55]], "next": [["Next", "Rustboro"]], "hp": [0.5]}, "Player 2")
	box.reset_size()
	var pic := Rect2(Vector2(194, 0), Vector2(810, 540))
	var safe := Rect2(Vector2.ZERO, Vector2(1199, 540))
	var at := OverlayStyle.place(GameLayout.extras_slot("top", false), box.size, pic, safe, {})
	var panel := Rect2(at, box.size)
	var centre := Rect2(pic.get_center().x - 90.0, pic.position.y, 180.0, 160.0) # the Menu handle and the game's banners
	ok("panel_clear_of_top_centre", not panel.intersects(centre) and panel.end.x <= pic.end.x, "%s vs %s" % [panel, centre])
	ok("panel_compact_is_narrow", box.size.x < 150.0, str(box.size))
	print("UI4 done failed=%d" % failed)
	quit(1 if failed > 0 else 0)
