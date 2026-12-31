# SPDX-License-Identifier: GPL-3.0-or-later

# The portal's main screen and shell: owns the state shared by every screen (config, status, selected ROM, the game and its
# overlays), runs the input and per-frame loops, and switches between the lobby, the Local game screens and the running game.
# The build and update code of each screen lives in a RefCounted controller under screens/ (the `*_ctl` members), which
# reads and writes this state as `shell.<member>`; the one-line delegates here keep the method names that signals, other
# scripts and the Android plugin's callbacks resolve on this node. The client talks to the portal through the status
# channel (lua/coop_main.lua, parsed by portal.gd); every other log line is a notice shown over the game for a few seconds.
extends Control

const Portal := preload("res://portal.gd")
const TwoPlayers := preload("res://two_players.gd")
const PhoneControl := preload("res://phone_control.gd")
const PhoneSeat := preload("res://phone_seat.gd")
const PhoneRow := preload("res://phone_row.gd")
const BetaScope := preload("res://beta_scope.gd")
const Settings := preload("res://settings.gd")
const Profiles := preload("res://profiles.gd")
const SetupAssistant := preload("res://setup.gd")
const BetaNotice := preload("res://beta_notice.gd") # the first launch's beta notice
const Friends := preload("res://friends.gd")
const SettingsScreen := preload("res://settings_screen.gd")
const PadKeyboard := preload("res://pad_keyboard.gd")
const LocalGame := preload("res://local_game.gd")
const Smoke := preload("res://smoke.gd")
const Relay := preload("res://relay.gd")
const LanBeacon := preload("res://lan_beacon.gd")
const VoiceChat := preload("res://voice_chat.gd")
const VoiceHost := preload("res://voice_host.gd")
const VoicePrefs := preload("res://voice_prefs.gd")
const VoicePerm := preload("res://voice_perm.gd")
const VoiceBridge := preload("res://voice_bridge.gd")
const VoiceFallback := preload("res://voice_fallback.gd")
const QR := preload("res://qr.gd")
const TouchPad := preload("res://touch_pad.gd")
const TouchPrefs := preload("res://touch_prefs.gd")
const Gamepad := preload("res://gamepad.gd")
const LayoutEditor := preload("res://touch_layout_editor.gd")
const Perf := preload("res://perf.gd")
const LinkQuality := preload("res://link_quality.gd")
const RomLibrary := preload("res://rom_library.gd")
const SlotStore := preload("res://slot_store.gd")
const GamesFile := preload("res://games_file.gd")
const MyGames := preload("res://my_games.gd")
const NewGame := preload("res://new_game.gd")
const JoinGame := preload("res://join_game.gd")
const SlotScreen := preload("res://slot_screen.gd")
const HackCfg := preload("res://hack_cfg.gd")
const SlotCopy := preload("res://slot_copy.gd")
const HackLibrary := preload("res://hack_library.gd")
const RomCover := preload("res://rom_cover.gd")
const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const VideoPrefs := preload("res://video_prefs.gd")
const AudioPrefs := preload("res://audio_prefs.gd")
const UIScale := preload("res://ui_scale.gd")
const Backdrop := preload("res://backdrop.gd")
const BgThemes := preload("res://bg_themes.gd")
const PartnerPrefs := preload("res://partner_prefs.gd")
const PartnerHint := preload("res://partner_hint.gd")
const TrioRoom := preload("res://trio_room.gd")
const TrioCard := preload("res://trio_card.gd")
const TrioPick := preload("res://trio_pick.gd")
const WatchState := preload("res://watch_state.gd")
const ShareSign := preload("res://share_sign.gd")
const WatchPanel := preload("res://watch_panel.gd")
const PickCard := preload("res://pick_card.gd")
const ReserveCmd := preload("res://reserve_cmd.gd") # the reserve's command card (state) and its card
const CommandCard := preload("res://command_card.gd")
const OverlayPrefs := preload("res://overlay_prefs.gd")
const OverlayStyle := preload("res://overlay_style.gd")
const OverlayNotice := preload("res://overlay_notice.gd")
const NoticeFilter := preload("res://notice_filter.gd")
const OverlayEditor := preload("res://overlay_editor.gd")
const ExtrasPrefs := preload("res://extras_prefs.gd")
const SoundPrefs := preload("res://sound_prefs.gd")
const GamePicture := preload("res://game_picture.gd")
const ProblemShot := preload("res://problem_shot.gd")
const GameClip := preload("res://game_clip.gd")
const ObsControl := preload("res://obs_control.gd")
const ExtrasOverlay := preload("res://extras_overlay.gd")
const StreamPrefs := preload("res://stream_prefs.gd")
const StreamPanel := preload("res://stream_panel.gd")
const ExtrasEvents := preload("res://extras_events.gd")
const Alerts := preload("res://alerts.gd")
const CrashLog := preload("res://crash_log.gd")
const ReportBundle := preload("res://report_bundle.gd") # the version footer, "Send the report", the restore
const ReachProbe := preload("res://reach_probe.gd")
const SavesScreen := preload("res://saves_screen.gd")
const AchStore := preload("res://achievements_store.gd")
const AchScreen := preload("res://achievements_screen.gd")
const RouteGuide := preload("res://route_guide.gd")
const RouteGuideData := preload("res://route_guide_data.gd")
const Lang := preload("res://lang.gd")
const LobbyLayout := preload("res://lobby_layout.gd")
const SafeFrame := preload("res://safe_frame.gd")
const GameLayout := preload("res://game_layout.gd")
const Tutorial := preload("res://tutorial.gd")
const HelpPage := preload("res://help_page.gd")
const Notices := preload("res://notices.gd")
const ScreenStack := preload("res://screen_stack.gd")
const BattleLink := preload("res://battle_link.gd") # the battle picture of a trio (publish the fighter's view, show it to the reserve)
const UpdateFlow := preload("res://update_flow.gd") # self-update: the check, the offer, the download (never while a game runs)
const Seats := preload("res://seats.gd") # several players on one PC: this window's seat and its own files
const LinkHandler := preload("res://link_handler.gd")
const CONFIG := "user://portal.cfg" # COOP_PORTAL_CFG overrides it (the headless UI check must not touch the real one)
# keyboard -> GBA key mask (mGBA): A 1, B 2, Select 4, Start 8, Right 16, Left 32, Up 64, Down 128, R 256, L 512
# The keyboard's DEFAULT keys: gamepad.gd (KEY_DEFAULTS) holds the player's choice over them and is what _process reads
const KEYS := {
	KEY_X: 1, KEY_Z: 2, KEY_BACKSPACE: 4, KEY_ENTER: 8,
	KEY_RIGHT: 16, KEY_LEFT: 32, KEY_UP: 64, KEY_DOWN: 128, KEY_S: 256, KEY_A: 512,
}
const CONNECT_PATIENCE_MS := 8000
const BADGE_MS := 5000 # how long the request count stays on a touch screen after a new request arrives
var cfg := ConfigFile.new()
var help_screen: Control = null # the Help page while it is up (the old tutorial slideshow is gone)
var setup_banner: Control = null # the deferred "Finish setup" card after a skip
var setup_banner_shown := false
var cfg_damaged := false # portal.cfg could not be read at this start: the lobby says so until dismissed
var setup_screen: Control = null # the first-run assistant while it is up
var shortcuts_page: Control = null # the keys and buttons list while it is up (shortcuts_page.gd)
var _by_keys := false # the last thing used was a keyboard's menu keys (not the mouse or a finger): a screen that opens takes the focus
var screens := ScreenStack.new() # Settings, Local game and the tutorial over the lobby: Android back, Esc and B go one level up (screen_stack.gd)
signal trio_go_on_asked(seat: int) # "Go on without <name>" on the trio room card; the reserve flow fills _trio_go_on
signal trio_split_changed(on: bool) # the split play switch of the trio room card
signal trio_pick_join_asked # the join button of the pick card (or the controller setting's accept button); the pick flow sends `bj` from it
signal trio_pick_leave_asked # the leave button (or the back button, Circle); the pick flow sends `bl`
signal trio_pick_ready(msg: Dictionary) # all three queued and this seat is the challenged one: `msg` is the `bg` to send (the pick flow fills it)
signal trio_pick_revealed(handoff: Dictionary) # the order is fixed ({fighters, reserve}); the game's own VS screen reveals the foe next
var settings := Settings.new()
var touch_prefs := TouchPrefs.new() # the on-screen controls' options of this device (touch_prefs.gd): the [touch] section of the cfg
var trio_pick := TrioPick.new() # the state of the X-order pick card (trio_pick.gd), fed by pick_event() and the status line
var reserve_cmd := ReserveCmd.new() # the state of the reserve's command card, fed by the status line (`rc`, `trio`)
var cmd_notice: Label # "<name> is choosing" / "<name> is disconnected: the battle waits" for the two others
var _cmd_rev := -1
var pick_overlay: Control # the pick card over the game while a pick is open
var share_sign: ShareSign # the sign that this player's screen is being seen, and whether a picture of it may leave (share_sign.gd)
var watch_overlay: Control # WB: the panel that follows the partner's solo battle (watch_panel.gd)
var watch_state := WatchState.new()
var trio_room := TrioRoom.new() # the per-seat state of a trio room (trio_room.gd), fed by the status line; inactive in a duo room
var partner_prefs := PartnerPrefs.new() # the partner indicator's options of this player (partner_prefs.gd): the [partner] section
var overlay_prefs := OverlayPrefs.new() # the overlays' look, places and timing on this device (overlay_prefs.gd): the [overlay] section
var extras_prefs := ExtrasPrefs.new() # the extras, all off by default (extras_prefs.gd): the [extras] section
var picture_dir := "" # test seam: where save_picture writes instead of Pictures/Tetherwalk
var _shot_core: Variant = null # the core the report picture was last cleared for
var clip_job := GameClip.new() # "Save a clip": this seat's file while it is being made
var moving := false # two_players.gd is taking this node out of the tree to put it back under its shell
var window_kept := false # this process remembers where its window was left (sound_prefs.gd remembers)
var sound_prefs := SoundPrefs.new() # this window's output device, mute, volume and full screen (sound_prefs.gd): the [sound] section of its own portal.cfg
var extras_box: ExtrasOverlay # the progress bar and the partner's party HP over the game
var stream_prefs := StreamPrefs.new() # the streamer panel: the [stream] section, never in a profile; only the Overlays page writes it
var stream_panel: StreamPanel # the teams over the game for a phone that streams its own screen (stream_panel.gd)
var stream_shown := false # the panel has a live feed to draw
var extras_events := ExtrasEvents.new() # what the status lines say about alerts and quick signals (one per game)
var extras_shown := false # the box has something to show (a status line said so)
var voice_capture := false # checks only: the chat keeps a tap on each remote output bus (voice_chat.capture_output)
var voice_mic := true # false = the voice node takes no real microphone (the checks play a fake one into its mic bus)
var voice_failed := "" # why the chat is not running although the player asked for it ("no_voice", "blocked", "idle"...): the room page offers the outside apps
var voice_ptt := false # the room page's Talk button (latched) or the V key held
var voice_key := false # it is the V key that is held
var _voice_pref_was := false
var voice: Node = null # the voice chat of an online room (voice_chat.gd); off until the player turns it on, never made in a Local game
var ff_clock := 0.0 # wall-clock credit of the fast-forward
var overlay_editor: OverlayEditor # "Place the overlays" while it is open
var gamepad := Gamepad.new() # game controllers (gamepad.gd): their keys join the keyboard's and the touch keys', and the [gamepad] section of the cfg
var layout_editor: LayoutEditor
var friends := Friends.new()
var library := RomLibrary.new()
var hacks := HackLibrary.new() # ROM hacks: the original ROM above plus the hack's patch, applied in memory
var selected_rom := "" # sha1 of the ROM the lobby will play ("" when the library is empty)
var cover_job: Node # RomCover while a cover is being made
var cover_failed := {} # sha1 -> true: not retried until the app restarts
# lobby
var lobby: Control
var roms_box: VBoxContainer
var roms_scroll: ScrollContainer # the library list scrolls inside its card (two columns) or lets the page scroll (one)
var library_card: Control # hidden while the library is empty: the Play card holds the only "Add a ROM"
var lobby_cards: LobbyLayout
var play_pick: Label # ROMs exist but none is usable: "Pick a ROM from the library"
var room_edit: LineEdit
var play_ready: Array = [] # the Play card's controls that need a ROM (shown with one) ...
var play_no_rom: Array = [] # ... and its way to get one (shown without)
var play_online: Array = [] # the online room entry (Create a room, the code and Join): shown with a ROM only while online_rooms is on
var online_rooms: bool = BetaScope.ONLINE_ROOMS_OFFERED # false: the online room entry is hidden (the local game and the games' slots are the only way in)
var info_label: Label # in the Your ROM card: "<hack> added." (errors are dialogs, not a label far from their cause)
var crash_card: Control # after a crash: the sentence and its two buttons ...
var crash_button: Button # ... See what happened (Settings > About) ...
var crash_dismiss: Button # ... and Dismiss
var join_button: Button # disabled until the room code is a valid one (a bad code never reaches a message)
var crash_dismissed := false
var friends_box: VBoxContainer
var friends_card_ctrl: Control # the Recent partners card: shown only while the online rooms are (the local partners live on the My games cards)
var games_box: VBoxContainer # the My games cards (or the one line that explains the two buttons)
var games_card_ctrl: Control # the My games card: hidden while the library holds nothing
var new_game_btn: Button # the home's New game button: the screen's one primary action only while My games is empty
var games_helper: SlotScreen # a Save files screen set up for one game and never shown: it owns the card menu's actions (rename, rules, copy, new game, delete)
var backdrop: Backdrop # the pixel-art background of the lobby screens (one look per game, backdrop.gd)
# game
var core # MgbaCore
var closed := false # _close() ran: the app is ending, the core is unloaded (get_image() is null) and no frame is run or shown
var game: Control
var updater: RefCounted # UpdateFlow
var screen: TextureRect
var battle_link: Node = null # BattleLink (battle_link.gd), made with the game screen
var notice: OverlayNotice
var wait_dots: Label # "...": this player pressed on a shared box and waits for the partner (the "wait for both" dialogue mode)
var hud: Label
var partner_hint: PartnerHint # the partner indicator
var invite_box: PanelContainer # the story invitation: "Player 1 has reached a story moment... Go there?" or "Waiting for Player 2..."
var invite_label: Label
var invite_buttons: BoxContainer # a row; a column on a phone upright
var menu: PanelContainer
var menu_box: VBoxContainer
var menu_scroll: ScrollContainer
var menu_grid: GridContainer # the Menu main page's tiles: one column on a phone upright, two elsewhere
var playback: AudioStreamGeneratorPlayback
# The game's sound stream, kept after the game screen is freed: the playback points at its stream without holding it, and the audio
# thread may still be mixing the playback's fade-out when the player node goes. Freeing the stream then crashed the app (a read of freed
# memory on the audio thread). Static: it also outlives this node; replaced by the next game's.
static var _audio_stream: AudioStreamGenerator
static var _audio_others := {} # seat -> its stream, for the seats a shell hosts besides the process's own: one game starting never frees another seat's
# One process with several seats: the seat a shell gave this instance (0 = the process's own, Seats.seat, which a window claims itself)
var seat := 0
var _lines := Portal.Lines.new() # this seat's partial-line state for Portal.route_line
var clock := 0.0
# pacing and the performance overlay: the audio queue is the clock while the audio device runs
var audio_rate := 44100
var audio_capacity := 1 # frames the generator holds when empty
var last_queued := -1 # audio queue right after the last push (a lower reading later means the device consumed some)
var audio_alive_ms := 0 # when the audio device was last seen consuming
var perf := Perf.new()
var show_perf := false
var perf_label: Label
var menu_page := "menu" # the game menu's page: "menu", "room" or "requests" (their own sheets)
var _panel_told := false # what coop.panel() was last told (only inside the two-player shell)
var status := {}
var obs_ctl: Node = null # ObsControl: the local page for OBS (obs_control.gd)
var settings_view := {} # the client's part of the status line (guest, shared, reqs, mine, answer): who decides the shared settings
var last_answer_n := 0 # the last answer to this player's requests already shown
var last_refused_n := 0 # the last change the client refused already undone here
var last_who_key := ""
var last_req_key := ""
var game_settings: SettingsScreen # the settings screen opened from the game's Menu
var game_settings_bg: ColorRect
var slot_pick := 0 # the game slot the next game starts in (0 = the old rule: the pair's slot, or the own one for "Play alone")
var slots_screen: Control # the slot list of the selected game (slot_screen.gd)
var room_seats := 2 # the size of the room this main creates (the shell sets 3 when three seats play together); fixed once the room exists
var host_cfg_n := -1 # the last settings.host_cfg.n of the status line written into this guest's game slot
var first_join_run := false
var join_screen: Control # the join screen while it is open (a resumed join goes on in it)
var join_resume := {} # the join (the QR's or the beacon's info) that waits for a missing ROM or patch to be added
var hosted := {} # room code -> {game, name} of the rooms this device holds for a partner (the beacon answers a typed code with it)
var noted_pair := "" # the pair id already written into the playing slot's record
var peer_cfg_key := ""
var playing_slot := 0 # the slot of the game running (0 = none), so leaving it for the Local screen keeps it
var saves_screen: SavesScreen # the Saves screen opened from the game's Menu
var ach_screen: AchScreen # the Achievements screen opened from the Saves screen
var ach_store: AchStore # the unlocks of this player (user://achievements.json next to portal.cfg)
var ach_on := true # extras.ac: the game looks for achievements and the portal keeps them ([achievements] on in portal.cfg)
var ach_was_reconnecting := false # the client was reconnecting at the last status: it is told ac again when it is back
var route_guide: RouteGuide # the route guide page opened from the game's Menu
var guide_revealed := {} # the guide entries the player revealed, per map, for this portal run only (shared with the OBS feed)
var partner_build: Variant = null # the last partner build number the status line told (saves.pb); kept after the game closes, for the report
var saves_view := {} # the client's part of the status line about the joint checkpoints ("saves"), {} while they are off
var speed_badge: Label # the factor in use while fast-forward is on
var menu_badge: Label # the host's count of requests waiting, beside the menu handle (Esc without a pad)
var badge_n := 0 # requests waiting at the last look: a rise shows the badge again
var badge_until := 0 # msec until which a touch screen shows the badge
var diary := preload("res://session_diary.gd").new() # this session's entry in the save file's adventure diary
var had_partner := false
var solo_quiet := false # "Play alone": no partner box, waiting notice or status band shows until the player goes to find a partner (_join_from_menu)
var tracked_room := ""
var alone_told := false # the host was told this session that its partner plays alone (solo_play.gd)
var connect_started := 0 # msec of the last create/join, 0 when none is pending
var probe := ReachProbe.new() # asks, without blocking, whether the relay answers; the client only connects to a host that did
var probe_kind := "" # "first": a create/join waits for it (probe_room); "again": the client is reconnecting and waits for a verdict
var probe_room := ""
var again_at := 0 # msec before which a reconnecting client is not probed again
var notice_until := 0 # msec at which the notice goes; -1 = it stays until it is tapped (overlay_prefs.gd notice_secs 0)
var notice_unseen := false # the notice on the bubble came up under a panel: the next one waits behind it
var notice_held: Array[String] = [] # those waiting (screens/game_panels.gd)
# when each overlay appeared, for "hides after N seconds" (a new text starts the count again), and whether the player tapped it away
var invite_key := ""
var invite_since := 0
var invite_tapped := false
var hint_since := 0
var hint_was := false
var server_text := ""
var config_path := CONFIG
var relay: Relay # the Local game's relay, while this device hosts one
var link_quality := LinkQuality.new()
var bridge: RefCounted = null # online_bridge.gd, for a tls:// server (lobby_play.gd dial)
var bridge_roots: X509Certificate = null # null: the system's certificate authorities; only a check sets its own
var beacon: LanBeacon # beside it: answers a joiner that looks for the host on the Wi-Fi (lan_beacon.gd)
var link_invite := {} # the invitation that was opened (invite_link.gd parse), until the code field says something else
var link_invite_label: Label # what it says above the Join field (lobby_screen.gd)
var local_info := {} # ssid, password, server of the Local game this device hosts (shown in the room menu)
var pad: TouchPad
var touch := DisplayServer.is_touchscreen_available() # the game screen draws the touch buttons (the headless check turns it on)
var playing_local := false # the game on screen was started from the Local game screen (its room and address are not worth keeping)
# Pause and resume: Android can take the Local game's Wi-Fi away while the app is in the background
var hotspot: Object # the LocalHotspot plugin (Android), or null; the check sets a stand-in before _ready
var audio_player: AudioStreamPlayer
var app_paused := false # Android put the app in the background: no frames, no sound, no network requests (they need the foreground)
var game_wifi := {} # {ssid, password, security}: the host's Wi-Fi this joiner's game runs on, {} otherwise
var game_hotspot := false # this device's own hotspot carries the game (the host of a Local game made on this phone)
var wifi_lost := false # the joiner lost the host's Wi-Fi in the game
var wifi_asked := false # ...and asked Android for it again; a failure of that ask waits for the next resume (no loop)
var hotspot_lost := false # the host's hotspot stopped in the game
var hotspot_asked := false # ...and a restart was asked


