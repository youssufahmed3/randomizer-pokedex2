class_name NuzlockeScreen
extends Node2D
## NUZLOCKE tab: your party and PC boxes live from DeSmuME (desmume_bridge.lua), checked against the
## next boss: who answers each of its Pokemon, who it threatens, the team's shared weaknesses, what the
## team can't hit super-effectively, and anyone over the level cap. New catches are logged on the
## ROUTES tracker by where they were met.

const COLOR_GOLD = Color(0.898, 0.796, 0.302)
const COLOR_DIM = Color(0.541, 0.565, 0.6)
const COLOR_HEADER_BG = Color(0.145, 0.165, 0.196)
const COLOR_TEXT = Color(0.91, 0.902, 0.875)
const COLOR_GOOD = Color(0.55, 0.85, 0.45)
const COLOR_BAD = Color(0.9, 0.45, 0.4)
const LOCATION_NAMES_PATH = "res://location_names.json"
# DeSmuME game code (first 3 letters) -> PokeAPI version group, to check the emulator runs this log's game
const GAME_GROUPS = {"ADA": "8", "APA": "8", "CPU": "9", "IPK": "10", "IPG": "10",
	"IRB": "11", "IRA": "11", "IRE": "14", "IRD": "14"}
const GAME_NAMES = {"8": "Diamond/Pearl", "9": "Platinum", "10": "HeartGold/SoulSilver",
	"11": "Black/White", "14": "Black 2/White 2"}
const TRACKER_KEY = "nuzlocke" # main.tracker entry holding this tab's state (seen PIDs, boss, last snapshot)

var main: Node
var live: LiveLink
var status: RichTextLabel
var script_button: Button
var boss_picker: OptionButton
var slots: Array[Button] = []
var tree: Tree
var card: Panel
var summary: Label

var _bosses = []           # [{name, cap, trainer}] in level order
var _form_keys = {}        # "dex:form" -> pokedex key
var _move_by_id = {}       # move id -> move_data entry (the log's randomized move)
var _location_names = {}   # version group -> [names]
var _party = []            # [{key, level, hp, max_hp, moves: [move entries], pid}] shown in the slots
var _box = []              # [{key, box, slot}]
var _snapshot_sig = ""

func setup(main_node: Node):
	main = main_node
	live = LiveLink.new()
	add_child(live)
	live.updated.connect(_on_live_updated)
	var f = FileAccess.open(LOCATION_NAMES_PATH, FileAccess.READ)
	if f:
		var parsed = JSON.parse_string(f.get_as_text())
		if parsed is Dictionary:
			_location_names = parsed

	status = RichTextLabel.new()
	status.bbcode_enabled = true
	status.scroll_active = false
	status.position = Vector2(12, 184)
	status.size = Vector2(424, 44)
	status.add_theme_font_size_override("normal_font_size", 16)
	add_child(status)

	script_button = Button.new()
	script_button.text = "LUA SCRIPT"
	script_button.theme_type_variation = &"FilterChip"
	script_button.focus_mode = Control.FOCUS_NONE
	script_button.tooltip_text = "Show desmume_bridge.lua. In DeSmuME: Tools > Lua Scripting > New Lua Script Window, then Browse to it."
	script_button.position = Vector2(444, 189)
	script_button.size = Vector2(144, 32)
	script_button.pressed.connect(_show_script)
	add_child(script_button)

	boss_picker = OptionButton.new()
	boss_picker.focus_mode = Control.FOCUS_NONE
	boss_picker.fit_to_longest_item = false
	boss_picker.clip_text = true
	boss_picker.position = Vector2(12, 234)
	boss_picker.size = Vector2(576, 36)
	boss_picker.item_selected.connect(_on_boss_selected)
	add_child(boss_picker)

	for i in 6:
		var slot = Button.new()
		slot.focus_mode = Control.FOCUS_NONE
		slot.alignment = HORIZONTAL_ALIGNMENT_LEFT
		slot.expand_icon = true
		slot.clip_text = true
		slot.position = Vector2(12 + (i % 3) * 194, 278 + (i / 3) * 66)
		slot.size = Vector2(188, 60)
		slot.pressed.connect(_on_slot_pressed.bind(i))
		add_child(slot)
		slots.append(slot)

	card = Panel.new()
	card.position = Vector2(12, 412)
	card.size = Vector2(576, 350)
	add_child(card)
	tree = Tree.new()
	tree.position = Vector2(16, 416)
	tree.size = Vector2(568, 342)
	tree.columns = 4
	tree.hide_root = true
	tree.select_mode = Tree.SELECT_ROW
	tree.auto_tooltip = false
	tree.set_column_expand(0, false)
	tree.set_column_custom_minimum_width(0, 84)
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

	var timer = Timer.new() # Keeps "updated Ns ago" / "paused" current
	timer.wait_time = 1.0
	timer.autostart = true
	timer.timeout.connect(_update_status)
	add_child(timer)

