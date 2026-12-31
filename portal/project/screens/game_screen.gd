# SPDX-License-Identifier: GPL-3.0-or-later

# The game screen: builds the picture and the on-screen pad, places the picture, badge and HUD, and applies the video and
# audio settings that follow the game being on screen.
# A RefCounted controller owned by main.gd (the `*_ctl` members): `shell` is the main Control, and the state it works on is
# read and written as `shell.<member>`.

extends RefCounted

const AudioPrefs := preload("res://audio_prefs.gd")
const BattleLink := preload("res://battle_link.gd")
const BorderView := preload("res://border_view.gd")
const ExtrasOverlay := preload("res://extras_overlay.gd")
const GameLayout := preload("res://game_layout.gd")
const Gamepad := preload("res://gamepad.gd")
const Lang := preload("res://lang.gd")
const ShareSign := preload("res://share_sign.gd")
const OverlayNotice := preload("res://overlay_notice.gd")
const PartnerHint := preload("res://partner_hint.gd")
const PictureFilter := preload("res://picture_filter.gd")
const Portal := preload("res://portal.gd")
const SafeFrame := preload("res://safe_frame.gd")
const Seats := preload("res://seats.gd")
const SoundPrefs := preload("res://sound_prefs.gd")
const StreamPanel := preload("res://stream_panel.gd")
const TouchPad := preload("res://touch_pad.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")
const VideoPrefs := preload("res://video_prefs.gd")
const NoticeFilter := preload("res://notice_filter.gd")

var shell # main.gd: owns this controller and holds the state it works on
var border: Control = null # the library's border, behind the picture (border_view.gd)


func _init(main) -> void:
	shell = main


# ---- game screen ---------------------------------------------------------------------------------------------------

