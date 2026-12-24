# SPDX-License-Identifier: GPL-3.0-or-later

## The Settings row of the phone pad and its QR screen. The explanation sits behind the ⓘ button (no inline text); strings are
## literal Lang.t calls so lang.mjs finds them. It only talks to PhoneControl.instance. Mounting: the Settings page calls
## PhoneRow.build(box, seat, redraw) (docs/settings.md).
extends RefCounted

const CodeCover := preload("res://code_cover.gd")
const UI := preload("res://ui.gd")
const BetaScope := preload("res://beta_scope.gd")
const Lang := preload("res://lang.gd")
const QR := preload("res://qr.gd")
const Seats := preload("res://seats.gd")
const TwoPlayers := preload("res://two_players.gd")
const PhoneSeatScript := preload("res://phone_seat.gd")

# Main.gd registers, per seat, what "Add a phone player" does (a Callable returning "" or why not) and the seat's phone_seat.gd node
static var add_openers := {}
static var seat_nodes := {}


## box: the page's container; seat: this window's seat; redraw: Callable that rebuilds the page
static func build(box: VBoxContainer, seat: int, redraw: Callable) -> void:
	var c: Node = preload("res://phone_control.gd").instance
	var head := HBoxContainer.new()
	head.name = "PhoneHead"
	var title := UI.label(Lang.t("Phone as controller"), "HeadingLabel")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	head.add_child(UI.info_button(Lang.t("Phone as controller"), Lang.t("Use your phone as this game's pad over the same home Wi-Fi. Scan the QR with the phone's camera, or open the link. Only one phone per seat; it works only on your own network.")))
	box.add_child(head)
	if c == null:
		box.add_child(UI.label(Lang.t("The phone pad is not available here."), "DimLabel"))
		return
	var s = c.server(seat)
	var status := UI.label("", "DimLabel")
	var cover := CodeCover.new()
	status.set_meta("cover", cover) # the line holds it
	cover.text(status, func(k: RefCounted) -> String: return status_text(s, k))
	cover.watch(status)
	status.name = "PhoneStatus"
	box.add_child(status)
	var row := HFlowContainer.new() # wraps: the buttons must not widen the settings page on a narrow screen
	row.name = "PhoneButtons"
	if s.connected():
		row.add_child(UI.button(Lang.t("Disconnect phone"), func():
			s.disconnect_phone()
			redraw.call(), "danger"))
	else:
		var open := UI.button(Lang.t("Connect a phone"), func():
			var err: int = c.open(seat)
			if err == OK:
				show_qr(s)
			else:
				UI.choice(Lang.t("Phone as controller"), no_network_text(err), [{"text": Lang.t("OK"), "kind": "primary", "cancel": true}], {"name": "phone_error"})
			redraw.call(), "primary")
		open.name = "PhoneConnect"
		row.add_child(open)
	if s.running() and not s.connected():
		row.add_child(UI.button(Lang.t("Turn off"), func():
			if seat_nodes.has(seat) and is_instance_valid(seat_nodes[seat]):
				seat_nodes[seat].turn_off()
			else:
				c.close(seat)
			redraw.call()))
	if add_openers.has(seat) and not s.running():
		var add := UI.button(Lang.t("Add a phone player"), func():
			notice(add_openers[seat].call())
			redraw.call())
		add.name = "PhoneAdd"
		row.add_child(add)
	if seat_nodes.has(seat) and is_instance_valid(seat_nodes[seat]) and s.running() and seat_nodes[seat].state() != "off":
		var q := UI.button(Lang.t("Remove phone player"), func():
			seat_nodes[seat].quit_player()
			redraw.call())
		q.name = "PhoneQuit"
		row.add_child(q)
	var shell: Control = TwoPlayers.active # another seat's phone still to come or lost: its view is hidden, so this page can remove it
	if shell != null and is_instance_valid(shell) and seat_nodes.has(seat) and is_instance_valid(seat_nodes[seat]):
		var i: int = shell.waiting_phone_seat(seat_nodes[seat].main)
		if i >= 0:
			var away: Node = shell.mains[i].phone_seat
			var rm := UI.button(Lang.t("Remove phone player"), func():
				away.quit_player()
				redraw.call())
			rm.name = "PhoneQuitOther"
			row.add_child(rm)
	if s.connected() or s.running(): # the line above names an address
		row.add_child(cover.button())
	box.add_child(row)


## Why "Add a phone player" did not start, as a notice ("" and "no_network" say nothing: the first started, the second showed its own)
static func notice(why: Variant) -> void:
	if why == null or str(why) in ["", "no_network"]:
		return
	var text: String = Lang.t("This version cannot add a player here.") if str(why) == "unsupported" else PhoneSeatScript.note_text(str(why))
	UI.choice(Lang.t("Phone as controller"), text, [{"text": Lang.t("OK"), "kind": "primary", "cancel": true}], {"name": "phone_notice"})