# --- Log loaded / changed ------------------------------------------------------

func refresh():
	if tree == null:
		return
	_form_keys = {}
	for key in main.randomized_pokedex:
		var p: Dictionary = main.randomized_pokedex[key]
		_form_keys["%d:%d" % [int(p.get("dex", 0)), int(p.get("form", 0))]] = key
	_move_by_id = {}
	for move_key in main.move_data:
		var m: Dictionary = main.move_data[move_key]
		if int(m.get("id", 0)) > 0:
			_move_by_id[int(m.id)] = m
	_build_boss_list()
	_snapshot_sig = ""
	_load_snapshot()
	if live.has_data() and _live_matches_log():
		_take_live()
	_render()

func _state() -> Dictionary:
	if not main.tracker.has(TRACKER_KEY):
		main.tracker[TRACKER_KEY] = {"status": "meta", "seen": [], "boss": "", "party": [], "box": []}
	return main.tracker[TRACKER_KEY]

func _build_boss_list():
	_bosses = []
	var seen = {}
	for t in main.trainers:
		if not t.boss or t.team.is_empty():
			continue
		var cap: int = main.level_caps.get(t.name, t.max_level)
		var id = "%s|%d" % [t.name, t.max_level]
		if seen.has(id):
			continue # Rival per-starter teams / Challenge Mode copies: the first one is enough
		seen[id] = true
		_bosses.append({"name": t.name, "cap": cap, "trainer": t})
	_bosses.sort_custom(func(a, b): return a.cap < b.cap if a.cap != b.cap else a.trainer.max_level < b.trainer.max_level)
	boss_picker.clear()
	boss_picker.add_item("Next boss: automatic")
	for b in _bosses:
		boss_picker.add_item("Cap %d   %s" % [b.cap, b.name])
	var saved: String = _state().get("boss", "") if main.is_log_loaded else ""
	var index = 0
	for i in _bosses.size():
		if "%s|%d" % [_bosses[i].name, _bosses[i].cap] == saved:
			index = i + 1
	boss_picker.select(index)

func _on_boss_selected(index: int):
	_state().boss = "" if index == 0 else "%s|%d" % [_bosses[index - 1].name, _bosses[index - 1].cap]
	main.save_tracker()
	_render()

func _current_boss() -> Dictionary:
	if _bosses.is_empty():
		return {}
	var index = boss_picker.selected
	if index > 0:
		return _bosses[index - 1]
	var top = 0
	for m in _party:
		top = maxi(top, m.level)
	for b in _bosses:
		if b.cap >= top:
			return b
	return _bosses.back()

# --- Live data -------------------------------------------------------------------

func _live_group() -> String:
	return GAME_GROUPS.get(live.game_code.substr(0, 3), "")

func _live_matches_log() -> bool:
	return main.is_log_loaded and not _live_group().is_empty() and _live_group() == main.version_group

func _on_live_updated():
	if not main.is_log_loaded or not _live_matches_log():
		_update_status()
		return
	_take_live()
	_render()

# Live party/boxes -> this tab's lists; logs new catches and saves a snapshot for when DeSmuME is closed.
func _take_live():
	_party = []
	for mon in live.party:
		if mon.egg:
			continue
		_party.append(_party_entry(mon))
	_box = []
	for entry in live.boxes:
		if not entry.mon.egg:
			_box.append({"key": _key_for(entry.mon), "box": entry.box, "slot": entry.slot})
	var logged = _log_new_catches(live.party + live.boxes.map(func(e): return e.mon))
	var sig = JSON.stringify([_party.map(func(m): return [m.key, m.level, m.hp, m.move_ids]), _box])
	if sig != _snapshot_sig or logged:
		_snapshot_sig = sig
		var state = _state()
		state.party = _party.map(func(m): return {"key": m.key, "level": m.level, "hp": m.hp, "max_hp": m.max_hp, "moves": m.move_ids})
		state.box = _box
		main.save_tracker()
		if logged and main.route_screen:
			main.route_screen.refresh()

