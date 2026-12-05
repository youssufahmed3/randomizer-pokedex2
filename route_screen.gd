class_name RouteScreen
extends Node2D
## ROUTES tab: an encounter tracker. Every route/area from the log with what appears there,
## plus starters, static encounters/gifts and in-game trades. Mark each one caught, dead or missed;
## progress is saved per run (main.tracker / main.save_tracker()). While DeSmuME is followed live
## (Platinum, HGSS, BW, B2W2), the wild areas of the place you're in are pinned to the top and opened.

const COLOR_GOLD = Color(0.898, 0.796, 0.302)
const COLOR_DIM = Color(0.541, 0.565, 0.6)
const COLOR_HEADER_BG = Color(0.145, 0.165, 0.196)
const COLOR_TEXT = Color(0.91, 0.902, 0.875)
const COLOR_CAUGHT = Color(0.55, 0.85, 0.45)
const COLOR_DEAD = Color(0.9, 0.45, 0.4)

enum MenuId { CAUGHT, DEAD, MISSED, CLEAR, OPEN }

var main: Node
var filter_edit: LineEdit
var summary: Label
var tree: Tree
var card: Panel
var menu: PopupMenu
var _menu_context = {} # {area, pokemon}
var _dots_icon: Texture2D
var _sections = []
var _area_items = {} # area id -> [TreeItem, area]
var _here_place := "" # Where the player is (live from DeSmuME), "" when unknown

func setup(main_node: Node):
	main = main_node
	filter_edit = LineEdit.new()
	filter_edit.placeholder_text = "Find a route or Pokemon..."
	filter_edit.clear_button_enabled = true
	filter_edit.context_menu_enabled = false
	filter_edit.position = Vector2(12, 186)
	filter_edit.size = Vector2(576, 38)
	filter_edit.text_changed.connect(func(_t): refresh())
	add_child(filter_edit)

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
	tree.set_column_custom_minimum_width(1, 210)
	tree.item_selected.connect(_on_item_selected)
	tree.button_clicked.connect(_on_button_clicked)
	add_child(tree)

	summary = Label.new()
	summary.theme_type_variation = &"DimLabel"
	summary.position = Vector2(14, 766)
	summary.size = Vector2(574, 18)
	add_child(summary)

	menu = PopupMenu.new()
	menu.id_pressed.connect(_on_menu_id_pressed)
	add_child(menu)
	_dots_icon = _make_dots_icon()

# Groups of encounter "areas": [section title, [{id, name, mons: [{name, min, max}]}]]
func _build_sections() -> Array:
	var sections = []
	if not main.starters.is_empty():
		sections.append(["STARTER", [{"id": "starter", "name": "Starter Pokemon",
			"mons": main.starters.map(func(n): return {"name": n, "min": 5, "max": 5, "levels": false})}]])
	var wild = []
	for area in main.wild_areas:
		wild.append({"id": "wild:" + area, "name": area, "mons": main.wild_areas[area]})
	if not wild.is_empty():
		sections.append(["WILD AREAS", wild])
	var statics = []
	for i in main.statics.size():
		var s: Dictionary = main.statics[i]
		statics.append({"id": "static:%d" % i, "name": "%s%s  (was %s)" % [s.new, " egg" if s.egg else "", s.old],
			"mons": [{"name": s.new, "min": 0, "max": 0, "levels": false}]})
	if not statics.is_empty():
		sections.append(["STATIC ENCOUNTERS & GIFTS", statics])
	var trades = []
	for i in main.trades.size():
		var t: Dictionary = main.trades[i]
		trades.append({"id": "trade:%d" % i, "name": "Trade %s for %s" % [t.requested, t.given],
			"mons": [{"name": t.given, "min": 0, "max": 0, "levels": false}]})
	if not trades.is_empty():
		sections.append(["IN-GAME TRADES", trades])
	return sections

