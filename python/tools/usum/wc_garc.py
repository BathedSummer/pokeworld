"""World-Convert 研究脚本：直接读 CCI 的 GARC v6 / LZ11（不依赖 pyctr）。

用法（CCI 路径：--cci 显式参数优先，其次环境变量 POKEWORLD_USUM_CCI；无硬编码，缺省报错）：
  set POKEWORLD_USUM_CCI=<CCI 路径>   （或每条命令加 --cci <CCI 路径>）
  uv run python tools/usum/wc_garc.py list <garc_path> [lo] [hi]   # 列出条目
  uv run python tools/usum/wc_garc.py extract <garc_path> <slot> <out_file>
  uv run python tools/usum/wc_garc.py dump <garc_path> <slot> [bytes]

RomFS 文件清单（romfs_data_base + files[]）默认读仓库内
docs/usum/evidence/usum-inventory.json（可用 --inventory 覆盖）；不依赖 %TEMP%。
清单缺失时用 tools/usum/usum_probe.py <CCI> <inventory.json> 从 CCI 重新生成。

实测 GARC v6（USUM a/0/8/6）：
  header 0x24：CRAG | header_size=0x24 | byte_order=FEFF | version=0x0600 | ... |
               data_offset@0x10 | file_size@0x14 | garc_size@0x18? | ... | OTAF@header_size
  OTAF：magic,len,count,0xFFFF + count*u32(条目偏移)
  BTAF：magic,len,count,? + count * 16 字节 [bits,start,end,length]
        start/end 是数据区（data_offset 起）内的跨度，length 是其中压缩流长度
  LZ11：首字节 0x11 + 3 字节解压长度；标志位 1=回溯块；3 种长度/位移编码。

CCI 偏移来自 docs/usum/evidence/usum-inventory.json（RomFS 文件基址 0x64E420）。
只读 ROM；输出只写调用者指定路径（临时目录 / 缓存），绝不写入仓库。
"""
from __future__ import annotations

import json
import os
import struct
import sys
from pathlib import Path

def _find_repo_root(start: Path) -> Path:
    """向上找仓库根（含 docs/usum/evidence/usum-inventory.json）；兼容 python/tools/usum 与旧 tools/usum 布局。"""
    for p in (start, *start.parents):
        if (p / "docs" / "usum" / "evidence" / "usum-inventory.json").is_file():
            return p
    return start.parents[3] if len(start.parents) > 3 else start.parents[-1]


ROOT = _find_repo_root(Path(__file__).resolve().parent)
INVENTORY = ROOT / "docs" / "usum" / "evidence" / "usum-inventory.json"
CCI_ENV = "POKEWORLD_USUM_CCI"


def resolve_cci(explicit: str | Path | None = None) -> Path:
    """定位 USUM CCI：显式参数（--cci / Cci(path)）> 环境变量 POKEWORLD_USUM_CCI。没有硬编码路径。"""
    cand = explicit or os.environ.get(CCI_ENV)
    if not cand:
        raise SystemExit(
            "未指定 USUM CCI。请用 --cci <路径> 或环境变量 POKEWORLD_USUM_CCI=<路径> 指定只读的 USUM CCI 文件。")
    p = Path(cand).expanduser()
    if not p.is_file():
        raise SystemExit(f"USUM CCI 不存在：{p}（用 --cci 或环境变量 POKEWORLD_USUM_CCI 指定）")
    return p


def load_inventory(path: str | Path | None = None) -> dict:
    """读取仓库内的 RomFS 文件清单（docs/usum/evidence/usum-inventory.json）。

    不依赖 %TEMP% 或任何其它机器的残留文件。若清单缺失，用 usum_probe.py 从 CCI 重新生成
    （见报错指引）。清单记录了 RomFS 文件基址与 747 个文件的 offset/size，是定位 GARC 的前提。
    """
    p = Path(path) if path else INVENTORY
    if not p.is_file():
        raise SystemExit(
            f"缺少 RomFS 文件清单：{p}\n"
            f"  · 它由 tools/usum/usum_probe.py 从合法持有的 CCI 生成（不依赖 %TEMP% 残留）：\n"
            f"    uv run --with pyctr python tools/usum/usum_probe.py <CCI路径> \"{INVENTORY}\"\n"
            f"  · 或用 --inventory <路径> 指定另一份 usum-inventory.json（需同结构：romfs_data_base + files[]）")
    return json.loads(p.read_text(encoding="utf-8"))