func _party_entry(mon: Dictionary) -> Dictionary:
	return {"key": _key_for(mon), "level": int(mon.get("level", 0)), "hp": int(mon.get("hp", 0)),
		"max_hp": int(mon.get("max_hp", 0)), "move_ids": mon.moves.duplicate(),
		"moves": mon.moves.map(func(id): return _move_entry(id))}

func _load_snapshot():
	_party = []
	_box = []
	if not main.is_log_loaded:
		return
	var state = _state()
	for m in state.get("party", []):
		var ids = Array(m.get("moves", [])).map(func(x): return int(x))
		_party.append({"key": m.get("key", ""), "level": int(m.get("level", 0)), "hp": int(m.get("hp", 0)),
			"max_hp": int(m.get("max_hp", 0)), "move_ids": ids, "moves": ids.map(func(id): return _move_entry(id))})
	for b in state.get("box", []):
		_box.append({"key": b.get("key", ""), "box": int(b.get("box", 0)), "slot": int(b.get("slot", 0))})

func _key_for(mon: Dictionary) -> String:
	var key = _form_keys.get("%d:%d" % [mon.species, mon.form], "")
	if key.is_empty():
		key = main.dex_to_key.get(mon.species, "")
	return key

# Move id -> {name, type, category, power}: the log's randomized move, else the original move's name.
func _move_entry(id: int) -> Dictionary:
	if _move_by_id.has(id):
		return _move_by_id[id]
	var desc: Dictionary = main.learnset_panel.move_descriptions.get(str(id), {})
	return {"name": desc.get("name", "Move #%d" % id), "type": "", "category": "", "power": 0}

# --- Auto-log catches on the ROUTES tracker ----------------------------------------------

func _log_new_catches(mons: Array) -> bool:
	var state = _state()
	var seen: Array = state.seen
	var changed = false
	for mon in mons:
		var pid = str(mon.pid) # Strings: JSON would turn numbers into floats
		if mon.egg or seen.has(pid):
			continue
		var key = _key_for(mon)
		if key.is_empty():
			continue
		seen.append(pid)
		changed = true
		_log_catch(key, mon.met_location)
	return changed

func _log_catch(key: String, met_location: int):
	if main._tracker_by_pokemon.has(key):
		return # Already on the tracker (logged by hand, or an earlier catch of the same species)
	var display: String = main.randomized_pokedex[key].name_display
	var area = ""
	if main.starters.any(func(n): return n.to_upper() == key) and not main.tracker.has("starter"):
		area = "starter"
	for i in main.statics.size():
		if area.is_empty() and main.statics[i].new.to_upper() == key and not main.tracker.has("static:%d" % i):
			area = "static:%d" % i
	for i in main.trades.size():
		if area.is_empty() and main.trades[i].given.to_upper() == key and not main.tracker.has("trade:%d" % i):
			area = "trade:%d" % i
	if area.is_empty():
		area = _wild_area_for(key, met_location)
	if area.is_empty():
		return
	main.tracker[area] = {"status": "caught", "pokemon": display, "auto": true}
	main._rebuild_tracker_index()

# The log's wild areas at the met location ("Route 201" -> "Route 201 Grass/Cave", ...). The one where
# this Pokemon appears wins; areas already on the tracker are skipped (first encounter only).
func _wild_area_for(key: String, met_location: int) -> String:
	var names: Array = _location_names.get(main.version_group, [])
	if met_location <= 0 or met_location >= names.size():
		return ""
	var place = String(names[met_location]).to_lower()
	if place.is_empty():
		return ""
	var fallback = ""
	for area in main.wild_areas:
		var lower = area.to_lower()
		if not (lower == place or lower.begins_with(place + " ")):
			continue
		if main.tracker.has("wild:" + area):
			continue
		if main.wild_areas[area].any(func(m): return m.name.to_upper() == key):
			return "wild:" + area
		if fallback.is_empty():
			fallback = "wild:" + area
	return fallback

# --- Drawing ----------------------------------------------------------------------

func _types(key: String) -> Array:
	var p: Dictionary = main.randomized_pokedex.get(key, {})
	var types = []
	for t in [p.get("type1", ""), p.get("type2", "")]:
		if not t.is_empty() and not types.has(t.to_upper()):
			types.append(t.to_upper())
	return types

func _display(key: String) -> String:
	return main.randomized_pokedex.get(key, {}).get("name_display", key.capitalize() if not key.is_empty() else "?")

