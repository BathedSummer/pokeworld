"""World-Convert G1-2: USUM field BG/GFModel/texture parser (pure Python).

格式来源（与 USUM-Studio 源码交叉验证，见 docs/usum/qa/g1-world-convert.md）：
  - BG 容器: 'BG' u16 count, count+1 个 u32 偏移; part 可以是嵌套 BG 或叶子容器
  - GFModel: magic 0x15122117, u16@4; 从 16 起按 16 字节头分段 (kind[8], u32 payload_len)
      分段 kind: 'gfmodel' | 'material' | 'mesh'
      gfmodel 段: 从段起点 32 起 4 张名字表 (count u32 + count*68: u32 hash + 64 字节文本)，
                  随后 96 字节 bounds，opaque(u32+u32 + 16 字节头)，bones u32，骨架头
  - material 段: 见 parse_material()
  - mesh 段:  见 parse_mesh()
  - 贴图容器: magic 0x15041213; w u16@104, h u16@106, fmt u16@108, levels u16@110,
              name@40..104, payload = b[128:128+u32@24]
      格式: 4=RGBA8 3=RGB8 2=RGB565 0x16=RGBA4 0x17=RGB5A1 0x23=LA8 0x25=L8 0x26=A8
            0x27=LA4 0x28=L4 0x29=A4 0x2a=ETC1 0x2b=ETC1A4

本模块不含任何 ROM 数据；只做字节解析。
"""
from __future__ import annotations

import struct

TEX_MAGIC = 0x15041213
MODEL_MAGIC = 0x15122117


def u8(b, o):
    return b[o]


def u16(b, o):
    return struct.unpack_from("<H", b, o)[0]


def u32(b, o):
    return struct.unpack_from("<I", b, o)[0]


def i16(b, o):
    return struct.unpack_from("<h", b, o)[0]


def i8(b, o):
    return struct.unpack_from("<b", b, o)[0]


def f32(b, o):
    return struct.unpack_from("<f", b, o)[0]


def cstr(b: bytes) -> str:
    return b.split(b"\x00", 1)[0].decode("ascii", "replace")


# --------------------------------------------------------------------------- BG / 容器树

def parse_bg(data: bytes):
    """返回 [(start, end)] 各 part 的相对区间；不是 BG 返回 None。"""
    if data[:2] != b"BG" or len(data) < 6:
        return None
    cnt = u16(data, 2)
    if cnt > 4096 or len(data) < 4 + 4 * (cnt + 1):
        return None
    offs = [u32(data, 4 + 4 * i) for i in range(cnt + 1)]
    out = []
    for i in range(cnt):
        a, b = offs[i], offs[i + 1]
        if not (0 <= a <= b <= len(data)):
            return None
        out.append((a, b))
    return out


def iter_leaves(blob: bytes, depth: int = 0, max_depth: int = 4):
    """展开 BG 树，产出 (path, leaf_bytes)。path 形如 (0, 2, 1)。"""
    parts = parse_bg(blob) if depth < max_depth else None
    if parts is None:
        yield (), blob
        return
    for i, (a, b) in enumerate(parts):
        sub = blob[a:b]
        if len(sub) >= 6 and sub[:2] == b"BG":
            nested = parse_bg(sub)
            if nested is not None:
                for p, leaf in iter_leaves(sub, depth + 1, max_depth):
                    yield (i,) + p, leaf
                continue
        yield (i,), sub


# --------------------------------------------------------------------------- GFModel

def parse_commands(b: bytes):
    """命令流: 8 字节一对 (value u32, header u32)，同寄存器连续写可打包。"""
    out = []
    pos = 0
    n = len(b)
    while pos + 8 <= n:
        value = u32(b, pos)
        header = u32(b, pos + 4)
        count = ((header >> 20) & 0x7FF) + 1
        reg = header & 0xFFFF
        mask = (header >> 16) & 15
        if pos + 4 * (count + 1) > n:
            break
        out.append((reg, mask, value, pos))
        for i in range(1, count):
            dest = reg + (i if (header >> 31) else 0)
            out.append((dest, mask, u32(b, pos + 4 * (i + 1)), pos + 4 * (i + 1)))
        pos = (pos + 4 * (count + 1) + 7) & ~7
    return out