func _game_screen() -> void:
	shell.backdrop.set_active(false) # the game covers it, and the emulator needs the time
	shell.game = Control.new()
	shell.game.set_anchors_preset(Control.PRESET_FULL_RECT)
	shell.add_child(shell.game)
	border = BorderView.new() # first: everything else is drawn over it
	shell.game.add_child(border)
	shell.screen = TextureRect.new() # placed by _place_screen: a touch screen anchors it to the top safe edge (upright) or keeps the bands clear
	shell.screen.set_anchors_preset(Control.PRESET_TOP_LEFT)
	shell.screen.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shell.screen.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	shell.screen.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	shell.game.add_child(shell.screen)
	_apply_video()
	shell.battle_link = BattleLink.new()
	shell.battle_link.view.on_refused = func(code: String):
		if code == "view_denied":
			shell.panels_ctl._notice(Lang.t("Your partner's screen cannot be shown. Leave the room and join it again."))
		elif code == "old_relay" and not shell.battle_link.told_old:
			shell.battle_link.told_old = true # once a game, not in every battle
			shell.panels_ctl._notice(Lang.t("This server is too old to share screens. It needs a newer Tetherwalk."))
	shell.battle_link.on_picture = func(tex: Texture2D): # the partner's screen, inside the watch panel
		shell._as_seat()
		if shell.watch_state.set_picture(tex):
			shell.menu_ctl._watch_changed()
	shell.game.add_child(shell.battle_link)
	shell.game.add_child(shell.battle_link.pic)
	shell.game.resized.connect(_place_screen)
	shell.stream_panel = StreamPanel.new() # first of the boxes, so the notices, the invitation and the extras box are drawn over it
	shell.game.add_child(shell.stream_panel)
	# the client's notices (partner connected, errors...) on top of the game
	shell.notice = OverlayNotice.new() # placed and styled with the other overlays (_update_partner, _restyle_overlays)
	shell.notice.dismissed.connect(shell.panels_ctl._dismiss_notice)
	shell.notice_held.clear() # a game that ended leaves nothing waiting
	shell.notice_unseen = false
	shell.game.add_child(shell.notice)
	shell.wait_dots = Label.new()
	shell.wait_dots.mouse_filter = Control.MOUSE_FILTER_IGNORE
	shell.wait_dots.hide()
	shell.game.add_child(shell.wait_dots)
	# room and partner at a glance: bottom centre where there are no touch buttons (rounded phone corners clip the sides)
	shell.hud = Label.new()
	shell.hud.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	shell.hud.grow_horizontal = Control.GROW_DIRECTION_BOTH
	shell.hud.grow_vertical = Control.GROW_DIRECTION_BEGIN
	shell.hud.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	shell.hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	shell.game.add_child(shell.hud)
	shell.partner_hint = PartnerHint.new()
	shell.game.add_child(shell.partner_hint)
	shell.extras_box = ExtrasOverlay.new()
	shell.game.add_child(shell.extras_box)
	shell.invite_box = PanelContainer.new()
	shell.invite_box.gui_input.connect(func(e: InputEvent): # a tap on the box (not on a button) puts it away; the menu still lists the question
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			shell.invite_tapped = true)
	var inv := VBoxContainer.new()
	shell.invite_label = Label.new()
	shell.invite_label.accessibility_live = AccessibilityServer.LIVE_POLITE
	shell.invite_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	inv.add_child(shell.invite_label)
	shell.invite_buttons = BoxContainer.new()
	shell.invite_buttons.add_theme_constant_override("separation", 12) # an HBoxContainer's, from the theme
	shell.invite_buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	for b in [UI.button(Lang.t("Go"), func(): shell.flow_ctl._answer_invite(true), "primary"), UI.button(Lang.t("Later"), func(): shell.flow_ctl._answer_invite(false))]:
		b.focus_mode = Control.FOCUS_NONE # Enter is the GBA's Start: the keyboard answers from the menu
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		shell.invite_buttons.add_child(b)
	inv.add_child(shell.invite_buttons)
	shell.invite_box.add_child(inv)
	shell.invite_box.hide()
	shell.game.add_child(shell.invite_box)
	shell.perf_label = Label.new()
	shell.perf_label.theme_type_variation = "HudLabel"
	UITheme.sized(shell.perf_label, 16)
	shell.perf_label.visible = shell.show_perf
	shell.game.add_child(shell.perf_label)
	shell.menu = PanelContainer.new()
	shell.menu.set_anchors_preset(Control.PRESET_CENTER)
	shell.menu.grow_horizontal = Control.GROW_DIRECTION_BOTH
	shell.menu.grow_vertical = Control.GROW_DIRECTION_BOTH
	shell.menu.hide()
	shell.menu.visibility_changed.connect(func(): # the band agrees with the Menu while it is open, and goes back after
		if is_instance_valid(shell.hud) and is_instance_valid(shell.menu):
			shell.hud.text = shell.flow_ctl._band_text())
	UI.on_class(shell.menu, func(_cls): shell.menu_ctl._place_menu()) # a phone turned over: the panel takes the other class's place
	shell.menu_scroll = ScrollContainer.new() # a landscape phone is only 480 high: the menu scrolls instead of running off the screen
	shell.menu_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	shell.menu_scroll.follow_focus = true
	shell.menu.add_child(shell.menu_scroll)
	shell.menu_box = VBoxContainer.new()
	shell.menu_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var ring := UI.margin(shell.menu_box, UI.RING_ROOM) # the scroll cuts what is outside it, and the focus ring is drawn outside its control
	ring.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	shell.menu_scroll.add_child(ring)
	UI.touch_scroll(shell.menu_scroll)
	shell.game.add_child(shell.menu)
	shell.pick_overlay = Control.new() # the pick card; over the keys, under the menu
	shell.pick_overlay.name = "pick_overlay"
	shell.pick_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	shell.pick_overlay.hide()
	shell.game.add_child(shell.pick_overlay)
	shell.watch_overlay = Control.new() # WB: the read-only panel of the partner's battle; over the game, under the menu
	shell.watch_overlay.name = "watch_overlay"
	shell.watch_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	shell.watch_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE # only the card takes the pointer: the rest reaches the game
	shell.watch_overlay.resized.connect(shell.menu_ctl._watch_relayout, CONNECT_DEFERRED)
	shell.watch_overlay.hide()
	shell.game.add_child(shell.watch_overlay)
	shell.share_sign = ShareSign.new(shell.menu_ctl._screen_stop) # over everything while a picture of this screen may leave
	shell.share_sign.room = shell.menu_ctl._sign_room
	shell.share_sign.on_moved = shell.menu_ctl._sign_moved
	shell.battle_link.may_send = shell.share_sign.may_send
	shell.game.add_child(shell.share_sign)
	shell.cmd_notice = Label.new() # a line along the top while the battle waits for a reserve
	shell.cmd_notice.name = "cmd_notice"
	shell.cmd_notice.accessibility_live = AccessibilityServer.LIVE_POLITE
	shell.cmd_notice.theme_type_variation = "TagLabel"
	shell.cmd_notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	shell.cmd_notice.mouse_filter = Control.MOUSE_FILTER_IGNORE
	shell.cmd_notice.set_anchors_preset(Control.PRESET_TOP_WIDE)
	shell.cmd_notice.hide()
	shell.game.add_child(shell.cmd_notice)
	if shell.touch:
		shell.pad = TouchPad.new()
		shell.pad.prefs = shell.touch_prefs
		shell.pad.follow_picture = true # the default keys sit in the bands beside the picture, or under it
		shell.pad.menu_requested.connect(shell.menu_ctl._toggle_menu) # a double tap on the picture, or the handle
		shell.pad.speed_pressed.connect(shell.flow_ctl._cycle_speed)
		shell.game.add_child(shell.pad)
		# the status line goes to a band along the top, under the menu handle and between L and R: nothing else is there
		shell.game.move_child(shell.pick_overlay, -1)
		shell.game.move_child(shell.watch_overlay, -1)
		shell.game.move_child(shell.menu, -1) # the menu is drawn over the keys, never under them
		shell.hud.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
		shell.hud.grow_vertical = Control.GROW_DIRECTION_END
		shell.hud.autowrap_mode = TextServer.AUTOWRAP_WORD
		shell.pad.laid_out.connect(_place_hud)
		_place_hud()
		shell.pad.laid_out.connect(shell.menu_ctl._watch_relayout, CONNECT_DEFERRED)
		shell.pad.visibility_changed.connect(shell.menu_ctl._watch_relayout, CONNECT_DEFERRED) # a controller took over: the keys left
	for c: Control in [shell.notice, shell.invite_box]:
		c.visibility_changed.connect(shell.menu_ctl._watch_relayout, CONNECT_DEFERRED)

	shell.speed_badge = Label.new() # "xN" in a corner of the picture while fast-forward runs (dimmed: asked for, but a shared scene holds it at x1)
	shell.speed_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	shell.speed_badge.theme_type_variation = "BadgeLabel"
	shell.speed_badge.hide()
	shell.game.add_child(shell.speed_badge)
	shell.flow_ctl._show_speed(shell.extras_prefs.value("fast_forward"), 1)

	shell.menu_badge = Label.new() # above the pad: the host's number of requests waiting, beside the menu handle (Esc without a pad)
	shell.menu_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	shell.menu_badge.hide()
	shell.game.add_child(shell.menu_badge)
	shell.badge_n = 0
	shell.badge_until = 0
	shell.boxes_ctl._restyle_overlays()
	shell.menu_ctl._update_badge()
	_place_screen()
	_apply_border()

	shell.audio_rate = shell.core.get_audio_rate()
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = shell.audio_rate
	gen.buffer_length = Portal.AUDIO_BUFFER_S
	var player := AudioStreamPlayer.new()
	player.stream = gen
	player.bus = shell._player_bus()
	if shell.seat > 0 and shell.seat != Seats.seat:
		shell._audio_others[shell.seat] = gen
	else:
		shell._audio_stream = gen
	shell.game.add_child(player)
	shell.playback = SoundPrefs.play_generated(player)
	player.stream_paused = shell.app_paused
	shell.audio_player = player
	_apply_audio_gate()
	shell.audio_capacity = maxi(shell.playback.get_frames_available(), 1)
	shell.last_queued = -1
	shell.audio_alive_ms = Time.get_ticks_msec()
	shell.clock = Portal.CREDIT_S # the first ticks fill the audio queue at once
	shell.perf.reset()
	shell.flow_ctl._refresh_hud()

