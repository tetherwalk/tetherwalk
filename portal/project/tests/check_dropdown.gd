# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const UI := preload("res://ui.gd")
const Sheet := preload("res://option_sheet.gd")
const UIScale := preload("res://ui_scale.gd")
const UITheme := preload("res://ui_theme.gd")

var failed := 0
var finger_at := {}
var picked: Array = []


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("DD %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


# A synthetic finger inside a SubViewport of the phone's UI size, as Android delivers it: the touch events and, with them, the mouse
# events the engine makes from the touch (device DEVICE_ID_EMULATION; the mouse press comes first)
var vp: SubViewport
var down := false


func send(e: InputEvent) -> void:
	vp.push_input(e, true)


func finger(p: Vector2, kind: String) -> void:
	if kind == "down":
		var m := InputEventMouseButton.new()
		m.device = InputEvent.DEVICE_ID_EMULATION
		m.button_index = MOUSE_BUTTON_LEFT
		m.pressed = true
		m.position = p
		m.global_position = p
		m.button_mask = MOUSE_BUTTON_MASK_LEFT
		send(m)
		var t := InputEventScreenTouch.new()
		t.position = p
		t.pressed = true
		send(t)
	elif kind == "drag":
		var d := InputEventScreenDrag.new()
		d.position = p
		d.relative = p - finger_at.get(0, p)
		send(d)
		var mm := InputEventMouseMotion.new()
		mm.device = InputEvent.DEVICE_ID_EMULATION
		mm.position = p
		mm.global_position = p
		mm.button_mask = MOUSE_BUTTON_MASK_LEFT
		send(mm)
	else:
		var m2 := InputEventMouseButton.new()
		m2.device = InputEvent.DEVICE_ID_EMULATION
		m2.button_index = MOUSE_BUTTON_LEFT
		m2.pressed = false
		m2.position = p
		m2.global_position = p
		send(m2)
		var t2 := InputEventScreenTouch.new()
		t2.position = p
		t2.pressed = false
		send(t2)
	finger_at[0] = p
	await process_frame


func drag_by(from: Vector2, to: Vector2, steps := 8) -> void:
	await finger(from, "down")
	for i in range(1, steps + 1):
		await finger(from.lerp(to, float(i) / steps), "drag")
	await finger(to, "up")
	await process_frame


# The centre of an option that is inside the list's box right now
func visible_row(sheet: Control) -> Vector2:
	var box: Rect2 = sheet.scroll.get_global_rect()
	for it in sheet.items:
		var r: Rect2 = it[1].get_global_rect()
		if box.encloses(r):
			return r.get_center()
	return box.get_center()


# the list keeps flying after a drag: wait until it has stopped
func settle(sheet: Control) -> void:
	var ts: Node = sheet.scroll.get_child(sheet.scroll.get_child_count() - 1)
	for i in 900:
		if ts.fling == 0.0:
			break
		await process_frame
	await process_frame


func tap(p: Vector2) -> void:
	await finger(p, "down")
	await finger(p + Vector2(2, 1), "up")
	await process_frame


func mouse_click(p: Vector2) -> void:
	for pressed in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = pressed
		e.position = p
		e.global_position = p
		e.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
		send(e)
		await process_frame


func make_pick(count: int) -> OptionButton:
	var opt := OptionButton.new()
	opt.position = Vector2(30, 20)
	opt.custom_minimum_size = Vector2(300, 56)
	opt.fit_to_longest_item = false
	for i in count:
		opt.add_item("Profile number %d" % i, i)
	opt.set_item_disabled(1, true)
	UI.scroll_popup(opt)
	opt.item_selected.connect(func(i: int): picked.append(i))
	vp.get_child(0).add_child(opt)
	return opt


func _initialize() -> void:
	await process_frame
	var views := []
	for px in [Vector2(1920, 1080), Vector2(1080, 1920)]:
		var st: Dictionary = UIScale.handheld_steps(px, 3.0)
		for size_name in ["small", "normal"]:
			views.append([Vector2i(px / st[size_name]), "%dx%d_%s" % [px.x, px.y, size_name]])
	for vs in views:
		vp = SubViewport.new()
		vp.size = vs[0]
		root.add_child(vp)
		var host := Control.new()
		host.theme = UITheme.build()
		host.set_anchors_preset(Control.PRESET_FULL_RECT)
		vp.add_child(host)
		await process_frame
		var tag: String = vs[1]
		picked.clear()
		var opt := make_pick(30)
		await process_frame
		await process_frame
		# a tap opens the sheet and not the popup
		await tap(opt.get_global_rect().get_center())
		var sheet := Sheet.current()
		ok("%s_tap_opens_the_sheet" % tag, sheet != null and not opt.get_popup().visible, "sheet %s popup %s" % [sheet, opt.get_popup().visible])
		if sheet == null:
			opt.queue_free()
			continue
		await process_frame
		await process_frame
		var view := Vector2(vp.size)
		var pr: Rect2 = sheet.panel.get_global_rect()
		var inside := Rect2(Vector2.ZERO, view).encloses(pr)
		ok("%s_list_fits_the_screen" % tag, pr.size.y <= view.y and pr.size.x <= view.x and inside, "%s in %s" % [pr, view])
		ok("%s_list_is_taller_than_its_box_and_scrolls" % tag, sheet.scroll.get_v_scroll_bar().max_value > sheet.scroll.size.y + 1.0, "%s %s" % [sheet.scroll.get_v_scroll_bar().max_value, sheet.scroll.size])
		# a drag from an option scrolls the list and picks nothing
		var row: Vector2 = visible_row(sheet)
		await drag_by(row, row + Vector2(0, -150))
		await settle(sheet)
		ok("%s_drag_scrolls" % tag, sheet.scroll.scroll_vertical > 60, str(sheet.scroll.scroll_vertical))
		ok("%s_drag_picks_nothing" % tag, picked.is_empty() and Sheet.current() == sheet and opt.selected == 0, str(picked))
		# a drag down from an option scrolls back
		var up_from: int = sheet.scroll.scroll_vertical
		row = visible_row(sheet)
		await drag_by(row, row + Vector2(0, 100))
		await settle(sheet)
		ok("%s_drag_down_scrolls_back" % tag, sheet.scroll.scroll_vertical < up_from and picked.is_empty(), "%d -> %d" % [up_from, sheet.scroll.scroll_vertical])
		# a tap on a disabled option picks nothing
		sheet.scroll.scroll_vertical = 0
		await process_frame
		await tap(sheet.items[1][1].get_global_rect().get_center())
		ok("%s_tap_on_a_disabled_option_picks_nothing" % tag, picked.is_empty() and Sheet.current() == sheet)
		# a tap picks that option
		await tap(sheet.items[2][1].get_global_rect().get_center())
		ok("%s_tap_picks" % tag, picked == [2] and opt.selected == 2 and Sheet.current() == null, "%s %d" % [str(picked), opt.selected])
		# a tap on the dimmed area closes it without picking
		picked.clear()
		await tap(opt.get_global_rect().get_center())
		sheet = Sheet.current()
		ok("%s_reopens" % tag, sheet != null)
		if sheet != null:
			await tap(Vector2(2, view.y - 2))
			ok("%s_tap_outside_closes_without_picking" % tag, Sheet.current() == null and picked.is_empty() and opt.selected == 2)
		# Esc / Android back closes it
		await tap(opt.get_global_rect().get_center())
		ok("%s_back_closes" % tag, Sheet.current() != null and UI.dialog_back() and Sheet.current() == null and picked.is_empty())
		await process_frame
		# a mouse still opens Godot's popup, not the sheet
		await mouse_click(opt.get_global_rect().get_center())
		ok("%s_mouse_opens_the_popup" % tag, opt.get_popup().visible and Sheet.current() == null, "popup visible %s" % opt.get_popup().visible)
		opt.get_popup().hide()
		await process_frame
		vp.queue_free()
		await process_frame
	# BETA4-INT: a drag on a dialog's dark backdrop does not scroll the page behind it, while the dialog's own long body still scrolls
	vp = SubViewport.new()
	vp.size = Vector2i(640, 360)
	root.add_child(vp)
	var page_host := Control.new()
	page_host.set_anchors_preset(Control.PRESET_FULL_RECT)
	vp.add_child(page_host)
	var page_scroll := ScrollContainer.new()
	page_scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	var tall := Control.new()
	tall.custom_minimum_size = Vector2(600, 3000)
	page_scroll.add_child(tall)
	page_host.add_child(page_scroll)
	UI.touch_scroll(page_scroll)
	await process_frame
	var dlg: Control = UI.choice("Title", "Short body", [{"text": "OK", "kind": "primary", "name": "ok_btn"}], {"owner": page_host})
	await process_frame
	await process_frame
	ok("choice_dialog_is_touch_modal", dlg != null and dlg.is_in_group("touch_modal"))
	await drag_by(Vector2(20, 300), Vector2(20, 120))
	await process_frame
	ok("choice_dialog_backdrop_drag_does_not_scroll_the_page", page_scroll.scroll_vertical == 0, str(page_scroll.scroll_vertical))
	dlg.queue_free()
	await process_frame
	await process_frame
	await drag_by(Vector2(20, 300), Vector2(20, 120))
	await process_frame
	ok("page_scrolls_again_once_the_dialog_is_gone", page_scroll.scroll_vertical > 60, str(page_scroll.scroll_vertical))
	vp.queue_free()
	await process_frame
	print("DD done failed=%d" % failed)
	quit(1 if failed > 0 else 0)
