class_name RomSprites
extends RefCounted
## Reads Pokemon front sprites + normal/shiny palettes straight out of a Gen 4 or Gen 5 .nds ROM
## (Diamond/Pearl, Platinum, HeartGold/SoulSilver, Black/White, Black 2/White 2), so randomized
## palettes show up as they are in-game. File layouts and form tables follow the Universal Pokemon
## Randomizer (Gen4RomHandler / Gen4Constants / Gen5RomHandler).

enum Game { DP, PT, HGSS, BW, BW2 }

var game: int = -1
var game_name := ""
var error := ""

var _pokegra: Array = []   # PackedByteArray per file: species*6 + [f.back, m.back, f.front, m.front, normal pal, shiny pal]
var _otherpoke: Array = [] # Gen 4: alternate form images / palettes. Gen 5: Pokemon stats (for form sprite offsets)
var _cache := {}           # "dex:form:shiny" -> ImageTexture

# Field items as they are in this ROM (randomized or not), in the slots UPR uses (Platinum, HGSS, BW, B2W2):
var field_items: Array = []  # item id per script in the item ball script file (-1 = not an item ball script)
var hidden_items: Array = [] # Gen 4: item id per hidden item table entry (arm9). Gen 5: per hidden item script

const SCRIPT_LIST_END = 0xFD13
# [scripts NARC, item ball script file, hidden item script file or -1 (= arm9 table), byte offset of the
#  SetVar command in a script, ball SetVar command, ball variable, hidden SetVar command, hidden variable]
const FIELD_ITEM_SOURCES = {
	Game.PT: ["fielddata/script/scr_seq.narc", 404, -1, 0, 0x28, 0x8008, 0, 0],
	Game.HGSS: ["a/0/1/2", 141, -1, 0, 0x29, 0x8008, 0, 0],
	Game.BW: ["a/0/5/7", 864, 865, 2, 0x28, 0x800C, 0x2A, 0x8000],
	Game.BW2: ["a/0/5/6", 1240, 1241, 2, 0x28, 0x800C, 0x2A, 0x8000],
}
const HGSS_HIDDEN_TABLE_MIN = 0xF0000 # Every HGSS release keeps its hidden item table past this point in arm9

const GAME_CODES = {
	"ADA": Game.DP, "APA": Game.DP, "CPU": Game.PT, "IPK": Game.HGSS, "IPG": Game.HGSS,
	"IRB": Game.BW, "IRA": Game.BW, "IRE": Game.BW2, "IRD": Game.BW2,
}
const GAME_NAMES = { Game.DP: "Diamond/Pearl", Game.PT: "Platinum", Game.HGSS: "HeartGold/SoulSilver",
	Game.BW: "Black/White", Game.BW2: "Black 2/White 2" }
const POKEGRA_PATHS = {
	Game.DP: ["poketool/pokegra/pokegra.narc", "poketool/pokegra/otherpoke.narc"],
	Game.PT: ["poketool/pokegra/pl_pokegra.narc", "poketool/pokegra/pl_otherpoke.narc"],
	Game.HGSS: ["a/0/0/4", "a/1/1/4"],
	Game.BW: ["a/0/0/4", "a/0/1/6"],  # Pokemon graphics, Pokemon stats
	Game.BW2: ["a/0/0/4", "a/0/1/6"],
}
const GEN5_FORME_GRAPHICS_OFFSET = { Game.BW: 652, Game.BW2: 685 }
const GEN5_STATS_FORME_SPRITE = 30 # u16 in a species' stats file: first alternate-form graphics index

# Loads the ROM. Returns true on success; otherwise `error` says why.
func load_rom(path: String) -> bool:
	error = ""
	_cache.clear()
	var f = FileAccess.open(path, FileAccess.READ)
	if f == null:
		error = "Could not open ROM: " + error_string(FileAccess.get_open_error())
		return false
	var header = f.get_buffer(0x200)
	if header.size() < 0x200:
		error = "Not a valid .nds file"
		return false
	var code = header.slice(0x0C, 0x0F).get_string_from_ascii()
	if not GAME_CODES.has(code):
		error = "Unsupported game (code %s). Only Gen 4 and Gen 5 ROMs are supported." % code
		return false
	game = GAME_CODES[code]
	game_name = GAME_NAMES[game]

	f.seek(header.decode_u32(0x40)); var fnt = f.get_buffer(header.decode_u32(0x44))
	f.seek(header.decode_u32(0x48)); var fat = f.get_buffer(header.decode_u32(0x4C))

	var narcs = []
	for narc_path in POKEGRA_PATHS[game]:
		var file_id = _find_file(fnt, narc_path)
		if file_id < 0:
			error = "Could not find %s in the ROM" % narc_path
			return false
		var start = fat.decode_u32(file_id * 8)
		var end = fat.decode_u32(file_id * 8 + 4)
		f.seek(start)
		var files = _parse_narc(f.get_buffer(end - start))
		if files.is_empty():
			error = "Could not read %s" % narc_path
			return false
		narcs.append(files)
	_pokegra = narcs[0]
	_otherpoke = narcs[1]
	if FIELD_ITEM_SOURCES.has(game):
		_read_field_items(f, header, fnt, fat)
	if _pokegra.size() < (max_dex() + 1) * (20 if is_gen5() else 6):
		error = "Sprite archive is smaller than expected"
		return false
	return true

