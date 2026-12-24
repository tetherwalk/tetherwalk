# SPDX-License-Identifier: GPL-3.0-or-later

## A seat played from a phone. One per main.gd, so one per seat.
## It owns the flow around the pieces built elsewhere (phone_server.gd, the pad page, the picture and sound channels):
##   off -> pairing (the server is on, the QR is shown) -> joined (a phone is in, no game yet) -> playing (the seat has a core)
##   and: lost (the phone dropped, not by Disconnect: the seat holds still and waits), Disconnect / quit (back to off).
## Seat 1 is the window's own game; the phone seat is the W shell's seat 2 (a "phone" mode: its view hidden, the phone is its screen) or,
## where a game already runs, a new window (started with --phone). Pairing is the Local game over 127.0.0.1 with seat 1.
##   - What the phone sees: while a game runs and nothing covers it, main.gd feeds the core's picture (PhoneControl.feed); while a panel,
##     the lobby or the slot pick is on, this node streams the seat's own view instead (about 10 pictures a second, 240x160).
##   - What the phone does: in the game its keys are the seat's pad (gamepad.mask). Over a panel they become ui_* actions pushed into the
##     seat's viewport (the virtual pad): D-pad = arrows, A = accept, B = cancel.
extends Node

const PhoneControl := preload("res://phone_control.gd")
const Seats := preload("res://seats.gd")
const TwoPlayers := preload("res://two_players.gd")
const Lang := preload("res://lang.gd")
const UI := preload("res://ui.gd")
const UIScale := preload("res://ui_scale.gd")
const SlotStore := preload("res://slot_store.gd")
const Portal := preload("res://portal.gd")

const OFF := "off"
const PAIRING := "pairing"
const JOINED := "joined"
const PLAYING := "playing"
const LOST := "lost"
const ARG := "--phone" # a window opened for a phone player starts in pairing
const VIEW_MS := 100 # the seat's own view goes to the phone this often (10 pictures a second)
const VIEW_W := 240
const VIEW_H := 160
const PHONE_VIEW := Vector2i(480, 320) # the hidden seat lays itself out for this size: a handheld-like layout the 240x160 picture carries

signal state_changed(state: String)

static var lan_ip := "" # the checks listen on 127.0.0.1; "" = the computer's home network address

var main: Node = null
var views_sent := 0 # pictures of the seat's own view streamed (the checks)
var actions_sent := 0 # virtual pad actions pushed into the seat (the checks)
var stage_note := "" # why the last "start together" did not start ("" when it did)

var _state := OFF
var _prev_mask := 0
var _view_at := 0
var _on_joined: Callable
var _on_dropped: Callable
var _dropped_from: Object = null
var _hooked: Object = null
var stage_auto := true # a phone that joins starts the slot picks at once (the checks turn it off)
var _qr: Control = null
var made_seat := false # This phone's seat was added for it (the third one): quitting takes it away again
var _lost := false # the phone dropped on its own (not by Disconnect): the seat waits for it
var _took_seat := false # begin(): this seat is a phone player's, so "Turn off" ends the player
var _row_entry := [] # [seat, opener] this node's Settings row entries, kept while the node is out of the tree


func _ready() -> void:
	if ARG in OS.get_cmdline_user_args() and main != null and main.seat == 0 and Seats.seat > 1:
		begin.call_deferred() # a window opened with "Add a phone player": it asks for its phone at once


func seat_no() -> int:
	return main.seat_no() if main != null else Seats.seat


func control() -> Node:
	return PhoneControl.instance if is_instance_valid(PhoneControl.instance) else null


## Pure: the state name from the facts (what the checks and the Settings row read)
static func state_for(running: bool, connected: bool, lost: bool, playing: bool) -> String:
	if connected:
		return PLAYING if playing else JOINED
	if lost:
		return LOST
	return PAIRING if running else OFF


