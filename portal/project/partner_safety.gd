# SPDX-License-Identifier: GPL-3.0-or-later

## Block and report for a partner of an online room: the dialogs, shared by the Room page and "Play again". There are no accounts, so a
## block is what this device knows (friends.gd block) and, for a host, the relay's removal (docs/protocol.md "Blocking a partner").
extends RefCounted

const Lang := preload("res://lang.gd")
const ReportLink := preload("res://report_link.gd")
const UI := preload("res://ui.gd")


## "Block %s?": `host` in the room takes them out of it, anyone else leaves their game
static func ask_block(shell: Node, who: String, host: bool, on_yes: Callable) -> void:
	var body := Lang.t("They are removed from this game and leave Play again. There are no accounts: if you give them a new code yourself, the app cannot know it is them.") if host \
		else Lang.t("You leave their game. This device will not join their room or their saved game again. You can undo this under Play again.")
	UI.choice(Lang.t("Block %s?") % who, body, [
		{"text": Lang.t("Block"), "kind": "danger", "name": "BlockConfirm", "on": on_yes},
		{"text": Lang.t("Cancel"), "cancel": true}], {"name": "block_dialog", "owner": shell})


## Where to report somebody: the contact of the project's website, in the player's browser. Nothing is sent by the app.
static func report(shell: Node) -> void:
	UI.choice(Lang.t("Report this player"), Lang.t("Write to the contact address on %s. Say what happened, when, and the room code. The server keeps no names or chat with a room, so say what you saw yourself.") % ReportLink.CONTACT_URL, [
		{"text": Lang.t("Open the page"), "name": "ReportOpen", "on": func(): ReportLink.open_contact()},
		{"text": Lang.t("Close"), "cancel": true}], {"name": "report_dialog", "owner": shell})


## A code or an invitation that leads to somebody this player blocked
static func refused(shell: Node) -> void:
	UI.choice(Lang.t("You blocked this player"), Lang.t("This device does not join that game. To play with them again, unblock them under Play again."), [
		{"text": Lang.t("OK"), "cancel": true}], {"name": "blocked_dialog", "owner": shell})


## The list with a way back, one button for each; `on_unblock` gets the index in friends.blocked
static func blocked_list(shell: Node, blocked: Array, on_unblock: Callable) -> void:
	var actions: Array = []
	for i in blocked.size():
		actions.append({"text": Lang.t("Unblock %s") % str(blocked[i].name), "name": "Unblock%d" % i, "on": on_unblock.bind(i)})
	actions.append({"text": Lang.t("Close"), "cancel": true})
	UI.choice(Lang.t("Blocked players"), "", actions, {"name": "blocked_list", "owner": shell})
