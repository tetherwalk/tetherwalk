# SPDX-License-Identifier: GPL-3.0-or-later

# The settings screen: three pages (Common settings, Convenience, Cheats) over settings.gd's catalog, then the personal pages (Touch controls, Controller, Partner, Overlays). Every change is saved
# to user://portal.cfg at once; the values reach the client when a game starts (main.gd). Cheats need the typed phrase and
# the warning accepted. The three catalog pages group their options in collapsible sections (A-K of docs/settings.md), with a search
# field and a Default button per changed option; a setting that is not live is not shown at all (settings.gd).
# Who decides (docs/settings.md): the Common page holds the pair's shared settings. Opened inside a game (in_game, with the client's
# settings `view` from the status line), a guest of a room sees the host's real values there and what they change becomes a request
# (`requested`), shown as pending until the host answers; the host and a player alone change their own and `changed` applies it.
#
# The screen keeps the state, the signals and the public API. The work lives in helpers under settings/ (SettingsNav, SettingsRows,
# SettingsVoice, SettingsReports, SettingsControls, SettingsCheats, SettingsShare), each holding a reference to this screen; the
# one-line methods at the end of the file delegate to them so callers and signal connections keep using the screen.
extends VBoxContainer

signal closed
signal shortcuts_requested                  # Settings > Controls > Controller > Keys and buttons list (main.gd opens it)
signal requested(id: String, value: Variant) # a guest asks the host for a shared setting
signal changed(id: String, value: Variant)   # in a game: a setting of this player was changed (id "" = cheat mode was enabled)
signal touch_changed                         # an option of the on-screen controls changed (main.gd applies it to the pad)
signal edit_layout                           # "Edit layout" (main.gd opens the layout editor)
signal partner_changed                       # an option of the partner indicator changed (main.gd tells the client)
signal overlay_changed                       # an option of the in-game overlays changed (main.gd restyles them)
signal edit_overlays                         # "Place the overlays" (main.gd opens the editor)
signal preset_changed                       # a named challenge was applied (main.gd sends its honor list to the client)
signal update_check_requested               # Settings > About > Check for updates (the lobby's Settings only; main.gd asks the updater)
signal tutorial_requested                    # Settings > About > Help (main.gd opens it over this screen)
signal setup_requested                       # Settings > About > Run setup again (main.gd opens the assistant over this screen)
signal ui_size_changed                       # the "UI size" was changed (main.gd re-fits the window's scale at once)
signal language_changed                      # the portal language was changed (main.gd rebuilds the screens in the new one)
signal restored(cfg_changed: bool)             # a report or a save was restored (or undone): main reloads portal.cfg and redraws what it shows
signal game_switched(sha1: String)        # My game > Game language copied a save: main.gd picks that copy and closes the screen
signal two_players_requested                  # Settings > Controller > Two players in one window (main.gd opens the shell)
signal voice_changed                          # a voice chat choice changed (main.gd applies it to the voice node)
signal extras_changed                        # an option of the extras page changed (main.gd tells the client)
signal achievements_changed(on: bool)         # My game > "Track achievements" was switched (main.gd keeps ach_on and tells the game)
signal achievements_requested                 # My game > "Open achievements" (in a game only)
signal perf_toggled                           # On screen > "Show performance" (in a game only; main.gd flips its overlay)
signal save_chosen(slot: int)                 # the Rules header's save-file picker: main.gd reopens the tree on that save file

