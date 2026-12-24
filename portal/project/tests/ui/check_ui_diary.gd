# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "diary" (run by `node portal/check.mjs ui` with the other check_ui_*.gd files, no ROM): a save file's
# adventure diary (diary_page.gd) opens from its menu, shows an empty state or the sessions newest first, is closed by Back, Esc, the
# pad's B and Android back, and is walked by keyboard and pad; a session that ends by leaving the game is written.
extends "res://tests/ui/ui_base.gd"

const SessionDiary := preload("res://session_diary.gd")
const Builder := preload("res://tests/check_save_peek.gd")
const SlotScreen := preload("res://slot_screen.gd")
const SlotStore := preload("res://slot_store.gd")

const SHA := "f3ae088181bf583e55daf962a92bb46f4f1d07b7"

# the emulator's stand-in that can also be closed
class DiaryCore extends FakeCore:
	func unload() -> void:
		pass

var main: Node
var slots: SlotScreen


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	await pages(false)
	await pages(true)
	await sessions()
	UIScale.handheld_forced = -1
	finish_run()


func frames(n := 4) -> void:
	for i in n:
		await process_frame


func push(e: InputEvent) -> void:
	root.push_input(e)
	var up := e.duplicate()
	up.pressed = false
	root.push_input(up)
	await frames()


func page() -> Control:
	return main.get_node_or_null("diary_page")


func focus() -> Control:
	return root.gui_get_focus_owner()


func fresh(handheld: bool) -> void:
	UIScale.handheld_forced = 1 if handheld else 0
	root.size = Vector2i(412, 892) if handheld else Vector2i(1280, 720)
	clear_dialogs()
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await frames()
	clear_dialogs()
	main.gamepad.devices.clear()
	main.gamepad.add_device(0, "Test pad", "guid-diary", false, 0)


func done() -> void:
	main.core = null
	main.queue_free()
	await frames()


func open_diary() -> void:
	slots.open_menu(1)
	await frames()
	var menu := dlg_named("slot_menu")
	var b: Button = menu.find_child("slot_diary_1", true, false) if menu != null else null
	if b != null:
		b.pressed.emit()
	await frames()