def _regs_masked(b: bytes):
    regs = {}
    for reg, mask, value, _ in parse_commands(b):
        v = regs.get(reg, 0)
        for lane in range(4):
            if mask & (1 << lane):
                m = 0xFF << (lane * 8)
                v = (v & ~m) | (value & m)
        regs[reg] = v
    return regs


def vertex_layout(b: bytes):
    """返回清单 [(semantic, kind, elements, offset)], stride。
    kind: 0=int8 1=uint8 2=int16 3=float32。"""
    regs = _regs_masked(b)
    formats = regs.get(0x201, 0) | (regs.get(0x202, 0) << 32)
    mapping = regs.get(0x204, 0) | ((regs.get(0x205, 0) & 0xFFFF) << 32)
    semantics = regs.get(0x2BB, 0) | (regs.get(0x2BC, 0) << 32)
    f205 = regs.get(0x205, 0)
    count = (f205 >> 28) & 15
    stride = (f205 >> 16) & 255
    attrs = []
    offset = 0
    for i in range(count):
        attribute = (mapping >> (4 * i)) & 15
        fmt = (formats >> (4 * attribute)) & 15
        semantic = (semantics >> (4 * attribute)) & 15
        kind = fmt & 3
        elements = (fmt >> 2) + 1
        if kind >= 2:
            offset = (offset + 1) & ~1
        attrs.append((semantic, kind, elements, offset))
        offset += elements * (4 if kind == 3 else 2 if kind == 2 else 1)
    return attrs, stride


def _read_value(vb, at, kind):
    if kind == 3:
        return f32(vb, at)
    if kind == 2:
        return float(i16(vb, at))
    if kind == 1:
        return float(vb[at])
    return float(i8(vb, at))


def _norm_scale(kind):
    return 1.0 if kind == 3 else (1.0 / 32767 if kind == 2 else (1.0 / 255 if kind == 1 else 1.0 / 127))


def parse_model(b: bytes):
    """GFModel: 返回 dict(sections, names, bounds...)"""
    if u32(b, 0) != MODEL_MAGIC:
        raise ValueError("not a GFModel (magic %08x)" % u32(b, 0))
    pos = 16
    sections = []
    while pos + 16 <= len(b):
        kind = cstr(b[pos:pos + 8])
        if not kind:
            break
        if kind not in ("gfmodel", "material", "mesh"):
            raise ValueError("unknown model section %r at %d" % (kind, pos))
        size = u32(b, pos + 8) + 16
        if pos + size > len(b):
            raise ValueError("section %s overruns model" % kind)
        sections.append((kind, pos, size))
        pos += size
    p = 32
    names = []
    for _ in range(4):
        n = u32(b, p)
        p += 4
        if n > 4096:
            raise ValueError("name table too large")
        t = []
        for _i in range(n):
            t.append(cstr(b[p + 4:p + 68]))
            p += 68
        names.append(t)
    bounds_off = p
    p += 96
    opaque = u32(b, p) + u32(b, p + 4)
    p += 16 + opaque
    bones = u32(b, p) if p + 4 <= len(b) else 0
    bounds = dict(
        min=[f32(b, bounds_off + i * 4) for i in range(3)],
        max=[f32(b, bounds_off + 12 + i * 4) for i in range(3)],
        transform=[f32(b, bounds_off + 24 + i * 4) for i in range(12)],
    )
    return dict(sections=sections, names=names, bounds=bounds, bones=bones, model_count=u16(b, 4))


