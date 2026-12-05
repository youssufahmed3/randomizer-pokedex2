extends Node2D

# --- Public Exported Variables (UI State) ---
@export var is_log_loaded: bool = false : set = set_is_log_loaded

@export var pokemonTypeImages: Array[Texture2D]
# NEW: Holds the details of the last selected Pokémon.
var loaded_pokemon: Dictionary = {}

# --- Private Variables ---
# Dictionary to store all randomized Pokémon data.
var randomized_pokedex = {}
# Move name (uppercase) -> {name, type, category, power, acc, pp}, as randomized in the log.
var move_data = {}
# Pokémon name (uppercase) -> {level: [{level, move}], egg: [move], tm: [{label, move}], tutor: [move]}
var learnsets = {}
# Pokémon name (uppercase) -> [evolution display names]; and the reverse.
var evolutions = {}
var evolves_from = {}
# "FROM>TO" (uppercase) -> new evolution method, only for evolutions the randomizer changed.
var evolution_methods = {}
# Pokémon name (uppercase) -> [{area, min, max, slots}]
var wild_locations = {}
var wild_areas = {} # Area name -> [{name, min, max}] in log order (for the ROUTES tab)
var trainers = []   # LogParser.parse_trainers
var level_caps = {} # "Leader Roark" -> 14
var starters = []
var statics = []
var trades = []
var tm_moves = {}   # "TM01" -> move name
var shop_items = {} # "ITEM" -> [shop names]
var generation = 4  # Of the loaded log's game (type chart rules)
var _tm_by_move = {} # normalized move -> "TM01"

# Encounter tracker for the loaded run: area id -> {status: caught/dead/missed, pokemon}
var tracker = {}
var _tracker_path = ""
var _tracker_by_pokemon = {} # POKEMON KEY -> status

const COLOR_CAUGHT = Color(0.55, 0.85, 0.45)
const COLOR_DEAD = Color(0.9, 0.45, 0.4)
const COLOR_UP = Color(0.55, 0.85, 0.45)
const COLOR_DOWN = Color(0.9, 0.45, 0.4)

var trainer_screen: TrainerScreen
var route_screen: RouteScreen
var current_tab = "overview"

const SETTINGS_PATH = "user://settings.cfg"
var _settings = ConfigFile.new()

const VANILLA_STATS_PATH = "res://vanilla_stats.json"
var _vanilla_stats = null
var _stat_delta_labels = []
var _bst_delta_label: Label
var _was_types_label: Label
# Type name -> 2x nearest-neighbour type icon for the learnset Tree (built lazily).
var _scaled_type_icons = {}
const POKEMON_SPRITE_BASE_URL = "https://img.pokemondb.net/sprites/black-white/normal/"

# Lerp constant for smooth progress bar animation
const BAR_LERP_SPEED = 0.1
# Maximum possible stat value for progress bar calculation (Standard max base stat in core games is 255)
const MAX_BASE_STAT = 255

# --- Node References (Must match your scene structure) ---
@onready var file_dialog = $FileDialog
@onready var load_button = $LoadButton
@onready var sprite = $PokePreviewScreen/Sprite2D
@onready var shiny_button = $PokePreviewScreen/ShinyButton
@onready var image_loader = $HTTPRequest
@onready var file_path_label = $FilePathLabel
@onready var search_line_edit = $SearchLineEdit
@onready var results_list = $SearchResultsList

# Pokémon header (shown above both tabs)
@onready var name_label = $NameLabel
@onready var soloType = $TypeSolo
@onready var dualType = $TypeDual
@onready var dualType2 = $TypeDual2
@onready var ability_list = $PokePreviewScreen/AbilityList
@onready var ability_popup = $AbilityPopup
@onready var ability_popup_text = $AbilityPopup/AbilityPopupText

# Ability effect text (PokeAPI short effects), keyed by normalized name ("keeneye").
# Abilities keep their names in UPR logs; only which Pokémon gets which ability is randomized.
const ABILITY_DESCRIPTIONS_PATH = "res://ability_descriptions.json"
var ability_descriptions = {}

# Search dropdown: at most this many rows tall, then it scrolls.
const RESULTS_MAX_ROWS = 6
const RESULTS_ROW_HEIGHT = 27
var _suppress_results_popup = false
var _last_selected_name = "" # TextEdit emits text_changed deferred, so remember what we set to avoid reopening the dropdown
var _loaded_log_summary = ""

@onready var hplabel = $PokePreviewScreen/HPLabel
@onready var atklabel = $PokePreviewScreen/AttackLabel
@onready var deflabel = $PokePreviewScreen/DefenseLabel
@onready var spalabel = $PokePreviewScreen/SpAttackLabel
@onready var specialdefenselabel = $PokePreviewScreen/SpDefenseLabel
@onready var speedlabel = $PokePreviewScreen/SpeedLabel
@onready var bstlabel = $PokePreviewScreen/BSTLabel

@onready var hpbar = $PokePreviewScreen/ProgressBar
@onready var atkbar = $PokePreviewScreen/ProgressBar2
@onready var defbar = $PokePreviewScreen/ProgressBar3
@onready var spabar = $PokePreviewScreen/ProgressBar4
@onready var specialdefensebar = $PokePreviewScreen/ProgressBar5
@onready var speedbar = $PokePreviewScreen/ProgressBar6

@onready var learnset_tree = $LearnsetScreen/LearnsetTree
@onready var move_detail = $LearnsetScreen/MoveDetail

# Effect text per move index (PokeAPI short effects, Gen 1-9), bundled so it works offline.
# Keyed by move NUMBER, not name, so randomized move names still find the right effect.
const MOVE_DESCRIPTIONS_PATH = "res://move_descriptions.json"
var move_descriptions = {} # "7" -> {name, desc}
var _move_desc_by_name = {} # normalized name ("thunderpunch") -> desc; fallback when a log has no Move Data numbers

# National dex number -> pokedex key, for base formes.
var dex_to_key = {}
var _parser: LogParser # The parse of the loaded log (log_parser.gd)

# Optional ROM: front sprites + (randomized) palettes read from the Gen 4 .nds file itself.
var rom_sprites := RomSprites.new()
var version_group := "" # PokeAPI version group id from the log ("9" = Platinum)
var item_screen: ItemScreen
var rom_dialog: FileDialog
var _rom_summary = ""

# Runs (a log, plus its ROM when one sits next to it) found next to the app or loaded by hand.
# The status line under the buttons is a picker for switching between them.
var runs = [] # [{log, rom, manual}]
var current_run = -1
var _starting_up = false

@onready var info_label = $PokePreviewScreen/InfoLabel
@onready var wild_title = $PokePreviewScreen/WildTitle
@onready var wild_tree = $PokePreviewScreen/WildTree

enum LearnCol { LV, MOVE, TYPE, CAT, POW, ACC, PP }
const LEARNSET_COLUMNS = [
	# [title, min width, expand]. Fixed columns are sized for m5x7 @ 32px. LV holds "TM01"
	# (52px) plus the child-row indent; MOVE keeps ~210px, enough for 15-character randomized
	# names like "Wrench Uppercut" (~175px).
	["LV", 72, false], ["MOVE", 0, true], ["TYPE", 70, false],
	["CAT", 52, false], ["POW", 46, false], ["ACC", 46, false], ["PP", 36, false],
]
# Palette (matches theme.tres)
const COLOR_STAB = Color(0.898, 0.796, 0.302) # gold accent
const COLOR_HEADER_BG = Color(0.145, 0.165, 0.196) # raised
const COLOR_DIM = Color(0.541, 0.565, 0.6)
const CATEGORY_COLORS = {
	"PHYSICAL": Color(0.902, 0.494, 0.267),
	"SPECIAL": Color(0.427, 0.757, 0.925),
	"STATUS": Color(0.541, 0.565, 0.6),
}

# Temporary targets for lerping (used in _process)
var target_stats: Dictionary = {
	"hp": 0, "atk": 0, "def": 0, "spatk": 0, "spdef": 0, "spd": 0
}


# --- Initialization ---
func _ready():
	# CRITICAL VALIDATION: Check if essential nodes were loaded successfully
	if not is_instance_valid(results_list):
		printerr("ERROR: $SearchResultsList node path is incorrect or the node is missing in the scene tree! Check your scene tree.")
		return # Stop execution if the list node isn't found
	
	if not is_instance_valid(image_loader):
		printerr("ERROR: $HTTPRequest (ImageLoader) node path is incorrect or missing. Image loading will fail!")
		
	if is_instance_valid(image_loader):
		# Connect the signal for asynchronous image loading
		image_loader.request_completed.connect(_on_http_request_completed)
	
	# Set initial progress bar ranges (Min is 0, Max is MAX_BASE_STAT)
	_setup_progress_bars()
	_load_move_descriptions()
	_load_ability_descriptions()
	_setup_learnset_tree()
	_setup_wild_tree()
	_build_filter_panel()
	_load_settings()
	if not _restore_window():
		_fit_window_to_screen()
	_build_extra_screens()
	get_viewport().size_changed.connect(_fit_layout_to_window)
	_fit_layout_to_window()
	_build_vanilla_labels()
	info_label.meta_clicked.connect(_on_meta_clicked)
	move_detail.meta_clicked.connect(_on_meta_clicked)

	# 1. Configure the FileDialog
	file_dialog.filters = ["*.log;Nuzlocke Log Files"]
	file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	file_dialog.title = "Select Your Nuzlocke Randomizer Log File (.log)"

	rom_dialog = FileDialog.new()
	rom_dialog.use_native_dialog = true
	rom_dialog.access = FileDialog.ACCESS_FILESYSTEM
	rom_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	rom_dialog.filters = ["*.nds;Nintendo DS ROM"]
	rom_dialog.title = "Select the randomized Gen 4 or Gen 5 ROM (.nds)"
	rom_dialog.file_selected.connect(_on_rom_file_selected)
	add_child(rom_dialog)
	
	# 2. Initial UI State
	file_path_label.item_selected.connect(_on_run_selected)
	file_path_label.button_down.connect(_scan_app_folder) # Pick up runs randomized while the app is open
	search_line_edit.editable = false # Disable search until log is loaded
	search_line_edit.placeholder_text = "Load a log first"
	results_list.clear()
	results_list.visible = false
	update_pokemon_ui({})

	# 3. CRITICAL: Programmatic signal connection for search
	# This ensures the list updates whenever text changes.
	search_line_edit.text_changed.connect(_on_SearchLineEdit_text_changed)
	
	# 4. Connecting the selection signal (needed for the next step)
	results_list.item_selected.connect(_on_SearchResultsList_item_selected)
	
	# 5. NEW: Connect the focus signal for select_all functionality
	if is_instance_valid(search_line_edit):
		search_line_edit.connect("focus_entered", _on_search_line_edit_focus_entered)
		# The results dropdown floats over the content, so hide it whenever the search loses focus.
		search_line_edit.focus_exited.connect(func(): _set_results_visible(false))
	
	# NOTE: TextEdit does not have 'text_submitted'. We handle Enter press
	# using the _unhandled_input function instead.

	# 6. Reopen the last session (or the newest randomizer log next to the app, if a new run appeared).
	_starting_up = true
	_restore_session()
	_starting_up = false

