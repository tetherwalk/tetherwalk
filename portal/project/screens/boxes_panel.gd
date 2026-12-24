# SPDX-License-Identifier: GPL-3.0-or-later

# The boxes over the game picture: the invitation, notice and partner indicator, the streamer panel and the extras box.
# It sizes, styles and places them around the picture and each other, and opens the overlay editor.
# A RefCounted controller owned by main.gd (the `*_ctl` members): `shell` is the main Control, and the state it works on is
# read and written as `shell.<member>`.

extends RefCounted

const Alerts := preload("res://alerts.gd")
const ExtrasOverlay := preload("res://extras_overlay.gd")
const GameLayout := preload("res://game_layout.gd")
const Lang := preload("res://lang.gd")
const NoticeFilter := preload("res://notice_filter.gd")
const OverlayEditor := preload("res://overlay_editor.gd")
const OverlayPrefs := preload("res://overlay_prefs.gd")
const OverlayStyle := preload("res://overlay_style.gd")
const SafeFrame := preload("res://safe_frame.gd")
const UIScale := preload("res://ui_scale.gd")

var shell # main.gd: owns this controller and holds the state it works on
var layouts := 0 # how many times the boxes were laid out (the checks count it)
var _laid: Array = [] # the last layout: what fed it, the rects it found and the rects it left
var _settled := false # it came out as the one before it: the next frame that finds the same is skipped
var _band_left := false # what that layout decided about the two boxes it may make wait
var _hint_left := false


func _init(main) -> void:
	shell = main


# The invitation, the notice and the partner indicator, each in the place and the look the player chose (overlay_prefs.gd), under
# whatever already sits at the top (the menu handle, the status band when it shows, the request count) and clear of the touch keys.
# Boxes of one place stack. Hidden while a panel covers the game (the notice stays, as before). Also: the status band shows only
# while the menu is open unless the player turned it on, and the timers of "hides after N seconds". Then the streamer panel, under them.
func _update_partner(covered: bool) -> void:
	_update_boxes(covered)
	_place_stream_panel(covered)

func _update_boxes(covered: bool) -> void:
	var p = shell.overlay_prefs
	var now := Time.get_ticks_msec()
	shell.hud.visible = (p.value("show_band") and not shell.solo_quiet) or shell.menu.visible
	if shell.game_ctl._strip_used() != shell._strip_was: # the band or the indicator was turned on or off: the picture takes the room that frees
		shell.game_ctl._place_screen()
	var i: Variant = shell.status.get("invite")
	var text := ""
	if i is Dictionary and i.get("out") == true:
		text = NoticeFilter.clean(i["text"] if i.get("text") is String else Lang.t("Waiting for %s...") % i.get("who", Lang.t("your partner")))
	elif not shell.flow_ctl._invite_asked().is_empty():
		text = shell.flow_ctl._invite_text(i)
	var key := ("out:" if i is Dictionary and i.get("out") == true else "ask:") + text
	if key != shell.invite_key: # another question, or none: the count of seconds and a tap start again
		shell.invite_key = key
		shell.invite_since = now
		shell.invite_tapped = false
	var secs: int = p.value("invite_secs")
	if i is Dictionary and i.get("out") != true and i.get("text") is String: # the partner's game is stopped until this answer
		shell.invite_tapped = false
	shell.invite_box.visible = text != "" and not covered and not shell.invite_tapped and (secs == 0 or now - shell.invite_since < secs * 1000)
	shell.partner_hint.show_hint(null if covered or not p.value("show_hint") else shell.status.get("hint"), shell.partner_prefs.value("arrow"), shell.partner_prefs.value("zone"))
	if shell.partner_hint.visible:
		if not shell.hint_was:
			shell.hint_was = true
			shell.hint_since = now
		var hint_secs: int = p.value("hint_secs")
		if hint_secs > 0 and now - shell.hint_since >= hint_secs * 1000:
			shell.partner_hint.hide()
	else:
		shell.hint_was = false
	shell.extras_box.visible = shell.extras_shown and not covered
	if not (shell.notice.visible or shell.invite_box.visible or shell.partner_hint.visible or shell.extras_box.visible):
		_settled = false
		return
	# This runs every frame and the layout below is costly: it is skipped while nothing that feeds it has changed
	var view: Vector2 = shell.get_viewport_rect().size
	var hint_on: bool = shell.partner_hint.visible
	var band_on: bool = shell.hud.visible
	var feeds := _layout_feeds(view, i, text, hint_on, band_on)
	var before := _box_rects()
	if _settled and feeds == _laid[0] and before == _laid[1]:
		shell.hud.visible = _band_left
		shell.partner_hint.visible = _hint_left
		return
	_layout_boxes(p, view, i, text, hint_on, band_on)
	var result := [feeds, before, _box_rects()]
	_settled = result == _laid # a first layout after a change runs once more: some sizes settle a frame late
	_laid = result
	_band_left = shell.hud.visible
	_hint_left = shell.partner_hint.visible

