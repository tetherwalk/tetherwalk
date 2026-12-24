# SPDX-License-Identifier: GPL-3.0-or-later

## The Help page: how to do what you came for and what to do when it does not work, opened from the lobby's Help, from a refused file's notice (at
## its own topic), from Settings > About > Help and from the options menu's Help, also in the middle of a game. One card per topic, all folded, so the closed page is its own index.
## Opened from a game the first topic is the one about a game that waits, else the one about playing with a friend. The steps reuse the
## strings of the screens they talk about, with the button's own string as the parameter, so they cannot drift apart; the old tutorial's
## lines (tutorial.gd build_screens, the same ones the setup assistant uses) are all kept, spread over the topics. A Back button closes
## it; Esc, B and the Android back button do the same.
extends Control

signal closed

const Lang := preload("res://lang.gd")
const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")
const Gamepad := preload("res://gamepad.gd")
const Tutorial := preload("res://tutorial.gd")
const FileGuess := preload("res://file_guess.gd")
const Seats := preload("res://seats.gd")
const SoundPrefs := preload("res://sound_prefs.gd")
const BetaNotice := preload("res://beta_notice.gd")

const WIDTH := 720

var back_button: Button
var cards: Array = [] # in the order shown
var _heads := {} # id -> the card's own button
var _bodies := {} # id -> the folded part
var _scroll: ScrollContainer
var start_topic := "" # set before it enters the tree: that topic opens by itself instead of the first one taking the focus


func setup(device_kinds: Array, key_map: Dictionary, in_game := false) -> void:
	name = "help_page"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var pg := UI.page(WIDTH + 40, 8)
	_scroll = pg[0].get_child(0)
	pg[0].remove_child(_scroll)
	var frame := VBoxContainer.new()
	frame.add_theme_constant_override("separation", 12)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 12)
	back_button = UI.button(Lang.t("Back"), back)
	back_button.name = "help_back"
	top.add_child(back_button)
	var title := UI.label(Lang.t("Help"), "HeadingLabel")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	top.add_child(title)
	frame.add_child(top)
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	frame.add_child(_scroll)
	pg[0].add_child(frame)
	add_child(pg[0])
	for t: Dictionary in topics(device_kinds, key_map, in_game):
		var id: String = t.id
		var card := UI.card("")
		card[0].name = "help_%s" % id
		var head := UI.button(t.title, toggle.bind(id))
		head.name = "topic_%s" % id
		head.icon = UITheme.chevron(false)
		card[1].add_child(head)
		_heads[id] = head
		var body := VBoxContainer.new()
		body.add_theme_constant_override("separation", 8)
		body.visible = false
		_fill(body, t.items)
		card[1].add_child(body)
		_bodies[id] = body
		pg[1].add_child(card[0])
		cards.append(card[0])


func _ready() -> void:
	if start_topic != "": # after whoever opened the page has placed its own focus
		_open_start.call_deferred()
	elif not _heads.is_empty():
		_focus_first.call_deferred()


func _focus_first() -> void:
	if is_visible_in_tree():
		_heads.values()[0].grab_focus(_for_a_finger()) # no ring for a finger


func _open_start() -> void:
	if not is_visible_in_tree():
		return
	open(start_topic)
	_heads[start_topic].grab_focus(_for_a_finger())


static func _for_a_finger() -> bool:
	return DisplayServer.is_touchscreen_available() and Input.get_connected_joypads().is_empty()


func is_open(id: String) -> bool:
	return _bodies[id].visible


## A topic's button: folds it, or opens it
func toggle(id: String) -> void:
	if not is_open(id):
		open(id)
		return
	_bodies[id].visible = false
	_heads[id].icon = UITheme.chevron(false)


## The topic unfolds, takes the focus and comes to the top of the view
func open(id: String) -> void:
	_bodies[id].visible = true
	_heads[id].icon = UITheme.chevron(true)
	var was := get_viewport().gui_get_focus_owner()
	_heads[id].grab_focus(was == null or not was.has_focus(true)) # a ring only for who had one
	for i in 2: # the unfolded text takes its height
		await get_tree().process_frame
		if not is_inside_tree():
			return
	var card: Control = _heads[id].get_parent().get_parent()
	_scroll.scroll_vertical += roundi(card.get_global_rect().position.y - _scroll.get_global_rect().position.y)


