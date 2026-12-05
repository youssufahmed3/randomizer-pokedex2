class_name LiveLink
extends Node
## Reads what desmume_bridge.lua (running inside DeSmuME) writes: the party and PC boxes, raw. Polls the
## file twice a second and emits `updated` with decoded Pokemon whenever it changes.

signal updated

const FILE_NAME = "randomizer_pokedex_live.txt"
const SCRIPT_NAME = "desmume_bridge.lua"
const STALE_SECONDS = 4.0 # No new write for this long: the emulator is paused or the script stopped

var game_code := ""
var generation := 4
var party: Array = []         # [mon] in party order (see PkmDecoder.decode)
var boxes: Array = []         # [{box, slot, mon}]
var box_count := 0
var last_update := -1.0       # Time.get_ticks_msec() / 1000 of the last new data
var _last_text := ""
var _good_party := {}         # slot -> last mon that decoded, for a read caught mid-write

func live_path() -> String:
	var temp = OS.get_environment("TEMP")
	if temp.is_empty():
		temp = OS.get_environment("TMP")
	return temp.path_join(FILE_NAME)

func _ready():
	var timer = Timer.new()
	timer.wait_time = 0.5
	timer.autostart = true
	timer.timeout.connect(poll)
	add_child(timer)

func is_connected_live() -> bool:
	return last_update >= 0 and Time.get_ticks_msec() / 1000.0 - last_update < STALE_SECONDS

func has_data() -> bool:
	return not game_code.is_empty()

func poll():
	var path = live_path()
	if not FileAccess.file_exists(path):
		return
	var text = FileAccess.get_file_as_string(path)
	if text == _last_text or not text.ends_with("end\n"):
		return # Unchanged, or caught between the script's delete and rename
	_last_text = text
	_parse(text)
	last_update = Time.get_ticks_msec() / 1000.0
	updated.emit()

func _parse(text: String):
	var new_party = []
	var new_boxes = []
	var saw_boxes = false
	for line in text.split("\n"):
		if line.begins_with("P "):
			var slot = new_party.size()
			var mon = PkmDecoder.decode(line.substr(2).hex_decode(), generation)
			if mon.is_empty():
				mon = _good_party.get(slot, {}) # The game was editing this one: keep what it was
			else:
				_good_party[slot] = mon
			new_party.append(mon)
		elif line.begins_with("B "):
			var parts = line.split(" ")
			if parts.size() == 3:
				var index = int(parts[1])
				var mon = PkmDecoder.decode(parts[2].hex_decode(), generation)
				if not mon.is_empty():
					new_boxes.append({"box": index / 30 + 1, "slot": index % 30 + 1, "mon": mon})
		elif line.begins_with("game "):
			game_code = line.substr(5).strip_edges()
			generation = 5 if game_code.begins_with("IR") else 4
		elif line.begins_with("boxes "):
			saw_boxes = true
			box_count = int(line.split(" ")[1])
	party = new_party.filter(func(m): return not m.is_empty())
	for slot in _good_party.keys():
		if slot >= new_party.size():
			_good_party.erase(slot)
	if saw_boxes:
		boxes = new_boxes

# Where the app keeps its copy of the Lua script (next to the app, so it's easy to find in DeSmuME).
static func script_path(app_folder: String) -> String:
	return app_folder.path_join(SCRIPT_NAME)

# Writes the bundled script next to the app (when missing or out of date). Returns its path, or "".
static func install_script(app_folder: String) -> String:
	var bundled = FileAccess.get_file_as_string("res://" + SCRIPT_NAME)
	if bundled.is_empty():
		return ""
	var path = script_path(app_folder)
	if FileAccess.file_exists(path) and FileAccess.get_file_as_string(path) == bundled:
		return path
	var f = FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return ""
	f.store_string(bundled)
	return path