# Everything outside the boxes' own rects that the layout reads. A new input of _layout_boxes belongs here too.
func _layout_feeds(view: Vector2, i: Variant, text: String, hint_on: bool, band_on: bool) -> Array:
	var p = shell.overlay_prefs
	var feeds: Array = [view, SafeFrame.rect(view), shell.screen.position, shell.screen.size, Lang.code, p.values.duplicate(), p.custom.duplicate(true),
		shell.notice.visible, shell.notice.label.text, shell.invite_box.visible, text, i.get("out") if i is Dictionary else null,
		hint_on, shell.partner_hint.label.text, shell.partner_hint.arrow.visible,
		shell.extras_box.visible, shell.extras_box.last_lines, shell.extras_box.last_partner, band_on, shell.menu.visible]
	var pad = shell.pad
	if pad != null:
		feeds.append_array([pad.visible, pad.size, pad.picture, pad.follow_picture, pad.keys_top(), pad.status_rect(), pad.overlapping(),
			shell.touch_prefs.value("menu_handle")])
		for k: Control in pad.controls.values():
			feeds.append_array([k.visible, k.get_global_rect()])
	for c: Control in [shell.hud if pad != null else null, shell.menu_badge]:
		if c != null:
			feeds.append_array([c == shell.hud or c.visible, c.get_global_position(), c.size, c.get_combined_minimum_size()])
	return feeds

# The smallest the text of a long notice gets before it is allowed to cover something
const NOTICE_MIN_PX := 12

func _box_rects() -> Array:
	var rects: Array = []
	for n: Control in [shell.notice, shell.invite_box, shell.partner_hint, shell.extras_box]:
		rects.append_array([n.position, n.size, n.get_combined_minimum_size()])
	return rects

