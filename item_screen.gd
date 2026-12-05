class_name ItemScreen
extends Node2D
## ITEMS tab: every item ball, hidden item and NPC gift per location, walkthrough-style, with what it
## takes to reach it. Field items show what's really there when the ROM is loaded (UPR doesn't log
## field items). Click an item to tick it off; progress is saved with the run's tracker.

# Item data per PokeAPI version group (what the log's game is detected as). Black/White and
# Black 2/White 2 share their files: the item spots are the same in both versions.
const DATA_PATHS = {"9": "res://platinum_items.json", "10": "res://hgss_items.json",
	"11": "res://bw_items.json", "14": "res://b2w2_items.json"}
const COLOR_GOLD = Color(0.898, 0.796, 0.302)
const COLOR_DIM = Color(0.541, 0.565, 0.6)
const COLOR_HEADER_BG = Color(0.145, 0.165, 0.196)
const COLOR_TEXT = Color(0.91, 0.902, 0.875)
const COLOR_GOT = Color(0.55, 0.85, 0.45)
const COLOR_REQ = Color(0.55, 0.75, 0.95)
# Short labels so several requirements fit in the right-hand column
const REQ_SHORT = {"Surf": "SURF", "Cut": "CUT", "Rock Smash": "SMASH", "Strength": "STR", "Rock Climb": "CLIMB",
	"Waterfall": "FALL", "Defog": "DEFOG", "Fly": "FLY", "Bicycle": "BIKE"}

var main: Node
var filter_edit: LineEdit
var hide_chip: Button
var tree: Tree
var card: Panel
var summary: Label
var _data := {}
var _data_group := "" # Version group _data was loaded for

func setup(main_node: Node):
	main = main_node

	filter_edit = LineEdit.new()
	filter_edit.placeholder_text = "Find a place, item or move (e.g. Surf)..."
	filter_edit.clear_button_enabled = true
	filter_edit.context_menu_enabled = false
	filter_edit.position = Vector2(12, 186)
	filter_edit.size = Vector2(368, 38)
	filter_edit.text_changed.connect(func(_t): refresh())
	add_child(filter_edit)

	hide_chip = Button.new()
	hide_chip.text = "HIDE COLLECTED"
	hide_chip.theme_type_variation = &"FilterChip"
	hide_chip.toggle_mode = true
	hide_chip.focus_mode = Control.FOCUS_NONE
	hide_chip.position = Vector2(388, 189)
	hide_chip.size = Vector2(200, 32)
	hide_chip.toggled.connect(func(_on): refresh())
	add_child(hide_chip)

	card = Panel.new()
	card.position = Vector2(12, 232)
	card.size = Vector2(576, 530)
	add_child(card)
	tree = Tree.new()
	tree.position = Vector2(16, 236)
	tree.size = Vector2(568, 522)
	tree.columns = 2
	tree.hide_root = true
	tree.select_mode = Tree.SELECT_ROW
	tree.auto_tooltip = false
	tree.set_column_expand(0, true)
	tree.set_column_expand(1, false)
	tree.set_column_custom_minimum_width(1, 200)
	tree.item_selected.connect(_on_item_selected)
	add_child(tree)

	summary = Label.new()
	summary.theme_type_variation = &"DimLabel"
	summary.position = Vector2(14, 766)
	summary.size = Vector2(574, 18)
	add_child(summary)

func _supported() -> bool:
	if not main.is_log_loaded:
		return false
	if _data_group != main.version_group:
		_data_group = main.version_group
		_data = {}
		var f = FileAccess.open(DATA_PATHS.get(_data_group, ""), FileAccess.READ) if DATA_PATHS.has(_data_group) else null
		if f:
			var parsed = JSON.parse_string(f.get_as_text())
			if parsed is Dictionary:
				_data = parsed
	return not _data.is_empty()

func _rom_ready() -> bool:
	return main.rom_sprites.is_loaded() and main.rom_sprites.has_field_items()

# Item id -> name, with the TM's move from the log ("TM09 Gloom Kick").
func _item_name(id: int) -> String:
	var names: Array = _data.get("item_names", [])
	var name: String = names[id] if id >= 0 and id < names.size() and not names[id].is_empty() else "Item #%d" % id
	return _with_tm_move(name)

func _with_tm_move(name: String) -> String:
	if (name.begins_with("TM") or name.begins_with("HM")) and main.tm_moves.has(name):
		return "%s %s" % [name, main.tm_moves[name]]
	return name

# What's in this spot now: {name, changed}
func _current(entry: Dictionary) -> Dictionary:
	var vanilla: String = entry.vanilla
	if entry.kind == "other" or not _rom_ready():
		return {"name": _with_tm_move(vanilla), "changed": false}
	var list: Array = main.rom_sprites.field_items if entry.kind == "ball" else main.rom_sprites.hidden_items
	var slot: int = int(entry.slot)
	if slot >= list.size() or list[slot] < 0:
		return {"name": _with_tm_move(vanilla), "changed": false}
	var name = _item_name(list[slot])
	return {"name": name, "changed": name.to_lower() != _with_tm_move(vanilla).to_lower()}

static func _track_id(loc: String, entry: Dictionary, index: int) -> String:
	if entry.kind == "other":
		return "item:%s:%d" % [loc, index]
	return "item:%s:%d" % [entry.kind, int(entry.slot)]