# Screen controllers: each owns one screen's build and update code and reaches main's state through `m`.
const ShortcutsPage := preload("res://shortcuts_page.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")
const SmokeDriver := preload("res://screens/smoke_driver.gd")
const LobbyScreen := preload("res://screens/lobby_screen.gd")
const LobbyGames := preload("res://screens/lobby_games.gd")
const LobbyPlay := preload("res://screens/lobby_play.gd")
const SoloPlay := preload("res://screens/solo_play.gd")
const RomScreen := preload("res://screens/rom_screen.gd")
const GameScreen := preload("res://screens/game_screen.gd")
const GameMenu := preload("res://screens/game_menu.gd")
const GamePanels := preload("res://screens/game_panels.gd")
const GameFlow := preload("res://screens/game_flow.gd")
const BoxesPanel := preload("res://screens/boxes_panel.gd")
var smoke_ctl := SmokeDriver.new(self)
var lobby_ctl := LobbyScreen.new(self)
var games_ctl := LobbyGames.new(self)
var play_ctl := LobbyPlay.new(self)
var solo_ctl := SoloPlay.new(self)
var roms_ctl := RomScreen.new(self)
var game_ctl := GameScreen.new(self)
var menu_ctl := GameMenu.new(self)
var panels_ctl := GamePanels.new(self)
var flow_ctl := GameFlow.new(self)
var boxes_ctl := BoxesPanel.new(self)