# Called every frame to smooth the progress bar movement
func _process(_delta):
	# Update HP Bar
	if is_instance_valid(hpbar):
		hpbar.value = lerp(hpbar.value, float(target_stats.hp), BAR_LERP_SPEED)
	# Update Attack Bar
	if is_instance_valid(atkbar):
		atkbar.value = lerp(atkbar.value, float(target_stats.atk), BAR_LERP_SPEED)
	# Update Defense Bar
	if is_instance_valid(defbar):
		defbar.value = lerp(defbar.value, float(target_stats.def), BAR_LERP_SPEED)
	# Update Special Attack Bar
	if is_instance_valid(spabar):
		spabar.value = lerp(spabar.value, float(target_stats.spatk), BAR_LERP_SPEED)
	# Update Special Defense Bar
	if is_instance_valid(specialdefensebar):
		specialdefensebar.value = lerp(specialdefensebar.value, float(target_stats.spdef), BAR_LERP_SPEED)
	# Update Speed Bar
	if is_instance_valid(speedbar):
		speedbar.value = lerp(speedbar.value, float(target_stats.spd), BAR_LERP_SPEED)

# Sets up the max value for all ProgressBars
func _setup_progress_bars():
	var bars = [hpbar, atkbar, defbar, spabar, specialdefensebar, speedbar]
	for bar in bars:
		if is_instance_valid(bar):
			bar.min_value = 0
			bar.max_value = MAX_BASE_STAT
			bar.value = 0 # Start at zero

# --- Export Setter (Runs when data loading state changes) ---
func set_is_log_loaded(value):
	is_log_loaded = value
	if is_log_loaded:
		print("Log data successfully loaded into randomized_pokedex.")
		# Enable the search bar once the data is ready
		search_line_edit.editable = true
		_update_search_placeholder()

	else:
		search_line_edit.editable = false
		search_line_edit.placeholder_text = "Load a log first"
		results_list.clear() # Clear results if we lose data
		# Also clear the loaded Pokémon data
		loaded_pokemon = {}

# ==============================================================================
# 1. FILE LOADING & SIGNAL HANDLERS
# ==============================================================================

# Function connected to the 'pressed' signal of the LoadButton.
func _on_LoadButton_pressed():
	print("Load button pressed. Opening file dialog...")
	file_dialog.popup_centered()

# Function connected to the 'file_selected' signal of the FileDialog.
func _on_FileDialog_file_selected(path: String):
	print("File selected: %s" % path)
	var index = _find_run(path)
	if index == -1:
		runs.append({"log": path, "rom": _find_rom_for_log(path), "manual": true, "manual_rom": false})
		index = runs.size() - 1
	_select_run(index)

# Reads the content of the selected file path.
func read_log_file(path: String):
	var file = FileAccess.open(path, FileAccess.READ)
	
	if file:
		var content = file.get_as_text().replace("\r", "")
		file.close()
		_parser = LogParser.new()
		_parser.move_descriptions = move_descriptions
		_parser.parse(content)
		randomized_pokedex = _parser.randomized_pokedex
		dex_to_key = _parser.dex_to_key
		move_data = _parser.move_data
		learnsets = _parser.learnsets
		evolutions = _parser.evolutions
		evolves_from = _parser.evolves_from
		evolution_methods = _parser.evolution_methods
		wild_locations = _parser.wild_locations
		wild_areas = _parser.wild_areas
		_parse_extra_sections(content)
		_load_tracker(path, content)

		# e.g. "Other Attempt.nds.log  -  Pokemon Platinum (U)  -  505 Pokemon"
		var summary = [path.get_file()]
		var game_start = content.find("Base game:")
		if game_start != -1:
			summary.append(content.substr(game_start + 10, content.find("\n", game_start) - game_start - 10).strip_edges())
		summary.append("%d Pokemon" % randomized_pokedex.size())
		_loaded_log_summary = "  -  ".join(summary)
		_update_status_line()
		# Use set_is_log_loaded to trigger UI updates
		self.is_log_loaded = true
		update_pokemon_ui({}) # Clear any Pokémon from a previously loaded log
		update_learnset_ui("")
		update_info_panel("")
		_rebuild_filter_index()
		_apply_filters()
		trainer_screen.refresh()
		route_screen.refresh()
		item_screen.refresh()
		
		# --- CRITICAL: Call the search update NOW after data is confirmed loaded ---
		update_search_results("")
		# -----------------------------------------------------------------------------
		
	elif FileAccess.get_open_error() != OK:
		var error_msg = "Error opening file: " + error_string(FileAccess.get_open_error())
		print(error_msg)
		file_path_label.text = error_msg
		self.is_log_loaded = false

# ==============================================================================
# 3. SEARCH & AUTCOMPLETE LOGIC
# ==============================================================================
func _input(event):
	if not (event is InputEventKey and event.is_pressed()):
		return
	if event.keycode == KEY_F and event.is_command_or_control_pressed():
		get_viewport().set_input_as_handled()
		search_line_edit.grab_focus()
		return
	if search_line_edit.has_focus():
		if results_list.visible and (event.keycode == KEY_DOWN or event.keycode == KEY_UP):
			get_viewport().set_input_as_handled()
			_move_result_highlight(1 if event.keycode == KEY_DOWN else -1)
			return
		if event.keycode == KEY_ESCAPE:
			get_viewport().set_input_as_handled()
			_set_results_visible(false)
			search_line_edit.release_focus()
			return
		if event.key_label == KEY_SPACE or event.key_label == KEY_ENTER:
			get_viewport().set_input_as_handled()
			_select_first_result()
		return
	# Number keys switch tabs, unless you're typing somewhere
	var focus = get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit or event.is_command_or_control_pressed() or event.alt_pressed:
		return
	var tab = {KEY_1: "overview", KEY_2: "learnset", KEY_3: "trainers", KEY_4: "routes", KEY_5: "items"}.get(event.keycode, "")
	if not tab.is_empty():
		get_viewport().set_input_as_handled()
		_show_tab(tab)

func _move_result_highlight(step: int):
	var count = results_list.item_count
	if count == 0 or not results_list.is_item_selectable(0):
		return
	var current = results_list.get_selected_items()[0] if not results_list.get_selected_items().is_empty() else -1
	var next = clampi(current + step, 0, count - 1)
	results_list.select(next)
	results_list.ensure_current_is_visible()
# Function connected to the 'text_changed' signal of SearchLineEdit.
func _on_SearchLineEdit_text_changed():
	if is_log_loaded and is_instance_valid(search_line_edit):
		var current_text = search_line_edit.text
		if current_text == _last_selected_name:
			return # Our own text change after picking a result
		_last_selected_name = ""
		update_search_results(current_text)

# Performs the search and updates the ItemList with results.
func update_search_results(search_term: String):
	# CRITICAL: Check if the list node is valid before trying to use it
	if not is_instance_valid(results_list):
		printerr("FATAL: Cannot update search results because the results_list node is invalid!")
		return
		
	var results = search_pokemon(search_term)
	print("Search results found: %d for term '%s'" % [results.size(), search_term])
	
	results_list.clear() # Clear old results
	
	if results.is_empty() and (not search_term.strip_edges().is_empty() or _active_filter_count() > 0):
		# Add a visual indicator if no results are found (not clickable)
		var message = "No match for '%s'" % search_term.strip_edges()
		if _active_filter_count() > 0:
			message = "No Pokemon match these filters" if search_term.strip_edges().is_empty() else message + " with these filters"
		var idx = results_list.add_item(message)
		results_list.set_item_selectable(idx, false)
		results_list.set_item_custom_fg_color(idx, COLOR_DIM)
		
	# Add the results to the list, using the original display name
	for pname_key in results:
		# Retrieve the display name, defaulting to the key if not found (for safety)
		var display_name = randomized_pokedex.get(pname_key, {}).get("name_display", pname_key)
		var idx = results_list.add_item(display_name)
		match _tracker_by_pokemon.get(pname_key, ""):
			"caught": results_list.set_item_custom_fg_color(idx, COLOR_CAUGHT)
			"dead": results_list.set_item_custom_fg_color(idx, COLOR_DEAD)

	# Size the floating dropdown to its contents (capped), and show it while the user is searching.
	var rows = clampi(results_list.item_count, 1, RESULTS_MAX_ROWS)
	results_list.size.y = rows * RESULTS_ROW_HEIGHT + 10
	results_list.ensure_current_is_visible()
	_set_results_visible(not _suppress_results_popup and search_line_edit.has_focus() and is_log_loaded)

func _set_results_visible(show: bool):
	if is_instance_valid(results_list):
		results_list.visible = show and results_list.item_count > 0

# Searches the loaded Pokedex for names matching the search term.
func search_pokemon(search_term: String) -> Array:
	var results = []
	var term_lower = search_term.to_lower().strip_edges()
	
	if randomized_pokedex.is_empty():
		return []
		
	# --- Explicitly handle empty search term (working for initial load) ---
	for pname in randomized_pokedex.keys():
		if (term_lower.is_empty() or pname.to_lower().find(term_lower) != -1) and _passes_filters(pname):
			results.append(pname)
			
	results.sort()
	return results
	

