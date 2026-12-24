# SPDX-License-Identifier: GPL-3.0-or-later

## "Hide codes on screen" ([ui] hide_codes, off by default): the one rule for the room code, the QR codes, the addresses and the Wi-Fi
## name and password on the app's own screens, for who streams or shares a screen. A screen keeps one of these and hands it its parts;
## Show uncovers all of them until Hide, or until the screen is left. With the switch off every part reads as it always did and the Show
## button is invisible. Copy buttons are not parts: they keep copying the real value.
extends RefCounted

const Lang := preload("res://lang.gd")
const UI := preload("res://ui.gd")
const UiPrefs := preload("res://ui_prefs.gd")

static var _all: Array[WeakRef] = [] # every screen's cover, so the switch changes the screens already built

var shown := false # Show was pressed
var _parts: Array = [] # [node, Callable(cover)]


func _init() -> void:
	_all = _all.filter(func(w: WeakRef) -> bool: return w.get_ref() != null)
	_all.append(weakref(self))


static func on() -> bool:
	return UiPrefs.hide_codes()


static func dots(value: Variant) -> String:
	return "•".repeat(str(value).length())


## For what has no Show beside it (the status band, a dialog): dots while the switch is on
static func plain(value: Variant) -> String:
	return dots(value) if on() else str(value)


## The switch changed: every built screen starts covered again
static func refresh_all() -> void:
	for w in _all:
		var c: Variant = w.get_ref()
		if c != null:
			c.reset()


func hidden() -> bool:
	return on() and not shown


func mask(value: Variant) -> String:
	return dots(value) if hidden() else str(value)


## node.text is make.call(cover), now and at every Show / Hide, until someone else writes the node's text. make takes the cover as its
## argument (not captured: a captured cover would keep itself alive).
func text(node: Object, make: Callable) -> void:
	node.text = str(make.call(self))
	node.set_meta("cover_text", node.text)
	_add(node, func(c: RefCounted):
		if node.text == node.get_meta("cover_text"):
			node.text = str(make.call(c))
			node.set_meta("cover_text", node.text))


## A new value for a node of text(): Show and Hide go on working on it
static func rewrite(node: Object, value: String) -> void:
	node.text = value
	node.set_meta("cover_text", value)


## A field that shows a code or an address: its letters are dots while covered
func secret(edit: LineEdit) -> void:
	var apply := func(c: RefCounted): edit.secret = c.hidden()
	_add(edit, apply)
	apply.call(self)


## A QR code: a plain panel of the same size while covered
func qr(rect: TextureRect) -> void:
	var texture := rect.texture
	if texture == null:
		return
	var least := rect.custom_minimum_size
	var apply := func(c: RefCounted):
		var panel := rect.get_node_or_null("CodeCover")
		if c.hidden():
			if panel != null:
				return
			var size: Vector2 = texture.get_size()
			rect.custom_minimum_size = least.max(size)
			rect.texture = null
			panel = Panel.new()
			panel.name = "CodeCover"
			panel.custom_minimum_size = size
			var why := UI.label(Lang.t("Hidden. Press Show to see it."), "DimLabel")
			why.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			why.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			panel.add_child(why)
			why.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 8)
			rect.add_child(panel)
			panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
			panel.grow_horizontal = Control.GROW_DIRECTION_BOTH # from the middle, whatever size the theme gives it
			panel.grow_vertical = Control.GROW_DIRECTION_BOTH
		elif panel != null:
			rect.remove_child(panel)
			panel.queue_free()
			rect.texture = texture
			rect.custom_minimum_size = least
	_add(rect, apply)
	apply.call(self)


## Show / Hide: one press uncovers every part of this screen. The same button stays, so the focus stays on it.
func button() -> Button:
	var b := UI.button(Lang.t("Show"), toggle)
	b.name = "ShowCodes"
	var apply := func(c: RefCounted):
		b.visible = c.on()
		b.text = Lang.t("Show") if c.hidden() else Lang.t("Hide")
	_add(b, apply)
	apply.call(self)
	return b


## The screen is left when this control stops being on screen
func watch(screen: CanvasItem) -> void:
	var left := _left.bind(screen)
	if not screen.visibility_changed.is_connected(left):
		screen.visibility_changed.connect(left)


func toggle() -> void:
	shown = not shown
	_apply()


func reset() -> void:
	shown = false
	_apply()


func _left(screen: CanvasItem) -> void:
	if shown and is_instance_valid(screen) and not screen.is_visible_in_tree():
		reset()


func _add(node: Object, apply: Callable) -> void:
	_parts = _parts.filter(func(p: Array) -> bool: return is_instance_valid(p[0]) and p[0] != node)
	_parts.append([node, apply])
	if node is Node and not node.tree_exited.is_connected(_drop_gone):
		node.tree_exited.connect(_drop_gone, CONNECT_DEFERRED) # a part may name the helper that keeps this cover: neither would ever go


func _drop_gone() -> void:
	_parts = _parts.filter(func(p: Array) -> bool: return is_instance_valid(p[0]))


func _apply() -> void:
	for p in _parts:
		if is_instance_valid(p[0]):
			p[1].call(self)


## The switch itself, as a row of its own for the OBS view's and the streamer panel's pages (the General page draws it from ui_prefs.gd)
static func add_switch(box: Node, node_name: String) -> void:
	var cb := CheckBox.new()
	cb.name = node_name
	cb.theme_type_variation = "OptionCheck"
	cb.text = Lang.t("Hide codes on screen")
	cb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	cb.button_pressed = on()
	cb.toggled.connect(func(v: bool): UiPrefs.set_value("hide_codes", v))
	cb.visibility_changed.connect(func(): cb.set_pressed_no_signal(UiPrefs.hide_codes()))
	box.add_child(cb)
	box.add_child(UI.label(Lang.t("For streaming or screen sharing: dots instead of room codes, QR codes, addresses and the Wi-Fi name and password, with a Show button. The game picture is not touched."), "DimLabel"))