func _layout_boxes(p: OverlayPrefs, view: Vector2, i: Variant, text: String, hint_on: bool, band_on: bool) -> void:
	layouts += 1
	var pic := _picture_rect()
	var safe := SafeFrame.rect(view) # the same rectangle as the keys
	var raw_pic := pic
	pic = GameLayout.overlay_room(view, safe, pic, shell.pad.keys_top() if shell.pad != null else 0.0, shell.pad != null) # upright: between the picture and the keys
	var in_strip := pic != raw_pic # the story panel is compact and in a corner when it sits over the picture
	var top := _overlay_top(pic)
	var cursors := {"top": top, "corner": top}
	var blockers := _overlay_blockers()
	var f = p.factor()
	var cap := minf(pic.size.x - 16.0, safe.size.x) # never wider than the room the phone leaves
	if shell.pad != null and shell.pad.visible and shell.pad.overlapping(): # sideways on 16:9 the keys float over the picture's sides: the boxes
		var lo := safe.position.x # stay in the column between the two rows of keys, so they stack without covering a key or each other
		var hi := safe.end.x
		var mid = view.x / 2.0
		for k: Control in shell.pad.controls.values():
			if k.visible:
				var r := k.get_global_rect()
				if r.get_center().x < mid:
					lo = maxf(lo, r.end.x)
				else:
					hi = minf(hi, r.position.x)
		var room := minf(mid - lo, hi - mid) * 2.0 - 2.0 * OverlayStyle.GAP # centred on the picture, as OverlayStyle.place puts them
		if room >= 200.0:
			cap = minf(cap, room)
	var order = [[shell.notice, "notice"], [shell.invite_box, "invite"], [shell.partner_hint, "hint"], [shell.extras_box, "hint"]]
	# NIGHT-avisos: the layout is tried twice. The first try keeps every box (fewer notice lines, the buttons side by side, then the notice
	# floats over the picture, clear of the boxes). If the boxes still overlap, the second try lets the partner indicator wait and the
	# invitation's question give lines back while the notice is up, so that nothing overlaps at the largest sizes.
	var room_y := minf(pic.end.y, safe.end.y) - top # boxes are clamped inside the safe frame, so the room ends there too (the picture may reach past it)
	var base_blockers := blockers
	var base_cursors := cursors
	for attempt in 3:
		var squeeze := attempt >= 1
		var band_waits := attempt == 2 # the third try lets the status band wait too (a 360-wide phone at the largest size)
		shell.hud.visible = band_on and not band_waits
		blockers = base_blockers.duplicate()
		cursors = base_cursors.duplicate()
		room_y = minf(pic.end.y, safe.end.y) - top
		if band_waits:
			top = _overlay_top(pic)
			blockers = _overlay_blockers()
			cursors = {"top": top, "corner": top}
			room_y = minf(pic.end.y, safe.end.y) - top
		shell.partner_hint.visible = hint_on
		# Pass 1: every box takes the size it needs. A notice is capped so that what stays on screen (the invitation, the indicator)
		# keeps its room in the strip: fewer lines with an ellipsis first, then the invitation's buttons side by side, then
		# (second try) the indicator waits and the invitation loses lines, else the notice floats over the picture.
		var floating := false
		var side_buttons := false
		var cap_lines := -1
		var stage := 0
		var hint_squeezed := false
		var invite_room := room_y # the height the invitation may take: less once a notice needs its line too
		shell.notice.label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		for _pass in 7:
			shell.partner_hint.visible = shell.partner_hint.visible and not hint_squeezed
			for it in order:
				_size_overlay(it, p, cap, f, view, i, text, pic, in_strip, side_buttons, cap_lines, invite_room)
			var need := 0.0
			for it in order:
				var n: Control = it[0]
				if n.visible and not (n == shell.notice and floating):
					need += n.size.y + OverlayStyle.GAP
			if need <= room_y or not shell.notice.visible or floating:
				break
			var others = need - (shell.notice.size.y + OverlayStyle.GAP)
			var lh = float(shell.notice.label.get_line_height()) # the pitch of a line is a bit more than the font's height (the label's own spacing): measure it
			var shown = shell.notice.label.get_visible_line_count()
			if shown > 0 and shell.notice.label.custom_minimum_size.y > 0.0:
				lh = maxf(lh, shell.notice.label.custom_minimum_size.y / float(shown))
			var chrome = shell.notice.size.y - shell.notice.label.custom_minimum_size.y
			var lines := int(floorf((room_y - others - OverlayStyle.GAP - chrome) / lh))
			if stage == 0 and lines >= 1:
				cap_lines = lines
				stage = 1
			elif stage <= 1:
				side_buttons = true
				cap_lines = maxi(lines, 1)
				stage = 2
			elif squeeze and stage == 2: # still no room: the partner indicator waits while the notice is up (it is back as soon as the notice goes)
				hint_squeezed = true
				stage = 3
			elif squeeze and stage == 3: # the notice keeps at least its first line, so the invitation's question gives lines back (the buttons stay)
				cap_lines = maxi(lines, 1)
				var rest = others - (shell.invite_box.size.y + OverlayStyle.GAP if shell.invite_box.visible else 0.0)
				invite_room = room_y - rest - (chrome + lh) - 2.0 * OverlayStyle.GAP
				stage = 4
			else:
				floating = true
				cap_lines = 4
		for it in order:
			var node: Control = it[0]
			if not node.visible or (node == shell.notice and floating): # a floating notice goes last, in what the others leave free
				continue
			var pl = p.place(it[1])
			if node == shell.extras_box:
				pl.slot = GameLayout.extras_slot(pl.slot, in_strip)
			var at := OverlayStyle.place(pl.slot, node.size, pic, safe, cursors, Vector2(pl.x, pl.y))
			if pl.slot != "custom":
				at = OverlayStyle.clear_of(Rect2(at, node.size), blockers, safe, pl.slot == "bottom")
			node.position = at
			blockers.append(Rect2(at, node.size)) # the next box clears this one too: two boxes never sit on each other (AUD-FIX)
		if floating and shell.notice.visible:
			for lines_try in [4, 2, 1]: # as many lines as the free room of the picture takes
				_size_overlay([shell.notice, "notice"], p, cap, f, view, i, text, pic, in_strip, side_buttons, lines_try, invite_room)
				var centre = (raw_pic.get_center() - shell.notice.size / 2.0).clamp(safe.position, (safe.end - shell.notice.size).max(safe.position))
				shell.notice.position = OverlayStyle.clear_of(Rect2(centre, shell.notice.size), blockers, safe, true)
				if not _overlaps_any(Rect2(shell.notice.position, shell.notice.size), blockers):
					break
			blockers.append(Rect2(shell.notice.position, shell.notice.size))
		if attempt == 2 or not shell.notice.visible:
			break
		var shown_boxes: Array[Rect2] = []
		for it in order:
			var n2: Control = it[0]
			if n2.visible and p.place(it[1]).slot != "custom": # a spot the player chose himself is his to overlap
				shown_boxes.append(Rect2(n2.position, n2.size))
		var clean := true
		for a in shown_boxes.size():
			for b in range(a + 1, shown_boxes.size()):
				clean = clean and not shown_boxes[a].intersects(shown_boxes[b])
			for c: Control in [shell.hud if shell.pad != null else null, shell.menu_badge]: # the status band and the Menu handle count too
				if c != null and c.visible:
					clean = clean and not shown_boxes[a].intersects(c.get_global_rect())
		if clean or (attempt == 1 and not (shell.pad != null and band_on and not shell.menu.visible)): # nothing left to give back
			break
	_whole_notice(p, cap, safe, raw_pic)

