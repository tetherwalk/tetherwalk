# SPDX-License-Identifier: GPL-3.0-or-later

## Two players in ONE window on one PC. The shell sits at the root and hosts one whole main.tscn per
## seat (the "nested" host): per seat a SubViewportContainer (seat_view.gd, which forwards only the mouse and touch) holding a
## SubViewport (its pop-ups and dialogs are embedded there) holding a borderless Window (its own GUI focus and content scale) holding the
## seat's main. Seat 1 is the main that was already running (adopted: moved into its view); seat 2 is a new main with `seat = 2`
## and the seat-2 lock. The two share the process, so everything per seat is the per-seat statics (Seats.current, Gamepad.pad_filter...).
##   - Layout: seat_layouts.gd gives one Rect2 per seat (auto / side by side / stacked); apply() puts the seats there. An empty rect hides
##     a seat and keeps it running. The shell's `mode` is "split" or "one_view": One view shows
##     player 1's game and a small view (a side column or a corner inset, by screen size) for each seat whose status says it needs its
##     own picture (Portal.own_view); a seat in a battle makes the window an equal split while it lasts. A third seat is one more
##     entry in `mains`, nothing else here assumes two.
##   - Controllers: seat_router.gd hands each pad to one seat; "Player N, press a button" claims one. Each seat's Gamepad takes only its own
##     pads (pad_filter) and writes its own menu A / B per device (pair_by_device), so the two seats' menus never mix.
##   - Keyboard: one seat at a time (router.keyboard_seat and Gamepad.keyboard_owner).
##   - Sound: the seats play on the buses P1 and P2 (both to Master); one can be muted.
##   - Play together on this PC: seat 1 hosts a Local game on 127.0.0.1, seat 2 joins it; two cores, two Lua clients, one room.
##   - Quit both: saves both seats, frees their locks and closes the window.
## Entered from Settings > Controller (main.open_two_players). Desktop only (Seats.supported).
extends Control

const Portal := preload("res://portal.gd")
const Seats := preload("res://seats.gd")
const Lang := preload("res://lang.gd")
const SoundPrefs := preload("res://sound_prefs.gd")
const UIScale := preload("res://ui_scale.gd")
const UITheme := preload("res://ui_theme.gd")
const Router := preload("res://seat_router.gd")
const Gamepad := preload("res://gamepad.gd")
const Layouts := preload("res://seat_layouts.gd")
const SeatView := preload("res://seat_view.gd")
const UI := preload("res://ui.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")
const PhoneControl := preload("res://phone_control.gd")
const BetaScope := preload("res://beta_scope.gd")
const SlotStore := preload("res://slot_store.gd")

const MAX_SEATS := 3 # The third seat is one more entry in `mains` (Seats.MAX is 3), added at start or later (add_third_seat)
const BattleLink := preload("res://battle_link.gd")
const BUSES := ["P1", "P2", "P3"]

# main.gd sets this (desktop): Settings > Controller shows the entry while it is valid
static var opener := Callable()
static var active: Control = null # the running shell (one per process)

var router := Router.new()
var mains: Array = [] # per seat: its main.gd instance
var views: Array = [] # per seat: the SubViewportContainer
var ports: Array = [] # per seat: the borderless Window the seat lives in
var inputs: Array = [] # per seat: the SubViewport the shell pushes the seat's pad and key events into
var size_mult: Array = [] # per seat: its "UI size" setting
var rects: Array = [] # per seat: where it is now (an empty rect: hidden, still running)
var pads := {} # connected controller device -> {name, guid, silent}: Input's, plus the ones a check adds (add_pad)
var left_by := {} # model (guid) of an unplugged controller -> the seat that held it; -1: two seats held that model
var density := 1.0
var mode := "split": # "split" | "one_view" | "phone"; apply is what a mode ends in
	set(v):
		if v == "phone" and mode != "phone":
			base_mode = mode # With three seats the phone mode is the player's own choice (split or One view) minus the phone's view
		mode = v
var base_mode := "split" # the mode that was on when the phone mode took over
var ov_kind := "" # one_view: what the last layout was: "alone" | "column" | "corner" | "split" (a battle) | "top_side" | "top_stacked" (a trio battle)
var ov_key := "" # one_view: the needs the last layout answered (reason per seat), so a layout is made only when they change
var frames: Array = [] # per seat: the coloured frame and badge over its small view (seat 1 has none)
var shown_state: Array = [] # per seat: what coop.shown was last told
var one_view_state: Array = [] # per seat: what coop.one_view was last told (null: nothing yet)
var orient := "auto" # auto | side | stacked
var audio := "both" # p1 | p2 | both
var stage := "" # Play together: "" | "hosting" | "joining" | "together" | "failed"
var routed := 0 # events pushed into a seat (the checks)
var _was_playing := false # a seat had a game in the last frame
var _new_game := false # Play together started a game of player 1 that had none yet
var view_override := Vector2.ZERO # the checks lay the seats out for a window size a headless run cannot have

var _lines: Control # the lines between pictures that touch (divider_rects), drawn over the seats
var _drawn_lines: Array = []
var _panel: PanelContainer
var _panel_lang := "" # the language its rows were written in
var _claim_label: Label
var _status: Label
var _box: VBoxContainer
var _claimed_n := 0
var _eaten := {} # "device:button" presses the panel took: their release is its too
var _pushed := {} # "device:axis" sticks held over, so one push moves the panel's focus once
var _keys_chosen := false # somebody said who has the keyboard: controllers no longer move it
var _keys_auto := false # the keyboard is player 2's only because one controller went to player 1: nobody has sat there yet
var _feed_ms := -100000
var fed := 0 # frames the reserve tile took straight from a local core (the checks)
var _stage_note := ""


## Whether this window can take a second player now: a PC, no other window open, not shared already
static func offered() -> bool:
	return Seats.supported() and not SoundPrefs.on_phone() and opener.is_valid() and Seats.open_count() <= 1 and active == null


