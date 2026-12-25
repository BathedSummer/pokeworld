#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Extract the outdoor Littleroot Town map directly from the reference ROM.

No external game assets are downloaded by this tool.  The only inputs are
the user-supplied ``绿宝石.gba`` reference archive and constants transcribed
from the pinned symbol table of hypercutter (MIT OR Apache-2.0).

Regenerate from the workspace root:

    python tools/assets/extract_littleroot.py
    python tools/assets/extract_littleroot.py --verify

Requires Python 3.10+ and Pillow.  Godot only consumes the generated PNG,
JSON and binary files; it never runs this script.

Out-of-range secondary tile references are kept in the raw metatile bank but
render as transparent (their pixels decode to palette index 0).  This matches
the static GBA reference renderer and is reported explicitly in the map JSON.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import struct
import sys
import zipfile
from pathlib import Path
from typing import Any

from PIL import Image

TOOL_VERSION = "1.1.0"
ROM_BASE = 0x08000000
ROM_SIZE = 0x02000000
ROM_SHA256 = "1dfac09e1e6cbc9c269f84344d77f4c17a2fb7f3977aef4b61e551abd2769e2d"
ROM_SHA1 = "1f083cf5f0f4b40cd6f50d876b862ee70d4cf3c5"

# Data constants from hypercutter commit e8c4e137950ae0a071634472af3d97c743cf1b1a,
# symbols/emerald.toml (MIT OR Apache-2.0; see THIRD_PARTY_NOTICES.md).
# MapLayouts is at ROM offset 4726228; entry #9 is LAYOUT_LITTLEROOT_TOWN,
# whose ordering was cross-checked against pokeemerald's layouts.json.
# Tileset headers are at 0x83df704 and 0x83df71c; they are additionally
# read through the pointers in the selected layout, not trusted blindly.
SYMBOL_LAYOUT_TABLE = 4726228
EXPECTED_LAYOUT_INDEX = 9
EXPECTED_TILESET_HEADERS = {
    "general": 4060932,
    "petalburg": 4060956,
}
TILESET_META_BYTES = {
    "general": {"metatiles": 8192, "attributes": 1024},
    "petalburg": {"metatiles": 2304, "attributes": 288},
}
PRIMARY_TILE_LIMIT = 0x200  # global tile indices >= 0x200 live in secondary VRAM
METATILE_CELLS = 16
ATLAS_COLUMNS = 8

OUTPUT_DIR = Path(__file__).resolve().parents[2] / "assets" / "littleroot"
DEFAULT_PACKAGE = Path(r"D:\Pokemon.onl\绿宝石.gba")


class ExtractionError(RuntimeError):
    """The input is not the supported, structurally valid reference ROM."""


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def u32(data: bytes, offset: int) -> int:
    return struct.unpack_from("<I", data, offset)[0]


def offset_of(rom: bytes, address: int, size: int = 1) -> int:
    """Translate a GBA ROM pointer and check bounds."""
    offset = address - ROM_BASE
    if offset < 0 or offset + size > len(rom):
        raise ExtractionError(f"pointer 0x{address:08x}+{size} is outside the ROM")
    return offset


def recover_entry_name(info: zipfile.ZipInfo) -> str:
    """The outer archive has a mis-tagged legacy filename (GBK/UTF-8 bytes)."""
    try:
        return info.filename.encode("cp437").decode("utf-8")
    except (UnicodeEncodeError, UnicodeDecodeError):
        return info.filename


