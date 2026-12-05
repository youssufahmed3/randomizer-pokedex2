class_name TrainerScreen
extends Node2D
## TRAINERS tab: every trainer's (randomized) team from the log, bosses pinned on top in level order.
## Click a Pokemon to open it in the Pokedex.

const COLOR_GOLD = Color(0.898, 0.796, 0.302)
const COLOR_DIM = Color(0.541, 0.565, 0.6)
const COLOR_HEADER_BG = Color(0.145, 0.165, 0.196)
const COLOR_TEXT = Color(0.91, 0.902, 0.875)

var main: Node # main.gd: data + open_pokemon() + type icons
var filter_edit: LineEdit
var bosses_chip: Button
var tree: Tree
var card: Panel
var summary: Label

func setup(main_node: Node):
	main = main_node
	filter_edit = LineEdit.new()
	filter_edit.placeholder_text = "Find a trainer or Pokemon..."
	filter_edit.clear_button_enabled = true
	filter_edit.context_menu_enabled = false
	filter_edit.position = Vector2(12, 186)
	filter_edit.size = Vector2(412, 38)
	filter_edit.text_changed.connect(func(_t): refresh())
	add_child(filter_edit)

	bosses_chip = Button.new()
	bosses_chip.text = "BOSSES ONLY"
	bosses_chip.theme_type_variation = &"FilterChip"
	bosses_chip.toggle_mode = true
	bosses_chip.focus_mode = Control.FOCUS_NONE
	bosses_chip.position = Vector2(432, 189)
	bosses_chip.size = Vector2(156, 32)
	bosses_chip.toggled.connect(func(_on): refresh())
	add_child(bosses_chip)

	card = Panel.new()
	card.position = Vector2(12, 232)
	card.size = Vector2(576, 530)
	add_child(card)
	tree = Tree.new()
	tree.position = Vector2(16, 236)
	tree.size = Vector2(568, 522)
	tree.columns = 4
	tree.hide_root = true
	tree.select_mode = Tree.SELECT_ROW
	tree.auto_tooltip = false
	tree.set_column_expand(0, false)
	tree.set_column_custom_minimum_width(0, 100)
	tree.set_column_expand(1, true)
	for col in [2, 3]:
		tree.set_column_expand(col, false)
		tree.set_column_custom_minimum_width(col, 70)
	tree.item_selected.connect(_on_item_selected)
	add_child(tree)

	summary = Label.new()
	summary.theme_type_variation = &"DimLabel"
	summary.position = Vector2(14, 766)
	summary.size = Vector2(574, 18)
	add_child(summary)

func refresh():
	if tree == null:
		return
	tree.clear()
	var root = tree.create_item()
	var trainers: Array = main.trainers
	if trainers.is_empty():
		var hint = _add_header(root, "No trainer data in this log" if main.is_log_loaded else "Load a log to see trainers")
		hint.set_custom_color(0, COLOR_DIM)
		summary.text = ""
		return

	var query = filter_edit.text.strip_edges().to_lower()
	var shown = trainers.filter(func(t): return _matches(t, query))
	var boss_list = shown.filter(func(t): return t.boss)
	boss_list.sort_custom(func(a, b): return a.max_level < b.max_level if a.max_level != b.max_level else (a.name < b.name if a.name != b.name else a.id < b.id))
	var bosses = _group_versions(boss_list)

	if not bosses.is_empty():
		var header = _add_header(root, "BOSSES (%d)" % bosses.size())
		for group in bosses:
			if group.size() == 1:
				_add_trainer(header, group[0], false)
			else:
				_add_versions(header, group)
	if not bosses_chip.button_pressed:
		var others = shown.filter(func(t): return not t.boss)
		if not others.is_empty():
			var header = _add_header(root, "ALL TRAINERS (%d)" % others.size())
			for t in others:
				_add_trainer(header, t, query.is_empty()) # Collapsed unless searching
	if bosses.is_empty() and (bosses_chip.button_pressed or shown.is_empty()):
		var none = _add_header(root, "No trainers match")
		none.set_custom_color(0, COLOR_DIM)
	summary.text = "%d trainers  -  %d bosses  -  click a Pokemon to open it" % [trainers.size(), trainers.filter(func(t): return t.boss).size()]

# The same battle logged more than once: the rival has one team per starter you could pick, and
# Black 2/White 2 logs a separate Challenge Mode team for each boss. Same name + same top level
# next to each other once sorted -> [[t1, t2, t3], [t4], ...]
func _group_versions(list: Array) -> Array:
	var groups = []
	for t in list:
		var last = groups.back() if not groups.is_empty() else null
		if last != null and last[0].name == t.name and last[0].max_level == t.max_level:
			last.append(t)
		else:
			groups.append([t])
	return groups