const ChoiceDialog := preload("res://choice_dialog.gd")
const Settings := preload("res://settings.gd")
const Tutorial := preload("res://tutorial.gd")
const NoticesText := preload("res://notices_text.gd") # Settings > About > Licenses and notices
const BetaScope := preload("res://beta_scope.gd")
const BetaNotice := preload("res://beta_notice.gd") # Settings > About > Show the alpha notice
const UI := preload("res://ui.gd")
const ReportLink := preload("res://report_link.gd")
const SafeFrame := preload("res://safe_frame.gd")
const TouchPrefs := preload("res://touch_prefs.gd")
const Gamepad := preload("res://gamepad.gd")
const PartnerPrefs := preload("res://partner_prefs.gd")
const OverlayPrefs := preload("res://overlay_prefs.gd")
const OverlayStyle := preload("res://overlay_style.gd")
const CrashLog := preload("res://crash_log.gd")
const BuildInfo := preload("res://build_info.gd")
const ReportBundle := preload("res://report_bundle.gd")
const ReportPublic := preload("res://report_public.gd")
const SlotScreen := preload("res://slot_screen.gd")
const SlotStore := preload("res://slot_store.gd")
const ExtrasPrefs := preload("res://extras_prefs.gd")
const SoundPrefs := preload("res://sound_prefs.gd")
const VoicePrefs := preload("res://voice_prefs.gd")
const VoicePerm := preload("res://voice_perm.gd")
const VoiceMeter := preload("res://voice_meter.gd")
const StreamPrefs := preload("res://stream_prefs.gd")
const ObsPrefs := preload("res://obs_prefs.gd")
const ObsPage := preload("res://obs_page.gd")
const ObsControl := preload("res://obs_control.gd")
const Profiles := preload("res://profiles.gd")
const SpoilerLog := preload("res://spoiler_log.gd")
const QR := preload("res://qr.gd")
const Lang := preload("res://lang.gd")
const Notices := preload("res://notices.gd")
const UIScale := preload("res://ui_scale.gd")
const UITheme := preload("res://ui_theme.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const VideoPrefs := preload("res://video_prefs.gd")
const AudioPrefs := preload("res://audio_prefs.gd")
const OptionRow := preload("res://option_row.gd")
const OptionMeta := preload("res://option_meta.gd")
const PhoneRow := preload("res://phone_row.gd")
const Seats := preload("res://seats.gd")
const TwoPlayers := preload("res://two_players.gd")
const HackCfg := preload("res://hack_cfg.gd")
const SettingsNav := preload("res://settings/settings_nav.gd")
const SettingsRows := preload("res://settings/settings_rows.gd")
const SettingsVoice := preload("res://settings/settings_voice.gd")
const SettingsReports := preload("res://settings/settings_reports.gd")
const SettingsControls := preload("res://settings/settings_controls.gd")
const SettingsCheats := preload("res://settings/settings_cheats.gd")
const SettingsShare := preload("res://settings/settings_share.gd")

const PAGE_TOUCH := "Touch controls" # personal to this device, kept apart from settings.gd's catalog (touch_prefs.gd)
const PAGE_CONTROLLER := "Controller" # likewise: game controllers (gamepad.gd)
const PAGE_PARTNER := "Partner" # likewise: the partner indicator (partner_prefs.gd)
const PAGE_OVERLAYS := "Overlays" # likewise: the boxes drawn over the game (overlay_prefs.gd)
const PAGE_EXTRAS := "Extras" # likewise: the progress bar, the partner's HP, statistics, quick signals, alerts, fast-forward (extras_prefs.gd)
const PAGE_SOUND := "Sound and window" # likewise: this window's output device, mute, volume and full screen (sound_prefs.gd)
const PAGE_OBS := "OBS view" # likewise: the local page for the streaming program (obs_page.gd, obs_prefs.gd)
const PAGE_ABOUT := "About" # how the last session ended, and its crash log to copy (crash_log.gd)
# Pages added behind About (so About keeps its tab index): the device's look, the servers, the achievements switch, the search results
const PAGE_MYGAME := Settings.PAGE_MYGAME
const PAGE_GENERAL := "General"
const PAGE_NETWORK := "Network"
const PAGE_SEARCH := "Search results"
# One tree, three entry points. "lobby" = the lobby's Settings (this device's own options; a game's rules wait behind the save-file picker),
# "save" = one save file's Settings (the slot editor), "game" = the Settings of a game being played (or of a screen a check builds by hand)
const SCOPE_LOBBY := "lobby"
const SCOPE_SAVE := "save"
const SCOPE_GAME := "game"
# the rail's categories (option_meta.gd's CATEGORIES that have a page) and the pages each one holds; "Accessibility" has no page of its own:
# its options sit beside the ones they belong with (the haptics on Touch controls) or are not consumed yet (option_meta.gd, check_reach.gd)
const CAT_PAGES := {
	"Rules": [Settings.PAGE_COMMON, Settings.PAGE_CONVENIENCE, Settings.PAGE_CHEATS],
	"My game": [PAGE_MYGAME],
	"General": [PAGE_GENERAL],
	"Controls": [PAGE_TOUCH, PAGE_CONTROLLER],
	"Picture and sound": [PAGE_SOUND],
	"On screen": [PAGE_PARTNER, PAGE_OVERLAYS, PAGE_EXTRAS],
	"Streaming": [PAGE_OBS],
	"Network": [PAGE_NETWORK],
	"Help and about": [PAGE_ABOUT],
}

# Game language (settings/settings_game_language.gd), set by main.gd before setup(): the library, the picked game and whether a game or
# a room holds it (inside a game, `in_game` says so)
var game_lib: RefCounted = null
var game_sha1 := ""
var game_busy := false
var allow_update_check := false # main.gd sets it on the lobby's Settings before the screen is built: shows About > Check for updates
var settings: Settings
var prefs: TouchPrefs
var pad_conf: Gamepad
var last_input_label: Label # the Controller page's "Last input" line (updated in place, not by redrawing the page)
var partner: PartnerPrefs
var overlay: OverlayPrefs
var extras: ExtrasPrefs
var sound: SoundPrefs
var sample: Dictionary = {} # the preview on the Overlays page: panel, label, buttons
var cfg: ConfigFile
var config_path: String
var tabs: TabContainer # the pages (its own tab row hidden: the rail or the drop-down turns them)
var head: Control # Back and the title (a wide view), or Back and the page drop-down (a compact one): one 56-unit bar
var back_button: Button
var title_label: Label
var rail_scroll: ScrollContainer # the categories and, under them, the pages
var rail_sep: HSeparator # between the category buttons and the page buttons of the rail
var page_label: Label # "Pages", in front of the compact page drop-down
var page_pick: OptionButton # a compact width (a phone upright): the pages as a drop-down in the header bar
var page_title: Label # the page shown, named above its options (a wide view that is not short)
var body: HBoxContainer # the rail and the page
var rail: VBoxContainer # medium and wider: the categories down the left (Back on top of them on a short view)
var back_slot: VBoxContainer # where Back sits in the rail when the view is short
var page_buttons: VBoxContainer # the rail's buttons, one per page, the page shown in the theme's accent
var in_game := false
# The Voice section of the Network page. main.gd sets `voice_offered` (online rooms are offered and this is not a Local game); it hands
# `voice_level` over (the running chat's input level, dBFS, or null) so the microphone test never opens the microphone twice.
var voice_offered := false
var voice_level: Callable = Callable()
var voice_denied := false # the system refused the microphone at the last attempt to turn voice on
var voice_meter: Node = null
var voice_bar: ProgressBar = null
var voice_status: Label = null # the microphone test's status line (VoiceTestStatus): listening / no sound / refused
var voice_test_button: Button = null
var voice_silent_after_ms := 3000 # no level above SILENT_DB for this long: the status says no sound (a check shortens it)
var _voice_test_started := 0
var _voice_heard := false
var _voice_refused := false # the test's permission was refused: kept so the redrawn page still says so
var _voice_silent := false
var _voice_box: VBoxContainer = null
# Whose settings these are (the three entry points of the one tree). SCOPE_LOBBY = the lobby's Settings: only this device's own options are
# editable, the rules belong to a save file (the Rules header's picker opens one); SCOPE_SAVE = one save file's settings (the slot editor):
# the slot-owned options, the unsupported ones greyed, the hack card; SCOPE_GAME = the game being played (or a screen a
# check builds by hand): everything.
var scope := SCOPE_GAME
var save_choices: Array = [] # SCOPE_LOBBY and SCOPE_SAVE: the save files the Rules header's picker offers, [{slot: int, title: String}]
var save_slot := 0 # SCOPE_SAVE: the slot shown
var perf_on := false # SCOPE_GAME: the performance overlay is on (main.gd hands it over; the button names the next state)
var slot_started := false # SCOPE_SAVE: the slot already holds a game; opened from the slot list (not in a game) it is a view only
var slot_title := "" # SCOPE_SAVE: "Game 3 · Together" (the slot list's words), said at the top of the page
var bundle: ReportBundle = null # the report and restore logic over the app's library; main.gd hands it its own, a screen opened alone makes one
var share_plugin: Object = null # the Android plugin (the checks hand a fake one); null = the singleton, if there is one
var _seat := Seats.cur() # the seat whose screen this is (main builds it under its seat): later work runs as it (_in_seat)
var save_picker: Callable = Callable() # (file name, on_path) opens the system's save dialog; the checks replace it
var open_picker: Callable = Callable() # (filter text, on_path) opens the system's file dialog; the checks replace it
var about_box: VBoxContainer
var view: Dictionary = {}   # the client's settings (status.settings): guest, shared, reqs, mine
var controller_box: VBoxContainer
var pages: Dictionary = {}  # catalog page -> {scroll, box, note, field, sections, empty}
var secs: Dictionary = {}   # "page|letter" -> {page, id, node, header, body, title, entries}
var rows: Dictionary = {}   # option id -> {page, entry, node, show, reset, pending, busy}
var query := "" # the global search field's text
var level := "basic" # the options shown: basic or advanced (ui_prefs.gd, this device's)
var tools: HFlowContainer # above the page: the category and page drop-downs (compact), the global search and the level
var cat_list: VBoxContainer # compact: the categories as a list of rows, the first screen (no drop-down)
var cat_scroll: ScrollContainer # holds cat_list
var at_home := true # compact: the category list shows, not a page
var return_home := false # the search was started from the category list: emptying it goes back there
var rail_search: VBoxContainer # where the search field sits on a wide view (above the categories)
var _booting := true
var _compact := false # the size class of the last layout (_lay)
var _short := false # a rail in a short view (a phone sideways)
var _rules_head_on := false # the Rules header has something to show for the category shown
var search_field: LineEdit
var level_pick: OptionButton
var cat_buttons: VBoxContainer # the rail's categories, the one shown in the theme's accent
var rules_head: HBoxContainer # the Rules categories: which save file the rules are for (the lobby and the slot editor)
var search_page := -1 # the tab of the search results
var return_tab := 0 # the tab the search was started from
var regs: Array = [] # the cards of every option that is not a catalog rule: {key, node, label, page}
var heads: Array = [] # the headings inside a prefs page with the cards under each: {label, nodes}; a heading with no card shown hides

const UI_SECTION := "settings_ui" # in the cfg: which sections the player collapsed, per page (this device only)
const OPEN_MAX := 12              # a page with more live options than this starts with every section collapsed
const COLUMN_MIN := 380.0         # two columns of options when the page is at least twice this wide (an upright phone gets one)
const RAIL_WIDTH := 220.0         # the category rail of a medium or wider view


# Helpers that build the pages; each works on this screen's state.
var _nav: SettingsNav = SettingsNav.new(self)
var _rows: SettingsRows = SettingsRows.new(self)
var _voice: SettingsVoice = SettingsVoice.new(self)
var _reports: SettingsReports = SettingsReports.new(self)
var _controls: SettingsControls = SettingsControls.new(self)
var _cheats: SettingsCheats = SettingsCheats.new(self)
var _share: SettingsShare = SettingsShare.new(self)

func setup(s: Settings, c: ConfigFile, path: String, game_view: Dictionary = {}, game := false, touch_prefs: TouchPrefs = null, gamepad: Gamepad = null, partner_prefs: PartnerPrefs = null, overlay_prefs: OverlayPrefs = null, extras_prefs: ExtrasPrefs = null, sound_prefs: SoundPrefs = null) -> void:
	sound = sound_prefs if sound_prefs != null else SoundPrefs.new()
	settings = s
	extras = extras_prefs if extras_prefs != null else ExtrasPrefs.new()
	overlay = overlay_prefs if overlay_prefs != null else OverlayPrefs.new()
	partner = partner_prefs if partner_prefs != null else PartnerPrefs.new()
	prefs = touch_prefs if touch_prefs != null else TouchPrefs.new()
	pad_conf = gamepad
	if pad_conf == null: # a screen opened without the portal's controllers (the checks): its own, freed with it
		pad_conf = Gamepad.new()
		add_child(pad_conf)
	cfg = c
	config_path = path
	in_game = game
	view = game_view
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 12)
	UiPrefs.load_from(cfg, config_path)
	level = UiPrefs.settings_level()
	back_button = UI.button(Lang.t("Back"), _on_back)
	title_label = UI.label(Lang.t("Settings"), "TitleLabel", false)
	head = UI.sub_header(back_button, title_label)
	add_child(head)
	body = HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 16)
	add_child(body)
	# The pages: a TabContainer without its own tab row (on a phone that row ran past the screen and its overflow arrows were too
	# small to touch). They are turned by the rail (a medium or wider view) or by the drop-downs above the page (a compact one): both
	# are built once and shown or hidden by the size class (_lay), so what was typed and where the focus is stay put.
	rail = VBoxContainer.new()
	rail.name = "Rail"
	rail.custom_minimum_size.x = RAIL_WIDTH
	rail.add_theme_constant_override("separation", 8)
	back_slot = VBoxContainer.new()
	rail.add_child(back_slot)
	rail_search = VBoxContainer.new() # the search field sits here on a wide view (_lay)
	rail_search.name = "rail_search"
	rail.add_child(rail_search)
	rail_scroll = ScrollContainer.new()
	rail_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	rail_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rail_scroll.follow_focus = true
	var rail_box := VBoxContainer.new()
	rail_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rail_box.add_theme_constant_override("separation", 8)
	rail_scroll.add_child(rail_box)
	cat_buttons = VBoxContainer.new()
	cat_buttons.name = "Categories"
	cat_buttons.add_theme_constant_override("separation", 8)
	rail_box.add_child(cat_buttons)
	rail_sep = HSeparator.new() # the categories above, the pages of the chosen one below: two lists that look alike apart
	rail_sep.name = "rail_sep"
	rail_box.add_child(rail_sep)
	page_buttons = VBoxContainer.new()
	page_buttons.name = "Pages"
	page_buttons.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page_buttons.add_theme_constant_override("separation", 8)
	rail_box.add_child(page_buttons)
	UI.touch_scroll(rail_scroll)
	rail.add_child(rail_scroll)
	body.add_child(rail)
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 8)
	right.add_child(_build_tools())
	rules_head = HBoxContainer.new()
	rules_head.name = "rules_head"
	rules_head.add_theme_constant_override("separation", 12)
	right.add_child(rules_head)
	page_title = UI.label("", "HeadingLabel") # wraps: a long page name in German at the 32-unit heading size is wider than a small window
	right.add_child(page_title)
	var group := ButtonGroup.new()
	tabs = TabContainer.new()
	tabs.tabs_visible = false
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	UI.wrap_buttons_in(tabs)
	cat_scroll = ScrollContainer.new() # compact: the first screen, one row per category
	cat_scroll.name = "cat_scroll"
	cat_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	cat_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	cat_scroll.follow_focus = true
	cat_list = VBoxContainer.new()
	cat_list.name = "cat_list"
	cat_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cat_list.add_theme_constant_override("separation", 4)
	cat_scroll.add_child(cat_list)
	UI.touch_scroll(cat_scroll)
	right.add_child(cat_scroll)
	right.add_child(tabs)
	body.add_child(right)
	# the categories (their buttons and the compact drop-down)
	for cat in OptionMeta.CATEGORIES:
		if not CAT_PAGES.has(cat) or (cat == "Streaming" and not ObsControl.available()):
			continue
		var cb := UI.button(Lang.t(cat), func(): _pick_category(cat))
		cb.toggle_mode = true
		cb.theme_type_variation = "RailButton"
		cb.alignment = HORIZONTAL_ALIGNMENT_LEFT
		cb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		cb.name = "cat_" + cat
		cat_buttons.add_child(cb)
		var row := UI.list_row(Lang.t(cat), "", func(): _pick_category(cat), UI.label(">", "CaptionLabel", false))
		row.name = "row_" + cat
		cat_list.add_child(row)
	for page in [Settings.PAGE_COMMON, Settings.PAGE_CONVENIENCE, Settings.PAGE_CHEATS, PAGE_TOUCH, PAGE_CONTROLLER, PAGE_PARTNER, PAGE_OVERLAYS, PAGE_EXTRAS, PAGE_SOUND, PAGE_OBS, PAGE_ABOUT, PAGE_MYGAME, PAGE_GENERAL, PAGE_NETWORK, PAGE_SEARCH]:
		if page == PAGE_OBS and not ObsControl.available():
			var obs_note := _rows._note(Lang.t(Settings.why_text(["android"], "obs"))) # OBS exists on desktop only (obs_control.gd): no page on Android, one word instead
			obs_note.name = "why_obs"
			obs_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			rail.add_child(obs_note) # under the page buttons, not one of them (the rail's buttons are one per page)
			continue
		var at := page_buttons.get_child_count()
		var b := UI.button(Lang.t(SoundPrefs.page_text(page)), func(): tabs.current_tab = at)
		b.toggle_mode = true
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART # a long name wraps inside the rail instead of widening it
		b.button_group = group
		b.theme_type_variation = "RailButton"
		b.name = page
		page_buttons.add_child(b)
		if page == PAGE_SEARCH:
			search_page = at
			b.visible = false # reached by typing in the search, never by a button
		var scroll := ScrollContainer.new()
		scroll.name = page
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		scroll.follow_focus = true # a controller moves the focus: the page scrolls to it
		var box := VBoxContainer.new()
		box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box.add_theme_constant_override("separation", 10)
		scroll.add_child(box)
		UI.touch_scroll(scroll)
		tabs.add_child(scroll)
		if page in [Settings.PAGE_COMMON, Settings.PAGE_CONVENIENCE, Settings.PAGE_CHEATS, PAGE_MYGAME]:
			pages[page] = {"scroll": scroll, "box": box, "note": null, "sections": null, "empty": null}
			scroll.resized.connect(_rows._set_columns.bind(page))
		if page == PAGE_CONTROLLER:
			controller_box = box
		_fill(page, box)
	# a controller came or went, a button was assigned. A method, not a lambda: the portal's Gamepad outlives this screen, and only a
	# method's connection is dropped when the screen is freed (a lambda would run on the freed screen at the next hot-plug: a crash)
	pad_conf.changed.connect(_on_pad_changed)
	pad_conf.last_input_changed.connect(_on_last_input)
	if scope == SCOPE_LOBBY: # no save file is chosen yet, so the rules page would be empty: the player's own options come first
		tabs.current_tab = page_buttons.get_node(NodePath(PAGE_MYGAME)).get_index()
	tabs.tab_changed.connect(_on_page)
	_on_page(tabs.current_tab)
	_booting = false
	_nav._gate()
	UI.on_class(self, _lay)
	pad_conf.focus.call_deferred(back_button) # a controller starts on Back