# ==============================================================================
# 3b. SEARCH FILTERS (type, ability, learns move, BST, wild, fully evolved)
# ==============================================================================

const TYPE_NAMES = ["Normal", "Fighting", "Flying", "Poison", "Ground", "Rock", "Bug", "Ghost", "Steel",
	"Fire", "Water", "Grass", "Electric", "Psychic", "Ice", "Dragon", "Dark", "Fairy"]
const FILTER_PANEL_WIDTH = 390
const LEARN_METHODS = [["level", "LEVEL UP"], ["tm", "TM/HM"], ["tutor", "TUTOR"], ["egg", "EGG"]]

var filters = {}
var filter_popup: PopupPanel
var _filter_ui = {}
var _move_names = {}       # normalized -> display name, every move any Pokemon in this log can learn
var _learn_index = {}      # POKEMON KEY -> {"level": {normalized move: true}, "tm": ..., "tutor": ..., "egg": ...}
var _move_filter_resolved = "" # normalized name of the move the move filter resolved to
var _move_learners = {}    # normalized move -> [POKEMON KEY, ...] (any learn method)

func _default_filters() -> Dictionary:
	return {"type_a": "", "type_b": "", "ability": "", "move": "", "methods": ["level"],
		"bst_min": -1, "bst_max": -1, "wild": false, "final": false}

func _active_filter_count() -> int:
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

func _passes_filters(key: String) -> bool:
	if _active_filter_count() == 0:
		return true
	var p: Dictionary = randomized_pokedex[key]
	var types = [p.type1.to_upper(), p.type2.to_upper()]
	for type_key in ["type_a", "type_b"]:
		if not filters[type_key].is_empty() and not types.has(filters[type_key]):
			return false
	if filters.bst_min >= 0 and p.total < filters.bst_min:
		return false
	if filters.bst_max >= 0 and p.total > filters.bst_max:
		return false
	if filters.wild and wild_locations.get(key, []).is_empty():
		return false
	if filters.final and not evolutions.get(key, []).is_empty():
		return false
	if not filters.ability.is_empty():
		var wanted = _normalize_move_name(filters.ability)
		if not p.abilities.any(func(a): return _normalize_move_name(a.name).contains(wanted)):
			return false
	if not filters.move.is_empty():
		if _move_filter_resolved.is_empty():
			return false # Typed a move that nobody in this log learns
		var learned: Dictionary = _learn_index.get(key, {})
		var methods: Array = filters.methods if not filters.methods.is_empty() else LEARN_METHODS.map(func(m): return m[0])
		if not methods.any(func(m): return learned.get(m, {}).has(_move_filter_resolved)):
			return false
	return true

# Precomputes normalized move names per Pokemon so filtering stays instant while typing.
func _rebuild_filter_index():
	_move_names = {}
	_learn_index = {}
	_move_learners = {}
	for key in learnsets:
		var ls: Dictionary = learnsets[key]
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
				var norm = _normalize_move_name(move_name)
				moves_set[norm] = true
				if not _move_learners.has(norm):
					_move_learners[norm] = []
				if not _move_learners[norm].has(key):
					_move_learners[norm].append(key)
				if not _move_names.has(norm):
					_move_names[norm] = move_name
			index[method] = moves_set
		_learn_index[key] = index

# "thunderb" -> "thunderbolt"; exact names win, then the alphabetically first name starting with the text.
func _resolve_move(text: String) -> String:
	var norm = _normalize_move_name(text)
	if norm.is_empty():
		return ""
	if _move_names.has(norm):
		return norm
	var best = ""
	for candidate in _move_names:
		if candidate.begins_with(norm) and (best.is_empty() or _move_names[candidate] < _move_names[best]):
			best = candidate
	return best

func _build_filter_panel():
	filters = _default_filters()
	var filter_button: Button = $FilterButton
	filter_button.icon = _make_funnel_icon()

	filter_popup = PopupPanel.new()
	add_child(filter_popup)
	filter_popup.popup_hide.connect(_on_filter_popup_hide)
	var margin = MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 6)
	filter_popup.add_child(margin)
	var box = VBoxContainer.new()
	box.custom_minimum_size.x = FILTER_PANEL_WIDTH - 42 # minus panel + margin padding
	box.add_theme_constant_override("separation", 4)
	margin.add_child(box)

	var head = HBoxContainer.new()
	box.add_child(head)
	var title = Label.new()
	title.text = "FILTERS"
	title.theme_type_variation = &"HeaderLabel"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var clear = _filter_chip("CLEAR", false)
	clear.toggle_mode = false
	clear.pressed.connect(_clear_filters)
	head.add_child(clear)

	box.add_child(_filter_caption("TYPE"))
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
			_apply_filters())
		type_row.add_child(picker)
		_filter_ui[type_key] = picker

	box.add_child(_filter_caption("ABILITY"))
	var ability_edit = _filter_line_edit("Any ability")
	ability_edit.text_changed.connect(func(t):
		filters.ability = t.strip_edges()
		_apply_filters())
	box.add_child(ability_edit)
	_filter_ui.ability = ability_edit

	box.add_child(_filter_caption("LEARNS MOVE"))
	var move_edit = _filter_line_edit("Any move")
	move_edit.text_changed.connect(func(t):
		filters.move = t.strip_edges()
		_apply_filters())
	box.add_child(move_edit)
	_filter_ui.move = move_edit
	var move_hint = Label.new()
	move_hint.theme_type_variation = &"DimLabel"
	box.add_child(move_hint)
	_filter_ui.move_hint = move_hint
	var method_row = HBoxContainer.new()
	method_row.add_theme_constant_override("separation", 4)
	box.add_child(method_row)
	for method in LEARN_METHODS:
		var chip = _filter_chip(method[1], filters.methods.has(method[0]))
		chip.toggled.connect(func(on):
			if on and not filters.methods.has(method[0]):
				filters.methods.append(method[0])
			elif not on:
				filters.methods.erase(method[0])
			_apply_filters())
		method_row.add_child(chip)
		_filter_ui["method_" + method[0]] = chip

	box.add_child(_filter_caption("BASE STAT TOTAL"))
	var bst_row = HBoxContainer.new()
	box.add_child(bst_row)
	for bound in [["bst_min", "Min"], ["bst_max", "Max"]]:
		var edit = _filter_line_edit(bound[1])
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
			_apply_filters())
		bst_row.add_child(edit)
		_filter_ui[bound[0]] = edit
		if bound[0] == "bst_min":
			var to_label = Label.new()
			to_label.text = "to"
			to_label.theme_type_variation = &"DimLabel"
			to_label.add_theme_font_size_override("font_size", 32)
			bst_row.add_child(to_label)

	box.add_child(_filter_caption("OTHER"))
	var other_row = HBoxContainer.new()
	other_row.add_theme_constant_override("separation", 4)
	box.add_child(other_row)
	for flag in [["wild", "FOUND IN WILD"], ["final", "FULLY EVOLVED"]]:
		var chip = _filter_chip(flag[1], false)
		chip.toggled.connect(func(on):
			filters[flag[0]] = on
			_apply_filters())
		other_row.add_child(chip)
		_filter_ui[flag[0]] = chip

	var spacer = Control.new()
	spacer.custom_minimum_size.y = 4
	box.add_child(spacer)
	var count = Label.new()
	count.theme_type_variation = &"DimLabel"
	box.add_child(count)
	_filter_ui.count = count
	_apply_filters()

func _filter_caption(text: String) -> Label:
	var label = Label.new()
	label.text = text
	label.theme_type_variation = &"DimLabel"
	return label

func _filter_line_edit(placeholder: String) -> LineEdit:
	var edit = LineEdit.new()
	edit.placeholder_text = placeholder
	edit.clear_button_enabled = true
	edit.context_menu_enabled = false
	edit.emoji_menu_enabled = false
	edit.custom_minimum_size.y = 36
	return edit

func _filter_chip(text: String, pressed: bool) -> Button:
	var chip = Button.new()
	chip.text = text
	chip.theme_type_variation = &"FilterChip"
	chip.toggle_mode = true
	chip.focus_mode = Control.FOCUS_NONE
	chip.set_pressed_no_signal(pressed)
	return chip

# 11x10 pixel funnel, drawn at 2x to match the pixel font.
func _make_funnel_icon() -> Texture2D:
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

func _on_FilterButton_pressed():
	_set_results_visible(false)
	filter_popup.reset_size()
	var size = filter_popup.size
	var button_rect = $FilterButton.get_global_rect()
	var pos = Vector2i(int(button_rect.end.x) - size.x, int(button_rect.end.y) + 6)
	pos.x = maxi(pos.x, 8)
	filter_popup.popup(Rect2i(pos, size))

func _on_filter_popup_hide():
	# Show the filtered list right away
	if is_log_loaded:
		search_line_edit.call_deferred("grab_focus")

func _clear_filters():
	filters = _default_filters()
	for type_key in ["type_a", "type_b"]:
		_filter_ui[type_key].select(0)
	for key in ["ability", "move", "bst_min", "bst_max"]:
		_filter_ui[key].text = ""
	for method in LEARN_METHODS:
		_filter_ui["method_" + method[0]].set_pressed_no_signal(filters.methods.has(method[0]))
	for flag in ["wild", "final"]:
		_filter_ui[flag].set_pressed_no_signal(false)
	_apply_filters()

func _apply_filters():
	if filters.is_empty():
		return
	_move_filter_resolved = _resolve_move(filters.move)
	var dim = COLOR_DIM
	if filters.move.is_empty():
		_filter_ui.move_hint.text = "Type part of a move name"
	elif _move_filter_resolved.is_empty():
		_filter_ui.move_hint.text = "No Pokemon in this log learns '%s'" % filters.move
		dim = Color(0.85, 0.45, 0.4)
	else:
		_filter_ui.move_hint.text = "Move: %s" % _move_names[_move_filter_resolved]
		dim = COLOR_STAB
	_filter_ui.move_hint.add_theme_color_override("font_color", dim)

	var active = _active_filter_count()
	var matching = 0
	for key in randomized_pokedex:
		if _passes_filters(key):
			matching += 1
	if randomized_pokedex.is_empty():
		_filter_ui.count.text = "Load a log to filter Pokemon"
	else:
		_filter_ui.count.text = "%d of %d Pokemon match" % [matching, randomized_pokedex.size()] if active > 0 else "No filters set - showing all %d Pokemon" % randomized_pokedex.size()

	var filter_button: Button = $FilterButton
	for state in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color"]:
		if active > 0:
			filter_button.add_theme_color_override(state, COLOR_STAB)
		else:
			filter_button.remove_theme_color_override(state)
	_update_search_placeholder()

	_suppress_results_popup = not search_line_edit.has_focus()
	update_search_results(search_line_edit.text)
	_suppress_results_popup = false

