class_name SearchFilters
extends RefCounted
## Search filters (type, ability, learns move, BST, wild, fully evolved): the popup under the funnel
## button, and the per-Pokemon index that keeps filtering instant while typing.

const TYPE_NAMES = ["Normal", "Fighting", "Flying", "Poison", "Ground", "Rock", "Bug", "Ghost", "Steel",
	"Fire", "Water", "Grass", "Electric", "Psychic", "Ice", "Dragon", "Dark", "Fairy"]
const PANEL_WIDTH = 390
const LEARN_METHODS = [["level", "LEVEL UP"], ["tm", "TM/HM"], ["tutor", "TUTOR"], ["egg", "EGG"]]
const COLOR_DIM = Color(0.541, 0.565, 0.6)
const COLOR_GOLD = Color(0.898, 0.796, 0.302)
const COLOR_BAD = Color(0.85, 0.45, 0.4)

var main: Node
var filters = {}
var popup: PopupPanel
var _ui = {}
var move_names = {}        # normalized -> display name, every move any Pokemon in this log can learn
var move_learners = {}     # normalized move -> [POKEMON KEY, ...] (any learn method)
var _learn_index = {}      # POKEMON KEY -> {"level": {normalized move: true}, "tm": ..., "tutor": ..., "egg": ...}
var _move_resolved = ""    # normalized name of the move the move filter resolved to

static func default_filters() -> Dictionary:
	return {"type_a": "", "type_b": "", "ability": "", "move": "", "methods": ["level"],
		"bst_min": -1, "bst_max": -1, "wild": false, "final": false}

func setup(main_node: Node):
	main = main_node
	_build_panel()

func active_count() -> int:
	if filters.is_empty():
		return 0
	var n = 0
	for key in ["type_a", "type_b", "ability", "move"]:
		if not filters[key].is_empty(): n += 1
	if filters.bst_min >= 0: n += 1
	if filters.bst_max >= 0: n += 1
	if filters.wild: n += 1
	if filters.final: n += 1
	return n

func passes(key: String) -> bool:
	if active_count() == 0:
		return true
	var p: Dictionary = main.randomized_pokedex[key]
	var types = [p.type1.to_upper(), p.type2.to_upper()]
	for type_key in ["type_a", "type_b"]:
		if not filters[type_key].is_empty() and not types.has(filters[type_key]):
			return false
	if filters.bst_min >= 0 and p.total < filters.bst_min:
		return false
	if filters.bst_max >= 0 and p.total > filters.bst_max:
		return false
	if filters.wild and main.wild_locations.get(key, []).is_empty():
		return false
	if filters.final and not main.evolutions.get(key, []).is_empty():
		return false
	if not filters.ability.is_empty():
		var wanted = LogParser.normalize_name(filters.ability)
		if not p.abilities.any(func(a): return LogParser.normalize_name(a.name).contains(wanted)):
			return false
	if not filters.move.is_empty():
		if _move_resolved.is_empty():
			return false # Typed a move that nobody in this log learns
		var learned: Dictionary = _learn_index.get(key, {})
		var methods: Array = filters.methods if not filters.methods.is_empty() else LEARN_METHODS.map(func(m): return m[0])
		if not methods.any(func(m): return learned.get(m, {}).has(_move_resolved)):
			return false
	return true

func matching_count() -> int:
	var count = 0
	for key in main.randomized_pokedex:
		if passes(key):
			count += 1
	return count

# Precomputes normalized move names per Pokemon (call after loading a log).
func rebuild_index():
	move_names = {}
	_learn_index = {}
	move_learners = {}
	for key in main.learnsets:
		var ls: Dictionary = main.learnsets[key]
		var entry = {
			"level": ls.level.map(func(e): return e.move),
			"tm": ls.tm.map(func(e): return e.move),
			"tutor": ls.tutor,
			"egg": ls.egg,
		}
		var index = {}
		for method in entry:
			var moves_set = {}
			for move_name in entry[method]:
				var norm = LogParser.normalize_name(move_name)
				moves_set[norm] = true
				if not move_learners.has(norm):
					move_learners[norm] = []
				if not move_learners[norm].has(key):
					move_learners[norm].append(key)
				if not move_names.has(norm):
					move_names[norm] = move_name
			index[method] = moves_set
		_learn_index[key] = index

# "thunderb" -> "thunderbolt"; exact names win, then the alphabetically first name starting with the text.
func resolve_move(text: String) -> String:
	var norm = LogParser.normalize_name(text)
	if norm.is_empty():
		return ""
	if move_names.has(norm):
		return norm
	var best = ""
	for candidate in move_names:
		if candidate.begins_with(norm) and (best.is_empty() or move_names[candidate] < move_names[best]):
			best = candidate
	return best