# Each paragraph and step takes the focus, so a pad or the arrows read a topic taller than the view line by line
func _fill(body: VBoxContainer, items: Array) -> void:
	var n := 0
	for item: Array in items:
		var text: String = item[1]
		if item[0] == "head":
			n = 0
			body.add_child(UI.label(text, "RowTitleLabel"))
			continue
		if item[0] == "step":
			n += 1
			text = "%d. %s" % [n, text]
		var l := UI.label(text)
		l.focus_mode = Control.FOCUS_ALL
		l.focus_entered.connect(l.queue_redraw)
		l.focus_exited.connect(l.queue_redraw)
		l.draw.connect(func():
			if l.has_focus(true):
				l.draw_style_box(UITheme.focus_box(), Rect2(Vector2.ZERO, l.size)))
		body.add_child(l)


## [{id, title, items}], each item [kind, text] with kind "head", "line" or "step", in the order shown
static func topics(device_kinds: Array, key_map: Dictionary, in_game: bool) -> Array:
	var old := {}
	for s: Dictionary in Tutorial.build_screens(device_kinds, key_map):
		old[s.id] = s.lines.map(func(line: String) -> Array: return ["line", line])
	var friend: Array = old.rooms + [["line", Lang.t("Player 1 is the one who starts the game, Player 2 the one who joins.")],
		["head", Lang.t("Host a game")],
		_choose(Lang.t("New game")),
		_choose(Lang.t("Together with a partner")),
		_choose(Lang.t("Create")),
		_choose(Lang.t("Start the game")),
		["line", Lang.t("Your partner needs this same game, in the same language.")],
		["line", Lang.t("You can start before your partner joins: the code stays in the menu, under Room.")],
		["head", Lang.t("Join a game")],
		_choose(Lang.t("Join with a code")),
		["step", Lang.t("Type the code the other device shows.")],
		_choose(Lang.t("Join")),
		["step", Lang.t("Press Join game to enter.")],
		["line", Lang.t("Playing from two homes? Both join the same virtual network: How to play from two homes shows the steps.")]]
	if Seats.supported() and not SoundPrefs.on_phone(): # a PC: one window can hold both players
		friend += [["head", Lang.t("Two players in one window")],
			_choose(Lang.t("Settings")),
			_choose(Lang.t("Controls")),
			_choose(Lang.t("Controller")),
			_choose(Lang.t("Two players in one window")),
			_choose(Lang.t("Play together on this PC"))]
	var not_found: Array = [
		["step", Lang.t("A new game, or reopening the app, makes a new code: ask your partner for the one on their screen now.")],
		["step", Lang.t("Check that both devices are on the same Wi-Fi.")],
		["step", Lang.t("Ask your partner to choose Start the game on the host.")],
		_choose(Lang.t("Look again")),
		["step", Lang.t("If the host created a new game, its Wi-Fi changed: choose Cancel and scan its new code.")],
		["step", Lang.t("If the other phone made a hotspot, scan its QR instead: the code alone cannot find it.")],
		["step", Lang.t("Check that no firewall blocks the game.")],
		["step", Lang.t("On a Windows host, search Windows for \"Allow an app through Windows Firewall\" and tick Tetherwalk under both Private and Public.")]]
	var waits: Array = [
		["line", Lang.t("In the game's Menu, choose %s: it says what is being waited for.") % Lang.t("We are stuck")],
		["line", Lang.t("“Link standby...” in a battle means the game is waiting for your partner's choice.")],
		["step", Lang.t("Both of you stand at the spot where you got stuck and try again.")],
		["step", "%s %s" % [Lang.t("You are far from each other."), Lang.t("Choose %s.") % Lang.t("Go to my partner")]],
		["step", "%s %s" % [Lang.t("Your partner is waiting for your answer."), Lang.t("Choose %s.") % Lang.t("Requests from your partner")]],
		["step", "%s > %s" % [Lang.t("Story moments"), Lang.t("Ask first: the partner accepts before either goes on")]],
		["step", Lang.t("Last: both of you close the game and choose Continue.")],
		["head", Lang.t("The game is slow, or my partner moves late")],
		["line", Lang.t("If only your partner moves late, it is the connection: stay near the router and stop downloads and videos on that Wi-Fi, or let one phone make a hotspot for the other.")],
		["line", Lang.t("If your own game is slow, close the other apps and turn off the battery saver.")],
		["line", Lang.t("Your partner plays slower: you both play at the same speed while you can see each other") + "."]]
	var start: Array = key_map.keys().filter(func(code: int) -> bool: return key_map[code] & Gamepad.BITS["Start"])
	var saves: Array = [
		["head", Lang.t("Saves")],
		["line", Lang.t("Save from the game's own menu (START > SAVE): it goes into that save file. Autosave also keeps checkpoints here.")],
		["line", Lang.t("Both games save together: after a story moment, at a story door, every 5 minutes and after a save in the game. A load loads both games. The game as it was stays in the Saves list if you are walking around freely.")],
		["head", Lang.t("Copy made when the game started")],
		_choose(Lang.t("Save files")),
		_choose(Lang.t("More")),
		_choose(Lang.t("Get a save back")),
		["head", Lang.t("Back up my games")],
		["line", BetaNotice.body().get_slice("\n\n", 1)], # the alpha notice's paragraph on what removing the app deletes
		_choose(Lang.t("Save files")),
		_choose(Lang.t("More")),
		_choose(Lang.t("Export this save (.sav)")),
		["line", Lang.t("Moving to another phone or PC: \"Copy all my games to a file...\" in Save files takes every game in one file, and \"Bring my games from a file...\" on the new device brings them back.")],
		["line", Lang.t("Choose %s.") % Lang.t("Import a save (.sav)...").trim_suffix("...")]]
	# whoever plays with a keyboard has no key called START to look for
	if "keyboard" in device_kinds and not start.is_empty():
		saves.insert(2, ["line", Lang.t("Keyboard: %s.") % (Lang.t("%s is %s") % [Tutorial.key_name(start[0]), "START"])])
	var file: Array = [
		["head", Lang.t("That file is not a ROM this app plays")],
		["line", Lang.t("It needs Pokémon Emerald, FireRed or LeafGreen, from your own cartridge.")]] + old.game + [
		["line", FileGuess.sentence("archive")],
		["line", FileGuess.zip_sentence("locked")],
		["line", FileGuess.zip_sentence("damaged")],
		["line", FileGuess.sentence("patch")],
		["line", FileGuess.sentence("save")],
		["line", FileGuess.sentence("language")],
		["line", FileGuess.sentence("other_game")],
		["line", Lang.t("Choose %s.") % Lang.t("See the supported dumps")],
		["head", Lang.t("That file could not be read")],
		["line", Lang.t("It may still be downloading, or be on a card that was removed.")]]
	var out: Array = [
		{"id": "friend", "title": Lang.t("Play with a friend"), "items": friend},
		{"id": "not_found", "title": Lang.t("It does not find my friend"), "items": not_found},
		{"id": "waits", "title": Lang.t("The game waits or stops"), "items": waits},
		{"id": "saves", "title": Lang.t("My games and saves"), "items": saves},
		{"id": "file", "title": Lang.t("My file is refused"), "items": file},
		{"id": "controls", "title": Lang.t("Controls"), "items": old.menu + old.keys},
		{"id": "rules", "title": Lang.t("Rules and options"), "items": old.family + old.together + old.decides + old.settings},
		{"id": "about", "title": Lang.t("About"), "items": old.welcome + old.before},
	]
	if in_game:
		out.push_front(out.pop_at(2))
	return out


static func _choose(button: String) -> Array:
	return ["step", Lang.t("Choose %s.") % button]


func back() -> void:
	closed.emit()


func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE and is_visible_in_tree():
		back()
		get_viewport().set_input_as_handled()


func _input(event: InputEvent) -> void:
	if event is InputEventJoypadButton and event.pressed and event.is_action("ui_cancel") and is_visible_in_tree():
		back()
		get_viewport().set_input_as_handled()