# The row above the page: on a compact width the page as a drop-down, the global search (its list of categories and its results) and the level
func _build_tools() -> Control:
	tools = HFlowContainer.new()
	tools.name = "tools"
	tools.add_theme_constant_override("h_separation", 8)
	tools.add_theme_constant_override("v_separation", 8)
	page_label = UI.label(Lang.t("Pages"), "CaptionLabel", false) # a compact view: the drop-down lists the pages of the category above
	page_label.name = "page_label"
	tools.add_child(page_label)
	page_pick = OptionButton.new()
	UI.scroll_popup(page_pick)
	page_pick.name = "page_pick"
	UI.speak_option(page_pick, page_label.text)
	page_pick.custom_minimum_size = Vector2(220, UITheme.MIN_BUTTON)
	page_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page_pick.clip_text = true
	page_pick.fit_to_longest_item = false
	page_pick.item_selected.connect(func(i: int): tabs.current_tab = page_pick.get_item_id(i)) # the id of an item is its tab
	tools.add_child(page_pick)
	search_field = UI.edit(Lang.t("Search settings"))
	search_field.name = "search"
	UI.speak(search_field, Lang.t("Search settings"))
	search_field.clear_button_enabled = true
	search_field.custom_minimum_size.x = 200
	search_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	search_field.text_changed.connect(_nav._on_query)
	tools.add_child(search_field)
	level_pick = OptionButton.new()
	UI.scroll_popup(level_pick)
	level_pick.name = "level_pick"
	UI.speak_option(level_pick, Lang.t("Level of detail"))
	level_pick.set_meta("opt_id", "ui/settings_level")
	level_pick.custom_minimum_size = Vector2(150, UITheme.MIN_BUTTON)
	for i in OptionMeta.LEVELS.size():
		level_pick.add_item(Lang.t(OptionMeta.LEVELS[i].capitalize()), i)
	level_pick.select(maxi(0, OptionMeta.LEVELS.find(level)))
	level_pick.item_selected.connect(func(i: int): set_level(OptionMeta.LEVELS[i]))
	tools.add_child(level_pick)
	return tools


