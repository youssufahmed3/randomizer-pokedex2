class_name SessionStore
extends RefCounted
## Remembers the last session (run, Pokemon, tab, filters, shiny, hand-picked logs/ROMs) and the
## window size/position, in user://settings.cfg.

const SETTINGS_PATH = "user://settings.cfg"

var main: Node
var _settings = ConfigFile.new()

func setup(main_node: Node):
	main = main_node
	_settings.load(SETTINGS_PATH) # Missing file = defaults

func save():
	var runs: Array = main.runs
	var current: int = main.current_run
	_settings.set_value("session", "last_log", runs[current].log if current >= 0 else "")
	_settings.set_value("session", "saved_at", Time.get_unix_time_from_system())
	var shown: Dictionary = main.loaded_pokemon
	_settings.set_value("session", "pokemon", shown.get("name", "") if not shown.has("error") else "")
	_settings.set_value("session", "tab", main.current_tab)
	_settings.set_value("session", "filters", main.search_filters.filters)
	_settings.set_value("session", "shiny", main.shiny_button.button_pressed)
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

# Returns true when a saved window size was applied.
func restore_window() -> bool:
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

func restore_session():
	for saved in _settings.get_value("session", "runs", []):
		if saved is Dictionary and FileAccess.file_exists(saved.get("log", "")):
			main.runs.append({"log": saved.log, "rom": saved.get("rom", ""), "manual": saved.get("manual", true), "manual_rom": saved.get("manual_rom", false)})
	main._scan_app_folder()
	var runs: Array = main.runs
	if runs.is_empty():
		return
	# The run you had open, unless a newer randomizer log has appeared next to the app since then
	var index = main._find_run(_settings.get_value("session", "last_log", ""))
	var saved_at: float = _settings.get_value("session", "saved_at", 0.0)
	if index == -1 or (not runs[0].manual and index != 0 and FileAccess.get_modified_time(runs[0].log) > saved_at):
		index = 0
	main._select_run(index)
	var saved_filters = _settings.get_value("session", "filters", {})
	if saved_filters is Dictionary and not saved_filters.is_empty():
		main.search_filters.set_all(saved_filters)
	if _settings.get_value("session", "shiny", false) and main.rom_sprites.is_loaded():
		main.shiny_button.button_pressed = true
	var pname: String = _settings.get_value("session", "pokemon", "")
	if not pname.is_empty() and main.randomized_pokedex.has(pname.to_upper()):
		main._select_pokemon_by_name(pname)
		main._set_results_visible(false)
	main._show_tab(_settings.get_value("session", "tab", "overview"))
