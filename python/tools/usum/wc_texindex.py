"""Research helper: build a name -> GARC slot index for field texture archive a/0/8/7.

Field texture container (0x15041213): u32 sig, u32 1, "texture\0", then header;
name at offset 40 (64 bytes, e.g. 'land01_plant_shadow.tga'), width u16 @104,
height u16 @106, format u16 @108, levels u16 @110, pixel payload at 128.

The index is cached under %TEMP%\\pokeworld-wc\\ (never in the repo).
"""
import json
import os
import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import wc_garc

CACHE = Path(os.environ.get("TEMP", ".")) / "pokeworld-wc" / "a087_index.json"


def u16(b, o):
    return struct.unpack_from("<H", b, o)[0]


def u32(b, o):
    return struct.unpack_from("<I", b, o)[0]


def ctext(b, o, n):
    raw = b[o:o + n]
    return raw.split(b"\0", 1)[0].decode("ascii", "replace")


def garc_path_raw(cci, path):
    """Read GARC without the full-file inventory (large archive)."""
    f = cci.files[path]
    fp = cci.open()
    fp.seek(cci.base + f["offset"])
    return fp.read(f["size"])


def build(force=False):
    if CACHE.exists() and not force:
        return json.loads(CACHE.read_text(encoding="utf-8"))
    cci = wc_garc.Cci()
    raw = garc_path_raw(cci, "a/0/8/7")
    g = wc_garc.parse_garc(raw)
    idx = {"garc": "a/0/8/7", "version": g["version"], "count": g["count"], "entries": {}}
    magics = {}
    names = {}
    for i, e in enumerate(g["entries"]):
        if not e["length"]:
            continue
        start = g["data_offset"] + e["start"]
        comp = raw[start:start + e["length"]]
        if comp[:1] == b"\x11":
            d = wc_garc.lz11_decompress(comp)
        else:
            d = comp
        magic = d[:4].hex()
        magics[magic] = magics.get(magic, 0) + 1
        if len(d) >= 128 and u32(d, 0) == 0x15041213:
            name = ctext(d, 40, 64)
            names[name] = {
                "slot": i, "width": u16(d, 104), "height": u16(d, 106),
                "format": u16(d, 108), "levels": u16(d, 110),
                "declared": len(d), "payload": u32(d, 24),
            }
    idx["entries"] = names
    idx["magics"] = magics
    CACHE.parent.mkdir(parents=True, exist_ok=True)
    CACHE.write_text(json.dumps(idx), encoding="utf-8")
    return idx


if __name__ == "__main__":
    idx = build("--force" in sys.argv)
    print("entries", len(idx["entries"]))
    print("magics", idx["magics"])
    for q in sys.argv[1:]:
        if q == "--force":
            continue
        hits = {k: v for k, v in idx["entries"].items() if q.lower() in k.lower()}
        print(q, "->", len(hits))
        for k, v in list(hits.items())[:20]:
            print("  ", k, v)
