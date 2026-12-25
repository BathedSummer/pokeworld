#!/usr/bin/env python
"""World-Convert G1-2: USUM 区域包（a/0/8/2 BG 容器；PC/CM 亦可）→ scene.glb + 贴图 + 报告。

用法（不需要 pyctr，wc_garc 直接读 CCI）：
  set POKEWORLD_USUM_CCI=<CCI 路径>        （或用 --cci <CCI 路径>；脚本里没有硬编码路径）
  uv run python tools/usum/wc_convert.py --slot 3070 --map-id area_3070 \
      --display-name "Area 3070 (f0701ph0201_ev01)"
  # 默认输出：%APPDATA%/Godot/app_userdata/pokeworld/usum/maps/<mapId>
  #           （或 GODOT_USER_DIR=<user:// 目录> → <GODOT_USER_DIR>/usum/maps/<mapId>）；--out 可覆盖

产物（全部写到 --out，绝不在仓库内落数据）：
  scene.glb               glTF 2.0 二进制（几何 + 内嵌 PNG 贴图，**展示空间：米**）
  textures/<name>.png     解码后的贴图（3DS 瓦片/ETC1 → RGBA8888）
  collision.json          {boxes:[{center,size}]}（usum_map_loader 兼容，归一化米）
  walkable.json           {bounds:[x,z,w,h], water:[], blocked:[]}（usum_map_loader 兼容）
  meta.json               schemaVersion=1（ADR-003 字段 + units/sourceBounds/transform）
  conversion-report.json  ADR-003 §2 字段齐全的转换报告（含 sourceBounds/transform/units）

坐标：展示空间 = (源坐标 - offset) * scale；offset = 源 AABB 的 [中心X, 地面minY, 中心Z]，
scale 默认 1/8（XZ 最大跨度超过 100 m 时改为 100/跨度，并写进 transform.rule）。
spawn 在展示空间里是 (0,0,0)（= 源 AABB XZ 中心、地面）。源坐标/变换参数都保留在 meta/report 里。

格式依据：tools/usum/wc_parse.py 头注释；与 USUM-Studio 源码交叉验证。
"""
from __future__ import annotations

import argparse
import datetime as _dt
import json
import math
import os
import struct
import sys
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import wc_garc as G  # noqa: E402
import wc_parse as P  # noqa: E402

TOOL_NAME = "pokeworld-world-convert"
TOOL_VERSION = "0.1.0"

# 不导出为可见几何的材质/子网格（天空盒/背景壳）：仍进报告，可关。
DEFAULT_SKIP_MATERIALS = ("all_world_rmbg",)

# 展示空间（米）归一化：源坐标 ×1/8（XZ 跨度上限 100 m，超出时按 100/跨度 收缩）→ 以 AABB 中心 XZ + 地面(minY) 为原点。
DISPLAY_SCALE = 1.0 / 8.0
DISPLAY_MAX_XZ_SPAN = 100.0
META_REQUIRED = ("mapId", "displayName", "neighbors", "entrances", "spawn", "bgm", "encounterTable")
BOX_MIN_SIZE = 0.05


def normalize_transform(src_min, src_max) -> dict:
    """源坐标 → 展示空间（米）：(p - offset) * scale，offset = [AABB 中心 X, 地面 min Y, AABB 中心 Z]。"""
    span = [src_max[i] - src_min[i] for i in range(3)]
    span_xz = max(span[0], span[2])
    scale = DISPLAY_SCALE
    rule = f"scale={DISPLAY_SCALE:g} (fixed 1/8)"
    if span_xz > 0 and span_xz * scale > DISPLAY_MAX_XZ_SPAN:
        scale = DISPLAY_MAX_XZ_SPAN / span_xz
        rule = (f"scale={scale:.6g} ({DISPLAY_MAX_XZ_SPAN:g}/maxXZSpan; fixed 1/8 would give "
                f"{span_xz * DISPLAY_SCALE:.1f} m > {DISPLAY_MAX_XZ_SPAN:g} m)")
    offset = [(src_min[0] + src_max[0]) / 2.0, src_min[1], (src_min[2] + src_max[2]) / 2.0]
    return {"scale": scale, "offset": offset, "sourceSpan": span,
            "rule": "display-space normalization: (p - offset) * scale; origin = AABB center XZ + ground (min Y); " + rule}