# The seat this instance writes for: the shell's, else the process's own
func seat_no() -> int:
	return seat if seat > 0 else Seats.seat

# The code that runs for a hosted seat says so (Seats.current): the statics that hold per-seat state read it. No-op with one seat.
func _as_seat() -> void:
	if seat > 0 or Seats.current > 0: # a shell (two_players.gd) runs two seats in one process: seat 1 must undo seat 2's mark
		Seats.current = seat

func _ready() -> void:
	_as_seat()
	UIScale.level_text(get_window())
	var env := OS.get_environment("COOP_PORTAL_CFG")
	# a link that brought extra options, or a second copy that handed its link to the open one: nothing else is done here
	if seat == 0 and (LinkHandler.tampered(OS.get_cmdline_user_args()) or (env == "" and _hand_link_over())):
		get_tree().quit()
		return
	if env != "":
		config_path = env
	elif seat > 0: # a shell hosts this seat and claimed its lock: only its paths
		apply_seat()
		if seat > 1:
			Seats.seed_cfg(config_path, CONFIG)
	elif OS.get_environment("COOP_PORTAL_SELFTEST") == "" and Seats.supported() and not _take_seat():
		return # every seat is taken: only the "close one" screen is shown, nothing is read or written
	if Seats.supported(): # Settings > Controller's "Open another window" (also under the checks and the screenshots, which hold no seat)
		Seats.opener = open_window
		TwoPlayers.opener = open_two_players
	cfg_damaged = Portal.load_cfg(cfg, config_path)
	Lang.load_from(cfg)
	SetupAssistant.migrate(cfg) # a player who saw the old tutorial or first-run dialog is set up already (rides along with the next save)
	Settings.migrate_ui_size(cfg) # the UI size default depends on the device now; the marker rides along with the next save of the cfg
	Settings.migrate_siblings(cfg) # once: the old default's stored "same" goes, before a slot adopts a section
	if seat_no() > 1 and seat == 0: # the players tell their windows apart (seat 1 keeps the plain name; a hosted seat's title is the shell's)
		get_window().title = Lang.t("Tetherwalk, window %d") % Seats.seat
	env = OS.get_environment("COOP_PORTAL_ROMS") # the headless UI check uses a scratch library
	if env != "":
		library.dir = env
		library.saves_dir = env.path_join("saves")
		library.checkpoints_dir = env.path_join("checkpoints")
		hacks.patches_dir = env.path_join("patches")
		hacks.index_dir = env.path_join("hacks")
	selected_rom = lobby_ctl._stored_selection()
	if selected_rom == "":
		var saved := library.list()
		if saved.size() == 1: # a single ROM needs no choosing
			selected_rom = saved[0].sha1
	if OS.get_environment("COOP_PORTAL_SELFTEST") != "": # export smoke test (portal/export.sh): no emulation, no window
		var lua := Portal.lua_main()
		print("SELFTEST extension=%s lua=%s path=%s" % [ClassDB.class_exists("MgbaCore"), FileAccess.file_exists(lua), lua])
		process_mode = Node.PROCESS_MODE_DISABLED # quit() waits for the end of the frame: nothing may ask the freed gamepad meanwhile
		gamepad.free() # never added to the tree on this path
		get_tree().quit()
		return
	if not CrashLog.is_on(): # once per process: the breadcrumb next to portal.cfg (crash_log.gd); a seat's Godot log is in its own folder
		CrashLog.start(config_path.get_base_dir(), Seats.user("user://logs", seat_no()))
	if cfg_damaged:
		CrashLog.note("settings", "portal.cfg could not be read: kept as portal.cfg.bad")
	settings.load_from(cfg)
	if library.finish_swaps() > 0: # the app was closed while it was changing a slot's game
		CrashLog.note("game", "a save change cut halfway was undone")
	if seat_no() <= 1: # a move of all games cut half way is taken back before anything reads the save files (games_file.gd)
		GamesFile.recover(library)
	roms_ctl._migrate_slots()
	touch_prefs.load_from(cfg)
	partner_prefs.load_from(cfg)
	overlay_prefs.load_from(cfg)
	extras_prefs.load_from(cfg)
	sound_prefs.load_from(cfg)
	if seat == 0: # this process's own window (a shell's hosted seat has no window of its own)
		var args := OS.get_cmdline_args()
		var faked := UIScale.fake.has("w")
		window_kept = SoundPrefs.remembers(SoundPrefs.has_window(), DisplayServer.get_name(), args, faked, Seats.seat)
		if window_kept:
			sound_prefs.restore_place() # before full screen: leaving it goes back to this window
		elif Seats.seat > 1 and SoundPrefs.remembers(SoundPrefs.has_window(), DisplayServer.get_name(), args, faked, 1):
			sound_prefs.offset_second_window(Seats.seat, Seats.from_screen())
	sound_prefs.apply_at_start()
	stream_prefs.load_from(cfg)
	ach_on = not is_same(cfg.get_value("achievements", "on", true), false)
	ach_store = AchStore.new(config_path.get_base_dir().path_join("achievements.json"))
	if ach_store.load_file() == "corrupt":
		CrashLog.note("achievements", "achievements.json could not be read: kept as achievements.json.bad")
	obs_ctl = ObsControl.new() # the OBS view: off until the streamer turns it on in Settings
	add_child(obs_ctl)
	obs_ctl.data_wanted.connect(func(_on: bool): flow_ctl._send_extras())
	obs_ctl.changed.connect(boxes_ctl._refresh_stream) # a new skin, palette or look restyles the streamer panel at once
	obs_ctl.code_of = flow_ctl._code_of
	obs_ctl.setup(cfg, config_path)
	obs_ctl.set_panel(stream_prefs.value("on"))
	obs_ctl.guide_revealed = guide_revealed
	obs_ctl.last_ach = ach_store.last_entry()
	gamepad.setup(cfg, config_path)
	if seat == 0 and Seats.seat > 0: # a separate window on this PC (a shell's hosted seats are routed by the shell instead)
		gamepad.start_window_rule(Seats.seat)
	gamepad.menu_requested.connect(func(): _back(true))
	gamepad.speed_requested.connect(flow_ctl._cycle_speed) # the Guide button, or Select + Start held
	gamepad.signal_requested.connect(_quick_signal)
	add_child(gamepad)
	if not is_instance_valid(PhoneControl.instance): # the phone pads' servers (Settings > Controller > Phone as controller); one per process, the shell's seats share it
		add_child(PhoneControl.new())
	phone_seat = PhoneSeat.new() # this seat's phone flow (what the phone sees and the virtual pad)
	phone_seat.main = self
	add_child(phone_seat)
	PhoneRow.add_openers[seat_no()] = func(): return PhoneSeat.add_player(self)
	PhoneRow.seat_nodes[seat_no()] = phone_seat
	friends.load_from(cfg)
	UiPrefs.attach(self, cfg, config_path, UITheme.rebuild) # the [ui] look prefs; the theme follows the system where it is "System"
	online_rooms = online_rooms or UiPrefs.online_rooms() # the player switched them on (Settings > Network)
	VideoPrefs.on_change = game_ctl._apply_video # the picture's size, edges and position, and the screen lock, follow the Settings rows at once
	game_ctl._sync_keep_on()
	AudioPrefs.on_change = game_ctl._apply_audio_gate
	theme = UITheme.build()
	if OS.has_feature("mobile") or DisplayServer.get_name() != "headless" or UIScale.fake.has("w"): # the UI keeps its physical size (ui_scale.gd): before any screen is built
		_fit_scale()
		get_window().size_changed.connect(_fit_scale)
	if hotspot == null and Engine.has_singleton("LocalHotspot"):
		hotspot = Engine.get_singleton("LocalHotspot")
	if hotspot != null: # the game's own ears on the plugin: the Local game screen is gone by then (by method: never a freed lambda)
		for s in [["started", _on_hotspot_started], ["stopped", _on_hotspot_stopped], ["failed", _on_hotspot_failed],
				["wifi_joined", _on_wifi_joined], ["wifi_failed", _on_wifi_failed]]:
			if hotspot.has_signal(s[0]) and not hotspot.is_connected(s[0], s[1]):
				hotspot.connect(s[0], s[1])
	backdrop = Backdrop.new()
	add_child(backdrop)
	lobby_ctl._show_lobby()
	lobby_ctl._refresh_crash()
	lobby_ctl._refresh_setup_banner()
	updater = UpdateFlow.new(self)
	updater.start()
	if seat > 0: # hosted in the shared window: the first player was welcomed there, and a page left open would cover this one's game
		pass
	elif SetupAssistant.due(cfg, false, core != null): # the first launch of the lobby; never inside Play, never a guest joining
		lobby_ctl._show_setup() # its end shows the release notice
	else:
		lobby_ctl._maybe_beta_notice()
	if seat == 0:
		play_ctl._open_launch_invite.call_deferred(true)
	if seat == 0 and Seats.claimed: # a real desktop window: links clicked from now on are handed to it
		LinkHandler.listen(self, Seats.base)
	smoke_ctl._smoke_entry()

