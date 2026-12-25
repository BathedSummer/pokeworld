"""Research probe: dump BG container + GFModel section structure of a/0/8/6 slots.

Usage: uv run python tools/usum/wc_inspect.py <slot> [--dump]
No ROM data is written into the repo; only structure info goes to stdout.
"""
import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import wc_garc


def u32(b, o):
    return struct.unpack_from("<I", b, o)[0]


def u16(b, o):
    return struct.unpack_from("<H", b, o)[0]


def f32(b, o):
    return struct.unpack_from("<f", b, o)[0]


def ctext(b, o, n):
    raw = b[o:o + n]
    return raw.split(b"\0", 1)[0].decode("ascii", "replace")


def parse_container(b, off=0):
    """Generic 'BG'/'PC'/'SM'-style container: tag[2] u16 count, count+1 u32 offsets."""
    tag = b[off:off + 2].decode("ascii", "replace")
    count = u16(b, off + 2)
    table = off + 4 + 4 * (count + 1)
    offs = [u32(b, off + 4 + 4 * i) for i in range(count + 1)]
    return tag, count, offs, table


def walk_model_sections(b, base):
    """Walk GFModel sections starting at base (signature 0x15122117)."""
    sig = u32(b, base)
    secs = []
    pos = base + 16
    while pos + 16 <= len(b):
        kind = ctext(b, pos, 8)
        if not kind:
            break
        size = u32(b, pos + 8)
        total = size + 16
        secs.append((kind, pos, size, total))
        pos += total
        if pos > len(b):
            break
    return sig, secs, pos


def model_names(b, base):
    """Read the 4 name tables (shader, texture, material, mesh) after the gfmodel section."""
    sig, secs, _ = walk_model_sections(b, base)
    gf_end = secs[0][1] + secs[0][3]
    pos = base + 32
    out = []
    for t in range(4):
        if pos + 4 > gf_end:
            break
        cnt = u32(b, pos)
        pos += 4
        tab = []
        for i in range(cnt):
            h = u32(b, pos)
            name = ctext(b, pos + 4, 64)
            tab.append((h, name))
            pos += 68
        out.append((pos, tab))
    return out, pos


def main():
    slot = int(sys.argv[1]) if len(sys.argv) > 1 else 1
    cci = wc_garc.Cci()
    full = wc_garc.parse_garc(cci.read("a/0/8/6"))
    ex = wc_garc.garc_extract(full, slot)
    data = ex["data"]
    print(f"slot {slot}: kind={ex['kind']} comp_len={ex['comp_len']} stored_len={ex['stored_len']}")
    print(f"slot {slot}: decompressed {len(data)} B head={data[:16].hex(' ')}")
    tag, count, offs, table = parse_container(data)
    print(f"container tag={tag!r} count={count} header={table:#x} offs={[hex(o) for o in offs]}")
    parts = []
    start = offs[0]
    for i in range(count):
        end = offs[i + 1]
        parts.append(data[start:end])
        start = end
    for i, p in enumerate(parts):
        print(f"part{i}: {len(p)} B head={p[:16].hex(' ')}")
    # part0: model
    for i, p in enumerate(parts):
        if len(p) >= 16 and u32(p, 0) == 0x15122117:
            sig, secs, endpos = walk_model_sections(p, 0)
            print(f"part{i}: GFModel sig={sig:#x} sections={[(k, hex(o), s, t) for k, o, s, t in secs]} end={endpos:#x} partlen={len(p):#x}")
            for k, o, s, t in secs:
                print(f"   {k} @ {o:#x} size={s:#x} total={t:#x}")
            names, npos = model_names(p, 0)
            for ti, (p2, tab) in enumerate(names):
                print(f"   names[{ti}] @ {p2:#x}: {len(tab)}")
                for h, nm in tab:
                    print(f"      {h:08x} {nm!r}")
            if secs and secs[0][0] == "gfmodel":
                gf_sec = secs[0]
                gf_end = gf_sec[1] + gf_sec[3]
                pos = npos
                print(f"   after names pos={pos:#x} gf_end={gf_end:#x}")
                print("   bounds:", [round(f32(p, pos + 4 * j), 3) for j in range(24)])
                pos += 96
                a, c = u32(p, pos), u32(p, pos + 4)
                print(f"   opaque a={a:#x} c={c:#x} pos={pos:#x}")
                pos += 16 + a + c
                print(f"   bones={u32(p, pos)} @ {pos:#x}")
    # nested containers inside parts
    for i, p in enumerate(parts):
        if len(p) > 8 and p[:2] in (b"BG", b"PC", b"SM", b"CM"):
            tag2, c2, o2, t2 = parse_container(p)
            print(f"part{i}: nested container tag={tag2} count={c2} offs={[hex(x) for x in o2]}")


if __name__ == "__main__":
    main()
