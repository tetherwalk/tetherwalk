# SPDX-License-Identifier: GPL-3.0-or-later

## The battle picture. What the player who is not fighting sees (a trio's reserve, or a player away): the fighter's game view, live, and
## the screen the reserve will command from. When frames stop (the fighter's portal is slow, away or gone) a status card takes its place with
## the fighter's name and HP and the foe's when the status has them; a reserve's has not, and the card says it waits for the picture.
##   set_who(name)       whose view this is: read in a strip above the picture, never over the game's text; "" = no strip
##   set_frame(img)      a decoded frame; the picture shows
##   set_battle(info)    {fighter:{name,hp,max}, foe:{name,hp,max}}; fills the card
##   tick(now_ms)        shows the card when no frame came for STALE_MS, the picture otherwise
##   command_slot        an empty Control under the picture: the command card goes in it (call set_command_height to give it room)
extends Control

const Lang := preload("res://lang.gd")
const STALE_MS := 3000
const SLOT_MAX := 0.5 # of the height

var picture := TextureRect.new()
var card := PanelContainer.new()
var command_slot := Control.new()
var who := Label.new()
var last_frame_ms := -1
var shows_card := true
var _title := Label.new()
var _rows := VBoxContainer.new()
var _fighter := {}
var _foe := {}
var _slot_h := 0.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	picture.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	picture.hide()
	add_child(picture)
	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_title)
	box.add_child(_rows)
	card.add_child(box)
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(card)
	who.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	who.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	who.clip_text = true
	who.mouse_filter = Control.MOUSE_FILTER_IGNORE
	who.hide()
	add_child(who)
	command_slot.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(command_slot)
	resized.connect(_layout)
	_refresh_card()
	_layout()


func _ready() -> void:
	_layout()


func set_who(name: String) -> void:
	var text := Lang.t("Watching %s's battle") % name if name != "" else ""
	if text == who.text:
		return
	who.text = text
	who.visible = text != ""
	_layout()


func set_frame(img: Image) -> void:
	if img == null:
		return
	if picture.texture is ImageTexture and (picture.texture as ImageTexture).get_size() == Vector2(img.get_width(), img.get_height()):
		(picture.texture as ImageTexture).update(img)
	else:
		picture.texture = ImageTexture.create_from_image(img)
	last_frame_ms = Time.get_ticks_msec()
	tick(last_frame_ms)


func set_battle(info: Dictionary) -> void:
	var f = info.get("fighter", {})
	var e = info.get("foe", {})
	_fighter = f if f is Dictionary else {}
	_foe = e if e is Dictionary else {}
	_refresh_card()


func tick(now_ms: int) -> void:
	var live := last_frame_ms >= 0 and now_ms - last_frame_ms < STALE_MS
	shows_card = not live
	picture.visible = live
	card.visible = not live


func set_command_height(h: float) -> void:
	_slot_h = h
	_layout()


## The words of the card, for the checks: one line a side.
func card_lines() -> Array:
	var out: Array = [_title.text]
	for r in _rows.get_children():
		if r is Label:
			out.append((r as Label).text)
	return out


func _side(label: String, d: Dictionary) -> void:
	var name := str(d.get("name", ""))
	var l := Label.new()
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.text = "%s: %s" % [label, name if name != "" else "?"]
	_rows.add_child(l)
	var mx := maxf(float(d.get("max", 0)), 0.0)
	var hp := clampf(float(d.get("hp", 0)), 0.0, mx if mx > 0.0 else 0.0)
	var h := Label.new()
	h.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	h.text = Lang.t("HP %d / %d") % [int(hp), int(mx)] if mx > 0.0 else Lang.t("HP unknown")
	_rows.add_child(h)
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(160, 10)
	bar.max_value = maxf(mx, 1.0)
	bar.value = hp
	_rows.add_child(bar)


func _refresh_card() -> void:
	for c in _rows.get_children():
		_rows.remove_child(c)
		c.queue_free()
	_title.text = Lang.t("A battle is on")
	if _fighter.is_empty() and _foe.is_empty(): # a reserve's game knows who fights, not with what: no rows of question marks
		var l := Label.new()
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.text = Lang.t("Waiting for the picture...")
		_rows.add_child(l)
		return
	_side(Lang.t("Fighter"), _fighter)
	_side(Lang.t("Foe"), _foe)


func _layout() -> void:
	var slot := minf(_slot_h, size.y * SLOT_MAX)
	var bottom := maxf(size.y - slot, 0.0)
	var top := minf(who.get_combined_minimum_size().y, bottom) if who.visible else 0.0
	var pic_h := bottom - top
	who.position = Vector2.ZERO
	who.size = Vector2(size.x, top)
	picture.position = Vector2(0, top)
	picture.size = Vector2(size.x, pic_h)
	card.position = Vector2(0, top)
	card.size = Vector2(size.x, pic_h)
	command_slot.position = Vector2(0, bottom)
	command_slot.size = Vector2(size.x, slot)