func state() -> String:
	var c := control()
	if c == null:
		return OFF
	var n := seat_no()
	return state_for(c.is_on(n), c.server(n).connected() if c.servers.has(n) else false, _lost, main != null and main.core != null)


# ---- the flow ---------------------------------------------------------------------------------------------------------------

## "Add a phone player" from a main: where the game is not running the W shell takes seat 2 for the phone, where it is a new window opens
## for it. "" when it started, else why not.
static func add_player(from: Node) -> String:
	if TwoPlayers.active == null:
		if not Seats.supported():
			return "unsupported"
		if from.core != null:
			if from.relay == null:
				return "not_hosting" # An online game, or a Local game joined as a client: the phone's window would join this device's Local port, where nobody listens
			return open_window(from) # a game is running here: the phone gets a window of its own, which joins the Local game it hosts
		from.open_two_players()
		if TwoPlayers.active == null:
			return "failed"
	var shell: Control = TwoPlayers.active
	if shell.mains.size() < 2:
		return "failed"
	var waiting: int = shell.waiting_phone_seat(from)
	if waiting >= 0: # its QR was closed or its phone was lost: the same seat, not one more
		shell.mains[waiting].phone_seat.show_again(from)
		return ""
	var i: int = shell.free_phone_seat() # Seat 2 if free, else seat 3 (added now), else every seat is taken
	if i < 0:
		return "started" if shell.mains.size() < shell.MAX_SEATS else "full" # Play together made a two-seat room: it cannot grow
	var made: bool = i >= shell.mains.size()
	if made:
		var why: String = shell.add_third_seat()
		if why != "":
			return "no_lock" if why == "no_lock" else "failed"
	var ps: Node = shell.mains[i].phone_seat
	ps.made_seat = made
	var res: String = ps.begin(from)
	if res != "" and made:
		ps.made_seat = false
		shell.remove_last_seat() # the phone did not start: the seat it asked for goes again
	return res


## A new portal window whose seat is the phone's
static func open_window(from: Node) -> String:
	var n := Seats.free_seat()
	if n == 0:
		return "full"
	var args := Seats.child_args(n)
	args.append(ARG)
	return "" if OS.create_process(OS.get_executable_path(), args) > 0 else "failed"


## This seat takes a phone: the server turns on (a fresh link and code) and the QR shows on `over` (the PC's own screen), default this seat's.
func begin(over: Node = null) -> String:
	var c := control()
	if c == null:
		return "failed"
	var n := seat_no()
	_lost = false
	_took_seat = true
	var err: int = c.open(n, lan_ip)
	if err != OK:
		var no_net: String = load("res://phone_row.gd").no_network_text(err)
		UI.choice(Lang.t("Phone as controller"), no_net, [{"text": Lang.t("OK"), "kind": "primary", "cancel": true}], {"name": "phone_error", "owner": over if over != null else main})
		return "no_network"
	_hook(c)
	var shell: Control = TwoPlayers.active
	if shell != null and shell.mains.size() > n - 1 and shell.mains[n - 1] == main:
		_phone_mode(shell, n - 1)
	_qr = load("res://phone_row.gd").show_qr(c.server(n), over if over != null else main)
	_set_state()
	return ""


## The waiting seat's QR again (same link and code), on `over`. One still up, or queued behind another question, is left as it is.
func show_again(over: Node) -> void:
	var c := control()
	if c != null and (_qr == null or not is_instance_valid(_qr) or _qr.is_queued_for_deletion()):
		_qr = load("res://phone_row.gd").show_qr(c.server(seat_no()), over)


## "Turn off" on this seat's page: a seat a phone player took ends with its player; a phone that only served as this seat's pad
## ("Connect a phone") takes nothing else with it
func turn_off() -> void:
	if _took_seat:
		quit_player()
		return
	var c := control()
	_lost = false
	if c != null:
		c.close(seat_no())
	_set_state()


