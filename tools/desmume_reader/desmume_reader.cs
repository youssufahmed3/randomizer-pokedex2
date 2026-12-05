// Randomized Pokedex: reads your party and PC boxes straight out of a running DeSmuME.
// Nothing runs inside the emulator, so it can't slow it down. The app starts this helper and reads what
// it writes (the same file format the old Lua bridge used): see live_link.gd.
//
// Build: run tools\desmume_reader\build.ps1. It compiles this with the C# compiler every Windows has and
// embeds the exe in desmume_reader_data.gd (a script, so every export carries it).
//
// Usage: desmume_reader <output file> <app process id>   (exits when the app does)

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

static class DesmumeReader
{
	[DllImport("kernel32.dll", SetLastError = true)]
	static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
	[DllImport("kernel32.dll")]
	static extern bool CloseHandle(IntPtr handle);
	[DllImport("kernel32.dll", SetLastError = true)]
	static extern bool ReadProcessMemory(IntPtr process, IntPtr address, byte[] buffer, IntPtr size, out IntPtr read);
	[DllImport("kernel32.dll")]
	static extern IntPtr VirtualQueryEx(IntPtr process, IntPtr address, out MemoryInfo info, IntPtr size);

	[StructLayout(LayoutKind.Sequential)]
	struct MemoryInfo
	{
		public IntPtr BaseAddress, AllocationBase;
		public uint AllocationProtect;
		public IntPtr RegionSize;
		public uint State, Protect, Type;
	}

	const uint PROCESS_VM_READ = 0x10, PROCESS_QUERY_INFORMATION = 0x400;
	const uint MEM_COMMIT = 0x1000, PAGE_READWRITE = 0x04;
	const int BRIDGE_VERSION = 4;
	const int RAM_SIZE = 0x400000;      // DS main RAM, 4 MB, at 0x02000000
	const uint RAM_START = 0x02000000;
	const int HEADER = 0x3FFE00;        // The game's cartridge header copy (0x027FFE00)

	// US Gen 4 games keep the save data behind a pointer: {pointer, party offset}.
	static readonly Dictionary<string, uint[]> Pointers = new Dictionary<string, uint[]> {
		{"CPUE", new uint[] {0x02101D2C, 0xD094}}, // Platinum
		{"IPKE", new uint[] {0x0211186C, 0xD088}}, // HeartGold
		{"IPGE", new uint[] {0x0211186C, 0xD088}}, // SoulSilver
		{"ADAE", new uint[] {0x02106FAC, 0xD2AC}}, // Diamond
		{"APAE", new uint[] {0x02106FAC, 0xD2AC}}, // Pearl
	};
	// PC boxes, from the start of the party list: {party offset in the general block, box 1 offset, boxes, bytes per box}
	static readonly Dictionary<string, int[]> BoxLayouts = new Dictionary<string, int[]> {
		{"C", new int[] {0xA0, 0xCF30, 18, 30 * 136}},     // Platinum
		{"I", new int[] {0x98, 0xF700, 18, 0x1000}},       // HeartGold/SoulSilver
		{"A", new int[] {0x98, 0xC104, 18, 30 * 136}},     // Diamond/Pearl
		{"IR", new int[] {0x18E08, 0x400, 24, 0x1000}},    // Black/White, Black 2/White 2
	};

	// The player's current map (zone) id, from the start of the party list. Gen 4: the save's location
	// record {map, warp, x, y, direction}, found in Platinum and HeartGold/SoulSilver RAM. Gen 5: the
	// trainer position block (save 0x19500) + 0x80, the party being at save 0x18E08 (PKHeX).
	// Keys: the game code's first 3, 2 or 1 letters (see Lookup).
	static readonly Dictionary<string, int> MapOffsets = new Dictionary<string, int> {
		{"C", 0x11E0},   // Platinum
		{"I", 0x119C},   // HeartGold/SoulSilver
		{"IR", 0x778},   // Black/White, Black 2/White 2
	};

