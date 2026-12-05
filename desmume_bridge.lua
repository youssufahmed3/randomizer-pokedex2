-- Randomized Pokedex <-> DeSmuME bridge (Gen 4 and Gen 5 Pokemon games).
-- Open in DeSmuME: Tools > Lua Scripting > New Lua Script Window > Browse > this file.
-- (DeSmuME needs lua51.dll next to its .exe for Lua scripting.)
--
-- Every half second this writes your party and PC boxes (raw, still encrypted, exactly as the
-- game stores them) to %TEMP%\randomizer_pokedex_live.txt. The pokedex app reads that file
-- and does all the decoding, so this script stays small and only reads memory.

local BRIDGE_VERSION = 1
local OUT = (os.getenv("TEMP") or os.getenv("TMP") or ".") .. "\\randomizer_pokedex_live.txt"
local PARTY_EVERY = 30   -- frames (60 per second)
local BOXES_EVERY = 150

-- US Gen 4 games keep the save data behind a pointer: {pointer, party offset}.
-- Other games/regions fall back to scanning RAM for the party.
local POINTERS = {
	CPUE = {0x02101D2C, 0xD094}, -- Platinum
	IPKE = {0x0211186C, 0xD088}, -- HeartGold
	IPGE = {0x0211186C, 0xD088}, -- SoulSilver
	ADAE = {0x02106FAC, 0xD2AC}, -- Diamond
	APAE = {0x02106FAC, 0xD2AC}, -- Pearl
}
-- PC boxes, from the start of the party list (the save data's layout):
-- {offset of the party in the general block, offset of box 1, box count, bytes per box}
local BOX_LAYOUT = {
	C = {0xA0, 0xCF30, 18, 30 * 136},     -- Platinum
	I = {0x98, 0xF700, 18, 0x1000},       -- HeartGold/SoulSilver
	A = {0x98, 0xC104, 18, 30 * 136},     -- Diamond/Pearl
	IR = {0x18E08, 0x400, 24, 0x1000},    -- Black/White (IRB/IRA), Black 2/White 2 (IRE/IRD)
}

local party_addr, code, last_scan, frame = nil, "", -10000, 0

local band, bxor, rshift
if bit then
	band, bxor, rshift = bit.band, bit.bxor, bit.rshift
else -- Plain Lua 5.1 fallbacks (slower, same results for 32-bit values)
	band = function(a, b)
		local r, m = 0, 1
		while a > 0 and b > 0 do
			if a % 2 == 1 and b % 2 == 1 then r = r + m end
			a, b, m = math.floor(a / 2), math.floor(b / 2), m * 2
		end
		return r
	end
	bxor = function(a, b)
		local r, m = 0, 1
		while a > 0 or b > 0 do
			if a % 2 ~= b % 2 then r = r + m end
			a, b, m = math.floor(a / 2), math.floor(b / 2), m * 2
		end
		return r
	end
	rshift = function(a, n) return math.floor(a / 2 ^ n) end
end

-- (a * b) mod 2^32 without losing precision in Lua's doubles
local function mul32(a, b)
	local alo, ahi = a % 65536, math.floor(a / 65536)
	local blo = b % 65536
	local bhi = math.floor(b / 65536)
	local mid = (alo * bhi + ahi * blo) % 65536
	return (alo * blo + mid * 65536) % 4294967296
end

local function game_code()
	local s = ""
	for i = 0, 3 do s = s .. string.char(memory.readbyte(0x027FFE0C + i)) end
	return s
end

local function is_gen5(code) return code:sub(1, 2) == "IR" end
local function mon_size(code) return is_gen5(code) and 220 or 236 end

-- A real Pokemon: its checksum matches its decrypted data.
local function valid_mon(addr)
	local pid = memory.readdword(addr)
	local chk = memory.readword(addr + 6)
	if pid == 0 and chk == 0 then return false end
	local seed, sum = chk, 0
	for i = 0, 63 do
		seed = (mul32(seed, 0x41C64E6D) + 0x6073) % 4294967296
		local w = bxor(memory.readword(addr + 8 + i * 2), rshift(seed, 16))
		sum = (sum + w) % 65536
	end
	return sum == chk
end

-- Party list header: u32 6 (capacity), u32 count, then the Pokemon.
local function party_ok(addr)
	if addr == nil or addr < 0x02000008 or addr >= 0x023FF000 then return false end
	local count = memory.readdword(addr - 4)
	if memory.readdword(addr - 8) ~= 6 or count < 1 or count > 6 then return false end
	local size = mon_size(code)
	for i = 0, count - 1 do
		if valid_mon(addr + i * size) then return true end
	end
	return false
end

local function scan_party(code)
	local size = mon_size(code)
	for addr = 0x02000000, 0x023F0000, 4 do
		if memory.readdword(addr) == 6 then
			local count = memory.readdword(addr + 4)
			if count >= 1 and count <= 6 and valid_mon(addr + 8) then
				return addr + 8
			end
		end
	end
	return nil
end

local function find_party()
	code = game_code()
	local p = POINTERS[code]
	if p then
		local base = memory.readdword(p[1])
		if base >= 0x02000000 and base < 0x02400000 and party_ok(base + p[2]) then
			return base + p[2]
		end
	end
	if party_ok(party_addr) then return party_addr end
	-- Scanning takes a moment: at most every 20 seconds (e.g. before you have a Pokemon)
	if frame - last_scan < 1200 then return nil end
	last_scan = frame
	return scan_party(code)
end

-- memory.readbyterange, always indexed from 1 (some emulator builds index from 0)
local function read_bytes(addr, len)
	local raw = memory.readbyterange(addr, len)
	if raw[0] == nil then return raw end
	local fixed = {}
	for i = 0, len - 1 do fixed[i + 1] = raw[i] end
	return fixed
end

local function hex(addr, len)
	local bytes = read_bytes(addr, len)
	local parts = {}
	for i = 1, len do parts[i] = string.format("%02x", bytes[i]) end
	return table.concat(parts)
end

local last_written, boxes_text = "", ""
local function box_lines()
	local layout = BOX_LAYOUT[code:sub(1, 2)] or BOX_LAYOUT[code:sub(1, 1)]
	if layout == nil or party_addr == nil then return "" end
	local start = party_addr - layout[1] + layout[2]
	local lines = {string.format("boxes %d %d", layout[3], 30)}
	for b = 0, layout[3] - 1 do
		local row = start + b * layout[4]
		local raw = read_bytes(row, 30 * 136)
		for s = 0, 29 do
			local o = s * 136
			-- Empty slots are all zero: skip them cheaply
			if raw[o + 1] + raw[o + 2] + raw[o + 3] + raw[o + 4] + raw[o + 7] + raw[o + 8] ~= 0 then
				local parts = {}
				for i = 1, 136 do parts[i] = string.format("%02x", raw[o + i]) end
				lines[#lines + 1] = string.format("B %d %s", b * 30 + s, table.concat(parts))
			end
		end
	end
	return table.concat(lines, "\n")
end

local function write_state()
	party_addr = find_party()
	-- The frame number makes every write new, so the app can tell the script is still running
	local lines = {string.format("bridge %d", BRIDGE_VERSION), "game " .. code, string.format("frame %d", frame)}
	if party_addr then
		local count = memory.readdword(party_addr - 4)
		local size = mon_size(code)
		lines[#lines + 1] = string.format("party %d %d", count, size)
		for i = 0, count - 1 do
			lines[#lines + 1] = "P " .. hex(party_addr + i * size, size)
		end
	else
		lines[#lines + 1] = "party 0 0"
	end
	if frame % BOXES_EVERY < PARTY_EVERY then
		boxes_text = box_lines()
	end
	local text = table.concat(lines, "\n") .. "\n" .. boxes_text .. "\nend\n"
	if text == last_written then return end
	-- Write a temp file, then swap it in, so the app never reads half a file
	local f = io.open(OUT .. ".tmp", "w")
	if f == nil then return end
	f:write(text)
	f:close()
	os.remove(OUT)
	os.rename(OUT .. ".tmp", OUT)
	last_written = text
end

print("Randomized Pokedex bridge running. Writing to " .. OUT)
while true do
	frame = frame + 1
	if frame % PARTY_EVERY == 0 then
		local ok, err = pcall(write_state)
		if not ok then print("bridge error: " .. tostring(err)) end
	end
	emu.frameadvance()
end
