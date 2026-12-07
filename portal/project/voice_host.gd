# SPDX-License-Identifier: GPL-3.0-or-later

## When the portal offers voice chat. One rule, kept apart from main.gd so a check can read it: an online room has voice, and
## the node starts OFF. A Local game has it only when its players are on different devices (a Wi-Fi or hotspot join;
## : `remote_partner` is true for that and false for two windows on one computer, where nothing is created or sent.
extends RefCounted


static func wanted(in_room: bool, playing_local: bool, remote_partner := false) -> bool:
	return in_room and (not playing_local or remote_partner)
