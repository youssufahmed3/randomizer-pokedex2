class_name LearnsetPanel
extends RefCounted
## LEARNSET tab: the move list (Level Up / TM-HM / Egg / Tutor) and the details of the clicked move:
## its (randomized) numbers, effect text, where to get the TM or tutor, and who else learns it. TM / HM
## and tutor rows have a dim line under them saying where to get them.

enum Col { LV, MOVE, TYPE, CAT, POW, ACC, PP }
const COLUMNS = [
	# [title, min width, expand]. Fixed columns are sized for m5x7 @ 32px. LV holds "TM01"
	# (52px) plus the child-row indent; MOVE keeps ~210px, enough for 15-character randomized
	# names like "Wrench Uppercut" (~175px).
	["LV", 72, false], ["MOVE", 0, true], ["TYPE", 70, false],
	["CAT", 52, false], ["POW", 46, false], ["ACC", 46, false], ["PP", 36, false],
]
const COLOR_STAB = Color(0.898, 0.796, 0.302)
const COLOR_HEADER_BG = Color(0.145, 0.165, 0.196)
const COLOR_DIM = Color(0.541, 0.565, 0.6)
const CATEGORY_COLORS = {
	"PHYSICAL": Color(0.902, 0.494, 0.267),
	"SPECIAL": Color(0.427, 0.757, 0.925),
	"STATUS": Color(0.541, 0.565, 0.6),
}

# Effect text per move index (PokeAPI short effects, Gen 1-9), bundled so it works offline.
# Keyed by move NUMBER, not name, so randomized move names still find the right effect.
const MOVE_DESCRIPTIONS_PATH = "res://move_descriptions.json"
var move_descriptions = {} # "7" -> {name, desc}
var _desc_by_name = {}     # normalized name ("thunderpunch") -> desc; fallback when a log has no Move Data numbers

var main: Node
var tree: Tree
var detail: RichTextLabel

func setup(main_node: Node, learnset_tree: Tree, move_detail: RichTextLabel):
	main = main_node
	tree = learnset_tree
	detail = move_detail
	_load_move_descriptions()
	tree.columns = COLUMNS.size()
	tree.column_titles_visible = true
	tree.hide_root = true
	tree.select_mode = Tree.SELECT_ROW
	tree.auto_tooltip = false # No hover tooltips repeating the cell text; click a move for details instead
	tree.item_selected.connect(_on_item_selected)
	for i in COLUMNS.size():
		var col = COLUMNS[i]
		tree.set_column_title(i, col[0])
		tree.set_column_expand(i, col[2])
		tree.set_column_clip_content(i, col[2])
		if col[1] > 0:
			tree.set_column_custom_minimum_width(i, col[1])
	detail.meta_clicked.connect(main._on_meta_clicked)
	show_pokemon("")

func _load_move_descriptions():
	var file = FileAccess.open(MOVE_DESCRIPTIONS_PATH, FileAccess.READ)
	if not file:
		printerr("WARNING: %s not found. Move descriptions disabled." % MOVE_DESCRIPTIONS_PATH)
		return
	var parsed = JSON.parse_string(file.get_as_text())
	if not parsed is Dictionary:
		printerr("WARNING: %s is not valid JSON. Move descriptions disabled." % MOVE_DESCRIPTIONS_PATH)
		return
	move_descriptions = parsed
	for id in move_descriptions:
		var entry: Dictionary = move_descriptions[id]
		_desc_by_name[LogParser.normalize_name(entry.get("name", ""))] = entry.get("desc", "")