## Enters the two-player shell from a running main (seat 1). Returns "" when it started, else why not ("unsupported", "busy", "full").
static func enter(first: Node) -> String:
	if not Seats.supported():
		return "unsupported"
	if active != null and is_instance_valid(active):
		return "busy"
	if Seats.free_seat() == 0:
		return "full" # before anything moves: a shell that cannot start would take the first player's screen down with it
	var shell: Control = (load("res://two_players.gd") as GDScript).new()
	shell.name = "TwoPlayers"
	first.get_tree().root.add_child(shell)
	var why: String = shell.start(first)
	if why != "":
		shell.queue_free()
		return why
	shell._panel.visible = true # "Play together on this PC" is on it, and nothing else on screen says it is there
	return ""


func _ready() -> void:
	process_priority = 1000 # last of the frame: whatever seat ran before, the next code starts on seat 1 (Seats.current = 0)
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT) # already in the tree: the anchors alone would keep the size of now, 0 x 0
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	theme = UITheme.build()
	active = self # before the scale: each change tells player 1's screen, still in this window, and it would put its own back (main._fit_scale)
	var w := get_window()
	w.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED # one root unit = one window pixel: each seat's window scales its own
	w.content_scale_factor = 1.0
	w.size_changed.connect(_on_window_size)
	density = UIScale.desktop_density_now()
	for d in Input.get_connected_joypads():
		_note_pad(d)
	Input.joy_connection_changed.connect(_on_pad)
	_ensure_buses()
	_build_panel()


func _exit_tree() -> void:
	if active == self:
		active = null


# A window dragged to a monitor of another scale changes its size: the halves and the panel take that monitor's scale
func _on_window_size() -> void:
	density = UIScale.desktop_density_now()
	relayout()
	_fit_panel()


## Seat 1 = the main that is running (moved into its view), seat 2 = a new main on the seat-2 lock. "" when both are in.
func start(first: Node, seats := 2) -> String:
	if first.get("seat") != 0:
		return "unsupported" # only the process's own seat can be adopted
	var parent := first.get_parent()
	if parent != null:
		first.set("moving", true)
		parent.remove_child(first) # its Gamepad leaves the tree: its ui scope is rebuilt below (gamepad.sync_ui_buttons)
	add_seat(first)
	first.rehome()
	for n in range(2, clampi(seats, 2, MAX_SEATS) + 1):
		if add_hosted_seat(n) == null:
			return "full"
	finish_setup()
	return ""


## The second seat: a new main on its own lock and its own files. Null when the lock cannot be had.
func add_hosted_seat(n: int) -> Node:
	var got := Seats.claim(n, true, true)
	if got == 0:
		return null
	var m: Node = (load("res://main.tscn") as PackedScene).instantiate()
	m.seat = got # before _ready: a hosted seat skips _take_seat and uses the lock claimed here
	add_seat(m)
	Seats.current = 0
	return m


## Whether the host screen of `m` can offer "Two players in one window": no window is shared yet, or it is, `m` is player 1 and nobody plays
static func can_start_from(m: Node) -> bool:
	if active == null:
		return offered()
	return is_instance_valid(active) and active.mains[0] == m and active.mains.all(func(x: Node) -> bool: return x.core == null)


## True once Play together made the room: its size (two or three) is fixed from then on.
func room_started() -> bool:
	return stage != ""


## The third player joins a shell that started with two (the panel's button). "" when it is in, else why not ("full", "started", "no_lock").
## "started": the relay room was created for the seats present and cannot grow, so the third seat has to be added before Play together.
func add_third_seat() -> String:
	if mains.size() >= MAX_SEATS:
		return "full"
	if room_started():
		return "started"
	if add_hosted_seat(mains.size() + 1) == null:
		return "no_lock"
	var keep := router.keyboard_seat
	finish_setup() # every seat is set up again: pads already assigned stay, the new seat takes a free one
	set_keyboard_seat(keep)
	_rebuild_panel()
	return ""


## Seat i (not player 1) is held by a pad player: a pad or the keyboard is handed to it, or its game is running.
func seat_is_pad(i: int) -> bool:
	if i <= 0 or i >= mains.size():
		return false
	return router.pad_seat.values().has(i) or (router.keyboard_seat == i and not _keys_auto) or mains[i].core != null


## Where "Add a phone player" goes: the first seat (index) with neither a pad player nor a phone, else the third seat when it can
## still be added (the returned index is then mains.size), else -1 (all taken).
func free_phone_seat() -> int:
	for i in range(1, mains.size()):
		if not seat_is_pad(i) and not is_phone_seat(i):
			return i
	return mains.size() if mains.size() < MAX_SEATS and not room_started() else -1


## The seat (index) whose phone is still to come or was lost, its view hidden from the PC's players; -1 when none. `asking` is the
## main whose page asks: its own seat does not count, and a connected phone is never "waiting".
func waiting_phone_seat(asking: Node) -> int:
	for i in range(1, mains.size()):
		var ps: Variant = mains[i].get("phone_seat")
		if mains[i] != asking and ps != null and ps.state() in ["pairing", "lost"]:
			return i
	return -1


## The third seat leaves (the phone that took it quit). "" when it went, else why not ("min", "playing"). Its pads go back to the pool.
func remove_last_seat() -> String:
	if mains.size() <= 2:
		return "min"
	var i := mains.size() - 1
	var m: Node = mains[i]
	if m.core != null:
		return "playing"
	for d in router.pad_seat.keys():
		if router.pad_seat[d] == i:
			router.pad_seat.erase(d)
	var keep := router.keyboard_seat if router.keyboard_seat != i else 0
	var n: int = m.seat
	mains.remove_at(i)
	(views[i] as Node).queue_free() # the seat's window, its game node and its phone flow go with its view
	views.remove_at(i)
	ports.remove_at(i)
	inputs.remove_at(i)
	size_mult.remove_at(i)
	rects.remove_at(i)
	shown_state.remove_at(i)
	one_view_state.remove_at(i)
	if frames[i] != null:
		(frames[i] as Node).queue_free()
	frames.remove_at(i)
	if n > 0:
		Seats.release(n)
	router.claims = router.claims.filter(func(s): return s != i)
	set_keyboard_seat(keep)
	sync_pads()
	ov_key = ""
	_rebuild_panel()
	relayout()
	Seats.current = 0
	return ""


