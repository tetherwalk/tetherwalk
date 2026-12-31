# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "two_homes" (run by `node portal/check.mjs ui` with the other check_ui_*.gd files): the "How to play from two homes"
# page (two_homes.gd): where it opens from, one side at a time, Back one step, the live line about this device, where each button lands,
# and no cut or overflowing text in any language at a phone upright, a phone lying down and a desktop.
extends "res://tests/ui/ui_base.gd"

const VIEWS := {"upright": Vector2(360, 800), "lying": Vector2(800, 360), "desktop": Vector2(1280, 800)}

var nets := [{"name": "wlan0", "friendly": "wlan0", "addresses": ["192.168.1.20"]}]
const VPN := {"name": "tailscale0", "friendly": "tailscale0", "addresses": ["100.101.102.103"]}


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	await join_page()
	await local_page()
	await host_page()
	await languages_fit()
	finish_run()


func screen(join := false) -> Node:
	var s := LocalGame.new()
	s.join_only = join
	s.ifaces_of = func() -> Array: return nets
	s._host.ifaces = s.ifaces_of
	s.net_file = "user://check_two_homes_net.cfg"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(s.net_file))
	s.find_port = 0
	s.setup(func(): return "", func(_i): pass, "")
	root.add_child(s)
	return s


func named(s: Node, id: String) -> Button:
	return s.find_child(id, true, false) as Button


func press(s: Node, id: String) -> bool:
	var b := named(s, id)
	if b == null or not b.is_visible_in_tree():
		ok("has_%s" % id, false, "no such button on screen")
		return false
	b.grab_focus() # as a keyboard, a pad or a finger leaves it
	b.pressed.emit()
	await process_frame
	await process_frame
	return true


func said(page: Node) -> String:
	var out := PackedStringArray()
	for c in find_all(page, "Label", []) + find_all(page, "Button", []):
		out.append(c.text)
	return "\n".join(out)


func join_page() -> void:
	nets = [nets[0]]
	var s := screen(true)
	await settle_layout()
	s.room_edit.text = "AB12"
	s._search_code("AB12")
	for i in 5:
		await process_frame
	ok("not_found_card_offers_the_page", named(s, "homes_wait") != null and named(s, "homes_wait").is_visible_in_tree(), s.wait_title.text)
	s.request_back()
	await process_frame
	if not await press(s, "homes_join_page"):
		s.queue_free()
		return
	var page: Node = s.two_homes
	ok("opens_over_the_screen", page != null and page.is_visible_in_tree() and not s.visible)
	ok("choice_first", named(page, "homes_host") != null and named(page, "homes_join") != null and not said(page).contains("1. "), said(page))
	ok("choice_has_the_focus", root.gui_get_focus_owner() == named(page, "homes_host"))
	var live: Label = page.find_child("homes_live", true, false)
	ok("live_line_no_network", live.text == "This device is on no virtual network yet", live.text)
	nets.append(VPN)
	await create_timer(1.4).timeout
	ok("live_line_follows_the_interfaces", live.text == "This device: on Tailscale", live.text)
	await press(page, "homes_join")
	ok("join_reads_only_its_side", said(page).contains("your partner shares their device") and not said(page).contains("send the link to your partner"), said(page))
	ok("claim_is_there", said(page).contains("not yet with a phone, on Windows or with other programs"))
	page.refresh_s = 1.0
	s.request_back()
	await process_frame
	await process_frame
	ok("back_is_one_step", s.two_homes == page and named(page, "homes_host") != null and root.gui_get_focus_owner() == named(page, "homes_join"))
	s.request_back()
	await process_frame
	await process_frame
	ok("back_closes_and_returns_the_focus", s.two_homes == null and s.visible and root.gui_get_focus_owner() == named(s, "homes_join_page"))
	await press(s, "homes_join_page")
	await press(s.two_homes, "homes_host")
	ok("join_only_has_no_way_to_host", named(s.two_homes, "homes_go") == null and said(s.two_homes).contains("To host, leave this page"))
	s.request_back()
	await process_frame
	await press(s.two_homes, "homes_join")
	await press(s.two_homes, "homes_go")
	ok("join_goes_to_the_address_field", s.two_homes == null and s.far_edit.is_visible_in_tree() and s.far_edit.has_focus())
	s.queue_free()
	await process_frame


func local_page() -> void:
	nets = [nets[0]]
	var s := screen()
	await settle_layout()
	ok("help_names_the_button", Portal.local_help_two_homes("Android").contains("How to play from two homes"), Portal.local_help_two_homes("Android"))
	if not await press(s, "homes_card"):
		s.queue_free()
		return
	await press(s.two_homes, "homes_join")
	await press(s.two_homes, "homes_go")
	ok("join_goes_to_the_server_field", s.two_homes == null and s.server_edit.has_focus())
	nets.append(VPN)
	await press(s, "homes_card")
	await press(s.two_homes, "homes_host")
	await press(s.two_homes, "homes_go")
	ok("host_lands_on_the_host_page_on_that_network", s.two_homes == null and s.visible and s._start_button() != null and s._host._net == "Tailscale",
		"net '%s'" % s._host._net)
	s.queue_free()
	await process_frame


func host_page() -> void:
	nets = [nets[0], VPN]
	var s := screen()
	await settle_layout()
	s.host_button.pressed.emit()
	await settle_layout()
	s._host.choose_network("")
	await settle_layout()
	if not await press(s, "homes_host_page"):
		s.queue_free()
		return
	s.request_back()
	await process_frame
	ok("back_keeps_the_game_hosted", s.two_homes == null and s._start_button() != null and open_dialogs().is_empty())
	await press(s, "homes_host_page")
	await press(s.two_homes, "homes_host")
	await press(s.two_homes, "homes_go")
	ok("hosting_already_only_the_network_changes", s._host._net == "Tailscale" and s._start_button() != null and open_dialogs().is_empty(), s._host._net)
	s.queue_free()
	await process_frame


func languages_fit() -> void:
	nets = [nets[0], VPN]
	for code in ["en", "es", "fr", "de", "it", "ru", "pt", "pl", "tr", "id", "ko"]:
		Lang.set_code(code)
		var bad := []
		var off_top := [] # a side whose button fits on the first screen, opened with its title and Back scrolled out
		for v: String in VIEWS:
			var view: Vector2 = VIEWS[v]
			var pv := probe_view(view)
			var page = load("res://two_homes.gd").new()
			page.ifaces = func() -> Array: return nets
			pv[1].add_child(page)
			for side in ["", "host", "join"]:
				page._show(side)
				await settle_layout()
				var held := page.get_viewport().gui_get_focus_owner() as Control
				var at: int = page._scroll.scroll_vertical
				if at > 0 and (held == null or held.get_global_rect().end.y + at <= page._scroll.get_global_rect().end.y):
					off_top.append([v, side, at])
				var cut := clipped(page)
				var wide := too_wide(page, view.x, view.x, view.x)
				if not cut.is_empty() or not wide.is_empty():
					bad.append([v, side, cut, wide])
			pv[0].queue_free()
			await process_frame
		ok("fits_%s" % code, bad.is_empty(), str(bad))
		ok("opens_at_its_top_%s" % code, off_top.is_empty(), str(off_top))
	Lang.set_code("en")
