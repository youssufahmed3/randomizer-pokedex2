class_name ItemScreen
extends Node2D
## ITEMS tab: every item ball, hidden item and NPC gift per location, in story order, with what it
## takes to reach it. Field items show what's really there when the ROM is loaded (UPR doesn't log
## field items). Click an item to tick it off; progress is saved with the run's tracker. While DeSmuME
## is followed live, the area you're in is pinned to the top and opened, and
## items you pick up are ticked off by themselves, from the game's own flags (item_flags.json).
## At the bottom: every TM/HM and move tutor with where to get it (tutor_locations.json, tm_extra.json).

# Item data per PokeAPI version group (what the log's game is detected as). Black/White and
# Black 2/White 2 share their files: the item spots are the same in both versions.
const DATA_PATHS = {"9": "res://platinum_items.json", "10": "res://hgss_items.json",
	"11": "res://bw_items.json", "14": "res://b2w2_items.json"}
# Story order: the order you reach each area in a normal playthrough. Areas not listed keep their place
# after these. Names are compared loosely (case, apostrophes, accents).
const STORY_ORDER = {
	"9": ["Twinleaf Town", "Verity Lakefront", "Lake Verity", "Route 202", "Jubilife City", "Trainers' School",
		"Route 203", "Oreburgh Gate", "Oreburgh City", "Oreburgh Mine", "Route 204", "Ravaged Path",
		"Floaroma Meadow", "Valley Windworks", "Route 205", "Eterna Forest", "Old Chateau", "Eterna City",
		"T.G. Eterna Bldg", "Route 211", "Route 206", "Wayward Cave", "Route 207", "Mt. Coronet", "Route 208",
		"Hearthome City", "Amity Square", "Route 209", "Solaceon Town", "Solaceon Ruins", "Route 210", "Route 215",
		"Veilstone City", "Route 214", "Maniac Tunnel", "Valor Lakefront", "Grand Lake", "Route 213",
		"Pastoria City", "Great Marsh", "Route 212", "Pokémon Mansion", "Celestic Town", "Fuego Ironworks",
		"Route 219", "Route 220", "Route 221", "Route 218", "Canalave City", "Iron Island", "Lake Valor",
		"Route 216", "Route 217", "Acuity Lakefront", "Snowpoint City", "Lake Acuity", "Galactic HQ", "Route 222",
		"Sunyshore City", "Route 223", "Victory Road", "Pokémon League", "Route 224", "Fullmoon Island",
		"Snowpoint Temple", "Battle Park", "Survival Area", "Route 225", "Route 226", "Route 227", "Stark Mountain",
		"Route 228", "Route 229", "Resort Area", "Route 230"],
	"10": ["New Bark Town", "Route 29", "Cherrygrove City", "Route 30", "Route 31", "Violet City", "Sprout Tower",
		"Ruins of Alph", "Route 32", "Union Cave", "Azalea Town", "Slowpoke Well", "Ilex Forest", "Route 34",
		"Goldenrod City", "Route 35", "National Park", "Pokéathlon Dome", "Route 36", "Ecruteak City",
		"Burned Tower", "Bellchime Trail", "Bell Tower", "Route 38", "Route 39", "Olivine City", "Lighthouse",
		"Route 40", "Route 41", "Cianwood City", "Cliff Edge Gate", "Route 47", "Cliff Cave", "Route 48",
		"Safari Zone Gate", "Route 42", "Mt. Mortar", "Route 43", "Lake of Rage", "Team Rocket HQ", "Radio Tower",
		"Route 44", "Ice Path", "Dragon's Den", "Route 45", "Route 46", "Dark Cave", "Whirl Islands", "Route 27",
		"Tohjo Falls", "Route 26", "Victory Road", "Indigo Plateau", "Frontier Access", "Vermilion City",
		"Diglett's Cave", "Route 6", "Route 11", "Route 5", "Route 7", "Celadon City", "Route 8", "Route 10",
		"Rock Tunnel", "Route 9", "Cerulean City", "Route 25", "Route 12", "Route 13", "Route 15", "Fuchsia City",
		"Route 17", "Route 19", "Route 20", "Seafoam Islands", "Cinnabar Island", "Route 21", "Viridian City",
		"Route 2", "Viridian Forest", "Pewter City", "Route 3", "Mt. Moon", "Route 4", "Route 28", "Mt. Silver",
		"Mt. Silver Cave", "Cerulean Cave"],
	"11": ["Route 1", "Route 2", "Striaton City", "Dreamyard", "Route 3", "Wellspring Cave", "Nacrene City",
		"Pinwheel Forest", "Castelia City", "Route 4", "Desert Resort", "Relic Castle", "Nimbasa City", "Route 16",
		"Lostlorn Forest", "Route 5", "Driftveil City", "Cold Storage", "Route 6", "Chargestone Cave",
		"Mistralton City", "Route 7", "Celestial Tower", "Twist Mountain", "Icirrus City", "Dragonspiral Tower",
		"Route 8", "Moor of Icirrus", "Route 9", "Shopping Mall", "Opelucid City", "Route 10", "Victory Road",
		"Challenger's Cave", "N's Castle", "Liberty Garden", "Mistralton Cave", "Guidance Chamber", "Route 11",
		"Village Bridge", "Route 12", "Route 13", "Giant Chasm", "Lacunosa Town", "Route 14", "Abundant Shrine",
		"Undella Town", "Undella Bay", "Abyssal Ruins", "Black City", "White Forest", "Route 15", "Route 17",
		"Route 18", "P2 Laboratory", "Anville Town"],
	"14": ["Aspertia City", "Route 19", "Floccesy Town", "Route 20", "Floccesy Ranch", "Virbank City",
		"Virbank Complex", "Castelia City", "Castelia Sewers", "Route 4", "Desert Resort", "Relic Castle",
		"Nimbasa City", "Route 16", "Lostlorn Forest", "Route 5", "Driftveil City", "Relic Passage", "PWT",
		"Route 6", "Chargestone Cave", "Mistralton City", "Route 7", "Celestial Tower", "Reversal Mountain",
		"Strange House", "Undella Town", "Undella Bay", "Route 13", "Lacunosa Town", "Route 12", "Village Bridge",
		"Route 11", "Opelucid City", "Route 9", "Shopping Mall", "Route 21", "Route 22", "Humilau City",
		"Seaside Cave", "Plasma Frigate", "Giant Chasm", "Route 23", "Victory Road", "Route 14", "Abundant Shrine",
		"Black City", "White Forest", "Route 15", "Mistralton Cave", "Guidance Chamber", "Clay Tunnel",
		"Twist Mountain", "Icirrus City", "Moor of Icirrus", "Route 8", "Dragonspiral Tower", "N's Castle",
		"Nacrene City", "Pinwheel Forest", "Route 3", "Striaton City", "Dreamyard", "Wellspring Cave", "Route 2",
		"Accumula Town", "Route 1", "Nuvema Town", "Route 17", "Route 18", "P2 Laboratory", "Nature Preserve",
		"Abyssal Ruins"],
}
const ITEM_FLAGS_PATH = "res://item_flags.json" # Version group -> event flag per item ball / hidden item
const TUTOR_LOCATIONS_PATH = "res://tutor_locations.json" # Version group -> {place, cost} per tutor slot
const TM_EXTRA_PATH = "res://tm_extra.json" # Version group -> TM -> places it isn't a field item (gyms, stores...)
const COLOR_GOLD = Color(0.898, 0.796, 0.302)
const COLOR_DIM = Color(0.541, 0.565, 0.6)
const COLOR_HEADER_BG = Color(0.145, 0.165, 0.196)
const COLOR_TEXT = Color(0.91, 0.902, 0.875)
const COLOR_GOT = Color(0.55, 0.85, 0.45)
const COLOR_REQ = Color(0.55, 0.75, 0.95)
const COLOR_GIFT = Color(0.82, 0.62, 0.95) # Given by someone (not an item ball): not randomized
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
var _order: Array = []  # Indexes into _data.locations, in story order
var _here_place := ""   # Where the player is (live from DeSmuME), "" when unknown
var _here_index := -1   # _data.locations index of that place, -1 when it has no items
var _item_flags := {}   # From ITEM_FLAGS_PATH
var _tutor_locations := {} # From TUTOR_LOCATIONS_PATH
var _tm_extra := {}        # From TM_EXTRA_PATH
var _last_flags := PackedByteArray() # The flags at the previous live update, to see items being picked up