## Adds a seat whose content (a main) enters the tree inside its own view. Returns the seat index (0-based).
func add_seat(content: Node, ui_size := 1.0) -> int:
	var i := views.size()
	var c := SubViewportContainer.new()
	c.set_script(SeatView)
	c.name = "Seat%d" % (i + 1)
	c.stretch = false
	var sv := SubViewport.new()
	sv.gui_embed_subwindows = true # the seat's pop-ups and dialogs are embedded here: they take only the input pushed into this seat
	sv.size = Vector2i(UIScale.DESIGN)
	c.add_child(sv)
	add_child(c)
	if _lines != null:
		move_child(_lines, -1)
	if _panel != null:
		move_child(_panel, -1) # the shell's own panel stays over the seats
	var win := Window.new() # the seat's own window inside its view: its own GUI focus, and the content scale the portal uses today
	win.name = "Seat%dWindow" % (i + 1)
	win.borderless = true
	win.transient = false
	win.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	win.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	win.content_scale_size = Vector2i(UIScale.DESIGN)
	UIScale.level_text(win)
	win.size = sv.size
	sv.add_child(win)
	mains.append(content)
	views.append(c)
	ports.append(win)
	inputs.append(sv)
	size_mult.append(ui_size)
	rects.append(Rect2())
	shown_state.append(true)
	one_view_state.append(null)
	frames.append(_make_frame(i) if i > 0 else null)
	if _panel != null:
		move_child(_panel, -1)
	win.add_child(content)
	win.grab_focus() # focused inside its own SubViewport: what is pushed into the seat reaches it (or the dialog over it)
	return i


## After every seat is in: each one's controllers, keyboard, menu pairs, sound bus and place
func finish_setup() -> void:
	for i in mains.size():
		var m: Node = mains[i]
		var gp = m.gamepad
		gp.pair_by_device = true
		gp.pad_filter = _filter_for(i)
		m.set_audio_bus(BUSES[i])
		var win: Window = ports[i]
		size_mult[i] = m.settings_ui_size()
		win.content_scale_factor = UIScale.desktop_factor(Vector2(win.size), density, size_mult[i])
	router.keyboard_seat = 0
	set_keyboard_seat(0)
	auto_assign()
	set_audio(audio)
	_rebuild_panel()
	relayout()
	Seats.current = 0


func _filter_for(i: int) -> Callable:
	return func(d: int) -> bool: return router.pad_seat.get(d, -1) == i


# ---- layout ------------------------------------------------------------------------------------------------------------------

func view_px() -> Vector2:
	return view_override if view_override != Vector2.ZERO else get_viewport_rect().size


func relayout() -> void:
	_relayout_seats()
	_sync_one_view()


func _relayout_seats() -> void:
	if mode == "split":
		apply(Layouts.split(view_px(), views.size(), orient))
	elif mode == "phone" and mains.size() >= 3: # Two pads and a phone: the pads' layout stays what the player chose
		if base_mode == "one_view":
			ov_key = needs_key()
			var r3 := one_view_layout(view_px())
			ov_kind = r3.kind
			apply(r3.rects)
		else: # The split is shared by the seats that are not a phone's: a phone seat takes no tile (its view stays the phone's)
			var human: Array = []
			for i in views.size():
				if not is_phone_seat(i):
					human.append(i)
			var parts := Layouts.split(view_px(), maxi(human.size(), 1), orient)
			var rs: Array = []
			for i in views.size():
				rs.append(parts[human.find(i)] if human.has(i) else Rect2())
			apply(rs)
	elif mode == "phone": # The last seat is a phone's (its view hidden), the first has the whole window
		var rects: Array[Rect2] = [Rect2(Vector2.ZERO, view_px())]
		for _i in range(views.size() - 1):
			rects.append(Rect2())
		apply(rects)
	elif mode == "one_view":
		ov_key = needs_key()
		var r := one_view_layout(view_px())
		ov_kind = r.kind
		apply(r.rects)


# Tells every seat's Lua whether the session is in One view (the leash's screen box applies only there), when that changed.
func _sync_one_view() -> void:
	var on := _one_view_on()
	for i in mains.size():
		var m: Node = mains[i]
		if one_view_state[i] == on or m.core == null:
			continue
		one_view_state[i] = on
		m._as_seat()
		m.core.run_lua(Portal.one_view_lua(on))
		Seats.current = 0


# ---- One view -------------------------------------------------------------------------------------------------------------

## Seat i is played from a phone (its phone_seat.gd is not "off"). the phone pad page shows that seat's own
## panels to the phone, so it never gets an inset on the shared screen; only a trio battle (a shared picture) gives it a tile.
func is_phone_seat(i: int) -> bool:
	if i <= 0 or i >= mains.size():
		return false
	var ps: Variant = mains[i].get("phone_seat")
	return ps != null and ps.state() != "off"


## Why seat i needs its own picture ("" = player 1's picture covers it): its own status, read through Portal.own_view
func seat_need(i: int) -> String:
	if i <= 0 or i >= mains.size():
		return ""
	return str(Portal.own_view(mains[i].status).get("me", ""))


## The needs of every seat other than player 1 as one string: when it changes, the layout does
func needs_key() -> String:
	var parts := []
	for i in mains.size():
		parts.append(seat_need(i) + "/" + battle_role(i) + ("/p" if is_phone_seat(i) else ""))
	return ",".join(parts)


## What seat i does in a trio battle, from its own status line (`battle`): "fight", "watch" (the reserve) or ""
func battle_role(i: int) -> String:
	var b: Variant = mains[i].status.get("battle", {})
	if not b is Dictionary or not b.get("on", false):
		return ""
	if b.get("fight", false):
		return "fight"
	return "watch" if b.get("watch", null) != null else ""


## The trio battle now on: {fighters: [i, j], reserve: k}, or {} (needs three seats, two fighting, one watching)
func trio_battle() -> Dictionary:
	if mains.size() < 3:
		return {}
	var f := []
	var r := -1
	for i in mains.size():
		var role := battle_role(i)
		if role == "fight":
			f.append(i)
		elif role == "watch":
			r = i
	return {"fighters": f, "reserve": r} if f.size() == 2 and r >= 0 else {}


