# SPDX-License-Identifier: GPL-3.0-or-later

## The sign that this player's own screen is being seen, "<name> is watching your screen" with Stop, and the word on whether a picture may
## leave (battle_link.gd asks `may_send` before each one). What it promises: no picture leaves until the sign has been in sight for a second,
## and it stays three seconds after the last one, so a short look is seen too.
##   - It is over everything (its own layer), and it is one node for the whole game: a request that comes and goes neither rebuilds nor moves it
##     under a finger.
##   - While something hides the game (a panel, a question, a phone that plays this seat) no picture leaves, and the sign goes with the last one.
##   - Stop takes it away at once, because nothing leaves any more.
## One tick() a frame, from the game loop.
extends CanvasLayer

const WatchPanel := preload("res://watch_panel.gd")
const UITheme := preload("res://ui_theme.gd")
const BEFORE_MS := 1000 # in sight before the first picture
const AFTER_MS := 3000 # and after the last one
const GAP_MS := 500 # a loop that stood still this long (the app in the background) showed nothing meanwhile
const CHECK_MS := 250 # how often its place is looked at again

var panel: PanelContainer
var room := Callable() # () -> Dictionary: the room on the screen (game_menu.gd _sign_room)
var on_moved := Callable() # (Rect2) the rectangle it takes; an empty one when it is away
var rect := Rect2()
var _root := Control.new()
var _until := 0
var _since := 0
var _tick := 0
var _check := 0
var _stopped := 0


func _init(on_stop := Callable()) -> void:
	name = "share_sign"
	layer = 101 # over the toasts (100), and so over every panel
	hide()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.theme = UITheme.build()
	add_child(_root)
	panel = WatchPanel.build_sign(on_stop)
	_root.add_child(panel)


## who: the partner who asks to see this screen now ("" nobody); hidden: something is over the game; last: when the last picture left (0 none);
## refused: the relay does not take this screen, so nobody is seeing it.
func tick(now: int, who: String, hidden: bool, last: int, refused := false) -> void:
	if who == "" and not visible:
		_tick = now
		return
	if who != "" and not hidden and not refused:
		_until = now + AFTER_MS
	elif refused:
		_until = 0
	if last > _stopped:
		_until = maxi(_until, last + AFTER_MS)
	if hidden or now - _tick > GAP_MS:
		_since = now
	_tick = now
	if now >= _until:
		_away()
		return
	var fresh := not visible
	if fresh:
		_since = now
		show()
	if (who != "" and WatchPanel.say_sign(panel, who)) or fresh:
		_place()
	elif now >= _check:
		_look()
	if fresh or now >= _check:
		_check = now + CHECK_MS


## Whether a picture may leave now
func may_send() -> bool:
	return visible and _tick - _since >= BEFORE_MS and Time.get_ticks_msec() - _tick <= GAP_MS


## Stop: gone at once, and nothing that left before brings it back
func dismiss() -> void:
	_stopped = Time.get_ticks_msec()
	_until = 0
	_away()


## The screen was laid out again
func relayout() -> void:
	if visible:
		_place()


func _away() -> void:
	if visible:
		hide()
		_moved(Rect2())


func _place() -> void:
	if room.is_valid() and is_inside_tree():
		_moved(WatchPanel.place_sign(panel, room.call()))


# It moves only when it has to: out of the safe frame, over a control, or its words need another size (the text size changed)
func _look() -> void:
	var stop: Button = panel.get_child(0).get_child(1)
	if stop.button_pressed or not room.is_valid() or not is_inside_tree():
		return
	var ctx: Dictionary = room.call()
	var r := Rect2(panel.position, WatchPanel.fit_sign(panel, panel.size.x))
	if r.size.is_equal_approx(rect.size) and (ctx.safe as Rect2).grow(0.5).encloses(r) and not (ctx.blocks as Array).any(func(b: Rect2): return b.intersects(r)):
		return
	_moved(WatchPanel.place_sign(panel, ctx))


func _moved(r: Rect2) -> void:
	if r == rect:
		return
	rect = r
	if on_moved.is_valid():
		on_moved.call(r)