	// The save's event flags (item balls picked up, hidden items found, story progress), from the start of
	// the party list, and how many bytes the app needs. Platinum: confirmed in RAM. HeartGold/SoulSilver:
	// right before the location record (pokeheartgold's save layout), checked against save states. Gen 5:
	// the event work block (BW save 0x20100, B2W2 0x1FF00) after its u16 vars (0x13E, 0x1AF) (PKHeX).
	static readonly Dictionary<string, int> FlagOffsets = new Dictionary<string, int> {
		{"C", 0xF4C},    // Platinum
		{"I", 0x1030},   // HeartGold/SoulSilver
		{"IRB", 0x7574}, {"IRA", 0x7574},  // Black/White
		{"IRE", 0x7456}, {"IRD", 0x7456},  // Black 2/White 2
	};
	const int FLAG_BYTES = 0x180;

	// The entry for the longest prefix of the game code (3, 2 then 1 letters) a table has.
	static bool Lookup<T>(Dictionary<string, T> table, string code, out T value)
	{
		for (int n = Math.Min(3, code.Length); n >= 1; n--)
			if (table.TryGetValue(code.Substring(0, n), out value)) return true;
		value = default(T);
		return false;
	}

	static IntPtr process = IntPtr.Zero;
	static int processId;
	static long ramAddress;             // Where DeSmuME keeps the DS's main RAM, in its own memory
	static byte[] ram = new byte[RAM_SIZE], lastRam = new byte[RAM_SIZE];
	static int partyOffset = -1;        // Offset in ram of the first party Pokemon, when found by searching
	static int writes;
	static DateTime nextFind = DateTime.MinValue;

	static int Main(string[] args)
	{
		if (args.Length < 2) return 1;
		output = args[0];
		int appPid = int.Parse(args[1]);
		while (true)
		{
			if (!IsRunning(appPid)) return 0;
			try { Tick(output); }
			catch (Exception) { Disconnect(); }
			Thread.Sleep(500);
		}
	}

	static bool IsRunning(int pid)
	{
		try { return !Process.GetProcessById(pid).HasExited; }
		catch (Exception) { return false; }
	}

	static string output;

	static void Disconnect()
	{
		// No file means "not connected" to the app
		if (ramAddress != 0 && output != null) try { File.Delete(output); } catch (Exception) { }
		if (process != IntPtr.Zero) CloseHandle(process);
		process = IntPtr.Zero;
		ramAddress = 0;
		partyOffset = -1;
	}

	static void Tick(string output)
	{
		if (process != IntPtr.Zero && !IsRunning(processId)) Disconnect();
		if (ramAddress == 0)
		{
			if (DateTime.Now < nextFind) return;
			nextFind = DateTime.Now.AddSeconds(3);
			if (!Connect()) return;
		}
		IntPtr read;
		if (!ReadProcessMemory(process, new IntPtr(ramAddress), ram, new IntPtr(RAM_SIZE), out read)
				|| read.ToInt64() != RAM_SIZE || !LooksLikeRam(ram, 0))
		{
			Disconnect(); // Closed, or a different game loaded
			return;
		}
		// Unchanged RAM means the emulator is paused: write nothing, so the app can say so
		if (Same(ram, lastRam)) return;
		Buffer.BlockCopy(ram, 0, lastRam, 0, RAM_SIZE);
		Write(output, Describe());
	}

	static bool Same(byte[] a, byte[] b)
	{
		for (int i = 0; i < a.Length; i += 8)
			if (BitConverter.ToInt64(a, i) != BitConverter.ToInt64(b, i)) return false;
		return true;
	}

	// ---- Finding DeSmuME and the DS's RAM inside it ----

	static bool Connect()
	{
		Disconnect();
		foreach (Process p in Process.GetProcesses())
		{
			if (p.ProcessName.IndexOf("desmume", StringComparison.OrdinalIgnoreCase) < 0) continue;
			IntPtr handle = OpenProcess(PROCESS_VM_READ | PROCESS_QUERY_INFORMATION, false, p.Id);
			if (handle == IntPtr.Zero) continue;
			long found = FindRam(handle);
			if (found != 0)
			{
				process = handle;
				processId = p.Id;
				ramAddress = found;
				Array.Clear(lastRam, 0, RAM_SIZE);
				return true;
			}
			CloseHandle(handle);
		}
		return false;
	}