# The level of detail (basic, advanced): stored with the other [ui] preferences, applied at once to every card
func set_level(v: String) -> void:
	_nav.set_level(v)


# A category: its first page (or the page last shown in it)
func _pick_category(cat: String) -> void:
	_nav._pick_category(cat)


func _voice_set(id: String, v: Variant) -> void:
	_voice._voice_set(id, v)


# The microphone test: the permission first (asked here too, the first time), then the bar follows the level until pressed again
func _voice_test_toggle() -> void:
	_voice._voice_test_toggle()


# Show the other game's settings (the held ones are written to their own section first)
func set_slot(n: int) -> void:
	_rows.set_slot(n)


const MIXED_LANGUAGE_NOTE := "The app and the game can speak different languages: the app's language is the one chosen here, while the game's own texts (menus, dialogue, item names) follow the language of the game itself."
const MACHINE_NOTE := "This translation was made by a machine and no native speaker has read it yet, so some texts may read oddly or be wrong. If you see one, use Report a translation in Settings > About."


func choose_theme(id: String) -> void:
	_rows.choose_theme(id)


func set_ui_size(id: String) -> void:
	_rows.set_ui_size(id)


# Stores the language choice ("auto" or a code) with the other prefs, switches the table and tells main.gd to rebuild
func set_language(pref: String) -> void:
	_rows.set_language(pref)


