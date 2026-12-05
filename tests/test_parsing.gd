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
	_test_pkm_decoder()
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

# One SoulSilver party slot as DeSmuME's RAM holds it (encrypted, 236 bytes): a Lv13 Starly.
const PARTY_SLOT_HEX = "5729dcae00002d739ba4412ab6d42ba65f640c1cfbde179fe81ba2bb9cfb6bfa6419d3e32d8da5e95c1e05c90b63a5568014c220d03ca19e5007aaaf3919d566bc1c4ad91454cd474badbd5869977913ab786bf7071c8c9c0e216fb92c500746baf9f52939f8b5adb68a8f8abab0914bfbb6eca9a9f4fcddad6f44d8e45f28eeeb240231d8ebc2a7a098b729fc51f1e02501d00476b74fc3c93ba5188dcaffbeef571ac4eb2b08fd49c9c23ff778ae7b0e1238432dc97761d0d43aea14f0242803dff7dc3cc9b81699a743561b0ffef543c78d50573cc1d0984788cd46791f7320659566e20977e888889a22"

func _test_pkm_decoder():
	print("pkm decoder")
	var raw = PARTY_SLOT_HEX.hex_decode()
	var mon = PkmDecoder.decode(raw, 4)
	_check(mon.get("species", 0) == 396, "party slot decodes to Starly (got %s)" % mon.get("species"))
	_check(mon.get("level", 0) == 13, "party level is 13")
	_check(mon.get("moves", []).size() == 4, "four moves")
	_check(mon.get("hp", 0) == 42 and mon.get("max_hp", 0) == 42, "HP 42/42")
	_check(mon.get("met_location", 0) == 180, "met location is Route 32 (got %s)" % mon.get("met_location"))
	raw[20] ^= 0xFF # One flipped byte: the checksum no longer matches
	_check(PkmDecoder.decode(raw, 4).is_empty(), "corrupt data is rejected")