func refresh():
	if tree == null:
		return
	tree.clear()
	_area_items = {}
	var root = tree.create_item()
	_sections = _build_sections()
	if _sections.is_empty():
		var hint = _add_header(root, "No encounter data in this log" if main.is_log_loaded else "Load a log to track encounters")
		hint.set_custom_color(0, COLOR_DIM)
		summary.text = ""
		return

	var query = filter_edit.text.strip_edges().to_lower()
	# The current place's wild areas go in their own section on top (moved, not copied)
	var here_ids = {}
	if not _here_place.is_empty():
		var prefix = NuzlockeScreen.norm_place(_here_place)
		var here = []
		for section in _sections:
			for area in section[1]:
				var name = NuzlockeScreen.norm_place(area.name)
				if area.id.begins_with("wild:") and (name == prefix or name.begins_with(prefix + " ")):
					here.append(area)
					here_ids[area.id] = true
		if here.is_empty():
			_add_header(root, "You're in %s: no wild encounters here" % _here_place).set_custom_color(0, COLOR_DIM)
		else:
			var header = _add_header(root, "YOU ARE HERE: %s (%d)" % [_here_place, here.size()])
			for area in here:
				_add_area(header, area, false)
	for section in _sections:
		var shown = section[1].filter(func(a): return not here_ids.has(a.id) and _matches(a, query))
		if shown.is_empty():
			continue
		var header = _add_header(root, "%s (%d)" % [section[0], shown.size()])
		for area in shown:
			_add_area(header, area, query.is_empty())
	_update_summary()

# Live update from DeSmuME: when the player enters a different place, pin its wild areas.
func on_live_updated():
	var place = main.nuzlocke_screen.current_place() if main.is_log_loaded else ""
	if place == _here_place:
		return
	_here_place = place
	refresh()
	if tree.get_root() and tree.get_root().get_first_child():
		tree.scroll_to_item(tree.get_root().get_first_child(), true)

func _update_summary():
	var counts = {"caught": 0, "dead": 0, "missed": 0}
	var total = 0
	for section in _sections:
		for area in section[1]:
			total += 1
			var status = main.tracker.get(area.id, {}).get("status", "")
			if counts.has(status):
				counts[status] += 1
	summary.text = "CAUGHT %d   DEAD %d   MISSED %d   -   %d of %d encounters used" % [
		counts.caught, counts.dead, counts.missed, counts.caught + counts.dead + counts.missed, total]

func _matches(area: Dictionary, query: String) -> bool:
	if query.is_empty() or area.name.to_lower().contains(query):
		return true
	return area.mons.any(func(m): return _display(m.name).to_lower().contains(query))

func _display(pokemon: String) -> String:
	return main.randomized_pokedex.get(pokemon.to_upper(), {}).get("name_display", pokemon)

func _add_header(parent: TreeItem, text: String) -> TreeItem:
	var item = tree.create_item(parent)
	item.set_text(0, text)
	item.set_custom_color(0, COLOR_GOLD)
	for col in tree.columns:
		item.set_custom_bg_color(col, COLOR_HEADER_BG)
		item.set_selectable(col, false)
	return item

func _add_area(parent: TreeItem, area: Dictionary, collapsed: bool):
	var item = tree.create_item(parent)
	item.set_text(0, area.name)
	item.set_autowrap_mode(0, TextServer.AUTOWRAP_WORD_SMART)
	item.set_metadata(0, {"kind": "area", "area": area.id})
	item.set_text_alignment(1, HORIZONTAL_ALIGNMENT_RIGHT)
	item.add_button(1, _dots_icon, 0)
	for mon in area.mons:
		var child = tree.create_item(item)
		child.set_text(0, "    " + _display(mon.name))
		child.set_metadata(0, {"kind": "pokemon", "area": area.id, "pokemon": _display(mon.name)})
		if mon.get("levels", true):
			child.set_text(1, ("Lv%d" % mon.min) if mon.min == mon.max else ("Lv%d-%d" % [mon.min, mon.max]))
		child.set_text_alignment(1, HORIZONTAL_ALIGNMENT_RIGHT)
		child.set_custom_color(1, COLOR_GOLD)
	_area_items[area.id] = item
	_style_area(item)
	item.collapsed = collapsed

