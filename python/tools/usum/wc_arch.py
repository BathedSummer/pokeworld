"""Quick archive survey: GARC entry count + decompressed-head magic histogram (prefix LZ11 only)."""
import sys
import struct
import collections

sys.path.insert(0, "tools/usum")
import wc_garc


def lz11_prefix(comp: bytes, need: int = 256) -> bytes:
    """Decompress only the first `need` bytes (for magic sniffing)."""
    if not comp or comp[0] != 0x11:
        return comp[:need]
    size = comp[1] | (comp[2] << 8) | (comp[3] << 16)
    target = min(size, need)
    out = bytearray()
    p = 4
    while len(out) < target and p < len(comp):
        flags = comp[p]
        p += 1
        for i in range(8):
            if len(out) >= target:
                break
            if (flags & (0x80 >> i)) == 0:
                out.append(comp[p])
                p += 1
                continue
            b = comp[p]
            hi = b >> 4
            if hi == 0:
                length = ((b << 4) | (comp[p + 1] >> 4)) + 0x11
                disp = (((comp[p + 1] & 0x0F) << 8) | comp[p + 2]) + 1
                p += 3
            elif hi == 1:
                length = (((b & 0x0F) << 12) | (comp[p + 1] << 4) | (comp[p + 2] >> 4)) + 0x111
                disp = (((comp[p + 2] & 0x0F) << 8) | comp[p + 3]) + 1
                p += 4
            else:
                length = hi + 1
                disp = (((b & 0x0F) << 8) | comp[p + 1]) + 1
                p += 2
            if disp <= 0 or disp > len(out):
                break
            for _ in range(min(length, target - len(out))):
                out.append(out[-disp])
    return bytes(out)


def head_of(comp: bytes, need: int = 256) -> bytes:
    if comp[:1] == b"\x11":
        return lz11_prefix(comp, need)
    return comp[:need]


def survey(path: str):
    cci = wc_garc.Cci()
    blob = cci.read(path)
    g = wc_garc.parse_garc(blob)
    heads = collections.Counter()
    nonempty = 0
    first = []
    for e in g["entries"]:
        if not e["length"]:
            continue
        nonempty += 1
        start = g["data_offset"] + e["start"]
        comp = g["raw"][start:start + e["length"]]
        h = head_of(comp, 256)
        heads[h[:4].hex()] += 1
        if len(first) < 3:
            first.append((e["slot"], h[:32].hex()))
    print(f"{path}: count={g['count']} nonempty={nonempty} heads={dict(heads.most_common(10))} first={first}")


if __name__ == "__main__":
    for p in sys.argv[1:]:
        try:
            survey(p)
        except Exception as ex:
            print(p, "ERR", ex)