func pages(handheld: bool) -> void:
	var tag := "phone_" if handheld else "desk_"
	await fresh(handheld)
	var store = main.roms_ctl._slot_store()
	var path: String = store.lib.diary_path(SHA, 1)
	put(store.lib.save_path(SHA, 1), Builder.save("bpee", [{"party": [Builder.mon("TREECKO", 5)]}]))
	store.create(SHA, SlotStore.KIND_ALONE, 1, {}, {}, main.cfg)
	DirAccess.remove_absolute(path)
	slots = SlotScreen.new()
	slots.setup(store, SHA, "Emerald", main.settings, main.cfg)
	main.add_child(slots)
	await frames()

	await open_diary()
	ok(tag + "opens", page() != null)
	if page() == null:
		await done()
		return
	ok(tag + "empty_state", page().find_child("diary_empty", true, false) != null and page().cards.is_empty())
	ok(tag + "back_has_focus", focus() == page().back_button, str(focus()))
	ok(tag + "covers_the_list", not slots.visible)
	await push(kk(KEY_ESCAPE))
	ok(tag + "esc_closes", page() == null and slots.visible)

	var day := 1790000000
	for i in 6:
		SessionDiary.append(path, {"t": day + i * 86400, "min": 10 + i, "together": i == 5, "with": "Ana" if i == 5 else "", "badges": i, "new_badges": 1,
			"caught": 2, "lv0": 5 + i, "lv1": 6 + i, "team": [{"name": "TREECKO", "level": 6 + i, "egg": false}, {"name": "", "level": 5, "egg": true}]})
	await open_diary()
	var cards: Array = page().cards
	ok(tag + "six_entries", cards.size() == 6, str(cards.size()))
	var newest := labels(cards[0])
	var oldest := labels(cards[-1])
	ok(tag + "newest_first", newest.contains("Together with Ana") and newest.contains("15 min") and oldest.contains("Alone") and oldest.contains("10 min"), newest + " / " + oldest)
	ok(tag + "card_lines", newest.contains("New badges: 1") and newest.contains("New species caught: 2") and newest.contains("Highest level in the team: 11, before 10")
		and newest.contains("Team: TREECKO Lv. 11, Egg"), newest)
	var totals: Label = page().find_child("diary_totals", true, false)
	ok(tag + "totals", totals != null and totals.text == "Sessions: 6 · Played: 1 h 15 min · Together: 15 min", totals.text if totals != null else "none")

	var copy: Button = page().find_child("diary_copy", true, false)
	copy.pressed.emit()
	var text: String = page().as_text(SessionDiary.read(path), "Emerald")
	ok(tag + "copy_button", copy.text == "Copied" and text.begins_with("Emerald\n") and text.count("Team: ") == 6
		and text.find("15 min\nTogether with Ana") >= 0 and text.find("15 min") < text.find("10 min"), text)

	var seen := {}
	for i in 10:
		await push(kk(KEY_DOWN))
		seen[focus()] = true
	ok(tag + "keys_reach_every_entry", cards.all(func(c): return seen.has(c)), str(seen.size()))
	for i in 10:
		await push(jb(0, JOY_BUTTON_DPAD_UP))
	ok(tag + "pad_reaches_back", focus() == page().back_button, str(focus()))
	await push(jb(0, ui_cancel_button()))
	ok(tag + "pad_b_closes", page() == null and slots.visible)
	await open_diary()
	page().back_button.pressed.emit()
	await frames()
	ok(tag + "back_button_closes", page() == null and slots.visible)
	await open_diary()
	main._back(false) # Android's back
	await frames()
	ok(tag + "android_back_closes", page() == null and slots.visible)

	slots.visible = false # My games opens the menu from a list that is never shown
	await open_diary()
	ok(tag + "from_a_hidden_list", page() != null and page().visible)
	await push(kk(KEY_ESCAPE))
	ok(tag + "hidden_list_stays_hidden", page() == null and not slots.visible and main.lobby.visible)
	DirAccess.remove_absolute(path)
	slots.queue_free()
	await done()


func labels(n: Node) -> String:
	return "\n".join(find_all(n, "Label", []).map(func(l): return l.text.replace("\u00a0", " "))) # a time keeps its words in one line with these


func sessions() -> void:
	await fresh(false)
	var path := "user://check_ui_roms/saves/session.diary.json"
	var sav := "user://check_ui_roms/saves/session.sav"
	DirAccess.remove_absolute(path)
	put(sav, Builder.save("bpee", [{"party": [Builder.mon("TREECKO", 5)], "minutes": 10}]))
	main.core = DiaryCore.new()
	main._game_screen()
	await frames()
	main.diary.begin(path, sav, "bpee", func() -> String: return "Ana")
	main.diary.partner_seen()
	main.diary.session.ticks -= 5 * 60000
	main._set_paused(true)
	main.diary.session.paused_at -= 3 * 60000
	main._set_paused(false)
	put(sav, Builder.save("bpee", [{"badges": 1, "party": [Builder.mon("TREECKO", 9)], "minutes": 12}]))
	main.flow_ctl._quit_to_lobby()
	await frames()
	var got := SessionDiary.read(path)
	ok("leaving_the_game_writes", got.size() == 1 and got[0].min == 2 and got[0]["with"] == "Ana" and got[0].new_badges == 1 and got[0].lv1 == 9, str(got))
	main.core = DiaryCore.new()
	main.diary.begin(path, sav, "bpee")
	main.diary.session.ticks -= 2 * 60000
	main._close()
	ok("closing_the_app_writes", SessionDiary.read(path).size() == 2, str(SessionDiary.read(path)))
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(sav)
	await done()
