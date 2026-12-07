# SPDX-License-Identifier: GPL-3.0-or-later

## Who gets an input event in the one window. The shell asks target once per event, at the root, before any seat
## sees it, and pushes the event into that seat's view only. Focus decides nothing: two pads press at the same time, each in its own
## seat.
## - A pad (joypad button or axis) goes to the seat it was handed to (pad_seat). A pad nobody holds goes nowhere, except while a seat
##   waits for "Player N, press a button" (claim): its first press hands the pad to that seat and is swallowed.
## - The keyboard goes to one seat (keyboard_seat, player 1 by default).
## - Mouse and touch are positional: the view under the pointer takes them (TARGET_POSITIONAL); the shell does not route them.
## - The menus' A / B: Godot's ui_accept / ui_cancel live in the one global InputMap, but each seat may follow a different pad layout
##   (gamepad.gd apply_ui_buttons). Right before the shell pushes a pad event into a seat, it has that seat's gamepad write its own pair
##   into the InputMap (ui_for -> gamepad.sync_ui_buttons); dispatch is synchronous, so the seat reads its own pair.
extends RefCounted

const TARGET_NOBODY := -1
const TARGET_POSITIONAL := -2

var pad_seat := {} # joypad device -> seat index
var keyboard_seat := 0 # -1: the keyboard drives nobody
var ui_sync := {} # seat -> Callable that writes the seat's ui_accept / ui_cancel into the InputMap (its gamepad's sync_ui_buttons)
var claims: Array = [] # seats waiting for "press a button", first in line first
var claimed: Array = [] # [seat, device] of every claim made (the checks and the shell's start screen read it)

var _last_id := 0
var _last_target := TARGET_NOBODY


## The seat this event is for. Pure apart from the claim queue; asked again for the same event it answers the same.
func target(e: InputEvent) -> int:
	var id := e.get_instance_id()
	if id == _last_id:
		return _last_target
	_last_id = id
	_last_target = _compute(e)
	return _last_target


func _compute(e: InputEvent) -> int:
	if e is InputEventJoypadButton or e is InputEventJoypadMotion:
		var dev: int = e.device
		if pad_seat.has(dev):
			return pad_seat[dev]
		var press: bool = (e is InputEventJoypadButton and e.pressed) or (e is InputEventJoypadMotion and absf(e.axis_value) >= 0.6)
		if press and not claims.is_empty():
			var seat: int = claims.pop_front()
			pad_seat[dev] = seat
			claimed.append([seat, dev])
		return TARGET_NOBODY
	if e is InputEventKey:
		return keyboard_seat
	if is_positional(e):
		return TARGET_POSITIONAL
	return TARGET_NOBODY # MIDI, shortcuts, actions made up in code: nobody


static func is_positional(e: InputEvent) -> bool:
	return e is InputEventMouse or e is InputEventScreenTouch or e is InputEventScreenDrag or e is InputEventGesture


## "Player N, press a button": the next press of a pad nobody holds is given to this seat
func claim(seat: int) -> void:
	claims.append(seat)


## A pad leaves (disconnected, or handed back on the start screen)
func release(device: int) -> void:
	pad_seat.erase(device)


func ui_for(seat: int) -> void:
	var c: Callable = ui_sync.get(seat, Callable())
	if c.is_valid():
		c.call()