func _build_panel():
	filters = default_filters()
	var filter_button: Button = main.get_node("FilterButton")
	filter_button.icon = _make_funnel_icon()

	popup = PopupPanel.new()
	main.add_child(popup)
	popup.popup_hide.connect(_on_popup_hide)
	var margin = MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 6)
	popup.add_child(margin)
	var box = VBoxContainer.new()
	box.custom_minimum_size.x = PANEL_WIDTH - 42 # minus panel + margin padding
	box.add_theme_constant_override("separation", 4)
	margin.add_child(box)

	var head = HBoxContainer.new()
	box.add_child(head)
	var title = Label.new()
	title.text = "FILTERS"
	title.theme_type_variation = &"HeaderLabel"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var clear_chip = _chip("CLEAR", false)
	clear_chip.toggle_mode = false
	clear_chip.pressed.connect(clear)
	head.add_child(clear_chip)

	box.add_child(_caption("TYPE"))
	var type_row = HBoxContainer.new()
	box.add_child(type_row)
	for type_key in ["type_a", "type_b"]:
		var picker = OptionButton.new()
		picker.focus_mode = Control.FOCUS_NONE
		picker.fit_to_longest_item = false
		picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		picker.add_item("Any type")
		for type_name in TYPE_NAMES:
			picker.add_item(type_name)
		picker.item_selected.connect(func(i):
			filters[type_key] = "" if i == 0 else TYPE_NAMES[i - 1].to_upper()
			apply())
		type_row.add_child(picker)
		_ui[type_key] = picker

	box.add_child(_caption("ABILITY"))
	var ability_edit = _line_edit("Any ability")
	ability_edit.text_changed.connect(func(t):
		filters.ability = t.strip_edges()
		apply())
	box.add_child(ability_edit)
	_ui.ability = ability_edit

	box.add_child(_caption("LEARNS MOVE"))
	var move_edit = _line_edit("Any move")
	move_edit.text_changed.connect(func(t):
		filters.move = t.strip_edges()
		apply())
	box.add_child(move_edit)
	_ui.move = move_edit
	var move_hint = Label.new()
	move_hint.theme_type_variation = &"DimLabel"
	box.add_child(move_hint)
	_ui.move_hint = move_hint
	var method_row = HBoxContainer.new()
	method_row.add_theme_constant_override("separation", 4)
	box.add_child(method_row)
	for method in LEARN_METHODS:
		var chip = _chip(method[1], filters.methods.has(method[0]))
		chip.toggled.connect(func(on):
			if on and not filters.methods.has(method[0]):
				filters.methods.append(method[0])
			elif not on:
				filters.methods.erase(method[0])
			apply())
		method_row.add_child(chip)
		_ui["method_" + method[0]] = chip

	box.add_child(_caption("BASE STAT TOTAL"))
	var bst_row = HBoxContainer.new()
	box.add_child(bst_row)
	for bound in [["bst_min", "Min"], ["bst_max", "Max"]]:
		var edit = _line_edit(bound[1])
		edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		edit.max_length = 4
		edit.text_changed.connect(func(t):
			var digits = ""
			for c in t:
				if c >= "0" and c <= "9": digits += c
			if digits != t: # Numbers only
				edit.text = digits
				edit.caret_column = digits.length()
			filters[bound[0]] = int(digits) if not digits.is_empty() else -1
			apply())
		bst_row.add_child(edit)
		_ui[bound[0]] = edit
		if bound[0] == "bst_min":
			var to_label = Label.new()
			to_label.text = "to"
			to_label.theme_type_variation = &"DimLabel"
			to_label.add_theme_font_size_override("font_size", 32)
			bst_row.add_child(to_label)

	box.add_child(_caption("OTHER"))
	var other_row = HBoxContainer.new()
	other_row.add_theme_constant_override("separation", 4)
	box.add_child(other_row)
	for flag in [["wild", "FOUND IN WILD"], ["final", "FULLY EVOLVED"]]:
		var chip = _chip(flag[1], false)
		chip.toggled.connect(func(on):
			filters[flag[0]] = on
			apply())
		other_row.add_child(chip)
		_ui[flag[0]] = chip

	var spacer = Control.new()
	spacer.custom_minimum_size.y = 4
	box.add_child(spacer)
	var count = Label.new()
	count.theme_type_variation = &"DimLabel"
	box.add_child(count)
	_ui.count = count
	apply()

static func _caption(text: String) -> Label:
	var label = Label.new()
	label.text = text
	label.theme_type_variation = &"DimLabel"
	return label