## The layout One view gives for a window of `view` pixels: in a trio battle two big tiles and the reserve's; in another battle an equal
## split of player 1 and the fighters (each player picks their own moves on their own screen); else player 1 with a small view for every
## other seat that needs one. {rects, kind}
func one_view_layout(view: Vector2) -> Dictionary:
	var n := views.size()
	var tb := trio_battle()
	if not tb.is_empty():
		return Layouts.trio_battle(view, n, tb.fighters, tb.reserve)
	var insets := []
	var battle := false
	var take := [0]
	for i in range(1, n):
		if is_phone_seat(i): # the phone shows its own view itself: no inset, and its battle moves are picked there
			continue
		var why := seat_need(i)
		if why == "battle":
			battle = true
			take.append(i)
		elif battle_role(i) == "fight":
			take.append(i)
		if why != "":
			insets.append(i)
	if battle:
		var rects := []
		var parts := Layouts.split(view, take.size(), orient)
		for i in n:
			rects.append(parts[take.find(i)] if take.has(i) else Rect2())
		return {"rects": rects, "kind": "split"}
	return Layouts.one_view(view, n, insets)


func _one_view_on() -> bool:
	return mode == "one_view" or (mode == "phone" and mains.size() >= 3 and base_mode == "one_view")


func show_one_view(view := Vector2.ZERO) -> void:
	mode = "one_view"
	if view != Vector2.ZERO:
		view_override = view
	relayout()


func set_mode(m: String) -> void: # the toggle: "split" | "one_view"
	if m == "one_view":
		show_one_view()
	else:
		show_split(orient)


# The coloured frame (the seat's colour) and badge ("P2") over a small view, so a player knows which picture is theirs
func _make_frame(i: int) -> Control:
	var f := Panel.new()
	f.name = "Frame%d" % (i + 1)
	f.mouse_filter = Control.MOUSE_FILTER_IGNORE
	f.visible = false
	var edge := UITheme.color(["accent", "info", "warning"][mini(i, 2)])
	var sb := StyleBoxFlat.new()
	sb.draw_center = false
	sb.set_border_width_all(4)
	sb.border_color = edge
	f.add_theme_stylebox_override("panel", sb)
	var badge := Label.new()
	badge.name = "badge"
	badge.text = "P%d" % (i + 1)
	badge.theme_type_variation = "HeadingLabel"
	badge.add_theme_color_override("font_color", edge)
	badge.position = Vector2(10, 6)
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	f.add_child(badge)
	add_child(f)
	return f


## Where the seats go for a window of `view` pixels (pure: what the checks assert)
func show_split(new_orient := "auto", view := Vector2.ZERO) -> void:
	mode = "split"
	orient = new_orient
	if view != Vector2.ZERO:
		view_override = view
	apply(Layouts.split(view_px(), views.size(), orient))


## Puts every seat in its rectangle. A seat with an empty rect is hidden and not drawn, but keeps running and keeps its last size.
func apply(new_rects: Array) -> void:
	for i in views.size():
		var r: Rect2 = new_rects[i] if i < new_rects.size() else Rect2()
		rects[i] = r
		var shown := r.size.x >= 1.0 and r.size.y >= 1.0
		var c: SubViewportContainer = views[i]
		var sv: SubViewport = inputs[i]
		var win: Window = ports[i]
		c.visible = shown
		sv.render_target_update_mode = SubViewport.UPDATE_ALWAYS if shown else SubViewport.UPDATE_DISABLED
		if shown_state[i] != shown:
			shown_state[i] = shown
			var m: Node = mains[i] # a game nobody sees draws no ghosts
			if m.core != null:
				m._as_seat()
				m.core.run_lua(Portal.shown_lua(shown))
				Seats.current = 0
		var f: Control = frames[i]
		if f != null:
			f.visible = shown and _one_view_on() and ov_kind in ["alone", "column", "corner"]
			if f.visible:
				f.position = r.position
				f.size = r.size
		if not shown:
			if is_phone_seat(i): # A hidden phone seat keeps the handheld size its picture is made for, whatever tile it had before
				var pv: Vector2i = load("res://phone_seat.gd").PHONE_VIEW
				if sv.size != pv:
					sv.size = pv
				win.size = pv
				win.content_scale_factor = UIScale.desktop_factor(Vector2(pv), density, size_mult[i])
			continue
		var px := Vector2i(r.size.round())
		if sv.size != px:
			sv.size = px # first: the container cannot be smaller than its viewport
		c.position = r.position
		c.size = r.size
		win.position = Vector2i.ZERO
		win.size = px
		# each seat is its own PC window as far as ui_scale.gd goes: the 1366x768 floor of the UI size is applied to ITS rectangle, so a
		# half-width seat shows the layout its own size class asks for and its "UI size" setting still applies
		win.content_scale_factor = UIScale.desktop_factor(Vector2(px), density, size_mult[i])


## The size, in UI units, a seat lays itself out in
func seat_units(i: int) -> Vector2:
	return (ports[i] as Window).get_visible_rect().size


# ---- the line between two pictures ---------------------------------------------------------------------------------------------

## Seat i's game picture in window pixels, empty when it has none on screen
func picture_rect(i: int) -> Rect2:
	var screen: Variant = mains[i].screen
	if not (views[i] as Control).visible or not is_instance_valid(screen) or not (screen as Control).is_visible_in_tree():
		return Rect2()
	var win: Window = ports[i]
	var ppu := float(win.size.x) / maxf(win.get_visible_rect().size.x, 1.0)
	var r: Rect2 = (screen as Control).get_global_rect()
	return Rect2((rects[i] as Rect2).position + r.position * ppu, r.size * ppu)


## Where lines go now (seat_layouts.gd dividers). A small view has its coloured frame and needs none.
func divider_rects() -> Array:
	var shown := []
	var pics := []
	for i in views.size():
		var framed: bool = frames[i] != null and (frames[i] as Control).visible
		shown.append(Rect2() if framed else rects[i])
		pics.append(picture_rect(i))
	return Layouts.dividers(shown, pics, maxf(roundf(view_px().y / 540.0), 2.0))


# Every frame: the pictures move with a resize, a UI size, a layout, a game that starts or ends
func _update_lines() -> void:
	var now := divider_rects()
	if now != _drawn_lines:
		_drawn_lines = now
		_lines.queue_redraw()


func _draw_lines() -> void:
	for r in _drawn_lines:
		_lines.draw_rect(r, UITheme.color("border_strong"))