# The shell's seat as a phone seat: its view hidden (the phone is its screen), seat 1 takes the whole window. relayout knows "phone".
func _phone_mode(shell: Control, i: int) -> void:
	shell.mode = "phone"
	shell.keys_leave_phone_seat(i)
	shell.relayout()
	var win: Window = shell.ports[i]
	var sv: SubViewport = shell.inputs[i]
	sv.size = PHONE_VIEW
	win.size = PHONE_VIEW
	win.content_scale_factor = UIScale.desktop_factor(Vector2(PHONE_VIEW), shell.density, shell.size_mult[i])


# Back to the two halves (the phone seat leaves or a second human takes it)
func _leave_phone_mode() -> void:
	var shell: Control = TwoPlayers.active
	if shell == null or shell.mode != "phone":
		return
	for i in range(1, shell.mains.size()):
		if shell.mains[i] != main and shell.is_phone_seat(i): # another phone still plays: its view stays off the PC's screen
			shell.relayout()
			return
	shell.set_mode(shell.base_mode) # The layout the players had before the phone (split or One view) comes back


func _hook(c: Node) -> void:
	if _hooked == c:
		return
	_hooked = c
	_on_joined = func(seat: int, _from: String, _agent: String):
		if seat == seat_no():
			_prev_mask = 0
			_lost = false
			_close_qr()
			_set_state()
			if main != null and main.core == null and stage_auto:
				start_together.call_deferred()
	_on_dropped = func(why: String):
		_let_go()
		_lost = not (why.begins_with("disconnected by the host") or why == "the server stopped") # Quit stops the server with the phone still in: that is not a lost phone
		_set_state()
	c.changed.connect(_set_state)
	c.phone_joined.connect(_on_joined)
	_dropped_from = c.server(seat_no())
	_dropped_from.phone_disconnected.connect(_on_dropped)


# Player 1's main moves into the shared window (out of the tree and back): its row entries come back with it
func _enter_tree() -> void:
	if _row_entry.is_empty():
		return
	var row = load("res://phone_row.gd")
	row.seat_nodes[_row_entry[0]] = self
	row.add_openers[_row_entry[0]] = _row_entry[1]
	_row_entry = []


# The hooks must not outlive this node: a signal of the shared PhoneControl would call a lambda whose capture is gone
func _exit_tree() -> void:
	var c: Object = _hooked
	if c != null and is_instance_valid(c):
		if c.changed.is_connected(_set_state):
			c.changed.disconnect(_set_state)
		if c.phone_joined.is_connected(_on_joined):
			c.phone_joined.disconnect(_on_joined)
	if _dropped_from != null and is_instance_valid(_dropped_from) and _dropped_from.phone_disconnected.is_connected(_on_dropped):
		_dropped_from.phone_disconnected.disconnect(_on_dropped)
	_hooked = null
	_dropped_from = null
	# Found by value, not by seat_no(): the process seat (Seats.seat) can change after main.gd registered this node (another
	# window of the same process took the next seat), and an opener left behind is a lambda whose capture is gone. A lambda
	# still held by a static at exit outlives its script and crashes the engine's shutdown (double free).
	var row = load("res://phone_row.gd")
	for n in row.seat_nodes.keys():
		if row.seat_nodes[n] == self:
			_row_entry = [n, row.add_openers.get(n)]
			row.seat_nodes.erase(n)
			row.add_openers.erase(n)


func _close_qr() -> void:
	if _qr != null and is_instance_valid(_qr):
		_qr.queue_free()
	_qr = null


func _set_state() -> void:
	var s := state()
	if s != _state:
		_state = s
		state_changed.emit(s)