func _update_search_placeholder():
	if not is_log_loaded:
		return
	var active = _active_filter_count()
	if active == 0:
		search_line_edit.placeholder_text = "Search Pokemon..."
	else:
		var count = 0
		for key in randomized_pokedex:
			if _passes_filters(key): count += 1
		search_line_edit.placeholder_text = "Search %d filtered..." % count

# ==============================================================================
# WINDOW SIZE
# ==============================================================================

# The layout is drawn at 600x800 and stretched (canvas_items keeps text sharp at any size).
# On high-DPI or small screens, open at a size that fits instead of a tiny/oversized window.
# The layout is designed at 600x800 and scales with the window (stretch mode canvas_items). With aspect
# "expand", a window that's wider or taller than 3:4 gets extra room instead of black bars: keep the
# layout centered in it and stretch the full-width backgrounds and divider lines to the edges.
const DESIGN_SIZE = Vector2(600, 800)

var _design_rects = {} # node -> its Rect2 in the 600x800 design, before stretching

func _fit_layout_to_window():
	var view = get_viewport().get_visible_rect().size
	var offset = Vector2(floorf(maxf(view.x - DESIGN_SIZE.x, 0) / 2), 0) # Centered side to side, pinned to the top
	var extra = maxf(view.y - DESIGN_SIZE.y, 0) # Taller than 3:4: the bottom panels get the room
	position = offset
	$Background.position = -offset
	$Background.size = view
	for bar in [$TopBar, $TopBarDivider, $TabDivider]:
		bar.position.x = -offset.x
		bar.size.x = view.x
	# Panels that reach the bottom grow; the move details under the learnset move down
	for node in [$PokePreviewScreen/EvolutionCard, $PokePreviewScreen/InfoLabel, $PokePreviewScreen/WildCard,
			$PokePreviewScreen/WildTree, $LearnsetScreen/LearnsetCard, $LearnsetScreen/LearnsetTree]:
		node.size.y = _design_rect(node).size.y + extra
	for node in [$LearnsetScreen/MoveDetailCard, $LearnsetScreen/MoveDetail]:
		node.position.y = _design_rect(node).position.y + extra
	for screen in [trainer_screen, route_screen, item_screen]:
		if screen:
			screen.fit_height(extra)

func _design_rect(node: Control) -> Rect2:
	if not _design_rects.has(node):
		_design_rects[node] = Rect2(node.position, node.size)
	return _design_rects[node]

func _fit_window_to_screen():
	DisplayServer.window_set_min_size(Vector2i(300, 400))
	if OS.has_feature("editor") or DisplayServer.get_name() == "headless":
		return # Leave the editor's run window alone
	var screen = DisplayServer.window_get_current_screen()
	var usable = DisplayServer.screen_get_usable_rect(screen)
	var base = Vector2(600, 800)
	var dpi_scale = clampf(DisplayServer.screen_get_dpi(screen) / 96.0, 1.0, 3.0)
	var scale = minf(dpi_scale, minf(usable.size.y * 0.9 / base.y, usable.size.x * 0.9 / base.x))
	if absf(scale - 1.0) < 0.05:
		return
	var size = Vector2i(base * scale)
	DisplayServer.window_set_size(size)
	DisplayServer.window_set_position(usable.position + (usable.size - size) / 2)

# Function connected to the 'item_selected' signal of the ResultsList (CRITICAL UPDATE)
func _on_SearchResultsList_item_selected(index: int):
	if index >= 0 and index < results_list.item_count and results_list.is_item_selectable(index):
		_show_pokemon(results_list.get_item_text(index))

# Shows a Pokemon by display name (works even when the search filters would hide it).
func _show_pokemon(selected_name: String):
	print("Selected Pokémon: " + selected_name)
	
	# 1. Update the search box and results (optional, but good UX)
	_suppress_results_popup = true # Setting the text re-runs the search; don't reopen the dropdown
	_last_selected_name = selected_name
	search_line_edit.text = selected_name
	update_search_results(selected_name)
	_suppress_results_popup = false
	_set_results_visible(false)
	
	# 2. Populate the public 'loaded_pokemon' variable with details
	loaded_pokemon = get_pokemon_details(selected_name)
	
	# 3. Load the sprite image (from the ROM when one is loaded, otherwise the online vanilla sprite)
	_show_pokemon_sprite()
		
	# 4. Update the UI with the new stats and info
	update_pokemon_ui(loaded_pokemon)
	update_learnset_ui(selected_name)
	update_info_panel(selected_name)

# --- NEW FUNCTION: The core logic to select the first item ---
func _select_first_result():
	# Ensure the list is valid and has at least one item
	if is_instance_valid(results_list) and results_list.item_count > 0 and results_list.is_item_selectable(0):
		# The row picked with the arrow keys, otherwise the first one
		var index_to_select = 0
		if results_list.visible and not results_list.get_selected_items().is_empty():
			index_to_select = results_list.get_selected_items()[0]
		
		# Manually set the selected item in the list for visual feedback
		results_list.select(index_to_select, true)
		
		# Now, manually trigger the selection logic using the existing signal handler
		_on_SearchResultsList_item_selected(index_to_select)
		
		# Return focus to the search bar 
		search_line_edit.grab_focus()

# --- Override input to handle Enter Key press in the TextEdit search bar ---
func _unhandled_input(event):
	# Check if the event is a key press, the key is pressed (not released), 
	# and the TextEdit node is currently focused.
	if is_instance_valid(search_line_edit) and search_line_edit.has_focus():
		if event is InputEventKey and event.pressed:
			# Check for Enter key (or Numpad Enter)
			if event.keycode == KEY_ENTER or event.keycode == KEY_KP_ENTER:
				# Consume the input event so TextEdit doesn't process it as a newline
				get_viewport().set_input_as_handled()
				
				# Perform the selection logic
				_select_first_result()
				return # Stop further processing
	pass

# --- FIX APPLIED HERE: Defer the select_all call ---
func _on_search_line_edit_focus_entered() -> void:
	# CRITICAL FIX: Use call_deferred to wait for the engine's internal focus logic 
	# to finish before applying the selection. This prevents the engine from clearing it.
	search_line_edit.call_deferred("select_all")
	_set_results_visible(is_log_loaded)

# --- Updates all UI labels, sets progress bar targets, and updates type textures ---
func update_pokemon_ui(data: Dictionary):
	if data.is_empty() or data.has("error"):
		# Clear UI if data is missing or invalid
		if is_instance_valid(name_label):
			var hint = "Search for a Pokemon" if is_log_loaded else "No log loaded"
			name_label.text = "[font_size=48][color=#%s]%s[/color][/font_size]" % [COLOR_DIM.to_html(false), hint]
		_set_ability_chips([])
		_update_vanilla_deltas("")
		if is_instance_valid(sprite): sprite.texture = null
		
		# Hide type sprites on clear
		if is_instance_valid(soloType): soloType.visible = false
		if is_instance_valid(dualType): dualType.visible = false
		if is_instance_valid(dualType2): dualType2.visible = false
		
		# Set all labels and targets to 0
		var stat_labels = [hplabel, atklabel, deflabel, spalabel, specialdefenselabel, speedlabel, bstlabel]
		for label in stat_labels:
			if is_instance_valid(label):
				label.text = "0"
				
		target_stats = { "hp": 0, "atk": 0, "def": 0, "spatk": 0, "spdef": 0, "spd": 0 }
		return
		
	# 1. Header (name + dex number) and abilities
	if is_instance_valid(name_label):
		var dex: int = randomized_pokedex.get(data.name.to_upper(), {}).get("dex", 0)
		name_label.text = "[font_size=48]%s[/font_size]  [color=#%s]#%03d[/color]" % [
			_bbcode_escape(data.name), COLOR_DIM.to_html(false), dex]
	
	_set_ability_chips(randomized_pokedex.get(data.name.to_upper(), {}).get("abilities", []))
	_update_vanilla_deltas(data.name.to_upper())
	
	# ==============================================================================
	# NEW: TYPE TEXTURE UPDATE LOGIC
	# ==============================================================================
	# Retrieve raw data from global dict to know if type2 actually exists
	var raw_data = randomized_pokedex.get(data.name.to_upper(), {})
	var t1: String = raw_data.get("type1", "")
	var t2: String = raw_data.get("type2", "")

	if is_instance_valid(soloType) and is_instance_valid(dualType) and is_instance_valid(dualType2):
		if t2.is_empty() or t1 == t2:
			# Single Type Layout
			soloType.texture = _get_type_texture(t1)
			soloType.visible = true
			dualType.visible = false
			dualType2.visible = false
		else:
			# Dual Type Layout
			dualType.texture = _get_type_texture(t1)
			dualType2.texture = _get_type_texture(t2)
			soloType.visible = false
			dualType.visible = true
			dualType2.visible = true
	# ==============================================================================
	
	# 2. Update Stat Labels
	if is_instance_valid(hplabel): hplabel.text = str(data.hp)
	if is_instance_valid(atklabel): atklabel.text = str(data.atk)
	if is_instance_valid(deflabel): deflabel.text = str(data.def)
	if is_instance_valid(spalabel): spalabel.text = str(data.spatk)
	if is_instance_valid(specialdefenselabel): specialdefenselabel.text = str(data.spdef)
	if is_instance_valid(speedlabel): speedlabel.text = str(data.spd)
	if is_instance_valid(bstlabel): bstlabel.text = str(data.total)
	
	# 3. Update Lerp Targets for Progress Bars
	target_stats = {
		"hp": data.hp,
		"atk": data.atk,
		"def": data.def,
		"spatk": data.spatk,
		"spdef": data.spdef,
		"spd": data.spd,
	}

