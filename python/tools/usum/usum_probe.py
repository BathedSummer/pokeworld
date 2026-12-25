"""USUM CCI 研究探针（分析用，不是生产导入器）。

用法：
  python tools/usum_probe.py "D:\\Pokemon.onl\\精灵宝可梦：究极之日.cci" usum-inventory.json

依赖：pyctr（仅用于 RomFS 目录读取）。CCI 必须是已解密（NCCH NoCrypto 置位）的镜像；
生产导入器用 Java 自己解析，不依赖本脚本。
"""
from __future__ import annotations

import json
import struct
import sys
from pathlib import Path

from pyctr.type.romfs import RomFSReader


class Window:
    """让 pyctr 从 CCI 内某个偏移读 RomFS，避免碰 CCIReader 的加密初始化。"""

    def __init__(self, fp, start, size):
        self.fp = fp
        self.start = start
        self.size = size
        self.pos = 0

    def tell(self):
        return self.pos

    def seek(self, off, whence=0):
        p = off if whence == 0 else (self.pos + off if whence == 1 else self.size + off)
        self.pos = max(0, min(p, self.size))
        return self.pos

    def read(self, n=-1):
        if n is None or n < 0:
            n = self.size - self.pos
        n = max(0, min(n, self.size - self.pos))
        self.fp.seek(self.start + self.pos)
        b = self.fp.read(n)
        self.pos += len(b)
        return b

    def close(self):
        pass


def u16(b, o):
    return struct.unpack_from("<H", b, o)[0]


def u32(b, o):
    return struct.unpack_from("<I", b, o)[0]


def parse_header(fp, cci: Path):
    fp.seek(0x120)
    part_off, part_size = struct.unpack("<II", fp.read(8))
    ncch_off = part_off * 0x200
    fp.seek(ncch_off + 0x100)
    if fp.read(4) != b"NCCH":
        raise SystemExit("not an NCCH-based CCI")
    fp.seek(ncch_off + 0x150)
    product = fp.read(0x10).split(b"\0")[0].decode("ascii", "replace")
    fp.seek(ncch_off + 0x188)
    flags = fp.read(8)
    fp.seek(ncch_off + 0x1B0)
    romfs_rel, romfs_size_units = struct.unpack("<II", fp.read(8))
    return {
        "cci": str(cci),
        "size": cci.stat().st_size,
        "ncch_offset": ncch_off,
        "partition_size": part_size * 0x200,
        "product_code": product,
        "ncch_flags": flags.hex(),
        "nocrypto": bool(flags[7] & 0x04),
        "crypto_method": flags[3],
        "romfs_offset": ncch_off + romfs_rel * 0x200,
        "romfs_size": romfs_size_units * 0x200,
    }


def read_tree(reader):
    root = reader._tree_root["contents"]
    out = {}

    def walk(entry, path):
        if entry["type"] == "file":
            out[path] = (entry.get("offset", 0), entry.get("size", 0))
        else:
            for name, child in entry.get("contents", {}).items():
                walk(child, f"{path}/{name}")

    for name, child in root.items():
        walk(child, name)
    return out


def garc_info(fp, base, file_off, file_size):
    fp.seek(base + file_off)
    head = fp.read(0x24)
    if len(head) < 0x24 or head[:4] != b"CRAG":
        return None
    header_size = u32(head, 4)
    data_off = u32(head, 0x10)
    fp.seek(base + file_off + header_size)
    otaf = fp.read(12)
    if otaf[:4] != b"OTAF":
        return None
    otaf_len, count = u32(otaf, 4), u16(otaf, 8)
    btaf_abs = base + file_off + header_size + otaf_len
    fp.seek(btaf_abs)
    btaf = fp.read(12)
    if btaf[:4] != b"BTAF":
        return None
    # 每条 entry 的 BTAF 位置 = BTAF 块起点 + BTAF.rel(0xC+i*4) + 0xC
    nonempty = 0
    for i in range(count):
        fp.seek(btaf_abs + 0xC + i * 4)
        rel = u32(fp.read(4), 0)
        fp.seek(btaf_abs + rel + 0xC)
        bits = u32(fp.read(4), 0)
        if bits:
            nonempty += 1
    return {
        "entries": count,
        "nonempty": nonempty,
        "data_offset": data_off,
        "file_size": file_size,
    }


def main():
    cci = Path(sys.argv[1] if len(sys.argv) > 1 else r"D:\Pokemon.onl\精灵宝可梦：究极之日.cci")
    out_path = Path(sys.argv[2] if len(sys.argv) > 2 else "usum-inventory.json")
    with cci.open("rb") as fp:
        meta = parse_header(fp, cci)
        if not meta["nocrypto"]:
            raise SystemExit("CCI 的 NCCH NoCrypto 未置位：本探针不处理加密镜像")
        reader = RomFSReader(Window(fp, meta["romfs_offset"], meta["romfs_size"]), closefd=False)
        tree = read_tree(reader)
        base = meta["romfs_offset"] + reader.data_offset
        meta["romfs_data_base"] = base
        meta["file_count"] = len(tree)
        meta["file_bytes"] = sum(size for _, size in tree.values())
        meta["files"] = [
            {"path": path, "size": size, "offset": off}
            for path, (off, size) in sorted(tree.items())
        ]
        garcs = []
        for path, (off, size) in sorted(tree.items()):
            info = garc_info(fp, base, off, size)
            if info:
                garcs.append({"path": path, **info})
        meta["garc_count"] = len(garcs)
        meta["garcs"] = garcs
    out_path.write_text(json.dumps(meta, ensure_ascii=False, indent=2), encoding="utf-8")
    print(json.dumps({k: meta[k] for k in (
        "product_code", "nocrypto", "romfs_offset", "romfs_size",
        "file_count", "file_bytes", "garc_count", "romfs_data_base"
    )}, ensure_ascii=False, indent=2))
    print(f"wrote {out_path}")


if __name__ == "__main__":
    main()
