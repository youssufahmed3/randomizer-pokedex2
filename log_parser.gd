class_name LogParser
extends RefCounted
## Parses a Universal Pokemon Randomizer (FVX) log. Columns are always read by header name so both
## the 1.3.x and 1.6.x layouts work.
##
##   var parser = LogParser.new()
##   parser.parse(log_text)      # -> randomized_pokedex, move_data, learnsets, evolutions, wild data...
##   LogParser.parse_trainers(log_text)   # the other sections are static helpers

# --- Results of parse() ---
var randomized_pokedex = {} # "BULBASAUR" -> {name_display, type1, type2, abilities, hp.., total, held_items, dex, form, is_base_forme}
var dex_to_key = {}         # National dex number -> pokedex key, for base formes
var move_data = {}          # "TACKLE" -> {id, name, old_name, type, power, acc, pp, category}
var learnsets = {}          # "BULBASAUR" -> {level: [{level, move}], egg: [], tm: [{label, move}], tutor: [], vanilla?}
var evolutions = {}         # "BULBASAUR" -> ["Ivysaur"]
var evolves_from = {}
var evolution_methods = {}  # "FROM>TO" -> method text the randomizer changed
var wild_locations = {}     # "STARLY" -> [{area, min, max, slots}]
var wild_areas = {}         # "Route 201 Grass/Cave" -> [{name, min, max}] in log order

# Input: move descriptions (id -> {name}) to name moves when even Move Data was left out of the log.
var move_descriptions = {}

# Vanilla level-up / egg moves per game, plus vanilla evolutions (PokeAPI data, Gen 1-7).
# Used when the log has no Pokemon Movesets section, i.e. movesets were left unchanged:
# UPR only logs movesets it randomized. Move numbers are mapped through the log's Move Data,
# so the vanilla slots still show the randomized move names and stats.
const VANILLA_LEARNSETS_PATH = "res://vanilla_learnsets.json"
static var _vanilla_data = null # Loaded on first use (~1.2 MB), shared by every parse

func parse(log_content: String):
	parse_log_file(log_content)
	parse_learnsets(log_content)
	parse_species_info(log_content)

# Returns the body of a log section, e.g. "PKMV", up to the next "=====" line.
static func get_section(log_content: String, tag: String) -> String:
	var header_index = log_content.find("{%s} )" % tag) # The TOC uses "---{TAG}", headers use "{TAG} )"
	if header_index == -1:
		return ""
	var start = log_content.find("\n", header_index)
	if start == -1:
		return ""
	var end = log_content.find("\n=====", start)
	if end == -1:
		return log_content.substr(start + 1)
	return log_content.substr(start + 1, end - start - 1)

# Parses a "|"-separated table: the first line containing "|" is the header.
# Returns one Dictionary per row, keyed by the uppercase header text ("NAME", "HP", "OLD NAME"...).
static func parse_table(section: String) -> Array:
	var rows = []
	var headers = []
	for line in section.split("\n"):
		if not line.contains("|"):
			continue
		var cells = line.split("|")
		if headers.is_empty():
			for cell in cells:
				headers.append(cell.strip_edges().to_upper())
			continue
		var row = {}
		for i in mini(cells.size(), headers.size()):
			if not headers[i].is_empty():
				row[headers[i]] = cells[i].strip_edges()
		rows.append(row)
	return rows

# "Thunder Punch" -> "thunderpunch": how moves/abilities are matched across logs and bundled data.
static func normalize_name(text: String) -> String:
	var out = ""
	for c in text.to_lower():
		if (c >= "a" and c <= "z") or (c >= "0" and c <= "9"):
			out += c
	return out

static func clean_trainer_name(name: String) -> String:
	return name.replace("[PK][MN]", "PKMN").replace("\\and", "&").replace("  ", " ").strip_edges()

const BOSS_MARKERS = ["Leader", "Elite Four", "Champion", "Boss", "Commander", "Admin", "Frontier Brain", "Rival"]