# A notice is read whole and leaves the game's text box and battle menu (the bottom 48 of the picture's 160 lines) free: when the
# layout above cut it or laid it over them, it goes to the very top, over the picture, at the full width there is, and its text steps
# down from the chosen size only as far as it has to. A spot the player chose himself keeps its place.
func _whole_notice(p: OverlayPrefs, cap: float, safe: Rect2, picture: Rect2) -> void:
	if not shell.notice.visible:
		return
	var l: Label = shell.notice.label
	var slot: String = p.place("notice").slot
	var game_top := picture.position.y + picture.size.y * 112.0 / 160.0
	var cut := l.get_visible_line_count() < l.get_line_count()
	var clear: bool = shell.notice.position.y + shell.notice.size.y <= game_top + 0.5 or shell.notice.position.y >= picture.end.y - 0.5 # above it, or under the picture (upright)
	if not cut and (slot == "custom" or slot == "bottom" or clear):
		return
	var blockers := _overlay_blockers()
	var others := blockers.duplicate()
	for n: Control in [shell.invite_box, shell.partner_hint, shell.extras_box]:
		if n.visible:
			others.append(Rect2(n.position, n.size))
	var room := safe.size.x if cap >= picture.size.x - 16.5 else cap # up here nothing narrows it but the keys (sideways on 16:9)
	l.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	for px in range(p.font_px(), NOTICE_MIN_PX - 1, -2):
		OverlayStyle.font_size(l, px)
		if px < p.font_px(): # the padding follows the text down: at the larger sizes it takes the width the words need
			var sb := OverlayStyle.panel_box(p)
			for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
				sb.set_content_margin(side, sb.get_content_margin(side) * px / p.font_px())
			shell.notice.add_theme_stylebox_override("panel", sb)
			shell.notice.set_meta("stepped", true)
		var chrome: float = shell.notice.get_theme_stylebox("panel").get_minimum_size().x
		var wide := l.get_theme_font("font").get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x + OverlayStyle.PX
		l.custom_minimum_size.x = minf(wide, room - chrome)
		_fix_lines(l, -1)
		shell.notice.reset_size()
		var size: Vector2 = shell.notice.size
		var top := safe.position.y
		var at := Vector2(picture.get_center().x - size.x / 2.0, top)
		if slot == "custom":
			at = shell.notice.position
		# clear of the other boxes and of the keys; on a spot the player chose, of the keys alone when it must
		for around: Array in ([others, blockers] if slot == "custom" else [others]):
			for y: float in ([at.y] if slot == "custom" else [at.y, picture.end.y]): # at the top, else under the picture (upright)
				var spot := OverlayStyle.clear_of(Rect2(Vector2(at.x, y), size), around, safe, false)
				var r := Rect2(spot, size)
				if (slot == "custom" or r.end.y <= game_top or r.position.y >= picture.end.y - 0.5) and not _overlaps_any(r, around):
					shell.notice.position = spot
					return
		# no size is whole clear of the boxes: two boxes never sit on each other, so it gives lines back and takes the room there
	# is, at the smallest text
	for lines in [4, 3, 2, 1]:
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_fix_lines(l, lines)
		shell.notice.reset_size()
		var size: Vector2 = shell.notice.size
		for y: float in [safe.position.y, picture.end.y]:
			var spot := OverlayStyle.clear_of(Rect2(Vector2(picture.get_center().x - size.x / 2.0, y), size), others, safe, false)
			shell.notice.position = spot
			if not _overlaps_any(Rect2(spot, size), others):
				return