# Fills the Tree for one Pokemon: Level Up / TM-HM / Egg / Tutor sections.
func show_pokemon(pname: String):
	tree.clear()
	show_move("")
	var root = tree.create_item()
	var key = pname.to_upper()

	if key.is_empty() or not main.randomized_pokedex.has(key):
		var hint = _add_header(root, "Search for a Pokemon to see its moves" if main.is_log_loaded else "Load a log to see learnsets")
		hint.set_custom_color(Col.LV, COLOR_DIM)
		return

	var pokemon: Dictionary = main.randomized_pokedex[key]
	if not main.learnsets.has(key):
		_add_header(root, "No moveset data in this log")
		return

	var ls: Dictionary = main.learnsets[key]
	var stab_types = [pokemon.type1.to_upper(), pokemon.type2.to_upper()]
	var sections = [
		["LEVEL UP", ls.level.map(func(e): return [("%d" % e.level) if e.level > 0 else "Evo", e.move])],
		["TM / HM", ls.tm.map(func(e): return [e.label, e.move])],
		["EGG MOVES", ls.egg.map(func(m): return ["-", m])],
		["MOVE TUTOR", ls.tutor.map(func(m): return ["-", m])],
	]
	for section in sections:
		var rows: Array = section[1]
		if rows.is_empty():
			continue
		var title = "%s (%d)" % [section[0], rows.size()]
		if ls.get("vanilla", false) and (section[0] == "LEVEL UP" or section[0] == "EGG MOVES"):
			title += "  - unchanged" # From vanilla data; move names/stats are still the randomized ones
		var header = _add_header(root, title)
		for row in rows:
			_add_move_row(header, row[0], row[1], stab_types)
			if section[0] == "TM / HM":
				_add_where_line(header, main.item_screen.tm_sources(row[0]))
			elif section[0] == "MOVE TUTOR":
				_add_where_line(header, main.item_screen.tutor_sources(row[1]))

	if root.get_first_child():
		tree.scroll_to_item(root.get_first_child())

# A dim line under the header's last move row: where to get that TM / which tutor teaches it.
func _add_where_line(header: TreeItem, sources: Array):
	if sources.is_empty():
		return
	var row = header.get_child(header.get_child_count() - 1)
	row.set_disable_folding(true)
	var line = tree.create_item(row)
	line.set_text(Col.LV, "     " + ", ".join(sources))
	line.set_custom_color(Col.LV, COLOR_DIM)
	line.set_expand_right(Col.LV, true)
	for i in COLUMNS.size():
		line.set_selectable(i, false)

func _add_header(parent: TreeItem, text: String) -> TreeItem:
	var item = tree.create_item(parent)
	item.set_text(Col.LV, text)
	item.set_expand_right(Col.LV, true) # Let the title run across the empty columns
	for i in COLUMNS.size():
		item.set_custom_bg_color(i, COLOR_HEADER_BG)
		item.set_selectable(i, false)
	return item

func _add_move_row(parent: TreeItem, lv_text: String, move_name: String, stab_types: Array):
	var item = tree.create_item(parent)
	var data: Dictionary = main.move_data.get(move_name.to_upper(), {})
	var move_type: String = data.get("type", "")
	var category: String = data.get("category", "")

	item.set_text(Col.LV, lv_text)
	item.set_text_alignment(Col.LV, HORIZONTAL_ALIGNMENT_CENTER)

	# Move name: gold when the move gets STAB from this Pokemon's (randomized) typing.
	item.set_text(Col.MOVE, data.get("name", move_name))
	item.set_metadata(Col.MOVE, move_name) # Read back when the row is clicked
	if category != "STATUS" and not move_type.is_empty() and stab_types.has(move_type):
		item.set_custom_color(Col.MOVE, COLOR_STAB)

	# Type: icon if we have one, text otherwise.
	var icon = main.get_scaled_type_icon(move_type)
	if icon:
		item.set_icon(Col.TYPE, icon)
	else:
		item.set_text(Col.TYPE, move_type.substr(0, 4) if not move_type.is_empty() else "?")
	item.set_text_alignment(Col.TYPE, HORIZONTAL_ALIGNMENT_CENTER)

	if data.is_empty():
		# Move missing from the log's Move Data section: show the name only.
		for col in [Col.CAT, Col.POW, Col.ACC, Col.PP]:
			item.set_text(col, "?")
			item.set_text_alignment(col, HORIZONTAL_ALIGNMENT_CENTER)
		return

	item.set_text(Col.CAT, category.substr(0, 4))
	item.set_custom_color(Col.CAT, CATEGORY_COLORS.get(category, COLOR_DIM))

	var power: int = data.power
	var acc: int = data.acc
	# Power 0 = status move, 1 = variable/fixed damage (Counter, Seismic Toss...). Accuracy 0 = never misses.
	item.set_text(Col.POW, "--" if power == 0 else ("VAR" if power == 1 else str(power)))
	item.set_text(Col.ACC, "--" if acc == 0 else str(acc))
	item.set_text(Col.PP, str(data.pp))
	for col in [Col.CAT, Col.POW, Col.ACC, Col.PP]:
		item.set_text_alignment(col, HORIZONTAL_ALIGNMENT_CENTER)
	if power <= 1:
		item.set_custom_color(Col.POW, COLOR_DIM)
	if acc == 0:
		item.set_custom_color(Col.ACC, COLOR_DIM)