	// A Pokemon game's RAM: its cartridge header copy at 0x027FFE00 ("POKEMON ..." and a game code), and
	// the cartridge chip ID the DS keeps at 0x027FF800, 0x027FF804 and 0x027FFC00. Other copies of the
	// header in DeSmuME's memory (the ROM file, its game list) don't have the chip IDs around them.
	static bool LooksLikeRam(byte[] buf, int start)
	{
		uint chip = BitConverter.ToUInt32(buf, start + 0x3FF800);
		if (chip == 0 || chip == 0xFFFFFFFF || BitConverter.ToUInt32(buf, start + 0x3FF804) != chip
				|| BitConverter.ToUInt32(buf, start + 0x3FFC00) != chip) return false;
		if (Encoding.ASCII.GetString(buf, start + HEADER, 8) != "POKEMON ") return false;
		for (int i = 0; i < 4; i++)
		{
			byte c = buf[start + HEADER + 12 + i];
			if (!((c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9'))) return false;
		}
		return true;
	}

	// Searches DeSmuME's writable memory for the DS RAM. A candidate counts when it also has a working save
	// pointer or a party. If there are several (frozen copies, like a savestate buffer), the live one is
	// the one that changes.
	static long FindRam(IntPtr handle)
	{
		List<long> found = FindRamCandidates(handle);
		if (found.Count <= 1) return found.Count == 1 ? found[0] : 0;
		List<byte[]> before = new List<byte[]>();
		foreach (long candidate in found) before.Add(ReadRam(handle, candidate));
		Thread.Sleep(250);
		for (int i = 0; i < found.Count; i++)
		{
			byte[] now = ReadRam(handle, found[i]);
			if (now != null && before[i] != null && !Same(now, before[i])) return found[i];
		}
		return found[0];
	}

	static byte[] ReadRam(IntPtr handle, long address)
	{
		byte[] buf = new byte[RAM_SIZE];
		IntPtr read;
		return ReadProcessMemory(handle, new IntPtr(address), buf, new IntPtr(RAM_SIZE), out read) ? buf : null;
	}

	static List<long> FindRamCandidates(IntPtr handle)
	{
		List<long> found = new List<long>();
		long address = 0;
		MemoryInfo info;
		byte[] marker = Encoding.ASCII.GetBytes("POKEMON ");
		int infoSize = Marshal.SizeOf(typeof(MemoryInfo));
		while (VirtualQueryEx(handle, new IntPtr(address), out info, new IntPtr(infoSize)) != IntPtr.Zero)
		{
			long regionStart = info.BaseAddress.ToInt64(), regionSize = info.RegionSize.ToInt64();
			if (info.State == MEM_COMMIT && info.Protect == PAGE_READWRITE && regionSize >= RAM_SIZE && regionSize < 0x40000000)
			{
				byte[] region = new byte[regionSize];
				IntPtr read;
				if (ReadProcessMemory(handle, info.BaseAddress, region, new IntPtr(regionSize), out read))
				{
					for (long i = HEADER; i + 16 <= region.LongLength; i += 4)
					{
						if (region[i] != marker[0] || region[i + 1] != marker[1]) continue;
						int start = (int)(i - HEADER);
						if (start + RAM_SIZE > region.LongLength || !LooksLikeRam(region, start)) continue;
						Buffer.BlockCopy(region, start, ram, 0, RAM_SIZE);
						partyOffset = -1;
						if (FindParty() >= 0) found.Add(regionStart + start);
					}
				}
			}
			address = regionStart + regionSize;
			if (regionSize <= 0 || address >= 0x7FFFFFFFFFFF) break;
		}
		return found;
	}

	// ---- Reading the game ----

	static uint U32(int offset) { return BitConverter.ToUInt32(ram, offset); }
	static ushort U16(int offset) { return BitConverter.ToUInt16(ram, offset); }
	static int Off(uint address) { return (int)(address - RAM_START); }
	static bool InRam(uint address, int length) { return address >= RAM_START && address + length <= RAM_START + RAM_SIZE; }

	static string Code() { return Encoding.ASCII.GetString(ram, HEADER + 12, 4); }
	static bool Gen5() { return Code().StartsWith("IR"); }
	static int MonSize() { return Gen5() ? 220 : 236; }

	// A real Pokemon: its checksum matches its decrypted data.
	static bool ValidMon(int o)
	{
		uint pid = U32(o);
		ushort checksum = U16(o + 6);
		if (pid == 0 && checksum == 0) return false;
		uint seed = checksum;
		int sum = 0;
		for (int i = 0; i < 64; i++)
		{
			seed = unchecked(seed * 0x41C64E6D + 0x6073);
			sum += U16(o + 8 + i * 2) ^ (int)(seed >> 16);
		}
		return (sum & 0xFFFF) == checksum;
	}

	// Party list header: u32 6 (capacity), u32 count, then the Pokemon.
	static bool PartyOk(int o, bool allowEmpty)
	{
		if (o < 8 || o + 6 * MonSize() > RAM_SIZE || U32(o - 8) != 6) return false;
		uint count = U32(o - 4);
		if (count > 6) return false;
		if (count == 0) return allowEmpty;
		for (int i = 0; i < count; i++)
			if (ValidMon(o + i * MonSize())) return true;
		return false;
	}

	// Offset of the first party Pokemon in ram, or -1.
	static int FindParty()
	{
		uint[] pointer;
		if (Pointers.TryGetValue(Code(), out pointer))
		{
			// Trust the pointer: an empty party (before your first Pokemon) is still the party
			uint save = U32(Off(pointer[0]));
			if (InRam(save + pointer[1] - 8, 8) && PartyOk(Off(save + pointer[1]), true)) return Off(save + pointer[1]);
			return -1;
		}
		if (partyOffset >= 0 && PartyOk(partyOffset, false)) return partyOffset;
		partyOffset = -1;
		for (int o = 0; o + 16 < RAM_SIZE; o += 4)
		{
			if (ram[o] == 6 && ram[o + 1] == 0 && ram[o + 2] == 0 && ram[o + 3] == 0 && ram[o + 4] >= 1 && ram[o + 4] <= 6
					&& PartyOk(o + 8, false))
			{
				partyOffset = o + 8;
				break;
			}
		}
		return partyOffset;
	}

	static string Hex(int offset, int length)
	{
		StringBuilder sb = new StringBuilder(length * 2);
		for (int i = 0; i < length; i++) sb.Append(ram[offset + i].ToString("x2"));
		return sb.ToString();
	}

	static string Describe()
	{
		string code = Code();
		int party = FindParty();
		int size = MonSize();
		StringBuilder sb = new StringBuilder();
		writes++;
		sb.Append("bridge ").Append(BRIDGE_VERSION).Append("\ngame ").Append(code).Append("\nframe ").Append(writes).Append('\n');
		int count = party >= 0 ? (int)U32(party - 4) : 0;
		int mapOffset;
		if (party >= 0 && Lookup(MapOffsets, code, out mapOffset) && party + mapOffset + 4 <= RAM_SIZE)
		{
			uint map = Gen5() ? BitConverter.ToUInt16(ram, party + mapOffset) : U32(party + mapOffset); // Gen 5: a u16
			if (map < 2000) sb.Append("map ").Append(map).Append('\n');
		}
		int flagOffset;
		if (party >= 0 && Lookup(FlagOffsets, code, out flagOffset) && party + flagOffset + FLAG_BYTES <= RAM_SIZE)
			sb.Append("flags ").Append(Hex(party + flagOffset, FLAG_BYTES)).Append('\n');
		sb.Append("party ").Append(count).Append(' ').Append(size).Append('\n');
		for (int i = 0; i < count; i++) sb.Append("P ").Append(Hex(party + i * size, size)).Append('\n');
		int[] layout;
		if (party >= 0 && (BoxLayouts.TryGetValue(code.Substring(0, 2), out layout) || BoxLayouts.TryGetValue(code.Substring(0, 1), out layout)))
		{
			int start = party - layout[0] + layout[1];
			if (start >= 0 && start + layout[2] * layout[3] <= RAM_SIZE)
			{
				sb.Append("boxes ").Append(layout[2]).Append(" 30\n");
				for (int b = 0; b < layout[2]; b++)
				{
					for (int s = 0; s < 30; s++)
					{
						int o = start + b * layout[3] + s * 136;
						if (U32(o) == 0 && U16(o + 6) == 0) continue; // Empty slot
						sb.Append("B ").Append(b * 30 + s).Append(' ').Append(Hex(o, 136)).Append('\n');
					}
				}
			}
		}
		sb.Append("end\n");
		return sb.ToString();
	}

	// Writes a temp file, then swaps it in, so the app never reads half a file.
	static void Write(string path, string text)
	{
		string temp = path + ".tmp";
		File.WriteAllText(temp, text, new UTF8Encoding(false));
		if (File.Exists(path)) File.Replace(temp, path, null);
		else File.Move(temp, path);
	}
}