# ---- controllers and keyboard --------------------------------------------------------------------------------------------------

func add_pad(device: int, dev_name := "", guid := "", silent := false) -> void: # a controller appeared (the checks add fake ones)
	pads[device] = {"name": dev_name, "guid": guid, "silent": silent}


func _note_pad(device: int) -> void:
	add_pad(device, Input.get_joy_name(device), Input.get_joy_guid(device), Gamepad.maybe_none(device))


# A keyboard's receiver can call itself a controller (Gamepad.maybe_none): it takes no player's place until it is played with
func _wake(e: InputEvent) -> void:
	if Gamepad.speaks(e) and pads.get(e.device, {}).get("silent", false) and router.claims.is_empty():
		pads[e.device].silent = false
		auto_assign()


## The connected controllers go to the seats in order (the lowest device to player 1...). Keeps an assignment that is already made.
func auto_assign() -> void:
	var ids := pads.keys()
	ids.sort()
	for d in ids: # a controller that comes back goes to the player who held it
		var was: int = left_by.get(pads[d].guid, -1)
		if not router.pad_seat.has(d) and was >= 0 and was < mains.size() and not router.pad_seat.values().has(was):
			router.pad_seat[d] = was
			left_by.erase(pads[d].guid)
	for d in ids:
		if router.pad_seat.has(d) or pads[d].get("silent", false):
			continue
		for i in mains.size():
			if not router.pad_seat.values().has(i):
				router.pad_seat[d] = i
				break
	sync_pads()
	# one controller between several players: it went to player 1, so the keyboard is player 2's
	if not _keys_chosen and mains.size() >= 2 and router.keyboard_seat == 0 and router.pad_seat.size() == 1 and router.pad_seat.values()[0] == 0 and not is_phone_seat(1):
		set_keyboard_seat(1)
		_keys_auto = true


## A phone took seat i: a keyboard that was there only by default goes back to player 1
func keys_leave_phone_seat(i: int) -> void:
	if _keys_auto and router.keyboard_seat == i:
		set_keyboard_seat(0)


## Every seat's Gamepad takes exactly the controllers the router gave it (its pad lists in Settings > Controller follow)
func sync_pads() -> void:
	for i in mains.size():
		var m: Node = mains[i]
		m._as_seat()
		var gp = m.gamepad
		var ids := pads.keys()
		for d in gp.devices.keys():
			if not ids.has(d):
				ids.append(d) # one that was unplugged
		for d in ids:
			var want: bool = pads.has(d) and router.pad_seat.get(d, -1) == i
			if want and not gp.devices.has(d):
				gp.add_device(d, pads[d].name, pads[d].guid, false)
			elif not want and gp.devices.has(d):
				gp.remove_device(d)
	Seats.current = 0


## "Player 1, press a button": the pads are let go and each seat claims the next press in turn
func start_claims() -> void:
	router.pad_seat.clear()
	left_by.clear()
	router.claims.clear()
	for i in mains.size():
		router.claim(i)
	_claimed_n = router.claimed.size()
	sync_pads()
	_update_claim_label()


func claiming_seat() -> int:
	return router.claims[0] if not router.claims.is_empty() else -1


func _update_claim_label() -> void:
	if _claim_label == null:
		return
	var s := claiming_seat()
	_claim_label.visible = s >= 0
	if s >= 0:
		_claim_label.text = Lang.t("Player %d, press a button") % (s + 1)


func _on_pad(device: int, connected: bool) -> void:
	if connected:
		_note_pad(device)
		if router.claims.is_empty():
			auto_assign()
	else:
		drop_pad(device)


## A controller is gone. Its seat is remembered by model, unless two players held the same model: then nothing tells them apart
func drop_pad(device: int) -> void:
	var id: String = pads.get(device, {}).get("guid", "")
	if id != "" and router.pad_seat.has(device):
		left_by[id] = -1 if left_by.has(id) else router.pad_seat[device]
	pads.erase(device)
	router.release(device)
	sync_pads()


func set_keyboard_seat(i: int) -> void: # -1: the keyboard drives nobody
	if i != router.keyboard_seat:
		_keys_auto = false
	router.keyboard_seat = i
	for k in mains.size():
		mains[k].gamepad.keyboard_owner = k == i


# ---- sound -------------------------------------------------------------------------------------------------------------------

func _ensure_buses() -> void:
	SoundPrefs.ensure_buses()
	for n in BUSES:
		if AudioServer.get_bus_index(n) < 0:
			AudioServer.add_bus()
			var idx := AudioServer.bus_count - 1
			AudioServer.set_bus_name(idx, n)
			AudioServer.set_bus_send(idx, SoundPrefs.GAME_BUS) # the game volume (sound_prefs.gd), then Master


## Which player's sound is heard: "p1", "p2" or "both" (the other bus is muted: its game keeps running)
func set_audio(which: String) -> void:
	audio = which
	for i in mains.size():
		var idx := AudioServer.get_bus_index(BUSES[i])
		if idx >= 0:
			AudioServer.set_bus_mute(idx, which != "both" and which != "p%d" % (i + 1))


# ---- play together on this PC ----------------------------------------------------------------------------------------------------

## Seat 1 hosts a Local game on 127.0.0.1 and every other seat joins it once the room exists (_process). "" when it started, else the reason.
func play_together() -> String:
	if mains.size() < 2:
		return "no_seat"
	var a: Node = mains[0]
	for i in range(1, mains.size()):
		if a.core != null or mains[i].core != null:
			return "playing"
	if a.selected_rom == "":
		return "no_rom"
	a._as_seat()
	var why: String = a.start_relay()
	if why != "":
		Seats.current = 0
		return why
	for i in range(1, mains.size()):
		var b: Node = mains[i]
		b._as_seat()
		b.selected_rom = a.selected_rom # the ROM library is shared; each seat has its own saves
	a._as_seat()
	var slot: int = a.slot_pick if a.slot_pick > 0 else a.play_ctl._kind_slot(SlotStore.KIND_TOGETHER) # the one _play takes
	_new_game = not a.library.slot_has_game(a.selected_rom, slot)
	a.room_seats = mains.size() # the relay fixes a room's size when it is created: a trio room when three seats play
	a._play("", "127.0.0.1:%d" % Portal.own_port, true, false)
	Seats.current = 0
	stage = "hosting" if a.core != null else "failed"
	return "" if stage == "hosting" else "failed"