def load_rom(package: Path) -> tuple[bytes, dict[str, Any], dict[str, Any]]:
    """Read the ROM from the extension-disguised ZIP without unpacking to disk."""
    if not package.is_file():
        raise ExtractionError(f"reference package not found: {package}")
    outer_bytes = package.read_bytes()
    package_meta = {
        "path": str(package),
        "container_format": "ZIP with a .gba extension (not a raw GBA image)",
        "size_bytes": len(outer_bytes),
        "sha256": sha256_bytes(outer_bytes),
    }
    try:
        zf = zipfile.ZipFile(package)
    except zipfile.BadZipFile as exc:
        raise ExtractionError("reference .gba is not the expected ZIP container") from exc
    with zf:
        candidates = [
            info for info in zf.infolist()
            if info.file_size == ROM_SIZE
            and not info.is_dir()
            and "__MACOSX" not in info.filename
            and not info.filename.startswith("._")
        ]
        if len(candidates) != 1:
            raise ExtractionError(f"expected exactly one 32 MiB ROM entry, got {len(candidates)}")
        info = candidates[0]
        rom = zf.read(info)  # also verifies CRC32
    if len(rom) != ROM_SIZE:
        raise ExtractionError("ROM has an unexpected decompressed size")
    actual_sha256 = sha256_bytes(rom)
    actual_sha1 = hashlib.sha1(rom).hexdigest()
    actual_md5 = hashlib.md5(rom).hexdigest()
    if actual_sha256 != ROM_SHA256 or actual_sha1 != ROM_SHA1:
        raise ExtractionError(
            "unsupported ROM digest; this pipeline is pinned to the supplied reference ROM: "
            f"sha256={actual_sha256}, sha1={actual_sha1}"
        )
    if rom[0xAC:0xB0] != b"BPEE" or rom[0xA0:0xAC] != b"POKEMON EMER":
        raise ExtractionError("unexpected GBA header (want POKEMON EMER / BPEE)")
    rom_meta = {
        "zip_entry_name_utf8": recover_entry_name(info),
        "zip_entry_crc32": f"{info.CRC:08x}",
        "zip_entry_compressed_bytes": info.compress_size,
        "size_bytes": len(rom),
        "md5": actual_md5,
        "sha1": actual_sha1,
        "sha256": actual_sha256,
        "internal_title": rom[0xA0:0xAC].decode("ascii"),
        "game_code": rom[0xAC:0xB0].decode("ascii"),
        "maker_code": rom[0xB0:0xB2].decode("ascii"),
        "software_version": rom[0xBC],
        "official_pokeemerald_sha1": "f3ae088181bf583e55daf962a92bb46f4f1d07b7",
        "digest_note": (
            "Local ROM differs from the official decomp SHA-1, yet its selected layout, "
            "map blocks, metatiles and metatile attributes match pinned pokeemerald data; "
            "all pointers and LZ10 streams are validated before rendering."
        ),
    }
    return rom, package_meta, rom_meta


def lz10_decompress(data: memoryview | bytes) -> tuple[bytes, int]:
    """Decode GBA BIOS LZ10 (0x10) with MSB-first flag groups.

    The only compressed streams accepted by this tool are 4bpp tilesets.  The
    decoder follows the format semantics documented by hypercutter's LZSS
    wrapper and is reimplemented here without its Rust dependency.
    """
    if len(data) < 4 or data[0] != 0x10:
        magic = data[0] if len(data) else None
        raise ExtractionError(f"expected LZ10 stream, got magic {magic!r}")
    output_size = int.from_bytes(bytes(data[1:4]), "little")
    if output_size <= 0 or output_size % 32 != 0 or output_size > 0x100000:
        raise ExtractionError(f"implausible decompressed tileset size: {output_size}")
    out = bytearray()
    pos = 4
    while len(out) < output_size:
        if pos >= len(data):
            raise ExtractionError("truncated LZ10 flag stream")
        flags = data[pos]
        pos += 1
        for bit in range(8):
            if len(out) >= output_size:
                break
            if flags & (0x80 >> bit):
                if pos + 2 > len(data):
                    raise ExtractionError("truncated LZ10 back-reference")
                b0, b1 = data[pos], data[pos + 1]
                pos += 2
                length = (b0 >> 4) + 3
                displacement = (((b0 & 0x0F) << 8) | b1) + 1
                if displacement > len(out):
                    raise ExtractionError(
                        f"invalid LZ10 displacement {displacement} at output {len(out)}"
                    )
                for _ in range(length):
                    out.append(out[-displacement])
                    if len(out) == output_size:
                        break
            else:
                if pos >= len(data):
                    raise ExtractionError("truncated LZ10 literal")
                out.append(data[pos])
                pos += 1
    if len(out) != output_size:
        raise ExtractionError("LZ10 output length mismatch")
    return bytes(out), pos


def read_map_layout(rom: bytes, table_offset: int, index: int) -> dict[str, Any]:
    """Read the MapLayout table entry and its structure."""
    table_pos = table_offset + index * 4
    if table_pos + 4 > len(rom):
        raise ExtractionError("layout table index outside ROM")
    layout_address = u32(rom, table_pos)
    pos = offset_of(rom, layout_address, 24)
    width, height, border_ptr, map_ptr, primary_ptr, secondary_ptr = struct.unpack_from(
        "<iiIIII", rom, pos
    )
    if (width, height) != (20, 20):
        raise ExtractionError(f"unexpected Littleroot dimensions {width}x{height}")
    for name, ptr in (
        ("border", border_ptr), ("map", map_ptr), ("primary", primary_ptr), ("secondary", secondary_ptr)
    ):
        offset_of(rom, ptr, 1)
    return {
        "layout_index": index,
        "layout_address": f"0x{layout_address:08x}",
        "width": width,
        "height": height,
        "border_ptr": border_ptr,
        "map_ptr": map_ptr,
        "primary_ptr": primary_ptr,
        "secondary_ptr": secondary_ptr,
    }


