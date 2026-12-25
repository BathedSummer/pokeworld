"""Peek at BG parts: dump magic/strings/container signatures (research helper)."""
import sys
import struct
import re

sys.path.insert(0, "tools/usum")
import wc_garc

TEX_SIG = bytes.fromhex("13120415")


def strings(data, min_len=4):
    return [m.group().decode("ascii", "replace") for m in re.finditer(rb"[\x20-\x7e]{%d,}" % min_len, data)]


def walk_bg(data, depth=0, label="bg", limit=None):
    ind = "  " * depth
    cnt = struct.unpack_from("<H", data, 2)[0] if len(data) >= 4 else 0
    print(f"{ind}{label}: len={len(data)} head={data[:16].hex(' ')} tag={data[:2]!r} cnt={cnt}")
    if data[:2] == b"BG" and 0 < cnt < 32:
        offs = [struct.unpack_from("<I", data, 4 + 4 * k)[0] for k in range(cnt + 1)]
        print(f"{ind}  offs={[hex(o) for o in offs]}")
        for k in range(cnt):
            p = data[offs[k]:offs[k + 1]]
            if not p:
                print(f"{ind}  part{k}: <empty>")
                continue
            texpos = [m.start() for m in re.finditer(re.escape(TEX_SIG), p)]
            print(f"{ind}  part{k}: len={len(p)} head={p[:16].hex(' ')} texsig={texpos[:5]} tga={len(re.findall(rb'.tga', p))} strs={strings(p, 6)[:6]}")
            if depth < 2 and p[:2] == b"BG" and not texpos:
                walk_bg(p, depth + 1, f"part{k}", limit)
    return


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else "a/0/8/6"
    slot = int(sys.argv[2]) if len(sys.argv) > 2 else 1
    cci = wc_garc.Cci()
    g = wc_garc.parse_garc(cci.read(path))
    ex = wc_garc.garc_extract(g, slot)
    d = ex["data"]
    walk_bg(d, 0, f"{path}[{slot}]")
    texpos = [m.start() for m in re.finditer(re.escape(TEX_SIG), d)]
    print("texsig positions:", texpos[:20])


if __name__ == "__main__":
    main()
