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
var tutor_moves = [] # Move per tutor slot, in tutor table order (see tutor_locations.json)
var generation = 4  # Of the loaded log's game (type chart rules)
var tm_by_move = {} # normalized move -> "TM01"

# Encounter tracker for the loaded run: area id -> {status: caught/dead/missed, pokemon}
var tracker = {}
var _tracker_path = ""
var _tracker_by_pokemon = {} # POKEMON KEY -> status

# Palette (matches theme.tres)
const COLOR_CAUGHT = Color(0.55, 0.85, 0.45)
const COLOR_DEAD = Color(0.9, 0.45, 0.4)
const COLOR_STAB = Color(0.898, 0.796, 0.302) # gold accent
const COLOR_DIM = Color(0.541, 0.565, 0.6)

# Screens and panels, each in its own script
var trainer_screen: TrainerScreen
var route_screen: RouteScreen
var item_screen: ItemScreen
var nuzlocke_screen: NuzlockeScreen
var search_filters := SearchFilters.new()
var learnset_panel := LearnsetPanel.new()
var overview_panel := OverviewPanel.new()
var session := SessionStore.new()
var current_tab = "overview"

# Kept for the tests and tools that look at these directly
var filters: Dictionary:
	get: return search_filters.filters
var filter_popup: PopupPanel:
	get: return search_filters.popup

# Type name -> 2x nearest-neighbour type icon for Trees and rich text (built lazily).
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

# National dex number -> pokedex key, for base formes.
var dex_to_key = {}
var parser: LogParser # The parse of the loaded log (log_parser.gd)

# Optional ROM: front sprites + (randomized) palettes read from the Gen 4 .nds file itself.
var rom_sprites := RomSprites.new()
var version_group := "" # PokeAPI version group id from the log ("9" = Platinum)
var rom_dialog: FileDialog
var _rom_summary = ""

# Runs (a log, plus its ROM when one sits next to it) found next to the app or loaded by hand.
# The status line under the buttons is a picker for switching between them.
var runs = [] # [{log, rom, manual}]
var current_run = -1
var _starting_up = false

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
	learnset_panel.setup(self, learnset_tree, move_detail)
	overview_panel.setup(self)
	search_filters.setup(self)
	session.setup(self)
	if not session.restore_window():
		_fit_window_to_screen()
	_build_extra_screens()
	get_viewport().size_changed.connect(_fit_layout_to_window)
	_fit_layout_to_window()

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
	session.restore_session()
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
		search_filters.update_placeholder()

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
		parser = LogParser.new()
		parser.move_descriptions = learnset_panel.move_descriptions
		parser.parse(content)
		randomized_pokedex = parser.randomized_pokedex
		dex_to_key = parser.dex_to_key
		move_data = parser.move_data
		learnsets = parser.learnsets
		evolutions = parser.evolutions
		evolves_from = parser.evolves_from
		evolution_methods = parser.evolution_methods
		wild_locations = parser.wild_locations
		wild_areas = parser.wild_areas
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
		learnset_panel.show_pokemon("")
		overview_panel.show_pokemon("")
		search_filters.rebuild_index()
		search_filters.apply()
		trainer_screen.refresh()
		route_screen.refresh()
		item_screen.refresh()
		nuzlocke_screen.refresh()
		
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
	var tab = {KEY_1: "overview", KEY_2: "learnset", KEY_3: "trainers", KEY_4: "routes", KEY_5: "items", KEY_6: "nuzlocke"}.get(event.keycode, "")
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
	
	if results.is_empty() and (not search_term.strip_edges().is_empty() or search_filters.active_count() > 0):
		# Add a visual indicator if no results are found (not clickable)
		var message = "No match for '%s'" % search_term.strip_edges()
		if search_filters.active_count() > 0:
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
		if (term_lower.is_empty() or pname.to_lower().find(term_lower) != -1) and search_filters.passes(pname):
			results.append(pname)
			
	results.sort()
	return results

# Re-runs the search (after filters or tracker colors change) without popping the dropdown open.
func refresh_search_quietly():
	_suppress_results_popup = not search_line_edit.has_focus()
	update_search_results(search_line_edit.text)
	_suppress_results_popup = false