func get_move_description(data: Dictionary, move_name: String) -> String:
	var id: int = data.get("id", 0)
	if id > 0 and move_descriptions.has(str(id)):
		return move_descriptions[str(id)].get("desc", "")
	# No move number (log without a Move Data section): fall back to the name, original name first.
	for candidate in [data.get("old_name", ""), move_name]:
		var key = LogParser.normalize_name(candidate)
		if not key.is_empty() and _desc_by_name.has(key):
			return _desc_by_name[key]
	return ""

func _on_item_selected():
	var item = tree.get_selected()
	if item == null:
		return
	var move_name = item.get_metadata(Col.MOVE)
	if move_name is String:
		show_move(move_name)

# --- Move details (under the learnset) ---

func show_move(move_name: String):
	var dim = COLOR_DIM.to_html(false)
	detail.clear()
	if move_name.is_empty():
		detail.append_text("[color=#%s]Click a move to see what it does.[/color]" % dim)
		return

	var data: Dictionary = main.move_data.get(move_name.to_upper(), {})
	var shown_name: String = data.get("name", move_name)

	# Line 1: name (+ original name if the randomizer renamed it)
	detail.append_text("[font_size=32]%s[/font_size]" % main.bbcode_escape(shown_name))
	var old_name: String = data.get("old_name", "")
	if not old_name.is_empty() and old_name.to_upper() != shown_name.to_upper():
		detail.append_text("  [color=#%s](was %s)[/color]" % [dim, main.bbcode_escape(old_name)])
	detail.append_text("\n")

	# Line 2: type icon, category, and the log's (randomized) numbers
	if not data.is_empty():
		var icon = main.get_scaled_type_icon(data.type)
		if icon:
			detail.add_image(icon)
			detail.append_text(" ")
		else:
			detail.append_text("%s " % data.type)
		var category: String = data.category
		var cat_color = CATEGORY_COLORS.get(category, COLOR_DIM).to_html(false)
		var power: int = data.power
		var power_text = "--" if power == 0 else ("Varies" if power == 1 else str(power))
		var acc_text = "Never misses" if data.acc == 0 else "%d%%" % data.acc
		detail.append_text("[color=#%s]%s[/color]   Power %s   Acc %s   PP %d\n" % [
			cat_color, category.capitalize(), power_text, acc_text, data.pp])

	# Line 3: effect description
	var desc = get_move_description(data, move_name)
	if desc.is_empty():
		detail.append_text("[color=#%s]No description available.[/color]" % dim)
	else:
		detail.append_text(main.bbcode_escape(desc))
	_write_move_sources(move_name, dim)

# Where a move comes from (TM: where it lies, gifts, shops; tutors) and who else learns it.
func _write_move_sources(move_name: String, dim: String):
	var norm = LogParser.normalize_name(move_name)
	var tm: String = main.tm_by_move.get(norm, "")
	if not tm.is_empty():
		detail.append_text("\n[color=#%s]%s[/color]" % [COLOR_STAB.to_html(false), tm])
		var sources: Array = main.item_screen.tm_sources(tm)
		if sources.is_empty(): # Game without an item list: the shops from the log
			for item_name in main.shop_items:
				if item_name.begins_with(tm + " ") or item_name == tm:
					sources = main.shop_items[item_name].map(func(shop): return "%s (shop)" % shop)
					break
		if not sources.is_empty():
			detail.append_text("[color=#%s]  -  %s[/color]" % [dim, main.bbcode_escape(", ".join(sources))])
	var tutors: Array = main.item_screen.tutor_sources(move_name)
	if not tutors.is_empty():
		detail.append_text("\n[color=#%s]MOVE TUTOR[/color][color=#%s]  -  %s[/color]" % [COLOR_STAB.to_html(false), dim, main.bbcode_escape(", ".join(tutors))])
	var learners: Array = main.search_filters.move_learners.get(norm, [])
	if learners.is_empty():
		return
	var names = learners.map(func(k): return main.randomized_pokedex.get(k, {}).get("name_display", k))
	names.sort()
	detail.append_text("\n\n[color=#%s]LEARNED BY %d:[/color] " % [dim, names.size()])
	detail.append_text(", ".join(names.map(func(n): return main.pokemon_link(n))))
	detail.append_text("\n[url=filter:%s]Filter search by this move[/url]" % move_name)
