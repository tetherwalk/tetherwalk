# SPDX-License-Identifier: GPL-3.0-or-later

## The reserve's command card (docs/protocol.md bc / bk).
## The state is reserve_cmd.gd's; this builds the controls. Every button is a native, focusable one, so a pad moves and presses them as
## anywhere else; touch works the same. It lists the reserve's two Pokemon with moves, PP and type, the target in a double battle, a
## switch between its two, its bag (the items it may use on them; greyed where the fighter's game cannot) and Run (greyed). The card goes into battle_pic.gd's command_slot.
extends RefCounted

const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")
const Lang := preload("res://lang.gd")
const MoveData := preload("res://move_data.gd")
const ReserveCmd := preload("res://reserve_cmd.gd")


static func hp_text(hp: int, mx: int) -> String:
	return "%d/%d" % [hp, mx]


static func move_text(m: Dictionary) -> String:
	var tw := MoveData.type_word(MoveData.type_of(int(m.id)))
	return "%s\n%s  %s" % [MoveData.name_of(int(m.id)), tw, Lang.t("PP %d") % int(m.pp)]


static func _grey(text: String, node_name: String, why_title: String, why: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	var b := UI.button(text, func(): pass)
	b.name = node_name
	b.disabled = true
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(b)
	row.add_child(UI.info_button(why_title, why))
	return row


## `h` = {move: Callable(slot), target: Callable(battler), switch: Callable(party slot), back: Callable, bag: Callable, item: Callable(id), item_mon: Callable(party slot)}
static func build(cmd: ReserveCmd, h: Dictionary) -> Control:
	var on := cmd.field_mon()
	var title := Lang.t("%s commands") % cmd.name_of(cmd.from) if cmd.from >= 0 else Lang.t("Command")
	var card := UI.card(title)
	var box: VBoxContainer = card[1]
	box.name = "cmd_box"
	if cmd.bad:
		var bl := UI.label(Lang.t("That was refused. Choose again."), "TagLabel")
		bl.name = "cmd_bad"
		box.add_child(bl)
	if cmd.stage == ReserveCmd.STAGE_TARGET:
		box.add_child(UI.label(Lang.t("Target"), "DimLabel"))
		var grid := HFlowContainer.new()
		grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for t: Dictionary in cmd.targets():
			var tb := UI.button("%s  %s" % [str(t.name) if str(t.name) != "" else Lang.t("Foe"), hp_text(int(t.hp), int(t.max))], func(): h.target.call(int(t.b)))
			if t.ally:
				tb.text = "%s  %s" % [Lang.t("%s (ally)") % str(t.name), hp_text(int(t.hp), int(t.max))]
			tb.name = "cmd_target_%d" % int(t.b)
			tb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			grid.add_child(tb)
		box.add_child(grid)
		var bk := UI.button(Lang.t("Back"), func(): h.back.call())
		bk.name = "cmd_back"
		box.add_child(bk)
		return card[0]
	if cmd.stage == ReserveCmd.STAGE_ITEMS or cmd.stage == ReserveCmd.STAGE_ITEM_MON:
		return _bag_card(cmd, h, card[0], box)
	var head := HBoxContainer.new()
	var who := UI.label("%s  %s  %s" % [str(on.get("name", "")), Lang.t("Lv %d") % int(on.get("lvl", 0)), hp_text(int(on.get("hp", 0)), int(on.get("max", 0)))])
	head.add_child(who)
	head.add_child(UI.info_button(Lang.t("Command card"), Lang.t("You command the Pokemon of the player who fell. Pick a move or a switch; their game plays it out.")))
	box.add_child(head)
	if cmd.kind != ReserveCmd.STAGE_MON:
		var grid := GridContainer.new()
		grid.columns = 2
		grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for m: Dictionary in cmd.moves():
			var mb := UI.button(move_text(m), func(): h.move.call(int(m.m)))
			mb.name = "cmd_move_%d" % int(m.m)
			mb.disabled = not m.ok
			mb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			grid.add_child(mb)
		box.add_child(grid)
	var bench := cmd.bench()
	if not bench.is_empty() and cmd.kind != ReserveCmd.STAGE_MOVE:
		var sw := HFlowContainer.new()
		sw.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for m: Dictionary in bench:
			var sb := UI.button("%s  %s  %s" % [Lang.t("Switch to %s") % str(m.name), Lang.t("Lv %d") % int(m.lvl), hp_text(int(m.hp), int(m.max))], func(): h.switch.call(int(m.slot)))
			sb.name = "cmd_switch_%d" % int(m.slot)
			sb.disabled = not m.ok
			sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			sw.add_child(sb)
		box.add_child(sw)
	if cmd.kind == ReserveCmd.STAGE_ACTION:
		if cmd.can_items:
			var bagrow := HBoxContainer.new()
			var bb := UI.button(Lang.t("Bag"), func(): h.bag.call())
			bb.name = "cmd_bag"
			bb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			bagrow.add_child(bb)
			bagrow.add_child(UI.info_button(Lang.t("Bag"), Lang.t("Use an item from your own bag on one of the two Pokemon. It leaves your bag only when their game confirms it was used.")))
			box.add_child(bagrow)
		else:
			box.add_child(_grey(Lang.t("Bag"), "cmd_bag", Lang.t("Bag"), Lang.t("The fighter's game cannot use items in a battle like this one.")))
		box.add_child(_grey(Lang.t("Run"), "cmd_run", Lang.t("Run"), Lang.t("A reserve cannot run from a battle.")))
	return card[0]


# The bag: the items the reserve holds (stage items), then which of its two Pokemon takes the one pressed (stage itemmon)
static func _bag_card(cmd: ReserveCmd, h: Dictionary, root: Control, box: VBoxContainer) -> Control:
	if cmd.stage == ReserveCmd.STAGE_ITEMS:
		box.add_child(UI.label(Lang.t("Bag"), "DimLabel"))
		var list := cmd.bag()
		if list.is_empty():
			var nl := UI.label(Lang.t("Nothing in your bag can be used in battle."), "DimLabel")
			nl.name = "cmd_bag_empty"
			box.add_child(nl)
		var grid := HFlowContainer.new()
		grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for e: Dictionary in list:
			var ib := UI.button(Lang.t("%s x%d") % [MoveData.item_name(int(e.i)), int(e.n)], func(): h.item.call(int(e.i)))
			ib.name = "cmd_item_%d" % int(e.i)
			ib.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			grid.add_child(ib)
		box.add_child(grid)
	else:
		box.add_child(UI.label(Lang.t("Use it on"), "DimLabel"))
		var row := HFlowContainer.new()
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for m: Dictionary in cmd.item_targets():
			var mb := UI.button("%s  %s  %s" % [str(m.name), Lang.t("Lv %d") % int(m.lvl), hp_text(int(m.hp), int(m.max))], func(): h.item_mon.call(int(m.slot)))
			mb.name = "cmd_item_mon_%d" % int(m.slot)
			mb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.add_child(mb)
		box.add_child(row)
	var bk := UI.button(Lang.t("Back"), func(): h.back.call())
	bk.name = "cmd_back"
	box.add_child(bk)
	return root