# Trainer Pokemon {TRPK}:
#   "#4 (Youngster Michael) - Kricketot Lv7, Zubat Lv6"
#   "#250 (Leader Byron)" then one line per Pokemon: "Bastiodon@Sitrus Berry Lv41, Ability: Unburden - Move, Move"
# Returns [{id, name, team: [{name, level, item, ability, moves}], boss, tag, max_level}]
static func parse_trainers(log_content: String) -> Array:
	var header_regex = RegEx.new()
	header_regex.compile("^#(\\d+)\\s+\\((.*)\\)(?:\\s+-\\s+(.*))?$")
	var mon_regex = RegEx.new()
	mon_regex.compile("^(.+?)(?:@(.+?))?\\s+Lv(\\d+)(?:,\\s*Ability:\\s*(.+?))?(?:\\s+-\\s+(.+))?$")
	var trainers = []
	var current = null
	for raw_line in get_section(log_content, "TRPK").split("\n"):
		var line = raw_line.strip_edges()
		if line.is_empty():
			continue
		var header = header_regex.search(line)
		if header:
			current = {"id": int(header.get_string(1)), "name": clean_trainer_name(header.get_string(2)), "team": []}
			trainers.append(current)
			var inline = header.get_string(3)
			if not inline.is_empty():
				for part in inline.split(", "):
					var mon = _parse_trainer_mon(mon_regex, part.strip_edges())
					if not mon.is_empty():
						current.team.append(mon)
			continue
		if current != null:
			var mon = _parse_trainer_mon(mon_regex, line)
			if not mon.is_empty():
				current.team.append(mon)

	# Rival: the "PKMN Trainer"/"Rival" name with the most entries (they repeat once per starter choice).
	var counts = {}
	for t in trainers:
		if t.name.begins_with("PKMN Trainer ") or t.name.begins_with("Rival"):
			counts[t.name] = counts.get(t.name, 0) + 1
	var rival = ""
	for n in counts:
		if counts[n] >= 3 and (rival.is_empty() or counts[n] > counts[rival]):
			rival = n
	for t in trainers:
		t.max_level = 0
		for mon in t.team:
			t.max_level = maxi(t.max_level, mon.level)
		t.tag = ""
		if t.name == rival:
			t.tag = "RIVAL"
		else:
			for marker in BOSS_MARKERS:
				if t.name.begins_with(marker) or t.name.contains(" " + marker + " "):
					t.tag = marker.to_upper()
					break
		t.boss = not t.tag.is_empty()
	return trainers

static func _parse_trainer_mon(regex: RegEx, text: String) -> Dictionary:
	var m = regex.search(text)
	if not m:
		return {}
	var moves = []
	if not m.get_string(5).is_empty():
		moves = Array(m.get_string(5).split(", ")).map(func(s): return s.strip_edges())
	return {
		"name": m.get_string(1).strip_edges(),
		"item": m.get_string(2).strip_edges(),
		"level": int(m.get_string(3)),
		"ability": m.get_string(4).strip_edges(),
		"moves": moves,
	}

# Level Caps {LVLC}: "Leader Roark - Level Cap: 14" -> {"Leader Roark": 14}
static func parse_level_caps(log_content: String) -> Dictionary:
	var caps = {}
	var regex = RegEx.new()
	regex.compile("^(.+?)\\s+-\\s+Level Cap:\\s*(\\d+)")
	for line in get_section(log_content, "LVLC").split("\n"):
		var m = regex.search(line.strip_edges())
		if m:
			caps[clean_trainer_name(m.get_string(1))] = int(m.get_string(2))
	return caps

# Starter Pokemon {SRPK}: "Set starter 1 to Zubat"
static func parse_starters(log_content: String) -> Array:
	var starters = []
	var regex = RegEx.new()
	regex.compile("^Set starter \\d+ to (.+)$")
	for line in get_section(log_content, "SRPK").split("\n"):
		var m = regex.search(line.strip_edges())
		if m:
			starters.append(m.get_string(1).strip_edges())
	return starters

