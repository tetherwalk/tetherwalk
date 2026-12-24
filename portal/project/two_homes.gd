# SPDX-License-Identifier: GPL-3.0-or-later

## "How to play from two homes": the steps from never having heard of a virtual network to playing, on one page. Each player reads only
## their own side ("I host" / "I join", chosen first). The app installs and opens nothing: the facts are those of the player's guide
## ("Playing from two different homes"), and the line about this device is what portal.gd already knows (virtual_name), read again
## while the page is open. No address or code is written here, so "Hide codes on screen" has nothing to cover.
extends ColorRect

signal closed
signal go(role: String) # the button that goes on: "host" or "join" (local_game.gd)

const Lang := preload("res://lang.gd")
const Portal := preload("res://portal.gd")
const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")

var ifaces := func() -> Array: return IP.get_local_interfaces() # the screen's ifaces_of; the checks stand for other networks
var can_host := true # false on a screen with no way to host from here: a sentence says where to do it
var can_join := true
var refresh_s := 1.0
var role := "" # "" = the choice, "host", "join"

var _box: VBoxContainer
var _scroll: ScrollContainer
var _live: Label


func _ready() -> void:
	UITheme.ground(self, 0.96)
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var p := UI.page(720, 8)
	add_child(p[0])
	_box = p[1]
	_scroll = p[0].get_child(0)
	var timer := Timer.new()
	timer.wait_time = refresh_s
	timer.autostart = true
	timer.timeout.connect(refresh)
	add_child(timer)
	_show("")


## Back, one step: a player's steps give way to the choice, and the choice closes the page
func back() -> void:
	if role == "":
		closed.emit()
	else:
		_show("")


## The line about this device; the text is written only when it changes, so a screen reader says it once
func refresh() -> void:
	var net := Portal.virtual_name(ifaces.call())
	var text: String = Lang.t("This device: on %s") % net if net != "" else Lang.t("This device is on no virtual network yet")
	if _live.text != text:
		_live.text = text


func _show(which: String) -> void:
	var from := role
	role = which
	for c in _box.get_children():
		_box.remove_child(c)
		c.queue_free()
	var head := UI.button(Lang.t("Back"), back)
	head.name = "homes_back"
	_box.add_child(UI.sub_header(head, UI.label(Lang.t("How to play from two homes"), "TitleLabel")))
	_live = _text("", "RowTitleLabel") # a status line, not one more title under the title
	_live.name = "homes_live"
	_live.accessibility_live = AccessibilityServer.LIVE_POLITE
	refresh()
	var first: Button
	if which == "":
		_text(Lang.t("A virtual network is a program that makes two devices in different places behave as if they were on the same network. The app does not include one and does not set it up: you choose it, and other people make it, with their own terms and prices."))
		_text(Lang.t("A VPN made to hide your address does not work for this: you need a program that joins your two devices."), "DimLabel")
		var host := _button(Lang.t("I host"), "homes_host", func(): _show("host"), "primary")
		var join := _button(Lang.t("I join"), "homes_join", func(): _show("join"), "primary")
		first = join if from == "join" else host
	else:
		_text(Lang.t("I host") if which == "host" else Lang.t("I join"), "HeadingLabel")
		# above the steps (as Start the game is): a pad that cannot move on scrolls the text under it (main.gd)
		if which == "host" and can_host:
			first = _button(Lang.t("Go to hosting"), "homes_go", func(): go.emit("host"), "primary")
		elif which == "join" and can_join:
			first = _button(Lang.t("Type the host's address"), "homes_go", func(): go.emit("join"), "primary")
		else:
			_text(Lang.t("To host, leave this page, then create the game or choose Continue on one already started.") if which == "host"
				else Lang.t("To join, leave this page and choose Join with a code."))
		var steps := _host_steps() if which == "host" else _join_steps()
		for i in steps.size():
			_text("%d. %s" % [i + 1, "\n".join(PackedStringArray(steps[i]))])
		_text(Lang.t("Only let people you trust into your virtual network."), "DimLabel")
		_text(Lang.t("If it does not connect"), "HeadingLabel")
		for fault in _faults():
			_text(fault)
	_text(Lang.t("Experimental: connection tested on Linux with Tailscale, WireGuard and Hamachi, not yet with a phone, on Windows or with other programs."), "DimLabel")
	_focus_on.call_deferred((first if first != null else head).get_instance_id())
	_scroll_to_focus()