# The name of the page shown (a page id, not its translation)
func current_page() -> String:
	return _nav._page_at(tabs.current_tab)


# The page shown: its category's rail button and its own button in the accent, its name above the options and in the drop-downs
func _on_page(i: int) -> void:
	var name := _nav._page_at(i)
	var cat := _nav._cat_of(name)
	for b: Button in page_buttons.get_children():
		var on := b.get_index() == i
		b.set_pressed_no_signal(on)
		b.theme_type_variation = "RailButtonOn" if on else "RailButton"
	for cb: Button in cat_buttons.get_children():
		var on: bool = cb.name == "cat_" + cat
		cb.set_pressed_no_signal(on)
		cb.theme_type_variation = "RailButtonOn" if on else "RailButton"
	# the pages of this category only: the rail's page buttons and the compact page drop-down
	var mine: Array = CAT_PAGES.get(cat, [])
	page_pick.clear()
	for b: Button in page_buttons.get_children():
		var in_cat: bool = b.name in mine
		if in_cat:
			page_pick.add_item(Lang.t(SoundPrefs.page_text(str(b.name))), b.get_index())
			if b.get_index() == i:
				page_pick.select(page_pick.item_count - 1)
	_sync_pages()
	page_title.text = Lang.t(SoundPrefs.page_text(name)) if i != search_page else Lang.t("Search results")
	_fill_rules_head(cat)
	# a page was opened (the category list is the first screen of a compact view only). Not before the screen is ready: setup() may run
	# outside the tree, and the TabContainer then reports its starting page only as it enters (show_page() says so by itself)
	if not _booting and is_node_ready():
		at_home = false
	_sync_home()


# The pages of the chosen category: buttons in the rail, except where the rail is too short to show them under the categories (they would
# start out of sight, with nothing to say they are there): the drop-down above the page has them, and the rail shows the chosen category.
func _sync_pages() -> void:
	var cat := _nav._cat_of(_nav._page_at(tabs.current_tab))
	var mine: Array = CAT_PAGES.get(cat, [])
	rail_sep.visible = mine.size() > 1 and not _short
	for b: Button in page_buttons.get_children():
		b.visible = b.name in mine and rail_sep.visible
	var on := cat_buttons.get_node_or_null(NodePath("cat_" + cat)) as Control
	if _short and on != null and is_inside_tree():
		_show_in_rail.call_deferred(on)
	if rail_sep.visible and is_inside_tree(): # the chosen category's pages come whole into view, the last one too
		_show_in_rail.call_deferred(page_buttons)
	if on != null and cat == "Help and about":
		_wire_about.call_deferred(on)


# Right from the Help and about category goes to the page's first button. The page begins with long text, so by geometry alone the
# key went to the level picker at the top, and no arrow or D-pad led down from there.
func _wire_about(cat_button: Control) -> void:
	if not is_instance_valid(cat_button) or not cat_button.is_inside_tree():
		return
	cat_button.focus_neighbor_right = NodePath()
	if about_box == null or not about_box.is_visible_in_tree():
		return
	for b: BaseButton in about_box.find_children("*", "BaseButton", true, false):
		if b.is_visible_in_tree() and not b.disabled and b.focus_mode == Control.FOCUS_ALL:
			cat_button.focus_neighbor_right = cat_button.get_path_to(b)
			return


# Its place is known once the rail is laid out, a frame later; a signal and not an await, so a page closed meanwhile is left alone
func _show_in_rail(b: Control) -> void:
	if is_inside_tree(): # its place is known once the rail is laid out; a connection, not an await: it goes with a closed screen
		var go := _rail_to.bind(b.get_instance_id())
		if not get_tree().process_frame.is_connected(go):
			get_tree().process_frame.connect(go, CONNECT_ONE_SHOT)


func _rail_to(id: int) -> void:
	var b := instance_from_id(id) as Control
	if b != null and b.is_visible_in_tree():
		rail_scroll.ensure_control_visible(b)


# The first screen of a compact view is the list of categories; opening one shows its page. Everything the home screen hides or shows
# is set here from at_home and the size class, so nothing is built twice: the list, the page, the title in the bar, the page drop-down
# of a category with several pages and the Rules header.
func _sync_home() -> void:
	var home: bool = _compact and at_home
	cat_scroll.visible = home
	tabs.visible = not home
	rules_head.visible = _rules_head_on and not home
	page_pick.visible = (_compact or _short) and not home and page_pick.item_count > 1
	page_label.visible = page_pick.visible and _compact # a short row has no room for it: the drop-down says the page
	search_field.visible = not _compact or home or query != "" # a phone: inside a page the options get its row; the list one step back has it
	var name := _nav._page_at(tabs.current_tab)
	if home or name != PAGE_NETWORK:
		_voice.stop_test()
	if not _compact or home:
		title_label.text = Lang.t("Settings")
	elif tabs.current_tab == search_page:
		title_label.text = Lang.t("Search results")
	else:
		title_label.text = Lang.t(_nav._cat_of(name))


# Back: a compact view inside a category goes to the category list, anything else leaves Settings
func _on_back() -> void:
	if _compact and not at_home:
		if query != "":
			search_field.text = ""
			query = ""
		var left := _nav._cat_of(_nav._page_at(tabs.current_tab if tabs.current_tab != search_page else return_tab))
		at_home = true
		_sync_home()
		var row := cat_list.get_node_or_null(NodePath("row_" + left))
		if row != null:
			row.grab_focus.call_deferred()
		return
	closed.emit()