def lz11_decompress(data: bytes) -> bytes:
    """LZ11 解压（按社区 lz11.c 实现；3 种回溯编码）。"""
    if len(data) < 4 or data[0] != 0x11:
        raise ValueError("not LZ11 (first byte != 0x11)")
    size = data[1] | (data[2] << 8) | (data[3] << 16)
    out = bytearray()
    p = 4
    while len(out) < size:
        flags = data[p]
        p += 1
        for i in range(8):
            if len(out) >= size:
                break
            if (flags & (0x80 >> i)) == 0:
                out.append(data[p])
                p += 1
                continue
            b = data[p]
            hi = b >> 4
            if hi == 0:  # extended block
                length = ((b << 4) | (data[p + 1] >> 4)) + 0x11
                disp = (((data[p + 1] & 0x0F) << 8) | data[p + 2]) + 1
                p += 3
            elif hi == 1:  # extra extended block
                length = (((b & 0x0F) << 12) | (data[p + 1] << 4) | (data[p + 2] >> 4)) + 0x111
                disp = (((data[p + 2] & 0x0F) << 8) | data[p + 3]) + 1
                p += 4
            else:  # normal
                length = hi + 1
                disp = (((b & 0x0F) << 8) | data[p + 1]) + 1
                p += 2
            if disp > len(out) or disp <= 0:
                raise ValueError(f"bad LZ11 disp {disp} at out {len(out)}")
            for _ in range(length):
                out.append(out[-disp])
    return bytes(out[:size])


class Cci:
    def __init__(self, path: str | Path | None = None, inventory: str | Path | None = None):
        self.path = resolve_cci(path)          # 显式参数 > POKEWORLD_USUM_CCI；绝不硬编码
        inv = load_inventory(inventory)        # 仓库内清单；缺失时给出 usum_probe.py 指引
        self.inv = inv
        self.base = inv["romfs_data_base"]
        self.files = {f["path"]: f for f in inv["files"]}
        self._fp = None

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.close()

    def open(self):
        if self._fp is None:
            self._fp = self.path.open("rb")
        return self._fp

    def read(self, romfs_path: str, offset: int = 0, size: int | None = None) -> bytes:
        f = self.files.get(romfs_path)
        if f is None:
            raise KeyError(f"RomFS 文件 {romfs_path!r} 不在 inventory 中（共 {len(self.files)} 个文件）")
        if size is None:
            size = f["size"] - offset
        fp = self.open()
        fp.seek(self.base + f["offset"] + offset)
        return fp.read(size)

    def close(self):
        if self._fp:
            self._fp.close()
            self._fp = None


def parse_garc(data: bytes) -> dict:
    if data[:4] != b"CRAG":
        raise ValueError("not GARC")
    header_size = struct.unpack_from("<I", data, 4)[0]
    byte_order = struct.unpack_from("<H", data, 8)[0]
    ver_word = struct.unpack_from("<H", data, 0x0A)[0]
    data_off, file_size = struct.unpack_from("<II", data, 0x10)
    otaf_pos = header_size
    if data[otaf_pos:otaf_pos + 4] != b"OTAF":
        raise ValueError("no OTAF at header_size")
    otaf_len = struct.unpack_from("<I", data, otaf_pos + 4)[0]
    count = struct.unpack_from("<H", data, otaf_pos + 8)[0]
    btaf_pos = otaf_pos + otaf_len
    if data[btaf_pos:btaf_pos + 4] != b"BTAF":
        raise ValueError("no BTAF")
    btaf_len, btaf_count = struct.unpack_from("<IH", data, btaf_pos + 4)
    entries = []
    for i in range(count):
        bits, start, end, length = struct.unpack_from("<IIII", data, btaf_pos + 0x0C + i * 0x10)
        entries.append({"slot": i, "bits": bits, "start": start, "end": end, "length": length})
    return {
        "header_size": header_size, "byte_order": hex(byte_order),
        "version": f"{ver_word >> 8}.{ver_word & 0xFF}",
        "data_offset": data_off, "file_size": file_size,
        "count": count, "btaf_count": btaf_count, "entries": entries, "raw": data,
    }