# the streamer panel's place, once the boxes took theirs (they keep it: the panel goes under them, and is drawn under them). Upright
# with the keys it lies at the bottom of the strip between the picture and the keys, under the invitation, the partner indicator and the
# extras box, in the full form when it fits (compact otherwise); when a controller hides the keys their room is the panel's too.
# Sideways, or with no strip, it is the compact card in the top-right corner of the picture, under the boxes already there. It never
# changes the picture. A notice comes and goes: it is drawn over the panel instead of moving it.
func _place_stream_panel(covered: bool) -> void:
	if shell.stream_panel == null or not is_instance_valid(shell.stream_panel):
		return
	shell.stream_panel.visible = shell.stream_shown and shell.stream_prefs.value("on") and not covered
	if not shell.stream_panel.visible:
		return
	var view = shell.get_viewport_rect().size
	var safe := SafeFrame.rect(view)
	var pic := _picture_rect()
	var g := OverlayStyle.GAP
	var keys_top = shell.pad.keys_top() if shell.pad != null else 0.0
	var room = GameLayout.overlay_room(view, safe, pic, keys_top, shell.pad != null)
	var boxes: Array[Rect2] = []
	for n: Control in [shell.invite_box, shell.partner_hint, shell.extras_box]:
		if n != null and n.visible:
			boxes.append(Rect2(n.position, n.size))
	if room != pic: # upright: the strip under the picture
		var bottom = (keys_top if shell.pad.visible else safe.end.y) - g
		var top = room.position.y + g
		for b in boxes:
			if b.position.y >= room.position.y - 1.0 and b.end.y <= bottom:
				top = maxf(top, b.end.y + g)
		var width := minf(room.size.x - 16.0, safe.size.x)
		for compact: bool in ([false, true] if shell.stream_prefs.value("form") == "full" else [true]):
			if shell.stream_panel.fit(compact, width, bottom - top):
				shell.stream_panel.position = Vector2(room.get_center().x - shell.stream_panel.size.x / 2.0, maxf(top, bottom - shell.stream_panel.size.y))
				return
		# the boxes left no room for it in the strip: the picture's corner, as the sideways layout (never over a box, never on the keys)
	shell.stream_panel.fit(true, minf(pic.size.x * 0.5, safe.size.x), pic.size.y * 0.5)
	var r = Rect2(Vector2(pic.end.x - shell.stream_panel.size.x - g, _overlay_top(pic)), shell.stream_panel.size)
	boxes.sort_custom(func(a: Rect2, b: Rect2): return a.position.y < b.position.y)
	for b in boxes: # under the boxes of this corner (the extras card, a box the player put there)
		if b.intersects(r):
			r.position.y = b.end.y + g
	# clear of the keys and of the boxes alike: a step away from a key never puts it back on the extras card
	r.position = OverlayStyle.clear_of(r, _overlay_blockers() + boxes, safe, false)
	var most = (pic.end - r.size).max(pic.position) # whatever the keys did, it stays on the picture
	shell.stream_panel.position = r.position.clamp(pic.position, most)

