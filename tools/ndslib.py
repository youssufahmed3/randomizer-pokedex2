"""Tiny NDS helpers: file lookup, NARC, Gen 5 text."""
import struct

u32 = lambda b, o: struct.unpack_from('<I', b, o)[0]
u16 = lambda b, o: struct.unpack_from('<H', b, o)[0]
s32 = lambda b, o: struct.unpack_from('<i', b, o)[0]


class Rom:
    def __init__(self, path):
        self.data = open(path, 'rb').read()
        self.code = self.data[0x0C:0x10].decode()
        self.fnt = self.data[u32(self.data, 0x40):u32(self.data, 0x40) + u32(self.data, 0x44)]
        self.fat = self.data[u32(self.data, 0x48):u32(self.data, 0x48) + u32(self.data, 0x4C)]

    def arm9(self):
        return self.data[u32(self.data, 0x20):u32(self.data, 0x20) + u32(self.data, 0x2C)]

    def file_id(self, path):
        d = 0xF000
        parts = path.split('/')
        for depth, part in enumerate(parts):
            e = (d & 0xFFF) * 8
            p = u32(self.fnt, e)
            fid = u16(self.fnt, e + 4)
            nd = None
            while True:
                l = self.fnt[p]; p += 1
                if l == 0:
                    return -1
                name = self.fnt[p:p + (l & 0x7F)].decode(); p += l & 0x7F
                if l & 0x80:
                    sub = u16(self.fnt, p); p += 2
                    if name == part and depth < len(parts) - 1:
                        nd = sub; break
                else:
                    if name == part and depth == len(parts) - 1:
                        return fid
                    fid += 1
            d = nd
        return -1

    def file(self, path):
        fid = self.file_id(path)
        return self.data[u32(self.fat, fid * 8):u32(self.fat, fid * 8 + 4)]

    def narc(self, path):
        return parse_narc(self.file(path))


def parse_narc(narc):
    off = u16(narc, 12)
    btaf = gmif = None
    while off + 8 <= len(narc):
        magic = narc[off:off + 4]
        size = u32(narc, off + 4)
        if magic == b'BTAF': btaf = off
        elif magic == b'GMIF': gmif = off
        if size == 0: break
        off += size
    n = u16(narc, btaf + 8)
    base = gmif + 8
    return [narc[base + u32(narc, btaf + 12 + i * 8):base + u32(narc, btaf + 16 + i * 8)] for i in range(n)]


def gen5_texts(ds):
    """Decrypts a Gen 5 text file (first language section) -> list of strings."""
    n_entries = u16(ds, 2)
    sec = u32(ds, 12)
    out = []
    for j in range(n_entries):
        off = u32(ds, sec + 4 + j * 8)
        count = u16(ds, sec + 8 + j * 8)
        chars = [u16(ds, sec + off + k * 2) for k in range(count)]
        if not chars:
            out.append(''); continue
        key = chars[-1] ^ 0xFFFF
        for k in range(count - 1, -1, -1):
            chars[k] ^= key
            key = ((key >> 3) | (key << 13)) & 0xFFFF
        s = ''
        for c in chars:
            if c == 0xFFFF: break
            if c == 0xFFFE: s += '\n'; continue
            s += chr(c) if 20 < c < 0xF000 else ''
        out.append(s)
    return out


def blz_decompress(data):
    """Backward LZ (arm9 / overlays). Returns data unchanged if it isn't compressed."""
    if len(data) < 8:
        return data
    inc_len = u32(data, len(data) - 4)
    if inc_len == 0:
        return data
    hdr_len = data[len(data) - 5]
    enc_len = u32(data, len(data) - 8) & 0xFFFFFF
    if hdr_len < 8 or enc_len > len(data):
        return data
    pak_len = len(data)
    out = bytearray(data) + bytearray(inc_len)
    src = pak_len - hdr_len
    dst = pak_len + inc_len
    stop = pak_len - enc_len
    while src > stop:
        src -= 1; flags = data[src]
        for _ in range(8):
            if src <= stop:
                break
            if flags & 0x80:
                src -= 2
                b1 = data[src + 1]; b2 = data[src]
                n = (b1 >> 4) + 3
                disp = (((b1 & 0xF) << 8) | b2) + 3
                for _ in range(n):
                    dst -= 1
                    out[dst] = out[dst + disp]
            else:
                src -= 1; dst -= 1
                out[dst] = data[src]
            flags = (flags << 1) & 0xFF
    return bytes(out[:pak_len - enc_len]) + bytes(out[pak_len - enc_len:pak_len + inc_len]) if False else bytes(out)
