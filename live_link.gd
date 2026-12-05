class_name LiveLink
extends Node
## Follows a running DeSmuME: starts the desmume_reader helper (tools/desmume_reader), which reads the
## party and PC boxes straight out of the emulator's memory and writes them, raw, to a temp file. Nothing
## runs inside DeSmuME, so it can't slow it down. Polls that file twice a second and emits `updated`
## with decoded Pokemon whenever it changes.

signal updated

const FILE_NAME = "randomizer_pokedex_live.txt"
const READER_NAME = "desmume_reader.exe"
const STALE_SECONDS = 4.0 # No new write for this long: the emulator is paused

var game_code := ""
var generation := 4
var party: Array = []         # [mon] in party order (see PkmDecoder.decode)
var boxes: Array = []         # [{box, slot, mon}]
var box_count := 0
var map_id := -1              # The player's current map (zone) id, -1 when the game isn't known to report it
var flags := PackedByteArray() # The save's event flags (items picked up...), empty when not reported
var last_update := -1.0       # Time.get_ticks_msec() / 1000 of the last new data
var _last_text := ""
var _good_party := {}         # slot -> last mon that decoded, for a read caught mid-write
var _reader_pid := -1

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
	start_reader()

func _exit_tree():
	stop_reader()

# Starts the helper (Windows only; not in headless test runs). It exits by itself when the app does.
func start_reader():
	if _reader_pid > 0 or OS.get_name() != "Windows" or DisplayServer.get_name() == "headless":
		return
	DirAccess.remove_absolute(live_path()) # Whatever an earlier session left
	# The helper exe lives in a script (desmume_reader_data.gd, built by tools/desmume_reader/build.ps1)
	var bundled = Marshalls.base64_to_raw(DesmumeReaderData.EXE_BASE64)
	if bundled.is_empty():
		return
	var exe = OS.get_user_data_dir().path_join(READER_NAME)
	if not FileAccess.file_exists(exe) or FileAccess.get_file_as_bytes(exe) != bundled:
		var f = FileAccess.open(exe, FileAccess.WRITE)
		if f == null:
			return # Probably still running from an earlier session; that copy works too
		f.store_buffer(bundled)
		f.close()
	_reader_pid = OS.create_process(exe, [live_path(), str(OS.get_process_id())])

func stop_reader():
	if _reader_pid > 0:
		OS.kill(_reader_pid)
		_reader_pid = -1

func is_connected_live() -> bool:
	return last_update >= 0 and Time.get_ticks_msec() / 1000.0 - last_update < STALE_SECONDS

func has_data() -> bool:
	return not game_code.is_empty()

func poll():
	var path = live_path()
	if not FileAccess.file_exists(path):
		if has_data():
			# The helper lost DeSmuME (closed, or a different game): not connected any more
			game_code = ""
			_last_text = ""
			updated.emit()
		return
	var text = FileAccess.get_file_as_string(path).replace("\r\n", "\n")
	if text == _last_text or not text.ends_with("end\n"):
		return # Unchanged, or caught mid-write
	_last_text = text
	_parse(text)
	last_update = Time.get_ticks_msec() / 1000.0
	updated.emit()

func _parse(text: String):
	var new_party = []
	var new_boxes = []
	var saw_boxes = false
	map_id = -1
	flags = PackedByteArray()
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
		elif line.begins_with("flags "):
			flags = line.substr(6).strip_edges().hex_decode()
		elif line.begins_with("map "):
			map_id = int(line.substr(4))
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
