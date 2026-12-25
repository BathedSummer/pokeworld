"""Scan all entries of a GARC: collect head magic counts + container signature hits."""
import sys
import struct
import collections

sys.path.insert(0, "tools/usum")
import wc_garc

SIGS = {
    "GFTexture": bytes.fromhex("13120415"),
    "GFModel": bytes.fromhex("17211215"),
    "GFLT_141205": bytes.fromhex("00051214"),
    "FLIM": b"FLIM",
    "BG": b"BG\x00\x00",
}


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else "a/0/8/6"
    cci = wc_garc.Cci()
    g = wc_garc.parse_garc(cci.read(path))
    heads = collections.Counter()
    hits = collections.defaultdict(list)
    total_raw = total_dec = 0
    for e in g["entries"]:
        if not e["length"]:
            continue
        ex = wc_garc.garc_extract(g, e["slot"])
        d = ex["data"]
        total_raw += e["length"]
        total_dec += len(d)
        heads[d[:4].hex()] += 1
        for name, sig in SIGS.items():
            if sig in d:
                hits[name].append(e["slot"])
    print(path, "raw", total_raw, "dec", total_dec, "entries", sum(1 for e in g["entries"] if e["length"]))
    print("head magics:", dict(heads.most_common(12)))
    for name in SIGS:
        s = hits[name]
        print(f"{name}: {len(s)} slots {s[:20]}")


if __name__ == "__main__":
    main()