func _render():
	_update_status()
	var boss = _current_boss()
	var cap: int = boss.get("cap", 0)
	# Automatic picks the first level cap at or above your strongest Pokemon
	boss_picker.set_item_text(0, "Auto: %s  (cap %d)" % [boss.name, cap] if not boss.is_empty() else "Next boss: automatic")
	for i in 6:
		_draw_slot(slots[i], _party[i] if i < _party.size() else {}, cap)
	tree.clear()
	var root = tree.create_item()
	if not main.is_log_loaded:
		_add_header(root, "Load a log, then run desmume_bridge.lua in DeSmuME").set_custom_color(0, COLOR_DIM)
		summary.text = ""
		return
	if _party.is_empty():
		_add_header(root, "No party yet: start the Lua script in DeSmuME (LUA SCRIPT button)").set_custom_color(0, COLOR_DIM)
	else:
		if not boss.is_empty():
			_add_boss_section(root, boss)
		_add_moves_section(root, cap)
		_add_weakness_section(root)
		_add_coverage_section(root)
	_add_box_section(root)
	var over = _party.filter(func(m): return cap > 0 and m.level > cap).size()
	var parts = ["%d in party" % _party.size(), "%d in PC" % _box.size()]
	if cap > 0:
		parts.append(("%d OVER THE CAP (%d)" % [over, cap]) if over > 0 else "level cap %d" % cap)
	summary.text = "  -  ".join(parts)
	summary.add_theme_color_override("font_color", COLOR_BAD if over > 0 else COLOR_DIM)

func _draw_slot(slot: Button, m: Dictionary, cap: int):
	slot.icon = null
	slot.remove_theme_color_override("font_color")
	if m.is_empty():
		slot.text = "  -"
		slot.disabled = true
		slot.tooltip_text = ""
		return
	slot.disabled = false
	var over = cap > 0 and m.level > cap
	var fainted = m.max_hp > 0 and m.hp == 0
	slot.text = "%s\nLv%d%s" % [_display(m.key), m.level, "  OVER CAP" if over else ("  FAINTED" if fainted else "")]
	slot.tooltip_text = "HP %d/%d - click to open in the Pokedex" % [m.hp, m.max_hp]
	if over:
		slot.add_theme_color_override("font_color", COLOR_BAD)
	elif fainted:
		slot.add_theme_color_override("font_color", COLOR_DIM)
	var entry: Dictionary = main.randomized_pokedex.get(m.key, {})
	if main.rom_sprites.is_loaded() and not entry.is_empty():
		slot.icon = main.rom_sprites.get_sprite(entry.get("dex", 0), entry.get("form", 0), false)

func _add_header(parent: TreeItem, text: String) -> TreeItem:
	var item = tree.create_item(parent)
	item.set_text(0, text)
	item.set_expand_right(0, true)
	item.set_custom_color(0, COLOR_GOLD)
	for col in tree.columns:
		item.set_custom_bg_color(col, COLOR_HEADER_BG)
		item.set_selectable(col, false)
	return item

func _add_mon_row(parent: TreeItem, left: String, key: String, color: Color = COLOR_TEXT) -> TreeItem:
	var item = tree.create_item(parent)
	item.set_text(0, left)
	item.set_text_alignment(0, HORIZONTAL_ALIGNMENT_CENTER)
	item.set_custom_color(0, COLOR_DIM)
	item.set_text(1, _display(key))
	item.set_custom_color(1, color)
	item.set_metadata(1, {"kind": "pokemon", "key": key})
	var types = _types(key)
	for i in types.size():
		var icon = main.get_scaled_type_icon(types[i])
		if icon:
			item.set_icon(2 + i, icon)
	return item

func _add_note(parent: TreeItem, text: String, color: Color):
	var item = tree.create_item(parent)
	item.set_text(1, text)
	item.set_custom_color(1, color)
	item.set_autowrap_mode(1, TextServer.AUTOWRAP_WORD_SMART)
	item.set_expand_right(1, true)
	for col in tree.columns:
		item.set_selectable(col, false)

# Damaging moves of a party member: [{name, type, power}] (variable power counted as 60)
func _attacks(m: Dictionary) -> Array:
	var out = []
	for move in m.moves:
		if move.get("category", "") == "STATUS" or move.get("type", "").is_empty() or int(move.get("power", 0)) == 0:
			continue
		out.append({"name": move.name, "type": move.type.to_upper(), "power": 60 if int(move.power) == 1 else int(move.power)})
	return out

