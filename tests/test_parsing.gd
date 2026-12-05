extends SceneTree
## Headless parsing test: parses every *.log in the project folder and checks each section came through.
## Run: godot --headless --path . -s tests/test_parsing.gd

var _failures = 0

func _initialize():
	var dir = DirAccess.open("res://")
	var logs = Array(dir.get_files()).filter(func(f): return f.ends_with(".log"))
	if logs.is_empty():
		print("SKIP: no .log files in the project folder")
		quit(0)
		return
	for file in logs:
		_test_log("res://" + file)
	_test_item_data()
	print("FAILED (%d checks)" % _failures if _failures > 0 else "ALL PASSED")
	quit(1 if _failures > 0 else 0)

func _check(ok: bool, what: String):
	if not ok:
		_failures += 1
		print("  FAIL: " + what)

func _test_log(path: String):
	print(path.get_file())
	var content = FileAccess.get_file_as_string(path)
	_check(not content.is_empty(), "log is readable")
	var parser = LogParser.new()
	parser.parse(content)
	var trainers = LogParser.parse_trainers(content)
	var caps = LogParser.parse_level_caps(content)
	var starters = LogParser.parse_starters(content)
	var statics = LogParser.parse_statics(content)
	var trades = LogParser.parse_trades(content)
	var tms = LogParser.parse_tm_moves(content)
	var shops = LogParser.parse_shops(content)

	_check(parser.randomized_pokedex.size() >= 151, "pokedex has entries (%d)" % parser.randomized_pokedex.size())
	_check(parser.move_data.size() > 100, "move data (%d)" % parser.move_data.size())
	_check(parser.learnsets.size() > 100, "learnsets (%d)" % parser.learnsets.size())
	_check(not parser.evolutions.is_empty(), "evolutions")
	_check(not parser.wild_areas.is_empty(), "wild areas")
	_check(trainers.size() > 50, "trainers (%d)" % trainers.size())
	_check(trainers.any(func(t): return t.boss), "boss trainers tagged")
	_check(trainers.all(func(t): return not t.team.is_empty()), "every trainer has a team")
	_check(starters.size() == 3, "3 starters (%d)" % starters.size())
	_check(not tms.is_empty(), "TM moves")
	_check(not LogParser.get_version_group(content).is_empty(), "version group detected")

	# Every Pokemon mentioned elsewhere should exist in the pokedex
	for t in trainers:
		for mon in t.team:
			_check(parser.randomized_pokedex.has(mon.name.to_upper()), "trainer mon %s in pokedex" % mon.name)
	for s in starters:
		_check(parser.randomized_pokedex.has(s.to_upper()), "starter %s in pokedex" % s)

	print("  %d pokemon, %d moves, %d trainers (%d bosses), %d level caps, %d statics, %d trades, %d TMs, %d shops, %d wild areas" % [
		parser.randomized_pokedex.size(), parser.move_data.size(), trainers.size(),
		trainers.filter(func(t): return t.boss).size(), caps.size(), statics.size(), trades.size(),
		tms.size(), shops.size(), parser.wild_areas.size()])

func _test_item_data():
	# [file, item ball scripts, hidden items] in the vanilla games the data was built from
	for spec in [["platinum_items.json", 328, 257], ["hgss_items.json", 256, 231],
			["bw_items.json", 307, 177], ["b2w2_items.json", 401, 213]]:
		_test_item_file(spec[0], spec[1], spec[2])

func _test_item_file(file: String, ball_slots: int, hidden_slots: int):
	print(file)
	var data = JSON.parse_string(FileAccess.get_file_as_string("res://" + file))
	_check(data is Dictionary and not data.get("locations", []).is_empty(), "item data loads")
	if not data is Dictionary:
		return
	var balls = 0
	var hidden = 0
	var noted = 0
	for loc in data.locations:
		for item in loc.items:
			if item.kind == "ball":
				balls += 1
				_check(int(item.slot) < ball_slots, "item ball slot in range (%s)" % loc.name)
			elif item.kind == "hidden":
				hidden += 1
				_check(int(item.slot) < hidden_slots, "hidden item slot in range (%s)" % loc.name)
			if item.kind != "other" and not item.desc.is_empty():
				noted += 1
	_check(balls > ball_slots * 0.8 and hidden > hidden_slots * 0.8, "field item counts (%d balls, %d hidden)" % [balls, hidden])
	_check(noted > (balls + hidden) * 0.9, "most field items have a walkthrough note (%d of %d)" % [noted, balls + hidden])
	print("  %d locations, %d item balls, %d hidden items, %d with notes" % [data.locations.size(), balls, hidden, noted])