var _smoke_keys := -1 # the keys a smoke action holds (-1: none, the player's own keys); read in _process
var _smoke_line := "" # the last "SMK-" line the game logged (_on_core_line)

# The app is open already and this start is only a link: the open window takes it
func _hand_link_over() -> bool:
	var link := LinkHandler.sole_link(OS.get_cmdline_args(), OS.get_cmdline_user_args())
	return link != "" and Seats.supported() and Seats.open_count() > 0 and LinkHandler.hand_over(link, Seats.base)

# ---- several players on one PC (seats.gd) ----------------------------------------------------------------------

# A desktop window takes a seat before it reads anything: seat 1 keeps every path as it always was, seats 2 and 3 move their own files
# to user://seat<N>/. False when all Seats.MAX are taken (a fourth window started by hand): it shows why and writes nothing.
func _take_seat() -> bool:
	if Seats.claim(Seats.asked_seat()) == 0:
		_seats_full()
		return false
	apply_seat()
	if Seats.seat > 1:
		Seats.seed_cfg(config_path, CONFIG)
	var probe := OS.get_environment("COOP_SEATS_PROBE") # the seats test (portal/seats.test.mjs): say where this seat writes, hold, quit
	if probe.is_valid_int():
		_seat_probe(int(probe))
		return false
	return true

# The paths of this seat's own files (the rest are shared or read only: seats.gd says which). Seat 1: nothing changes.
func apply_seat() -> void:
	var n := seat_no()
	config_path = Seats.user(CONFIG, n)
	library.saves_dir = Seats.user(RomLibrary.new().saves_dir, n)
	library.checkpoints_dir = Seats.user(RomLibrary.new().checkpoints_dir, n)
	DirAccess.make_dir_recursive_absolute(Seats.user("user://", n))

# Every file or folder this window writes (the seats check: no two seats share one, seat 1's are the ones it always had)
func seat_paths() -> Dictionary:
	var b = play_ctl._report_bundle()
	return {"config": config_path, "crash": config_path.get_base_dir().path_join(CrashLog.FILE), "saves": library.saves_dir,
		"checkpoints": library.checkpoints_dir, "reports": b.reports_dir, "backups": b.backups_dir, "logs": Seats.user("user://logs", seat_no()),
		"cover_save": RomCover.cover_save(seat_no()), "tmp": Seats.tmp_suffix(seat_no())}

func _seat_probe(hold_ms: int) -> void:
	set_process(false)
	set_process_input(false)
	print("SEAT %d %s" % [Seats.seat, JSON.stringify(seat_paths())])
	if "--probe-open" in OS.get_cmdline_user_args():
		print("SEAT_OPEN %s" % open_window())
	await get_tree().create_timer(hold_ms / 1000.0).timeout
	Seats.release()
	get_tree().quit()

# "Open another window" (Settings > Controller): another portal process, which takes the lowest free seat. "" when it was started,
# "full" when Seats.MAX windows are open, "failed" when the system refused to start it.
func open_window() -> String:
	if not Seats.supported():
		return "failed"
	var n := Seats.free_seat()
	if n == 0:
		return "full"
	var from := DisplayServer.window_get_current_screen() if DisplayServer.get_screen_count() > 1 else -1
	return "" if OS.create_process(OS.get_executable_path(), Seats.child_args(n, from)) > 0 else "failed"

# A fourth window: one line and a way out, in seat 1's language
func _seats_full() -> void:
	var first := ConfigFile.new()
	first.load(CONFIG)
	Lang.load_from(first)
	print("SEAT 0")
	theme = UITheme.build()
	var pg := UI.page(560, 8)
	var box: VBoxContainer = pg[1]
	var why := Lang.t("Tetherwalk is already open in %d windows, the most this computer allows. Close one of them, then open this one again.") % Seats.MAX
	if not Portal.can_write(ProjectSettings.globalize_path(Seats.base), 4096): # no seat could be written down: not other windows
		why = Lang.t("The device may be out of space. Free some space and try again.")
	box.add_child(UI.label(why))
	box.add_child(UI.button(Lang.t("Close"), func(): get_tree().quit(), "primary"))
	add_child(pg[0])
	if OS.get_environment("COOP_SEATS_PROBE").is_valid_int():
		get_tree().quit.call_deferred()