# Funnel button (connected in the scene)
func _on_FilterButton_pressed():
	search_filters.open()

func _set_filters(saved: Dictionary):
	search_filters.set_all(saved)
	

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
	for screen in [trainer_screen, route_screen, item_screen, nuzlocke_screen]:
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
	learnset_panel.show_pokemon(selected_name)
	overview_panel.show_pokemon(selected_name)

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
		overview_panel.show_header("")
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
			bbcode_escape(data.name), COLOR_DIM.to_html(false), dex]
	
	overview_panel.show_header(data.name.to_upper())
	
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


# Type icons are 32x12; Tree can't upscale icons, so make crisp 2x copies once.
func get_scaled_type_icon(type_name: String) -> Texture2D:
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

# Online sprites (used when no ROM is loaded) are cached in memory and on disk, so each one is only
# downloaded once and works offline afterwards.
const SPRITE_CACHE_DIR = "user://sprite_cache/"
var _sprite_memory_cache = {} # url -> ImageTexture
var _pending_sprite_url := ""

func load_pokemon_sprite(url: String):
	if not is_instance_valid(image_loader):
		printerr("Error: Cannot load image. HTTPRequest node 'HTTPRequest' is invalid.")
		return
	image_loader.cancel_request()
	_pending_sprite_url = ""
	if _sprite_memory_cache.has(url):
		sprite.texture = _sprite_memory_cache[url]
		return
	var cached = _decode_sprite(FileAccess.get_file_as_bytes(_sprite_cache_path(url)))
	if cached:
		_sprite_memory_cache[url] = cached
		sprite.texture = cached
		return
	_pending_sprite_url = url
	image_loader.set_timeout(10)
	var error = image_loader.request(url)
	if error != OK:
		printerr("Error starting HTTP request: %s" % error_string(error))
		_pending_sprite_url = ""
		sprite.texture = null

func _sprite_cache_path(url: String) -> String:
	return SPRITE_CACHE_DIR + url.get_file().validate_filename()

# PNG/JPG bytes -> texture (null if empty or not an image)
func _decode_sprite(body: PackedByteArray) -> ImageTexture:
	if body.size() < 4:
		return null
	var image = Image.new()
	var is_png = body[0] == 0x89 and body[1] == 0x50 and body[2] == 0x4E and body[3] == 0x47
	var error = image.load_png_from_buffer(body) if is_png else image.load_jpg_from_buffer(body)
	return ImageTexture.create_from_image(image) if error == OK else null

func _on_http_request_completed(result, response_code, _headers, body):
	var url = _pending_sprite_url
	_pending_sprite_url = ""
	if not is_instance_valid(sprite) or url.is_empty():
		return
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		printerr("Image request failed. Result: %s, Code: %d (%s)" % [result, response_code, url])
		sprite.texture = null
		return
	var texture = _decode_sprite(body)
	sprite.texture = texture
	if texture:
		_sprite_memory_cache[url] = texture
		DirAccess.make_dir_recursive_absolute(SPRITE_CACHE_DIR)
		var f = FileAccess.open(_sprite_cache_path(url), FileAccess.WRITE)
		if f:
			f.store_buffer(body)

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
		nuzlocke_screen.refresh() # Party sprites too

func _clear_rom():
	rom_sprites = RomSprites.new()
	_rom_summary = ""
	shiny_button.visible = false
	shiny_button.set_pressed_no_signal(false)
	if item_screen:
		item_screen.refresh()
		nuzlocke_screen.refresh()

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

func _on_nuzlocke_button_pressed() -> void:
	_show_tab("nuzlocke")

func _tab_buttons() -> Dictionary:
	return {"overview": $PreviewButton, "learnset": $LearnsetButton, "trainers": $TrainersButton,
		"routes": $RoutesButton, "items": $ItemsButton, "nuzlocke": $NuzlockeButton}