# Before anybody plays, player 1's controller works the open panel: the d-pad or left stick moves, A presses, B closes. What it does
# here never reaches the game's menu underneath.
func _panel_takes_pads() -> bool:
	return _panel.visible and stage == "" and router.claims.is_empty() and mains.all(func(m: Node) -> bool: return m.core == null)


## The panel's buttons a controller can reach, one array per row
func _pad_rows() -> Array:
	var out := []
	for row in _box.get_children():
		var line := row.get_children().filter(func(b: Node) -> bool: return b is Button and b.has_meta("pad") and not b.disabled)
		if not line.is_empty():
			out.append(line)
	return out


## A question or an "i" text open over the panel: it has the focus, the keyboard and the controller's yes and back
func _asking() -> bool:
	return ChoiceDialog.current(self) != null


func _focus_panel() -> Button:
	var held := get_viewport().gui_get_focus_owner()
	if held is Button and _box.is_ancestor_of(held):
		return held
	var first := _box.find_child("play_together", true, false) as Button
	if first != null:
		first.grab_focus()
	return first


func _panel_pad(e: InputEvent) -> bool:
	if e is InputEventJoypadButton:
		var id := "%d:%d" % [e.device, e.button_index]
		if not e.pressed:
			return _eaten.erase(id) # the release of a press the panel took
		if not _panel_takes_pads():
			return false
		_eaten[id] = true
		if _asking():
			if e.is_action_pressed("ui_cancel") or e.is_action_pressed("ui_accept"):
				ChoiceDialog.back(self)
			return true
		if e.is_action_pressed("ui_cancel"):
			_panel.visible = false
			return true
		var at := _focus_panel()
		if e.is_action_pressed("ui_accept"):
			if at != null:
				if at.toggle_mode:
					at.button_pressed = true
				at.pressed.emit()
		else:
			var d: Variant = {JOY_BUTTON_DPAD_UP: Vector2i.UP, JOY_BUTTON_DPAD_DOWN: Vector2i.DOWN,
				JOY_BUTTON_DPAD_LEFT: Vector2i.LEFT, JOY_BUTTON_DPAD_RIGHT: Vector2i.RIGHT}.get(e.button_index)
			if d != null:
				_step_focus(d)
		return true
	if not e is InputEventJoypadMotion or not _panel_takes_pads():
		return false
	if _asking():
		return true
	if e.axis == JOY_AXIS_LEFT_X or e.axis == JOY_AXIS_LEFT_Y:
		var id := "%d:%d" % [e.device, e.axis]
		if absf(e.axis_value) < 0.6:
			_pushed.erase(id)
		elif not _pushed.has(id): # one push, one step
			_pushed[id] = true
			var way := int(signf(e.axis_value))
			_focus_panel()
			_step_focus(Vector2i(way, 0) if e.axis == JOY_AXIS_LEFT_X else Vector2i(0, way))
	return true


func _step_focus(d: Vector2i) -> void:
	var rows := _pad_rows()
	var at := get_viewport().gui_get_focus_owner()
	for r in rows.size():
		var c: int = rows[r].find(at)
		if c >= 0:
			var line: Array = rows[clampi(r + d.y, 0, rows.size() - 1)]
			(line[clampi(c + d.x, 0, line.size() - 1)] as Button).grab_focus()
			return
	var home := _box.find_child("play_together", true, false) as Button # the focus is on something a controller does not walk
	if home != null:
		home.grab_focus()


func _process(_delta: float) -> void:
	Seats.current = 0
	# Godot 4.7.2 can leave the renderer without the stretch of an EMBEDDED window after its size or factor changes: the half was then
	# drawn with the factor alone (smaller than its rectangle with an empty band beside it, or larger and cut). Setting its canvas
	# transform again sends it. Every frame, because the changes come from several places and no one signal follows the last of them.
	for w in ports:
		UIScale.level_text(w as Window)
	if not pads.is_empty() and _panel_takes_pads() and not _asking():
		_focus_panel()
	if _one_view_on() and needs_key() != ov_key: # a seat needs its own picture, or stopped needing it (the picture is held 10 frames)
		relayout()
	_feed_reserve()
	_update_lines()
	if router.claimed.size() != _claimed_n: # a press was given to a seat
		_claimed_n = router.claimed.size()
		sync_pads()
		_update_claim_label()
	if stage == "hosting" and mains[0].status.get("in_room", false):
		stage = "joining"
		for i in range(1, mains.size()):
			var b: Node = mains[i]
			b._as_seat()
			b.slot_pick = _partner_slot(b, mains[0])
			b._play(Portal.ANY_ROOM, "127.0.0.1:%d" % Portal.own_port, true, false)
			Seats.current = 0
			if b.core == null:
				stage = "failed"
				_stage_note = Lang.t("The game could not start.")
	elif stage == "joining" and all_in_room():
		stage = "together"
		_panel.visible = false
	var playing := mains.any(func(m: Node) -> bool: return m.core != null)
	if _was_playing and not playing: # everybody is back in their lobby: the panel returns with Play together
		stage = ""
		_stage_note = ""
		_fill_panel()
		_panel.reset_size()
		_fit_panel()
		_panel.visible = true
	_was_playing = playing
	if _panel.visible:
		if _panel_lang != Lang.code: # chosen in a seat's Settings
			_fill_panel()
			_panel.reset_size() # a longer language left it wider
		_sync_choices()
	_refresh_status()


## The save file another seat joins with: the one of player 1's game (by its pair id); for a new game of player 1 a new one, never the game
## that seat played last. 0 = the usual one.
func _partner_slot(m: Node, host: Node) -> int:
	var store: SlotStore = m.roms_ctl._slot_store()
	var pair := str(host.roms_ctl._slot_store().get_slot(host.selected_rom, host.playing_slot, host.cfg).get("pair", ""))
	if pair != "":
		for r in store.list(m.selected_rom, m.cfg):
			if str(r.pair) == pair and str(r.kind) == SlotStore.KIND_TOGETHER:
				return r.slot
	if _new_game and m.library.slot_has_game(m.selected_rom, m.play_ctl._kind_slot(SlotStore.KIND_TOGETHER)):
		return store.free_slot(m.selected_rom, SlotStore.KIND_TOGETHER, m.cfg)
	return 0


