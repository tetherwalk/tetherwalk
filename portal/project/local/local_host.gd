# SPDX-License-Identifier: GPL-3.0-or-later

# Hosting side of the Local game screen: opening the phone's hotspot (Android) or the relay on the current network (elsewhere), and
# showing the join QR, the network name, the password and the room code. Created by local_game.gd, which keeps the state and the
# plugin signal handlers and delegates here.
extends RefCounted

const CrashLog := preload("res://crash_log.gd")
const JoinGame := preload("res://join_game.gd")
const Lang := preload("res://lang.gd")
const Notices := preload("res://notices.gd")
const Portal := preload("res://portal.gd")
const QR := preload("res://qr.gd")
const UI := preload("res://ui.gd")

var scr # the screen this helper works for


func _init(screen) -> void:
	scr = screen


func _create_on_phone() -> void:
	scr.set_status(Lang.t("Opening this phone's Wi-Fi... (allow the permission if asked)"))
	CrashLog.note("local game", "create a local game")
	scr.hotspot.start()


func _on_hotspot_failed(why: String) -> void:
	var code := Notices.reason_code(why)
	CrashLog.note("local game", "the hotspot did not start: %s %s" % [code, Notices.reason_raw(why)])
	scr.set_status("")
	Notices.open("D23", scr, {"code": code, "details": Notices.reason_raw(why), "hide": [] if _can_open_settings() else ["settings"]}, {
		"retry": scr._create_on_phone, "settings": func(): scr._open_settings("app")})


func _on_hotspot_stopped() -> void:
	CrashLog.note("local game", "the hotspot stopped")
	scr.set_status("")
	_end_hosting() # the code on screen is no good any more
	Notices.open("D24", scr, {}, {"again": scr._create_on_phone})


# Android's settings, for the dialogs that send the player there: only where the plugin can open them
func _can_open_settings() -> bool:
	return scr.hotspot != null and scr.hotspot.has_method("open_settings")


func _open_settings(page: String) -> void:
	if _can_open_settings():
		scr.hotspot.open_settings(page)


# The hosting side goes back to its first state: the code and Start the game go, the phone's Wi-Fi closes
func _end_hosting() -> void:
	for c in scr.host_box.get_children():
		scr.host_box.remove_child(c)
		c.queue_free()
	if scr.hotspot and scr.hotspot.has_method("stop"):
		scr.hotspot.stop()
	scr.set_status("")
	scr._set_primary()


# The check's way in to the hotspot's answer, without the Android plugin
func _on_hotspot_started_for_check(ssid: String, password: String) -> void:
	scr._on_hotspot_started(ssid, password)


func _on_hotspot_started(ssid: String, password: String) -> void:
	if scr.start_relay.call() != "":
		scr.set_status("")
		Notices.open("D3", scr, {"port": Portal.LOCAL_PORT}, {"retry": func(): scr._on_hotspot_started(ssid, password)})
		return
	var addrs := Portal.lan_addresses()
	var server := "%s:%d" % [addrs[0] if addrs.size() else "?", Portal.LOCAL_PORT]
	scr.set_status("")
	scr.on_local.call({"ssid": ssid, "password": password, "server": server})
	if scr.host_only:
		scr._show_room_host(ssid, password, server)
		return
	scr._show_host(QR.image(QR.wifi_text(ssid, password), 6), scr.hotspot_lines(ssid, password, addrs))


func _host_here() -> void:
	if scr.start_relay.call() != "":
		Notices.open("D3", scr, {"port": Portal.LOCAL_PORT}, {"retry": scr._host_here})
		return
	var addrs := Portal.lan_addresses()
	if addrs.is_empty():
		Notices.open("D25", scr, {"hide": [] if _can_open_settings() else ["settings"]}, {"settings": func(): scr._open_settings("wifi"), "retry": scr._host_here})
		return
	var servers: PackedStringArray = []
	for a in addrs:
		servers.append("%s:%d" % [a, Portal.LOCAL_PORT])
	scr.on_local.call({"ssid": "", "password": "", "server": servers[0]})
	if scr.host_only:
		scr._show_room_host("", "", servers[0])
		return
	scr._show_host(null, [
		Lang.t("Hosting on this network. The other player joins with the server %s") % " or ".join(servers),
		Lang.t("Tap Start the game. Your room code appears on the game screen: they type it (or nothing) and join. If they join first, their screen waits until you are in the game."),
	])


func _show_host(qr: Image, lines: Array) -> void:
	for c in scr.host_box.get_children():
		c.queue_free()
	if qr:
		var tex := TextureRect.new()
		tex.texture = ImageTexture.create_from_image(qr)
		tex.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
		tex.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		scr.host_box.add_child(tex)
	for l in lines:
		scr.host_box.add_child(scr._label(l, "DimLabel"))
	scr.host_box.add_child(scr._button(Lang.t("Start the game"), scr._start_hosted))
	scr._set_primary()


# The text the join QR holds for this host: Wi-Fi when there is one, the relay, the room, the game and the host's name (qr.gd join_text).
func join_info(ssid: String, password: String, server: String) -> Dictionary:
	return {"ssid": ssid, "password": password, "server": server, "room": scr.room_code, "key": str(scr.room_key_of.call(scr.room_code)) if scr.room_key_of.is_valid() else "", "pair": str(scr.host_info.get("pair", "")), "game": str(scr.host_info.get("game", "")),
		"name": str(scr.host_info.get("name", "")), "gname": str(scr.host_info.get("gname", ""))}


# New game's host screen: the room is made first (so the code on screen is real), then the big QR, the code under it and the wait.
func _show_room_host(ssid: String, password: String, server: String) -> void:
	scr._free_room()
	scr.room_code = str(scr.reserve_room.call()) if scr.reserve_room.is_valid() else ""
	if scr.room_code == "":
		scr.set_status(Lang.t("Could not make a room on this device. Go back and try again."))
		return
	for c in scr.host_box.get_children():
		scr.host_box.remove_child(c)
		c.queue_free()
	scr.host_box.alignment = BoxContainer.ALIGNMENT_BEGIN
	var tex := TextureRect.new()
	tex.name = "host_qr"
	tex.texture = ImageTexture.create_from_image(QR.image(QR.join_text(scr.join_info(ssid, password, server)), 5))
	tex.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	tex.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	scr.host_box.add_child(tex)
	var code = UI.label(scr.room_code, "TitleLabel", false)
	code.name = "host_code"
	code.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	scr.host_box.add_child(code)
	var wait = scr._label(JoinGame.waiting_text(str(scr.continue_plan.get("partner", ""))))
	wait.name = "host_waiting"
	wait.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	scr.host_box.add_child(wait)
	var how = scr._label(Lang.t("Your partner scans the code, or types it in Join with a code.") if scr.continue_plan.is_empty() else
		Lang.t("On the same home Wi-Fi your partner's phone finds this game by itself. On a hotspot they scan this code."), "DimLabel")
	how.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	scr.host_box.add_child(how)
	if ssid != "":
		var wifi = scr._label(Lang.t("Wi-Fi: %s · password: %s") % [ssid, password], "DimLabel")
		wifi.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		scr.host_box.add_child(wifi)
	var start = scr._button(Lang.t("Start the game"), scr._start_hosted)
	start.name = "host_start"
	scr.host_box.add_child(start)
	scr._set_primary()


func _start_hosted() -> void:
	if scr._blocked():
		return
	CrashLog.note("local game", "start the game (host)")
	scr._started = scr.room_code != ""
	scr.play.emit("127.0.0.1:%d" % Portal.LOCAL_PORT, scr.room_code)
