#!/usr/bin/env python3
"""Build the t3 runtime ground art from t2's imported Little Root assets.

This is a deterministic art helper, not a runtime dependency.  It removes the
flat painted objects from a copy of the source layout (leaving the authentic
GBA grass tile), then paints a readable town path network and stone plaza that
match the 3D town layout in `littleroot.gd`.

Inputs (read only):
  assets/littleroot/littleroot_tileset.png
Outputs:
  scenes/littleroot/art/littleroot_grass_tile.png  (64x64, one 4x grass tile)
  scenes/littleroot/art/littleroot_ground.png      (1280x1280, 32m x 32m)
"""

from __future__ import annotations

import math
import random
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[2]
ATLAS = ROOT / "assets" / "littleroot" / "littleroot_tileset.png"
OUT_DIR = ROOT / "scenes" / "littleroot" / "art"

CELL = 1.6  # metres per source metatile
MAP_MIN = -16.0
MAP_MAX = 16.0
PX = 1280
PPM = PX / 32.0  # 40 final pixels per metre
SS = 2  # supersampling for smooth path edges


def to_px(x: float, z: float, scale: float = 1.0) -> tuple[float, float]:
    return ((x - MAP_MIN) * PPM * scale, (z - MAP_MIN) * PPM * scale)


def draw_round_line(draw: ImageDraw.ImageDraw, pts: list[tuple[float, float]], width_m: float, fill, scale: float = 1.0) -> None:
    w = max(1, round(width_m * PPM * scale))
    pts_px = [to_px(x, z, scale) for x, z in pts]
    draw.line(pts_px, fill=fill, width=w, joint="curve")
    r = w / 2.0
    for x, y in pts_px:
        draw.ellipse((x - r, y - r, x + r, y + r), fill=fill)


def draw_disc(draw: ImageDraw.ImageDraw, x: float, z: float, radius_m: float, fill, scale: float = 1.0) -> None:
    cx, cy = to_px(x, z, scale)
    r = radius_m * PPM * scale
    draw.ellipse((cx - r, cy - r, cx + r, cy + r), fill=fill)


