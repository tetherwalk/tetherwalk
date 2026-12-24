# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "boxes" (no ROM and no emulation): the boxes over the game (status band, notice, invitation, partner
# indicator) on two upright phones, at every overlay size and in every language, with a long notice up: no box over another or
# over the touch keys, none out of the view, and each text inside its box.
# Prints "UI name=ok|FAIL detail" and "UI done failed=N".
extends "res://tests/ui/ui_base.gd"

const PHONES := [{"w": 360, "h": 640, "dpi": 160}, {"w": 720, "h": 1600, "dpi": 320}]
const LONG := "Your partner lost the connection to the host. Both games are paused until the host's Wi-Fi is back, then everything carries on from the same frame. If it takes long, restart the room from the menu and scan the new code again."


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	var before := Lang.code
	for phone: Dictionary in PHONES:
		await one_phone(phone)
		await settings_buttons(phone)
	Lang.set_code(before)
	finish_run()


# Every button that does not wrap holds its own text, on every Settings page and in every language (the store screenshots' rule)
func settings_buttons(phone: Dictionary) -> void:
	for lang: String in Lang.CODES:
		Lang.set_code(lang)
		var main = load("res://main.tscn").instantiate()
		root.add_child(main)
		await process_frame
		main._open_settings("controller")
		await process_frame
		var found: Array = main.find_children("*", "", true, false).filter(func(n): return n is SettingsScreen)
		var cut: Array = []
		if not found.is_empty():
			var s = found[0]
			for page: String in [s.PAGE_CONTROLLER, s.PAGE_TOUCH, s.PAGE_OVERLAYS, s.PAGE_GENERAL]:
				s.show_page(page)
				await settle_layout()
				for b in s.find_children("*", "Button", true, false):
					if not b.is_visible_in_tree() or b.text == "" or b.autowrap_mode != TextServer.AUTOWRAP_OFF or b is CheckBox or b is CheckButton:
						continue
					var w: float = b.get_theme_font("font").get_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, b.get_theme_font_size("font_size")).x
					if w > b.size.x - 8:
						cut.append("%s/%s %s '%s' %.0f of %.0f" % [page, b.name, b.get_class(), b.text, w, b.size.x])
		ok("%dx%d_%s_setting_buttons_hold_their_text" % [phone.w, phone.h, lang], not found.is_empty() and cut.is_empty(), str(cut.slice(0, 6)))
		main.queue_free()
		await process_frame


func one_phone(phone: Dictionary) -> void:
	var px := Vector2(float(phone.w), float(phone.h))
	UIScale.fake = {"w": px.x, "h": px.y, "dpi": float(phone.dpi), "handheld": 1}
	var base := minf(px.x / UIScale.DESIGN.x, px.y / UIScale.DESIGN.y)
	root.content_scale_size = Vector2i((px / base).round())
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_IGNORE
	for lang: String in Lang.CODES:
		Lang.set_code(lang)
		var main = load("res://main.tscn").instantiate()
		root.add_child(main)
		await process_frame
		main.core = FakeCore.new()
		main.touch = true
		main.ach_store = AchStore.new("user://check_boxes_ach.json")
		main._game_screen()
		main._fit_scale()
		root.content_scale_size = Vector2i((px / base * root.content_scale_factor).round()) if root.content_scale_factor != 1.0 else Vector2i((px / base).round())
		main.status = {"in_room": true, "room": "ABC", "partner": true, "host": true, "hint": {"who": "Rival", "dir": 2, "zone": "Route 1"},
			"invite": {"out": false, "text": "Rival invites you to a story chapter together"}}
		main.overlay_prefs.set_value("show_band", true)
		main.overlay_prefs.set_value("notice_secs", 0)
		main.overlay_prefs.set_value("game_box", false)
		for size: String in ["normal", "large", "xlarge"]:
			main.overlay_prefs.set_value("size", size)
			main._restyle_overlays()
			main._refresh_hud()
			main.panels_ctl._dismiss_notice()
			main.panels_ctl._panel_notice(Lang.t(LONG))
			main.invite_key = ""
			for i in 8:
				main._update_partner(false)
				await process_frame
			measure(main, "%dx%d_%s_%s" % [phone.w, phone.h, lang, size])
		main.core = null
		main.queue_free()
		await process_frame
	DirAccess.remove_absolute("user://check_boxes_ach.json")


func measure(main: Node, tag: String) -> void:
	var boxes: Array = []
	var names := {"band": main.hud, "menu": main.menu_badge, "notice": main.notice, "invite": main.invite_box, "partner": main.partner_hint}
	var said: Array = []
	for n: String in names:
		var b: Control = names[n]
		if b != null and b.visible:
			boxes.append(b.get_global_rect())
			said.append("%s:%s" % [n, b.get_global_rect()])
	var view := Rect2(Vector2.ZERO, main.get_viewport_rect().size)
	var bad: Array = []
	if not (main.notice.visible and main.invite_box.visible):
		bad.append("a box is missing")
	for i in boxes.size():
		if not view.grow(0.5).encloses(boxes[i]):
			bad.append("out of the view")
		for j in range(i + 1, boxes.size()):
			if boxes[i].intersects(boxes[j]):
				bad.append("overlap")
		if main.pad != null and main.pad.visible:
			for k: Control in main.pad.controls.values():
				if k.visible and boxes[i].intersects(k.get_global_rect()):
					bad.append("on a key")
	for pair in [[main.notice, main.notice.label], [main.invite_box, main.invite_label], [main.partner_hint, main.partner_hint.label]]:
		if pair[0].visible and not (pair[0] as Control).get_global_rect().grow(0.5).encloses((pair[1] as Control).get_global_rect()):
			bad.append("text out of its box")
	if main.notice.visible and main.notice.label.size.y < main.notice.label.get_line_height() - 0.5:
		bad.append("notice with no line")
	ok("boxes_" + tag, bad.is_empty(), "%s view %s %s" % [bad, view.size, said])