# --- NEW HELPER FUNCTION: Maps type string to array texture ---
func _get_type_texture(type_name: String) -> Texture2D:
	# Ordered exactly as your textures are stored in pokemonTypeImages
	var type_order = [
		"NORMAL", "FIGHTING", "FLYING", "POISON", "GROUND", "ROCK", "BUG", "GHOST", "STEEL",
		"FIRE", "WATER", "GRASS", "ELECTRIC", "PSYCHIC", "ICE", "DRAGON", "DARK"
	]
	
	var index = type_order.find(type_name.to_upper())
	
	# Ensure index is found and fits inside your array size boundary
	if index != -1 and index < pokemonTypeImages.size():
		return pokemonTypeImages[index]
		
	return null

# Retrieves the full data for a specific Pokémon (Unchanged, returns all parsed stats).
func get_pokemon_details(pname: String) -> Dictionary:
	var pokemon_name = pname.to_upper()
	
	if not randomized_pokedex.has(pokemon_name):
		return {"error": "Pokémon not found."}
		
	var data = randomized_pokedex[pokemon_name]
	
	# Image URL construction
	# NOTE: We use the original 'name' (Bulbasaur) for the image lookup
	var image_name = pname.to_lower().replace(" ", "-").replace(".", "").replace("'", "")
	# Fix for Nidoran male/female - replace special characters
	image_name = image_name.replace("♂", "-m").replace("♀", "-f")
	var image_url = POKEMON_SPRITE_BASE_URL + image_name + ".png"

	# Format display strings
	var types_str = data.type1
	if not data.type2.is_empty():
		types_str += " / " + data.type2
		
	var stats_str = "HP: %d, Atk: %d, Def: %d, SpAtk: %d, SpDef: %d, Spd: %d (BST: %d)" % [
		data.hp, data.atk, data.def, data.spatk, data.spdef, data.spd, data.total
	]
	
	# Return the dictionary containing all processed data fields, ready for UI binding
	# Importantly, it returns the raw integer stats needed for the progress bars.
	return {
		"name": data.name_display,
		"types": types_str,
		"base_stats_summary": stats_str,
		"image_url": image_url,
		"ability": data.ability_str,
		"hp": data.hp,
		"atk": data.atk,
		"def": data.def,
		"spatk": data.spatk,
		"spdef": data.spdef,
		"spd": data.spd,
		"total": data.total,
	}

# ==============================================================================
# 4b. LEARNSET UI
# ==============================================================================

func _setup_learnset_tree():
	if not is_instance_valid(learnset_tree):
		printerr("ERROR: $LearnsetScreen/LearnsetTree is missing. Learnset tab disabled.")
		return
	learnset_tree.columns = LEARNSET_COLUMNS.size()
	learnset_tree.column_titles_visible = true
	learnset_tree.hide_root = true
	learnset_tree.select_mode = Tree.SELECT_ROW
	learnset_tree.auto_tooltip = false # No hover tooltips repeating the cell text; click a move for details instead
	learnset_tree.item_selected.connect(_on_learnset_item_selected)
	for i in LEARNSET_COLUMNS.size():
		var col = LEARNSET_COLUMNS[i]
		learnset_tree.set_column_title(i, col[0])
		learnset_tree.set_column_expand(i, col[2])
		learnset_tree.set_column_clip_content(i, col[2])
		if col[1] > 0:
			learnset_tree.set_column_custom_minimum_width(i, col[1])
	update_learnset_ui("")

# Fills the learnset Tree for one Pokémon: Level Up / Egg / TM-HM / Tutor sections.
func update_learnset_ui(pname: String):
	if not is_instance_valid(learnset_tree):
		return
	learnset_tree.clear()
	update_move_detail("")
	var root = learnset_tree.create_item()
	var key = pname.to_upper()

	if key.is_empty() or not randomized_pokedex.has(key):
		var hint = _add_learnset_header(root, "Search for a Pokemon to see its moves" if is_log_loaded else "Load a log to see learnsets")
		hint.set_custom_color(LearnCol.LV, COLOR_DIM)
		return

	var pokemon = randomized_pokedex[key]

	if not learnsets.has(key):
		_add_learnset_header(root, "No moveset data in this log")
		return

	var ls: Dictionary = learnsets[key]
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
		var header = _add_learnset_header(root, title)
		for row in rows:
			_add_learnset_move_row(header, row[0], row[1], stab_types)

	if root.get_first_child():
		learnset_tree.scroll_to_item(root.get_first_child())

func _add_learnset_header(parent: TreeItem, text: String) -> TreeItem:
	var item = learnset_tree.create_item(parent)
	item.set_text(LearnCol.LV, text)
	item.set_expand_right(LearnCol.LV, true) # Let the title run across the empty columns
	item.set_selectable(LearnCol.LV, false)
	for i in LEARNSET_COLUMNS.size():
		item.set_custom_bg_color(i, COLOR_HEADER_BG)
		item.set_selectable(i, false)
	return item

func _add_learnset_move_row(parent: TreeItem, lv_text: String, move_name: String, stab_types: Array):
	var item = learnset_tree.create_item(parent)
	var data: Dictionary = move_data.get(move_name.to_upper(), {})
	var move_type: String = data.get("type", "")
	var category: String = data.get("category", "")

	item.set_text(LearnCol.LV, lv_text)
	item.set_text_alignment(LearnCol.LV, HORIZONTAL_ALIGNMENT_CENTER)

	# Move name: gold when the move gets STAB from this Pokémon's (randomized) typing.
	item.set_text(LearnCol.MOVE, data.get("name", move_name))
	item.set_metadata(LearnCol.MOVE, move_name) # Read back when the row is clicked
	var is_stab = category != "STATUS" and not move_type.is_empty() and stab_types.has(move_type)
	if is_stab:
		item.set_custom_color(LearnCol.MOVE, COLOR_STAB)

	# Type: icon if we have one, text otherwise.
	var icon = _get_scaled_type_icon(move_type)
	if icon:
		item.set_icon(LearnCol.TYPE, icon)
	else:
		item.set_text(LearnCol.TYPE, move_type.substr(0, 4) if not move_type.is_empty() else "?")
	item.set_text_alignment(LearnCol.TYPE, HORIZONTAL_ALIGNMENT_CENTER)

	if data.is_empty():
		# Move missing from the log's Move Data section: show the name only.
		for col in [LearnCol.CAT, LearnCol.POW, LearnCol.ACC, LearnCol.PP]:
			item.set_text(col, "?")
			item.set_text_alignment(col, HORIZONTAL_ALIGNMENT_CENTER)
		return

	item.set_text(LearnCol.CAT, category.substr(0, 4))
	item.set_custom_color(LearnCol.CAT, CATEGORY_COLORS.get(category, COLOR_DIM))

	var power: int = data.power
	var acc: int = data.acc
	# Power 0 = status move, 1 = variable/fixed damage (Counter, Seismic Toss...). Accuracy 0 = never misses.
	item.set_text(LearnCol.POW, "--" if power == 0 else ("VAR" if power == 1 else str(power)))
	item.set_text(LearnCol.ACC, "--" if acc == 0 else str(acc))
	item.set_text(LearnCol.PP, str(data.pp))
	for col in [LearnCol.CAT, LearnCol.POW, LearnCol.ACC, LearnCol.PP]:
		item.set_text_alignment(col, HORIZONTAL_ALIGNMENT_CENTER)
	if power <= 1:
		item.set_custom_color(LearnCol.POW, COLOR_DIM)
	if acc == 0:
		item.set_custom_color(LearnCol.ACC, COLOR_DIM)

# --- Move details (shown under the learnset when a move row is clicked) ---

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
		_move_desc_by_name[_normalize_move_name(entry.get("name", ""))] = entry.get("desc", "")

# "Thunder Punch" / "ThunderPunch" / "thunder-punch" -> "thunderpunch"
func _normalize_move_name(move_name: String) -> String:
	return LogParser.normalize_name(move_name)

func _get_move_description(data: Dictionary, move_name: String) -> String:
	var id: int = data.get("id", 0)
	if id > 0 and move_descriptions.has(str(id)):
		return move_descriptions[str(id)].get("desc", "")
	# No move number (log without a Move Data section): fall back to the name, original name first.
	for candidate in [data.get("old_name", ""), move_name]:
		var key = _normalize_move_name(candidate)
		if not key.is_empty() and _move_desc_by_name.has(key):
			return _move_desc_by_name[key]
	return ""

func _on_learnset_item_selected():
	var item = learnset_tree.get_selected()
	if item == null:
		return
	var move_name = item.get_metadata(LearnCol.MOVE)
	if move_name is String:
		update_move_detail(move_name)

func update_move_detail(move_name: String):
	if not is_instance_valid(move_detail):
		return
	var dim = COLOR_DIM.to_html(false)
	move_detail.clear()
	if move_name.is_empty():
		move_detail.append_text("[color=#%s]Click a move to see what it does.[/color]" % dim)
		return

	var data: Dictionary = move_data.get(move_name.to_upper(), {})
	var shown_name: String = data.get("name", move_name)

	# Line 1: name (+ original name if the randomizer renamed it)
	move_detail.append_text("[font_size=32]%s[/font_size]" % _bbcode_escape(shown_name))
	var old_name: String = data.get("old_name", "")
	if not old_name.is_empty() and old_name.to_upper() != shown_name.to_upper():
		move_detail.append_text("  [color=#%s](was %s)[/color]" % [dim, _bbcode_escape(old_name)])
	move_detail.append_text("\n")

	# Line 2: type icon, category, and the log's (randomized) numbers
	if not data.is_empty():
		var icon = _get_scaled_type_icon(data.type)
		if icon:
			move_detail.add_image(icon)
			move_detail.append_text(" ")
		else:
			move_detail.append_text("%s " % data.type)
		var category: String = data.category
		var cat_color = CATEGORY_COLORS.get(category, COLOR_DIM).to_html(false)
		var power: int = data.power
		var power_text = "--" if power == 0 else ("Varies" if power == 1 else str(power))
		var acc_text = "Never misses" if data.acc == 0 else "%d%%" % data.acc
		move_detail.append_text("[color=#%s]%s[/color]   Power %s   Acc %s   PP %d\n" % [
			cat_color, category.capitalize(), power_text, acc_text, data.pp])

	# Line 3: effect description
	var desc = _get_move_description(data, move_name)
	if desc.is_empty():
		move_detail.append_text("[color=#%s]No description available.[/color]" % dim)
	else:
		move_detail.append_text(_bbcode_escape(desc))
	_write_move_sources(move_name, dim)