# Item balls: each script in the item ball script file is "SetVar var, item". Hidden items are the
# same in Gen 5; in Gen 4 they're a table of {u16 item, u8 qty, u8 range, u16 pad, u16 flag} in arm9,
# found by its first two flags (0, 1) so every region/revision works. HGSS compresses arm9.
func _read_field_items(f: FileAccess, header: PackedByteArray, fnt: PackedByteArray, fat: PackedByteArray):
	field_items = []
	hidden_items = []
	var src: Array = FIELD_ITEM_SOURCES[game]
	var file_id = _find_file(fnt, src[0])
	if file_id < 0:
		return
	f.seek(fat.decode_u32(file_id * 8))
	var scripts = _parse_narc(f.get_buffer(fat.decode_u32(file_id * 8 + 4) - fat.decode_u32(file_id * 8)))
	field_items = _script_items(_get_file(scripts, src[1]), src[3], src[4], src[5])
	if src[2] >= 0:
		hidden_items = _script_items(_get_file(scripts, src[2]), src[3], src[6], src[7])
		return
	f.seek(header.decode_u32(0x20))
	var arm9 = f.get_buffer(header.decode_u32(0x2C))
	var scan_from = 0
	if game == Game.HGSS:
		arm9 = _blz_decompress(arm9, HGSS_HIDDEN_TABLE_MIN)
		scan_from = HGSS_HIDDEN_TABLE_MIN
	for off in range(scan_from, arm9.size() - 64, 4):
		if arm9.decode_u16(off + 6) != 0 or arm9.decode_u16(off + 14) != 1 or arm9.decode_u16(off + 4) != 0 				or arm9.decode_u16(off + 12) != 0 or arm9[off + 2] < 1 or arm9[off + 10] < 1:
			continue
		var items = []
		var i = off
		while i + 8 <= arm9.size() and arm9.decode_u16(i + 4) == 0 and arm9[i + 2] >= 1:
			items.append(arm9.decode_u16(i))
			i += 8
		if items.size() > 150:
			hidden_items = items
			return

# Item id per script in an item script file (-1 where the script doesn't start with "SetVar var, item").
func _script_items(data: PackedByteArray, at: int, command: int, variable: int) -> Array:
	var items = []
	var o = 0
	var first = data.size()
	while o + 4 <= first and data.decode_u16(o) != SCRIPT_LIST_END:
		var target = o + 4 + data.decode_s32(o)
		first = mini(first, target)
		o += 4
		if target >= 0 and target + at + 6 <= data.size() and data.decode_u16(target + at) == command 				and data.decode_u16(target + at + 2) == variable:
			items.append(data.decode_u16(target + at + 4))
		else:
			items.append(-1)
	return items

# Backward LZ (compressed arm9). Decodes from the end and stops once everything from `keep_from` on is
# decoded; bytes before that are left as they are (not needed).
static func _blz_decompress(data: PackedByteArray, keep_from: int = 0) -> PackedByteArray:
	var n = data.size()
	if n < 8:
		return data
	var inc_len = data.decode_u32(n - 4)
	var hdr_len = data[n - 5]
	var enc_len = data.decode_u32(n - 8) & 0xFFFFFF
	if inc_len == 0 or hdr_len < 8 or enc_len > n:
		return data
	var out = data.duplicate()
	out.resize(n + inc_len)
	var src = n - hdr_len
	var dst = n + inc_len
	var stop = n - enc_len
	while src > stop and dst > keep_from:
		src -= 1
		var flags = data[src]
		for bit in 8:
			if src <= stop:
				break
			if flags & 0x80:
				src -= 2
				var b1 = data[src + 1]
				var count = (b1 >> 4) + 3
				var disp = (((b1 & 0xF) << 8) | data[src]) + 3
				for k in count:
					dst -= 1
					out[dst] = out[dst + disp]
			else:
				src -= 1
				dst -= 1
				out[dst] = data[src]
			flags = (flags << 1) & 0xFF
	return out