func _pad_screen() -> Control:
	if shell.core != null: # in a game: only a panel over it (the game's own picture takes no focus)
		for c in [shell.shortcuts_page, shell.help_screen, shell.layout_editor, shell.overlay_editor, shell.ach_screen, shell.game_settings, shell.saves_screen, shell.route_guide, shell.menu]:
			if c != null and is_instance_valid(c) and c.is_visible_in_tree():
				return c
		return null
	var kids = shell.get_children()
	kids.reverse()
	for c in kids: # the last child is the topmost: a dialog or a screen opened over the lobby
		if c is Control and c.is_visible_in_tree() and not Gamepad._buttons(c, []).is_empty():
			return c
	return null

func _pad_focus() -> bool:
	var f = shell.get_viewport().gui_get_focus_owner()
	if f != null and f.is_visible_in_tree():
		return false
	var scr := _pad_screen()
	if scr == null:
		return false
	var all := Gamepad._buttons(scr, [])
	var pick: Control = all[0]
	for b: Control in all: # the screen's one primary action, else its first control
		if b is Button and b.theme_type_variation == &"PrimaryButton":
			pick = b
			break
	pick.grab_focus()
	return true

# The status line along the top, between the L and R keys and under the menu handle (a band the pad works out from the safe frame)
# The room the phone leaves (SafeFrame: cut-outs, rounded corners, bars, and the gutter): every overlay of the game stays inside it,
# the same rectangle as the keys
func _safe() -> Rect2:
	return SafeFrame.rect(shell.get_viewport_rect().size)