# --- the two-player shell (two_players.gd) --------------------------------------------------------------------------------

var phone_seat: Node = null # phone_seat.gd, this seat's phone flow
var _keys_stale := 0 # GBA keys held since a panel or a question was over the game: that press is not for the game
var panel_covered := false # a panel is over the game (the phone is shown the seat's view instead of the game picture)
var audio_bus := "" # the shell gives each seat its own bus (P1, P2) so one can be muted; "" = Master

func set_audio_bus(bus: String) -> void:
	audio_bus = bus
	if is_instance_valid(audio_player):
		audio_player.bus = _player_bus()

# The seat's own bus (PhoneControl mutes it while a phone plays this seat's sound), sending on to the shell's bus or Master
# (`to_phone` false: a modified game, whose sound the phone never gets)
func _player_bus(to_phone := true) -> String:
	var ph: Node = PhoneControl.instance
	SoundPrefs.ensure_buses()
	var send := audio_bus if audio_bus != "" else SoundPrefs.GAME_BUS # the game volume (sound_prefs.gd)
	return ph.bus_of(Seats.cur(), send) if to_phone and is_instance_valid(ph) and ph.servers.has(Seats.cur()) else send # only a seat with a phone server needs its own bus

# A phone added while the game plays: the player moves to the seat's bus, else both would sound
func _phone_bus() -> void:
	if is_instance_valid(audio_player) and PhoneControl.instance.servers.has(Seats.cur()) and str(audio_player.bus) != "Seat%d" % Seats.cur():
		audio_player.bus = _player_bus()

# The shell moved this main into a seat window: follow that window's size from now on
func rehome() -> void:
	var w := get_window()
	if w != null and not w.size_changed.is_connected(_fit_scale):
		w.size_changed.connect(_fit_scale)
	_fit_scale()

func settings_ui_size() -> float:
	return Settings.ui_size_factor(cfg)

# Settings > Controller > "Two players in one window": this seat 1 becomes the left/top half of the shell and a second seat joins it
func open_two_players() -> void:
	if not Seats.supported() or core != null or seat != 0:
		return
	if TwoPlayers.enter(self) == "full": # windows opened after the button was drawn took the seats
		ChoiceDialog.open(Lang.t("Two players in one window"), Lang.t("%d windows are open, the most allowed.") % Seats.MAX,
			[{"text": Lang.t("OK"), "kind": "primary", "cancel": true, "name": "ok"}], {"owner": self})

func _fit_scale() -> void:
	_as_seat()
	if get_window() == null: # out of the tree (a shell moving this main, or closing)
		return
	if is_instance_valid(TwoPlayers.active) and get_window() == get_tree().root: # the shell's window: one unit per pixel, the seats scale themselves
		return
	var px := UIScale.window_px(get_window())
	TouchPrefs.set_comp(UIScale.key_comp(px, UIScale.device_density(), Settings.ui_size_factor(cfg)) if UIScale.is_handheld() else 1.0)
	if UIScale.is_handheld(): # OS.has_feature("mobile"), unless the screenshot tool fakes a phone (ui_scale.gd): one unit = 1 dp x UI size
		UIScale.apply(get_window(), px, UIScale.device_density(), Settings.ui_size_factor(cfg))
	else: # a PC window: the monitor's density and the "UI size" setting (Settings > UI size, live)
		UIScale.apply_desktop(get_window(), px, UIScale.desktop_density_now(), Settings.ui_size_factor(cfg))
	if pad != null and is_instance_valid(pad): # the keys' size follows the UI size and the turn of the phone (TouchPrefs.key_comp)
		game_ctl._place_screen()
		pad.apply()

const REACH_EVERY_MS := 2000 # a reconnecting client's host is probed this often
# A controller drives every screen outside a game. When no control has the focus (the lobby has none until something gives it one, and a
# screen that closes hands it back to nobody) the first d-pad, stick or accept press puts it on the screen's main control and is used up
# doing so; after that Godot's own ui_* focus movement does the rest. Another window's pad is not listened to.
var _mouse_since_pad := false # a click took the focus away on purpose: the focus ring stays away until the pad is pressed

func _input(event: InputEvent) -> void:
	_as_seat()
	if voice != null:
		voice.note_input() # the player is at the game: the voice slot is not idle
		if event is InputEventKey and event.keycode == VoicePrefs.PTT_KEY and not event.echo and not VoicePrefs.open_mic():
			voice_key = event.pressed
			voice_ptt = event.pressed # push to talk: held while the key is down
			voice.ptt_down = voice_ptt
	if (event is InputEventMouseButton or event is InputEventScreenTouch) and event.pressed:
		_mouse_since_pad = true
		_by_keys = false
	elif core == null and event is InputEventKey and event.pressed and not event.echo and _is_menu_key(event):
		_by_keys = true # a keyboard alone: the first Tab, arrow or Enter puts the focus on the screen's main control
		if game_ctl._pad_focus():
			get_viewport().set_input_as_handled()
			return
	elif core == null and gamepad.attached() and (event is InputEventJoypadButton or event is InputEventJoypadMotion) and gamepad.listens_to(event.device):
		var moves := false
		for a in ["ui_up", "ui_down", "ui_left", "ui_right", "ui_accept"]:
			moves = moves or event.is_action_pressed(a)
		if moves:
			_mouse_since_pad = false
			if game_ctl._pad_focus():
				get_viewport().set_input_as_handled()
				return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F1 and _open_shortcuts_by_key():
		get_viewport().set_input_as_handled()
		return
	if core != null and event is InputEventKey and event.pressed and not event.echo and (_is_menu_key(event) or event.keycode == KEY_ESCAPE):
		_by_keys = true
	var top := screens.top()
	var esc: bool = event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F11 and gamepad.is_free_key(KEY_F11) and sound_prefs.toggle_fullscreen():
		sound_prefs.save_to(cfg) # full screen on a desktop, remembered for this window
		Portal.save_cfg(cfg, config_path)
		get_viewport().set_input_as_handled()
		return
	if core != null and not OS.has_feature("mobile") and event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F12 and gamepad.is_free_key(KEY_F12):
		if event.shift_pressed:
			save_clip()
		else:
			save_picture()
		get_viewport().set_input_as_handled()
		return
	var cancel: bool = event is InputEventJoypadButton and event.pressed and event.is_action("ui_cancel")
	if cancel and reserve_cmd.open and not menu.visible and reserve_cmd.back(): # the back button leaves the target stage
		menu_ctl._cmd_changed()
		get_viewport().set_input_as_handled()
		return
	if cancel and watch_state.active and watch_state.full and not menu.visible: # WB: back makes the full card small; under the small one B is the game's (running shoes)
		menu_ctl._watch_toggle()
		get_viewport().set_input_as_handled()
		return
	if cancel and pick_overlay != null and is_instance_valid(pick_overlay) and pick_overlay.visible and not menu.visible:
		menu_ctl._pick_leave() # the controller setting's back button (Circle) gives the place back
		get_viewport().set_input_as_handled()
		return
	if esc and (core != null or layout_editor != null or overlay_editor != null or (not top.is_empty() and not top.own_esc)):
		_back(true)
		get_viewport().set_input_as_handled()
	elif core != null and gamepad.is_speed_key(event) and top.is_empty() and not menu.visible and layout_editor == null and overlay_editor == null:
		flow_ctl._cycle_speed()
		get_viewport().set_input_as_handled()
	elif gamepad.signal_of_key(event) > 0 and _game_is_up():
		_quick_signal(gamepad.signal_of_key(event))
		get_viewport().set_input_as_handled()
	elif core != null and gamepad.is_hold_key(event) and top.is_empty() and not menu.visible and layout_editor == null and overlay_editor == null:
		get_viewport().set_input_as_handled() # held, not pressed: _process reads it, and no focused button takes it
	elif cancel and ((core != null and (menu.visible or saves_screen != null or ach_screen != null or route_guide != null)) or (core == null and not top.is_empty() and not top.own_pad)): # B closes the menu, or goes up
		_back(true)
		get_viewport().set_input_as_handled()

# The game is what the player is looking at and typing into: no menu, page, dialog or text field over it
func _game_is_up() -> bool:
	return core != null and screens.top().is_empty() and not menu.visible and layout_editor == null and overlay_editor == null \
		and game_settings == null and saves_screen == null and ach_screen == null and route_guide == null \
		and not (is_instance_valid(pick_overlay) and pick_overlay.visible) and ChoiceDialog.current(self) == null and not gamepad._typing()

