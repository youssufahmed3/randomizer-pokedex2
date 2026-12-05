class_name OverviewPanel
extends RefCounted
## OVERVIEW tab extras: ability chips + their popover, the info panel (tracker status, evolutions, type
## matchups, held items), wild locations, and the "+/- vs original" deltas next to the stats.

const COLOR_GOLD = Color(0.898, 0.796, 0.302)
const COLOR_DIM = Color(0.541, 0.565, 0.6)
const COLOR_CAUGHT = Color(0.55, 0.85, 0.45)
const COLOR_DEAD = Color(0.9, 0.45, 0.4)
const COLOR_UP = Color(0.55, 0.85, 0.45)
const COLOR_DOWN = Color(0.9, 0.45, 0.4)

# Ability effect text (PokeAPI short effects), keyed by normalized name ("keeneye").
# Abilities keep their names in UPR logs; only which Pokemon gets which ability is randomized.
const ABILITY_DESCRIPTIONS_PATH = "res://ability_descriptions.json"
const VANILLA_STATS_PATH = "res://vanilla_stats.json"

var main: Node
var ability_descriptions = {}
var _vanilla_stats = null
var _stat_delta_labels = []
var _bst_delta_label: Label
var _was_types_label: Label

var info_label: RichTextLabel
var wild_tree: Tree
var wild_title: Label
var ability_list: Control
var ability_popup: Popup
var ability_popup_text: RichTextLabel
var ability_caption: Label

func setup(main_node: Node):
	main = main_node
	var screen = main.get_node("PokePreviewScreen")
	info_label = screen.get_node("InfoLabel")
	wild_tree = screen.get_node("WildTree")
	wild_title = screen.get_node("WildTitle")
	ability_list = screen.get_node("AbilityList")
	ability_caption = screen.get_node("AbilityCaption")
	ability_popup = main.get_node("AbilityPopup")
	ability_popup_text = main.get_node("AbilityPopup/AbilityPopupText")

	var file = FileAccess.open(ABILITY_DESCRIPTIONS_PATH, FileAccess.READ)
	if file:
		var parsed = JSON.parse_string(file.get_as_text())
		if parsed is Dictionary:
			ability_descriptions = parsed

	wild_tree.columns = 2
	wild_tree.hide_root = true
	wild_tree.select_mode = Tree.SELECT_ROW
	wild_tree.set_column_expand(0, true)
	wild_tree.set_column_clip_content(0, true)
	wild_tree.set_column_expand(1, false)
	wild_tree.set_column_custom_minimum_width(1, 96)
	info_label.meta_clicked.connect(main._on_meta_clicked)
	_build_vanilla_labels()
	show_pokemon("")

# Ability chips and the "vs original" deltas (part of the stat header)
func show_header(key: String):
	set_ability_chips(main.randomized_pokedex.get(key, {}).get("abilities", []) if not key.is_empty() else [])
	_update_vanilla_deltas(key)

# --- Abilities: clickable chips + a popover with the effect ---

func set_ability_chips(abilities: Array):
	for child in ability_list.get_children():
		child.queue_free()
	if abilities.is_empty():
		var none = Label.new()
		none.text = "-"
		none.theme_type_variation = &"DimLabel"
		none.add_theme_font_size_override("font_size", 32)
		ability_list.add_child(none)
		return
	for ability in abilities:
		var chip = Button.new()
		chip.theme_type_variation = &"ChipButton"
		chip.focus_mode = Control.FOCUS_NONE
		chip.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		chip.text = ability.name + ("  (H)" if ability.hidden else "")
		chip.pressed.connect(_show_ability_popup.bind(ability.name, ability.hidden, chip))
		ability_list.add_child(chip)

func _show_ability_popup(ability_name: String, hidden: bool, chip: Control):
	var entry: Dictionary = ability_descriptions.get(LogParser.normalize_name(ability_name), {})
	var desc: String = entry.get("desc", "")
	var gold = COLOR_GOLD.to_html(false)
	var dim = COLOR_DIM.to_html(false)
	var text = "[color=#%s]%s[/color]" % [gold, main.bbcode_escape(ability_name)]
	if hidden:
		text += "  [color=#%s]Hidden ability[/color]" % dim
	text += "\n" + (main.bbcode_escape(desc) if not desc.is_empty() else "[color=#%s]No description available.[/color]" % dim)
	ability_popup_text.text = text

	# Size to the text, open just under the chip, and keep it inside the window.
	var width = 380
	ability_popup_text.size.x = width - 24
	var height = int(ability_popup_text.get_content_height()) + 16
	var pos = Vector2i(chip.get_global_rect().position + Vector2(0, chip.size.y + 6))
	pos.x = clampi(pos.x, 8, int(main.get_viewport_rect().size.x) - width - 8)
	ability_popup.popup(Rect2i(pos, Vector2i(width, height)))