func _game_running() -> bool:
	return shell.game != null and is_instance_valid(shell.game) and not shell.game.is_queued_for_deletion()

func _px_per_unit() -> float:
	return GameLayout.px_per_unit(shell.get_viewport())

func _sync_keep_on() -> void:
	shell._as_seat()
	DisplayServer.screen_set_keep_on(VideoPrefs.set_wanted(_game_running()))
	VideoPrefs.sync_power(_game_running(), shell._window_in_background)

# puts the [video] choices on the engine (the picture is placed again, its edges and the screen lock follow)
func _apply_video() -> void:
	if shell.screen != null:
		PictureFilter.apply(shell.screen, VideoPrefs.value("screen_filter"), VideoPrefs.value("filter_strength"), VideoPrefs.value("filter") == "smooth")
		_place_screen()
	_apply_border()
	if shell.core != null and shell.core.has_method("set_clip_seconds"):
		shell.core.set_clip_seconds(VideoPrefs.clip_seconds()) # "Save a clip": off keeps nothing
	_sync_keep_on()

# the library's border for this game; a chosen one that cannot be shown is said once and the game goes on without it
func _apply_border() -> void:
	if not is_instance_valid(border) or border.is_queued_for_deletion():
		return
	var said: String = border.broken
	if not border.refresh(str(UiPrefs.read_in("portal", "rom_sha1", ""))) and border.broken != said and is_instance_valid(shell.notice):
		shell.panels_ctl._notice(Lang.t("The border \"%s\" cannot be shown: its file is missing or damaged.") % NoticeFilter.name_for(border.broken))

# the game's player goes quiet while the window is behind (a window that plays only its own pads while unfocused stays on) or fast-forwarding, as the
# [audio] choices say. It gates the player's own volume, under the Master bus and the seat bus: there is one volume (sound_prefs.gd).
func _apply_audio_gate() -> void:
	if is_instance_valid(shell.audio_player):
		shell.audio_player.volume_db = -80.0 if AudioPrefs.gated(shell._window_in_background and shell.gamepad.listen_all, shell._fast_now) else 0.0

func _strip_used() -> bool:
	return not shell.solo_quiet and (shell.overlay_prefs.value("show_band") == true or shell.overlay_prefs.value("show_hint") == true)

# The game picture: upright on a touch screen it sits at the top safe edge across the width, sideways it leaves the side bands to the
# controller (game_layout.gd); with no touch keys it is as large as the window allows, in the middle
func _place_screen() -> void:
	if shell.screen == null or shell.game == null:
		return
	var view = shell.get_viewport_rect().size
	shell._strip_was = _strip_used()
	var pic = GameLayout.placed(view, _safe(), shell.touch, shell._strip_was, _px_per_unit())
	shell.screen.position = pic.position
	shell.screen.size = pic.size
	if is_instance_valid(border):
		border.set_picture(pic)
	if shell.battle_link != null:
		shell.battle_link.pic.position = pic.position
		shell.battle_link.pic.size = pic.size
	if shell.pad != null:
		shell.pad.picture = pic
	_place_badge()
	shell.panels_ctl._place_perf()
	if shell.pad != null:
		_place_hud()
	shell.menu_ctl._watch_relayout.call_deferred()

# The count of waiting requests beside the menu handle (at the top of the safe frame; with a keyboard, centred)
func _place_badge() -> void:
	if shell.menu_badge == null:
		return
	var safe := _safe()
	shell.menu_badge.reset_size()
	if shell.touch:
		shell.menu_badge.position = Vector2(safe.get_center().x + 48.0, safe.position.y + 16.0)
	else:
		shell.menu_badge.position = Vector2(safe.get_center().x - shell.menu_badge.size.x / 2.0, safe.position.y - 14.0)

func _place_hud() -> void:
	var r = shell.pad.status_rect()
	var view = shell.get_viewport_rect().size
	shell.hud.offset_left = r.position.x
	shell.hud.offset_right = r.end.x - view.x
	shell.hud.offset_top = r.position.y
	shell.hud.offset_bottom = r.position.y