func has_field_items() -> bool:
	return not field_items.is_empty()

func is_loaded() -> bool:
	return not _pokegra.is_empty()

func is_gen5() -> bool:
	return game == Game.BW or game == Game.BW2

func max_dex() -> int:
	return 649 if is_gen5() else 493

# Front sprite (80x80) for a national dex number and form index (0 = base form, in log order).
func get_sprite(dex: int, form: int = 0, shiny: bool = false) -> ImageTexture:
	if not is_loaded() or dex <= 0 or dex > max_dex():
		return null
	var key = "%d:%d:%s" % [dex, form, shiny]
	if _cache.has(key):
		return _cache[key]
	if is_gen5():
		_cache[key] = _get_sprite_gen5(dex, form, shiny)
		return _cache[key]

	var image_data: PackedByteArray
	var images = _form_images().get(dex)
	if images != null:
		image_data = _get_file(_otherpoke, images[clampi(form, 0, images.size() - 1)])
	else:
		image_data = _get_file(_pokegra, dex * 6 + 3) # male front; falls back to female if empty
	var palette_data: PackedByteArray
	var palettes = _form_palettes().get(dex)
	if palettes != null:
		var row: Array = palettes[1 if shiny else 0]
		palette_data = _get_file(_otherpoke, row[clampi(form, 0, row.size() - 1)])
	else:
		palette_data = _get_file(_pokegra, dex * 6 + (5 if shiny else 4))

	var texture: ImageTexture = null
	var palette = _parse_palette(palette_data)
	if image_data.size() >= 48 + 6400 and palette.size() == 16:
		texture = ImageTexture.create_from_image(_decode_sprite(image_data, palette))
	_cache[key] = texture
	return texture

# Gen 5: per graphics index, 20 files: [0] front, [1] female front, ... [18] normal palette, [19] shiny palette.
# Images are LZ-compressed, tiled 64x144 and get unscrambled into a 96x96 sprite.
func _get_sprite_gen5(dex: int, form: int, shiny: bool) -> ImageTexture:
	var gfx = dex
	if form > 0:
		var stats = _get_file(_otherpoke, dex)
		if stats.size() >= GEN5_STATS_FORME_SPRITE + 2 and stats.decode_u16(GEN5_STATS_FORME_SPRITE) != 0:
			gfx = GEN5_FORME_GRAPHICS_OFFSET[game] + stats.decode_u16(GEN5_STATS_FORME_SPRITE) + form - 1
	var compressed = _get_file(_pokegra, gfx * 20)
	var palette = _parse_palette(_get_file(_pokegra, gfx * 20 + (19 if shiny else 18)))
	if compressed.is_empty() or palette.size() != 16:
		return null
	var data = _lz_decompress(compressed)
	if data.size() < 48 + 64 * 144 / 2:
		return null
	# Tiled 4bpp: 8x8 tiles, 8 tiles per row
	var tiled = Image.create(64, 144, false, Image.FORMAT_RGBA8)
	for tile in 144: # 64*144 / 64 pixels per tile
		var tile_x = (tile % 8) * 8
		var tile_y = (tile / 8) * 8
		for y in 8:
			for x in 8:
				var byte = data[48 + tile * 32 + y * 4 + (x >> 1)]
				var v = (byte >> ((x & 1) * 4)) & 0xF
				if v != 0:
					tiled.set_pixel(tile_x + x, tile_y + y, palette[v])
	var sprite = Image.create(96, 96, false, Image.FORMAT_RGBA8)
	# [dest x, dest y, src x, src y, w, h] from UPR's unscramblePokemonSprite
	for r in [[0, 0, 0, 0, 64, 64], [64, 0, 0, 64, 32, 8], [64, 8, 32, 64, 32, 8], [64, 16, 0, 72, 32, 8],
			[64, 24, 32, 72, 32, 8], [64, 32, 0, 80, 32, 8], [64, 40, 32, 80, 32, 8], [64, 48, 0, 88, 32, 8],
			[64, 56, 32, 88, 32, 8], [0, 64, 0, 96, 64, 32], [64, 64, 0, 128, 32, 8], [64, 72, 32, 128, 32, 8],
			[64, 80, 0, 136, 32, 8], [64, 88, 32, 136, 32, 8]]:
		sprite.blit_rect(tiled, Rect2i(r[2], r[3], r[4], r[5]), Vector2i(r[0], r[1]))
	return ImageTexture.create_from_image(sprite)