# --- Bottom panel: info on the left, wild locations on the right ---

func show_pokemon(pname: String):
	var key = pname.to_upper()
	var has_pokemon = not key.is_empty() and main.randomized_pokedex.has(key)
	info_label.clear()
	if has_pokemon:
		_write_info(key)

	wild_tree.clear()
	var root = wild_tree.create_item()
	var locations: Array = main.wild_locations.get(key, []) if has_pokemon else []
	wild_title.text = "WILD LOCATIONS (%d)" % locations.size() if has_pokemon else "WILD LOCATIONS"
	if not has_pokemon:
		return
	if locations.is_empty():
		var none_item = wild_tree.create_item(root)
		none_item.set_text(0, "Not found in the wild")
		none_item.set_autowrap_mode(0, TextServer.AUTOWRAP_WORD_SMART)
		none_item.set_custom_color(0, COLOR_DIM)
		none_item.set_selectable(0, false)
		none_item.set_selectable(1, false)
		return
	for loc in locations:
		var item = wild_tree.create_item(root)
		item.set_text(0, loc.area)
		item.set_autowrap_mode(0, TextServer.AUTOWRAP_WORD_SMART) # Long area names wrap instead of clipping
		item.set_text(1, ("Lv%d" % loc.min) if loc.min == loc.max else ("Lv%d-%d" % [loc.min, loc.max]))
		item.set_text_alignment(1, HORIZONTAL_ALIGNMENT_RIGHT)
		item.set_custom_color(1, COLOR_GOLD)

func _write_info(key: String):
	var gold = COLOR_GOLD.to_html(false)
	var dim = COLOR_DIM.to_html(false)
	var pokemon: Dictionary = main.randomized_pokedex[key]
	var display_name: String = pokemon.name_display

	# Encounter tracker status
	for area_id in main.tracker:
		var record: Dictionary = main.tracker[area_id]
		if record.get("pokemon", "").to_upper() == key:
			var where = area_id.split(":", true, 1)[-1] if area_id.begins_with("wild:") else area_id.split(":")[0].capitalize()
			if record.status == "caught":
				info_label.append_text("[color=#%s]CAUGHT[/color] [color=#%s]%s[/color]\n\n" % [COLOR_CAUGHT.to_html(false), dim, main.bbcode_escape(where)])
			elif record.status == "dead":
				info_label.append_text("[color=#%s]DIED[/color] [color=#%s]%s[/color]\n\n" % [COLOR_DEAD.to_html(false), dim, main.bbcode_escape(where)])
			break

	info_label.append_text("[color=#%s][font_size=32]EVOLUTION[/font_size][/color]\n" % gold)
	var froms: Array = main.evolves_from.get(key, [])
	var intos: Array = main.evolutions.get(key, [])
	if froms.is_empty() and intos.is_empty():
		info_label.append_text("[color=#%s]Does not evolve[/color]\n" % dim)
	for from_name in froms:
		info_label.append_text("From: %s\n" % main.pokemon_link(from_name))
		info_label.append_text(_evolution_method(from_name, display_name, dim))
	for into_name in intos:
		info_label.append_text("Into: %s\n" % main.pokemon_link(into_name))
		info_label.append_text(_evolution_method(display_name, into_name, dim))

	# Type matchups for the (randomized) typing
	info_label.append_text("\n[color=#%s][font_size=32]TYPE MATCHUPS[/font_size][/color]\n" % gold)
	var matchups = TypeChart.defensive_matchups([pokemon.type1.to_upper(), pokemon.type2.to_upper()], main.generation)
	var groups = [[4.0, "4x"], [2.0, "2x"], [0.5, "1/2"], [0.25, "1/4"], [0.0, "0x"]]
	for group in groups:
		var types = matchups.keys().filter(func(t): return is_equal_approx(matchups[t], group[0]))
		if types.is_empty():
			continue
		var color = COLOR_DOWN if group[0] > 1.0 else (COLOR_UP if group[0] < 1.0 else COLOR_DIM)
		info_label.append_text("[color=#%s]%s[/color] " % [color.to_html(false), group[1]])
		for t in types:
			var icon = main.get_scaled_type_icon(t)
			if icon:
				info_label.add_image(icon)
				info_label.append_text(" ")
			else:
				info_label.append_text("%s " % t.capitalize())
		info_label.append_text("\n")
	for ability in pokemon.abilities:
		var note = TypeChart.ability_note(ability.name, main.generation)
		if not note.is_empty():
			info_label.append_text("[color=#%s]%s: %s[/color]\n" % [dim, main.bbcode_escape(ability.name), note])

	info_label.append_text("\n[color=#%s][font_size=32]HELD ITEMS[/font_size][/color]\n" % gold)
	var items: Array = pokemon.get("held_items", [])
	if items.is_empty():
		info_label.append_text("[color=#%s]None[/color]\n" % dim)
	for item in items:
		info_label.append_text("%s\n" % main.bbcode_escape(item))

