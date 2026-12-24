# SPDX-License-Identifier: GPL-3.0-or-later

## Who is talking in the voice chat: a small box over the game with one line for this player's microphone while it is being sent and one
## per other player while they talk. Nobody talking and nothing sent: it is not there. It takes no click and no focus, sits inside the safe
## frame and never on a touch key. It looks at the voice chat ten times a second and touches the screen only when the answer changes.
## `voice` is the voice node (voice_chat.gd) or anything with `state`, `is_sending()` and `is_talking(seat)`.
extends Label

const Lang := preload("res://lang.gd")
const SafeFrame := preload("res://safe_frame.gd")
const VoiceChat := preload("res://voice_chat.gd")

const POLL_S := 0.1
const SEATS := 3
const SENDING := 1 # bit 0 of the mask; seat s talking is bit s + 1
const GROW := 8.0 # a touch key's area is this much wider than what is drawn (touch_pad.gd)

var voice: Object = null
var name_of: Callable = Callable() # (seat) -> String
var keys: Callable = Callable() # () -> Array[Rect2]: never covered
var others: Callable = Callable() # () -> Array[Rect2]: the other boxes over the game, covered only when there is no other room
var area: Callable = Callable() # () -> Rect2: the game picture, whose corners are tried first
var changes := 0 # times the text or the visibility was set (the checks: nothing changes, nothing is done)
var _on := true
var _mask := 0


func _init() -> void:
	name = "VoiceTalking"
	theme_type_variation = &"HudLabel"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	hide()


func _ready() -> void:
	var timer := Timer.new()
	timer.wait_time = POLL_S
	timer.autostart = true
	timer.timeout.connect(tick)
	add_child(timer)
	get_viewport().size_changed.connect(replace)
	tick()


## The player's "Show who is talking" switch
func set_on(on: bool) -> void:
	if on != _on:
		_on = on
		tick()


func tick() -> void:
	var mask := 0
	if _on and is_instance_valid(voice) and voice.state == VoiceChat.State.ON:
		if voice.is_sending():
			mask = SENDING
		for s in SEATS:
			if voice.is_talking(s):
				mask |= 2 << s
	if mask == _mask:
		return
	_mask = mask
	changes += 1
	if mask == 0:
		hide()
		return
	var lines := PackedStringArray()
	if mask & SENDING:
		lines.append(Lang.t("Your microphone is sending"))
	for s in SEATS:
		if mask & (2 << s):
			lines.append(Lang.t("%s is talking") % name_of.call(s))
	text = "\n".join(lines)
	show()
	replace()


## Puts the box where it covers no touch key: a corner of the game picture, else a corner of the safe frame, else the first free spot
## going down the frame. The boxes of `others` are respected while such a spot exists.
func replace() -> void:
	if not visible or not is_inside_tree():
		return
	var safe := SafeFrame.rect(get_viewport_rect().size)
	autowrap_mode = TextServer.AUTOWRAP_OFF
	custom_minimum_size.x = 0.0
	reset_size()
	if size.x > safe.size.x:
		autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		custom_minimum_size.x = safe.size.x
		reset_size()
	var spots: Array[Vector2] = []
	var picture: Rect2 = area.call().intersection(safe) if area.is_valid() else Rect2()
	for r: Rect2 in [picture, safe]:
		if r.size.x >= size.x and r.size.y >= size.y:
			var far := r.end - size
			spots.append_array([r.position, Vector2(far.x, r.position.y), Vector2(r.position.x, far.y), far])
	var y := safe.position.y
	while y + size.y <= safe.end.y:
		for x: float in [safe.position.x, safe.get_center().x - size.x / 2.0, safe.end.x - size.x]:
			spots.append(Vector2(x, y))
		y += 8.0
	var hard: Array = keys.call() if keys.is_valid() else []
	var soft: Array = others.call() if others.is_valid() else []
	for blocked: Array in [hard + soft, hard]:
		for at in spots:
			var box := Rect2(at, size)
			if not blocked.any(func(b: Rect2): return b.intersects(box)):
				global_position = at
				return
	global_position = safe.position


## One live line of the room page: "<name>: talking" or "<name>: silent"
class Line extends Label:
	var voice: Object = null
	var seat := 0
	var who := ""
	var _talking := false

	func _init(voice_node: Object, for_seat: int, shown_name: String) -> void:
		voice = voice_node
		seat = for_seat
		who = shown_name
		name = "VoiceSeat%d" % for_seat
		theme_type_variation = &"DimLabel"
		autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_say()

	func _ready() -> void:
		var timer := Timer.new()
		timer.wait_time = POLL_S
		timer.autostart = true
		timer.timeout.connect(tick)
		add_child(timer)

	func tick() -> void:
		var now: bool = is_instance_valid(voice) and voice.is_talking(seat)
		if now != _talking:
			_talking = now
			_say()

	func _say() -> void:
		text = (Lang.t("%s: talking") if _talking else Lang.t("%s: silent")) % who