func setup(main_node: Node):
	main = main_node
	var flags_file = FileAccess.open(ITEM_FLAGS_PATH, FileAccess.READ)
	if flags_file:
		var parsed = JSON.parse_string(flags_file.get_as_text())
		if parsed is Dictionary:
			_item_flags = parsed
	var tutor_file = FileAccess.open(TUTOR_LOCATIONS_PATH, FileAccess.READ)
	if tutor_file:
		var parsed = JSON.parse_string(tutor_file.get_as_text())
		if parsed is Dictionary:
			_tutor_locations = parsed
	var extra_file = FileAccess.open(TM_EXTRA_PATH, FileAccess.READ)
	if extra_file:
		var parsed = JSON.parse_string(extra_file.get_as_text())
		if parsed is Dictionary:
			_tm_extra = parsed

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
		_order = _story_order()
		_here_place = ""
		_here_index = -1
	return not _data.is_empty()

static func _norm(name: String) -> String:
	return NuzlockeScreen.norm_place(name)

func _story_order() -> Array:
	var rank = {}
	var listed: Array = STORY_ORDER.get(_data_group, [])
	for i in listed.size():
		rank[_norm(listed[i])] = i
	var order = range(_data.get("locations", []).size())
	# Listed areas by their story position, the rest after them in the data's own order
	order.sort_custom(func(a, b):
		var ra = rank.get(_norm(_data.locations[a].name), listed.size() + a)
		var rb = rank.get(_norm(_data.locations[b].name), listed.size() + b)
		return ra < rb)
	return order

