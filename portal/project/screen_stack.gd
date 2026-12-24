# SPDX-License-Identifier: GPL-3.0-or-later

## The screens opened over the lobby, outside a game (Settings, Local game, the tutorial), in the order they were opened (the
## back-stack rule). Android's back button and gesture, Esc and a controller's B go one level up: the topmost screen's back
## function runs; with the stack empty the lobby is on top, the only screen the app is left from (main.gd _back).
## An entry says which keys the screen reads itself (the tutorial turns pages on Esc, Settings closes on B), so main.gd does not
## also act on them. A screen leaves the stack when it leaves the tree.
extends RefCounted

var entries: Array = [] # [{screen, back, own_esc, own_pad}], the topmost last
var _seen: Array = [] # [[weakref of a control that held the focus, it showed its ring]], the latest last
const SEEN_MAX := 8


## main.gd tells every focus change: closing a screen puts the focus back on the control that opened it (with a keyboard or a pad)
func note(c: Control) -> void:
	_seen.append([weakref(c), c.has_focus(true)])
	if _seen.size() > SEEN_MAX:
		_seen.remove_at(0)


## Remembers the latest focused control outside `screen`, and gives it the focus again when `screen` leaves the tree
func watch(screen: Control) -> void:
	for i in range(_seen.size() - 1, -1, -1):
		var c: Variant = _seen[i][0].get_ref()
		if c != null and c.is_inside_tree() and c != screen and not screen.is_ancestor_of(c): # not a closed dialog's button
			var wr: WeakRef = _seen[i][0]
			var ring: bool = _seen[i][1]
			screen.tree_exiting.connect(func(): give_back.call_deferred(wr, ring), CONNECT_ONE_SHOT)
			return


## The focus goes back to the control `wr` holds, if it is still there to take it. ring: it showed its focus ring before
static func give_back(wr: WeakRef, ring: bool) -> void:
	var c: Variant = wr.get_ref()
	if c != null and c.is_inside_tree() and c.is_visible_in_tree() and not (c is BaseButton and c.disabled) and c.focus_mode != Control.FOCUS_NONE:
		c.grab_focus(not ring)


## `back` is called with no arguments and is expected to take the screen away (or ask first, or go one step inside it)
func push(screen: Control, back: Callable, own_esc := false, own_pad := false) -> void:
	watch(screen)
	entries.append({"screen": screen, "back": back, "own_esc": own_esc, "own_pad": own_pad})
	screen.tree_exiting.connect(remove.bind(screen))


func remove(screen: Control) -> void:
	for i in range(entries.size() - 1, -1, -1):
		if entries[i].screen == screen:
			entries.remove_at(i)


func is_empty() -> bool:
	return entries.is_empty()


## The topmost entry, or an empty dictionary
func top() -> Dictionary:
	return entries[-1] if not entries.is_empty() else {}


## One level up. False when there is no screen over the lobby.
func back() -> bool:
	if entries.is_empty():
		return false
	entries[-1].back.call()
	return true
