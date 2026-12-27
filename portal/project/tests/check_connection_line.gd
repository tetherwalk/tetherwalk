# SPDX-License-Identifier: GPL-3.0-or-later

# The Menu's line about the partner's connection (screens/game_flow.gd _menu_status_text, link_quality.gd): what it says when
# the connection is good, slow, silent, reconnecting, with three players and alone. No network: run portal/connection-line.test.mjs.
extends SceneTree

const GameFlow := preload("res://screens/game_flow.gd")
const GameMenu := preload("res://screens/game_menu.gd")
const LinkQuality := preload("res://link_quality.gd")
const UiPrefs := preload("res://ui_prefs.gd")

var fails := 0


class Shell:
	var status := {}
	var had_partner := false
	var wifi_lost := false
	var hotspot_lost := false
	var playing_local := false
	var connect_started := 0
	var tracked_room := ""
	const CONNECT_PATIENCE_MS := 8000
	var link_quality := LinkQuality.new()
	var menu := Control.new()
	var flow_ctl: RefCounted


func _row(name: String, got: String, want: String) -> void:
	print("CL %s=%s %s" % [name, "PASS" if got == want else "FAIL", got])
	if got != want:
		fails += 1


func _init() -> void:
	var shell := Shell.new()
	var flow: RefCounted = GameFlow.new(shell)
	var room := {"in_room": true, "host": true, "room": "AAAA", "partner": true}
	shell.status = room
	shell.link_quality.add(8) # 134 ms
	_row("good", flow._menu_status_text(), "Room AAAA (you host). Partner: connected - Delay: 150 ms")
	shell.flow_ctl = flow
	var menu_ctl: RefCounted = GameMenu.new(shell)
	menu_ctl.line_label = Label.new()
	var before: Label = menu_ctl.line_label
	shell.link_quality.add(15) # 251 ms
	menu_ctl._refresh_line() # a new delay changes the text of the open Menu's line, not the page
	_row("same_line", before.text if menu_ctl.line_label == before else "another label", "Room AAAA (you host). Partner: connected - Delay: 250 ms")
	before.free()
	menu_ctl._refresh_line() # a page without that line: nothing to do
	for i in 3:
		shell.link_quality.add(36) # 603 ms
	_row("slow", flow._menu_status_text(), "Room AAAA (you host). Partner: connected - Slow connection - Delay: 600 ms")
	shell.link_quality.clear()
	shell.status = room.merged({"quiet": true})
	shell.link_quality.add(8)
	_row("quiet", flow._menu_status_text(), "Room AAAA (you host). Partner: not responding")
	shell.menu.visible = false # the band over the picture is not changed by it
	_row("band", flow._status_text(shell.menu.visible), "Room AAAA (you host). Partner: connected")
	shell.status = {"in_room": false, "reconnecting": true}
	_row("reconnecting", flow._menu_status_text(), "This device lost the connection. Reconnecting by itself...")
	shell.playing_local = true # a Local game: the host may have closed the app, so nothing is said of this device's own network
	shell.tracked_room = "AAAA"
	_row("local_reconnecting", flow._menu_status_text(), "No connection to your partner's device. Trying again by itself...")
	shell.tracked_room = "" # a first join still being tried has lost nothing
	shell.connect_started = Time.get_ticks_msec()
	_row("first_try", flow._menu_status_text(), "Connecting...")
	shell.playing_local = false
	shell.connect_started = 0
	shell.status = room.merged({"host": false, "trio": {}, "quiet": true}, true) # three players: one quiet seat
	_row("three", flow._menu_status_text(), "Room AAAA. Partner: not responding")
	shell.status = {"in_room": false}
	_row("alone", flow._menu_status_text(), "")
	shell.playing_local = true
	_row("local_way_back", flow._menu_status_text(), "Not in a room. To play together again, quit to the menu and choose Continue.")
	shell.playing_local = false
	shell.status = room
	UiPrefs.load_from(ConfigFile.new())
	UiPrefs.set_value("hide_codes", true)
	shell.link_quality.clear()
	shell.link_quality.add(8)
	var covered := Label.new()
	menu_ctl.cover.text(covered, menu_ctl._line_text)
	menu_ctl.line_label = covered
	for i in 3:
		shell.link_quality.add(15)
	menu_ctl._refresh_line()
	_row("covered", covered.text, "Room •••• (you host). Partner: connected - Delay: 250 ms")
	menu_ctl.cover.toggle()
	_row("shown", covered.text, "Room AAAA (you host). Partner: connected - Delay: 250 ms")
	covered.free()
	UiPrefs.set_value("hide_codes", false)
	shell.menu.free()
	quit(1 if fails > 0 else 0)