func _focus_on(id: int) -> void:
	var b := instance_from_id(id) as Control
	if b != null and b.is_visible_in_tree(): # another side may have been opened since
		b.grab_focus()


# Every side starts from its top. The focus is given before the wrapped texts have their height: it is brought into view after the layout
func _scroll_to_focus() -> void:
	_scroll.scroll_vertical = 0
	for i in 2:
		await get_tree().process_frame
		if not is_inside_tree(): # closed meanwhile
			return
	_scroll.scroll_vertical = 0 # the scroll followed the focus while the texts were at their tallest: the title and Back went out
	var held := get_viewport().gui_get_focus_owner()
	if held != null and _box.is_ancestor_of(held):
		_scroll.ensure_control_visible(held)


func _text(text: String, variation := "") -> Label:
	var l := UI.label(text, variation)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_box.add_child(l)
	return l


func _button(text: String, id: String, on_press: Callable, kind: String) -> Button:
	var b := UI.button(text, on_press, kind)
	b.name = id
	b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_box.add_child(b)
	return b


func _install() -> String:
	return Lang.t("Install the same program on both devices: Tailscale, ZeroTier, Radmin VPN (Windows only), Hamachi (Windows and Linux) or WireGuard (only if you already know it). Any other works if it gives each device an IPv4 address the other can reach.")


func _connected() -> String:
	return Lang.t("Check that the program shows the other device as connected. On a phone, turn off any other VPN: Android keeps only one on at a time.")


# One array per numbered step, one string per line of it
func _host_steps() -> Array:
	return [
		[_install()],
		[Lang.t("Put both devices in one network. It depends on the program:"),
			Lang.t("Tailscale: on its website, open Machines, then the menu of your device, Share, and send the link to your partner. Whoever shares their device hosts."),
			Lang.t("ZeroTier: create a network on its website and send its network ID. Both devices join that ID, and you authorise them on the website."),
			Lang.t("Radmin VPN or Hamachi: create a network in the program. Your partner joins it with its name or ID and the password."),
			Lang.t("WireGuard: write the configuration of both devices yourselves.")],
		[_connected()],
		[Lang.t("Turn the virtual network on and create the game, or choose Continue on one already started. If the screen asks where your partner is, pick Virtual network.")],
		[Lang.t("Send your partner the address and the code your screen shows. Where it offers Copy address and code, one message carries both.")],
	]


func _join_steps() -> Array:
	return [
		[_install()],
		[Lang.t("Join your partner's network. It depends on the program:"),
			Lang.t("Tailscale: your partner shares their device and sends you the link. Open it and accept it with an account of your own."),
			Lang.t("ZeroTier: join the network ID your partner sends. Your partner authorises your device on the website."),
			Lang.t("Radmin VPN or Hamachi: join the network your partner creates, with its name or ID and the password."),
			Lang.t("WireGuard: write the configuration of both devices yourselves.")],
		[_connected()],
		[Lang.t("Turn the virtual network on and ask your partner for the address and the code.")],
		[Lang.t("Choose Join with a code, paste what your partner sent in the code field and choose Join. To type them instead, choose Playing from another home?")],
	]


func _faults() -> Array:
	return [
		Lang.t("Both devices must be in the same network: check its name in the program on each one."),
		Lang.t("The program must be switched on, on both devices."),
		Lang.t("With Tailscale, the host has to share the device: on its website, open Machines, then the device's menu, Share."),
		Lang.t("If Windows asks about the firewall on the host's PC, press Allow access. If it still does not connect, search Windows for \"Allow an app through Windows Firewall\" and tick Tetherwalk under both Private and Public."),
	]