# A quick signal's key or button: sent at once, without the menu
func _quick_signal(n: int) -> void:
	if _game_is_up():
		menu_ctl.send_signal(n)

const MENU_ACTIONS := ["ui_up", "ui_down", "ui_left", "ui_right", "ui_focus_next", "ui_focus_prev", "ui_accept"]

func _is_menu_key(event: InputEvent) -> bool:
	return MENU_ACTIONS.any(func(a): return event.is_action_pressed(a))

func _open_shortcuts_by_key() -> bool:
	if UIScale.is_handheld() or not gamepad.is_free_key(KEY_F1) or ChoiceDialog.current(self) != null:
		return false
	_open_shortcuts()
	return true

func _open_shortcuts() -> void:
	if shortcuts_page != null:
		return
	var p := ShortcutsPage.new()
	p.setup(gamepad, touch_prefs, VoicePerm.available() and not VoicePrefs.open_mic())
	p.closed.connect(func():
		p.queue_free()
		shortcuts_page = null)
	shortcuts_page = p
	screens.push(p, p.back, true, true) # Esc, B and Android back close it, read by the page
	add_child(p)
	p.back_button.grab_focus.call_deferred()

# An arrow or the D-pad with nowhere further to go scrolls the page it is on: text below the last button is read without a pointer
const SCROLL_STEP := 96

func _unhandled_input(event: InputEvent) -> void:
	var dir := 1 if event.is_action_pressed("ui_down", true) else (-1 if event.is_action_pressed("ui_up", true) else 0)
	if dir == 0:
		return
	var n: Node = get_viewport().gui_get_focus_owner()
	while n != null and n != self and n != game and n != get_window():
		var best: ScrollContainer = null
		for s: ScrollContainer in n.find_children("*", "ScrollContainer", true, false) + ([n] if n is ScrollContainer else []):
			if s.is_visible_in_tree() and s.get_v_scroll_bar().max_value > s.size.y + 1.0 and (best == null or s.size.x * s.size.y > best.size.x * best.size.y):
				best = s
		if best != null:
			best.scroll_vertical += SCROLL_STEP * dir
			get_viewport().set_input_as_handled()
			return
		n = n.get_parent()

# Esc, a controller's B, or the Android back button or gesture: one level up. The topmost open dialog first, then an editor, then the
# screen over the lobby (screens), and from the lobby the app is left, by Android's back only (Esc on a PC leaves it alone). In a game
# the back button opens the menu only while the option allows it (touch_prefs.gd).
func _back(esc := false) -> void:
	var keyboard := get_tree().get_first_node_in_group(PadKeyboard.GROUP)
	if keyboard != null: # the app's own keyboard is over everything: Android's back closes it first, like B
		keyboard.close()
		return
	if _close_top_dialog():
		return
	if overlay_editor != null:
		overlay_editor.closed.emit()
	elif layout_editor != null:
		layout_editor.closed.emit()
	elif screens.back():
		pass
	elif core == null:
		if not esc:
			get_tree().quit()
	elif esc or pad == null or menu.visible or game_settings != null or saves_screen != null or ach_screen != null or route_guide != null or touch_prefs.back_opens_menu():
		menu_ctl._toggle_menu()

# The cancel action of the dialog that is open (its Cancel button; a notice has only OK), true when there was one
func _close_top_dialog() -> bool:
	return UI.dialog_back(self)

var _window_in_background := false
var _fast_now := false
# Whether the strip under an upright picture has something to show: the status band or the partner indicator (no dead band)
var _strip_was := true
# The menu panel per size class: a bottom sheet on a phone upright (compact), the centred panel elsewhere (a phone
# sideways too). It stays inside the area the phone's cut-outs leave (the pad's safe rect).
const MENU_SHEET_SHARE := 0.7 # of the view's height
const MENU_CENTRE_MAX := 560.0 # two columns of tiles

static func dict_of(v: Variant) -> Dictionary:
	return v if v is Dictionary else {}

# the client learns the setting when the game starts and whenever it changes (Coop:textbox)
var textbox_sent: Variant = null

# the pair id of the joint checkpoints in a status line's saves view ("" while the game is not together or has none yet)
static func pair_of_view(v: Dictionary) -> String:
	if v.get("together") != true:
		return ""
	for k in ["auto", "slots"]:
		var a: Variant = v.get(k)
		if a is Array:
			for e in a:
				if e is Dictionary and str(e.get("id", "")).contains("-"):
					return str(e.id).get_slice("-", 0)
	return ""

func _process(delta: float) -> void:
	_as_seat()
	if relay:
		relay.poll()
	if bridge != null: # also after leaving a game: the last lines still have to go out
		bridge.poll()
	if beacon:
		beacon.poll()
	play_ctl._poll_reach()
	solo_ctl.poll(status)
	if (core == null or panel_covered) and ((gamepad.in_use and not _mouse_since_pad) or _by_keys):
		game_ctl._pad_focus() # a screen came back with nothing focused: a pad or a keyboard in use gets its ring at once
	if core != _shot_core: # a game just started: the report picture of the one before is not about it
		if core != null:
			ProblemShot.clear(config_path)
		_shot_core = core
	if core == null or screen == null or app_paused or closed: # in the background the game waits (Android rarely runs this then anyway); once closed the core is unloaded and has no picture
		return
	var covered := menu.visible or game_settings != null or saves_screen != null or ach_screen != null or route_guide != null or shortcuts_page != null # a panel is over the game: the keys go to it
	if covered and not panel_covered: # the player stopped on what is there, maybe to report it
		ProblemShot.keep(config_path, core.get_image())
	panel_covered = covered
	if TwoPlayers.active != null and covered != _panel_told: # One view: an open panel of this seat needs its own picture in the shell
		_panel_told = covered
		core.run_lua(Portal.panel_lua(covered))
	var asked := covered or ChoiceDialog.current(self) != null # a question over the game takes the buttons too: walking through its answers never walks the player
	menu_ctl._share_tick(Time.get_ticks_msec(), asked)
	panels_ctl.watch_keys(gamepad.keyboard_mask(), asked or not screens.top().is_empty())
	if pad != null:
		pad.visible = not gamepad.hides_touch() # a controller is in use: the touch keys step aside until the screen is touched
		pad.covered = asked or not pad.visible
		pad.picture = boxes_ctl._picture_rect()
	if menu_badge != null and touch:
		menu_ctl._show_badge(Time.get_ticks_msec())
	var mask := pad.mask if pad and not asked else 0
	if not asked:
		mask |= gamepad.keyboard_mask() # the keyboard's game keys: KEYS unless the player chose others (Settings > Controller)
		mask |= gamepad.mask
	_keys_stale = ~0 if asked else _keys_stale & mask # a button still down from the panel or the question: the game sees it once it is pressed again
	mask &= ~_keys_stale
	if _smoke_keys >= 0: # a smoke action holds its own keys (test-only: -1 unless smoke.gd was asked for)
		mask = _smoke_keys
	core.set_keys(mask)
	# The GBA runs at its own 59.73 fps whatever the display does. While the audio device consumes, the audio queue is the
	# clock (Portal.frames_due); otherwise (no sound device, app paused) the wall clock is.
	var tick_start := Time.get_ticks_usec()
	var now := Time.get_ticks_msec()
	var queued := audio_capacity - playback.get_frames_available()
	if last_queued >= 0 and queued < last_queued:
		audio_alive_ms = now
	var alive := now - audio_alive_ms < Portal.AUDIO_STALL_MS
	var holding := not asked and gamepad.hold_speed()
	flow_ctl._set_speed_hold(holding)
	var want: int = flow_ctl._held_speed() if holding else extras_prefs.value("fast_forward")
	var fast := Portal.fast_factor(want, status.get("x"), covered)
	flow_ctl._show_speed(want, fast)
	flow_ctl._tell_speed_held(extras_prefs.value("fast_forward"), covered)
	if (fast > 1) != _fast_now:
		_fast_now = fast > 1
		game_ctl._apply_audio_gate()
	var p := Portal.paced(clock, delta, queued, audio_rate, alive) if fast == 1 else Portal.clock_due(ff_clock, delta * fast, Portal.MAX_CATCHUP * fast)
	var due: int = p.frames
	if fast == 1:
		clock = p.clock
		ff_clock = 0.0
	else:
		ff_clock = p.clock
	if alive and queued == 0 and last_queued >= 0:
		perf.add_dry() # the device had nothing to play
	var ran := 0 # frames run in this tick
	while due > 0:
		due -= 1
		var t0 := Time.get_ticks_usec()
		core.run_frame()
		var t1 := Time.get_ticks_usec()
		perf.add_frame((t1 - t0) / 1000.0)
		ran += 1
		if (t1 - tick_start) / 1000.0 > Portal.TICK_BUDGET_MS:
			break # a slow device: let the screen and the touches breathe, the next tick goes on
	flow_ctl._watch_speed(fast, delta, ran)
	if show_perf and perf.roll(now, 100.0 * queued / audio_capacity, Engine.get_frames_per_second()):
		perf_label.text = perf.text()
		panels_ctl._place_perf()
		core.run_lua("coop.perf()") # the answer (the round trip) shows in the next window
	if not status.get("in_room", false):
		if link_quality.clear():
			flow_ctl._refresh_hud()
	elif fast == 1 and link_quality.due(now):
		core.run_lua("coop.perf()")
	if connect_started > 0 and not covered:
		hud.text = flow_ctl._band_text() # "Connecting..." turns into the failure message by itself
	flow_ctl._update_wait_dots()
	diary.tick()
	panels_ctl._tick_notice()
	boxes_ctl._update_partner(covered)
	if ran == 0:
		return
	var img: Image = core.get_image() # one copy of the frame for everything that shows or sends it: none of them may change it
	var tex := screen.texture as ImageTexture
	if tex == null:
		screen.texture = ImageTexture.create_from_image(img)
	else:
		tex.update(img)
	if battle_link != null and battle_link.role == "fight":
		battle_link.publish(img)
	var audio: PackedVector2Array = core.take_audio()
	if is_instance_valid(PhoneControl.instance): # the phone on this seat gets the picture (its own view while a panel covers the game) and the sound
		PhoneControl.instance.feed(Seats.cur(), img, audio, covered)
		_phone_bus()
	var room := playback.get_frames_available()
	if fast == 1: # a fast-forward is silent: the sound would pile up in the queue
		playback.push_buffer(audio if audio.size() <= room else audio.slice(0, room))
	last_queued = audio_capacity - playback.get_frames_available()
	for raw in core.take_logs():
		flow_ctl._on_core_line(raw)