func _add_boss_section(root: TreeItem, boss: Dictionary):
	var header = _add_header(root, "VS %s  (CAP %d)" % [boss.name.to_upper(), boss.cap])
	header.set_selectable(0, true)
	header.set_metadata(1, {"kind": "section"})
	var gen: int = main.generation
	for mon in boss.trainer.team:
		var key: String = mon.name.to_upper()
		var row = _add_mon_row(header, "Lv%d" % mon.level, key)
		var their_types = _types(key)
		# Who hits it hardest
		var answers = []
		for m in _party:
			var matchups = TypeChart.defensive_matchups(their_types, gen)
			var best = {}
			var best_score = 0.0
			for atk in _attacks(m):
				var mult: float = matchups.get(atk.type, 1.0)
				var score = atk.power * mult * (1.5 if _types(m.key).has(atk.type) else 1.0)
				if mult >= 2.0 and score > best_score:
					best_score = score
					best = {"who": _display(m.key), "move": atk.name, "mult": mult}
			if not best.is_empty():
				answers.append([best_score, "%s (%s %sx)" % [best.who, best.move, _mult_text(best.mult)]])
		answers.sort_custom(func(a, b): return a[0] > b[0])
		# What it threatens: its logged moves' types, else its own types
		var attack_types = []
		for move_name in mon.moves:
			var md: Dictionary = main.move_data.get(move_name.to_upper(), {})
			if not md.is_empty() and md.get("category", "") != "STATUS" and not attack_types.has(md.type.to_upper()):
				attack_types.append(md.type.to_upper())
		if attack_types.is_empty():
			attack_types = their_types
		var threats = []
		for m in _party:
			var matchups = TypeChart.defensive_matchups(_types(m.key), gen)
			var worst = 1.0
			var worst_type = ""
			for t in attack_types:
				if matchups.get(t, 1.0) > worst:
					worst = matchups[t]
					worst_type = t
			if worst >= 2.0:
				threats.append("%s %sx %s" % [_display(m.key), _mult_text(worst), worst_type.capitalize()])
		if answers.is_empty():
			_add_note(row, "No super-effective answer in your party", COLOR_BAD)
		else:
			_add_note(row, "Answers: " + ", ".join(answers.slice(0, 3).map(func(a): return a[1])), COLOR_GOOD)
		if not threats.is_empty():
			_add_note(row, "Threatens: " + ", ".join(threats), COLOR_BAD)
		row.collapsed = false

static func _mult_text(mult: float) -> String:
	return "4" if is_equal_approx(mult, 4.0) else ("2" if is_equal_approx(mult, 2.0) else str(mult))

func _add_moves_section(root: TreeItem, cap: int):
	var header = _add_header(root, "PARTY MOVES")
	for m in _party:
		var over = cap > 0 and m.level > cap
		var row = _add_mon_row(header, "Lv%d" % m.level, m.key, COLOR_BAD if over else COLOR_TEXT)
		var types = _types(m.key)
		for move in m.moves:
			var item = tree.create_item(row)
			var move_type: String = move.get("type", "").to_upper()
			item.set_text(1, "  " + move.name)
			var stab = move.get("category", "") != "STATUS" and types.has(move_type)
			item.set_custom_color(1, COLOR_GOLD if stab else COLOR_TEXT)
			var icon = main.get_scaled_type_icon(move_type)
			if icon:
				item.set_icon(2, icon)
			var power = int(move.get("power", 0))
			item.set_text(3, "--" if power == 0 else ("VAR" if power == 1 else str(power)))
			item.set_text_alignment(3, HORIZONTAL_ALIGNMENT_CENTER)
			item.set_custom_color(3, COLOR_DIM)
			for col in tree.columns:
				item.set_selectable(col, false)
		row.collapsed = true

func _add_weakness_section(root: TreeItem):
	var header = _add_header(root, "TEAM WEAKNESSES")
	var rows = []
	for attack in TypeChart.attacking_types(main.generation):
		var weak = []
		var resist = 0
		for m in _party:
			var mult: float = TypeChart.defensive_matchups(_types(m.key), main.generation).get(attack, 1.0)
			if mult > 1.0:
				weak.append(_display(m.key) + (" 4x" if mult >= 4.0 else ""))
			elif mult < 1.0:
				resist += 1
		if weak.size() >= 2 and weak.size() > resist:
			rows.append([weak.size() - resist, attack, weak, resist])
	rows.sort_custom(func(a, b): return a[0] > b[0])
	if rows.is_empty():
		_add_note(header, "No type hits more than one of your team without someone resisting it", COLOR_GOOD)
	for r in rows:
		var item = tree.create_item(header)
		var icon = main.get_scaled_type_icon(r[1])
		if icon:
			item.set_icon(0, icon)
		else:
			item.set_text(0, r[1].capitalize())
		item.set_text(1, "%d weak: %s" % [r[2].size(), ", ".join(r[2])])
		item.set_custom_color(1, COLOR_BAD)
		item.set_autowrap_mode(1, TextServer.AUTOWRAP_WORD_SMART)
		item.set_text(3, "%d resist" % r[3])
		item.set_custom_color(3, COLOR_DIM)
		for col in tree.columns:
			item.set_selectable(col, false)

