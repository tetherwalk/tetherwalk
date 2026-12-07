# SPDX-License-Identifier: GPL-3.0-or-later

# Touch input inside a settings scroll page, fed as Android delivers it. Prints "TA name=ok|FAIL detail" and "TA done failed=N".
# Godot's Input singleton dispatches the mouse events it makes from a touch (device DEVICE_ID_EMULATION) at once, and buffers the
# touch events themselves until the end of the frame (agile flushing is off): in a frame that took long, a whole tap arrives as
# mouse press, mouse release, then touch press, touch release. A real finger also stays down 80-150 ms, longer than HOLD_MS.
extends SceneTree

const UI := preload("res://ui.gd")
const Sheet := preload("res://option_sheet.gd")
const UITheme := preload("res://ui_theme.gd")

var failed := 0
var vp: SubViewport
var scroll: ScrollContainer
var opt: OptionButton
var minus: Button
var plus: Button
var slider: HSlider
var picked: Array = []
var presses := 0


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("TA %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func mouse(p: Vector2, pressed: bool) -> void:
	var m := InputEventMouseButton.new()
	m.device = InputEvent.DEVICE_ID_EMULATION
	m.button_index = MOUSE_BUTTON_LEFT
	m.pressed = pressed
	m.position = p
	m.global_position = p
	m.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	vp.push_input(m, true)


func mouse_move(p: Vector2) -> void:
	var mm := InputEventMouseMotion.new()
	mm.device = InputEvent.DEVICE_ID_EMULATION
	mm.position = p
	mm.global_position = p
	mm.button_mask = MOUSE_BUTTON_MASK_LEFT
	vp.push_input(mm, true)


func touch(p: Vector2, pressed: bool) -> void:
	var t := InputEventScreenTouch.new()
	t.position = p
	t.pressed = pressed
	vp.push_input(t, true)


func drag(p: Vector2, rel: Vector2) -> void:
	var d := InputEventScreenDrag.new()
	d.position = p
	d.relative = rel
	vp.push_input(d, true)


func wait_ms(ms: int) -> void:
	var end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < end:
		await process_frame


# mode "normal": each event in its own frame, the finger down for `held` ms. mode "batched": a slow frame, all four events in one.
func tap(p: Vector2, mode := "normal", held := 120) -> void:
	if mode == "batched":
		mouse(p, true)
		mouse(p, false)
		touch(p, true)
		touch(p, false)
	else:
		mouse(p, true)
		touch(p, true)
		await wait_ms(held)
		mouse(p, false)
		touch(p, false)
	await wait_ms(40)


func drag_slider(from: Vector2, to: Vector2) -> void:
	mouse(from, true)
	touch(from, true)
	await process_frame
	for i in range(1, 9):
		var p := from.lerp(to, i / 8.0)
		drag(p, (to - from) / 8.0)
		mouse_move(p)
		await process_frame
		await wait_ms(16)
	mouse(to, false)
	touch(to, false)
	await wait_ms(40)


func build() -> void:
	vp = SubViewport.new()
	vp.size = Vector2i(640, 360)
	root.add_child(vp)
	var host := Control.new()
	host.theme = UITheme.build()
	host.set_anchors_preset(Control.PRESET_FULL_RECT)
	vp.add_child(host)
	scroll = ScrollContainer.new()
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	host.add_child(scroll)
	var box := VBoxContainer.new()
	box.custom_minimum_size.x = 600
	scroll.add_child(box)
	opt = OptionButton.new()
	opt.custom_minimum_size = Vector2(300, 56)
	for i in 4:
		opt.add_item("Choice %d" % i, i)
	UI.scroll_popup(opt)
	opt.item_selected.connect(func(i: int): picked.append(i))
	box.add_child(opt)
	var row := HBoxContainer.new()
	minus = Button.new()
	minus.text = "-"
	minus.custom_minimum_size = Vector2(56, 56)
	plus = Button.new()
	plus.text = "+"
	plus.custom_minimum_size = Vector2(56, 56)
	slider = HSlider.new()
	slider.min_value = 0
	slider.max_value = 100
	slider.value = 50
	slider.scrollable = false
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.custom_minimum_size.y = 40
	minus.pressed.connect(func(): slider.value -= 5)
	plus.pressed.connect(func(): slider.value += 5)
	row.add_child(minus)
	row.add_child(slider)
	row.add_child(plus)
	box.add_child(row)
	var filler := Control.new()
	filler.custom_minimum_size.y = 800
	box.add_child(filler)
	UI.touch_scroll(scroll)


func centre(c: Control) -> Vector2:
	return c.get_global_rect().get_center()


# the page keeps flying after a drag: wait until it stops, then back to the top
func rest() -> void:
	var ts: Node = scroll.get_child(scroll.get_child_count() - 1)
	for i in 600:
		if ts.fling == 0.0:
			break
		await process_frame
	scroll.scroll_vertical = 0
	await wait_ms(50)


func close_sheet() -> void:
	if Sheet.current() != null:
		UI.dialog_back()
	await wait_ms(50)


func _initialize() -> void:
	await process_frame
	build()
	await process_frame
	await process_frame
	for mode in ["normal", "batched"]:
		var tag: String = mode
		# dropdown
		await tap(centre(opt), mode)
		ok("%s_dropdown_opens" % tag, Sheet.current() != null, "sheet none")
		await close_sheet()
		if mode == "batched":
			continue # plain Godot presses a button twice from a tap delivered in this order (also without TouchScroll): not ours to judge
		# minus / plus
		slider.value = 50
		await tap(centre(plus), mode)
		ok("%s_plus_steps" % tag, slider.value == 55.0, str(slider.value))
		await tap(centre(minus), mode)
		ok("%s_minus_steps" % tag, slider.value == 50.0, str(slider.value))
		# slider drag
		slider.value = 50
		var r := slider.get_global_rect()
		await drag_slider(Vector2(r.position.x + r.size.x * 0.5, r.get_center().y), Vector2(r.position.x + r.size.x * 0.9, r.get_center().y))
		ok("%s_slider_drag_changes_value" % tag, slider.value > 70.0, str(slider.value))
	# a finger that scrolled the page from the dropdown button leaves nothing armed: the next taps still work
	var before := scroll.scroll_vertical
	var from := centre(opt)
	mouse(from, true)
	touch(from, true)
	await process_frame
	for i in range(1, 9):
		var p := from + Vector2(0, -20.0 * i)
		drag(p, Vector2(0, -20))
		mouse_move(p)
		await wait_ms(16)
	mouse(from + Vector2(0, -160), false)
	touch(from + Vector2(0, -160), false)
	await wait_ms(100)
	ok("drag_from_dropdown_scrolls_page", scroll.scroll_vertical > before + 50 and Sheet.current() == null, "%d -> %d" % [before, scroll.scroll_vertical])
	await rest()
	slider.value = 50
	await tap(centre(plus))
	ok("tap_after_scroll_steps", slider.value == 55.0, str(slider.value))
	# a lift that never arrives (a second finger, a lost event) must not freeze the list or the buttons that come after
	var ts: Node = scroll.get_child(scroll.get_child_count() - 1)
	ts.finger = 1 # as if finger 1 went down on the list and its lift was lost
	slider.value = 50
	await rest()
	await tap(centre(plus))
	ok("tap_after_lost_lift_steps", slider.value == 55.0, str(slider.value))
	before = scroll.scroll_vertical
	from = Vector2(300, 200)
	mouse(from, true)
	touch(from, true)
	await process_frame
	for i in range(1, 9):
		var p := from + Vector2(0, -20.0 * i)
		drag(p, Vector2(0, -20))
		mouse_move(p)
		await wait_ms(16)
	mouse(from, false)
	touch(from, false)
	await wait_ms(100)
	ok("scroll_after_lost_lift_works", scroll.scroll_vertical > before + 50, "%d -> %d" % [before, scroll.scroll_vertical])
	await rest()
	await tap(centre(opt))
	ok("dropdown_after_lost_lift_opens", Sheet.current() != null)
	await close_sheet()
	print("TA done failed=%d" % failed)
	quit(1 if failed > 0 else 0)
