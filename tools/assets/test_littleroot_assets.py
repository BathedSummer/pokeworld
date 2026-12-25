#!/usr/bin/env python3
"""Regression checks for the derived Littleroot asset pack (no ROM access).

Run from the project root:
    python -m unittest discover -s tools/assets -p "test_*.py" -v

Requires only the standard library and Pillow.  The optional golden-image
comparison is documented in docs/assets-littleroot.md; these tests remain
self-contained and verify internal consistency plus pinned SHA-256 digests.
"""
from __future__ import annotations

import hashlib
import json
import struct
import unittest
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "assets" / "littleroot"


class LittlerootAssetTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.manifest = json.loads((OUT / "manifest.json").read_text(encoding="utf-8"))
        cls.map_doc = json.loads((OUT / "littleroot_map.json").read_text(encoding="utf-8"))

    def test_manifest_digests_and_sizes(self) -> None:
        manifest = self.manifest
        self.assertEqual(manifest["schema"], "pokemonworld.littleroot-assets/1")
        self.assertEqual(manifest["tool"]["version"], "1.1.0")
        self.assertEqual(len(manifest["artifacts"]), 9)
        for artifact in manifest["artifacts"]:
            path = OUT / artifact["path"]
            self.assertTrue(path.is_file(), artifact["path"])
            data = path.read_bytes()
            self.assertEqual(len(data), artifact["bytes"], artifact["path"])
            self.assertEqual(hashlib.sha256(data).hexdigest(), artifact["sha256"], artifact["path"])

    def test_images_decode_with_expected_dimensions_and_modes(self) -> None:
        expected = {
            "littleroot_bottom.png": ((320, 320), "RGBA"),
            "littleroot_top.png": ((320, 320), "RGBA"),
            "littleroot_full.png": ((320, 320), "RGBA"),
            "littleroot_opaque.png": ((320, 320), "RGB"),
            "littleroot_preview.png": ((1280, 1280), "RGB"),
            "littleroot_tileset.png": ((128, 1312), "RGBA"),
        }
        for name, (size, mode) in expected.items():
            with Image.open(OUT / name) as image:
                image.load()
                self.assertEqual(image.format, "PNG", name)
                self.assertEqual(image.size, size, name)
                self.assertEqual(image.mode, mode, name)

    def _rgba(self, name: str) -> bytes:
        with Image.open(OUT / name) as image:
            self.assertEqual(image.mode, "RGBA")
            return image.tobytes()

    def test_layer_composition_and_preview(self) -> None:
        bottom = self._rgba("littleroot_bottom.png")
        top = self._rgba("littleroot_top.png")
        full = self._rgba("littleroot_full.png")
        opaque = (OUT / "littleroot_opaque.png").read_bytes()
        with Image.open(OUT / "littleroot_opaque.png") as image:
            rgb = image.tobytes()
            preview = image.resize((1280, 1280), Image.Resampling.NEAREST)
        with Image.open(OUT / "littleroot_preview.png") as image:
            self.assertEqual(preview.tobytes(), image.tobytes())
        self.assertTrue(opaque.startswith(b"\x89PNG\r\n\x1a\n"))
        backdrop = bytes(self.manifest["render_summary"]["backdrop_rgb"])
        nonzero_bottom = nonzero_top = 0
        for i in range(0, len(bottom), 4):
            lower = bottom[i:i + 4]
            upper = top[i:i + 4]
            if lower[3]:
                nonzero_bottom += 1
            if upper[3]:
                nonzero_top += 1
            chosen = upper if upper[3] else lower
            self.assertEqual(full[i:i + 4], chosen)
            self.assertEqual(chosen[3], 255)
            self.assertEqual(rgb[i // 4 * 3:i // 4 * 3 + 3], chosen[:3] if chosen[3] else backdrop)
        self.assertEqual(nonzero_bottom, 101888)
        self.assertEqual(nonzero_top, 13827)
        self.assertEqual(self.map_doc["stats"]["transparent_pixels_full_rgba"], 0)
        self.assertEqual(sum(1 for a in full[3::4] if a == 255), 102400)

    def test_map_grid_matches_raw_rom_words(self) -> None:
        doc = self.map_doc
        self.assertEqual(doc["schema"], "pokemonworld.littleroot-map/1")
        self.assertEqual(doc["tool_version"], "1.1.0")
        self.assertEqual((doc["width_cells"], doc["height_cells"]), (20, 20))
        self.assertEqual(doc["pixel_size"], {"width": 320, "height": 320})
        self.assertEqual((len(doc["metatile_ids"]), len(doc["metatile_ids"][0])), (20, 20))
        words = struct.unpack("<400H", (OUT / "littleroot_map.bin").read_bytes())
        seen = set()
        for i, word in enumerate(words):
            row, col = divmod(i, 20)
            mt_id = word & 0x03FF
            self.assertEqual(doc["metatile_ids"][row][col], mt_id)
            self.assertEqual(doc["collision"][row][col], (word >> 10) & 3)
            self.assertEqual(doc["elevation"][row][col], (word >> 12) & 15)
            seen.add(mt_id)
        self.assertEqual(sorted(seen), doc["used_metatile_ids"])
        self.assertEqual(len(seen), 63)
        self.assertEqual(doc["stats"]["unique_metatiles_used"], 63)
        self.assertEqual(len((OUT / "littleroot_border.bin").read_bytes()), 8)

    def test_out_of_range_secondary_entries_are_explicit_and_transparent(self) -> None:
        doc = self.map_doc
        unresolved = doc["unresolved_tile_references"]
        self.assertEqual(unresolved["policy"], "transparent-static-render")
        self.assertEqual(unresolved["secondary_real_tile_ids"], [512, 670])
        bank_entries = unresolved["all_entries_in_combined_bank"]
        map_entries = unresolved["entries_covered_by_this_map"]
        self.assertEqual(len(bank_entries), 8)
        self.assertEqual(len(map_entries), 8)
        self.assertEqual({e["metatile_id"] for e in bank_entries}, {586, 587})
        self.assertEqual({e["tile_index"] for e in bank_entries}, {800, 801, 802, 803, 816, 817, 818, 819})
        self.assertTrue(all(e["rendered_as"] == "transparent" for e in bank_entries))
        self.assertTrue(all(e["layer"] == "bottom" for e in bank_entries))
        bottom = self._rgba("littleroot_bottom.png")
        for entry in map_entries:
            px, py = entry["pixel_origin"]
            self.assertIn((entry["row"], entry["col"]), {(13, 4), (13, 5)})
            for y in range(py, py + 8):
                for x in range(px, px + 8):
                    self.assertEqual(bottom[(y * 320 + x) * 4 + 3], 0, (x, y, entry))
        self.assertEqual(unresolved["atlas_transparent_out_of_range_entries"], 8)
        self.assertEqual(doc["tilesets"]["combined_metatile_count"], 656)
        self.assertEqual(doc["tilesets"]["primary"]["tile_count"], 512)
        self.assertEqual(doc["tilesets"]["secondary"]["tile_count"], 159)

    def test_derived_pack_contains_no_raw_game_archives_or_executables(self) -> None:
        forbidden = {".gba", ".nds", ".z64", ".n64", ".zip", ".exe", ".dll"}
        for path in OUT.rglob("*"):
            if path.is_file():
                self.assertNotIn(path.suffix.lower(), forbidden, str(path))
                self.assertLess(path.stat().st_size, 100_000, str(path))


if __name__ == "__main__":
    unittest.main()