# Six tabs share the 576px row: each gets its label's width plus an equal share of what's left.
func _layout_tab_buttons():
	var buttons: Array = _tab_buttons().values()
	var font: Font = buttons[0].get_theme_font("font")
	var font_size: int = buttons[0].get_theme_font_size("font_size")
	var widths = buttons.map(func(b): return ceilf(font.get_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x))
	var gap = 4.0
	var total = 0.0
	for w in widths:
		total += w
	var pad = floorf((DESIGN_SIZE.x - 24 - gap * (buttons.size() - 1) - total) / buttons.size())
	var x = 12.0
	for i in buttons.size():
		var button: Button = buttons[i]
		for state in ["normal", "hover", "pressed", "hover_pressed"]:
			var style: StyleBox = button.get_theme_stylebox(state).duplicate()
			style.content_margin_left = 0
			style.content_margin_right = 0
			button.add_theme_stylebox_override(state, style)
		button.position.x = x
		button.size.x = widths[i] + pad
		x += widths[i] + pad + gap
	buttons.back().size.x = DESIGN_SIZE.x - 12 - buttons.back().position.x # Absorb rounding on the right

func _show_tab(tab: String):
	current_tab = tab
	$PokePreviewScreen.visible = tab == "overview"
	$LearnsetScreen.visible = tab == "learnset"
	trainer_screen.visible = tab == "trainers"
	route_screen.visible = tab == "routes"
	item_screen.visible = tab == "items"
	nuzlocke_screen.visible = tab == "nuzlocke"
	var buttons = _tab_buttons()
	for key in buttons:
		buttons[key].set_pressed_no_signal(key == tab) # Keep the tab highlight in sync when called from code

# ==============================================================================
# 6. EXTRA TABS AND LINKS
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
	nuzlocke_screen = NuzlockeScreen.new()
	nuzlocke_screen.visible = false
	add_child(nuzlocke_screen)
	move_child(nuzlocke_screen, item_screen.get_index() + 1)
	nuzlocke_screen.setup(self)
	nuzlocke_screen.live.updated.connect(item_screen.on_live_updated) # ITEMS and ROUTES follow where you are
	nuzlocke_screen.live.updated.connect(route_screen.on_live_updated)
	_layout_tab_buttons()
	trainer_screen.refresh()
	route_screen.refresh()
	item_screen.refresh()
	nuzlocke_screen.refresh()

func _parse_extra_sections(content: String):
	trainers = LogParser.parse_trainers(content)
	level_caps = LogParser.parse_level_caps(content)
	starters = LogParser.parse_starters(content)
	statics = LogParser.parse_statics(content)
	trades = LogParser.parse_trades(content)
	tm_moves = LogParser.parse_tm_moves(content)
	shop_items = LogParser.parse_shops(content)
	tutor_moves = LogParser.parse_tutor_moves(content)
	version_group = LogParser.get_version_group(content)
	generation = TypeChart.generation_from_version_group(version_group)
	tm_by_move = {}
	for tm in tm_moves:
		tm_by_move[LogParser.normalize_name(tm_moves[tm])] = tm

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
	search_filters.set_move(move_name)
	_suppress_results_popup = true
	search_line_edit.text = ""
	_last_selected_name = ""
	_suppress_results_popup = false
	search_line_edit.grab_focus()
	update_search_results("")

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
	refresh_search_quietly()
	if not loaded_pokemon.is_empty() and not loaded_pokemon.has("error"):
		overview_panel.show_pokemon(loaded_pokemon.name)

func _rebuild_tracker_index():
	_tracker_by_pokemon = {}
	for area_id in tracker:
		var record: Dictionary = tracker[area_id]
		if not record.get("pokemon", "").is_empty():
			_tracker_by_pokemon[record.pokemon.to_upper()] = record.status

# ==============================================================================
# 8. SHARED HELPERS
# ==============================================================================

func _notification(what):
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		session.save()

func bbcode_escape(text: String) -> String:
	return text.replace("[", "[lb]")

func pokemon_link(pname: String) -> String:
	return "[url=pokemon:%s]%s[/url]" % [pname, bbcode_escape(pname)]

func stat_bars() -> Array:
	return [hpbar, atkbar, defbar, spabar, specialdefensebar, speedbar]