## Start the game with seat 1 (the Local game over 127.0.0.1): seat 1 picks its slot on the PC, then the phone seat picks its own (the phone
## drives that screen with the virtual pad), then the shell pairs them. "" when it started, else why not (a message for the player).
## The phone may sit on seat 2 or 3; a pad seat it skips joins with its own usual together slot (two_players.gd _process).
func start_together() -> String:
	stage_note = ""
	var shell: Control = TwoPlayers.active
	if shell != null and shell.mains.size() >= 2 and shell.mains.find(main) > 0:
		var a: Node = shell.mains[0]
		if a.selected_rom == "":
			return _note("no_rom")
		if a.core != null or main.core != null:
			return _note("playing")
		main.selected_rom = a.selected_rom
		a._as_seat()
		a._choose_slot(SlotStore.KIND_TOGETHER, func():
			main._as_seat()
			main._choose_slot(SlotStore.KIND_TOGETHER, func(): _finish_pairing(shell)))
		Seats.current = 0
		return ""
	if main.selected_rom == "" or main.core != null: # a window of its own: the Local game of seat 1's window, joined over loopback
		return _note("no_rom" if main.selected_rom == "" else "playing")
	# LOCAL_PORT, not own_port: seat 1 is another process, and this one cannot tell which port that one took when the usual one was held
	main._choose_slot(SlotStore.KIND_TOGETHER, func(): main._play(Portal.ANY_ROOM, "127.0.0.1:%d" % Portal.LOCAL_PORT, true, false))
	return ""


func _finish_pairing(shell: Control) -> void:
	var why: String = shell.play_together()
	if why != "":
		_note(why)
		UI.choice(Lang.t("Phone as controller"), note_text(why), [{"text": Lang.t("OK"), "kind": "primary", "cancel": true}], {"name": "phone_pair_error", "owner": shell.mains[0]})


func _note(why: String) -> String:
	stage_note = why
	return why


static func note_text(why: String) -> String:
	match why:
		"no_rom":
			return Lang.t("Choose a ROM in the lobby first.")
		"port_busy":
			return Lang.t("The Local game's port is busy.")
		"full":
			return Lang.t("All three seats are taken. Remove a player first.")
		"no_lock":
			return Lang.t("A third player's window could not start.")
		"started":
			return Lang.t("Add the third player before Play together: the room is made for the players already in.")
		"not_hosting":
			return Lang.t("A phone player can only join a Local game this device hosts. Leave this game first, or host a Local game.")
	return Lang.t("The phone player could not start.")


## Disconnect: the phone is dropped and its link and code die; the seat stays and can take another phone
func disconnect_phone() -> void:
	var c := control()
	_lost = false
	if c != null and c.servers.has(seat_no()):
		c.server(seat_no()).disconnect_phone()
	_prev_mask = 0
	_set_state()


## Quit: the phone and the server go, the seat's game ends, and the seat is the window's again (a window made for the phone closes)
func quit_player() -> void:
	var c := control()
	_lost = false
	_took_seat = false
	if c != null:
		c.close(seat_no())
	if main != null and main.core != null:
		var keep: int = Seats.current # player 1's page may ask for this seat to go
		main._as_seat()
		main._quit_to_lobby()
		Seats.current = keep
	var shell: Control = TwoPlayers.active
	if made_seat and shell != null and shell.mains.size() > 2 and shell.mains.back() == main:
		made_seat = false
		shell.remove_last_seat() # queue_free: this node leaves at the end of the frame, the shell is already two seats
		_leave_phone_mode()
		_set_state()
		return
	_leave_phone_mode()
	if main != null and main.seat == 0 and Seats.seat > 1 and ARG in OS.get_cmdline_user_args():
		main._close()
		get_tree().quit()
	_set_state()
	if shell != null and is_instance_valid(shell):
		shell.auto_assign() # the seat is open again: one controller leaves the keyboard to player 2, as before the phone


# ---- every frame: the seat's own view and the virtual pad -------------------------------------------------------------