# Where the boxes start (below the status band and the Menu handle) and what they must keep clear of (the keys, the band, the handle)
func _overlay_top(pic: Rect2) -> float:
	var top := pic.position.y
	if shell.pad != null and shell.touch_prefs.value("menu_handle") != "off":
		top = maxf(top, shell.pad.status_rect().position.y) # the menu handle sits above this line
	for c in [shell.hud if shell.pad != null else null, shell.menu_badge]:
		if c != null and c.visible:
			top = maxf(top, c.get_global_position().y + maxf(c.size.y, c.get_combined_minimum_size().y)) # its size may lag a restyle by a frame (the largest overlay size)
	return top + OverlayStyle.GAP

func _overlay_blockers() -> Array:
	var blockers: Array = []
	if shell.pad != null and shell.pad.visible:
		for k: Control in shell.pad.controls.values():
			blockers.append(k.get_global_rect())
		if shell.touch_prefs.value("menu_handle") != "off": # also while it is faded out: a touch brings it back
			blockers.append(shell.pad.handle_rect())
	for c in [shell.hud if shell.pad != null else null, shell.menu_badge]: # a box pushed clear of another never lands on the status band (16:9 sideways, long notice)
		if c != null and c.visible:
			blockers.append(Rect2(c.get_global_position(), Vector2(c.size.x, maxf(c.size.y, c.get_combined_minimum_size().y))))
	return blockers

func _overlaps_any(r: Rect2, others: Array) -> bool:
	for o: Rect2 in others:
		if r.intersects(o):
			return true
	return false

# Sets the height of a wrapped label to its lines now (at most `most` of them, -1 = all, the rest cut with an ellipsis): the box around
# it is then measured the same in the frame it is placed and in every later one.
func _fix_lines(l: Label, most: int) -> void:
	l.custom_minimum_size.y = 0.0
	l.max_lines_visible = most if most > 0 else -1
	if l.autowrap_mode != TextServer.AUTOWRAP_OFF and l.custom_minimum_size.x > 0.0:
		l.size = Vector2(l.custom_minimum_size.x, 0.0) # the wrap follows the width the label has: give it its final one now
	# an autowrapped Label that trims its overrun reports a minimum height of 1 (Godot lets it shrink), which left the notice
	# an empty bar: measure the lines with trimming off, then put the ellipsis back
	var trim := l.text_overrun_behavior
	l.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	l.custom_minimum_size.y = l.get_minimum_size().y
	l.text_overrun_behavior = trim
	l.reset_size()