# Nintendo LZ10 / LZ11 decompression (DSDecmp).
static func _lz_decompress(data: PackedByteArray) -> PackedByteArray:
	var out = PackedByteArray()
	if data.size() < 4 or (data[0] != 0x10 and data[0] != 0x11):
		return data # Not compressed
	var lz11 = data[0] == 0x11
	var length = data[1] | (data[2] << 8) | (data[3] << 16)
	var p = 4
	if length == 0:
		length = data.decode_u32(4)
		p = 8
	out.resize(length)
	var n = 0
	while n < length and p < data.size():
		var flags = data[p]; p += 1
		for i in 8:
			if n >= length or p >= data.size():
				break
			if flags & (0x80 >> i) == 0:
				out[n] = data[p]; n += 1; p += 1
				continue
			var b1 = data[p]; p += 1
			var count: int
			var disp: int
			if not lz11:
				count = (b1 >> 4) + 3
				disp = ((b1 & 0xF) << 8) | data[p]; p += 1
			else:
				match b1 >> 4:
					0:
						var bt = data[p]; var b2 = data[p + 1]; p += 2
						count = (((b1 & 0xF) << 4) | (bt >> 4)) + 0x11
						disp = ((bt & 0xF) << 8) | b2
					1:
						var bt = data[p]; var b2 = data[p + 1]; var b3 = data[p + 2]; p += 3
						count = (((b1 & 0xF) << 12) | (bt << 4) | (b2 >> 4)) + 0x111
						disp = ((b2 & 0xF) << 8) | b3
					_:
						count = (b1 >> 4) + 1
						disp = ((b1 & 0xF) << 8) | data[p]; p += 1
			var src = n - disp - 1
			if src < 0:
				return PackedByteArray()
			for j in count:
				if n >= length:
					break
				out[n] = out[src + j]; n += 1
	return out

# --- NDS file system ---------------------------------------------------------

func _find_file(fnt: PackedByteArray, path: String) -> int:
	var parts = path.split("/")
	var dir_id = 0xF000
	for depth in parts.size():
		var last = depth == parts.size() - 1
		var entry = (dir_id & 0xFFF) * 8
		var p = fnt.decode_u32(entry)
		var file_id = fnt.decode_u16(entry + 4)
		var next_dir = -1
		while p < fnt.size():
			var length = fnt[p]; p += 1
			if length == 0:
				break
			var is_dir = length & 0x80
			var name = fnt.slice(p, p + (length & 0x7F)).get_string_from_ascii()
			p += length & 0x7F
			if is_dir:
				var sub_id = fnt.decode_u16(p); p += 2
				if name == parts[depth] and not last:
					next_dir = sub_id
					break
			else:
				if name == parts[depth] and last:
					return file_id
				file_id += 1
		if next_dir < 0:
			return -1
		dir_id = next_dir
	return -1

func _parse_narc(data: PackedByteArray) -> Array:
	if data.size() < 16 or data.slice(0, 4).get_string_from_ascii() != "NARC":
		return []
	var off = data.decode_u16(12)
	var btaf = -1
	var gmif = -1
	while off + 8 <= data.size():
		var magic = data.slice(off, off + 4).get_string_from_ascii()
		var size = data.decode_u32(off + 4)
		if magic == "BTAF": btaf = off
		elif magic == "GMIF": gmif = off
		if size == 0: break
		off += size
	if btaf < 0 or gmif < 0:
		return []
	var count = data.decode_u16(btaf + 8)
	var base = gmif + 8
	var files = []
	for i in count:
		var s = data.decode_u32(btaf + 12 + i * 8)
		var e = data.decode_u32(btaf + 16 + i * 8)
		files.append(data.slice(base + s, base + e))
	return files

func _get_file(narc: Array, index: int) -> PackedByteArray:
	if index < 0 or index >= narc.size():
		return PackedByteArray()
	if narc[index].is_empty() and (index ^ 1) < narc.size():
		return narc[index ^ 1] # Species without gender differences only store one of the two images
	return narc[index]

# --- Graphics ----------------------------------------------------------------