# The Rules categories (before a game): which save file they are for. A pick opens that save's own settings.
func _fill_rules_head(cat: String) -> void:
	for c in rules_head.get_children():
		rules_head.remove_child(c)
		c.queue_free()
	_rules_head_on = cat == "Rules" and scope != SCOPE_GAME
	rules_head.visible = _rules_head_on and not (_compact and at_home)
	if not _rules_head_on:
		return
	rules_head.add_child(UI.label(Lang.t("Settings for"), "DimLabel", false))
	var pick := OptionButton.new()
	UI.scroll_popup(pick)
	pick.name = "save_pick"
	UI.speak_option(pick, Lang.t("Settings for"))
	pick.custom_minimum_size = Vector2(220, UITheme.MIN_BUTTON)
	pick.clip_text = true
	pick.fit_to_longest_item = false
	pick.add_item(Lang.t("Choose a save file"), 0)
	for c in save_choices:
		pick.add_item(str(c.title), int(c.slot))
	var at := 0
	for k in pick.item_count:
		if scope == SCOPE_SAVE and pick.get_item_id(k) == save_slot and k > 0:
			at = k
	pick.select(at)
	pick.item_selected.connect(func(k: int):
		if pick.get_item_id(k) > 0 and not (scope == SCOPE_SAVE and pick.get_item_id(k) == save_slot):
			save_chosen.emit(pick.get_item_id(k)))
	rules_head.add_child(pick)
	var profile_box := VBoxContainer.new()
	rules_head.add_child(profile_box) # the profile a new game starts with, a device pref kept with the rules it chooses
	_controls._pref_rows(profile_box, UiPrefs.rows(["default_profile"]), UiPrefs.get_value, UiPrefs.set_value, "ui/", Settings.PAGE_COMMON)


# Opens on the page named `page` (the home screen's crash notice opens About)
func show_page(page: String) -> void:
	var n := page_buttons.get_node_or_null(NodePath(page))
	if n != null:
		tabs.current_tab = n.get_index()
		at_home = false
		_sync_home()


# The Gamepad's signals come from the engine's input flush, with no seat set (a shell hosts several): the page is rebuilt as its own seat
func _on_pad_changed() -> void:
	_in_seat(_redraw_controller)


# `f` runs as this screen's seat, then the seat that was running is put back. A signal from outside a seat's input or frame, a deferred
# call and a timer run with no seat set (or another one); without this they read the language, prefs and window number of seat 1.
func _in_seat(f: Callable) -> void:
	var keep := Seats.current
	Seats.current = _seat
	f.call()
	Seats.current = keep


# call_deferred, as this screen's seat (_in_seat)
func _later(f: Callable) -> void:
	_in_seat.call_deferred(f)


func _redraw_controller() -> void:
	# The page is redrawn from scratch (a pad came, a box was ticked). Emptying the box shrinks it, which clamps the scroll to the top, and the
	# controller's deferred focus then scrolls to wherever it lands: the page jumped. So the box keeps its height while it is rebuilt, and the
	# scroll position and the focused control (a ticked box) are put back once the new rows are laid out.
	var sc := controller_box.get_parent() as ScrollContainer
	var at := sc.scroll_vertical if sc != null else 0
	var kept := Gamepad.focus_key(controller_box)
	controller_box.custom_minimum_size.y = controller_box.size.y
	_fill(PAGE_CONTROLLER, controller_box)
	_restore_page.call_deferred(sc, at, kept)


func _restore_page(sc: ScrollContainer, at: int, kept: String) -> void:
	if not is_instance_valid(sc) or not is_instance_valid(controller_box) or not is_inside_tree():
		return
	await get_tree().process_frame
	if not is_instance_valid(sc) or not is_instance_valid(controller_box):
		return
	controller_box.custom_minimum_size.y = 0.0
	sc.scroll_vertical = at
	var f := controller_box.find_child(kept, true, false) if kept != "" and not kept.begins_with("@") else null
	if f is BaseButton and f.is_visible_in_tree() and f.focus_mode != Control.FOCUS_NONE:
		f.grab_focus()
	await get_tree().process_frame
	if is_instance_valid(sc):
		sc.scroll_vertical = at


func _on_last_input() -> void:
	if last_input_label != null and is_instance_valid(last_input_label):
		_in_seat(func(): last_input_label.text = _last_input_text())


func _last_input_text() -> String:
	var what := pad_conf.last_input if pad_conf.last_input != "" else Lang.t("none yet")
	if pad_conf.devices.size() > 1 and pad_conf.devices.has(pad_conf.last_input_device): # which of the pads it was
		what = Lang.t("%s (controller %d)") % [what, pad_conf.number_of(pad_conf.last_input_device)]
	return Lang.t("Last input: %s") % what


# A controller: B (ui_cancel) goes back, the shoulders turn the pages. While a button is being assigned every press belongs to that.
func _input(event: InputEvent) -> void:
	if not event is InputEventJoypadButton or not event.pressed or pad_conf.listening != "" or pad_conf.key_listening:
		return
	if not pad_conf.listens_to(event.device): # another window's controller
		return
	if ChoiceDialog.current(self) != null: # a question over the page takes the pad (choice_dialog.gd): no page turns under it
		return
	if event.is_action("ui_cancel"):
		_on_back()
	elif event.button_index == JOY_BUTTON_LEFT_SHOULDER or event.button_index == JOY_BUTTON_RIGHT_SHOULDER:
		_step_page(1 if event.button_index == JOY_BUTTON_RIGHT_SHOULDER else -1)
	else:
		return
	get_viewport().set_input_as_handled()


# The shoulders: the next or previous page in the rail's order (categories and their pages), the search results aside
func _step_page(dir: int) -> void:
	var order: Array = []
	for cat in OptionMeta.CATEGORIES:
		if CAT_PAGES.has(cat) and (cat != "Streaming" or ObsControl.available()):
			order.append_array(CAT_PAGES[cat])
	var at := order.find(current_page())
	if at < 0:
		at = order.find(_nav._page_at(return_tab))
	show_page(order[clampi(at + dir, 0, order.size() - 1)])


# Keeps the screen inside the phone's safe area and, on a wide window, a readable width in the middle (the rail and a page of
# options; on a compact view the page takes the whole width).
const MAX_WIDTH := 1200.0 # the frame of the screen on a very wide window (the spec: up to 1200)

func _ready() -> void:
	_fit()
	get_window().size_changed.connect(_fit)


# Out of the tree there is no view to measure; the window may have changed meanwhile, so it is fitted again on the way back
func _notification(what: int) -> void:
	if what == NOTIFICATION_ENTER_TREE and is_node_ready():
		_fit()


func _fit() -> void:
	if not is_inside_tree():
		return
	var view := get_viewport_rect().size
	var m := SafeFrame.margins(DisplayServer.get_display_safe_area(), DisplayServer.screen_get_size(), Vector2(DisplayServer.window_get_size()),
		view, OS.has_feature("mobile"))
	var extra := maxf(0.0, (view.x - MAX_WIDTH) / 2.0)
	offset_left = m[0] + extra
	offset_top = m[1]
	offset_right = -m[2] - extra
	offset_bottom = -m[3]