func all_in_room() -> bool:
	for m in mains:
		if not m.status.get("in_room", false):
			return false
	return mains.size() >= 2


func together() -> bool:
	return stage == "together" and all_in_room()


## The view (index of `mains`) that holds the room seat `seat`: the views join in any order, and one that left and came back can get another
## seat, so the two numbers can differ. -1 when another view holds each known seat; the index itself while no view has told its seat
func view_of_seat(seat: int) -> int:
	var told := false
	for i in mains.size():
		var t: Variant = mains[i].status.get("trio")
		if t is Dictionary and t.has("you"):
			told = true
			if int(t.you) == seat:
				return i
	return -1 if told else seat


# The reserve's tile shows the fighter's game straight from the local core (no trip over the relay), at the battle link's pace.
# The picture the relay brings (battle_link.gd) still works; this only keeps the tile live and fresh in one window.
func _feed_reserve() -> void:
	if ov_kind not in ["top_side", "top_stacked"]:
		return
	var tb := trio_battle()
	if tb.is_empty():
		return
	var now := Time.get_ticks_msec()
	if now - _feed_ms < BattleLink.FRAME_MS:
		return
	var r: Node = mains[tb.reserve]
	var watch := view_of_seat(int((r.status.get("battle", {}) as Dictionary).get("watch", -1))) # `watch` is the fighter's room seat
	if watch < 0 or watch >= mains.size() or watch == tb.reserve or mains[watch].core == null or r.battle_link == null:
		return
	var img: Image = mains[watch].core.get_image()
	if img == null:
		return
	_feed_ms = now
	r.battle_link.pic.set_frame(img)
	r.battle_link.pic.show()
	fed += 1


# ---- quit ----------------------------------------------------------------------------------------------------------------------

## Both seats save and close, their locks go, the window closes
func quit_both() -> void:
	for m in mains:
		if is_instance_valid(m):
			m._as_seat()
			m._close()
	Seats.release()
	Seats.current = 0
	get_tree().quit()


# ---- input ---------------------------------------------------------------------------------------------------------------------

# Every event reaches the root first. Pads and keys go to their seat only; positional events are left to the view under the pointer.
func _input(e: InputEvent) -> void:
	if e is InputEventKey and e.pressed and not e.echo and e.keycode == KEY_F9:
		get_viewport().set_input_as_handled()
		_panel.visible = not _panel.visible
		return
	if e is InputEventKey and _asking(): # the dialog is in this window, not in a seat's
		if e.pressed and e.keycode == KEY_ESCAPE:
			get_viewport().set_input_as_handled()
			ChoiceDialog.back(self)
		return
	_wake(e)
	var t := router.target(e)
	if t == Router.TARGET_POSITIONAL:
		return
	get_viewport().set_input_as_handled()
	if t == 0 and _panel_pad(e):
		return
	if t < 0 or t >= inputs.size():
		return
	routed += 1
	Seats.current = t + 1 if t > 0 else 0 # what the seat's code does with the event is the seat's (Seats.current)
	(inputs[t] as Viewport).push_input(e)
	Seats.current = 0


# ---- the shell's own controls ----------------------------------------------------------------------------------------------------

func _build_panel() -> void:
	_lines = Control.new()
	_lines.name = "Dividers"
	_lines.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_lines.draw.connect(_draw_lines)
	add_child(_lines)
	_panel = PanelContainer.new()
	_panel.name = "ShellPanel"
	_panel.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_box = VBoxContainer.new()
	_panel.add_child(_box)
	_panel.visible = false
	_panel.visibility_changed.connect(func():
		if _panel.visible:
			_sync_choices()) # it rested while hidden
	add_child(_panel)
	_panel.resized.connect(_fit_panel)
	resized.connect(_fit_panel)
	_claim_label = Label.new()
	_claim_label.name = "claim_label"
	_claim_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_claim_label.visible = false
	add_child(_claim_label)
	_fill_panel()


# The root draws one unit per pixel, so the panel is drawn at the monitor's own density, and smaller where the window has no room:
# in one of 720x480 the last row ("Play together on this PC") fell below its edge
func _fit_panel() -> void:
	var need := _panel.get_combined_minimum_size()
	var room := view_px() / need.max(Vector2.ONE)
	_panel.pivot_offset = Vector2(_panel.size.x / 2.0, 0.0) # centred at the top, as its anchors
	_panel.scale = Vector2.ONE * minf(maxf(density, 1.0), minf(room.x, room.y))