# Colors an area row (and its Pokemon) from the tracker record.
func _style_area(item: TreeItem):
	var area_id: String = item.get_metadata(0).area
	var record: Dictionary = main.tracker.get(area_id, {})
	item.set_text(1, "")
	item.clear_custom_color(0)
	match record.get("status", ""):
		"caught":
			item.set_text(1, _display(record.pokemon))
			item.set_custom_color(1, COLOR_CAUGHT)
			item.set_custom_color(0, COLOR_DIM)
		"dead":
			item.set_text(1, "%s - DEAD" % _display(record.pokemon))
			item.set_custom_color(1, COLOR_DEAD)
			item.set_custom_color(0, COLOR_DIM)
		"missed":
			item.set_text(1, "MISSED")
			item.set_custom_color(1, COLOR_DIM)
			item.set_custom_color(0, COLOR_DIM)
	var child = item.get_first_child()
	while child:
		child.clear_custom_color(0)
		if not record.get("pokemon", "").is_empty() and record.get("pokemon", "") == child.get_metadata(0).pokemon:
			child.set_custom_color(0, COLOR_CAUGHT if record.status == "caught" else COLOR_DEAD)
		child = child.get_next()

func _on_item_selected():
	var item = tree.get_selected()
	if item == null:
		return
	var meta = item.get_metadata(0)
	tree.deselect_all.call_deferred()
	if not meta is Dictionary:
		return
	if meta.kind == "area":
		item.collapsed = not item.collapsed
	elif meta.kind == "pokemon":
		_show_menu({"area": meta.area, "pokemon": meta.pokemon})

func _on_button_clicked(item: TreeItem, _column: int, _id: int, _mouse_button: int):
	var meta = item.get_metadata(0)
	if meta is Dictionary and meta.kind == "area":
		_show_menu({"area": meta.area, "pokemon": ""})

func _show_menu(context: Dictionary):
	_menu_context = context
	menu.clear()
	var record: Dictionary = main.tracker.get(context.area, {})
	if not context.pokemon.is_empty():
		menu.add_item("Caught %s here" % context.pokemon, MenuId.CAUGHT)
		menu.add_item("Caught %s - fainted (dead)" % context.pokemon, MenuId.DEAD)
		menu.add_item("Open %s in Pokedex" % context.pokemon, MenuId.OPEN)
	else:
		if record.get("status", "") == "caught":
			menu.add_item("Mark %s as dead" % _display(record.pokemon), MenuId.DEAD)
		menu.add_item("Missed / failed this encounter", MenuId.MISSED)
	if not record.is_empty():
		menu.add_separator()
		menu.add_item("Clear", MenuId.CLEAR)
	menu.reset_size()
	var mouse = Vector2i(get_viewport().get_mouse_position())
	var size = menu.get_contents_minimum_size()
	mouse.x = clampi(mouse.x, 4, int(get_viewport_rect().size.x - size.x - 4))
	mouse.y = clampi(mouse.y, 4, int(get_viewport_rect().size.y - size.y - 4))
	menu.popup(Rect2i(mouse, Vector2i(size)))

func _on_menu_id_pressed(id: int):
	var area: String = _menu_context.get("area", "")
	var pokemon: String = _menu_context.get("pokemon", "")
	var record: Dictionary = main.tracker.get(area, {})
	match id:
		MenuId.CAUGHT:
			main.tracker[area] = {"status": "caught", "pokemon": pokemon}
		MenuId.DEAD:
			main.tracker[area] = {"status": "dead", "pokemon": pokemon if not pokemon.is_empty() else record.get("pokemon", "")}
		MenuId.MISSED:
			main.tracker[area] = {"status": "missed", "pokemon": ""}
		MenuId.CLEAR:
			main.tracker.erase(area)
		MenuId.OPEN:
			main.open_pokemon(pokemon)
			return
	main.save_tracker()
	if _area_items.has(area):
		_style_area(_area_items[area])
	_update_summary()

# Three-dot "more" button, 2x pixel art.
static func _make_dots_icon() -> Texture2D:
	var img = Image.create(10, 2, false, Image.FORMAT_RGBA8)
	for x in [0, 1, 4, 5, 8, 9]:
		for y in 2:
			img.set_pixel(x, y, Color(0.75, 0.77, 0.8))
	img.resize(20, 4, Image.INTERPOLATE_NEAREST)
	return ImageTexture.create_from_image(img)

# Extra window height (beyond the 800px design) goes to the list.
func fit_height(extra: float):
	card.size.y = 530 + extra
	tree.size.y = 522 + extra
	summary.position.y = 766 + extra
