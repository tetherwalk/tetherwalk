# SPDX-License-Identifier: GPL-3.0-or-later

# Navigation helpers of the settings screen: the category rail, the search field, the experience-level filter and the jump from a
# search hit to its option. Created by settings_screen.gd, which keeps the state and delegates here.
extends RefCounted

const Lang := preload("res://lang.gd")
const OptionMeta := preload("res://option_meta.gd")
const Settings := preload("res://settings.gd")
const SoundPrefs := preload("res://sound_prefs.gd")
const UI := preload("res://ui.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const SearchWords := preload("res://settings/search_words.gd")
const ACCENTED := "áàâäãéèêëíìîïóòôöõúùûüñçąćęłńśźżğışё"
const BARE := "aaaaaeeeeiiiiooooouuuuncacelnszzgisе"
const START_KEY := "ui/default_profile" # the starting settings of a new game: in the header of the rules, not on a page

var scr # the screen this helper works for


func _init(screen) -> void:
	scr = screen


# The level of detail (basic, advanced): stored with the other [ui] preferences, applied at once to every card
func set_level(v: String) -> void:
	if not OptionMeta.LEVELS.has(v):
		return
	scr.level = v
	UiPrefs.load_from(scr.cfg, scr.config_path)
	UiPrefs.set_value("settings_level", v)
	scr.level_pick.select(OptionMeta.LEVELS.find(v))
	_gate()


# Shows every card whose level the chosen one includes (each level includes the ones below it); the catalog pages do it in _apply_filter
func _gate() -> void:
	for page in scr.pages:
		scr._apply_filter(page)
	var live: Array = []
	for r in scr.regs:
		if is_instance_valid(r.node):
			r.node.visible = _level_ok(r.key)
			live.append(r)
	scr.regs = live
	scr._controls._sync_heads()
	if scr.search_page >= 0 and scr.tabs.current_tab == scr.search_page:
		_fill_search()


func _level_ok(key: String) -> bool:
	return not OptionMeta.has(key) or OptionMeta.shows_at(OptionMeta.level_of(key), scr.level)


# A card that is not a catalog rule (a device option, a hand-built row): kept so the level and the search reach it
# words: extra search words for a card the catalog does not describe (OptionMeta has no entry for it)
func _reg(key: String, node: Control, label: String, page: String, words := "") -> void:
	node.set_meta("opt_id", key)
	scr.regs.append({"key": key, "node": node, "label": label, "page": page, "words": words})
	node.visible = _level_ok(key)


func _cat_of(page: String) -> String:
	for cat in scr.CAT_PAGES:
		if page in scr.CAT_PAGES[cat]:
			return cat
	return ""


func _page_at(i: int) -> String:
	var b = scr.page_buttons.get_child(i) if i >= 0 and i < scr.page_buttons.get_child_count() else null
	return str(b.name) if b != null else ""


# A category: its first page (or the page last shown in it)
func _pick_category(cat: String) -> void:
	if scr.query != "":
		scr.search_field.text = ""
		scr.query = ""
	var want: Array = scr.CAT_PAGES.get(cat, [])
	var here = _page_at(scr.tabs.current_tab)
	if here in want and scr.tabs.current_tab != scr.search_page:
		scr._on_page(scr.tabs.current_tab)
		return
	if not want.is_empty() and scr.page_buttons.get_node_or_null(NodePath(want[0])) != null:
		scr.tabs.current_tab = scr.page_buttons.get_node(NodePath(want[0])).get_index()


# The search field: results replace the page while there is text, the page it was started from comes back when it is emptied
func _on_query(t: String) -> void:
	scr.query = t.strip_edges()
	if scr.query == "":
		if scr.tabs.current_tab == scr.search_page:
			scr.tabs.current_tab = scr.return_tab
			if scr.return_home:
				scr.at_home = true # started from the category list (compact): back to it
				scr._sync_home()
		return
	if scr.tabs.current_tab != scr.search_page:
		scr.return_tab = scr.tabs.current_tab
		scr.return_home = scr.at_home
		scr.tabs.current_tab = scr.search_page
	_fill_search()


func _fill_search() -> void:
	var box: VBoxContainer = scr.tabs.get_child(scr.search_page).get_child(0)
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()
	var words := plain(scr.query).split(" ", false)
	var got := _matches(words, false)
	if got.found[0].is_empty() and got.found[1].is_empty() and got.above == 0:
		got = _matches(words, true)
	var found: Array = got.found
	var above: int = got.above
	var hits: int = found[0].size() + found[1].size()
	for f in found[0] + found[1]:
		var key: String = f[0].key
		var b := UI.button("%s · %s" % [f[0].label, f[1]], func(): _go_to(key))
		b.name = "hit_" + key.replace("/", "_")
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.add_child(b)
	if hits == 0 and above == 0:
		var none = scr._rows._note(Lang.t("No option matches your search."))
		none.name = "no_match"
		box.add_child(none)
	if above > 0:
		var more := UI.button(Lang.t("Show the Advanced options too (%d more)") % above, func():
			set_level("advanced")
			scr.search_field.grab_focus())
		more.name = "more_in_advanced"
		more.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.add_child(more)


# The options every typed word matches: found[0] by the option's own name, found[1] by what its category and keywords say, and how many
# the chosen level hides (above). in_desc looks in the descriptions instead: asked only when nothing else matched.
func _matches(words: PackedStringArray, in_desc: bool) -> Dictionary:
	var found: Array = [[], []]
	var above := 0
	for r in _cards():
		var cat := OptionMeta.category_of(r.key) if OptionMeta.has(r.key) else _cat_of(str(r.page))
		var label := plain(str(r.label))
		var tags := " ".join([plain(r.key), plain(OptionMeta.keywords_of(r.key)), plain(str(r.get("words", "")))])
		var text := " ".join([label, tags, plain(Lang.t(cat))])
		if not (_has_all(text + " " + plain(str(r.get("desc", ""))), words) if in_desc else _has_all(text, words, tags)):
			continue
		if not _level_ok(r.key):
			above += 1
			continue
		found[0 if _has_all(label, words) else 1].append([r, _place(r, cat)])
	return {"found": found, "above": above}


# Where a hit is, in the words of the screen: the page where a category has several (two pages may each have a "Style"), else the category
func _place(r: Dictionary, cat: String) -> String:
	if r.get("of_a_save", false):
		return Lang.t("Rules of a save file")
	var page := str(r.page)
	if page == Settings.PAGE_CHEATS:
		return Lang.t(page)
	var mine: Array = scr.CAT_PAGES.get(_cat_of(page), [])
	return Lang.t(SoundPrefs.page_text(page)) if mine.size() > 1 and _cat_of(page) != "Rules" else Lang.t(cat)


## A text as the search compares it: small letters, no accents ("musica" finds "Música")
static func plain(t: String) -> String:
	var out := t.to_lower()
	for i in ACCENTED.length(): # (TextServer.strip_diacritics logs an engine error for some lengths, 4.7.2)
		out = out.replace(ACCENTED[i], BARE[i])
	return out.replace("ß", "ss")


# tags: the option's search words, where what a typed word stands for in the player's language counts too (search_words.gd)
static func _has_all(text: String, words: PackedStringArray, tags := "") -> bool:
	for w in words:
		if not text.contains(w) and not (tags != "" and Array(SearchWords.of(Lang.code, w)).any(func(t): return tags.contains(t))):
			return false
	return true


# Every card of the tree with its place: the catalog rules (rows) and the others (regs)
func _cards() -> Array:
	var out: Array = []
	for id in scr.rows:
		var r: Dictionary = scr.rows[id]
		if r.get("entry") != null and is_instance_valid(r.node):
			out.append({"key": id, "node": r.node, "label": Lang.t(str(r.entry.get("label", id))), "page": r.page,
				"desc": Lang.t(str(r.entry.get("desc", "")))})
	for r in scr.regs:
		if is_instance_valid(r.node):
			out.append(r)
	# what this screen does not draw is still found: the rules, which are in each save file, and the cheats while cheat mode is off
	var lobby: bool = scr.scope == scr.SCOPE_LOBBY
	if scr.scope != scr.SCOPE_GAME and not out.any(func(r): return r.key == START_KEY): # its header is there only while the rules are open
		for e in UiPrefs.rows([START_KEY.trim_prefix("ui/")]):
			out.append({"key": START_KEY, "node": null, "label": Lang.t(str(e.label)), "page": Settings.PAGE_COMMON, "desc": Lang.t(str(e.get("desc", ""))),
				"of_a_save": false})
	for page in [Settings.PAGE_COMMON, Settings.PAGE_CONVENIENCE, Settings.PAGE_CHEATS] if lobby else [Settings.PAGE_CHEATS]:
		for e in scr.settings.live_entries(page, Settings.OWNER_SLOT):
			if not scr.rows.has(e.id):
				out.append({"key": e.id, "node": null, "label": Lang.t(str(e.label)), "page": page, "desc": Lang.t(str(e.get("desc", ""))), "of_a_save": lobby})
	return out


# A search hit was pressed: the search is cleared, the page opens, the option is brought into view (its section opens)
func _go_to(key: String) -> void:
	for r in _cards():
		if r.key != key:
			continue
		scr.search_field.text = ""
		scr.query = ""
		scr.show_page(r.page)
		if r.node == null or key == START_KEY: # its page says how to get to it; the rules' own header has the list of save files
			var pick = scr.rules_head.find_child("save_pick", true, false) if r.get("of_a_save", false) else null
			if key == START_KEY:
				pick = scr.rules_head.find_children("*", "OptionButton", true, false).back()
			if pick != null:
				pick.grab_focus()
			return
		var section := _section_of(key)
		if section != "" and scr._collapsed(r.page, section): # closed by the player, or closed by default on a long page
			scr._toggle_section(r.page, section)
		var sc = scr.tabs.get_node(NodePath(r.page)) as ScrollContainer
		if sc != null:
			var tree: SceneTree = scr.get_tree() # the screen may close meanwhile
			for i in 2: # the page and the section just opened: their rows have their places after the layout, not before
				await tree.process_frame
			if is_instance_valid(sc) and is_instance_valid(r.node):
				sc.ensure_control_visible(r.node)
		return


func _section_of(id: String) -> String:
	for s in scr.secs.values():
		for e in s.entries:
			if e.id == id:
				return s.id
	return ""
