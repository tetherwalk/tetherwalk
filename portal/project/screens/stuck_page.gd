# SPDX-License-Identifier: GPL-3.0-or-later

extends RefCounted

const Lang := preload("res://lang.gd")
const Portal := preload("res://portal.gd")
const UI := preload("res://ui.gd")
const BetaScope := preload("res://beta_scope.gd")
const SettingsScreen := preload("res://settings_screen.gd")


# Playing alone: no partner to wait for
static func alone(shell) -> bool:
	return shell.solo_quiet or shell.flow_ctl._menu_status_text() == ""


static func title(shell) -> String:
	return Lang.t("I am stuck") if alone(shell) else Lang.t("We are stuck")


# The one sentence that says what is being waited for, the most basic first: the connection, the partner, a question
static func line(menu) -> String:
	var shell = menu.shell
	var st: Dictionary = shell.status
	var nothing := Lang.t("As far as the app can tell, the game is not waiting for anything.")
	if alone(shell):
		return nothing
	if shell.wifi_lost or shell.hotspot_lost or not st.get("in_room", false):
		return shell.flow_ctl._status_text(true, menu.cover)
	if not st.get("partner", false):
		if shell.had_partner:
			return Lang.t("Partner: %s") % Portal.partner_state(st, true, true)
		return Lang.t("Waiting for your partner...")
	if st.get("away", false) or st.get("silent", false) or st.get("quiet", false) or st.get("paused", false):
		return Lang.t("Partner: %s") % Portal.partner_state(st, true, true)
	if menu._requests_count() > 0:
		return Lang.t("Your partner is waiting for your answer.")
	var i: Variant = st.get("invite")
	if i is Dictionary and i.get("out") == true:
		if i.get("text") is String:
			return shell.flow_ctl._invite_text(i)
		return Lang.t("Waiting for %s...") % i.get("who", Lang.t("your partner"))
	var mine: Variant = shell.settings_view.get("mine")
	if mine is Array and not mine.is_empty() and mine[0] is Dictionary:
		var asked: String = shell.settings.value_text(str(mine[0].get("k")), mine[0].get("v"))
		if shell.settings_view.get("guest", false) == true:
			return Lang.t("Pending: you asked for \"%s\". Waiting for the host to answer.") % asked
		return Lang.t("Pending: you asked for \"%s\". Waiting for your partner to answer.") % asked
	if shell.saves_view.get("mine") is String and shell.saves_view.mine != "":
		return Lang.t("Waiting for Player 1 to answer your request.")
	if st.get("waiting", false) == true:
		return Lang.t("Your game is waiting for your partner.")
	return nothing


# The steps that apply now, cheapest first: [{text, button, id, on}] (button "" = a sentence only)
static func steps(menu) -> Array:
	var shell = menu.shell
	var st: Dictionary = shell.status
	var solo := alone(shell)
	var here: bool = not solo and st.get("in_room", false) == true and st.get("partner", false) == true
	var out: Array = []
	var leash: Variant = st.get("leash")
	var i: Variant = st.get("invite")
	if not shell.flow_ctl._invite_asked().is_empty():
		out.append({"text": Lang.t("Answer the invitation above.")})
	elif here and i is Dictionary and i.get("out") == true:
		out.append({"text": Lang.t("Your partner has to answer. To ask again, hold B for a second to stop waiting or walk away from the spot, then go back.")})
	if here:
		out.append({"text": Lang.t("Both of you stand at the spot where you got stuck and try again.")})
	if here and leash is Dictionary and leash.get("far", false) == true:
		out.append({"text": Lang.t("You are far from each other."), "button": Lang.t("Go to my partner"), "id": "stuck_go", "on": func():
			shell.menu.hide()
			shell.core.run_lua("coop.go_partner()")})
	var shared: Variant = shell.settings_view.get("shared")
	if not solo and shared is Dictionary and shared.get("story_follow") == "ask":
		out.append({"text": Lang.t("Story moments is set to Ask first: the partner accepts before either goes on. The setting is the host's and counts for both."),
			"button": Lang.t("Open Story moments"), "id": "stuck_story", "on": func():
				shell.panels_ctl._open_game_settings()
				shell.game_settings._nav._go_to("story_follow")})
	# loading needs a joint save both games have, and the partner in the room (alone: any save of this game)
	if not shell.saves_view.is_empty() and (solo or shell.saves_view.get("together", false) == true):
		var text := Lang.t("Load an earlier save. What you did after it is lost. Nothing loads until you choose Load.") if solo \
			else Lang.t("Go back to your last joint save. Both games go back and what you did after it is lost. Nothing loads until you choose Load.")
		out.append({"text": text, "button": Lang.t("Saves"), "id": "stuck_saves", "on": shell.panels_ctl._open_saves})
	out.append({"text": Lang.t("Last: close the game and choose Continue.") if solo else Lang.t("Last: both of you close the game and choose Continue."),
		"button": Lang.t("Quit to menu"), "id": "stuck_quit", "on": shell.flow_ctl._ask_quit})
	return out


static func fill(menu) -> void:
	var shell = menu.shell
	var box: VBoxContainer = shell.menu_box
	box.add_child(shell.roms_ctl._button(Lang.t("Back"), menu._open_menu_page, "ghost"))
	box.add_child(UI.label(title(shell), "HeadingLabel"))
	var now := UI.label(line(menu))
	now.name = "stuck_line"
	box.add_child(now)
	menu.add_answers()
	box.add_child(UI.label(Lang.t("Try these in order. None of them is sure to work."), "DimLabel"))
	var n := 0
	for s: Dictionary in steps(menu):
		n += 1
		var text := UI.label("%d. %s" % [n, s.text])
		text.name = "stuck_step_%d" % n
		box.add_child(text)
		if s.has("button"):
			var b: Button = shell.roms_ctl._button(s.button, s.on)
			b.name = s.id
			box.add_child(b)
	if not BetaScope.report_bundle_offered(): # a release: the public report, with the picture of the game
		var say: Button = shell.roms_ctl._button(Lang.t("Report a problem"), shell.panels_ctl._report_problem, "primary")
		say.name = "stuck_problem"
		box.add_child(say)
	if BetaScope.report_bundle_offered(): # the report of Settings > About: it says what it holds and asks before anything goes
		var tell: Button = shell.roms_ctl._button(Lang.t("Tell us what happened"), func():
			shell.panels_ctl._open_game_settings()
			shell.game_settings.show_page(SettingsScreen.PAGE_ABOUT)
			shell.game_settings.send_report.call_deferred(), "primary")
		tell.name = "stuck_report"
		box.add_child(tell)