def default_maps_root() -> Path | None:
    """G1 缓存根目录推导：GODOT_USER_DIR（= user:// 目录，如 .../app_userdata/pokeworld）> %APPDATA%\\Godot\\app_userdata\\pokeworld。"""
    gud = os.environ.get("GODOT_USER_DIR")
    if gud:
        return Path(gud) / "usum" / "maps"
    appdata = os.environ.get("APPDATA")
    if appdata:
        return Path(appdata) / "Godot" / "app_userdata" / "pokeworld" / "usum" / "maps"
    return None


# --------------------------------------------------------------------------- PNG（stdlib）

def png_encode(rgba: bytes, w: int, h: int) -> bytes:
    if len(rgba) != w * h * 4:
        raise ValueError("rgba size mismatch")

    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    raw = bytearray()
    stride = w * 4
    for y in range(h):
        raw.append(0)
        raw += rgba[y * stride:(y + 1) * stride]
    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(bytes(raw), 9))
            + chunk(b"IEND", b""))


def safe_name(name: str) -> str:
    stem = name.rsplit(".", 1)[0] if "." in name else name
    out = "".join(c if (c.isalnum() or c in "_-.") else "_" for c in stem)
    return out or "texture"


# --------------------------------------------------------------------------- 单位容器（BG / PC / CM / ModelPack）

def container_split(blob: bytes):
    """BG/PC/CM 共用同一种表头：'BG'/'PC'/'CM' + u16 count + (count+1) 个 u32 偏移。"""
    if blob[:2] not in (b"BG", b"PC", b"CM") or len(blob) < 8:
        return None
    cnt = struct.unpack_from("<H", blob, 2)[0]
    if not (0 < cnt < 4096) or 4 + 4 * (cnt + 1) > len(blob):
        return None
    offs = [struct.unpack_from("<I", blob, 4 + 4 * i)[0] for i in range(cnt + 1)]
    if offs[0] != 0x80 or any(not (0 <= offs[i] <= offs[i + 1] <= len(blob)) for i in range(cnt)):
        return None
    return [(offs[i], offs[i + 1]) for i in range(cnt)]


def modelpack_resources(b: bytes):
    """ModelPack（CM 的 part0）：u32@0==0x10000；5 类计数@4；指针表@24；资源 = [name][addr] 定界。"""
    if len(b) < 24 or struct.unpack_from("<I", b, 0)[0] != 0x10000:
        return None
    counts = [struct.unpack_from("<I", b, 4 + 4 * i)[0] for i in range(5)]
    total = sum(counts)
    if total > 0x20000 or 24 + 4 * total > len(b):
        return None
    ptrs = [struct.unpack_from("<I", b, 24 + 4 * i)[0] for i in range(total)]
    ents = []
    for pos in ptrs:
        if not pos or pos + 2 > len(b):
            continue
        ln = b[pos]
        name = P.cstr(b[pos + 1:pos + 1 + ln])
        field = pos + 1 + ln
        if field + 4 > len(b):
            continue
        addr = struct.unpack_from("<I", b, field)[0]
        if not (0 < addr < len(b)):
            continue
        ents.append((addr, name))
    ents.sort()
    out = []
    for k, (addr, name) in enumerate(ents):
        end = ents[k + 1][0] if k + 1 < len(ents) else len(b)
        out.append((name, b[addr:end]))
    return out


def _unit_leaves(blob: bytes, path=(), depth=0):
    """展开一个单位（BG/PC/CM + ModelPack），产出 (path, leaf)。"""
    if len(blob) < 8:
        yield path, blob
        return
    parts = container_split(blob) if depth < 3 else None
    if parts is not None:
        tag = blob[:2].decode()
        for i, (a, b) in enumerate(parts):
            yield from _unit_leaves(blob[a:b], path + (f"{tag}[{i}]",), depth + 1)
        return
    res = modelpack_resources(blob)
    if res is not None:
        for i, (name, data) in enumerate(res):
            yield from _unit_leaves(data, path + (f"MP[{i}]:{name}",), depth + 1)
        return
    yield path, blob


def collect_unit(garc_blob: bytes, slot: int, tex_slot: int | None = None):
    """返回 (leaves, entry_info)。leaves=[(path, leaf_bytes)]，额外贴图槽并入并标 'texslot'。"""
    garc = G.parse_garc(garc_blob)
    ent = G.garc_extract(garc, slot)
    if ent.get("empty"):
        raise SystemExit(f"slot {slot} is empty")
    leaves = list(_unit_leaves(ent["data"]))
    info = {"garc": garc, "entry": ent, "containerTag": ent["data"][:2].decode("latin1")}
    if tex_slot is not None:
        ent2 = G.garc_extract(garc, tex_slot)
        if not ent2.get("empty"):
            for p, leaf in _unit_leaves(ent2["data"]):
                leaves.append((("texslot",) + p, leaf))
            info["textureSlot"] = tex_slot
    return leaves, info