## The Settings row "Add a third player" (a pad), next to the phone row. Same card as option_row.gd: label, info button, a full-width
## button, one reason line when it cannot be pressed. redraw rebuilds the page.
static func build_third(box: VBoxContainer, redraw: Callable) -> void:
	var shell: Control = TwoPlayers.active
	if not Seats.supported():
		return
	var card := VBoxContainer.new()
	card.name = "opt_third_player"
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_theme_constant_override("separation", 4)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	card.add_child(top)
	var title := UI.label(Lang.t("Add a third player"))
	title.name = "label_third_player"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(title)
	var info := UI.info_button(Lang.t("Add a third player"), Lang.t("A third player joins this window with their own controller, settings and saves. It works once two players share the window (Two players in one window above). To play the third seat from a phone, use Add a phone player."))
	info.name = "info_third_player"
	info.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	top.add_child(info)
	if BetaScope.three_players_offered(): # offered, marked Experimental (beta_scope.gd)
		var tag := UI.experimental_tag(Lang.t("Three players are experimental in this alpha. A third player joins the same window with their own controller or phone, but it has not been checked in a long real game yet, so expect rough edges and keep a backup of your saves."))
		tag.name = "three_players_experimental"
		card.add_child(tag)
	var reason := ""
	if shell == null or not is_instance_valid(shell):
		reason = Lang.t("Start two players in one window first.")
	elif shell.mains.size() >= TwoPlayers.MAX_SEATS:
		reason = Lang.t("Three players are already in.")
	elif shell.room_started():
		reason = Lang.t("Add the third player before Play together: the room is made for the players already in.")
	var add := UI.button(Lang.t("Add a third player"), func():
		var why: String = shell.add_third_seat()
		if why != "":
			UI.choice(Lang.t("Add a third player"), Lang.t("Three players are already in.") if why == "full" else Lang.t("Add the third player before Play together: the room is made for the players already in.") if why == "started" else Lang.t("A third player's window could not start."), [{"text": Lang.t("OK"), "kind": "primary", "cancel": true}], {"name": "third_notice"})
		redraw.call())
	add.name = "ThirdAdd"
	add.disabled = reason != ""
	add.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_child(add)
	if reason != "":
		var r := UI.label(reason)
		r.name = "reason_third_player"
		card.add_child(r)
	box.add_child(card)


static func status_text(s, cover: RefCounted) -> String:
	if s.connected():
		return Lang.t("Phone connected (%s)") % cover.mask(s.phone_from())
	if s.running():
		return Lang.t("Waiting for the phone on %s") % cover.mask("%s:%d" % [s.ip, s.port])
	return Lang.t("Off")


static func no_network_text(err: int) -> String:
	if err == ERR_UNAVAILABLE:
		return Lang.t("This computer has no home network address. Connect it to your Wi-Fi or a cable and try again.")
	return Lang.t("The phone server could not start: another program may be using its port.")


## The QR screen: the QR of the link, the link itself and the 4-character code for a phone that cannot scan. Closing it leaves the server on.
static func show_qr(s, over: Node = null) -> Control:
	var opts := {"name": "phone_qr", "content": qr_content(s)}
	if over != null:
		opts["owner"] = over # The screen of the seat that asked (a shell hosts several)
	return UI.choice(Lang.t("Connect a phone"), Lang.t("Scan this with the phone's camera."), [{"text": Lang.t("Close"), "kind": "primary", "cancel": true}], opts)


## What the QR screen holds (apart so a check can build it without a window)
static func qr_content(s) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.name = "PhoneQr"
	var tex := QR.texture(s.link(), 6)
	if tex != null:
		var tr := TextureRect.new()
		tr.name = "PhoneQrImage"
		tr.texture = tex
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		tr.custom_minimum_size = Vector2(tex.get_size())
		tr.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		box.add_child(tr)
	var cover := CodeCover.new()
	box.set_meta("cover", cover) # the dialog holds it
	if tex != null:
		cover.qr(box.get_node("PhoneQrImage"))
	var url := UI.label("", "DimLabel")
	var link: String = s.plain_link()
	cover.text(url, func(c: RefCounted) -> String: return c.mask(link))
	url.name = "PhoneUrl"
	box.add_child(url)
	var code := UI.label("", "HeadingLabel")
	var digits: String = s.code
	cover.text(code, func(c: RefCounted) -> String: return Lang.t("Code: %s") % c.mask(digits))
	code.name = "PhoneCode"
	box.add_child(code)
	box.add_child(cover.button())
	return box