def main() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    atlas = Image.open(ATLAS).convert("RGBA")
    # Metatile id 1 is the common plain grass tile (16x16 source pixels).
    grass16 = atlas.crop((16, 0, 32, 16)).convert("RGB")
    grass64 = grass16.resize((64, 64), Image.Resampling.NEAREST)
    grass64.save(OUT_DIR / "littleroot_grass_tile.png")

    # 20x20 cells, each cell is a 64x64 block of the same grass tile.
    base = Image.new("RGB", (PX, PX))
    for row in range(20):
        for col in range(20):
            base.paste(grass64, (col * 64, row * 64))

    # All path shapes are drafted at 2x then reduced: round joins and clean
    # edges, with a slightly darker hand-packed-earth border.
    size = PX * SS
    shapes = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    outline = (181, 153, 109, 255)
    fill = (228, 205, 160, 255)

    plaza = (0.15, 2.15)
    plaza_radius = 2.08
    plaza_outline_pts = []
    plaza_pts = []
    for i in range(96):
        a = 2.0 * math.pi * i / 96.0
        wobble = 0.035 * math.sin(5.0 * a + 0.4) + 0.025 * math.cos(7.0 * a)
        for rr, dest in ((plaza_radius + 0.055, plaza_outline_pts), (plaza_radius * (1.0 + wobble), plaza_pts)):
            dest.append(to_px(plaza[0] + math.cos(a) * rr, plaza[1] + math.sin(a) * rr, SS))

    paths = [
        # South -> north route, curving gently through the central meadow to
        # the gap between the tree rows (cols 10-11).
        (1.55, [(0.15, 1.5), (0.15, 0.2), (0.2, -2.0), (0.35, -4.5), (0.65, -7.0), (1.1, -9.5), (1.45, -12.0), (1.6, -14.3), (1.6, -16.2)]),
        # Player home (west) and rival home (east) doorsteps.
        (1.18, [(-1.65, 1.65), (-3.2, 0.65), (-4.8, -0.15), (-6.0, -0.75), (-6.95, -1.12)]),
        (1.18, [(1.95, 1.65), (3.2, 0.65), (4.8, -0.15), (6.0, -0.75), (6.95, -1.12)]),
        # Birch lab front door.
        (1.32, [(-0.7, 3.55), (-1.6, 5.1), (-2.55, 6.75), (-3.25, 8.7), (-3.65, 10.3), (-3.85, 11.92)]),
        # Eastern branch to the pond's west bank.
        (1.05, [(1.75, 3.05), (2.85, 4.15), (3.8, 5.35), (4.35, 6.65), (4.8, 7.8), (5.3, 8.65)]),
    ]

    draw = ImageDraw.Draw(shapes)
    # 1) every border first
    draw.polygon(plaza_outline_pts, fill=outline)
    for width, pts in paths:
        draw_round_line(draw, pts, width + 0.14, outline, SS)
    # 2) every fill next, so junctions merge without seams
    draw.polygon(plaza_pts, fill=fill)
    for width, pts in paths:
        draw_round_line(draw, pts, width, fill, SS)
        draw_round_line(draw, pts, width * 0.46, (237, 220, 182, 255), SS)

    # 3) plaza's hand-laid stone rings and central medallion
    cx, cy = to_px(plaza[0], plaza[1], SS)
    r_final = PPM * SS
    for radius_m, col, width_m in (
        (1.58, (173, 148, 105, 150), 0.045),
        (1.13, (184, 160, 118, 105), 0.035),
    ):
        r = radius_m * r_final
        draw.ellipse((cx - r, cy - r, cx + r, cy + r), outline=col, width=max(1, round(width_m * r_final)))
    for i in range(16):
        a = 2.0 * math.pi * i / 16.0 + 0.12
        x1, y1 = to_px(plaza[0] + math.cos(a) * 0.82, plaza[1] + math.sin(a) * 0.82, SS)
        x2, y2 = to_px(plaza[0] + math.cos(a) * 1.08, plaza[1] + math.sin(a) * 1.08, SS)
        draw.line((x1, y1, x2, y2), fill=(161, 135, 96, 115), width=max(1, round(0.022 * r_final)))
    # central inlaid stone disc
    draw_disc(draw, plaza[0], plaza[1], 0.68, (170, 143, 101, 255), SS)
    draw_disc(draw, plaza[0], plaza[1], 0.59, (224, 199, 151, 255), SS)
    draw_disc(draw, plaza[0], plaza[1], 0.38, (197, 166, 117, 255), SS)
    draw_disc(draw, plaza[0], plaza[1], 0.30, (236, 219, 181, 255), SS)
    # tiny leaf/compass star etched in the medallion
    for i in range(4):
        a = i * math.pi / 2.0 + math.pi / 4.0
        p1 = to_px(plaza[0] + math.cos(a) * 0.25, plaza[1] + math.sin(a) * 0.25, SS)
        p2 = to_px(plaza[0] - math.cos(a) * 0.25, plaza[1] - math.sin(a) * 0.25, SS)
        p3 = to_px(plaza[0] + math.cos(a + math.pi / 2.0) * 0.08, plaza[1] + math.sin(a + math.pi / 2.0) * 0.08, SS)
        p4 = to_px(plaza[0] + math.cos(a - math.pi / 2.0) * 0.08, plaza[1] + math.sin(a - math.pi / 2.0) * 0.08, SS)
        draw.polygon([p1, p3, p2, p4], fill=(170, 143, 101, 185))

    overlay = shapes.resize((PX, PX), Image.Resampling.LANCZOS)
    ground = Image.alpha_composite(base.convert("RGBA"), overlay)

    # 4) deterministic gravel speckle confined to path pixels for a tactile,
    # pixel-craft surface; subtle enough to keep routes clean.
    rng = random.Random(101)
    alpha = overlay.getchannel("A")
    speck = Image.new("RGBA", (PX, PX), (0, 0, 0, 0))
    sd = ImageDraw.Draw(speck)
    count = 0
    while count < 980:
        x = rng.randrange(PX)
        y = rng.randrange(PX)
        if alpha.getpixel((x, y)) < 235:
            continue
        count += 1
        r = rng.choice((1, 1, 1, 2, 2, 3))
        if rng.random() < 0.58:
            col = rng.choice(((146, 117, 78, 46), (154, 126, 85, 38), (248, 235, 204, 58)))
        else:
            col = rng.choice(((248, 236, 208, 76), (108, 86, 58, 42)))
        sd.ellipse((x - r, y - r, x + r, y + r), fill=col)
    ground = Image.alpha_composite(ground, speck)
    ground.convert("RGB").save(OUT_DIR / "littleroot_ground.png")
    print("Ground art written:", OUT_DIR / "littleroot_ground.png", ground.size)
    print("Grass tile written:", OUT_DIR / "littleroot_grass_tile.png", grass64.size)


if __name__ == "__main__":
    main()