# Static Pokemon {STPK}: "Giratina => Flygon", "Togepi (egg) => Tentacool (egg)" -> [{old, new, egg}]
static func parse_statics(log_content: String) -> Array:
	var statics = []
	var regex = RegEx.new()
	regex.compile("^(.+?)\\s+=>\\s+(.+)$")
	for line in get_section(log_content, "STPK").split("\n"):
		var m = regex.search(line.strip_edges())
		if not m:
			continue
		var new_name = m.get_string(2).strip_edges()
		var egg = new_name.ends_with("(egg)")
		statics.append({
			"old": m.get_string(1).replace("(egg)", "").strip_edges(),
			"new": new_name.replace("(egg)", "").strip_edges(),
			"egg": egg,
		})
	return statics

# In-Game Trades {IGTR}: table with NEW REQUESTED / NEW GIVEN / NEW NICKNAME columns.
static func parse_trades(log_content: String) -> Array:
	var trades = []
	for row in parse_table(get_section(log_content, "IGTR")):
		var given: String = row.get("NEW GIVEN", row.get("GIVEN", ""))
		if given.is_empty():
			continue
		trades.append({"requested": row.get("NEW REQUESTED", row.get("REQUESTED", "")), "given": given,
			"nickname": row.get("NEW NICKNAME", row.get("NICKNAME", ""))})
	return trades

# TM Moves {TMMV}: "TM01 Vision Power" -> {"TM01": "Vision Power"} (in order)
static func parse_tm_moves(log_content: String) -> Dictionary:
	var tms = {}
	var regex = RegEx.new()
	regex.compile("^((?:TM|HM)\\d+)\\s+(.+)$")
	for line in get_section(log_content, "TMMV").split("\n"):
		var m = regex.search(line.strip_edges())
		if m:
			tms[m.get_string(1)] = m.get_string(2).strip_edges()
	return tms