def parse_material(b: bytes):
    """material 段（从 'material' 文本起）。返回 dict。"""
    p = 16

    def string():
        nonlocal p
        n = b[p + 4]
        s = cstr(b[p + 5:p + 5 + n])
        p += 5 + n
        return s

    name = string()
    second = string()
    vs = string()
    fs = string()
    md = p
    units = []
    p += 168
    tex_count = u32(b, p)
    p += 4
    if tex_count > 3:
        raise ValueError("too many material texture units")
    for _ in range(tex_count):
        tex = string()
        slot = b[p]
        mapping = b[p + 1]
        sx, sy, rot, tx, ty = struct.unpack_from("<5f", b, p + 2)
        units.append(dict(
            texture=tex, slot=slot, mapping=mapping,
            sx=sx, sy=sy, rot=rot, tx=tx, ty=ty,
            wrap_u=u32(b, p + 22), wrap_v=u32(b, p + 26),
            mag_filter=u32(b, p + 30), min_filter=u32(b, p + 34),
        ))
        p += 42
    p = (p + 15) & ~15
    command_size = u32(b, p) if p + 4 <= len(b) else 0
    priority = u32(b, p + 4) if p + 8 <= len(b) else 0
    layer = u32(b, p + 12) if p + 16 <= len(b) else 0
    return dict(
        name=name, second=second, vertex_shader=vs, fragment_shader=fs,
        diffuse=u32(b, md + 68), ambient=u32(b, md + 64), emission=u32(b, md + 60),
        edge_type=u32(b, md + 72), vertex_type=u32(b, md + 148),
        light_set=b[md + 23], fog_enabled=b[md + 50] != 0,
        fragment_lighting=b[md + 49] != 0,
        texture_count=tex_count, units=units, command_size=command_size,
        priority=priority, layer=layer,
    )


def parse_mesh(b: bytes):
    """mesh 段（从 'mesh' 文本起）。返回 [submesh dict]"""
    count = u32(b, 120)
    mode = u32(b, 124)
    if not (0 < count < 1024):
        raise ValueError("bad submesh count %d" % count)
    p = 144
    streams = []
    for i in range(count * 3):
        n = u32(b, p)
        if u32(b, p + 4) != i or u32(b, p + 8) != count * 3:
            raise ValueError("bad stream ordering at %d" % i)
        streams.append(b[p + 16:p + 16 + n])
        p += 16 + n
    recs = []
    for i in range(count):
        n = u32(b, p + 4)
        mat = cstr(b[p + 8:p + 8 + n])
        p += 8 + n
        palette = list(b[p + 1:p + 1 + b[p]])
        p += 32
        recs.append(dict(
            material=mat, palette=palette,
            vc=u32(b, p), ic=u32(b, p + 4), vb=u32(b, p + 8), ib=u32(b, p + 12),
        ))
        p += 16
    out = []
    for i in range(count):
        rec = recs[i]
        vb = b[p:p + rec["vb"]]
        p += rec["vb"]
        ib = b[p:p + rec["ib"]]
        p += rec["ib"]
        attrs, stride = vertex_layout(streams[i * 3])
        wide = False
        draw_count = 0
        primitive = 0
        for reg, mask, val, _off in parse_commands(streams[i * 3 + 2]):
            if reg == 0x227:
                wide = (val >> 31) != 0
            elif reg == 0x228:
                draw_count = val
            elif reg == 0x25E and (mask & 8):
                primitive = val >> 28
        if primitive != 0:
            raise ValueError("submesh %d: primitive mode %d (expect triangle list)" % (i, primitive))
        vc, ic = rec["vc"], rec["ic"]
        if vc * stride > len(vb):
            raise ValueError("submesh %d vertex buffer truncated" % i)
        positions, normals, uvs, colors = [], [], [], []
        has_color = False
        for v in range(vc):
            base = v * stride
            pos = [0.0, 0.0, 0.0]
            nrm = None
            uv = None
            col = None
            for semantic, kind, elements, off in attrs:
                at = base + off
                if semantic == 0:
                    for k in range(3):
                        pos[k] = _read_value(vb, at + (4 if kind == 3 else 2 if kind == 2 else 1) * k, kind)
                elif semantic == 1:
                    sc = _norm_scale(kind)
                    nrm = [_read_value(vb, at + (4 if kind == 3 else 2 if kind == 2 else 1) * k, kind) * sc
                           for k in range(3)]
                elif semantic == 4:
                    sc = _norm_scale(kind)
                    uv = [_read_value(vb, at, kind) * sc,
                          _read_value(vb, at + (4 if kind == 3 else 2 if kind == 2 else 1), kind) * sc]
                elif semantic == 3:
                    vals = []
                    for k in range(elements):
                        c = _read_value(vb, at + (4 if kind == 3 else 2 if kind == 2 else 1) * k, kind)
                        if kind == 3:
                            c *= 255.0
                        vals.append(c)
                    r = vals[0] if len(vals) > 0 else 255.0
                    g = vals[1] if len(vals) > 1 else 255.0
                    bb = vals[2] if len(vals) > 2 else 255.0
                    a = vals[3] if len(vals) > 3 else 255.0
                    col = [min(1.0, max(0.0, x / 255.0)) for x in (r, g, bb, a)]
                    has_color = True
            positions.append(pos)
            normals.append(nrm)
            uvs.append(uv)
            colors.append(col)
        if ic > len(ib) // (2 if wide else 1):
            raise ValueError("submesh %d index buffer truncated" % i)
        if wide:
            indices = list(struct.unpack_from("<%dH" % ic, ib, 0))
        else:
            indices = list(ib[:ic])
        for index in indices:
            if index >= vc:
                raise ValueError("submesh %d index out of range" % i)
        out.append(dict(
            material=rec["material"], mode=mode, palette=rec["palette"],
            vertex_count=vc, index_count=ic, wide=wide, stride=stride,
            attributes=[(s, k, e, o) for s, k, e, o in attrs],
            positions=positions, normals=normals, uvs=uvs,
            colors=colors if has_color else None, indices=indices,
        ))
    return out


