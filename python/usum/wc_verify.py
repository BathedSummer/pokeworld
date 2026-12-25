#!/usr/bin/env python
"""World-Convert G1-2: scene.glb 结构校验器（stdlib）。

用法：python python/usum/wc_verify.py <cache_dir>     # 例如 .../usum/maps/area_3070
校验：GLB 头/分块、JSON 合法性、bufferView/accessor 边界、索引范围、POSITION min/max、
      PNG 图片签名与尺寸、与 conversion-report.json 的数字一致性。退出码 0=通过。
"""
from __future__ import annotations

import json
import struct
import sys
import zlib
from pathlib import Path

COMP_SIZE = {5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4}
TYPE_N = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}
FMT = {5120: "b", 5121: "B", 5122: "h", 5123: "H", 5125: "I", 5126: "f"}


def load_glb(path: Path):
    raw = path.read_bytes()
    magic, version, length = struct.unpack_from("<4sII", raw, 0)
    assert magic == b"glTF" and version == 2, "bad GLB header"
    assert length == len(raw), "GLB length mismatch"
    p = 12
    js = None
    binc = b""
    while p < len(raw):
        n, typ = struct.unpack_from("<I4s", raw, p)
        data = raw[p + 8:p + 8 + n]
        if typ == b"JSON":
            js = json.loads(data.decode("utf-8"))
        elif typ == b"BIN\x00":
            binc = data
        assert p + 8 + n <= len(raw), "chunk overruns file"
        p += 8 + n
    assert js is not None, "no JSON chunk"
    return js, binc


def accessor_values(g, binc, idx):
    a = g["accessors"][idx]
    bv = g["bufferViews"][a["bufferView"]]
    n = a["count"] * TYPE_N[a["type"]]
    comp = COMP_SIZE[a["componentType"]]
    off = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
    assert off + n * comp <= bv.get("byteOffset", 0) + bv["byteLength"], "accessor overruns bufferView"
    assert bv.get("byteOffset", 0) + bv["byteLength"] <= len(binc), "bufferView overruns buffer"
    return struct.unpack_from("<%d%s" % (n, FMT[a["componentType"]]), binc, off)


def png_dims(data: bytes):
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "bad PNG signature"
    w, h, depth, ctype = struct.unpack_from(">IIBB", data, 16)
    # 校验 IDAT 可解压且 size 正确
    p = 8
    idat = b""
    while p < len(data):
        n, tag = struct.unpack_from(">I4s", data, p)
        body = data[p + 8:p + 8 + n]
        if tag == b"IDAT":
            idat += body
        p += 12 + n
    raw = zlib.decompress(idat)
    assert len(raw) == h * (1 + w * 4), "PNG raw size mismatch"
    return w, h