func _bbcode_escape(text: String) -> String:
	return text.replace("[", "[lb]")

# --- Abilities: clickable chips + a popover with the effect ---

func _load_ability_descriptions():
	var file = FileAccess.open(ABILITY_DESCRIPTIONS_PATH, FileAccess.READ)
	if not file:
		printerr("WARNING: %s not found. Ability descriptions disabled." % ABILITY_DESCRIPTIONS_PATH)
		return
	var parsed = JSON.parse_string(file.get_as_text())
	if parsed is Dictionary:
		ability_descriptions = parsed

func _set_ability_chips(abilities: Array):
	if not is_instance_valid(ability_list):
		return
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
	if not is_instance_valid(ability_popup):
		return
	var entry: Dictionary = ability_descriptions.get(_normalize_move_name(ability_name), {})
	var desc: String = entry.get("desc", "")
	var gold = COLOR_STAB.to_html(false)
	var dim = COLOR_DIM.to_html(false)
	var text = "[color=#%s]%s[/color]" % [gold, _bbcode_escape(ability_name)]
	if hidden:
		text += "  [color=#%s]Hidden ability[/color]" % dim
	text += "
" + (_bbcode_escape(desc) if not desc.is_empty() else "[color=#%s]No description available.[/color]" % dim)
	ability_popup_text.text = text

	# Size to the text, open just under the chip, and keep it inside the 600px window.
	var width = 380
	ability_popup_text.size.x = width - 24
	var height = int(ability_popup_text.get_content_height()) + 16
	var pos = Vector2i(chip.get_global_rect().position + Vector2(0, chip.size.y + 6))
	pos.x = clampi(pos.x, 8, get_viewport_rect().size.x - width - 8)
	ability_popup.popup(Rect2i(pos, Vector2i(width, height)))

# ==============================================================================
# 4c. PREVIEW BOTTOM PANEL (Evolutions + Held Items, Wild Locations)
# ==============================================================================

func _setup_wild_tree():
	if not is_instance_valid(wild_tree):
		printerr("ERROR: $PokePreviewScreen/WildTree is missing. Wild locations disabled.")
		return
	wild_tree.columns = 2
	wild_tree.hide_root = true
	wild_tree.select_mode = Tree.SELECT_ROW
	wild_tree.set_column_expand(0, true)
	wild_tree.set_column_clip_content(0, true)
	wild_tree.set_column_expand(1, false)
	wild_tree.set_column_custom_minimum_width(1, 96)
	update_info_panel("")

func update_info_panel(pname: String):
	var key = pname.to_upper()
	var has_pokemon = not key.is_empty() and randomized_pokedex.has(key)
	var gold = COLOR_STAB.to_html(false)
	var dim = COLOR_DIM.to_html(false)

	# --- Left: encounter status, evolutions, type matchups, held items ---
	if is_instance_valid(info_label):
		info_label.clear()
		if has_pokemon:
			_write_info_panel(key, gold, dim)

	# --- Right: wild locations ---
	if not is_instance_valid(wild_tree):
		return
	wild_tree.clear()
	var root = wild_tree.create_item()
	var locations: Array = wild_locations.get(key, []) if has_pokemon else []
	if is_instance_valid(wild_title):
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
		item.set_custom_color(1, COLOR_STAB)

# The log only records evolution methods the randomizer changed (e.g. trade -> level 37).
func _evolution_method_bbcode(from_name: String, to_name: String, dim: String) -> String:
	var method = evolution_methods.get("%s>%s" % [from_name.to_upper(), to_name.to_upper()], "")
	if method.is_empty():
		return ""
	return "[color=#%s]  %s[/color]\n" % [dim, method]

# Type icons are 32x12; Tree can't upscale icons, so make crisp 2x copies once.
func _get_scaled_type_icon(type_name: String) -> Texture2D:
	if type_name.is_empty():
		return null
	if _scaled_type_icons.has(type_name):
		return _scaled_type_icons[type_name]
	var scaled: Texture2D = null
	var base = _get_type_texture(type_name)
	if base:
		var image = base.get_image()
		if image:
			image = image.duplicate()
			if image.is_compressed():
				image.decompress()
			image.resize(image.get_width() * 2, image.get_height() * 2, Image.INTERPOLATE_NEAREST)
			scaled = ImageTexture.create_from_image(image)
	_scaled_type_icons[type_name] = scaled
	return scaled

# ==============================================================================
# 5. IMAGE LOADING LOGIC
# ==============================================================================

# Initiates an asynchronous request to download the image.
func load_pokemon_sprite(url: String):
	if not is_instance_valid(image_loader):
		printerr("Error: Cannot load image. HTTPRequest node 'HTTPRequest' is invalid.")
		return
	
	# Clear previous request and set timeout
	image_loader.cancel_request()
	image_loader.set_timeout(10) # 10 seconds timeout
	
	print("Requesting image from URL: %s" % url)
	
	var error = image_loader.request(url)
	if error != OK:
		printerr("Error starting HTTP request: %s" % error_string(error))
		if is_instance_valid(sprite):
			sprite.texture = null # Clear on request failure

# Callback function called when the HTTP request finishes.
func _on_http_request_completed(result, response_code, _headers, body):
	if not is_instance_valid(sprite):
		printerr("Sprite2D node is invalid. Cannot set texture.")
		return
		
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		printerr("Image request failed. Result: %s, Code: %d. Note: Sprite URL might be wrong for specific Pokémon (e.g., forms/gender)." % [result, response_code])
		sprite.texture = null # Clear the sprite on network failure
		return

	# Attempt to load the image from the binary body data
	# Pick the decoder from the file signature instead of trying JPG first (which logged an error for every PNG).
	var image = Image.new()
	var is_png = body.size() >= 4 and body[0] == 0x89 and body[1] == 0x50 and body[2] == 0x4E and body[3] == 0x47
	var error = image.load_png_from_buffer(body) if is_png else image.load_jpg_from_buffer(body)
	
	if error == OK:
		var texture = ImageTexture.create_from_image(image)
		sprite.texture = texture
		print("Successfully loaded and displayed sprite.")
	else:
		printerr("Error loading image from buffer: %s" % error_string(error))
		sprite.texture = null # Clear on image decoding failure

# ==============================================================================
# 5b. ROM SPRITES (optional)
# ==============================================================================

func _on_RomButton_pressed():
	rom_dialog.popup_centered()

func _on_rom_file_selected(path: String):
	if current_run >= 0:
		runs[current_run].rom = path # Remember it for when we switch back to this run
		runs[current_run].manual_rom = true
		_refresh_run_picker()
	_load_rom(path)

func _load_rom(path: String):
	file_path_label.text = "Reading ROM: " + path.get_file()
	if rom_sprites.load_rom(path):
		_rom_summary = "ROM: %s" % rom_sprites.game_name
	else:
		_rom_summary = rom_sprites.error
		rom_sprites = RomSprites.new() # Drop a half-loaded ROM
	shiny_button.visible = rom_sprites.is_loaded()
	if not rom_sprites.is_loaded():
		shiny_button.set_pressed_no_signal(false)
	_update_status_line()
	_show_pokemon_sprite()
	if item_screen:
		item_screen.refresh() # Field items come from the ROM

func _clear_rom():
	rom_sprites = RomSprites.new()
	_rom_summary = ""
	shiny_button.visible = false
	shiny_button.set_pressed_no_signal(false)
	if item_screen:
		item_screen.refresh()

# --- Run picker ---------------------------------------------------------------

func _get_app_folder() -> String:
	if OS.has_feature("editor"):
		return ProjectSettings.globalize_path("res://") # Running from the editor: the project folder
	return OS.get_executable_path().get_base_dir()

# Collects the randomizer logs next to the app (newest first), keeping runs loaded by hand.
func _scan_app_folder():
	var folder = _get_app_folder()
	var found = []
	for file_name in DirAccess.get_files_at(folder):
		if not file_name.to_lower().ends_with(".log"):
			continue
		var path = folder.path_join(file_name)
		if _is_randomizer_log(path):
			found.append(path)
	found.sort_custom(func(a, b): return FileAccess.get_modified_time(a) > FileAccess.get_modified_time(b))

	var current_log = runs[current_run].log if current_run >= 0 else ""
	var new_runs = []
	for path in found:
		var old = _find_run(path)
		# Keep a ROM the player picked by hand for this run; otherwise look for one next to the log
		var rom = runs[old].rom if old != -1 and runs[old].manual_rom else _find_rom_for_log(path)
		new_runs.append({"log": path, "rom": rom, "manual": false, "manual_rom": old != -1 and runs[old].manual_rom})
	for run in runs:
		if run.manual and not found.has(run.log):
			new_runs.append(run)
	runs = new_runs
	current_run = _find_run(current_log) if not current_log.is_empty() else -1
	_refresh_run_picker()

func _is_randomizer_log(path: String) -> bool:
	var f = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	var head = f.get_buffer(8192).get_string_from_ascii()
	return head.contains("Randomizer") or head.contains("{PKST}")

# "Attempt 1.nds.log" -> "Attempt 1.nds", "Attempt 1.log" -> "Attempt 1.nds"
func _find_rom_for_log(log_path: String) -> String:
	var base = log_path.get_basename()
	for candidate in [base, base + ".nds"]:
		if candidate.to_lower().ends_with(".nds") and FileAccess.file_exists(candidate):
			return candidate
	return ""

func _find_run(log_path: String) -> int:
	var wanted = log_path.replace("\\", "/").simplify_path().to_lower()
	for i in runs.size():
		if runs[i].log.replace("\\", "/").simplify_path().to_lower() == wanted:
			return i
	return -1

func _run_label(run: Dictionary) -> String:
	var name = run.log.get_file().get_basename()
	if name.to_lower().ends_with(".nds"):
		name = name.get_basename()
	return "%s   %s" % [name, "(log + ROM)" if not run.rom.is_empty() else "(log only)"]

func _refresh_run_picker():
	file_path_label.clear()
	for run in runs:
		file_path_label.add_item(_run_label(run))
	if current_run >= 0:
		file_path_label.select(current_run)
	_update_status_line() # select() replaces the button text, so put the status back

func _on_run_selected(index: int):
	if index == current_run:
		_update_status_line()
		return
	_select_run(index)

# Loads a run's log (and ROM, if it has one), keeping the same Pokemon on screen when it exists in both.
func _select_run(index: int):
	if index < 0 or index >= runs.size():
		return
	var keep_name = loaded_pokemon.get("name", "") if not loaded_pokemon.has("error") else ""
	current_run = index
	_refresh_run_picker()
	var run = runs[index]
	read_log_file(run.log)
	if run.rom.is_empty():
		_clear_rom()
		_update_status_line()
	else:
		_load_rom(run.rom)
	if not keep_name.is_empty() and randomized_pokedex.has(keep_name.to_upper()):
		_select_pokemon_by_name(keep_name)
	elif is_log_loaded and not _starting_up:
		# Nothing on screen to show the switch, so jump straight to searching the new run
		search_line_edit.call_deferred("grab_focus")
	_flash_status_line()

var _status_tween: Tween
func _flash_status_line():
	if _status_tween: _status_tween.kill()
	file_path_label.modulate = Color(1.6, 1.4, 0.6) # gold tint over the dim text
	_status_tween = create_tween()
	_status_tween.tween_property(file_path_label, "modulate", Color.WHITE, 1.2).set_delay(0.3)

func _select_pokemon_by_name(pname: String):
	var key = pname.to_upper()
	if randomized_pokedex.has(key):
		_show_pokemon(randomized_pokedex[key].name_display)

func _on_ShinyButton_toggled(_pressed: bool):
	_show_pokemon_sprite()

func _update_status_line():
	var parts = []
	parts.append(_loaded_log_summary if not _loaded_log_summary.is_empty() else "No log loaded. Click LOAD LOG, or put randomizer logs next to the app.")
	if not _rom_summary.is_empty():
		parts.append(_rom_summary)
	file_path_label.text = "  -  ".join(parts)

func _show_pokemon_sprite():
	if loaded_pokemon.is_empty() or loaded_pokemon.has("error"):
		return
	var entry = randomized_pokedex.get(loaded_pokemon.name.to_upper(), {})
	if rom_sprites.is_loaded():
		var texture = rom_sprites.get_sprite(entry.get("dex", 0), entry.get("form", 0), shiny_button.button_pressed)
		if texture != null:
			image_loader.cancel_request() # Don't let a pending online sprite overwrite the ROM one
			sprite.texture = texture
			return
	if loaded_pokemon.has("image_url") and not loaded_pokemon.image_url.is_empty():
		load_pokemon_sprite(loaded_pokemon.image_url)

func _on_learnset_button_pressed() -> void:
	_show_tab("learnset")

func _on_preview_button_pressed() -> void:
	_show_tab("overview")

func _on_trainers_button_pressed() -> void:
	_show_tab("trainers")

func _on_routes_button_pressed() -> void:
	_show_tab("routes")

func _on_items_button_pressed() -> void:
	_show_tab("items")

func _show_tab(tab: String):
	current_tab = tab
	$PokePreviewScreen.visible = tab == "overview"
	$LearnsetScreen.visible = tab == "learnset"
	trainer_screen.visible = tab == "trainers"
	route_screen.visible = tab == "routes"
	item_screen.visible = tab == "items"
	var buttons = {"overview": $PreviewButton, "learnset": $LearnsetButton, "trainers": $TrainersButton,
		"routes": $RoutesButton, "items": $ItemsButton}
	for key in buttons:
		buttons[key].set_pressed_no_signal(key == tab) # Keep the tab highlight in sync when called from code

# ==============================================================================
# 6. EXTRA TABS, TYPE MATCHUPS, VANILLA COMPARISON, MOVE SOURCES
# ==============================================================================

func _build_extra_screens():
	trainer_screen = TrainerScreen.new()
	trainer_screen.visible = false
	add_child(trainer_screen)
	move_child(trainer_screen, $LearnsetScreen.get_index() + 1) # Below the search dropdown and popups
	trainer_screen.setup(self)
	route_screen = RouteScreen.new()
	route_screen.visible = false
	add_child(route_screen)
	move_child(route_screen, trainer_screen.get_index() + 1)
	route_screen.setup(self)
	item_screen = ItemScreen.new()
	item_screen.visible = false
	add_child(item_screen)
	move_child(item_screen, route_screen.get_index() + 1)
	item_screen.setup(self)
	trainer_screen.refresh()
	route_screen.refresh()
	item_screen.refresh()

func _parse_extra_sections(content: String):
	trainers = LogParser.parse_trainers(content)
	level_caps = LogParser.parse_level_caps(content)
	starters = LogParser.parse_starters(content)
	statics = LogParser.parse_statics(content)
	trades = LogParser.parse_trades(content)
	tm_moves = LogParser.parse_tm_moves(content)
	shop_items = LogParser.parse_shops(content)
	version_group = LogParser.get_version_group(content)
	generation = TypeChart.generation_from_version_group(version_group)
	_tm_by_move = {}
	for tm in tm_moves:
		_tm_by_move[_normalize_move_name(tm_moves[tm])] = tm

# Opens a Pokemon (from a trainer team, route, evolution or "learned by" link) on the Overview tab.
func open_pokemon(pname: String):
	var key = pname.to_upper()
	if not randomized_pokedex.has(key):
		return
	_select_pokemon_by_name(randomized_pokedex[key].name_display)
	_set_results_visible(false)
	_show_tab("overview")

func _on_meta_clicked(meta):
	var link = str(meta)
	if link.begins_with("pokemon:"):
		open_pokemon(link.substr(8))
	elif link.begins_with("filter:"):
		_set_move_filter(link.substr(7))

# "Show every Pokemon that learns this" -> move filter (all learn methods) + open the search list.
func _set_move_filter(move_name: String):
	_filter_ui.move.text = move_name
	filters.move = move_name
	filters.methods = LEARN_METHODS.map(func(m): return m[0])
	for method in LEARN_METHODS:
		_filter_ui["method_" + method[0]].set_pressed_no_signal(true)
	_apply_filters()
	_suppress_results_popup = true
	search_line_edit.text = ""
	_last_selected_name = ""
	_suppress_results_popup = false
	search_line_edit.grab_focus()
	update_search_results("")

# --- Overview: left info panel ---

func _write_info_panel(key: String, gold: String, dim: String):
	var pokemon: Dictionary = randomized_pokedex[key]
	var display_name: String = pokemon.name_display

	# Encounter tracker status
	for area_id in tracker:
		var record: Dictionary = tracker[area_id]
		if record.get("pokemon", "").to_upper() == key:
			var where = area_id.split(":", true, 1)[-1] if area_id.begins_with("wild:") else area_id.split(":")[0].capitalize()
			if record.status == "caught":
				info_label.append_text("[color=#%s]CAUGHT[/color] [color=#%s]%s[/color]\n\n" % [COLOR_CAUGHT.to_html(false), dim, _bbcode_escape(where)])
			elif record.status == "dead":
				info_label.append_text("[color=#%s]DIED[/color] [color=#%s]%s[/color]\n\n" % [COLOR_DEAD.to_html(false), dim, _bbcode_escape(where)])
			break

	info_label.append_text("[color=#%s][font_size=32]EVOLUTION[/font_size][/color]\n" % gold)
	var froms: Array = evolves_from.get(key, [])
	var intos: Array = evolutions.get(key, [])
	if froms.is_empty() and intos.is_empty():
		info_label.append_text("[color=#%s]Does not evolve[/color]\n" % dim)
	for from_name in froms:
		info_label.append_text("From: %s\n" % _pokemon_link(from_name))
		info_label.append_text(_evolution_method_bbcode(from_name, display_name, dim))
	for into_name in intos:
		info_label.append_text("Into: %s\n" % _pokemon_link(into_name))
		info_label.append_text(_evolution_method_bbcode(display_name, into_name, dim))

	# Type matchups for the (randomized) typing
	info_label.append_text("\n[color=#%s][font_size=32]TYPE MATCHUPS[/font_size][/color]\n" % gold)
	var matchups = TypeChart.defensive_matchups([pokemon.type1.to_upper(), pokemon.type2.to_upper()], generation)
	var groups = [[4.0, "4x"], [2.0, "2x"], [0.5, "1/2"], [0.25, "1/4"], [0.0, "0x"]]
	for group in groups:
		var types = matchups.keys().filter(func(t): return is_equal_approx(matchups[t], group[0]))
		if types.is_empty():
			continue
		var color = COLOR_DOWN if group[0] > 1.0 else (COLOR_UP if group[0] < 1.0 else COLOR_DIM)
		info_label.append_text("[color=#%s]%s[/color] " % [color.to_html(false), group[1]])
		for t in types:
			var icon = _get_scaled_type_icon(t)
			if icon:
				info_label.add_image(icon)
				info_label.append_text(" ")
			else:
				info_label.append_text("%s " % t.capitalize())
		info_label.append_text("\n")
	for ability in pokemon.abilities:
		var note = TypeChart.ability_note(ability.name, generation)
		if not note.is_empty():
			info_label.append_text("[color=#%s]%s: %s[/color]\n" % [dim, _bbcode_escape(ability.name), note])

	info_label.append_text("\n[color=#%s][font_size=32]HELD ITEMS[/font_size][/color]\n" % gold)
	var items: Array = pokemon.get("held_items", [])
	if items.is_empty():
		info_label.append_text("[color=#%s]None[/color]\n" % dim)
	for item in items:
		info_label.append_text("%s\n" % _bbcode_escape(item))

func _pokemon_link(pname: String) -> String:
	return "[url=pokemon:%s]%s[/url]" % [pname, _bbcode_escape(pname)]

# --- Learnset: where a move comes from + who else learns it ---

func _write_move_sources(move_name: String, dim: String):
	var norm = _normalize_move_name(move_name)
	var tm: String = _tm_by_move.get(norm, "")
	if not tm.is_empty():
		move_detail.append_text("\n[color=#%s]%s[/color]" % [COLOR_STAB.to_html(false), tm])
		for item_name in shop_items:
			if item_name.begins_with(tm + " ") or item_name == tm:
				move_detail.append_text("[color=#%s]  -  sold at %s[/color]" % [dim, _bbcode_escape(", ".join(shop_items[item_name]))])
				break
	var learners: Array = _move_learners.get(norm, [])
	if learners.is_empty():
		return
	var names = learners.map(func(k): return randomized_pokedex.get(k, {}).get("name_display", k))
	names.sort()
	move_detail.append_text("\n\n[color=#%s]LEARNED BY %d:[/color] " % [dim, names.size()])
	move_detail.append_text(", ".join(names.map(func(n): return _pokemon_link(n))))
	move_detail.append_text("\n[url=filter:%s]Filter search by this move[/url]" % move_name)

# --- Overview: changes vs. the original game ---

func _build_vanilla_labels():
	var bars = [hpbar, atkbar, defbar, spabar, specialdefensebar, speedbar]
	for bar in bars:
		bar.size.x -= 44 # Make room for the +/- column
		var label = Label.new()
		label.theme_type_variation = &"DimLabel"
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.position = Vector2(bar.position.x + bar.size.x + 4, bar.position.y - 8)
		label.size = Vector2(40, 28)
		bar.get_parent().add_child(label)
		_stat_delta_labels.append(label)
	_bst_delta_label = Label.new()
	_bst_delta_label.theme_type_variation = &"DimLabel"
	_bst_delta_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_bst_delta_label.position = Vector2(bstlabel.position.x + bstlabel.size.x + 8, bstlabel.position.y)
	_bst_delta_label.size = Vector2(200, bstlabel.size.y)
	bstlabel.get_parent().add_child(_bst_delta_label)
	_was_types_label = Label.new()
	_was_types_label.theme_type_variation = &"DimLabel"
	_was_types_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_was_types_label.position = Vector2(380, 124)
	_was_types_label.size = Vector2(208, 14)
	add_child(_was_types_label)
	$PokePreviewScreen/AbilityCaption.size.x = 574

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
func _get_vanilla_entry(key: String) -> Dictionary:
	if not randomized_pokedex.has(key):
		return {}
	var entry: Dictionary = _get_vanilla_stats().get(str(_parser.get_pokeapi_id(key)), {})
	if entry.is_empty():
		return {}
	var past: Dictionary = entry.get("p", {}).get(str(generation), {})
	return {"s": past.get("s", entry.s), "t": past.get("t", entry.t), "a": past.get("a", entry.a)}

func _update_vanilla_deltas(key: String):
	var caption: Label = $PokePreviewScreen/AbilityCaption
	caption.text = "ABILITIES  -  CLICK FOR DETAILS"
	_was_types_label.text = ""
	_bst_delta_label.text = ""
	for label in _stat_delta_labels:
		label.text = ""
	var vanilla = _get_vanilla_entry(key)
	if vanilla.is_empty():
		return
	var p: Dictionary = randomized_pokedex[key]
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
			if not new_abilities.any(func(n): return _normalize_move_name(n) == _normalize_move_name(a)):
				same = false
		if not same and not old_abilities.is_empty():
			caption.text = "ABILITIES  -  CLICK FOR DETAILS  -  WAS " + " / ".join(old_abilities).to_upper()

func _set_delta(label: Label, delta: int, long_form: bool = false):
	if delta == 0:
		label.text = ""
		return
	label.text = ("+%d" % delta if delta > 0 else str(delta)) + (" vs original" if long_form else "")
	label.add_theme_color_override("font_color", COLOR_UP if delta > 0 else COLOR_DOWN)

# ==============================================================================
# 7. ENCOUNTER TRACKER (saved per run)
# ==============================================================================

func _load_tracker(log_path: String, content: String):
	var seed_match = RegEx.create_from_string("Random seed:\\s*(\\d+)").search(content)
	var seed = seed_match.get_string(1) if seed_match else "noseed"
	_tracker_path = "user://tracker/%s_%s.json" % [log_path.get_file().get_basename().validate_filename(), seed]
	tracker = {}
	if FileAccess.file_exists(_tracker_path):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(_tracker_path))
		if parsed is Dictionary:
			tracker = parsed
	_rebuild_tracker_index()