func _add_versions(parent: TreeItem, group: Array):
	var item = _add_trainer(parent, group[0], false)
	var rival = group[0].tag == "RIVAL"
	var yours = main.nuzlocke_screen.rival_version() if rival and group.size() == 3 and main.nuzlocke_screen else -1
	item.set_text(1, ("Rival (%s)  x%d" if rival else "%s  x%d") % [group[0].name, group.size()])
	for child in item.get_children():
		child.free()
	for i in group.size():
		var version = tree.create_item(item)
		version.set_text(0, "Version %d   (trainer #%d)%s" % [i + 1, group[i].id, "  - vs your starter" if i == yours else ""])
		version.set_expand_right(0, true)
		version.set_custom_color(0, COLOR_DIM)
		version.set_metadata(1, {"kind": "trainer"})
		for mon in group[i].team:
			_add_mon(version, mon)
		version.collapsed = i != (yours if yours >= 0 else 0) # Yours open (else the first)

func _matches(t: Dictionary, query: String) -> bool:
	if query.is_empty():
		return true
	if t.name.to_lower().contains(query):
		return true
	return t.team.any(func(mon): return mon.name.to_lower().contains(query))

func _add_header(parent: TreeItem, text: String) -> TreeItem:
	var item = tree.create_item(parent)
	item.set_text(0, text)
	item.set_expand_right(0, true)
	item.set_custom_color(0, COLOR_GOLD)
	for col in tree.columns:
		item.set_custom_bg_color(col, COLOR_HEADER_BG)
		item.set_selectable(col, false)
	return item

func _add_trainer(parent: TreeItem, t: Dictionary, collapsed: bool) -> TreeItem:
	var item = tree.create_item(parent)
	item.set_text(1, t.name)
	item.set_custom_color(1, COLOR_GOLD if t.boss else COLOR_TEXT)
	item.set_metadata(1, {"kind": "trainer"})
	var cap = main.level_caps.get(t.name, 0)
	if cap > 0:
		item.set_text(2, "CAP %d" % cap)
		item.set_custom_color(2, COLOR_GOLD)
	elif not t.tag.is_empty():
		item.set_text(2, t.tag)
		item.set_custom_color(2, COLOR_DIM)
	item.set_expand_right(2, true)
	item.set_text(0, "Lv%d" % t.max_level if t.max_level > 0 else "")
	item.set_custom_color(0, COLOR_DIM)
	item.set_text_alignment(0, HORIZONTAL_ALIGNMENT_CENTER)
	for mon in t.team:
		_add_mon(item, mon)
	item.collapsed = collapsed
	return item

func _add_mon(parent: TreeItem, mon: Dictionary):
	var item = tree.create_item(parent)
	var key: String = mon.name.to_upper()
	var entry: Dictionary = main.randomized_pokedex.get(key, {})
	item.set_text(0, "Lv%d" % mon.level)
	item.set_text_alignment(0, HORIZONTAL_ALIGNMENT_CENTER)
	item.set_text(1, entry.get("name_display", mon.name))
	item.set_metadata(1, {"kind": "pokemon", "name": entry.get("name_display", mon.name)})
	var types = [entry.get("type1", ""), entry.get("type2", "")]
	for i in 2:
		var icon = main.get_scaled_type_icon(types[i]) if not types[i].is_empty() else null
		if icon:
			item.set_icon(2 + i, icon)
	# Held item, ability and moves (only logged when they were set) on a dim line underneath
	var details = []
	if not mon.item.is_empty():
		details.append("@" + mon.item)
	if not mon.ability.is_empty():
		details.append(mon.ability)
	if not mon.moves.is_empty():
		details.append(", ".join(mon.moves))
	if not details.is_empty():
		var detail = tree.create_item(item)
		detail.set_text(1, "  -  ".join(details))
		detail.set_custom_color(1, COLOR_DIM)
		detail.set_autowrap_mode(1, TextServer.AUTOWRAP_WORD_SMART)
		detail.set_expand_right(1, true)
		for col in tree.columns:
			detail.set_selectable(col, false)

func _on_item_selected():
	var item = tree.get_selected()
	if item == null:
		return
	var meta = item.get_metadata(1)
	tree.deselect_all.call_deferred()
	if meta is Dictionary:
		if meta.kind == "pokemon":
			main.open_pokemon(meta.name)
		elif meta.kind == "trainer":
			item.collapsed = not item.collapsed

# Extra window height (beyond the 800px design) goes to the list.
func fit_height(extra: float):
	card.size.y = 530 + extra
	tree.size.y = 522 + extra
	summary.position.y = 766 + extra