func _add_coverage_section(root: TreeItem):
	var header = _add_header(root, "COVERAGE")
	var missing = []
	for defend in TypeChart.attacking_types(main.generation):
		var covered = false
		for m in _party:
			for atk in _attacks(m):
				if TypeChart.multiplier(atk.type, defend, main.generation) >= 2.0:
					covered = true
		if not covered:
			missing.append(defend.capitalize())
	if missing.is_empty():
		_add_note(header, "Your moves hit every type super-effectively", COLOR_GOOD)
	else:
		_add_note(header, "Nothing super-effective against: " + ", ".join(missing), COLOR_BAD)

func _add_box_section(root: TreeItem):
	var header = _add_header(root, "PC BOXES (%d)" % _box.size())
	header.set_selectable(0, true)
	header.set_metadata(1, {"kind": "section"})
	if _box.is_empty():
		_add_note(header, "Nothing in your PC yet" if live.has_data() or not _party.is_empty() else "Waiting for DeSmuME", COLOR_DIM)
		return
	var current = -1
	var box_item: TreeItem
	for b in _box:
		if b.box != current:
			current = b.box
			box_item = tree.create_item(header)
			box_item.set_text(0, "BOX %d" % b.box)
			box_item.set_expand_right(0, true)
			box_item.set_custom_color(0, COLOR_DIM)
			box_item.set_metadata(1, {"kind": "section"})
		_add_mon_row(box_item, "#%d" % b.slot, b.key)
	header.collapsed = true

# --- Status line ------------------------------------------------------------------

func _update_status():
	if status == null:
		return
	var dim = COLOR_DIM.to_html(false)
	if not live.has_data():
		status.text = "[color=#%s]NOT CONNECTED[/color]\n[color=#%s]Run %s in DeSmuME (Tools > Lua Scripting)[/color]" % [
			COLOR_BAD.to_html(false), dim, LiveLink.SCRIPT_NAME]
		return
	var game = GAME_NAMES.get(_live_group(), live.game_code)
	if not _live_matches_log():
		status.text = "[color=#%s]DESMUME IS RUNNING %s[/color]\n[color=#%s]Load that run's log to follow it live[/color]" % [
			COLOR_BAD.to_html(false), game.to_upper(), dim]
		return
	if live.is_connected_live():
		status.text = "[color=#%s]LIVE[/color]  %s\n[color=#%s]New catches are logged on ROUTES automatically[/color]" % [
			COLOR_GOOD.to_html(false), game, dim]
	else:
		var ago = int(Time.get_ticks_msec() / 1000.0 - live.last_update)
		status.text = "[color=#%s]PAUSED[/color]  %s\n[color=#%s]No update for %ds (emulator paused or script stopped)[/color]" % [
			COLOR_GOLD.to_html(false), game, dim, ago]

func _show_script():
	var path = LiveLink.install_script(main._get_app_folder())
	if path.is_empty():
		status.text = "[color=#%s]Couldn't write %s next to the app[/color]" % [COLOR_BAD.to_html(false), LiveLink.SCRIPT_NAME]
		return
	OS.shell_show_in_file_manager(ProjectSettings.globalize_path(path))

# --- Clicks -------------------------------------------------------------------------

func _on_slot_pressed(index: int):
	if index < _party.size():
		main.open_pokemon(_display(_party[index].key))

func _on_item_selected():
	var item = tree.get_selected()
	if item == null:
		return
	var meta = item.get_metadata(1)
	tree.deselect_all.call_deferred()
	if meta is Dictionary:
		if meta.kind == "pokemon":
			main.open_pokemon(_display(meta.key))
		elif meta.kind == "section":
			item.collapsed = not item.collapsed

# Extra window height (beyond the 800px design) goes to the list.
func fit_height(extra: float):
	card.size.y = 350 + extra
	tree.size.y = 342 + extra
	summary.position.y = 766 + extra