static func _line_edit(placeholder: String) -> LineEdit:
	var edit = LineEdit.new()
	edit.placeholder_text = placeholder
	edit.clear_button_enabled = true
	edit.context_menu_enabled = false
	edit.emoji_menu_enabled = false
	edit.custom_minimum_size.y = 36
	return edit

static func _chip(text: String, pressed: bool) -> Button:
	var chip = Button.new()
	chip.text = text
	chip.theme_type_variation = &"FilterChip"
	chip.toggle_mode = true
	chip.focus_mode = Control.FOCUS_NONE
	chip.set_pressed_no_signal(pressed)
	return chip

# 11x10 pixel funnel, drawn at 2x to match the pixel font.
static func _make_funnel_icon() -> Texture2D:
	var rows = [
		"###########",
		"###########",
		".#########.",
		"..#######..",
		"...#####...",
		"....###....",
		"....###....",
		"....###....",
		"....###....",
		"....##.....",
	]
	var img = Image.create(11, rows.size(), false, Image.FORMAT_RGBA8)
	for y in rows.size():
		for x in 11:
			if rows[y][x] == "#":
				img.set_pixel(x, y, Color.WHITE)
	img.resize(22, rows.size() * 2, Image.INTERPOLATE_NEAREST)
	return ImageTexture.create_from_image(img)

func open():
	main._set_results_visible(false)
	popup.reset_size()
	var size = popup.size
	var button_rect = main.get_node("FilterButton").get_global_rect()
	var pos = Vector2i(int(button_rect.end.x) - size.x, int(button_rect.end.y) + 6)
	pos.x = maxi(pos.x, 8)
	popup.popup(Rect2i(pos, size))

func _on_popup_hide():
	# Show the filtered list right away
	if main.is_log_loaded:
		main.search_line_edit.call_deferred("grab_focus")

func clear():
	set_all(default_filters())

# Applies saved (or default) filters and syncs the panel's controls to them.
func set_all(saved: Dictionary):
	var merged = default_filters()
	for key in saved:
		if merged.has(key):
			merged[key] = saved[key]
	filters = merged
	filters.bst_min = int(filters.bst_min)
	filters.bst_max = int(filters.bst_max)
	for type_key in ["type_a", "type_b"]:
		var index = TYPE_NAMES.map(func(t): return t.to_upper()).find(filters[type_key])
		_ui[type_key].select(index + 1)
	_ui.ability.set_text(filters.ability)
	_ui.move.set_text(filters.move)
	_ui.bst_min.set_text(str(filters.bst_min) if filters.bst_min >= 0 else "")
	_ui.bst_max.set_text(str(filters.bst_max) if filters.bst_max >= 0 else "")
	for method in LEARN_METHODS:
		_ui["method_" + method[0]].set_pressed_no_signal(filters.methods.has(method[0]))
	for flag in ["wild", "final"]:
		_ui[flag].set_pressed_no_signal(filters[flag])
	apply()

# "Show every Pokemon that learns this": move filter with every learn method.
func set_move(move_name: String):
	filters.move = move_name
	filters.methods = LEARN_METHODS.map(func(m): return m[0])
	set_all(filters.duplicate(true))

func apply():
	if filters.is_empty():
		return
	_move_resolved = resolve_move(filters.move)
	var hint_color = COLOR_DIM
	if filters.move.is_empty():
		_ui.move_hint.text = "Type part of a move name"
	elif _move_resolved.is_empty():
		_ui.move_hint.text = "No Pokemon in this log learns '%s'" % filters.move
		hint_color = COLOR_BAD
	else:
		_ui.move_hint.text = "Move: %s" % move_names[_move_resolved]
		hint_color = COLOR_GOLD
	_ui.move_hint.add_theme_color_override("font_color", hint_color)

	var active = active_count()
	var total = main.randomized_pokedex.size()
	if total == 0:
		_ui.count.text = "Load a log to filter Pokemon"
	elif active > 0:
		_ui.count.text = "%d of %d Pokemon match" % [matching_count(), total]
	else:
		_ui.count.text = "No filters set - showing all %d Pokemon" % total

	var filter_button: Button = main.get_node("FilterButton")
	for state in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color"]:
		if active > 0:
			filter_button.add_theme_color_override(state, COLOR_GOLD)
		else:
			filter_button.remove_theme_color_override(state)
	update_placeholder()
	main.refresh_search_quietly()

func update_placeholder():
	if not main.is_log_loaded:
		return
	main.search_line_edit.placeholder_text = "Search Pokemon..." if active_count() == 0 else \
		"Search %d filtered..." % matching_count()