# The panel's rows follow the seat count (the keyboard and sound rows name every player; a third player can be added from a pair)
func _fill_panel() -> void:
	_panel_lang = Lang.code
	for c in _box.get_children():
		_box.remove_child(c)
		c.free()
	var box := _box
	var head := HBoxContainer.new()
	var title := _title(Lang.t("Two players") if mains.size() < 3 else Lang.t("Three players"))
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var close := Button.new()
	close.name = "close_panel"
	close.set_meta("pad", true)
	close.text = "%s (F9)" % Lang.t("Close")
	close.pressed.connect(func(): _panel.visible = false)
	head.add_child(close)
	box.add_child(head)
	if mains.size() >= 3 and BetaScope.three_players_offered():
		box.add_child(_three_tag()) # three players are offered in this alpha, marked Experimental (beta_scope.gd)
	var layout_row := _row(Lang.t("Layout"), [[Lang.t("Auto"), func(): show_split("auto")], [Lang.t("Side by side"), func(): show_split("side")],
		[Lang.t("Stacked"), func(): show_split("stacked")]])
	_choice_group(layout_row, ["layout_auto", "layout_side", "layout_stacked"])
	box.add_child(layout_row)
	var view_row := _row(Lang.t("On screen"), [[Lang.t("Split screen"), func(): set_mode("split")], [Lang.t("One view"), func(): set_mode("one_view")]])
	_choice_group(view_row, ["view_split", "view_one"])
	view_row.add_child(UI.info_button(Lang.t("One view"), Lang.t("Player 1's game fills the window. Another player appears in a small view only when they need their own screen, and the window splits equally during a battle.")))
	box.add_child(view_row)
	var keys := []
	var sounds := []
	for i in maxi(mains.size(), 2):
		var who := Lang.t("Player %d") % (i + 1)
		keys.append([who, func():
			_keys_chosen = true
			_keys_auto = false
			set_keyboard_seat(i)])
		sounds.append([who, func(): set_audio("p%d" % (i + 1))])
	sounds.append([Lang.t("Both") if mains.size() < 3 else Lang.t("All"), func(): set_audio("both")])
	var key_row := _row(Lang.t("Keyboard"), keys)
	_choice_group(key_row, range(keys.size()).map(func(i: int) -> String: return "kb_%d" % i))
	box.add_child(key_row)
	var sound_row := _row(Lang.t("Sound"), sounds)
	_choice_group(sound_row, range(sounds.size() - 1).map(func(i: int) -> String: return "sound_p%d" % (i + 1)) + ["sound_both"])
	box.add_child(sound_row)
	box.add_child(_row(Lang.t("Controllers"), [[Lang.t("Assign controllers"), start_claims]]))
	for i in mains.size():
		box.add_child(_no_input_row(i))
	var last := [[Lang.t("Play together on this PC"), _play_pressed]]
	var can_add_third := mains.size() == 2 and not room_started() and BetaScope.three_players_offered()
	if can_add_third:
		last.append([Lang.t("Add a third player"), _add_third_pressed])
	last.append([Lang.t("Quit both") if mains.size() < 3 else Lang.t("Quit all"), quit_both])
	var last_row := _row("", last)
	(last_row.get_child(0) as Button).name = "play_together"
	box.add_child(last_row)
	if can_add_third:
		box.add_child(_three_tag())
	_status = Label.new()
	_status.name = "status"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART # a long message adds a line, never width
	_status.accessibility_live = AccessibilityServer.LIVE_POLITE
	box.add_child(_status)
	_sync_choices()


# The line of a player with nothing to play with; _sync_choices shows it only then
func _no_input_row(i: int) -> HBoxContainer:
	var phones := is_instance_valid(PhoneControl.instance)
	var r := HBoxContainer.new()
	r.name = "no_input_%d" % i
	var l := Label.new()
	l.text = (Lang.t("Player %d: connect a controller or phone") if phones else Lang.t("Player %d: connect a controller")) % (i + 1)
	r.add_child(l)
	if phones:
		r.add_child(UI.info_button(Lang.t("Phone as controller"), "%s > %s > %s\n\n%s" % [Lang.t("Settings"), Lang.t("Controls"), Lang.t("Controller"),
			Lang.t("Use your phone as this game's pad over the same home Wi-Fi. Scan the QR with the phone's camera, or open the link. Only one phone per seat; it works only on your own network.")]))
	return r


func _has_input(i: int) -> bool:
	if router.keyboard_seat == i or router.pad_seat.values().has(i) or is_phone_seat(i):
		return true
	var c: Node = PhoneControl.instance
	return is_instance_valid(c) and c.servers.has(i + 1) and c.servers[i + 1].connected()


# A row's buttons become one pick of a group (ui.gd choice_toggle: accent border and a tick), named in order
func _choice_group(row: HBoxContainer, names: Array) -> void:
	var group := ButtonGroup.new()
	var i := 0
	for b in row.get_children():
		if b is Button:
			b.name = names[i]
			b.button_group = group
			UI.choice_toggle(b)
			i += 1


# The marked buttons are read from the state, so a change from anywhere (pads, shortcuts, a phone) shows
func _sync_choices() -> void:
	var on := {"sound_%s" % audio: true, "kb_%d" % router.keyboard_seat: true}
	if mode == "split":
		on["view_split"] = true
		on["layout_%s" % orient] = true
	elif mode == "one_view":
		on["view_one"] = true
	for row in _box.get_children():
		if str(row.name).begins_with("no_input_"):
			row.visible = not _has_input(str(row.name).trim_prefix("no_input_").to_int())
		for b in row.get_children():
			if b is Button and b.toggle_mode and b.button_pressed != on.has(str(b.name)):
				b.set_pressed_no_signal(on.has(str(b.name)))
				b.icon = UITheme.tick(b.button_pressed)


# The Experimental mark of the third seat (ui.gd experimental_tag) with the "i" text of what it means
func _three_tag() -> Control:
	var tag := UI.experimental_tag(Lang.t("Three players are experimental in this alpha. A third player joins the same window with their own controller or phone, but it has not been checked in a long real game yet, so expect rough edges and keep a backup of your saves."))
	tag.name = "three_players_experimental"
	return tag


func _rebuild_panel() -> void:
	if _box != null:
		_fill_panel()


func _add_third_pressed() -> void:
	var why := add_third_seat()
	_stage_note = {"": "", "full": Lang.t("Three players are already in."), "no_lock": Lang.t("A third player's window could not start."), "started": Lang.t("Add the third player before Play together: the room is made for the players already in.")}.get(why, why)
	_refresh_status()


func _title(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.theme_type_variation = "HeadingLabel"
	return l


func _row(label: String, buttons: Array) -> HBoxContainer:
	var r := HBoxContainer.new()
	if label != "":
		var l := Label.new()
		l.text = label
		r.add_child(l)
	for b in buttons:
		var btn := Button.new()
		btn.text = b[0]
		btn.pressed.connect(b[1])
		btn.set_meta("pad", true) # player 1's controller can reach it (the "i" buttons it cannot: their dialog is mouse work)
		r.add_child(btn)
	return r


func _play_pressed() -> void:
	var why := play_together()
	_stage_note = {"": "", "no_rom": Lang.t("Choose a ROM in the lobby first."), "port_busy": Lang.t("The Local game's port is busy."),
		"playing": Lang.t("A game is already running."), "failed": Lang.t("The game could not start.")}.get(why, why)
	_refresh_status()


func _refresh_status() -> void:
	if _status == null:
		return
	var s := _stage_note
	if stage == "hosting" or stage == "joining":
		s = Lang.t("Connecting the two players...") if mains.size() < 3 else Lang.t("Connecting the three players...")
	elif stage == "together":
		s = Lang.t("Both players are in the same room.") if mains.size() < 3 else Lang.t("All three players are in the same room.")
	_status.text = s
	_status.visible = s != ""