func save_tracker():
	_rebuild_tracker_index()
	if _tracker_path.is_empty():
		return
	DirAccess.make_dir_recursive_absolute("user://tracker")
	var file = FileAccess.open(_tracker_path, FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(tracker, "\t"))
	# Caught/dead colors in search + the Overview status line
	_suppress_results_popup = not search_line_edit.has_focus()
	update_search_results(search_line_edit.text)
	_suppress_results_popup = false
	if not loaded_pokemon.is_empty() and not loaded_pokemon.has("error"):
		update_info_panel(loaded_pokemon.name)

func _rebuild_tracker_index():
	_tracker_by_pokemon = {}
	for area_id in tracker:
		var record: Dictionary = tracker[area_id]
		if not record.get("pokemon", "").is_empty():
			_tracker_by_pokemon[record.pokemon.to_upper()] = record.status

# ==============================================================================
# 8. REMEMBER THE LAST SESSION
# ==============================================================================

func _load_settings():
	_settings.load(SETTINGS_PATH) # Missing file = defaults

func _save_settings():
	_settings.set_value("session", "last_log", runs[current_run].log if current_run >= 0 else "")
	_settings.set_value("session", "saved_at", Time.get_unix_time_from_system())
	_settings.set_value("session", "pokemon", loaded_pokemon.get("name", "") if not loaded_pokemon.has("error") else "")
	_settings.set_value("session", "tab", current_tab)
	_settings.set_value("session", "filters", filters)
	_settings.set_value("session", "shiny", shiny_button.button_pressed)
	# Logs loaded from elsewhere, and ROMs picked by hand
	var manual = []
	for run in runs:
		if run.manual or run.get("manual_rom", false):
			manual.append({"log": run.log, "rom": run.rom, "manual": run.manual, "manual_rom": run.get("manual_rom", false)})
	_settings.set_value("session", "runs", manual)
	if not OS.has_feature("editor") and DisplayServer.get_name() != "headless":
		var mode = DisplayServer.window_get_mode()
		_settings.set_value("window", "maximized", mode == DisplayServer.WINDOW_MODE_MAXIMIZED)
		if mode == DisplayServer.WINDOW_MODE_WINDOWED:
			_settings.set_value("window", "size", DisplayServer.window_get_size())
			_settings.set_value("window", "position", DisplayServer.window_get_position())
	_settings.save(SETTINGS_PATH)