# The log only records evolution methods the randomizer changed (e.g. trade -> level 37).
func _evolution_method(from_name: String, to_name: String, dim: String) -> String:
	var method = main.evolution_methods.get("%s>%s" % [from_name.to_upper(), to_name.to_upper()], "")
	if method.is_empty():
		return ""
	return "[color=#%s]  %s[/color]\n" % [dim, method]

# --- Changes vs. the original game ---

func _build_vanilla_labels():
	var screen = main.get_node("PokePreviewScreen")
	for bar in main.stat_bars():
		bar.size.x -= 44 # Make room for the +/- column
		var label = Label.new()
		label.theme_type_variation = &"DimLabel"
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.position = Vector2(bar.position.x + bar.size.x + 4, bar.position.y - 8)
		label.size = Vector2(40, 28)
		bar.get_parent().add_child(label)
		_stat_delta_labels.append(label)
	var bst_label: Label = screen.get_node("BSTLabel")
	_bst_delta_label = Label.new()
	_bst_delta_label.theme_type_variation = &"DimLabel"
	_bst_delta_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_bst_delta_label.position = Vector2(bst_label.position.x + bst_label.size.x + 8, bst_label.position.y)
	_bst_delta_label.size = Vector2(200, bst_label.size.y)
	screen.add_child(_bst_delta_label)
	_was_types_label = Label.new()
	_was_types_label.theme_type_variation = &"DimLabel"
	_was_types_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_was_types_label.position = Vector2(380, 124)
	_was_types_label.size = Vector2(208, 14)
	main.add_child(_was_types_label)
	ability_caption.size.x = 574

func _get_vanilla_stats() -> Dictionary:
	if _vanilla_stats == null:
		_vanilla_stats = {}
		var file = FileAccess.open(VANILLA_STATS_PATH, FileAccess.READ)
		if file:
			var parsed = JSON.parse_string(file.get_as_text())
			if parsed is Dictionary:
				_vanilla_stats = parsed.get("pokemon", {})
	return _vanilla_stats

# Original stats/types/abilities for this Pokemon in the log's generation: {s: [6], t: [..], a: [[name, hidden]]}
func get_vanilla_entry(key: String) -> Dictionary:
	if not main.randomized_pokedex.has(key) or main.parser == null:
		return {}
	var entry: Dictionary = _get_vanilla_stats().get(str(main.parser.get_pokeapi_id(key)), {})
	if entry.is_empty():
		return {}
	var past: Dictionary = entry.get("p", {}).get(str(main.generation), {})
	return {"s": past.get("s", entry.s), "t": past.get("t", entry.t), "a": past.get("a", entry.a)}

func _update_vanilla_deltas(key: String):
	ability_caption.text = "ABILITIES  -  CLICK FOR DETAILS"
	_was_types_label.text = ""
	_bst_delta_label.text = ""
	for label in _stat_delta_labels:
		label.text = ""
	var vanilla = get_vanilla_entry(key)
	if vanilla.is_empty():
		return
	var generation: int = main.generation
	var p: Dictionary = main.randomized_pokedex[key]
	var now = [p.hp, p.atk, p.def, p.spatk, p.spdef, p.spd]
	var total_before = 0
	for i in 6:
		var before = int(vanilla.s[i])
		total_before += before if (i != 4 or generation > 1) else 0 # Gen 1: Special counted once
		_set_delta(_stat_delta_labels[i], now[i] - before)
	_set_delta(_bst_delta_label, p.total - total_before, true)

	var old_types = Array(vanilla.t).map(func(t): return str(t))
	var new_types = [p.type1.to_upper()]
	if not p.type2.is_empty() and p.type2.to_upper() != new_types[0]:
		new_types.append(p.type2.to_upper())
	if old_types != new_types:
		_was_types_label.text = "WAS " + "/".join(old_types)

	if generation >= 3:
		var old_abilities = Array(vanilla.a).filter(func(a): return generation >= 5 or int(a[1]) == 0).map(func(a): return str(a[0]))
		var new_abilities = p.abilities.map(func(a): return a.name)
		var same = old_abilities.size() == new_abilities.size()
		for a in old_abilities:
			if not new_abilities.any(func(n): return LogParser.normalize_name(n) == LogParser.normalize_name(a)):
				same = false
		if not same and not old_abilities.is_empty():
			ability_caption.text = "ABILITIES  -  CLICK FOR DETAILS  -  WAS " + " / ".join(old_abilities).to_upper()

func _set_delta(label: Label, delta: int, long_form: bool = false):
	if delta == 0:
		label.text = ""
		return
	label.text = ("+%d" % delta if delta > 0 else str(delta)) + (" vs original" if long_form else "")
	label.add_theme_color_override("font_color", COLOR_UP if delta > 0 else COLOR_DOWN)