def main(argv):
    cache = Path(argv[1])
    g, binc = load_glb(cache / "scene.glb")
    assert g["asset"]["version"] == "2.0"
    report = json.loads((cache / "conversion-report.json").read_text(encoding="utf-8"))
    tris = verts = 0
    gmin = [float("inf")] * 3
    gmax = [float("-inf")] * 3
    used_accessors = set()
    used_views = set()
    for mesh in g["meshes"]:
        for prim in mesh["primitives"]:
            attr = prim["attributes"]
            pos = accessor_values(g, binc, attr["POSITION"])
            vc = g["accessors"][attr["POSITION"]]["count"]
            for k in range(3):
                col = pos[k::3]
                gmin[k] = min(gmin[k], min(col))
                gmax[k] = max(gmax[k], max(col))
                a = g["accessors"][attr["POSITION"]]
                assert abs(min(col) - a["min"][k]) < 1e-3, "POSITION min mismatch %s" % mesh["name"]
                assert abs(max(col) - a["max"][k]) < 1e-3, "POSITION max mismatch %s" % mesh["name"]
            nrm = accessor_values(g, binc, attr["NORMAL"])
            for i in range(vc):
                ln = nrm[3 * i] ** 2 + nrm[3 * i + 1] ** 2 + nrm[3 * i + 2] ** 2
                assert 0.98 < ln < 1.02, "non-unit normal in %s" % mesh["name"]
            if "TEXCOORD_0" in attr:
                assert g["accessors"][attr["TEXCOORD_0"]]["count"] == vc
            idx = accessor_values(g, binc, prim["indices"])
            assert len(idx) % 3 == 0, "index count not multiple of 3"
            assert max(idx) < vc, "index out of range in %s" % mesh["name"]
            assert prim.get("material") is not None and prim["material"] < len(g["materials"])
            tris += len(idx) // 3
            verts += vc
            used_accessors.update(attr.values())
            used_accessors.add(prim["indices"])
    for mi, m in enumerate(g["materials"]):
        pbr = m["pbrMetallicRoughness"]
        if "baseColorTexture" in pbr:
            ti = pbr["baseColorTexture"]["index"]
            assert 0 <= ti < len(g.get("textures", [])), "bad texture index"
            src = g["textures"][ti]["source"]
            im = g["images"][src]
            bv = g["bufferViews"][im["bufferView"]]
            assert bv.get("byteOffset", 0) + bv["byteLength"] <= len(binc)
    img_dims = []
    for im in g.get("images", []):
        bv = g["bufferViews"][im["bufferView"]]
        data = binc[bv.get("byteOffset", 0):bv.get("byteOffset", 0) + bv["byteLength"]]
        img_dims.append(png_dims(data))
    # 数字一致性
    assert tris == report["triangleCount"], (tris, report["triangleCount"])
    assert verts == report["vertexCount"], (verts, report["vertexCount"])
    assert len(g["meshes"]) == report["meshCount"], (len(g["meshes"]), report["meshCount"])
    assert len(g["materials"]) == report["materialCount"], (len(g["materials"]), report["materialCount"])
    assert len(g.get("textures", [])) == report["textureCount"], (len(g.get("textures", [])), report["textureCount"])
    # 贴图文件存在
    for t in report["textures"]:
        p = cache / t["file"]
        assert p.is_file(), "missing texture file " + str(p)
        w, h = png_dims(p.read_bytes())
        assert (w, h) == (t["width"], t["height"]), "texture dims mismatch " + t["file"]
    meta = json.loads((cache / "meta.json").read_text(encoding="utf-8"))
    coll_path = cache / "collision.json"
    collision = json.loads(coll_path.read_text(encoding="utf-8")) if coll_path.is_file() else None
    walkable = json.loads((cache / "walkable.json").read_text(encoding="utf-8"))

    # ---- 展示空间（米）与 loader 兼容性（gdscript/usum/usum_map_loader.gd）
    for k in ("mapId", "displayName", "neighbors", "entrances", "spawn", "bgm", "encounterTable"):
        assert k in meta, "meta.json missing ADR-003 field " + k
    assert meta.get("units") == "meters", "meta.units != meters"
    tr = meta.get("transform") or {}
    scale = float(tr.get("scale", 0.0))
    offset = tr.get("offset") or []
    assert scale > 0 and len(offset) == 3, "meta.transform invalid"
    assert report.get("units") == "meters", "report.units != meters"
    assert report["transform"]["scale"] == scale and report["transform"]["offset"] == offset, "report/meta transform mismatch"
    for k in ("min", "max"):
        assert all(abs(a - b) < 1e-3 for a, b in zip(meta["bounds"][k], report["bounds"][k])), "meta/report bounds mismatch"
    for k in range(3):
        assert abs(gmin[k] - report["bounds"]["min"][k]) < 1e-3, "glb min != report.bounds.min"
        assert abs(gmax[k] - report["bounds"]["max"][k]) < 1e-3, "glb max != report.bounds.max"

    # collision.json 可缺省：缺省时 usum_map_loader 走 trimesh 回退，报告必须声明 mode=trimesh 且 boxCount=0
    boxes = []
    if collision is not None:
        boxes = collision.get("boxes")
        assert isinstance(boxes, list) and len(boxes) >= 1, "collision.json has no boxes"
        for b in boxes:
            assert len(b.get("center", [])) == 3 and len(b.get("size", [])) == 3, "collision box needs center/size[3]"
            assert all(float(s) > 0 for s in b["size"]), "collision box size must be > 0 for the loader"
            for i in range(3):
                assert abs(b["center"][i] - (b["min"][i] + b["max"][i]) / 2) < 1e-6
                assert abs(b["size"][i] - (b["max"][i] - b["min"][i])) < 1e-6
    else:
        assert report.get("collision", {}).get("mode") == "trimesh", "collision.json absent but report does not declare trimesh fallback"
    assert report.get("collision", {}).get("boxCount", 0) == len(boxes), "report collision.boxCount mismatch"

    wb = walkable.get("bounds")
    if isinstance(wb, dict):
        bx, bz = float(wb["min"][0]), float(wb["min"][1])
        bw, bh = float(wb["max"][0]) - bx, float(wb["max"][1]) - bz
    else:
        assert isinstance(wb, list) and len(wb) >= 4, "walkable.bounds must be [x,z,w,h]"
        bx, bz, bw, bh = (float(v) for v in wb[:4])
    assert bw > 0 and bh > 0, "walkable.bounds empty"
    sp = meta["spawn"]
    sx, sy, sz = float(sp["x"]), float(sp["y"]), float(sp["z"])
    assert bx - 1e-6 <= sx <= bx + bw + 1e-6 and bz - 1e-6 <= sz <= bz + bh + 1e-6, "spawn outside walkable bounds"
    assert gmin[0] - 1e-3 <= sx <= gmax[0] + 1e-3 and gmin[2] - 1e-3 <= sz <= gmax[2] + 1e-3, "spawn outside geometry"

    def in_rect(r, x, z):
        if isinstance(r, dict):
            return (r["min"][0] <= x <= r["max"][0] and r["min"][1] <= z <= r["max"][1])
        return (r[0] <= x <= r[0] + r[2] and r[1] <= z <= r[1] + r[3])

    for r in walkable.get("blocked", []) or []:
        assert not in_rect(r, sx, sz), "spawn lies inside a blocked rect"
    for r in walkable.get("water", []) or []:
        assert isinstance(r, list) and len(r) >= 4, "water rect malformed"

    print(json.dumps({
        "ok": True, "glbBytes": (cache / "scene.glb").stat().st_size,
        "triangles": tris, "vertices": verts, "meshes": len(g["meshes"]),
        "materials": len(g["materials"]), "textures": len(g.get("textures", [])),
        "imageDims": img_dims, "jsonChunk": "valid", "accessorBounds": "ok",
        "reportConsistency": "ok", "units": "meters", "loaderCompat": "ok",
        "bounds": {"min": gmin, "max": gmax}, "spawn": [sx, sy, sz],
        "collisionBoxes": len(boxes), "collisionMode": "trimesh" if collision is None else "boxes",
        "walkableBounds": [bx, bz, bw, bh],
    }, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print("用法：python python/usum/wc_verify.py <cache_dir>", file=sys.stderr)
        raise SystemExit(2)
    try:
        raise SystemExit(main(sys.argv))
    except FileNotFoundError as e:
        print(f"wc_verify: 缓存不完整或不存在：{e.filename or e}（先运行 wc_convert 重新生成）", file=sys.stderr)
        raise SystemExit(2)
    except AssertionError as e:
        print(f"wc_verify: 校验失败：{e}", file=sys.stderr)
        raise SystemExit(1)