def garc_extract(g: dict, slot: int) -> dict:
    e = g["entries"][slot]
    if e["length"] == 0:
        return {"slot": slot, "empty": True, "bits": e["bits"], "data": b""}
    raw = g["raw"]
    start = g["data_offset"] + e["start"]
    comp = raw[start:start + e["length"]]
    kind = "stored"
    if comp[:1] == b"\x11":
        out = lz11_decompress(comp)
        kind = "lz11"
    elif comp[:1] == b"\x10":
        raise ValueError("LZ10 not handled here")
    else:
        out = comp
    return {"slot": slot, "empty": False, "bits": e["bits"], "start": e["start"], "end": e["end"],
            "stored_len": e["end"] - e["start"], "comp_len": len(comp), "data": out, "kind": kind}


def ascii_strings(data: bytes, min_len: int = 4) -> list[str]:
    out, cur = [], bytearray()
    for b in data:
        if 32 <= b < 127:
            cur.append(b)
        else:
            if len(cur) >= min_len:
                out.append(cur.decode())
            cur = bytearray()
    if len(cur) >= min_len:
        out.append(cur.decode())
    return out


def _pop_opt(argv: list[str], name: str):
    """从 argv 中取出 `--name value` / `--name=value`，返回 (value|None, 剩余 argv)。"""
    out, val, i = [], None, 0
    while i < len(argv):
        a = argv[i]
        if a == name and i + 1 < len(argv):
            val = argv[i + 1]
            i += 2
            continue
        if a.startswith(name + "="):
            val = a.split("=", 1)[1]
            i += 1
            continue
        out.append(a)
        i += 1
    return val, out


def cli():
    # 用法：wc_garc.py <list|extract|dump> <garc_path> [...] [--cci <CCI>] [--inventory <json>]
    argv = sys.argv[1:]
    cci_path, argv = _pop_opt(argv, "--cci")
    inv_path, argv = _pop_opt(argv, "--inventory")
    if len(argv) < 2:
        raise SystemExit("用法: wc_garc.py <list|extract|dump> <garc_path> [...] [--cci CCI路径] [--inventory inventory.json]")
    cmd = argv[0]
    garc_path = argv[1]
    sys.argv = [sys.argv[0]] + argv  # 供下方 sys.argv[3]/[4] 读取
    cci = Cci(cci_path, inv_path)
    blob = cci.read(garc_path)
    g = parse_garc(blob)
    if cmd == "list":
        lo = int(sys.argv[3]) if len(sys.argv) > 3 else 0
        hi = int(sys.argv[4]) if len(sys.argv) > 4 else g["count"]
        print(json.dumps({k: g[k] for k in ("header_size", "byte_order", "version", "data_offset", "file_size", "count", "btaf_count")}))
        nonempty = 0
        for e in g["entries"]:
            if e["length"]:
                nonempty += 1
        print(f"nonempty={nonempty}/{g['count']}")
        for e in g["entries"][lo:hi]:
            if not e["length"]:
                continue
            r = garc_extract(g, e["slot"])
            d = r["data"]
            print(f"slot {e['slot']:5d} raw={r['comp_len']:>9d} out={len(d):>9d} kind={r['kind']} magic={d[:16].hex()} names={ascii_strings(d[:512], 6)[:4]}")
    elif cmd == "extract":
        slot = int(sys.argv[3])
        outp = Path(sys.argv[4])
        r = garc_extract(g, slot)
        outp.parent.mkdir(parents=True, exist_ok=True)
        outp.write_bytes(r["data"])
        print(f"slot {slot} -> {outp} ({len(r['data'])} B, kind={r['kind']})")
    elif cmd == "dump":
        slot = int(sys.argv[3])
        r = garc_extract(g, slot)
        d = r["data"]
        n = int(sys.argv[4]) if len(sys.argv) > 4 else 512
        print(f"slot {slot} out={len(d)} comp={r['comp_len']} kind={r['kind']}")
        for off in range(0, min(n, len(d)), 16):
            chunk = d[off:off + 16]
            print(f"{off:08x}  {chunk.hex(' '):<48}  {''.join(chr(c) if 32 <= c < 127 else '.' for c in chunk)}")
        print("strings:", ascii_strings(d, 5)[:80])


if __name__ == "__main__":
    cli()