# One overlay box takes the size its text needs (the first pass of _update_partner)
func _size_overlay(it: Array, p: OverlayPrefs, cap: float, f: float, view: Vector2, i: Variant, text: String, pic: Rect2, in_strip: bool, side_buttons: bool, cap_lines: int, room_y: float) -> void:
	var node: Control = it[0]
	if not node.visible:
		return
	var pl := p.place(it[1])
	if node == shell.extras_box:
		pl.slot = GameLayout.extras_slot(pl.slot, in_strip)
		shell.extras_box.set_compact(not in_strip)
	var compact: bool = pl.slot == "corner" # the top-right square: text wraps narrow
	if it[1] == "notice":
		OverlayStyle.font_size(shell.notice.label, p.font_px()) # _whole_notice may have stepped it down
		if shell.notice.has_meta("stepped"):
			shell.notice.remove_meta("stepped")
			OverlayStyle.skin_panel(shell.notice, p)
		var line = shell.notice.label.text.get_slice("\n", 0)
		shell.notice.label.custom_minimum_size.x = OverlayStyle.fit_width(shell.notice.label, line, p, 0.0, minf(cap, 240.0 * f if compact else cap) - 28.0 * f)
		_fix_lines(shell.notice.label, cap_lines) # an autowrapped label only learns its height a frame late: give it the lines it needs now
	elif it[1] == "invite":
		shell.invite_buttons.visible = i.get("out") == false
		if shell.invite_label.text != text:
			shell.invite_label.text = text
		var asked: bool = shell.invite_buttons.visible # the question wraps inside the picture; "Waiting for..." stays one short line
		shell.invite_label.autowrap_mode = TextServer.AUTOWRAP_WORD if asked else TextServer.AUTOWRAP_OFF
		shell.invite_label.custom_minimum_size.x = minf(cap - 28.0 * f, 220.0 * f if compact else 520.0 * f) if asked else 0.0
		shell.invite_buttons.vertical = UIScale.size_class(view).width == UIScale.COMPACT and not UIScale.size_class(view).short and not side_buttons # Go over Later on a phone upright (side by side when the strip is short)
		shell.invite_buttons.reset_size() # the buttons' own container too: its minimum size follows the new direction a frame late
		if asked: # the label spans the box: the buttons may make the box wider than the label asked for
			shell.invite_label.custom_minimum_size.x = maxf(shell.invite_label.custom_minimum_size.x, shell.invite_buttons.get_combined_minimum_size().x)
		_fix_lines(shell.invite_label, -1)
	elif node == shell.partner_hint:
		shell.partner_hint.fit_to(cap)
		shell.partner_hint.label.reset_size()
	node.reset_size()
	if node == shell.invite_box and side_buttons and node.size.x > cap + 1.0: # side by side only when the two buttons fit the room's width (a pixel of rounding does not count)
		shell.invite_buttons.vertical = true
		shell.invite_buttons.reset_size()
		node.reset_size()
	if node == shell.invite_box and shell.invite_label.autowrap_mode != TextServer.AUTOWRAP_OFF and node.size.x > cap: # same for the question's box
		shell.invite_label.custom_minimum_size.x -= node.size.x - cap
		_fix_lines(shell.invite_label, -1)
		node.reset_size()
	if node == shell.invite_box and node.size.y > room_y and shell.invite_buttons.visible: # a box taller than the room: the question loses lines (ellipsis), never the buttons
		var lh = float(shell.invite_label.get_line_height())
		var now = int(roundf(shell.invite_label.custom_minimum_size.y / lh))
		shell.invite_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_fix_lines(shell.invite_label, maxi(1, now - int(ceilf((node.size.y - room_y) / lh))))
		node.reset_size()
	if node == shell.invite_box: # reset_size left the row of buttons at its least width; a box that keeps its size would never stretch it again
		shell.invite_buttons.get_parent().queue_sort()
	if node == shell.notice and node.size.x > cap: # the box's own padding never pushes it wider than the room (a corner box at the largest size)
		shell.notice.label.custom_minimum_size.x -= node.size.x - cap
		_fix_lines(shell.notice.label, cap_lines)
		node.reset_size()