# --------------------------------------------------------------------------- 贴图

TEX_FORMATS = {
    4: "RGBA8", 3: "RGB8", 2: "RGB565", 0x16: "RGBA4", 0x17: "RGB5A1", 0x23: "LA8",
    0x25: "L8", 0x26: "A8", 0x27: "LA4", 0x28: "L4", 0x29: "A4", 0x2A: "ETC1", 0x2B: "ETC1A4",
}
_ETC_MODS = (
    (2, 8, -2, -8), (5, 17, -5, -17), (9, 29, -9, -29), (13, 42, -13, -42),
    (18, 60, -18, -60), (24, 80, -24, -80), (33, 106, -33, -106), (47, 183, -47, -183),
)


def _expand(v: int, bits: int) -> int:
    return (v << (8 - bits)) | (v >> (2 * bits - 8))


def _clamp(x):
    return 0 if x < 0 else (255 if x > 255 else int(x))


def decode_texture_pixels(data: bytes, width: int, height: int, fmt: int) -> bytes:
    """3DS 贴图瓦片解码为 RGBA8888 行序（上→下）。data 为解码后的像素载荷。"""
    rgba = bytearray(width * height * 4)
    cursor = 0

    def put(x, y, pix):
        if x >= width or y >= height:
            return
        o = ((height - 1 - y) * width + x) * 4
        rgba[o] = _clamp(pix[0])
        rgba[o + 1] = _clamp(pix[1])
        rgba[o + 2] = _clamp(pix[2])
        rgba[o + 3] = _clamp(pix[3])

    for ty in range(0, height, 8):
        for tx in range(0, width, 8):
            if fmt in (0x2A, 0x2B):
                for block in range(4):
                    alpha = (1 << 64) - 1
                    if fmt == 0x2B:
                        alpha = u32(data, cursor) | (u32(data, cursor + 4) << 32)
                        cursor += 8
                    lo = u32(data, cursor)
                    hi = u32(data, cursor + 4)
                    cursor += 8
                    differential = (hi & 2) != 0
                    flip = (hi & 1) != 0
                    colors = [[0, 0, 0], [0, 0, 0]]
                    for c in range(3):
                        v = (hi >> (24 - c * 8)) & 255
                        if differential:
                            base = v >> 3
                            delta = v & 7
                            if delta >= 4:
                                delta -= 8
                            colors[0][c] = _expand(base, 5)
                            colors[1][c] = _expand(base + delta, 5)
                        else:
                            colors[0][c] = _expand(v >> 4, 4)
                            colors[1][c] = _expand(v & 15, 4)
                    for y in range(4):
                        for x in range(4):
                            bit = x * 4 + y
                            half = 1 if (y >= 2 if flip else x >= 2) else 0
                            table = (hi >> (2 if half else 5)) & 7
                            selector = ((lo >> bit) & 1) | (((lo >> (bit + 16)) & 1) << 1)
                            m = _ETC_MODS[table][selector]
                            a = ((alpha >> (bit * 4)) & 15) * 17
                            px = tx + (block % 2) * 4 + x
                            py = ty + (block // 2) * 4 + y
                            put(px, py, [colors[half][0] + m, colors[half][1] + m, colors[half][2] + m, a])
                continue
            bits = {4: 32, 3: 24, 2: 16, 0x16: 16, 0x17: 16, 0x23: 16,
                    0x25: 8, 0x26: 8, 0x27: 8, 0x28: 4, 0x29: 4}.get(fmt)
            if bits is None:
                raise ValueError("unsupported texture format 0x%x" % fmt)
            tile = data[cursor:cursor + 64 * bits // 8]
            cursor += 64 * bits // 8
            for i in range(64):
                x = (i & 1) | ((i >> 1) & 2) | ((i >> 2) & 4)
                y = ((i >> 1) & 1) | ((i >> 2) & 2) | ((i >> 3) & 4)
                at = i * bits // 8
                p = [255, 255, 255, 255]
                if fmt == 4:
                    p = [tile[at + 3], tile[at + 2], tile[at + 1], tile[at]]
                elif fmt == 3:
                    p = [tile[at + 2], tile[at + 1], tile[at], 255]
                elif fmt == 2:
                    v = u16(tile, at)
                    p = [_expand(v >> 11, 5), _expand((v >> 5) & 63, 6), _expand(v & 31, 5), 255]
                elif fmt == 0x16:
                    v = u16(tile, at)
                    p = [((v >> 12) & 15) * 17, ((v >> 8) & 15) * 17, ((v >> 4) & 15) * 17, (v & 15) * 17]
                elif fmt == 0x17:
                    v = u16(tile, at)
                    p = [_expand(v >> 11, 5), _expand((v >> 6) & 31, 5), _expand((v >> 1) & 31, 5),
                         (v & 1) * 255]
                elif fmt == 0x23:
                    p = [tile[at + 1], tile[at + 1], tile[at + 1], tile[at]]
                elif fmt == 0x25:
                    p = [tile[at], tile[at], tile[at], 255]
                elif fmt == 0x26:
                    p[3] = tile[at]
                elif fmt == 0x27:
                    p = [int(tile[at] >> 4) * 17] * 3 + [int(tile[at] & 15) * 17]
                else:
                    v = ((tile[at] >> ((i % 2) * 4)) & 15) * 17
                    if fmt == 0x28:
                        p = [v, v, v, 255]
                    else:
                        p[3] = v
                put(tx + x, ty + y, p)
    return bytes(rgba)


def parse_texture_container(b: bytes):
    """贴图容器 → dict(name,width,height,format,format_name,levels,payload,rgba)"""
    if u32(b, 0) != TEX_MAGIC:
        raise ValueError("not a texture container")
    width, height, fmt, levels = struct.unpack_from("<HHHH", b, 104)
    if not (8 <= width <= 2048 and 8 <= height <= 2048 and width % 8 == 0 and height % 8 == 0):
        raise ValueError("not a field texture (dimensions %dx%d)" % (width, height))
    if not (1 <= levels <= 12):
        raise ValueError("not a field texture (levels %d)" % levels)
    name = cstr(b[40:104])
    paylen = u32(b, 24)
    payload = b[128:128 + paylen]
    if len(payload) < paylen:
        raise ValueError("texture payload truncated")
    rgba = decode_texture_pixels(payload, width, height, fmt)
    return dict(name=name, width=width, height=height, format=fmt,
                format_name=TEX_FORMATS.get(fmt, "0x%x" % fmt), levels=levels,
                payload_bytes=paylen, rgba=rgba)


def is_texture_container(b: bytes) -> bool:
    if len(b) < 128 or u32(b, 0) != TEX_MAGIC:
        return False
    width, height, fmt, levels = struct.unpack_from("<HHHH", b, 104)
    return (8 <= width <= 2048 and 8 <= height <= 2048 and width % 8 == 0 and height % 8 == 0
            and 1 <= levels <= 12 and fmt in TEX_FORMATS and cstr(b[40:104]) != "")