func _process(_delta: float) -> void:
	var c := control()
	if c == null or main == null:
		return
	var n := seat_no()
	var srv = c.servers.get(n)
	_set_state()
	if srv == null or not srv.connected():
		_prev_mask = 0
		return
	var over: bool = main.core == null or main.panel_covered # no game picture to show: a lobby, the slot pick, a panel
	if over:
		_virtual_pad(srv.current_mask())
		var now := Time.get_ticks_msec()
		if now - _view_at >= VIEW_MS and srv.wants_picture():
			_view_at = now
			var img := view_image()
			if img != null and srv.push_picture(img):
				views_sent += 1
	else:
		_prev_mask = srv.current_mask() # a key held in the game is no new press for a panel that opens under it


## The seat's view as the phone's 240x160 picture (RGB8); null where nothing can be read (a headless run has no render target)
func view_image() -> Image:
	if DisplayServer.get_name() == "headless":
		return null # the dummy renderer has no texture to read back (reading it errors)
	var vp: Viewport = view_viewport()
	if vp == null:
		return null
	var sv := vp as SubViewport
	if sv != null and sv.render_target_update_mode == SubViewport.UPDATE_DISABLED:
		sv.render_target_update_mode = SubViewport.UPDATE_ONCE # a hidden seat draws once for this picture
	var tex := vp.get_texture()
	if tex == null:
		return null
	var img := tex.get_image()
	if img == null or img.is_empty():
		return null
	return fit(img)


## The viewport the seat is drawn in: its SubViewport in the shell, else the window
func view_viewport() -> Viewport:
	var shell: Control = TwoPlayers.active
	if shell != null:
		var i: int = shell.mains.find(main)
		if i >= 0:
			return shell.inputs[i]
	return main.get_viewport() if main != null and main.is_inside_tree() else null


## A picture of any size into 240x160 RGB8, its aspect kept (black bars)
static func fit(img: Image) -> Image:
	var out := Image.create(VIEW_W, VIEW_H, false, Image.FORMAT_RGB8)
	var k := minf(float(VIEW_W) / img.get_width(), float(VIEW_H) / img.get_height())
	var w := maxi(1, int(round(img.get_width() * k)))
	var h := maxi(1, int(round(img.get_height() * k)))
	var cp := img.duplicate() as Image
	cp.convert(Image.FORMAT_RGB8)
	cp.resize(w, h, Image.INTERPOLATE_BILINEAR)
	out.blit_rect(cp, Rect2i(0, 0, w, h), Vector2i((VIEW_W - w) / 2, (VIEW_H - h) / 2))
	return out


# The phone is gone with its keys down: no release is coming. A button held with A lets go by losing the focus and taking it back
# (a pushed release would click it)
func _let_go() -> void:
	if _prev_mask & 1 and main != null and main.is_inside_tree():
		var f: Control = main.get_viewport().gui_get_focus_owner()
		if f is BaseButton:
			f.release_focus()
			f.grab_focus()
	_prev_mask = 0


# ACTION per GBA key bit: what the virtual pad pushes over a panel
const ACTIONS := {64: "ui_up", 128: "ui_down", 32: "ui_left", 16: "ui_right", 1: "ui_accept", 2: "ui_cancel"}


# The keys' edges since last time as ui_* actions pushed into the seat's viewport (the way a real pad's presses reach a panel)
func _virtual_pad(mask: int) -> void:
	var changed_bits := mask ^ _prev_mask
	_prev_mask = mask
	if changed_bits == 0:
		return
	for bit in ACTIONS:
		if changed_bits & bit:
			push_action(ACTIONS[bit], (mask & bit) != 0)


func push_action(action: String, pressed: bool) -> void:
	var vp := main.get_viewport() if main != null and main.is_inside_tree() else null
	if vp == null:
		return
	var ev := InputEventAction.new()
	ev.action = action
	ev.pressed = pressed
	var keep := Seats.current
	main._as_seat()
	vp.push_input(ev)
	Seats.current = keep
	actions_sent += 1