# The layout of the size class:
# - compact (a phone upright): the first screen is the list of categories (rows, no drop-down); a category opens its page under the
#   56-unit bar [Back] [the category], the page drop-down above the page when the category has several; Back goes to the list;
# - medium and wider: the search and the rail of categories on the left, the page named and its options on the right;
# - short as well (a phone sideways, under 480 units tall): Back moves to the top of the rail and the bar goes, so the page has the
#   whole height.
# Everything is built once and only shown, hidden or moved here, so a typed value, the page and the focus survive a class change.
func _lay(cls: Dictionary) -> void:
	var focus := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	_compact = cls.width == UIScale.COMPACT
	_short = not _compact and cls.short
	page_pick.custom_minimum_size.x = 185.0 if _short else 220.0 # short: "Touch controls" in whole, before the search's hint
	var side_back: bool = not _compact and cls.short
	head.visible = not side_back
	rail.visible = not _compact
	page_title.visible = not _compact and not cls.short
	var home: Control = back_slot if side_back else head
	if back_button.get_parent() != home:
		back_button.reparent(home, false)
		home.move_child(back_button, 0)
		if focus == back_button:
			back_button.grab_focus.call_deferred()
	# the search: above the categories on a wide view, in the row above the page on a compact or a short one
	var in_rail: bool = not _compact and not cls.short
	var slot: Control = rail_search if in_rail else tools
	if search_field.get_parent() != slot:
		search_field.reparent(slot, false)
		if not in_rail:
			tools.move_child(search_field, 1)
		if focus == search_field:
			search_field.grab_focus.call_deferred()
	search_field.custom_minimum_size.x = 0.0 if in_rail else (85.0 if _short else 200.0) # short: one row with the drop-down and the level
	# Up from the first category reaches the search box above it (left to the geometry, the rail's scroll made it skip to Back)
	_wire_search_focus(in_rail)
	_sync_pages()
	_sync_home()
	if focus != null and focus != back_button and focus != search_field and not focus.is_visible_in_tree(): # its twin in the other layout takes the focus
		var twin: Control = cat_list.get_child(0) as Control if _compact else cat_buttons.get_child(0) as Control
		if twin != null:
			twin.grab_focus.call_deferred()


# Up from the first category reaches the search box above it. Left to the geometry, the rail's scroll made the key skip to Back.
# A node path needs both nodes in the tree: a layout run before that waits for it.
func _wire_search_focus(in_rail: bool) -> void:
	var first_cat := cat_buttons.get_child(0) as Control if cat_buttons.get_child_count() > 0 else null
	if first_cat == null:
		return
	if not (first_cat.is_inside_tree() and search_field.is_inside_tree()):
		if not tree_entered.is_connected(_wire_search_focus_later):
			tree_entered.connect(_wire_search_focus_later.bind(in_rail), CONNECT_ONE_SHOT | CONNECT_DEFERRED)
		return
	first_cat.focus_neighbor_top = first_cat.get_path_to(search_field) if in_rail else NodePath()
	search_field.focus_neighbor_bottom = search_field.get_path_to(first_cat) if in_rail else NodePath() # the rail may be scrolled down


func _wire_search_focus_later(in_rail: bool) -> void:
	_wire_search_focus(in_rail)


# True while this player is the guest of a room whose host has answered: the shared settings are not theirs to change
func is_guest() -> bool:
	return in_game and view.get("guest", false) == true


# The client's settings changed (a new status line): the rows show the host's values and the pending requests, in place (the search
# text, the scroll and a slider being dragged are left alone)
func refresh(new_view: Dictionary) -> void:
	view = new_view
	var note: Label = pages.get(Settings.PAGE_COMMON, {}).get("note")
	if note != null:
		note.text = _common_note()
	for id in rows:
		_rows._sync_row(rows[id])
	if rows.has("rnd_ours"):
		_apply_filter(rows["rnd_ours"].page) # a guest sees the host's choice, so the swap follows it
		if _cheats._rnd_closed() != profiles_closed:
			_cheats._rebuild_profiles_card()


func _pending(id: String) -> Variant:
	for q in view.get("mine", []):
		for it in (q.get("items") if q.get("items") is Array else [q]): # a request may list several rules (a profile)
			if it.get("k", "") == id:
				return it.get("v")
	return null


func _common_note() -> String:
	var t := Lang.t("Shared with your partner: the host's choice counts for both games. These do not mark the save.")
	if is_guest():
		t = Lang.t("Shared with your partner. The host decides: these are the host's values, and a change you make is sent to them as a request.")
	var n := int(view.get("modified", 0))
	if in_game and n > 0: # a Challenge rule changed after the game started, with both players' consent
		t += (Lang.t(" This run is marked MODIFIED (%d Challenge rule change after the start).") if n == 1 else Lang.t(" This run is marked MODIFIED (%d Challenge rule changes after the start).")) % n
	return t