func refresh():
	if tree == null:
		return
	tree.clear()
	var root = tree.create_item()
	if not _supported():
		var msg = "Load a log to see items" if not main.is_log_loaded else \
			"Item locations: Platinum, HGSS, BW and B2W2 only"
		_add_header(root, msg).set_custom_color(0, COLOR_DIM)
		summary.text = ""
		return

	var query = filter_edit.text.strip_edges().to_lower()
	var total = 0
	var got = 0
	for loc_index in _data.locations.size():
		var loc: Dictionary = _data.locations[loc_index]
		var rows = []
		var loc_got = 0
		for i in loc.items.size():
			var entry: Dictionary = loc.items[i]
			var current = _current(entry)
			var tid = _track_id(loc.name, entry, i)
			var collected = main.tracker.has(tid)
			total += 1
			if collected:
				got += 1
				loc_got += 1
			if collected and hide_chip.button_pressed:
				continue
			if not query.is_empty() and not _matches(loc.name, entry, current, query):
				continue
			rows.append([entry, current, tid, collected])
		if rows.is_empty():
			continue
		var header = _add_header(root, "%s" % loc.name)
		header.set_text(1, "%d / %d" % [loc_got, loc.items.size()])
		header.set_text_alignment(1, HORIZONTAL_ALIGNMENT_RIGHT)
		header.set_custom_color(1, COLOR_GOT if loc_got == loc.items.size() else COLOR_DIM)
		header.set_selectable(0, true)
		header.set_selectable(1, true)
		header.set_metadata(0, {"kind": "location", "index": loc_index})
		for r in rows:
			_add_item(header, r[0], r[1], r[2], r[3])
		header.collapsed = query.is_empty()
	_set_summary(got, total)

func _set_summary(got: int, total: int):
	var note = "notes: Bulbapedia (CC BY-NC-SA)" if _rom_ready() else "load the ROM to see randomized items"
	summary.text = "%d of %d collected  -  %s" % [got, total, note]

func _matches(loc: String, entry: Dictionary, current: Dictionary, query: String) -> bool:
	var hay = " ".join([loc, current.name, entry.vanilla, entry.desc, entry.area, " ".join(entry.req),
		"hidden" if entry.kind == "hidden" else ""]).to_lower()
	return hay.contains(query)

func _add_header(parent: TreeItem, text: String) -> TreeItem:
	var item = tree.create_item(parent)
	item.set_text(0, text)
	item.set_custom_color(0, COLOR_GOLD)
	item.set_expand_right(0, true)
	for col in tree.columns:
		item.set_custom_bg_color(col, COLOR_HEADER_BG)
		item.set_selectable(col, false)
	return item

func _add_item(parent: TreeItem, entry: Dictionary, current: Dictionary, tid: String, collected: bool):
	var item = tree.create_item(parent)
	var label: String = current.name
	if entry.kind == "other":
		label += "  (gift/other)"
	item.set_text(0, "  " + label)
	var tags = []
	if entry.kind == "hidden":
		tags.append("HIDDEN")
	for r in entry.req:
		tags.append(REQ_SHORT.get(r, r.to_upper()))
	item.set_disable_folding(true)
	item.set_metadata(0, {"kind": "item", "id": tid, "tags": " ".join(tags),
		"color": COLOR_DIM if entry.kind == "other" else (COLOR_GOLD if current.changed else COLOR_TEXT)})
	item.set_text_alignment(1, HORIZONTAL_ALIGNMENT_RIGHT)
	_style_row(item, collected)

	var where: String = entry.desc
	if not entry.area.is_empty():
		where = entry.area + ": " + where if not where.is_empty() else entry.area
	if where.is_empty():
		where = "No walkthrough note for this one"
	if current.changed:
		where += "  (was %s)" % _with_tm_move(entry.vanilla)
	var detail = tree.create_item(item)
	detail.set_text(0, "    " + where)
	detail.set_custom_color(0, COLOR_DIM)
	detail.set_autowrap_mode(0, TextServer.AUTOWRAP_WORD_SMART)
	detail.set_expand_right(0, true)
	for col in tree.columns:
		detail.set_selectable(col, false)

func _style_row(item: TreeItem, collected: bool):
	var meta: Dictionary = item.get_metadata(0)
	item.set_text(1, "GOT" if collected else meta.tags)
	item.set_custom_color(1, COLOR_GOT if collected else COLOR_REQ)
	item.set_custom_color(0, COLOR_DIM if collected else meta.color)

func _on_item_selected():
	var item = tree.get_selected()
	if item == null:
		return
	var meta = item.get_metadata(0)
	tree.deselect_all.call_deferred()
	if not meta is Dictionary:
		return
	if meta.kind == "location":
		item.collapsed = not item.collapsed
	elif meta.kind == "item":
		if main.tracker.has(meta.id):
			main.tracker.erase(meta.id)
		else:
			main.tracker[meta.id] = {"status": "item"}
		main.save_tracker()
		_restyle(item, main.tracker.has(meta.id))

# Updates one row and its location's count in place (keeps scroll position and open sections).
func _restyle(item: TreeItem, collected: bool):
	if collected and hide_chip.button_pressed:
		refresh()
		return
	_style_row(item, collected)
	var header = item.get_parent()
	var loc = _data.locations[header.get_metadata(0).index]
	var got = 0
	for i in loc.items.size():
		if main.tracker.has(_track_id(loc.name, loc.items[i], i)):
			got += 1
	header.set_text(1, "%d / %d" % [got, loc.items.size()])
	header.set_custom_color(1, COLOR_GOT if got == loc.items.size() else COLOR_DIM)
	_update_summary_counts()

func _update_summary_counts():
	var total = 0
	var got = 0
	for loc in _data.locations:
		for i in loc.items.size():
			total += 1
			if main.tracker.has(_track_id(loc.name, loc.items[i], i)):
				got += 1
	_set_summary(got, total)

# Extra window height (beyond the 800px design) goes to the list.
func fit_height(extra: float):
	card.size.y = 530 + extra
	tree.size.y = 522 + extra
	summary.position.y = 766 + extra