# Live update from DeSmuME: when the player enters a different place, pin and open it.
func on_live_updated():
	var place = main.nuzlocke_screen.current_place() if _supported() else ""
	var ticked = _sync_collected(place)
	if place == _here_place:
		if ticked:
			refresh()
		return
	_here_place = place
	_here_index = -1
	for i in _data.get("locations", []).size():
		if _norm(_data.locations[i].name) == _norm(place):
			_here_index = i
	refresh()
	if tree.get_root() and tree.get_root().get_first_child():
		tree.scroll_to_item(tree.get_root().get_first_child(), true)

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

# Story position of an area (its STORY_ORDER index), 9999 when it isn't listed.
func _story_rank(name: String) -> int:
	var listed: Array = STORY_ORDER.get(_data_group, [])
	for i in listed.size():
		if _norm(listed[i]) == _norm(name):
			return i
	return 9999

static func _flag_set(flags: PackedByteArray, flag: int) -> bool:
	return flag >= 0 and flag / 8 < flags.size() and (flags[flag / 8] >> (flag % 8)) & 1 == 1

# Ticks off items the game says are picked up (each item ball / hidden item has an event flag). A flag
# seen turning on in the area you're in is a pickup. One already on when DeSmuME connects only counts in areas up to the
# furthest point you've been seen in the story: some balls start "hidden" (flag on) until an event, like
# Fullmoon Island's. Only ticks made here are ever undone (the flag going off again: an older save).
# Returns whether the tracker changed.
func _sync_collected(place: String) -> bool:
	var live: LiveLink = main.nuzlocke_screen.live
	var table: Dictionary = _item_flags.get(_data_group, {})
	if _data.is_empty() or table.is_empty() or live.flags.is_empty() or not main.nuzlocke_screen._live_matches_log():
		_last_flags = PackedByteArray()
		return false
	var state: Dictionary = main.nuzlocke_screen._state()
	var changed = false
	var here_rank = _story_rank(place) if not place.is_empty() else -1
	if here_rank < 9999 and here_rank > int(state.get("furthest", -1)):
		state.furthest = here_rank
		changed = true
	var furthest = int(state.get("furthest", -1))
	var balls: Dictionary = table.get("ball", {})
	var hidden: Array = table.get("hidden", [])
	for loc in _data.locations:
		var reachable = _story_rank(loc.name) <= furthest
		var here = not place.is_empty() and _norm(loc.name) == _norm(place)
		for i in loc.items.size():
			var entry: Dictionary = loc.items[i]
			var flag = -1
			if entry.kind == "ball":
				flag = int(balls.get(str(int(entry.slot)), -1))
			elif entry.kind == "hidden" and int(entry.slot) < hidden.size():
				flag = int(hidden[int(entry.slot)])
			if flag < 0:
				continue
			var now = _flag_set(live.flags, flag)
			var picked_up = here and now and not _last_flags.is_empty() and not _flag_set(_last_flags, flag)
			var tid = _track_id(loc.name, entry, i)
			if now and not main.tracker.has(tid) and (picked_up or reachable):
				main.tracker[tid] = {"status": "item", "auto": true}
				changed = true
			elif not now and main.tracker.get(tid, {}).get("auto", false):
				main.tracker.erase(tid)
				changed = true
	_last_flags = live.flags
	if changed:
		main.save_tracker()
	return changed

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
	_add_legend(root)
	if not _here_place.is_empty() and _here_index < 0:
		_add_header(root, "You're in %s: no items here" % _here_place).set_custom_color(0, COLOR_DIM)
	var order = _order.duplicate()
	if _here_index >= 0:
		order.erase(_here_index)
		order.push_front(_here_index)
	for loc_index in order:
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
		var here = loc_index == _here_index
		var header = _add_header(root, "%s  - YOU ARE HERE" % loc.name if here else loc.name)
		header.set_text(1, "%d / %d" % [loc_got, loc.items.size()])
		header.set_text_alignment(1, HORIZONTAL_ALIGNMENT_RIGHT)
		header.set_custom_color(1, COLOR_GOT if loc_got == loc.items.size() else COLOR_DIM)
		header.set_selectable(0, true)
		header.set_selectable(1, true)
		header.set_metadata(0, {"kind": "location", "index": loc_index})
		for r in rows:
			_add_item(header, r[0], r[1], r[2], r[3])
		header.collapsed = query.is_empty() and not here
	_add_tm_section(root, query)
	_add_tutor_section(root, query)
	_set_summary(got, total)