func _notification(what):
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_save_settings()

# Returns true when a saved window size was applied.
func _restore_window() -> bool:
	DisplayServer.window_set_min_size(Vector2i(300, 400))
	if OS.has_feature("editor") or DisplayServer.get_name() == "headless" or not _settings.has_section_key("window", "size"):
		return false
	var size: Vector2i = _settings.get_value("window", "size")
	var pos: Vector2i = _settings.get_value("window", "position", Vector2i(-1, -1))
	var on_screen = false
	for screen in DisplayServer.get_screen_count():
		if Rect2i(DisplayServer.screen_get_usable_rect(screen)).has_point(pos + Vector2i(40, 20)):
			on_screen = true
	DisplayServer.window_set_size(size)
	if on_screen:
		DisplayServer.window_set_position(pos)
	else:
		var usable = DisplayServer.screen_get_usable_rect(DisplayServer.window_get_current_screen())
		DisplayServer.window_set_position(usable.position + (usable.size - size) / 2)
	if _settings.get_value("window", "maximized", false):
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_MAXIMIZED)
	return true

func _restore_session():
	for saved in _settings.get_value("session", "runs", []):
		if saved is Dictionary and FileAccess.file_exists(saved.get("log", "")):
			runs.append({"log": saved.log, "rom": saved.get("rom", ""), "manual": saved.get("manual", true), "manual_rom": saved.get("manual_rom", false)})
	_scan_app_folder()
	if runs.is_empty():
		return
	# The run you had open, unless a newer randomizer log has appeared next to the app since then
	var index = _find_run(_settings.get_value("session", "last_log", ""))
	var saved_at: float = _settings.get_value("session", "saved_at", 0.0)
	if index == -1 or (not runs[0].manual and index != 0 and FileAccess.get_modified_time(runs[0].log) > saved_at):
		index = 0
	_select_run(index)
	var saved_filters = _settings.get_value("session", "filters", {})
	if saved_filters is Dictionary and not saved_filters.is_empty():
		_set_filters(saved_filters)
	if _settings.get_value("session", "shiny", false) and rom_sprites.is_loaded():
		shiny_button.button_pressed = true
	var pname: String = _settings.get_value("session", "pokemon", "")
	if not pname.is_empty() and randomized_pokedex.has(pname.to_upper()):
		_select_pokemon_by_name(pname)
		_set_results_visible(false)
	_show_tab(_settings.get_value("session", "tab", "overview"))

func _set_filters(saved: Dictionary):
	var merged = _default_filters()
	for key in saved:
		if merged.has(key):
			merged[key] = saved[key]
	filters = merged
	for type_key in ["type_a", "type_b"]:
		var index = TYPE_NAMES.map(func(t): return t.to_upper()).find(filters[type_key])
		_filter_ui[type_key].select(index + 1)
	_filter_ui.ability.text = filters.ability
	_filter_ui.move.text = filters.move
	_filter_ui.bst_min.text = str(int(filters.bst_min)) if filters.bst_min >= 0 else ""
	_filter_ui.bst_max.text = str(int(filters.bst_max)) if filters.bst_max >= 0 else ""
	filters.bst_min = int(filters.bst_min)
	filters.bst_max = int(filters.bst_max)
	for method in LEARN_METHODS:
		_filter_ui["method_" + method[0]].set_pressed_no_signal(filters.methods.has(method[0]))
	for flag in ["wild", "final"]:
		_filter_ui[flag].set_pressed_no_signal(filters[flag])
	_apply_filters()