func _fill(page: String, box: VBoxContainer) -> void:
	var kept := Gamepad.focus_key(box) if page == PAGE_CONTROLLER else "" # the page is redrawn under a controller's focus
	for c in box.get_children():
		box.remove_child(c) # out of the tree now: a refresh must not leave the old rows standing beside the new ones
		c.queue_free()
	match page:
		Settings.PAGE_COMMON:
			if scope == SCOPE_LOBBY:
				box.add_child(UI.label(Lang.t("A save file's rules are set in that save file: pick one above."), "DimLabel"))
				_rows._fill_catalog(page, box)
				return
			if scope == SCOPE_SAVE and not in_game:
				var head_note := UI.label(slot_title, "HeadingLabel")
				head_note.name = "slot_title"
				box.add_child(head_note)
				box.add_child(_rows._note(Lang.t("These rules belong to this save file only. Every change is saved at once.") if not read_only \
					else Lang.t("This save file already holds a save: its rules are shown but cannot be changed here. Delete the save file or start a new one with the same rules to change them.")))
			else:
				box.add_child(UI.label(Lang.t("These rules apply when a game starts. The room's host decides the shared ones."), "DimLabel"))
			if not read_only:
				box.add_child(_cheats._profiles_card())
			var hack := _cheats._hack_card()
			if hack != null:
				box.add_child(hack)
			var spoiler := _cheats._spoiler_button()
			if spoiler != null:
				box.add_child(spoiler)
			var note := _rows._note(_common_note())
			box.add_child(note)
			pages[page].note = note
			if settings.is_alone(): # the pair's rules are left out of the player's own slot, with one word
				var alone_note := _rows._note(settings.why("partner_rules"))
				alone_note.name = "why_partner_rules"
				box.add_child(alone_note)
			_rows._fill_catalog(page, box)
		Settings.PAGE_CONVENIENCE:
			box.add_child(_rows._note(Lang.t("Conveniences. They do not mark the save.")))
			if scope == SCOPE_LOBBY:
				box.add_child(_rows._note(Lang.t("Conveniences are set in each save file.")))
			_rows._fill_catalog(page, box)
		Settings.PAGE_CHEATS:
			_cheats._fill_cheats(box)
		PAGE_TOUCH:
			_controls._fill_touch(box)
		PAGE_SOUND:
			box.add_child(_rows._note(Lang.t("These settings are kept on this device only.")))
			_controls._pref_rows(box, SoundPrefs.catalog(), sound.value, _controls._change_sound, "sound/", PAGE_SOUND)
			_controls._pref_rows(box, SoundPrefs.for_device(VideoPrefs.catalog()), VideoPrefs.value, VideoPrefs.set_value, "video/", PAGE_SOUND)
			_controls._pref_rows(box, SoundPrefs.for_device(AudioPrefs.catalog()), AudioPrefs.value, AudioPrefs.set_value, "audio/", PAGE_SOUND)
		PAGE_CONTROLLER:
			box.add_child(_controls._experimental("controller"))
			_controls._fill_controller(box)
			if kept != "":
				pad_conf.focus.call_deferred(box, kept)
		PAGE_PARTNER:
			box.add_child(_rows._note(Lang.t("The partner indicator: a small pill at the top with an arrow and the zone your partner is in. Yours only: nothing here is sent to your partner.")))
			_controls._pref_rows(box, PartnerPrefs.CATALOG, partner.value, _controls._change_partner, "partner/", PAGE_PARTNER)
		PAGE_OVERLAYS:
			_controls._fill_overlays(box)
		PAGE_EXTRAS:
			box.add_child(_rows._note(Lang.t("Extras for this player and this device: all off until you turn one on, and none changes the game's rules. The ones that show your partner's data work only while you are in a room together.")))
			_controls._pref_rows(box, ExtrasPrefs.on_page(PAGE_EXTRAS), extras.value, _change_extras, "extras/", PAGE_EXTRAS)
		PAGE_OBS:
			box.add_child(_controls._experimental("stream"))
			ObsPage.fill(box, func(): _later(_fill.bind(PAGE_OBS, box)))
		PAGE_ABOUT:
			_reports._fill_about(box)
		PAGE_MYGAME:
			_rows._fill_mygame(box)
		PAGE_GENERAL:
			_rows._fill_general(box)
		PAGE_NETWORK:
			_rows._fill_network(box)


# ---- send a report, restore a report, import a save ---------------------------------------------------------------------------------

func _bundle() -> ReportBundle:
	return _reports._bundle()


# One button, and a short sentence first that says what goes
func send_report() -> void:
	_reports.send_report()


# A picked bundle: checked, then the confirmation that names what it replaces. Nothing changes before the OK.
func restore_from(path: String) -> void:
	_reports.restore_from(path)


# The file is checked, then the player says which game it goes to (it is not obvious: all are saves of this game), then the confirmation
# names its kind. slot 0 = ask. Any of the six places takes either kind: the player picks a game that exists (its record has the kind) or a new
# one of a kind, which takes the first free place (`kind` then names it, and the plan records it in that slot's record).
func sav_from(path: String, slot := 0, kind := "", anyway := false) -> void:
	_reports.sav_from(path, slot, kind, anyway)


# Several players on one PC (desktop only, seats.gd): which controllers this window listens to, and another window for another player
func _fill_windows(box: VBoxContainer) -> void:
	_controls._fill_windows(box)


func _change_extras(id: String, v: Variant) -> void:
	_controls._change_extras(id, v)


# ---- the hack's own configuration (hack_cfg.gd) ----------------------------------------------------------------


# ---- profiles, export and import (profiles.gd; docs/settings.md) ------------------------------------------------------------------


var profiles_closed := false # _rnd_closed() when the profiles card was built


# A confirmation with a scrolling list: head, the lines, and what the OK button says. on_ok runs on OK.
func _confirm(node_name: String, title_text: String, head: String, lines: Array, ok_text: String, on_ok: Callable) -> Control:
	return _cheats._confirm(node_name, title_text, head, lines, ok_text, on_ok)


# The plan of a profile: what changes, what is skipped and why. Shared keys of a guest go to the host as requests.
func profile_plan(id: String) -> Dictionary:
	return _cheats.profile_plan(id)


var profile_grey: Callable # refreshes the profile picker's greyed-out items (they follow the options)


func profile_now_text() -> String:
	return _cheats.profile_now_text()


func _ask_profile(id: String) -> void:
	_cheats._ask_profile(id)


# Every change of a plan, the way a change on the page would go: a guest's shared ones become requests
func apply_changes(changes: Array) -> void:
	_cheats.apply_changes(changes)


func _export_dialog() -> void:
	_share._export_dialog()


# The "MJ1:" string of this player's configuration (what differs from the defaults; the cheats only with cheat mode on)
func export_string(label: String) -> String:
	return _share.export_string(label)


func _refill_page(page: String) -> void:
	_share._refill_page(page)


# kept/message: the text that was pasted and what is wrong with it, when it is shown again (the reason sits right under the field)
func _import_dialog(kept := "", message := "") -> void:
	_share._import_dialog(kept, message)


# A pasted string (or plain JSON): checked, then shown as a list of changes to confirm. Nothing changes before the OK.
func import_text(t: String) -> void:
	_share.import_text(t)


# ---- the catalog pages: search, collapsible sections, one card per option ---------------------------------------------------------


# The slot already holds a game and this page was opened from the slot list: everything is shown, nothing changes
var read_only: bool:
	get:
		return scope == SCOPE_SAVE and not in_game and slot_started


func _collapsed(page: String, id: String) -> bool:
	return _rows._collapsed(page, id)


func _ui_key(page: String, id: String) -> String:
	return _rows._ui_key(page, id)


func _toggle_section(page: String, id: String) -> void:
	_rows._toggle_section(page, id)


# What the search field says: options whose label or name holds the text stay (their section opens whatever the player collapsed);
# the other options and the sections left without any are hidden. Empty text: the sections as the player left them.
func _apply_filter(page: String) -> void:
	_rows._apply_filter(page)


func _commit(r: Dictionary, v: Variant) -> void:
	_rows._commit(r, v)


func _ask_reset_page(page: String) -> void:
	_rows._ask_reset_page(page)


func _change(id: String, v: Variant) -> void:
	_rows._change(id, v)


# ---- a limited option explains itself --------------------------------------------------