# Where to get a TM/HM ("TM09"): the places it lies (what's there now, with the ROM loaded), who gives it,
# gym leaders, stores and prize counters (Platinum), and the log's shops selling it. [] when unknown.
func tm_sources(tm: String) -> Array:
	var out = []
	if not _supported():
		return out
	for loc in _data.locations:
		for entry in loc.items:
			var name: String = _current(entry).name
			if name == tm or name.begins_with(tm + " "):
				var where: String = loc.name
				if entry.kind == "hidden":
					where += " (hidden)"
				elif entry.kind == "other":
					where += " (gift)"
				if not out.has(where):
					out.append(where)
	for where in _tm_extra.get(_data_group, {}).get(tm, []):
		if not out.has(where):
			out.append(where)
	for item_name in main.shop_items:
		if item_name == tm or item_name.begins_with(tm + " "):
			for shop in main.shop_items[item_name]:
				out.append("%s (shop)" % shop)
	return out

# Who teaches a move: ["Route 212 (2 Red, 4 Blue Shards)", ...] from the log's tutor list.
func tutor_sources(move_name: String) -> Array:
	var out = []
	var places: Array = _tutor_locations.get(main.version_group, [])
	var norm = LogParser.normalize_name(move_name)
	for i in mini(main.tutor_moves.size(), places.size()):
		if LogParser.normalize_name(main.tutor_moves[i]) == norm:
			out.append("%s (%s)" % [places[i].place, places[i].cost])
	return out

# Bottom of the list: every TM/HM with its (randomized) move and where to get it.
func _add_tm_section(root: TreeItem, query: String):
	var tms = main.tm_moves.keys()
	tms.sort_custom(func(a, b): return (a.begins_with("HM") == b.begins_with("HM") and a < b) or (a.begins_with("TM") and b.begins_with("HM")))
	var rows = []
	for tm in tms:
		var sources = tm_sources(tm)
		var where = ", ".join(sources)
		if sources.is_empty():
			where = "Not placed in this ROM's items, or bought with BP" if _tm_extra.has(_data_group) else "Not a field item: a gym reward, store, prize or BP TM"
		var text = "%s %s" % [tm, main.tm_moves[tm]]
		if query.is_empty() or (text + " " + where + " tm hm").to_lower().contains(query):
			rows.append([text, where])
	if rows.is_empty():
		return
	var header = _add_header(root, "TMs & HMs (%d)" % rows.size())
	_add_source_rows(header, rows, query)

