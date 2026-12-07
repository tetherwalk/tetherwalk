# SPDX-License-Identifier: GPL-3.0-or-later

## One seat's view in the one window, a SubViewportContainer holding the seat's SubViewport (in the nested
## host the SubViewport holds the seat's own borderless Window, shell.gd). It forwards only positional
## events (mouse, touch: it receives them only when the pointer is over it, in its own coordinates). Pads and keys are pushed by the
## shell straight into the SubViewport (router.gd), so they also reach a seat that is not shown (One view: player 2 walks unseen).
extends SubViewportContainer

const Router := preload("res://seat_router.gd")


func _propagate_input_event(e: InputEvent) -> bool:
	return Router.is_positional(e)