# --------------------------------------------------------------------------- glTF

class GlbBuilder:
    def __init__(self):
        self.buf = bytearray()
        self.buffer_views = []
        self.accessors = []
        self.meshes = []
        self.nodes = []
        self.materials = []
        self.images = []
        self.textures = []
        self.samplers = []
        self._mat_index = {}
        self._tex_index = {}

    def _view(self, data: bytes, target: int | None = None) -> int:
        while len(self.buf) % 4:
            self.buf.append(0)
        off = len(self.buf)
        self.buf += data
        bv = {"buffer": 0, "byteOffset": off, "byteLength": len(data)}
        if target is not None:
            bv["target"] = target
        self.buffer_views.append(bv)
        return len(self.buffer_views) - 1

    def add_image(self, png: bytes) -> int:
        bv = self._view(png)
        self.images.append({"bufferView": bv, "mimeType": "image/png"})
        if not self.samplers:
            self.samplers.append({"magFilter": 9729, "minFilter": 9987, "wrapS": 10497, "wrapT": 10497})
        self.textures.append({"sampler": 0, "source": len(self.images) - 1})
        return len(self.textures) - 1

    def add_material(self, name: str, tex_index: int | None, extra: dict | None = None) -> int:
        if name in self._mat_index:
            return self._mat_index[name]
        mat = {
            "name": name,
            "doubleSided": True,
            "pbrMetallicRoughness": {"metallicFactor": 0.0, "roughnessFactor": 1.0},
        }
        if tex_index is not None:
            mat["pbrMetallicRoughness"]["baseColorTexture"] = {"index": tex_index}
        if extra:
            mat.update(extra)
        self.materials.append(mat)
        self._mat_index[name] = len(self.materials) - 1
        return self._mat_index[name]

    def _acc(self, bv: int, comp: int, count: int, typ: str, mn=None, mx=None) -> int:
        a = {"bufferView": bv, "componentType": comp, "count": count, "type": typ}
        if mn is not None:
            a["min"] = mn
            a["max"] = mx
        self.accessors.append(a)
        return len(self.accessors) - 1

    def add_submesh(self, name: str, positions, normals, uvs, colors, indices, material_index: int):
        vc = len(positions)
        pos_flat = [c for p in positions for c in p]
        bv = self._view(struct.pack("<%df" % len(pos_flat), *pos_flat), 34962)
        mn = [min(p[i] for p in positions) for i in range(3)]
        mx = [max(p[i] for p in positions) for i in range(3)]
        acc_pos = self._acc(bv, 5126, vc, "VEC3", mn, mx)
        attributes = {"POSITION": acc_pos}
        nrm_flat = [c for n in normals for c in n]
        bv = self._view(struct.pack("<%df" % len(nrm_flat), *nrm_flat), 34962)
        attributes["NORMAL"] = self._acc(bv, 5126, vc, "VEC3")
        if uvs is not None:
            uv_flat = [c for u in uvs for c in u]
            bv = self._view(struct.pack("<%df" % len(uv_flat), *uv_flat), 34962)
            attributes["TEXCOORD_0"] = self._acc(bv, 5126, vc, "VEC2")
        if colors is not None:
            col_flat = [c for col in colors for c in col]
            bv = self._view(struct.pack("<%df" % len(col_flat), *col_flat), 34962)
            attributes["COLOR_0"] = self._acc(bv, 5126, vc, "VEC4")
        if vc <= 65535:
            ib = struct.pack("<%dH" % len(indices), *indices)
            comp = 5123
        else:
            ib = struct.pack("<%dI" % len(indices), *indices)
            comp = 5125
        bv = self._view(ib, 34963)
        acc_idx = self._acc(bv, comp, len(indices), "SCALAR")
        prim = {"attributes": attributes, "indices": acc_idx, "material": material_index, "mode": 4}
        self.meshes.append({"name": name, "primitives": [prim]})
        return len(self.meshes) - 1

    def add_node(self, name: str, mesh: int | None = None, children=None) -> int:
        node = {"name": name}
        if mesh is not None:
            node["mesh"] = mesh
        if children:
            node["children"] = children
        self.nodes.append(node)
        return len(self.nodes) - 1

    def build(self, scene_name: str, root: int) -> bytes:
        gltf = {
            "asset": {"version": "2.0", "generator": f"{TOOL_NAME} {TOOL_VERSION}"},
            "scene": 0,
            "scenes": [{"name": scene_name, "nodes": [root]}],
            "nodes": self.nodes,
            "meshes": self.meshes,
            "materials": self.materials,
            "accessors": self.accessors,
            "bufferViews": self.buffer_views,
            "buffers": [{"byteLength": len(self.buf)}],
        }
        if self.images:
            gltf["images"] = self.images
            gltf["textures"] = self.textures
            gltf["samplers"] = self.samplers
        js = json.dumps(gltf, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        while len(js) % 4:
            js += b" "
        binc = bytes(self.buf)
        while len(binc) % 4:
            binc += b"\x00"
        total = 12 + 8 + len(js) + 8 + len(binc)
        out = bytearray()
        out += struct.pack("<4sII", b"glTF", 2, total)
        out += struct.pack("<I4s", len(js), b"JSON") + js
        out += struct.pack("<I4s", len(binc), b"BIN\x00") + binc
        return bytes(out)


# --------------------------------------------------------------------------- 几何工具

def compute_normals(positions, indices):
    acc = [[0.0, 0.0, 0.0] for _ in positions]
    for t in range(0, len(indices) - 2, 3):
        i0, i1, i2 = indices[t], indices[t + 1], indices[t + 2]
        p0, p1, p2 = positions[i0], positions[i1], positions[i2]
        e1 = (p1[0] - p0[0], p1[1] - p0[1], p1[2] - p0[2])
        e2 = (p2[0] - p0[0], p2[1] - p0[1], p2[2] - p0[2])
        nx = e1[1] * e2[2] - e1[2] * e2[1]
        ny = e1[2] * e2[0] - e1[0] * e2[2]
        nz = e1[0] * e2[1] - e1[1] * e2[0]
        for i in (i0, i1, i2):
            acc[i][0] += nx
            acc[i][1] += ny
            acc[i][2] += nz
    out = []
    for n in acc:
        ln = math.sqrt(n[0] * n[0] + n[1] * n[1] + n[2] * n[2])
        out.append([n[0] / ln, n[1] / ln, n[2] / ln] if ln > 1e-12 else [0.0, 1.0, 0.0])
    return out


def bbox(positions):
    return ([min(p[i] for p in positions) for i in range(3)],
            [max(p[i] for p in positions) for i in range(3)])


# --------------------------------------------------------------------------- 主流程

def convert(garc_path: str, slot: int, map_id: str, display_name: str, out_dir: Path,
            skip_materials=DEFAULT_SKIP_MATERIALS, include_all: bool = False,
            tex_slot: int | None = None, cci_path: str | None = None,
            inventory_path: str | None = None) -> dict:
    started = _dt.datetime.now(_dt.timezone.utc)
    failures = []
    warnings = []

    # ---- 1. GARC 条目（BG / PC / CM / ModelPack 统一展开，见 collect_unit）
    cci = G.Cci(cci_path, inventory_path)
    garc_blob = cci.read(garc_path)
    leaves, info = collect_unit(garc_blob, slot, tex_slot=tex_slot)
    garc = info["garc"]
    ent = info["entry"]
    garc_header = {k: garc[k] for k in ("header_size", "byte_order", "version", "data_offset", "count")}

    # ---- 2. 容器树
    textures = []            # [(name, dict)]
    tex_by_name = {}
    models = []               # [(path, leaf, parsed)]
    unknown_leaves = []
    shader_leaves = []
    for path, leaf in leaves:
        if len(leaf) >= 128 and struct.unpack_from("<I", leaf, 0)[0] == P.MODEL_MAGIC:
            try:
                models.append((path, leaf, P.parse_model(leaf)))
            except Exception as e:  # noqa: BLE001
                failures.append({"stage": "parse_model", "path": list(path), "error": str(e)})
            continue
        if P.is_texture_container(leaf):
            try:
                t = P.parse_texture_container(leaf)
                if t["name"] in tex_by_name:
                    warnings.append(f"duplicate texture name {t['name']} at {path} (kept first)")
                    continue
                textures.append(t)
                tex_by_name[t["name"]] = t
            except Exception as e:  # noqa: BLE001
                failures.append({"stage": "decode_texture", "path": list(path), "error": str(e)})
            continue
        if len(leaf) == 0:
            continue
        if len(leaf) >= 128 and struct.unpack_from("<I", leaf, 0)[0] == P.TEX_MAGIC:
            # 0x15041213 家族的 shader / 指令容器（无有效宽高，不是贴图）
            shader_leaves.append({"path": list(path), "bytes": len(leaf), "text": P.cstr(leaf[16:48])})
            continue
        unknown_leaves.append({"path": list(path), "bytes": len(leaf),
                               "magic": leaf[:4].hex() if len(leaf) >= 4 else "",
                               "text": P.cstr(leaf[16:48])})

    # ---- 3. 贴图 → PNG
    out_dir.mkdir(parents=True, exist_ok=True)
    tex_dir = out_dir / "textures"
    tex_dir.mkdir(parents=True, exist_ok=True)
    glb = GlbBuilder()
    tex_index_by_name = {}
    texture_report = []
    for t in textures:
        png = png_encode(t["rgba"], t["width"], t["height"])
        fname = safe_name(t["name"]) + ".png"
        (tex_dir / fname).write_bytes(png)
        idx = glb.add_image(png)
        tex_index_by_name[t["name"]] = idx
        texture_report.append({
            "name": t["name"], "file": f"textures/{fname}", "width": t["width"], "height": t["height"],
            "format": t["format_name"], "formatId": t["format"],
            "pngBytes": len(png), "pngSha256": __import__("hashlib").sha256(png).hexdigest()[:16],
        })

    # ---- 4. 模型 → glTF
    total_tris = 0
    total_verts = 0
    exported_meshes = 0
    skipped = []
    mesh_reports = []
    collision_boxes = []
    all_min = [float("inf")] * 3
    all_max = [float("-inf")] * 3
    used_materials = []
    missing_textures = []

    # 4a. 材质（先于网格处理，段顺序任意）
    for path, leaf, model in models:
        for kind, off, size in model["sections"]:
            if kind != "material":
                continue
            try:
                mat = P.parse_material(leaf[off:off + size])
            except Exception as e:  # noqa: BLE001
                failures.append({"stage": "parse_material", "error": str(e)})
                continue
            tex_name = None
            for u in mat["units"]:
                if u["slot"] == 0:
                    tex_name = u["texture"]
                    if (u["sx"], u["sy"], u["rot"], u["tx"], u["ty"]) != (1.0, 1.0, 0.0, 0.0, 0.0):
                        warnings.append(
                            f"material {mat['name']}: non-identity UV transform "
                            f"{(u['sx'], u['sy'], u['rot'], u['tx'], u['ty'])} not applied")
                    break
            tex_idx = tex_index_by_name.get(tex_name) if tex_name else None
            if tex_name and tex_idx is None:
                missing_textures.append({"material": mat["name"], "texture": tex_name})
            if mat["name"] not in glb._mat_index:
                glb.add_material(mat["name"], tex_idx)
                used_materials.append(mat["name"])

    # 4b. 收集子网格（源坐标），求全局包围盒
    pending = []
    src_min = [float("inf")] * 3
    src_max = [float("-inf")] * 3
    for path, leaf, model in models:
        for kind, off, size in model["sections"]:
            if kind != "mesh":
                continue
            try:
                subs = P.parse_mesh(leaf[off:off + size])
            except Exception as e:  # noqa: BLE001
                failures.append({"stage": "parse_mesh", "error": str(e)})
                continue
            for si, sm in enumerate(subs):
                mname = sm["material"]
                if (not include_all) and mname in skip_materials:
                    skipped.append({"material": mname, "triangles": sm["index_count"] // 3})
                    continue
                if mname not in glb._mat_index:
                    failures.append({"stage": "material_lookup", "error": f"submesh material {mname} has no material section"})
                    glb.add_material(mname, None)
                positions = sm["positions"]
                normals = sm["normals"]
                if any(n is None for n in normals):
                    normals = compute_normals(positions, sm["indices"])
                uvs = sm["uvs"] if all(u is not None for u in sm["uvs"]) else None
                mn, mx = bbox(positions)
                for i in range(3):
                    src_min[i] = min(src_min[i], mn[i])
                    src_max[i] = max(src_max[i], mx[i])
                pending.append({"material": mname, "positions": positions, "normals": normals, "uvs": uvs,
                                "colors": sm["colors"], "indices": sm["indices"],
                                "vertexCount": sm["vertex_count"], "bones": len(sm["palette"])})

    # 4c. 归一化到展示空间（米）
    if pending:
        transform = normalize_transform(src_min, src_max)
    else:
        src_min = src_max = [0.0, 0.0, 0.0]
        transform = {"scale": 1.0, "offset": [0.0, 0.0, 0.0], "sourceSpan": [0.0, 0.0, 0.0],
                     "rule": "no geometry; identity"}
        failures.append({"stage": "export", "error": "no geometry exported"})
    scale, offset = transform["scale"], transform["offset"]

    def _norm(p):
        return [(p[0] - offset[0]) * scale, (p[1] - offset[1]) * scale, (p[2] - offset[2]) * scale]

    # 4d. 写入 glb（归一化坐标；法线不受均匀缩放+平移影响）
    for rec in pending:
        positions = [_norm(p) for p in rec["positions"]]
        mn, mx = bbox(positions)
        gname = f"{map_id}_{exported_meshes:02d}_{rec['material']}"
        mi = glb.add_submesh(gname, positions, rec["normals"], rec["uvs"], rec["colors"],
                             rec["indices"], glb._mat_index[rec["material"]])
        glb.add_node(gname, mesh=mi)
        exported_meshes += 1
        tris = len(rec["indices"]) // 3
        total_tris += tris
        total_verts += rec["vertexCount"]
        for i in range(3):
            all_min[i] = min(all_min[i], mn[i])
            all_max[i] = max(all_max[i], mx[i])
        mesh_reports.append({"name": gname, "material": rec["material"], "triangles": tris,
                             "vertices": rec["vertexCount"], "bones": rec["bones"],
                             "min": mn, "max": mx})
        collision_boxes.append({"name": gname, "material": rec["material"], "min": mn, "max": mx})

    root_children = list(range(len(glb.nodes)))
    root = glb.add_node(scene_name_node(map_id), children=root_children)
    glb_bytes = glb.build(map_id, root)
    (out_dir / "scene.glb").write_bytes(glb_bytes)

    # ---- 5. 坐标范围 / spawn（归一化展示空间，米）
    if not mesh_reports:
        all_min, all_max = [0.0, 0.0, 0.0], [0.0, 0.0, 0.0]
    center = [(all_min[i] + all_max[i]) / 2 for i in range(3)]

    # ---- 6. collision / walkable（spike 占位）
    # collision.json —— usum_map_loader.extract_collision_boxes 兼容：{boxes:[{center,size[,rotation]}]}
    # 重要：per-submesh AABB 不能直接当盒子 —— 主地形 submesh 的 AABB 覆盖整张地图（且 spawn 在盒内），
    # 加载器会把它变成实心 StaticBody，玩家出生就被卡死/被挤出。spike 占位改为只给一块“地面板”：
    # 顶面 = 展示空间 y=0（= 源 min Y = 地面），覆盖全部 XZ 包围盒；墙体/台阶/坡面暂不碰撞。
    # （实测 Godot trimesh 回退对这张图也不可靠：面绕序不一致，75/88 个三角面法线朝下，射线打不到 y=0 地面。）
    slab_thickness = 0.5
    slab_center = [(all_min[0] + all_max[0]) / 2.0,
                   all_min[1] - slab_thickness / 2.0,
                   (all_min[2] + all_max[2]) / 2.0]
    slab_size = [max(all_max[0] - all_min[0], BOX_MIN_SIZE), slab_thickness,
                 max(all_max[2] - all_min[2], BOX_MIN_SIZE)]
    boxes = [{
        "name": "ground_slab", "type": "box",
        "center": slab_center, "size": slab_size,
        "halfExtents": [s / 2.0 for s in slab_size],
        "rotation": [0.0, 0.0, 0.0],
        "min": [slab_center[i] - slab_size[i] / 2.0 for i in range(3)],
        "max": [slab_center[i] + slab_size[i] / 2.0 for i in range(3)],
    }]
    submesh_aabbs = [{"name": b["name"], "material": b["material"],
                      "min": b["min"], "max": b["max"]} for b in collision_boxes]
    collision = {
        "schemaVersion": 1, "mapId": map_id, "units": "meters",
        "format": "usum_map_loader.extract_collision_boxes: {boxes:[{center,size[,rotation]}]}",
        "method": "spike placeholder: one ground slab box (top face at y=0 = source ground); walls/stairs/slopes are "
                  "NOT collided. Per-submesh AABBs are deliberately NOT emitted as boxes: the terrain submesh AABB "
                  "encloses the spawn and the whole map, so the loader's solid StaticBody would trap the player; "
                  "they are kept under debugSubmeshAabbs for reference.",
        "boxes": boxes,
        "debugSubmeshAabbs": submesh_aabbs,
    }
    (out_dir / "collision.json").write_text(json.dumps(collision, ensure_ascii=False, indent=1), encoding="utf-8")

    # walkable.json —— usum_map_loader.apply_walkable 兼容：{bounds: rect, water:[rect...], blocked:[rect...]}
    # rect 用 [x, z, w, h]（loader 的 _as_rect2 也接受 {min,max}）。
    areas = []
    for b in collision_boxes:
        areas.append({"name": b["name"], "material": b["material"],
                      "min": [b["min"][0], b["min"][2]], "max": [b["max"][0], b["max"][2]],
                      "yMin": b["min"][1], "yMax": b["max"][1]})
    prim = max(areas, key=lambda a: (a["max"][0] - a["min"][0]) * (a["max"][1] - a["min"][1])) if areas else None
    x0, x1 = all_min[0], all_max[0]
    z0, z1 = all_min[2], all_max[2]
    walkable = {
        "schemaVersion": 1, "mapId": map_id, "units": "meters",
        "format": "usum_map_loader.apply_walkable: bounds=[x,z,w,h]; water[]/blocked[] are rect lists [x,z,w,h]",
        "bounds": [x0, z0, max(x1 - x0, 0.0), max(z1 - z0, 0.0)],
        "water": [],
        "blocked": [],
        "method": "bounds = XZ bbox of exported geometry in normalized display space; water/blocked empty "
                  "(spike placeholder — zone blocking not decoded)",
        "areas": areas, "primary": prim["name"] if prim else None,
    }
    (out_dir / "walkable.json").write_text(json.dumps(walkable, ensure_ascii=False, indent=1), encoding="utf-8")

    # ---- 7. meta.json（ADR-003 字段齐全 + 展示空间信息）
    meta = {
        "schemaVersion": 1,
        "mapId": map_id,
        "displayName": display_name,
        "neighbors": [],
        "entrances": [],
        # 归一化原点 = 源 AABB 的 XZ 中心 + 地面（min Y）；spawn 在展示空间（米）里就是 (0,0,0)
        "spawn": {"x": 0.0, "y": 0.0, "z": 0.0},
        "spawnSource": "normalized origin: source AABB center XZ + ground (min Y); placeholder (no zone/area table decoded)",
        "bgm": "",
        "encounterTable": [],
        "units": "meters",
        "bounds": {"min": all_min, "max": all_max},
        "sourceBounds": {"min": src_min, "max": src_max, "units": "source model units"},
        "transform": {"scale": scale, "offset": offset, "rule": transform["rule"]},
        "source": {"romfs": garc_path, "entry": slot, "container": info["containerTag"],
                   "garcVersion": garc["version"]},
    }
    (out_dir / "meta.json").write_text(json.dumps(meta, ensure_ascii=False, indent=1), encoding="utf-8")

    # ---- 8. conversion-report.json
    report = {
        "schemaVersion": 1,
        "mapId": map_id,
        "status": "ok" if (mesh_reports and not failures) else ("partial" if mesh_reports else "failed"),
        "sourceRomfs": garc_path,
        "entryIndex": slot,
        "garc": garc_header,
        "entry": {"bits": ent["bits"], "start": ent["start"], "end": ent["end"], "storedBytes": ent["comp_len"],
                  "decompressedBytes": len(ent["data"]), "compression": ent["kind"]},
        "rawBytes": ent["comp_len"],
        "decompressedBytes": len(ent["data"]),
        "container": {"type": info["containerTag"], "textureSlot": tex_slot, "leaves": len(leaves),
                      "texturePackLeaves": len(textures), "modelLeaves": len(models),
                      "shaderLeaves": shader_leaves, "unknownLeaves": unknown_leaves},
        "triangleCount": total_tris,
        "vertexCount": total_verts,
        "meshCount": exported_meshes,
        "materialCount": len(used_materials),
        "textureCount": len(texture_report),
        "textures": texture_report,
        "materials": used_materials,
        "meshes": mesh_reports,
        "skippedMeshes": skipped,
        "missingTextures": missing_textures,
        "units": "meters",
        "bounds": {"min": all_min, "max": all_max, "units": "meters",
                   "note": "normalized display space: (source - offset) * scale; the same transform is applied to glb vertices, spawn, collision and walkable"},
        "sourceBounds": {"min": src_min, "max": src_max, "units": "source model units"},
        "transform": {"scale": scale, "offset": offset, "rule": transform["rule"],
                      "defaultScale": DISPLAY_SCALE, "maxXZSpanMeters": DISPLAY_MAX_XZ_SPAN},
        "spawn": {"x": 0.0, "y": 0.0, "z": 0.0},
        "collision": {"file": "collision.json", "units": "meters", "boxCount": len(boxes),
                      "kind": "ground slab placeholder (top at y=0, rotation [0,0,0]); walls not collided",
                      "debugSubmeshAabbCount": len(submesh_aabbs),
                      "format": "boxes[{center,size[,rotation]}] — usum_map_loader.extract_collision_boxes compatible",
                      "placeholder": True},
        "walkable": {"file": "walkable.json", "units": "meters", "bounds": walkable["bounds"],
                     "water": 0, "blocked": 0,
                     "format": "bounds/water/blocked rects [x,z,w,h] — usum_map_loader.apply_walkable compatible",
                     "placeholder": True},
        "files": {"scene": "scene.glb", "sceneBytes": len(glb_bytes), "texturesDir": "textures",
                  "meta": "meta.json", "collision": "collision.json", "walkable": "walkable.json"},
        "tool": {"name": TOOL_NAME, "version": TOOL_VERSION, "script": "tools/usum/wc_convert.py",
                 "parser": "tools/usum/wc_parse.py", "python": sys.version.split()[0],
                 "formatReference": "USUM-Studio source (ByteMe6/USUM-Studio) field model/texture codecs"},
        "convertedAt": started.isoformat(),
        "failures": failures,
        "warnings": warnings,
    }
    (out_dir / "conversion-report.json").write_text(json.dumps(report, ensure_ascii=False, indent=1), encoding="utf-8")
    return report


def scene_name_node(map_id: str) -> str:
    return "map"


def main(argv=None):
    ap = argparse.ArgumentParser(description="World-Convert G1-2: USUM BG/PC/CM/GFModel → glTF（展示空间米）")
    ap.add_argument("--garc", default="a/0/8/2", help="RomFS GARC 路径（默认 a/0/8/2 区域包）")
    ap.add_argument("--slot", type=int, default=3070, help="GARC 条目号（默认 3070）")
    ap.add_argument("--map-id", default="area_3070")
    ap.add_argument("--display-name", default="Area 3070 (f0701ph0201_ev01)")
    ap.add_argument("--out", default=None,
                    help="输出目录（默认：GODOT_USER_DIR 或 %%APPDATA%%\\Godot\\app_userdata\\pokeworld\\usum\\maps\\<mapId>）")
    ap.add_argument("--cci", default=None, help="USUM CCI 路径（缺省读环境变量 POKEWORLD_USUM_CCI）")
    ap.add_argument("--inventory", default=None,
                    help="usum-inventory.json 路径（默认仓库内 docs/usum/evidence/usum-inventory.json）")
    ap.add_argument("--include-all", action="store_true", help="连 all_world_rmbg 背景壳也导出")
    ap.add_argument("--tex-slot", type=int, default=None,
                    help="额外贴图槽位（PC 模型如 a/0/9/4：模型槽 N 的贴图在槽 N+1）")
    args = ap.parse_args(argv)
    if args.out:
        out = Path(args.out)
    else:
        root = default_maps_root()
        if root is None:
            ap.error("无法推导 Godot 缓存目录（未设置 GODOT_USER_DIR / APPDATA）；请显式传 --out <目录>")
        out = root / args.map_id
    rep = convert(args.garc, args.slot, args.map_id, args.display_name, out,
                  include_all=args.include_all, tex_slot=args.tex_slot,
                  cci_path=args.cci, inventory_path=args.inventory)
    print(json.dumps({k: rep[k] for k in ("status", "mapId", "rawBytes", "decompressedBytes",
                                          "triangleCount", "vertexCount", "meshCount",
                                          "materialCount", "textureCount", "units", "bounds",
                                          "sourceBounds", "transform", "failures")},
                     ensure_ascii=False, indent=1))
    print("wrote", out)
    return 0 if rep["status"] != "failed" else 1


if __name__ == "__main__":
    raise SystemExit(main())
