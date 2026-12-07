# SPDX-License-Identifier: GPL-3.0-or-later

## The way out when the voice chat is off or does not work: talk on an app the players already have. The room page's
## "Talk on Discord / WhatsApp" button lets the player pick one; the portal only opens that app's own share or invite screen. No account, no
## API key, nothing is sent from here: the player sends the text (the room code and one sentence) themselves, or pastes it.
extends RefCounted

const Lang := preload("res://lang.gd")

const WHATSAPP_URL := "https://wa.me/?text="
const DISCORD_URL := "https://discord.com/app"

static var opened: Array = [] # the checks: when `record` is on, the URLs asked for go here instead of to the system
static var record := false


## The sentence the invitation carries (the room code is the player's own to share)
static func invite_text(code: String) -> String:
	return Lang.t("Let's play Pokémon together. Join my room with the code %s and we can talk on this app.") % code


static func url_for(app: String, code: String) -> String:
	match app:
		"whatsapp":
			return WHATSAPP_URL + invite_text(code).uri_encode()
		"discord":
			return DISCORD_URL
	return ""


## Opens the chosen app. Discord has no share link without an account, so the text is put on the clipboard for the player to paste.
static func open(app: String, code: String) -> bool:
	var url := url_for(app, code)
	if url == "":
		return false
	if app == "discord":
		DisplayServer.clipboard_set(invite_text(code))
	if record:
		opened.append(url)
		return true
	return OS.shell_open(url) == OK