# Move Tutor Moves {MTMV}: "Old Move -> New Move" per tutor slot, in the game's tutor table order.
# -> [new move name per slot]
static func parse_tutor_moves(log_content: String) -> Array:
	var moves = []
	for line in get_section(log_content, "MTMV").split("
"):
		var parts = line.split("->")
		if parts.size() == 2 and not parts[1].strip_edges().is_empty():
			moves.append(parts[1].strip_edges())
	return moves

# Shop Items {SHMS}: a shop name line, then "- Item" lines. -> {"ITEM NAME": ["Shop", ...]}
static func parse_shops(log_content: String) -> Dictionary:
	var items = {}
	var shop = ""
	for raw_line in get_section(log_content, "SHMS").split("\n"):
		var line = raw_line.strip_edges()
		if line.is_empty() or line.begins_with("--"):
			continue
		if line.begins_with("- "):
			if shop.is_empty():
				continue
			var item = line.substr(2).strip_edges().to_upper()
			if not items.has(item):
				items[item] = []
			if not items[item].has(shop):
				items[item].append(shop)
		else:
			shop = line
	return items

# ==============================================================================
# 2. DATA PARSING (The Core Logic)
# ==============================================================================

func parse_log_file(log_content: String):
	randomized_pokedex = {}
	print("--- Starting Log Parsing ---")

	# Columns are looked up by header name, so both log layouts work:
	#   FVX 1.3.x: NUM|NAME|TYPE|  HP| ATK| DEF|SATK|SDEF| SPD|ABILITY 1|ABILITY 2|HELD ITEM
	#   FVX 1.6.x: NUM|NAME|TYPE| BST|  HP| ATK| DEF|SATK|SDEF| SPD|ABILITY 1|ABILITY 2|H. ABILITY|HELD ITEM
	#   (Gen 1 has a single SPE "Special" stat and no abilities / held items.)
	var rows = parse_table(get_section(log_content, "PKST"))
	if rows.is_empty():
		printerr("ERROR: Could not find the Pokemon Base Statistics {PKST} table in the log file.")
		return

	dex_to_key = {}
	var last_dex = 0
	var form_counts = {}
	for row in rows:
		var name: String = row.get("NAME", "")
		var hp_str: String = row.get("HP", "")
		if name.is_empty() or not hp_str.is_valid_int():
			continue
		# National dex number. Alternate formes have a blank NUM in 1.6.x (listed right after their base forme).
		var is_base_forme = row.get("NUM", "").is_valid_int() and not dex_to_key.has(int(row.NUM))
		var dex = int(row.NUM) if row.get("NUM", "").is_valid_int() else last_dex
		var form = 0 if row.get("NUM", "").is_valid_int() else form_counts.get(dex, 0) + 1 # Alternate formes follow their base, in UPR forme order
		form_counts[dex] = form
		last_dex = dex
		if is_base_forme:
			dex_to_key[dex] = name.to_upper()

		# --- Types ---
		var types = row.get("TYPE", "").split("/")
		var type1 = types[0].strip_edges()
		var type2 = types[1].strip_edges() if types.size() > 1 else ""

		# --- Stats ---
		var hp = int(hp_str)
		var atk = int(row.get("ATK", "0"))
		var def = int(row.get("DEF", "0"))
		var spd = int(row.get("SPD", "0"))
		var spatk: int
		var spdef: int
		var bst: int
		if row.has("SATK"):
			spatk = int(row.get("SATK", "0"))
			spdef = int(row.get("SDEF", "0"))
			bst = hp + atk + def + spatk + spdef + spd
		else:
			# Gen 1: one Special stat feeds both bars.
			spatk = int(row.get("SPE", "0"))
			spdef = spatk
			bst = hp + atk + def + spatk + spd
		if row.get("BST", "").is_valid_int():
			bst = int(row.BST)

		# --- Abilities ("-" / "--" = none or same as ability 1) ---
		var abilities = []
		var ability_list = [] # [{name, hidden}] for the clickable ability chips
		for col in ["ABILITY 1", "ABILITY 2", "ABILITY 3", "H. ABILITY"]:
			var ability: String = row.get(col, "")
			if not ability.is_empty() and ability != "-" and ability != "--" and not abilities.has(ability):
				abilities.append(ability)
				ability_list.append({"name": ability, "hidden": col == "H. ABILITY"})

		# --- Held items: "Ganlon Berry(common), Qualot Berry (rare)" -> ["Ganlon Berry (common)", ...] ---
		var held_items = []
		for item in row.get("HELD ITEM", "").split(","):
			item = item.strip_edges()
			if not item.is_empty():
				held_items.append(item.replace("(", " (").replace("  (", " ("))

		randomized_pokedex[name.to_upper()] = {
			"name_display": name, # Original casing for display
			"type1": type1,
			"type2": type2,
			"ability_str": " / ".join(abilities),
			"abilities": ability_list,
			"hp": hp,
			"atk": atk,
			"def": def,
			"spatk": spatk,
			"spdef": spdef,
			"spd": spd,
			"total": bst,
			"held_items": held_items,
			"dex": dex,
			"form": form,
			"is_base_forme": is_base_forme,
		}

	print("--- Log Parsing Complete. Loaded %d Pokémon ---" % randomized_pokedex.size())

# ==============================================================================
# 2b. LEARNSET PARSING (Move Data, Movesets, TM/HM + Tutor compatibility)
# ==============================================================================
# Everything is read from the log itself, so randomized move names / types / power /
# accuracy / PP / category and randomized TM + tutor moves all come through as-is.

# Returns the "--By Species:--" block of a compatibility section (TMCB / MTCB).
func _get_by_species_block(section: String) -> String:
	var start = section.find("--By Species:--")
	if start == -1:
		return section
	start = section.find("\n", start) + 1
	var end = section.find("\n--By ", start)
	if end == -1:
		return section.substr(start)
	return section.substr(start, end - start)

# Pulls the integer out of fields like "POW= 75", "ACC=  0% (STAB)", "100%", " 35". Non-numbers ("--") give 0.
func _parse_int_field(field: String) -> int:
	var value = field
	if value.contains("="):
		value = value.get_slice("=", 1)
	value = value.strip_edges().get_slice(" ", 0).replace("%", "")
	return int(value) if value.is_valid_int() else 0

# Gen 1-3 have no physical/special split, so their Move Data has no CATEGORY column.
const GEN3_SPECIAL_TYPES = ["FIRE", "WATER", "GRASS", "ELECTRIC", "PSYCHIC", "ICE", "DRAGON", "DARK"]
func _guess_category(move_type: String, power: int) -> String:
	if power == 0:
		return "STATUS"
	return "SPECIAL" if GEN3_SPECIAL_TYPES.has(move_type) else "PHYSICAL"

# Parses "Vital Throw | FIGHTING | PHYSICAL | POW= 75 | PP=10 | ACC=  0% (STAB)".
# Returns the move name. Fills move_data when the log had no Move Data entry for it,
# and takes the real category when Move Data could only guess it.
func _parse_inline_move(text: String) -> String:
	var cols = text.split("|")
	var move_name = cols[0].strip_edges()
	if move_name.is_empty():
		return ""
	var key = move_name.to_upper()
	if cols.size() >= 6:
		if not move_data.has(key):
			move_data[key] = {
				"id": 0,
				"name": move_name,
				"type": cols[1].strip_edges().to_upper(),
				"category": cols[2].strip_edges().to_upper(),
				"power": _parse_int_field(cols[3]),
				"pp": _parse_int_field(cols[4]),
				"acc": _parse_int_field(cols[5]),
			}
		elif move_data[key].get("category_guessed", false):
			move_data[key].category = cols[2].strip_edges().to_upper()
			move_data[key].erase("category_guessed")
	return move_name

func _new_learnset() -> Dictionary:
	return {"level": [], "egg": [], "tm": [], "tutor": []}

# --- Vanilla fallback data ---

static func get_vanilla_data() -> Dictionary:
	if _vanilla_data == null:
		_vanilla_data = {}
		var file = FileAccess.open(VANILLA_LEARNSETS_PATH, FileAccess.READ)
		if file:
			var parsed = JSON.parse_string(file.get_as_text())
			if parsed is Dictionary:
				_vanilla_data = parsed
		if _vanilla_data.is_empty():
			printerr("WARNING: Could not load %s. Unchanged movesets/evolutions can't be shown." % VANILLA_LEARNSETS_PATH)
	return _vanilla_data

# Maps the log's "Base game: Pokemon Platinum (U)" line to a PokeAPI version group id.
static func get_version_group(log_content: String) -> String:
	var start = log_content.find("Base game:")
	if start == -1:
		return ""
	var game = log_content.substr(start, log_content.find("\n", start) - start).to_lower()
	# Order matters: check the longer names first ("ultra sun" before "sun", "black 2" before "black",
	# "yellow" before "pokemon y").
	var groups = [
		["yellow", "2"], ["ultra sun", "18"], ["ultra moon", "18"], ["sun", "17"], ["moon", "17"],
		["omega ruby", "16"], ["alpha sapphire", "16"], ["pokemon x", "15"], ["pokemon y", "15"],
		["black 2", "14"], ["white 2", "14"], ["black", "11"], ["white", "11"],
		["heartgold", "10"], ["soulsilver", "10"], ["platinum", "9"], ["diamond", "8"], ["pearl", "8"],
		["firered", "7"], ["leafgreen", "7"], ["fire red", "7"], ["leaf green", "7"], ["emerald", "6"],
		["ruby", "5"], ["sapphire", "5"], ["crystal", "4"], ["gold", "3"], ["silver", "3"],
		["red", "1"], ["blue", "1"], ["green", "1"],
	]
	for g in groups:
		if game.contains(g[0]):
			return g[1]
	return ""

# PokeAPI pokemon id for a pokedex entry: the forme's own id if PokeAPI has one ("ROTOM-Heat" -> rotom-heat), else the dex number.
func get_pokeapi_id(key: String) -> int:
	var pokemon: Dictionary = randomized_pokedex[key]
	if not pokemon.is_base_forme:
		var forms: Dictionary = get_vanilla_data().get("forms", {})
		var form_key = normalize_name(pokemon.name_display)
		if forms.has(form_key):
			return int(forms[form_key])
	return pokemon.dex

func _apply_vanilla_movesets(log_content: String):
	var version_group = get_version_group(log_content)
	var game_data: Dictionary = get_vanilla_data().get("version_groups", {}).get(version_group, {})
	if game_data.is_empty():
		printerr("WARNING: No vanilla moveset data for this game (version group '%s')." % version_group)
		return

	# Move number -> the log's (possibly renamed) move name.
	var name_by_id = {}
	for move_key in move_data:
		var id: int = move_data[move_key].get("id", 0)
		if id > 0:
			name_by_id[id] = move_data[move_key].name

	var resolve_move = func(id: int) -> String:
		if name_by_id.has(id):
			return name_by_id[id]
		# Move Data unchanged too (no table in the log): vanilla name, stats unknown.
		return move_descriptions.get(str(id), {}).get("name", "Move #%d" % id)

	for key in randomized_pokedex:
		var pokemon: Dictionary = randomized_pokedex[key]
		var entry: Dictionary = game_data.get(str(get_pokeapi_id(key)), game_data.get(str(pokemon.dex), {}))
		if entry.is_empty():
			continue
		var ls = _new_learnset()
		ls["vanilla"] = true
		for pair in entry.get("l", []):
			ls.level.append({"level": int(pair[0]), "move": resolve_move.call(int(pair[1]))})
		for id in entry.get("e", []):
			ls.egg.append(resolve_move.call(int(id)))
		learnsets[key] = ls
	print("Movesets unchanged in this log: using vanilla movesets (version group %s) for %d Pokémon." % [version_group, learnsets.size()])

func parse_learnsets(log_content: String):
	move_data = {}
	learnsets = {}

	# --- 1. Move Data {MVDT}: NUM|[OLD NAME|]NAME|TYPE|POWER|ACC.|PP[|CATEGORY] ---
	# NUM is the move's index, which stays the same when move names are randomized.
	for row in parse_table(get_section(log_content, "MVDT")):
		var move_name: String = row.get("NAME", "")
		if move_name.is_empty() or not row.get("NUM", "").is_valid_int():
			continue
		var move_type: String = row.get("TYPE", "").to_upper()
		var power = _parse_int_field(row.get("POWER", ""))
		var entry = {
			"id": int(row.NUM),
			"name": move_name,
			"old_name": row.get("OLD NAME", ""),
			"type": move_type,
			"power": power,
			"acc": _parse_int_field(row.get("ACC.", "")),
			"pp": _parse_int_field(row.get("PP", "")),
			"category": row.get("CATEGORY", "").to_upper(),
		}
		if entry.category.is_empty():
			entry.category = _guess_category(move_type, power)
			entry["category_guessed"] = true
		move_data[move_name.to_upper()] = entry

	# --- 2. Pokemon Movesets {PKMV}: level-up + egg moves ---
	var species_regex = RegEx.new()
	species_regex.compile("^(\\d{3,})\\s+(.+?)(\\s+->.*)?$") # "001 Bulbasaur -> Ivysaur"
	var level_regex = RegEx.new()
	# "Level 13: Vital Throw | ..." or (1.6.x) "Learnt upon evolution: Vital Throw | ..."
	level_regex.compile("^(?:Level\\s+(\\d+)\\s*|Learnt upon evolution\\s*):(.*)$")

	var current: Dictionary = {}
	var in_egg_moves = false
	for raw_line in get_section(log_content, "PKMV").split("\n"):
		if raw_line.strip_edges().is_empty():
			continue
		var species_match = species_regex.search(raw_line)
		if species_match and not raw_line.contains("|"): # "|" = a stats row like "255| 23|..."
			current = _new_learnset()
			learnsets[species_match.get_string(2).strip_edges().to_upper()] = current
			in_egg_moves = false
			continue
		if current.is_empty():
			continue
		var line = raw_line.strip_edges()
		var level_match = level_regex.search(line)
		if level_match:
			in_egg_moves = false
			var move_name = _parse_inline_move(level_match.get_string(2))
			if not move_name.is_empty():
				var level_text = level_match.get_string(1)
				current.level.append({"level": int(level_text) if not level_text.is_empty() else 0, "move": move_name})
		elif line.begins_with("Egg Moves"):
			in_egg_moves = true
		elif in_egg_moves and line.begins_with("- "):
			var egg_move = _parse_inline_move(line.substr(2))
			if not egg_move.is_empty():
				current.egg.append(egg_move)

	# No movesets section = movesets unchanged: fill level-up + egg moves from the vanilla data.
	if learnsets.is_empty():
		_apply_vanilla_movesets(log_content)

	# --- 3. TM/HM Compatibility {TMCB}: "#001 Bulbasaur" then "TM01 Pursuit, TM02 Confusion, ..." ---
	var tm_regex = RegEx.new()
	tm_regex.compile("^((?:TM|HM)\\d+)\\s+(.+)$")
	_parse_compatibility(log_content, "TMCB", func(entry: Dictionary, token: String):
		var m = tm_regex.search(token)
		if m:
			entry.tm.append({"label": m.get_string(1), "move": m.get_string(2).strip_edges()})
	)

	# --- 4. Move Tutor Compatibility {MTCB}: "#001 Bulbasaur" then "Double-Edge, Scratch, ..." ---
	_parse_compatibility(log_content, "MTCB", func(entry: Dictionary, token: String):
		entry.tutor.append(token)
	)

	print("--- Learnset Parsing Complete. %d moves, %d movesets ---" % [move_data.size(), learnsets.size()])

# ==============================================================================
# 2c. SPECIES INFO PARSING (Evolutions, Wild Locations)
# ==============================================================================

func _add_evolution(from_name: String, to_name: String):
	var from_key = from_name.to_upper()
	var to_key = to_name.to_upper()
	if not evolutions.has(from_key):
		evolutions[from_key] = []
	if not evolutions[from_key].has(to_name):
		evolutions[from_key].append(to_name)
	if not evolves_from.has(to_key):
		evolves_from[to_key] = []
	if not evolves_from[to_key].has(from_name):
		evolves_from[to_key].append(from_name)

# Reads a FROM|TO|...|<method_column> table where a blank FROM repeats the row above.
func _parse_evolution_table(section: String, method_column: String):
	var last_from = ""
	for row in parse_table(section):
		var from_name: String = row.get("FROM", "")
		var to_name: String = row.get("TO", "")
		if from_name.is_empty():
			from_name = last_from
		last_from = from_name
		if from_name.is_empty() or to_name.is_empty():
			continue
		_add_evolution(from_name, to_name)
		var method: String = row.get(method_column, "")
		if not method.is_empty():
			evolution_methods["%s>%s" % [from_name.to_upper(), to_name.to_upper()]] = method

func parse_species_info(log_content: String):
	evolutions = {}
	evolves_from = {}
	evolution_methods = {}
	wild_locations = {}
	wild_areas = {}

	# --- 1. Evolutions from the moveset headers: "412 Burmy -> Wormadam, Mothim" / "003 Venusaur ->  (no evolution)" ---
	var header_regex = RegEx.new()
	header_regex.compile("^\\d{3,}\\s+(.+?)\\s+->(.*)$")
	for line in get_section(log_content, "PKMV").split("\n"):
		var m = header_regex.search(line)
		if not m:
			continue
		for target in m.get_string(2).split(","):
			target = target.strip_edges()
			if not target.is_empty() and not target.begins_with("("):
				_add_evolution(m.get_string(1).strip_edges(), target)

	# --- 1b. No movesets section and no randomized-evolutions table = evolutions unchanged: use vanilla. ---
	if evolutions.is_empty() and get_section(log_content, "PKEV").is_empty():
		var evolves_from_dex: Dictionary = get_vanilla_data().get("evolves_from", {})
		for dex in dex_to_key:
			var from_dex = int(evolves_from_dex.get(str(dex), 0))
			if from_dex > 0 and dex_to_key.has(from_dex): # Both species must exist in this game
				_add_evolution(randomized_pokedex[dex_to_key[from_dex]].name_display, randomized_pokedex[dex_to_key[dex]].name_display)

	# --- 2. Evolution methods. Changed methods {PKEI} first, then the full randomized
	#        evolution table {PKEV} (1.6.x, only when evolutions were randomized) overrides them. ---
	_parse_evolution_table(get_section(log_content, "PKEI"), "NEW METHOD")
	_parse_evolution_table(get_section(log_content, "PKEV"), "METHOD")

	# --- 3. Wild Pokemon {WDPK}: "Area #19 - Route 202 Grass/Cave (rate=30)" then "Starly Lvs3-5" / "Bidoof Lv4" ---
	var area_regex = RegEx.new()
	area_regex.compile("^Area\\s+#(\\d+)(?:\\s+-\\s+(.+?))?(?:\\s+\\(rate=\\d+\\))?$")
	var slot_regex = RegEx.new()
	slot_regex.compile("^(?:([A-Za-z ]*SOS):\\s*)?(.+?)\\s+Lvs?(\\d+)(?:-(\\d+))?$") # optional "Rain SOS: " prefix (Gen 7)
	var area_name = ""
	for raw_line in get_section(log_content, "WDPK").split("\n"):
		var line = raw_line.strip_edges()
		if line.is_empty():
			continue
		var area_match = area_regex.search(line)
		if area_match:
			area_name = area_match.get_string(2) if not area_match.get_string(2).is_empty() else "Area #" + area_match.get_string(1)
			continue
		var slot = slot_regex.search(line)
		if not slot or area_name.is_empty():
			continue
		var slot_area = area_name
		if not slot.get_string(1).is_empty():
			slot_area += " (%s)" % slot.get_string(1).strip_edges()
		var key = slot.get_string(2).strip_edges().to_upper()
		var lv_min = int(slot.get_string(3))
		var lv_max = int(slot.get_string(4)) if not slot.get_string(4).is_empty() else lv_min
		if not wild_locations.has(key):
			wild_locations[key] = []
		# Merge repeated slots / same-named areas (e.g. two Oreburgh Gate floors) into one row.
		var existing = null
		for loc in wild_locations[key]:
			if loc.area == slot_area:
				existing = loc
				break
		if existing:
			existing.min = mini(existing.min, lv_min)
			existing.max = maxi(existing.max, lv_max)
			existing.slots += 1
		else:
			wild_locations[key].append({"area": slot_area, "min": lv_min, "max": lv_max, "slots": 1})
		# Same data the other way round: area -> Pokemon (ROUTES tab)
		if not wild_areas.has(slot_area):
			wild_areas[slot_area] = []
		var in_area = null
		for mon in wild_areas[slot_area]:
			if mon.name == key:
				in_area = mon
				break
		if in_area:
			in_area.min = mini(in_area.min, lv_min)
			in_area.max = maxi(in_area.max, lv_max)
		else:
			wild_areas[slot_area].append({"name": key, "min": lv_min, "max": lv_max})

	print("--- Species Info Parsing Complete. %d Pokémon evolve, %d found in the wild ---" % [evolutions.size(), wild_locations.size()])

# Shared walker for the "--By Species:--" compatibility lists.
func _parse_compatibility(log_content: String, tag: String, add_token: Callable):
	var block = _get_by_species_block(get_section(log_content, tag))
	var current: Dictionary = {}
	for raw_line in block.split("\n"):
		var line = raw_line.strip_edges()
		if line.is_empty():
			continue
		if line.begins_with("#"):
			# "#001 Bulbasaur" -> "BULBASAUR"
			var species_key = line.substr(1).strip_edges()
			species_key = species_key.substr(species_key.find(" ") + 1).strip_edges().to_upper()
			if not learnsets.has(species_key):
				learnsets[species_key] = _new_learnset()
			current = learnsets[species_key]
			continue
		if current.is_empty():
			continue
		for token in line.split(","):
			token = token.strip_edges()
			if not token.is_empty():
				add_token.call(current, token)

	