# Gives every overlay the player's look (style, colours, size, opacity)
func _restyle_overlays() -> void:
	var p = shell.overlay_prefs
	if shell.notice == null or shell.invite_box == null:
		return
	OverlayStyle.skin_panel(shell.notice, p)
	OverlayStyle.skin_label(shell.notice.label, p)
	OverlayStyle.skin_panel(shell.invite_box, p)
	OverlayStyle.skin_label(shell.invite_label, p)
	for b: Button in shell.invite_buttons.get_children():
		OverlayStyle.skin_button(b, p, b.text == Lang.t("Go"))
	shell.partner_hint.apply(p)
	if shell.extras_box != null:
		shell.extras_box.apply(p)
		_refresh_extras()
	if shell.stream_panel != null:
		shell.stream_panel.apply(p)
		_refresh_stream()
	for strip in [shell.hud, shell.menu_badge, shell.wait_dots]:
		if strip != null:
			OverlayStyle.skin_strip(strip, p)

# ---- the extras ------------------------------------------------------------------

func _partner_name() -> String:
	return Lang.t("Player 2") if shell.status.get("host", false) else Lang.t("Player 1")

# The progress bar and the partner's party HP, redrawn from the last status line
func _refresh_extras() -> void:
	if shell.extras_box == null or not is_instance_valid(shell.extras_box):
		return
	var x: Variant = shell.status.get("x")
	var peer: Variant = x.get("peer") if x is Dictionary else null
	var who := _partner_name()
	if peer is Dictionary and int(peer.get("s", -1)) >= 0: # a room of three: the numbers are this seat's
		who = shell.trio_room.name_of(int(peer.s))
	var l = ExtrasOverlay.lines(x, shell.extras_prefs.value("progress"), shell.extras_prefs.value("party_hp"), who)
	shell.extras_shown = shell.extras_box.show_lines(l, who)

# The Overlays page saved the [stream] section: read it back; the switch decides whether the game sends the snapshot (ObsControl)
func _stream_changed() -> void:
	shell.stream_prefs.load_from(shell.cfg)
	shell.obs_ctl.set_panel(shell.stream_prefs.value("on"))

# The streamer panel redrawn from the OBS feed (built only while the panel is on)
func _refresh_stream() -> void:
	if shell.stream_panel == null or not is_instance_valid(shell.stream_panel):
		return
	shell.stream_panel.set_look(shell.obs_ctl.prefs) # the OBS page's skin, palette and look make the panel's colours, box and font
	shell.stream_shown = shell.stream_prefs.value("on") and shell.stream_panel.show_feed(shell.obs_ctl.feed(), shell.obs_ctl.icons, shell.stream_prefs)

# Every status line: the box, then the alerts and the signal notice that line brings
func _extras_status(st: Dictionary) -> void:
	_refresh_extras()
	_refresh_stream()
	var inv = shell.flow_ctl._invite_asked()
	for ev: Dictionary in shell.extras_events.step(st, shell.extras_prefs, _partner_name(), shell.flow_ctl._invite_text(inv) if not inv.is_empty() else "", shell.trio_room.name_of):
		if ev.notice != "":
			shell.panels_ctl._notice(ev.notice)
		if ev.alert:
			Alerts.fire(shell, shell.extras_prefs.value("alerts"), ev.low)

# "Place the overlays": drag the boxes where you want them
func _open_overlay_editor() -> void:
	shell.overlay_editor = OverlayEditor.new()
	shell.overlay_editor.setup(shell.overlay_prefs, shell.cfg, shell.config_path)
	shell.overlay_editor.touch = shell.touch
	shell.overlay_editor.closed.connect(func():
		shell.overlay_editor.queue_free()
		shell.overlay_editor = null
		_restyle_overlays())
	shell.add_child(shell.overlay_editor)

# Where the 240x160 picture is on the screen (kept in proportion and centred)
func _picture_rect() -> Rect2:
	var k: float = min(shell.screen.size.x / 240.0, shell.screen.size.y / 160.0)
	var sz := Vector2(240, 160) * k
	return Rect2(shell.screen.position + (shell.screen.size - sz) / 2.0, sz)