func save_picture() -> Dictionary:
	var img: Image = null if core == null or closed else core.get_image()
	var got := GamePicture.take(img, settings.game_name, OS.has_feature("mobile"), picture_dir if picture_dir != "" else GamePicture.desktop_dir())
	var said := ""
	match str(got.get("saved", got.get("error", ""))):
		"folder":
			var dir := str(got.path).get_base_dir()
			said = Lang.t("Picture saved in %s.") % (dir.get_base_dir().get_file() + "/" + dir.get_file())
		"downloads":
			said = Lang.t("Picture saved in Downloads.")
		"no_picture":
			said = Lang.t("No picture to save yet.")
		"cannot_write":
			said = Lang.t("The picture was not saved: the folder cannot be written.")
		_:
			said = Lang.t("The picture was not saved: this device could not share it.")
	_panel_notice(said)
	return got

func save_clip() -> void:
	clip_job.save(null if closed else core, VideoPrefs.clip_seconds(), settings.game_name, OS.has_feature("mobile"),
		picture_dir if picture_dir != "" else GamePicture.desktop_dir(), _clip_notice)

# The file is ready after a while: the game may have been left by then
func _clip_notice(text: String) -> void:
	_as_seat()
	if is_instance_valid(notice):
		_panel_notice(text)

# Android can kill a paused app without a word: the save goes to the disk before it is paused (and mGBA flushes it on unload).
func _flush_save() -> void:
	if core != null and core.has_method("flush"):
		core.flush()

func _notification(what: int) -> void:
	_as_seat()
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_flush_save()
	if what == NOTIFICATION_APPLICATION_FOCUS_IN:
		lobby_ctl._offer_clipboard_code()
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_window_in_background = what == NOTIFICATION_APPLICATION_FOCUS_OUT
		if _window_in_background and voice_key: # the key's release goes to the other window: the microphone must not stay open
			flow_ctl._voice_let_go()
		game_ctl._apply_audio_gate()
		game_ctl._sync_keep_on()
	if what == NOTIFICATION_APPLICATION_PAUSED: # in the background Android may end the app: that is not a crash
		CrashLog.mark("paused")
		flow_ctl._voice_let_go() # nobody sees the Talk button now: a locked or put-away phone does not go on sending
		_set_paused(true)
	if what == NOTIFICATION_APPLICATION_RESUMED:
		CrashLog.mark("running")
		_set_paused(false)
		if seat == 0:
			play_ctl._open_launch_invite.call_deferred(false) # the tree takes no new node while it hands a notification down
	if what == NOTIFICATION_WM_GO_BACK_REQUEST: # Android's back button: the room menu in a game, else quit
		_back.call_deferred() # after the notification: a question it opens (leaving a hosted game) would be refused by the tree
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_close()

# The app ends the normal way (closed, or quit from the lobby): the save is written and the breadcrumb says so.
func _exit_tree() -> void:
	if not moving: # a move under the shell is not the end of this seat: it keeps its lock
		_close()

# The two-player shell moves the first window under its own box (out of the tree and back in): that must not leave it closed.
func _enter_tree() -> void:
	if not get_viewport().gui_focus_changed.is_connected(screens.note):
		get_viewport().gui_focus_changed.connect(screens.note)
	closed = false
	moving = false

func _close() -> void:
	clip_job.wait() # a clip being made is written before the app ends
	if window_kept and not closed:
		sound_prefs.keep_place(cfg) # where the window is now, written once as the app ends
		Portal.save_cfg(cfg, config_path)
	closed = true # the frames still to come before the process ends must not read the unloaded core's (null) picture
	var was := Seats.current
	_as_seat() # a seat of the two-player shell closes its own breadcrumb, not the first player's
	if core != null:
		core.unload() # runs the client's shutdown callbacks and flushes the battery save (a second unload is a no-op)
		diary.end()
	CrashLog.mark("closed")
	Seats.release(seat_no()) # this seat is free for another window (the others of a shell keep theirs; a crash leaves the lock to go stale by itself)
	Seats.current = was

# Pause and resume. Paused: no frames and no sound (the battery save was flushed). Resumed: the
# pacing starts afresh (the queue drained meanwhile), and what Android took away in the background is asked for again: Wi-Fi and
# hotspot requests need the app in front, so a loss noticed while paused waits for this.
func _set_paused(on: bool) -> void:
	if app_paused == on:
		return
	if on:
		_tell_away(true) # before the pause: no frame runs after it
		if is_instance_valid(pad):
			pad.release_all() # Android may never say that the finger left
	app_paused = on
	diary.set_paused(on)
	if is_instance_valid(audio_player):
		audio_player.stream_paused = on
	if on or core == null:
		return
	_tell_away(false)
	last_queued = -1
	audio_alive_ms = Time.get_ticks_msec()
	clock = 0.0
	if wifi_lost and not wifi_asked:
		play_ctl._ask_wifi()
	if hotspot_lost and not hotspot_asked:
		play_ctl._ask_hotspot()


# The partner is told that this app is put down or picked up again: the client writes it to its socket at once. A Local host
# also moves it on through its own relay, which runs no frame while the app is paused.
func _tell_away(on: bool) -> void:
	if core == null or not core.has_method("run_lua"):
		return
	core.run_lua(Portal.away_lua(on))
	if relay:
		for _i in 2: # read, then write: the guest may be listed before the host
			relay.poll()


# ---- Delegates: the methods other scripts (tests, helpers, the phone seat) call by name; each forwards to its screen controller.
func _show_tutorial(then := Callable(), over: Control = null, topic := "") -> void:
	lobby_ctl._show_tutorial(then, over, topic)

func _show_setup(over: Control = null) -> void:
	lobby_ctl._show_setup(over)

func _has_rom() -> bool:
	return lobby_ctl._has_rom()

func _missing_of(sha1: String) -> String:
	return lobby_ctl._missing_of(sha1)

func _room_edited() -> void:
	lobby_ctl._room_edited()

func _refresh_play() -> void:
	lobby_ctl._refresh_play()

func _game_list() -> Array:
	return games_ctl._game_list()

func _set_primary(b: Button, on: bool) -> void:
	games_ctl._set_primary(b, on)

func _games_menu(e: Dictionary) -> void:
	games_ctl._games_menu(e)

func _prepare_new_game(sha1: String) -> Dictionary:
	return games_ctl._prepare_new_game(sha1)

func _name_of_game(sha1: String) -> String:
	return games_ctl._name_of_game(sha1)

func _ask_missing_game(game: String, info: Dictionary) -> void:
	games_ctl._ask_missing_game(game, info)

func _fill_friends() -> void:
	play_ctl._fill_friends()

func _rename_dialog(i: int) -> void:
	play_ctl._rename_dialog(i)

func _play_again(i: int) -> void:
	play_ctl._play_again(i)

func _choose_slot(kind: String, then: Callable, pair := "") -> void:
	play_ctl._choose_slot(kind, then, pair)

func _play_menu() -> void:
	play_ctl._play_menu()

func _pair_slot(pair: String) -> int:
	return play_ctl._pair_slot(pair)

func _open_settings(page := "", send := false) -> void:
	play_ctl._open_settings(page, send)

func _open_slot_settings(slot := 0, page := "", from: Control = null) -> void:
	play_ctl._open_slot_settings(slot, page, from)

func _open_slots() -> void:
	play_ctl._open_slots()