# NCLR palette -> 16 colors (index 0 is transparent).
func _parse_palette(data: PackedByteArray) -> Array:
	var colors = []
	var ttlp = -1
	for i in range(0, data.size() - 4):
		if data[i] == 0x54 and data[i + 1] == 0x54 and data[i + 2] == 0x4C and data[i + 3] == 0x50: # "TTLP"
			ttlp = i
			break
	if ttlp < 0 or ttlp + 0x18 > data.size():
		return colors
	var start = ttlp + 8 + data.decode_u32(ttlp + 0x14)
	if start + 32 > data.size():
		return colors
	for k in 16:
		var c = data.decode_u16(start + k * 2)
		colors.append(Color8((c & 31) * 255 / 31, ((c >> 5) & 31) * 255 / 31, ((c >> 10) & 31) * 255 / 31))
	return colors

# NCGR sprite: 3200 encrypted 16-bit words (160x80, 4bpp), of which the left 80x80 is the front frame.
func _decode_sprite(data: PackedByteArray, palette: Array) -> Image:
	var words = PackedInt32Array()
	words.resize(3200)
	for i in 3200:
		words[i] = data.decode_u16(48 + i * 2)
	if game == Game.DP:
		var key = words[3199] # D/P images are encrypted backwards
		for i in range(3199, -1, -1):
			words[i] ^= key & 0xFFFF
			key = (key * 0x41C64E6D + 0x6073) & 0xFFFFFFFF
	else:
		var key = words[0]
		for i in 3200:
			words[i] ^= key & 0xFFFF
			key = (key * 0x41C64E6D + 0x6073) & 0xFFFFFFFF

	var rgba = PackedByteArray()
	rgba.resize(80 * 80 * 4)
	for y in 80:
		for x in 80:
			var v = (words[y * 40 + (x >> 2)] >> ((x & 3) * 4)) & 0xF
			if v == 0:
				continue # transparent (buffer is zeroed)
			var c: Color = palette[v]
			var o = (y * 80 + x) * 4
			rgba[o] = c.r8; rgba[o + 1] = c.g8; rgba[o + 2] = c.b8; rgba[o + 3] = 255
	return Image.create_from_data(80, 80, false, Image.FORMAT_RGBA8, rgba)

# --- Alternate form tables (Gen4Constants.otherPokemonGraphicsImages / Palettes) ---

static func _odd(from: int, to: int) -> Array:
	return range(from, to + 1, 2)

# dex -> front image index per form in the "otherpoke" archive.
func _form_images() -> Dictionary:
	var t = {
		201: _odd(9, 63),         # Unown A-Z ! ?
		351: [68, 69, 70, 71],    # Castform normal, sunny, rainy, snowy
		386: [1, 3, 5, 7],        # Deoxys normal, attack, defense, speed
		412: [73, 75, 77],        # Burmy plant, sandy, trash
		413: [79, 81, 83],        # Wormadam plant, sandy, trash
		421: [94, 95],            # Cherrim
		422: [86, 87],            # Shellos west, east
		423: [90, 91],            # Gastrodon west, east
		493: _odd(97, 131),       # Arceus
	}
	if game != Game.DP:
		t[479] = _odd(139, 149)   # Rotom normal, heat, wash, frost, fan, mow
		t[487] = [151, 153]       # Giratina altered, origin
		t[492] = [135, 137]       # Shaymin land, sky
	if game == Game.HGSS:
		t[172] = [155, 157]       # Pichu, spiky-eared
	return t

# dex -> [normal palette per form, shiny palette per form] in the "otherpoke" archive.
func _form_palettes() -> Dictionary:
	var t = {
		201: [[136], [137]],
		351: [[138, 139, 140, 141], [142, 143, 144, 145]],
		386: [[134], [135]],
		412: [[146, 148, 150], [147, 149, 151]],
		413: [[152, 154, 156], [153, 155, 157]],
		421: [[166, 167], [168, 169]],
		422: [[158, 160], [159, 161]],
		423: [[162, 164], [163, 165]],
		493: [_odd(170, 204), _odd(171, 205)],
	}
	if game == Game.DP:
		return t
	# Pt/HGSS insert new form images before the palettes, shifting every index up.
	var shift = 20 if game == Game.PT else 24
	for dex in t:
		t[dex] = [t[dex][0].map(func(i): return i + shift), t[dex][1].map(func(i): return i + shift)]
	var extra = 0 if game == Game.PT else 4
	t[479] = [_odd(232 + extra, 242 + extra), _odd(233 + extra, 243 + extra)]
	t[487] = [[244 + extra, 246 + extra], [245 + extra, 247 + extra]]
	t[492] = [[228 + extra, 230 + extra], [229 + extra, 231 + extra]]
	if game == Game.HGSS:
		t[172] = [[252, 254], [253, 255]]
	return t