# Bottom of the list: the move tutors, each move with where it's taught and its price.
func _add_tutor_section(root: TreeItem, query: String):
	var places: Array = _tutor_locations.get(main.version_group, [])
	var rows = []
	for i in mini(main.tutor_moves.size(), places.size()):
		var where = "%s  -  %s" % [places[i].place, places[i].cost]
		if query.is_empty() or (main.tutor_moves[i] + " " + where + " tutor").to_lower().contains(query):
			rows.append([main.tutor_moves[i], where])
	if rows.is_empty():
		return
	var header = _add_header(root, "MOVE TUTORS (%d)" % rows.size())
	_add_source_rows(header, rows, query)

# [name, where] rows under a section header: the name, and a dim line saying where under it.
func _add_source_rows(header: TreeItem, rows: Array, query: String):
	header.set_selectable(0, true)
	header.set_selectable(1, true)
	header.set_metadata(0, {"kind": "location"}) # Click to open/close, like the places
	for r in rows:
		var item = tree.create_item(header)
		item.set_text(0, "  " + r[0])
		item.set_custom_color(0, COLOR_TEXT)
		item.set_disable_folding(true)
		item.set_selectable(0, false)
		item.set_selectable(1, false)
		var line = tree.create_item(item)
		line.set_text(0, "      " + r[1])
		line.set_custom_color(0, COLOR_DIM)
		line.set_expand_right(0, true)
		line.set_selectable(0, false)
		line.set_selectable(1, false)
	header.collapsed = query.is_empty()

func _set_summary(got: int, total: int):
	var note = "notes: Bulbapedia (CC BY-NC-SA)" if _rom_ready() else "load the ROM to see randomized items"
	summary.text = "%d of %d collected  -  %s" % [got, total, note]

func _matches(loc: String, entry: Dictionary, current: Dictionary, query: String) -> bool:
	var hay = " ".join([loc, current.name, entry.vanilla, entry.desc, entry.area, " ".join(entry.req),
		"hidden" if entry.kind == "hidden" else "", "gift" if entry.kind == "other" else ""]).to_lower()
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

# What the colors mean, as one line of colored words on top of the list.
func _add_legend(root: TreeItem):
	var item = tree.create_item(root)
	item.set_cell_mode(0, TreeItem.CELL_MODE_CUSTOM)
	item.set_custom_draw_callback(0, _draw_legend)
	item.custom_minimum_height = 28
	item.set_expand_right(0, true)
	for col in tree.columns:
		item.set_selectable(col, false)

func _draw_legend(item: TreeItem, rect: Rect2):
	var font = tree.get_theme_font("font")
	var size = tree.get_theme_font_size("font_size")
	var x = rect.position.x + 8
	var y = rect.position.y + (rect.size.y + font.get_ascent(size) - font.get_descent(size)) / 2
	var parts = [["Item ball", COLOR_TEXT], ["Randomized", COLOR_GOLD], ["Gift", COLOR_GIFT],
		["Collected", COLOR_DIM]]
	if not _rom_ready():
		parts.remove_at(1) # Without the ROM nothing shows as randomized
	for part in parts:
		tree.draw_string(font, Vector2(x, y), part[0], HORIZONTAL_ALIGNMENT_LEFT, -1, size, part[1])
		x += font.get_string_size(part[0], HORIZONTAL_ALIGNMENT_LEFT, -1, size).x + 28

func _add_item(parent: TreeItem, entry: Dictionary, current: Dictionary, tid: String, collected: bool):
	var item = tree.create_item(parent)
	item.set_text(0, "  " + current.name)
	var tags = []
	if entry.kind == "other":
		tags.append("GIFT")
	if entry.kind == "hidden":
		tags.append("HIDDEN")
	for r in entry.req:
		tags.append(REQ_SHORT.get(r, r.to_upper()))
	item.set_disable_folding(true)
	item.set_metadata(0, {"kind": "item", "id": tid, "tags": " ".join(tags),
		"color": COLOR_GIFT if entry.kind == "other" else (COLOR_GOLD if current.changed else COLOR_TEXT)})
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
