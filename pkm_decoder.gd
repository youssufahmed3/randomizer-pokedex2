class_name PkmDecoder
extends RefCounted
## Decodes Gen 4/5 Pokemon data (the 136-byte box format, plus the party's battle stats) as the games
## keep it in RAM: blocks shuffled by the PID, encrypted with an LCRNG seeded by the checksum.

const BLOCK_ORDERS = ["ABCD", "ABDC", "ACBD", "ACDB", "ADBC", "ADCB", "BACD", "BADC", "BCAD", "BCDA", "BDAC", "BDCA",
	"CABD", "CADB", "CBAD", "CBDA", "CDAB", "CDBA", "DABC", "DACB", "DBAC", "DBCA", "DCAB", "DCBA"]

static func _u16(b: PackedByteArray, o: int) -> int:
	return b[o] | (b[o + 1] << 8)

static func _u32(b: PackedByteArray, o: int) -> int:
	return b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24)

# XORs 16-bit words with the LCRNG stream (the same call encrypts and decrypts).
static func _crypt(data: PackedByteArray, seed: int) -> PackedByteArray:
	var out = data.duplicate()
	for i in range(0, data.size() - 1, 2):
		seed = (seed * 0x41C64E6D + 0x6073) & 0xFFFFFFFF
		var w = _u16(data, i) ^ (seed >> 16)
		out[i] = w & 0xFF
		out[i + 1] = w >> 8
	return out

# raw: 136 bytes (box) or 220/236 bytes (party). Returns {} when the data isn't a valid Pokemon.
# {pid, species, form, item, moves: [ids], met_location, egg, level (party only), hp, max_hp}
static func decode(raw: PackedByteArray, generation: int) -> Dictionary:
	if raw.size() < 136:
		return {}
	var pid = _u32(raw, 0)
	var checksum = _u16(raw, 6)
	if pid == 0 and checksum == 0:
		return {}
	var body = _crypt(raw.slice(8, 136), checksum)
	var sum = 0
	for i in range(0, 128, 2):
		sum += _u16(body, i)
	if (sum & 0xFFFF) != checksum:
		return {}
	var order: String = BLOCK_ORDERS[((pid & 0x3E000) >> 13) % 24]
	var blocks = {}
	for i in 4:
		blocks[order[i]] = body.slice(i * 32, i * 32 + 32)
	var a: PackedByteArray = blocks.A
	var b: PackedByteArray = blocks.B
	var d: PackedByteArray = blocks.D
	var species = _u16(a, 0)
	if species == 0 or species > 1000:
		return {}
	var moves = []
	for i in 4:
		var move = _u16(b, i * 2)
		if move > 0:
			moves.append(move)
	# Met location: Gen 5 and Diamond/Pearl at 0x80; Platinum/HGSS put their new places at 0x46.
	var met = _u16(d, 0x18)
	if generation == 4 and _u16(b, 0x1E) != 0:
		met = _u16(b, 0x1E)
	var mon = {
		"pid": pid,
		"species": species,
		"form": b[0x18] >> 3,
		"item": _u16(a, 2),
		"exp": _u32(a, 8),
		"moves": moves,
		"met_location": met,
		"egg": (_u32(b, 0x10) >> 30) & 1 == 1,
	}
	if raw.size() >= 220:
		var stats = _crypt(raw.slice(136, raw.size()), pid)
		mon.level = stats[4]
		mon.hp = _u16(stats, 6)
		mon.max_hp = _u16(stats, 8)
	return mon

static func from_hex(text: String) -> PackedByteArray:
	return text.hex_decode()