def read_tileset(rom: bytes, name: str, header_ptr: int) -> dict[str, Any]:
    """Decode one tileset directly from the ROM."""
    pos = offset_of(rom, header_ptr, 24)
    is_compressed, is_secondary, _padding, tiles_ptr, palettes_ptr, metatiles_ptr, attributes_ptr, callback_ptr = (
        struct.unpack_from("<BBHIIIII", rom, pos)
    )
    if is_compressed != 1:
        raise ExtractionError(f"{name}: expected compressed LZ10 tileset, flag={is_compressed}")
    tiles_pos = offset_of(rom, tiles_ptr, 4)
    tiles_raw, used_compressed_bytes = lz10_decompress(memoryview(rom)[tiles_pos:])
    if len(tiles_raw) % 32 != 0:
        raise ExtractionError(f"{name}: raw tiles are not a whole number of 4bpp tiles")
    pal_pos = offset_of(rom, palettes_ptr, 16 * 16 * 2)
    palettes_raw = rom[pal_pos:pal_pos + 512]
    meta_count = TILESET_META_BYTES[name]["metatiles"]
    attr_count = TILESET_META_BYTES[name]["attributes"]
    meta_pos = offset_of(rom, metatiles_ptr, meta_count)
    attr_pos = offset_of(rom, attributes_ptr, attr_count)
    metatiles_raw = rom[meta_pos:meta_pos + meta_count]
    attributes_raw = rom[attr_pos:attr_pos + attr_count]
    metatiles: list[list[tuple[int, bool, bool, int]]] = []
    for mt_idx in range(meta_count // METATILE_CELLS):
        entries = struct.unpack_from("<8H", metatiles_raw, mt_idx * 16)
        metatiles.append([
            (entry & 0x03FF, bool(entry & 0x0400), bool(entry & 0x0800), (entry >> 12) & 0x0F)
            for entry in entries
        ])
    # Expand BGR555 to 8-bit RGBA using bit replication, as on GBA.
    palettes: list[list[tuple[int, int, int, int]]] = []
    for p in range(16):
        colors = []
        for c in range(16):
            value = struct.unpack_from("<H", palettes_raw, (p * 16 + c) * 2)[0]
            r5, g5, b5 = value & 0x1F, (value >> 5) & 0x1F, (value >> 10) & 0x1F
            colors.append(((r5 << 3) | (r5 >> 2), (g5 << 3) | (g5 >> 2), (b5 << 3) | (b5 >> 2), 255))
        palettes.append(colors)
    return {
        "name": name,
        "header_address": header_ptr,
        "header_offset": header_ptr - ROM_BASE,
        "is_secondary": bool(is_secondary),
        "tiles_ptr": tiles_ptr,
        "palettes_ptr": palettes_ptr,
        "metatiles_ptr": metatiles_ptr,
        "attributes_ptr": attributes_ptr,
        "callback_ptr": callback_ptr,
        "compressed_tiles_bytes": used_compressed_bytes,
        "raw_tiles": tiles_raw,
        "tile_count": len(tiles_raw) // 32,
        "palettes_raw": palettes_raw,
        "metatiles_raw": metatiles_raw,
        "attributes_raw": attributes_raw,
        "palettes": palettes,
        "metatiles": metatiles,
        "hashes": {
            "raw_tiles_sha256": sha256_bytes(tiles_raw),
            "palettes_sha256": sha256_bytes(palettes_raw),
            "metatiles_sha256": sha256_bytes(metatiles_raw),
            "attributes_sha256": sha256_bytes(attributes_raw),
        },
    }


def draw_tile(
    canvas: bytearray,
    canvas_w: int,
    canvas_h: int,
    dest_x: int,
    dest_y: int,
    raw_tile: bytes,
    palette: list[tuple[int, int, int, int]],
    hflip: bool,
    vflip: bool,
) -> None:
    """Alpha-blit one 8x8 4bpp tile; palette index 0 is transparent."""
    for y in range(8):
        sy = 7 - y if vflip else y
        for x in range(8):
            sx = 7 - x if hflip else x
            pixel_index = sy * 8 + sx
            byte = raw_tile[pixel_index >> 1]
            color_index = (byte >> 4) if (pixel_index & 1) else (byte & 0x0F)
            if color_index == 0:
                continue  # alpha 0 over transparent or opaque destination: no-op
            px, py = dest_x + x, dest_y + y
            if not (0 <= px < canvas_w and 0 <= py < canvas_h):
                raise ExtractionError("tile draw outside output canvas")
            r, g, b, a = palette[color_index]
            di = (py * canvas_w + px) * 4
            canvas[di:di + 4] = bytes((r, g, b, a))


def overlay_rgba(lower: bytes | bytearray, upper: bytes | bytearray) -> bytearray:
    """Composite two straight-alpha RGBA buffers where upper is binary alpha."""
    result = bytearray(lower)
    for i in range(0, len(result), 4):
        if upper[i + 3]:
            result[i:i + 4] = upper[i:i + 4]
    return result


def flatten_over(rgba: bytes | bytearray, background: tuple[int, int, int]) -> bytes:
    """Return an opaque RGB buffer over a solid backdrop."""
    out = bytearray(len(rgba) // 4 * 3)
    for src in range(0, len(rgba), 4):
        dst = (src // 4) * 3
        if rgba[src + 3] == 0:
            out[dst:dst + 3] = bytes(background)
        else:
            out[dst:dst + 3] = rgba[src:src + 3]
    return bytes(out)


def rgba_image(width: int, height: int, pixels: bytes | bytearray) -> Image.Image:
    return Image.frombytes("RGBA", (width, height), bytes(pixels))


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--package", type=Path, default=DEFAULT_PACKAGE, help="path to the read-only reference 绿宝石.gba")
    parser.add_argument("--out", type=Path, default=OUTPUT_DIR, help="output directory (default: <repo>/assets/littleroot)")
    parser.add_argument("--verify", action="store_true", help="verify artifacts listed in <out>/manifest.json without reading the ROM")
    args = parser.parse_args(argv)
    return args


def verify_existing(out_dir: Path) -> int:
    manifest_path = out_dir / "manifest.json"
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    failures = []
    for artifact in manifest["artifacts"]:
        path = out_dir / artifact["path"]
        if not path.is_file():
            failures.append(f"MISSING {artifact['path']}")
            continue
        data = path.read_bytes()
        if len(data) != artifact["bytes"] or sha256_bytes(data) != artifact["sha256"]:
            failures.append(f"MISMATCH {artifact['path']}")
        else:
            print(f"OK {artifact['path']} ({len(data)} bytes, sha256={artifact['sha256'][:16]}...)")
    if failures:
        print("VERIFY FAILED: " + "; ".join(failures))
        return 1
    print(f"VERIFY OK: {len(manifest['artifacts'])} artifacts match manifest.json")
    return 0


def extract(package: Path, out_dir: Path) -> None:
    rom, package_meta, rom_meta = load_rom(package)
    layout = read_map_layout(rom, SYMBOL_LAYOUT_TABLE, EXPECTED_LAYOUT_INDEX)
    expected_general = ROM_BASE + EXPECTED_TILESET_HEADERS["general"]
    expected_petalburg = ROM_BASE + EXPECTED_TILESET_HEADERS["petalburg"]
    if layout["primary_ptr"] != expected_general or layout["secondary_ptr"] != expected_petalburg:
        raise ExtractionError("layout tileset pointers do not match the pinned General/Petalburg symbols")
    print(f"ROM verified: {rom_meta['internal_title']} {rom_meta['game_code']} sha256={rom_meta['sha256'][:16]}...")
    print(f"layout #{layout['layout_index']} @ {layout['layout_address']}: {layout['width']}x{layout['height']}")

    general = read_tileset(rom, "general", layout["primary_ptr"])
    petalburg = read_tileset(rom, "petalburg", layout["secondary_ptr"])
    if general["is_secondary"] or not petalburg["is_secondary"]:
        raise ExtractionError("tileset primary/secondary flags are inconsistent")
    print(
        f"tilesets: General {general['tile_count']} tiles / {len(general['metatiles'])} metatiles; "
        f"Petalburg {petalburg['tile_count']} tiles / {len(petalburg['metatiles'])} metatiles"
    )
    if general["tile_count"] != PRIMARY_TILE_LIMIT:
        raise ExtractionError(f"General has {general['tile_count']} tiles, expected 512")

    # Primary IDs 0x000..0x1FF, secondary IDs 0x200..0x28F for this layout.
    bank = general["metatiles"] + petalburg["metatiles"]
    # GBA global palette banks 0..5 come from the primary tileset; banks 6..15
    # come from the secondary tileset's own banks 6..15.  Do not borrow the
    # primary's mostly-empty high banks for Petalburg's entries.
    combined_palettes = general["palettes"][:6] + petalburg["palettes"][6:16]
    if len(combined_palettes) != 16:
        raise ExtractionError("palette bank merge did not produce 16 palettes")
    general_tiles = [general["raw_tiles"][i * 32:i * 32 + 32] for i in range(general["tile_count"])]
    secondary_tiles = [petalburg["raw_tiles"][i * 32:i * 32 + 32] for i in range(petalburg["tile_count"])]

    # Validate every layer referenced by any bank metatile (not just used ones).
    # General is complete (512 tiles).  Petalburg is shorter (159 tiles); its
    # out-of-range references are data in the original metatile table, not a
    # decoder failure.  Keep them in the atlas/JSON as transparent.
    unavailable_secondary_entries: list[dict[str, Any]] = []
    for mt_id, entries in enumerate(bank):
        for slot, (tile_index, hflip, vflip, palette_index) in enumerate(entries):
            if tile_index >= PRIMARY_TILE_LIMIT:
                if mt_id < PRIMARY_TILE_LIMIT:
                    raise ExtractionError(f"primary metatile {mt_id} references secondary tile {tile_index}")
                if tile_index - PRIMARY_TILE_LIMIT >= len(secondary_tiles):
                    unavailable_secondary_entries.append({
                        "metatile_id": mt_id,
                        "slot": slot,
                        "layer": "bottom" if slot < 4 else "top",
                        "tile_index": tile_index,
                        "hflip": hflip,
                        "vflip": vflip,
                        "palette_index": palette_index,
                        "rendered_as": "transparent",
                    })
            elif tile_index >= len(general_tiles):
                raise ExtractionError(f"metatile {mt_id} primary tile index {tile_index} out of range")
    if PRIMARY_TILE_LIMIT >= len(bank):
        raise ExtractionError("metatile bank lacks secondary entries")

    width, height = layout["width"], layout["height"]
    map_pos = offset_of(rom, layout["map_ptr"], width * height * 2)
    map_raw = rom[map_pos:map_pos + width * height * 2]
    border_pos = offset_of(rom, layout["border_ptr"], 8)
    border_raw = rom[border_pos:border_pos + 8]
    raw_blocks = struct.unpack("<" + "H" * (width * height), map_raw)
    metatile_ids: list[list[int]] = []
    collisions: list[list[int]] = []
    elevations: list[list[int]] = []
    for row in range(height):
        lo = row * width
        row_blocks = raw_blocks[lo:lo + width]
        metatile_ids.append([b & 0x03FF for b in row_blocks])
        collisions.append([(b >> 10) & 0x03 for b in row_blocks])
        elevations.append([(b >> 12) & 0x0F for b in row_blocks])
    used = sorted({v for row in metatile_ids for v in row})
    for mt_id in used:
        if mt_id >= len(bank):
            raise ExtractionError(f"map references metatile {mt_id}, outside combined bank of {len(bank)}")

    map_w, map_h = width * 16, height * 16
    bottom = bytearray(map_w * map_h * 4)
    top = bytearray(map_w * map_h * 4)

    def draw_entry(canvas: bytearray, canvas_w: int, canvas_h: int, px: int, py: int, entry: tuple[int, bool, bool, int]) -> bool:
        """Draw one metatile entry; return False when an unavailable tile is transparent."""
        tile_index, hflip, vflip, palette_index = entry
        if tile_index >= PRIMARY_TILE_LIMIT:
            local_index = tile_index - PRIMARY_TILE_LIMIT
            if local_index >= len(secondary_tiles):
                return False
            raw_tile = secondary_tiles[local_index]
        else:
            if tile_index >= len(general_tiles):
                raise ExtractionError(f"primary tile index {tile_index} out of range while drawing")
            raw_tile = general_tiles[tile_index]
        draw_tile(canvas, canvas_w, canvas_h, px, py, raw_tile, combined_palettes[palette_index], hflip, vflip)
        return True

    unavailable_in_map: list[dict[str, Any]] = []
    for row in range(height):
        for col in range(width):
            mt_id = metatile_ids[row][col]
            for layer_idx, entry in enumerate(bank[mt_id]):
                sub = layer_idx & 3
                px = col * 16 + (sub & 1) * 8
                py = row * 16 + (sub >> 1) * 8
                drawn = draw_entry(bottom if layer_idx < 4 else top, map_w, map_h, px, py, entry)
                if not drawn:
                    tile_index, hflip, vflip, palette_index = entry
                    unavailable_in_map.append({
                        "row": row,
                        "col": col,
                        "metatile_id": mt_id,
                        "slot": layer_idx,
                        "layer": "bottom" if layer_idx < 4 else "top",
                        "pixel_origin": [px, py],
                        "tile_index": tile_index,
                        "hflip": hflip,
                        "vflip": vflip,
                        "palette_index": palette_index,
                        "rendered_as": "transparent",
                    })

    full = overlay_rgba(bottom, top)
    opaque_pixels = sum(1 for i in range(3, len(full), 4) if full[i] != 0)
    total_pixels = map_w * map_h
    if opaque_pixels == 0:
        raise ExtractionError("render produced an empty map")
    # GBA backdrop is palette slot 0 colour 0; used only for the convenience opaque/preview images.
    backdrop = combined_palettes[0][0][:3]
    opaque_rgb = flatten_over(full, backdrop)

    # Standard 8-column metatile atlas of the complete combined bank (656 metatiles).
    atlas_w = ATLAS_COLUMNS * 16
    atlas_rows = (len(bank) + ATLAS_COLUMNS - 1) // ATLAS_COLUMNS
    atlas_h = atlas_rows * 16
    atlas = bytearray(atlas_w * atlas_h * 4)
    unavailable_atlas_cells = 0
    for mt_id, entries in enumerate(bank):
        gx = (mt_id % ATLAS_COLUMNS) * 16
        gy = (mt_id // ATLAS_COLUMNS) * 16
        for layer_idx, entry in enumerate(entries):
            sub = layer_idx & 3
            drawn = draw_entry(atlas, atlas_w, atlas_h, gx + (sub & 1) * 8, gy + (sub >> 1) * 8, entry)
            if not drawn:
                unavailable_atlas_cells += 1
    if unavailable_atlas_cells != len(unavailable_secondary_entries):
        raise ExtractionError("atlas transparency count disagrees with validated metatile bank")
    if len(used) == 0 or max(used) >= len(bank):
        raise ExtractionError("invalid used metatile set")

    out_dir.mkdir(parents=True, exist_ok=True)
    artifact_entries: list[dict[str, Any]] = []

    def write_artifact(name: str, data: bytes, role: str, media_type: str, **extra: Any) -> None:
        path = out_dir / name
        path.write_bytes(data)
        item = {"path": name, "role": role, "media_type": media_type, "bytes": len(data), "sha256": sha256_bytes(data)}
        item.update(extra)
        artifact_entries.append(item)

    def png_bytes(img: Image.Image) -> bytes:
        import io
        buf = io.BytesIO()
        img.save(buf, format="PNG")
        return buf.getvalue()

    write_artifact("littleroot_bottom.png", png_bytes(rgba_image(map_w, map_h, bottom)), "runtime-layer-bottom", "image/png", width=map_w, height=map_h, mode="RGBA", pixel_format="8-bit RGBA, straight alpha, index 0 transparent")
    write_artifact("littleroot_top.png", png_bytes(rgba_image(map_w, map_h, top)), "runtime-layer-top-overlay", "image/png", width=map_w, height=map_h, mode="RGBA", pixel_format="8-bit RGBA, straight alpha, index 0 transparent")
    write_artifact("littleroot_full.png", png_bytes(rgba_image(map_w, map_h, full)), "runtime-composited-rgba", "image/png", width=map_w, height=map_h, mode="RGBA", notes="bottom then top; transparent where all contributing pixels use palette index 0")
    write_artifact("littleroot_opaque.png", png_bytes(Image.frombytes("RGB", (map_w, map_h), opaque_rgb)), "runtime-single-image-static", "image/png", width=map_w, height=map_h, mode="RGB", backdrop_rgb=list(backdrop), notes="static single-ground image: full composited over GBA palette slot 0 colour 0")
    preview = Image.frombytes("RGB", (map_w, map_h), opaque_rgb).resize((map_w * 4, map_h * 4), Image.Resampling.NEAREST)
    write_artifact("littleroot_preview.png", png_bytes(preview), "docs-preview-only-4x-nearest", "image/png", width=map_w * 4, height=map_h * 4, mode="RGB")
    write_artifact("littleroot_tileset.png", png_bytes(rgba_image(atlas_w, atlas_h, atlas)), "runtime-metatile-atlas", "image/png", width=atlas_w, height=atlas_h, mode="RGBA", columns=ATLAS_COLUMNS, rows=atlas_rows, cell_px=16, metatile_count=len(bank))
    write_artifact("littleroot_map.bin", map_raw, "source-layout-blockdata", "application/octet-stream", width=width, height=height, words=16)
    write_artifact("littleroot_border.bin", border_raw, "source-layout-border", "application/octet-stream", words=4)

    def hist(values: list[int]) -> dict[str, int]:
        counts: dict[int, int] = {}
        for v in values:
            counts[v] = counts.get(v, 0) + 1
        return {str(k): counts[k] for k in sorted(counts)}

    flat_collision = [v for row in collisions for v in row]
    flat_elevation = [v for row in elevations for v in row]
    map_doc: dict[str, Any] = {
        "schema": "pokemonworld.littleroot-map/1",
        "tool_version": TOOL_VERSION,
        "id": "LAYOUT_LITTLEROOT_TOWN",
        "display_name": "未白镇（室外） / Littleroot Town (outdoor)",
        "width_cells": width,
        "height_cells": height,
        "cell_px": {"width": 16, "height": 16},
        "pixel_size": {"width": map_w, "height": map_h},
        "orientation": "row-major, top-left origin; row 0 is the north edge of the PNG; +x right, +y down",
        "layout": {"table_offset": SYMBOL_LAYOUT_TABLE, "layout_index": layout["layout_index"], "layout_address": layout["layout_address"], "map_ptr": f"0x{layout['map_ptr']:08x}", "border_ptr": f"0x{layout['border_ptr']:08x}"},
        "tilesets": {
            "primary": {"symbol": "gTileset_General", "header_address": f"0x{general['header_address']:08x}", "tile_count": general["tile_count"], "metatile_count": len(general["metatiles"]), "metatile_id_range": [0, len(general["metatiles"]) - 1], "raw_tiles_sha256": general["hashes"]["raw_tiles_sha256"]},
            "secondary": {"symbol": "gTileset_Petalburg", "header_address": f"0x{petalburg['header_address']:08x}", "tile_count": petalburg["tile_count"], "metatile_count": len(petalburg["metatiles"]), "metatile_id_range": [PRIMARY_TILE_LIMIT, PRIMARY_TILE_LIMIT + len(petalburg["metatiles"]) - 1], "raw_tiles_sha256": petalburg["hashes"]["raw_tiles_sha256"]},
            "combined_metatile_count": len(bank),
            "palette_rule": "GBA global banks: primary[0:6] + secondary[6:16]; BGR555 expanded (v<<3)|(v>>2); index 0 transparent",
            "tile_rule": "4bpp; tile index < 512 uses General, >= 512 uses Petalburg[tile_index-512]; flips per layer; TL,TR,BL,BR within each 16x16 cell",
            "out_of_range_secondary_policy": "Petalburg contains 159 real tiles but its raw metatables reference some higher indices. Those raw entries are preserved and render transparent (all-zero pattern -> palette index 0), matching the poryeasy reference renderer. No tile bytes are synthesized.",
        },
        "block_encoding": {
            "storage": "uint16 little-endian per cell, row-major; 800 bytes for 20x20",
            "metatile_id": "(raw & 0x03ff); bank index 0..655",
            "collision": "(raw >> 10) & 0x03 (raw ROM collision code; gameplay meaning is not interpreted by this asset tool)",
            "elevation": "(raw >> 12) & 0x0f",
        },
        "metatile_ids": metatile_ids,
        "collision": collisions,
        "elevation": elevations,
        "used_metatile_ids": used,
        "unresolved_tile_references": {
            "policy": "transparent-static-render",
            "secondary_real_tile_ids": [PRIMARY_TILE_LIMIT, PRIMARY_TILE_LIMIT + len(secondary_tiles) - 1],
            "all_entries_in_combined_bank": unavailable_secondary_entries,
            "entries_covered_by_this_map": unavailable_in_map,
            "atlas_transparent_out_of_range_entries": unavailable_atlas_cells,
            "note": "id+slot identify an entry; pixel_origin is its top-left on littleroot_bottom/top before per-pixel flips. The raw ROM tables remain unmodified.",
        },
        "stats": {
            "unique_metatiles_used": len(used),
            "collision_histogram": hist(flat_collision),
            "elevation_histogram": hist(flat_elevation),
            "opaque_ratio_full_rgba": round(opaque_pixels / total_pixels, 6),
            "transparent_pixels_full_rgba": total_pixels - opaque_pixels,
            "unresolved_secondary_entries_in_bank": len(unavailable_secondary_entries),
            "unresolved_secondary_entries_in_map": len(unavailable_in_map),
        },
        "atlas": {"image": "littleroot_tileset.png", "columns": ATLAS_COLUMNS, "rows": atlas_rows, "cell_px": 16, "pixel_size": {"width": atlas_w, "height": atlas_h}, "metatile_count": len(bank), "id_to_pixel": "x=(id % 8)*16, y=(id // 8)*16; each cell is bottom layers 0..3 then top layers 4..7"},
        "world_mapping": {
            "status": "informational contract for world-core; no Godot scene or gameplay placement is authored by the asset tool",
            "cell_to_texture_pixel": "x_px=col*16, y_px=row*16; rect=(x_px,y_px,16,16)",
            "east_west": "+col maps to +X in the Godot town mount",
            "north_south": "row 0 (north/top) maps toward -Z; increasing row maps toward +Z; PNG y is never directly a Godot Y (up) coordinate",
            "suggested_plane": "A flat ground texture/PlaneMesh using littleroot_opaque.png at whole-cell scale; t3 owns actual mesh, rotation, scale, spawning and collision policy.",
        },
        "coverage": {
            "included": ["Littleroot Town outdoor layout 20x20", "General + Petalburg tilesets needed by this layout", "bottom/top/full static renders, combined metatile atlas, raw blockdata and border"],
            "not_included": ["indoor house/lab layouts", "animated water/flower frames", "NPC/player sprites, portraits, dialogue, scripts, music/SFX", "gameplay object events, warps, shops or quest logic", "3D meshes/collision bodies authored for Godot"],
        },
    }
    map_json = (json.dumps(map_doc, ensure_ascii=False, indent=2) + "\n").encode("utf-8")
    write_artifact("littleroot_map.json", map_json, "machine-readable-map-and-provenance", "application/json")

    manifest: dict[str, Any] = {
        "schema": "pokemonworld.littleroot-assets/1",
        "name": "PokemonWorld M1 - Littleroot outdoor asset pack",
        "tool": {"path": "tools/assets/extract_littleroot.py", "version": TOOL_VERSION, "license_for_tool_code": "project code; ported ROM format logic uses hypercutter MIT option"},
        "source": {"reference_package": package_meta, "rom": rom_meta, "layout_id": "LAYOUT_LITTLEROOT_TOWN", "layout_index": EXPECTED_LAYOUT_INDEX},
        "render_summary": {"map_px": [map_w, map_h], "cell_px": [16, 16], "cells": [width, height], "opaque_pixels": opaque_pixels, "total_pixels": total_pixels, "opaque_ratio": round(opaque_pixels / total_pixels, 6), "backdrop_rgb": list(backdrop), "primary_tile_count": general["tile_count"], "secondary_tile_count": petalburg["tile_count"], "primary_metatile_count": len(general["metatiles"]), "secondary_metatile_count": len(petalburg["metatiles"]), "combined_metatile_count": len(bank), "unavailable_secondary_entries_in_bank": len(unavailable_secondary_entries), "unavailable_secondary_entries_in_map": len(unavailable_in_map), "palette_banks": {"0..5": "General[0:6]", "6..15": "Petalburg[6:16]"}, "out_of_range_secondary_policy": "transparent"},
        "artifacts": artifact_entries,
        "references": [
            {"project": "cuebitt/hypercutter", "url": "https://github.com/cuebitt/hypercutter", "commit": "e8c4e137950ae0a071634472af3d97c743cf1b1a", "license": "MIT OR Apache-2.0 (notice in tools/assets/THIRD_PARTY_NOTICES.md)", "used": "symbol table constants and ROM tileset/render format semantics; minimal subset independently ported to Python", "local_modifications": "No Rust build; only emerald symbols gMapLayouts/gTileset_* and LZ10/4bpp/tile-flip/palette-merge rules. Added layout pointer validation, complete metatile bank compositing and artifact manifest."},
            {"project": "pret/pokeemerald", "url": "https://github.com/pret/pokeemerald", "commit": "d2e25d26edb99e4341377c8c42af1c41e452a635", "license": "No SPDX license declared in repository; reference only, no source or assets copied into the deliverable", "used": "Research validation only: confirmed layout index/order and dimensions, and that local map.bin, border.bin, metatiles.bin and attributes match the decomp; the pinned tree was also the temporary input for the independent poryeasy golden preview. The generator never reads this repository."},
            {"project": "eonlynx/poryeasy", "url": "https://github.com/eonlynx/poryeasy", "commit": "21f57e120a81b2bdc301a7f059c2d9763c3e0b9a", "license": "MIT", "used": "Independent golden reference only: exported LittlerootTown from a temporary decomp tree to check the static map appearance and palette-bank semantics. No poryeasy code or exported assets are copied into this deliverable; it is not a runtime dependency and does not produce these artifacts.", "reason_not_used_as_generator": "The deliverable must derive from the local reference ROM without requiring a decomp checkout; direct extraction is smaller and reproducible."},
            {"project": "huderlem/porymap", "url": "https://github.com/huderlem/porymap", "commit": "26b919d7ff4b54152de010abd5bf344af2ebe116", "license": "LGPL-3.0", "used": "Read-only survey of tile/palette index semantics and out-of-range secondary index behavior; not adopted, no source copied, not a dependency."},
        ],
        "rights_note": "Open-source licenses cover tools/code only. Extracted Nintendo/Game Freak art and map data come from the user's private reference ROM and are not relicensed by this pipeline; confirm distribution rights before shipping or replace with original art.",
    }
    manifest_bytes = (json.dumps(manifest, ensure_ascii=False, indent=2) + "\n").encode("utf-8")
    (out_dir / "manifest.json").write_bytes(manifest_bytes)

    print(f"rendered {width}x{height} cells -> {map_w}x{map_h}px; used metatiles={len(used)}; opaque={opaque_pixels}/{total_pixels} ({opaque_pixels / total_pixels:.2%})")
    print(f"out-of-range Petalburg tile references rendered transparent: {len(unavailable_secondary_entries)} entries in raw bank, {len(unavailable_in_map)} covered map entries")
    print(f"wrote {len(artifact_entries)} artifacts + manifest.json to {out_dir}")
    for item in artifact_entries:
        print(f"  {item['path']:<28} {item['bytes']:>8} bytes  sha256={item['sha256'][:16]}...")


def main(argv: list[str]) -> int:
    args = parse_args(argv)
    try:
        if args.verify:
            return verify_existing(args.out)
        extract(args.package, args.out)
        return 0
    except (ExtractionError, zipfile.BadZipFile, OSError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
        sys.stderr.reconfigure(encoding="utf-8")
    raise SystemExit(main(sys.argv[1:]))