func _report_bundle() -> ReportBundle:
	return play_ctl._report_bundle()

func _open_local(host := false, cont := {}) -> void:
	play_ctl._open_local(host, cont)

func _play_alone(asked := false, target := 0) -> void:
	play_ctl._play_alone(asked, target)

func _kind_slot(kind: String) -> int:
	return play_ctl._kind_slot(kind)

func _first_alone(target := 0) -> bool:
	return play_ctl._first_alone(target)

func _d41_plan(target := 0) -> Dictionary:
	return play_ctl._d41_plan(target)

func _play_missing() -> String:
	return play_ctl._play_missing()

func start_relay() -> String:
	return play_ctl.start_relay()

func _cannot_play(code: String, owner: Node = null) -> void:
	play_ctl._cannot_play(code, owner)

func _hack_problem(r: Dictionary, sha1: String) -> void:
	play_ctl._hack_problem(r, sha1)

func _server_text(server := "") -> String:
	return play_ctl._server_text(server)

func _play(room: String, server := "", local := false, solo := false, prefer := "") -> void:
	play_ctl._play(room, server, local, solo, prefer)

func _remember_server(text: String, local: bool) -> void:
	play_ctl._remember_server(text, local)

func _connect(room: String) -> void:
	play_ctl._connect(room)

func _poll_reach() -> void:
	play_ctl._poll_reach()

func _on_wifi_failed(why: String) -> void:
	play_ctl._on_wifi_failed(why)

func _on_wifi_joined(gateway: String) -> void:
	play_ctl._on_wifi_joined(gateway)

func _on_hotspot_stopped() -> void:
	play_ctl._on_hotspot_stopped()

func _on_hotspot_started(ssid: String, password: String) -> void:
	play_ctl._on_hotspot_started(ssid, password)

func _on_hotspot_failed(why: String) -> void:
	play_ctl._on_hotspot_failed(why)

func _release_wifi() -> void:
	play_ctl._release_wifi()

func _label(text: String) -> Label:
	return roms_ctl._label(text)

func _button(text: String, on_press: Callable, kind := "") -> Button:
	return roms_ctl._button(text, on_press, kind)

func _picked_rom(p: String) -> void:
	roms_ctl._picked_rom(p)

func _picked_patch(p: String) -> void:
	roms_ctl._picked_patch(p)

func _rom_problem(r: Dictionary, path: String) -> void:
	roms_ctl._rom_problem(r, path)

func _patch_problem(r: Dictionary, path: String) -> void:
	roms_ctl._patch_problem(r, path)

func _lacks_of(sha1: String) -> Array:
	return roms_ctl._lacks_of(sha1)

func _migrate_slots() -> void:
	roms_ctl._migrate_slots()

func _slot_store() -> SlotStore:
	return roms_ctl._slot_store()

func _unavailable_of(sha1: String) -> Dictionary:
	return roms_ctl._unavailable_of(sha1)

func _select_rom(sha1: String) -> void:
	roms_ctl._select_rom(sha1)

func _fill_roms() -> void:
	roms_ctl._fill_roms()

func _save_summary(sha1: String, with_badge := false) -> String:
	return roms_ctl._save_summary(sha1, with_badge)

func cover_badge_text(sha1: String) -> String:
	return roms_ctl.cover_badge_text(sha1)

func _rom_row(sha1: String, rom_title: String, cover_file: String, caption: String, usable: bool, on_delete: Callable) -> Button:
	return roms_ctl._rom_row(sha1, rom_title, cover_file, caption, usable, on_delete)

func _slot_lines(sha1: String, title := "") -> Array:
	return roms_ctl._slot_lines(sha1, title)

func _ask_delete_slot(sha1: String, slot: int, title: String) -> void:
	roms_ctl._ask_delete_slot(sha1, slot, title)

func delete_slot_game(sha1: String, slot: int) -> String:
	return roms_ctl.delete_slot_game(sha1, slot)

func _keep_run_badge(st: Dictionary) -> void:
	roms_ctl._keep_run_badge(st)

func _cover_badge(sha1: String) -> String:
	return roms_ctl._cover_badge(sha1)

func _ask_delete(sha1: String, title: String, hack := false) -> void:
	roms_ctl._ask_delete(sha1, title, hack)

func _save_cfg() -> void:
	roms_ctl._save_cfg()

func _game_screen() -> void:
	game_ctl._game_screen()

func _game_running() -> bool:
	return game_ctl._game_running()

func _sync_keep_on() -> void:
	game_ctl._sync_keep_on()

func _strip_used() -> bool:
	return game_ctl._strip_used()

func _place_screen() -> void:
	game_ctl._place_screen()

func _place_badge() -> void:
	game_ctl._place_badge()

func _open_layout_editor() -> void:
	menu_ctl._open_layout_editor()

func _toggle_menu() -> void:
	menu_ctl._toggle_menu()

func _fill_menu() -> void:
	menu_ctl._fill_menu()

func _open_requests_page() -> void:
	menu_ctl._open_requests_page()

func _open_menu_page() -> void:
	menu_ctl._open_menu_page()

func _toggle_mute() -> void:
	menu_ctl._toggle_mute()

func _trio_go_on(seat: int) -> void:
	menu_ctl._trio_go_on(seat)

func pick_event(ev: Dictionary) -> void:
	menu_ctl.pick_event(ev)

func _trio_split(on: bool) -> void:
	menu_ctl._trio_split(on)

func _fill_voice_room() -> void:
	menu_ctl._fill_voice_room()

func _requests() -> Array:
	return menu_ctl._requests()

func _show_badge(now: int) -> void:
	menu_ctl._show_badge(now)

func _open_game_settings() -> void:
	panels_ctl._open_game_settings()

func _close_game_settings() -> void:
	panels_ctl._close_game_settings()

func _open_saves() -> void:
	panels_ctl._open_saves()

func _close_saves() -> void:
	panels_ctl._close_saves()

func _open_achievements() -> void:
	panels_ctl._open_achievements()

func _close_achievements() -> void:
	panels_ctl._close_achievements()

func _open_guide() -> void:
	panels_ctl._open_guide()

func _notice(text: String) -> void:
	panels_ctl._notice(text)

func _send_textbox() -> void:
	panels_ctl._send_textbox()

func _panel_notice(text: String) -> void:
	panels_ctl._panel_notice(text)

func _dismiss_notice() -> void:
	panels_ctl._dismiss_notice()

func _place_perf() -> void:
	panels_ctl._place_perf()

func _toggle_perf() -> void:
	panels_ctl._toggle_perf()

func _game_notice(text: String) -> void:
	panels_ctl._game_notice(text)

func _join_from_menu(room: String) -> void:
	flow_ctl._join_from_menu(room)

func _ask_leave() -> void:
	flow_ctl._ask_leave()

func _leave_room() -> void:
	flow_ctl._leave_room()

func _cycle_speed() -> void:
	flow_ctl._cycle_speed()

func _send_extras() -> void:
	flow_ctl._send_extras()

func _extras_call() -> String:
	return flow_ctl._extras_call()

func _quit_to_lobby() -> void:
	flow_ctl._quit_to_lobby()

func _status_text() -> String:
	return flow_ctl._status_text()

func _refresh_hud() -> void:
	flow_ctl._refresh_hud()

func _on_event(ev: Dictionary) -> void:
	if str(ev.get("code", "")) == "lost_server" and core != null and not closed:
		ProblemShot.keep(config_path, core.get_image())
		ProblemShot.say(config_path, "Lost the connection to your partner" if playing_local else "Lost the connection to the server")
	flow_ctl._on_event(ev)

func _voice_fail(why: String) -> void:
	flow_ctl._voice_fail(why)

func _voice_sync() -> void:
	flow_ctl._voice_sync()

func _on_status(st: Dictionary) -> void:
	flow_ctl._on_status(st)

func _take_host_cfg() -> void:
	flow_ctl._take_host_cfg()

func _choose_other_game() -> void:
	flow_ctl._choose_other_game()

func _on_core_line(raw: String) -> void:
	flow_ctl._on_core_line(raw)

func _update_wait_dots() -> void:
	flow_ctl._update_wait_dots()

func _invite_text(i: Dictionary) -> String:
	return flow_ctl._invite_text(i)

func _update_partner(covered: bool) -> void:
	boxes_ctl._update_partner(covered)

func _update_boxes(covered: bool) -> void:
	boxes_ctl._update_boxes(covered)

func _place_stream_panel(covered: bool) -> void:
	boxes_ctl._place_stream_panel(covered)

func _restyle_overlays() -> void:
	boxes_ctl._restyle_overlays()

func _refresh_extras() -> void:
	boxes_ctl._refresh_extras()

func _stream_changed() -> void:
	boxes_ctl._stream_changed()

func _refresh_stream() -> void:
	boxes_ctl._refresh_stream()

func _open_overlay_editor() -> void:
	boxes_ctl._open_overlay_editor()

func _picture_rect() -> Rect2:
	return boxes_ctl._picture_rect()
