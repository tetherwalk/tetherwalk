# SPDX-License-Identifier: GPL-3.0-or-later

## The route guide page, opened from the game's Menu: the map the player stands on, its items
## (collected ones marked) and its wild Pokémon by method, and the "spent" mark of Challenge Mode's one encounter per area. The
## header (where the player is) always shows; every entry shows "?" until tapped, and "Reveal all" reveals a section. What is
## revealed is kept per map in main.gd's guide_revealed for this portal run only (the OBS card draws only that). Read-only: the
## page sends nothing to the game but the extras call that asks for the guide (main.gd). It also covers the shops (every item with its
## price) and the gifts people give (the received mark where the script has one, "may give" when story state decides) with the same
## model: hidden until tapped, "Reveal all" per section.
extends ColorRect

const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")
const Data := preload("res://route_guide_data.gd")

signal closed

var view := {} # route_guide_data.gd from_status
var revealed := {} # shared with main.gd and the OBS feed
var last_status := {}
var box: VBoxContainer # the page, rebuilt by refresh


func setup(status: Dictionary, shared_revealed: Dictionary) -> void:
	revealed = shared_revealed
	UITheme.ground(self, 0.96)
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var p := UI.page(720, 8)
	add_child(p[0])
	box = p[1]
	refresh(status)


func refresh(status: Dictionary, force := false) -> void:
	last_status = status
	var v := Data.from_status(status)
	if v == view and box.get_child_count() > 0 and not force:
		return # the same view: the page keeps its scroll and focus
	view = v
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()
	box.add_child(UI.sub_header(UI.button(Data.labels().back, func(): closed.emit()), UI.label(Data.labels().title, "TitleLabel", false))) # Back and the title: a bar on a phone, centred on a wide screen (ui.gd)
	if view.is_empty():
		var es := UI.empty_state(Data.labels().title, Data.labels().none)
		es.name = "guide_empty"
		box.add_child(es)
		return
	var where := UI.card(view.area if view.area != "" else Data.labels().unnamed)
	where[0].name = "Where"
	if view.has("spent"):
		var sp := UI.label(Data.labels().spent if view.spent else Data.labels().fresh, "" if view.spent else "DimLabel")
		sp.name = "Spent" if view.spent else "Fresh"
		where[1].add_child(sp)
	var note := HBoxContainer.new() # the one caption, with the ⓘ that explains the hiding
	var nl := UI.label(Data.labels().hidden_caption, "CaptionLabel")
	nl.name = "guide_caption"
	nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	note.add_child(nl)
	note.add_child(UI.info_button(Data.labels().title, Data.labels().note))
	where[1].add_child(note)
	box.add_child(where[0])

	var ic := UI.card(Data.labels().items % [view.items.size(), Data.items_got(view)])
	ic[0].name = "Items"
	box.add_child(ic[0])
	if view.items.is_empty():
		ic[1].add_child(UI.label(Data.labels().items_none, "DimLabel"))
	else:
		ic[1].add_child(_reveal_all(view.items.map(func(it): return it.id), "items"))
	for it in view.items:
		var shown := Data.is_revealed(revealed, view.key, it.id)
		var t: String = (it.name + (" x%d" % it.qty if it.qty > 1 else "") + (" · " + Data.labels().hidden if it.hidden else "")) if shown else Data.labels().tap
		if it.got:
			t = "✓ " + t + " · " + Data.labels().collected
		ic[1].add_child(_entry(it.id, t, shown))

	var gc := UI.card(Data.labels().gifts % [view.gifts.size(), Data.gifts_got(view)])
	gc[0].name = "Gifts"
	box.add_child(gc[0])
	if view.gifts.is_empty():
		gc[1].add_child(UI.label(Data.labels().gifts_none, "DimLabel"))
	else:
		gc[1].add_child(_reveal_all(view.gifts.map(func(g): return g.id), "gifts"))
	for g in view.gifts:
		var shown := Data.is_revealed(revealed, view.key, g.id)
		var t: String = Data.gift_text(g) + (" · " + Data.labels().may if g.may else "") if shown else Data.labels().tap
		if g.got:
			t = "✓ " + t + " · " + Data.labels().received
		gc[1].add_child(_entry(g.id, t, shown))

	var sc := UI.card(Data.labels().shops % view.shops.size())
	sc[0].name = "Shops"
	box.add_child(sc[0])
	if view.shops.is_empty():
		sc[1].add_child(UI.label(Data.labels().shops_none, "DimLabel"))
	for si in view.shops.size():
		var shop: Dictionary = view.shops[si]
		var heading: String = Data.labels().points_shop % shop.items.size() if shop.kind == "points" \
			else Data.labels().deco_shop % [si + 1, shop.items.size()] if shop.kind == "deco" else Data.labels().shop % [si + 1, shop.items.size()]
		sc[1].add_child(UI.label(heading, "HeadingLabel"))
		sc[1].add_child(_reveal_all(shop.items.map(func(it): return it.id), shop.id))
		for it in shop.items:
			var shown := Data.is_revealed(revealed, view.key, it.id)
			var cost: String = (Data.labels().price_bp if it.bp else Data.labels().price) % it.price
			var t: String = ("%s · %s" % [it.name, cost]) if shown else Data.labels().tap
			sc[1].add_child(_entry(it.id, t, shown))

	var wc := UI.card(Data.labels().wild)
	wc[0].name = "Wild"
	box.add_child(wc[0])
	if view.wild.is_empty():
		wc[1].add_child(UI.label(Data.labels().wild_none, "DimLabel"))
	for w in view.wild:
		wc[1].add_child(UI.label(Data.labels().species % [w.label, w.mons.size()], "HeadingLabel"))
		wc[1].add_child(_reveal_all(w.mons.map(func(mon): return mon.id), w.m))
		for mon in w.mons:
			var shown := Data.is_revealed(revealed, view.key, mon.id)
			var t: String = ("%s · %s · %d%%" % [mon.name, Data.level_text(mon.lo, mon.hi), mon.p]) if shown else Data.labels().tap
			wc[1].add_child(_entry(mon.id, t, shown))


# One entry: a button while hidden (a tap reveals it), a label once revealed
func _entry(id: String, text: String, shown: bool) -> Control:
	if shown:
		var l := UI.label(text)
		l.name = "Shown " + id
		return l
	var b := UI.list_row(text, "", func(): _reveal([id]))
	b.name = "Reveal " + id
	var title := b.find_child("title", true, false) as Label
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART # a long entry wraps to a second line (a narrow view, a long translation)
	title.max_lines_visible = 2
	b.custom_minimum_size.y = 76
	return b


func _reveal_all(ids: Array, tag: String) -> Control:
	var b := UI.button(Data.labels().reveal_all, func(): _reveal(ids))
	b.name = "Reveal all " + tag
	b.disabled = ids.all(func(id): return Data.is_revealed(revealed, view.key, id))
	b.size_flags_horizontal = Control.SIZE_SHRINK_END
	return b


func _reveal(ids: Array) -> void:
	Data.reveal(revealed, view.key, ids)
	refresh(last_status, true)
