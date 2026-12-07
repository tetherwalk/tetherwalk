# SPDX-License-Identifier: GPL-3.0-or-later

## The screens opened over the lobby, outside a game (Settings, Local game, the tutorial), in the order they were opened (the
## back-stack rule). Android's back button and gesture, Esc and a controller's B go one level up: the topmost screen's back
## function runs; with the stack empty the lobby is on top, the only screen the app is left from (main.gd _back).
## An entry says which keys the screen reads itself (the tutorial turns pages on Esc, Settings closes on B), so main.gd does not
## also act on them. A screen leaves the stack when it leaves the tree.
extends RefCounted

var entries: Array = [] # [{screen, back, own_esc, own_pad}], the topmost last


## `back` is called with no arguments and is expected to take the screen away (or ask first, or go one step inside it)
func push(screen: Control, back: Callable, own_esc := false, own_pad := false) -> void:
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
