#!/usr/bin/env python3
"""Generate the deterministic H01 outdoor region for PokemonWorld Stage 2.

The region is one continuous, walkable island rather than a collection of
separate demos:

* a low town terrace (lab, two orange-roof cottages, pond),
* a winding trail with a wooden bridge crossing a river cut into the terrain,
* a middle forest terrace and a higher 101 highland terrace joined by ramps,
* a trail head and cliff-bordered highlands that continue north of the arch.

Run with the bundled Python (the system ``python`` is not on PATH here):

  C:\\Users\\1\\.dsh\\dsh-runtimes\\dsh-primary-runtime\\dependencies\\python\\python.exe ^
      tools/world/generate_h01_region.py --print-stats

Only the Python standard library is used. Output is byte-for-byte deterministic.
Coordinates are metres: +X east (screen right), +Z south (screen near), Y up.
"""
from __future__ import annotations

import argparse
import json
import math
import random
import sys
from pathlib import Path
from typing import Iterable, Sequence

PROJECT_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_OUTPUT = PROJECT_ROOT / "data" / "world" / "h01_region.json"

REGION_ID = "H01"
DISPLAY_NAME_ZH = "H01 西南原野 · 阶段二连续地形试验段"
SEED = 20261225
CHUNK_SIZE = 32.0
GRID_COLS = 9
GRID_ROWS = 9
VIEW_RADIUS = 2
MAX_LOADED_CHUNKS = 25
SAMPLE_SPACING = 2.0
SAMPLES_X = 145
SAMPLES_Z = 145
SUBDIVISIONS = 16
SEA_LEVEL = 0.0
WALKABLE_MIN_HEIGHT = 0.45
PATH_WIDTH = 4.2
BUDGETS = {
    "max_trees_per_chunk": 12,
    "max_rocks_per_chunk": 4,
    "max_flower_patches_per_chunk": 1,
    "max_meshes_per_chunk": 192,
}

# ---------------------------------------------------------------------------
# Island outline and designed terraces
# ---------------------------------------------------------------------------
CENTER_X = 144.0
CENTER_Z = 144.0
RADIUS_X = 96.0
RADIUS_Z = 100.0

LOWLAND_Y = 1.25
FOREST_Y = 4.55
HIGHLAND_Y = 8.35

# Building pads: id -> (cx, cz, pad_y, half_x, half_z, blend_falloff)
PADS = {
    "birch_lab": (140.0, 214.0, 1.38, 6.75, 5.35, 5.6),
    "home_cottage": (104.5, 218.4, 1.46, 5.55, 4.55, 5.0),
    "rival_cottage": (165.2, 214.8, 1.40, 5.55, 4.55, 5.0),
}

# Pond in front of the lab, east of the western cottage loop.
POND_CX, POND_CZ = 121.0, 226.0
POND_RX, POND_RZ = 6.2, 4.4
POND_BED = -1.28
POND_CORE = 0.78
POND_OUTER = 1.25

# Bridge centre and dimensions.  width/depth are world metres.
BRIDGE_C = (115.0, 199.0)
BRIDGE_DECK_Y = 1.72
BRIDGE_WIDTH = 5.6
BRIDGE_SPAN = 13.0
BRIDGE_DECK_THICKNESS = 0.26

# Path control points (south -> north).  The trail is a real continuous road:
# lab forecourt -> rival cottage -> pond south/west bank -> home cottage ->
# river bridge -> forest gate -> arch -> northern highland continuation.
PATH_CONTROLS = (
    (140.0, 221.4),
    (147.0, 223.2),
    (154.0, 223.0),
    (160.0, 222.0),
    (164.3, 221.2),
    (167.0, 220.8),
    (169.2, 223.4),
    (165.2, 228.4),
    (156.0, 231.3),
    (146.0, 232.7),
    (137.0, 233.2),
    (129.0, 233.1),
    (121.5, 232.8),
    (115.5, 232.1),
    (111.2, 229.8),
    (109.2, 225.8),
    (105.0, 224.2),
    (100.0, 224.1),
    (96.3, 222.3),
    (94.6, 218.0),
    (94.4, 213.0),
    (97.2, 210.0),
    (103.5, 208.5),
    (109.5, 206.3),
    (112.8, 203.2),
    (115.0, 199.0),
    (117.3, 194.9),
    (120.5, 190.0),
    (125.5, 183.0),
    (130.5, 177.0),
    (132.8, 171.0),
    (132.5, 164.0),
    (133.0, 156.0),
    (136.0, 148.5),
    (139.8, 141.0),
    (141.0, 133.0),
    (139.5, 125.0),
    (136.0, 118.0),
    (133.0, 112.0),
    (131.0, 105.0),
    (130.2, 97.5),
    (132.8, 90.0),
    (137.5, 83.5),
    (141.2, 77.0),
    (143.0, 70.0),
    (142.5, 63.0),
)
PATH_SAMPLES_PER_SPAN = 2
SPAWN_X = 140.0
SPAWN_Z = 221.4
MAX_GRADE = 0.105
BRIDGE_FLAT_HALF = 7.2


# ---------------------------------------------------------------------------
# Small maths helpers
# ---------------------------------------------------------------------------
def clamp(value: float, low: float, high: float) -> float:
    return max(low, min(high, value))


def lerp(a: float, b: float, t: float) -> float:
    return a + (b - a) * t


def smoothstep(edge0: float, edge1: float, value: float) -> float:
    if edge0 == edge1:
        return 0.0 if value < edge0 else 1.0
    t = clamp((value - edge0) / (edge1 - edge0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def island_radius(theta: float) -> float:
    raw = (
        1.0
        - 0.048 * math.cos(2.0 * theta)
        + 0.028 * math.sin(theta)
        + 0.030 * math.sin(3.0 * theta + 0.8)
        + 0.018 * math.sin(5.0 * theta + 0.3)
    )
    return clamp(raw, 0.88, 1.10)


def normalized_q(x: float, z: float) -> tuple[float, float, float]:
    dx = (x - CENTER_X) / RADIUS_X
    dz = (z - CENTER_Z) / RADIUS_Z
    rho = math.hypot(dx, dz)
    theta = math.atan2(dz, dx)
    return island_radius(theta) - rho, theta, rho


def round3(value: float) -> float:
    out = round(float(value), 3)
    return 0.0 if abs(out) < 0.0005 else out


def wrap_degrees(angle: float) -> float:
    while angle > 180.0:
        angle -= 360.0
    while angle < -180.0:
        angle += 360.0
    return angle


# ---------------------------------------------------------------------------
# Height-field composition
# ---------------------------------------------------------------------------
def coastal_height(x: float, z: float, phases: Sequence[float]) -> float:
    """Natural coastline + low dunes; the town lowland sits on this shelf."""
    q, _theta, _rho = normalized_q(x, z)
    if q < 0.0:
        return max(-0.25 + 10.5 * q, -4.8)
    a, b, c = phases
    dunes = 0.16 * math.sin(x * 0.19 + z * 0.11 + a) * math.cos(z * 0.15 - x * 0.07 + b)
    return -0.25 + 5.2 * q + smoothstep(0.03, 0.20, q) * (dunes + 0.05 * math.sin(x * 0.31 + c))


def make_base_sampler(phases: Sequence[float]):
    """One sculpted landform: town shelf -> forest terrace -> 101 highland.

    Terrace lips follow gently curved east-west contours.  Each lip is a real
    height step in the field (not a decal), so the planner colours its steep
    faces as rock.  The trail profile later cuts a gentle ramp through them.
    """

    def base_height(x: float, z: float) -> float:
        coastal = coastal_height(x, z, phases)
        q, _theta, _rho = normalized_q(x, z)
        if q <= 0.0:
            return coastal
        inland = smoothstep(0.075, 0.30, q)

        # Curved riser centres.  Sampling every 2 m keeps both lips crisp.
        zc1 = 195.2 + 3.1 * math.sin(x * 0.071 + 0.4) + 1.15 * math.sin(x * 0.16 + 1.1)
        zc2 = 126.3 + 2.7 * math.sin(x * 0.063 + 1.0) + 1.0 * math.sin(x * 0.15 + 0.3)
        s1 = smoothstep(zc1 + 1.72, zc1 - 1.72, z)
        s2 = smoothstep(zc2 + 1.56, zc2 - 1.56, z)

        low = LOWLAND_Y + 0.17 * math.sin(x * 0.19 + z * 0.07 + 0.3) + 0.08 * math.cos(z * 0.23 - x * 0.05)
        mid = FOREST_Y + 0.42 * math.sin(x * 0.081 + z * 0.043 + 0.8) + 0.24 * math.cos(x * 0.135 - z * 0.095 + 0.2)
        high = HIGHLAND_Y + 0.56 * math.sin(x * 0.076 + z * 0.052 + 1.4) + 0.29 * math.sin(x * 0.132 - z * 0.108 + 0.5)

        # A rugged knoll on the eastern 101 highland (away from the trail).
        ex = (x - 178.0) / 9.0
        ez = (z - 96.0) / 11.0
        high += 3.4 * math.exp(-0.5 * (ex * ex + ez * ez))
        # A lower rocky shoulder west of the high pass.
        wx = (x - 111.0) / 7.5
        wz = (z - 108.0) / 9.0
        high += 1.85 * math.exp(-0.5 * (wx * wx + wz * wz))
        # Soft forest rolls away from the corridor.
        fx = (x - 168.0) / 15.0
        fz = (z - 174.0) / 17.0
        mid += 0.85 * math.exp(-0.5 * (fx * fx + fz * fz))

        designed = low + (mid - low) * s1 + (high - mid) * s2
        return lerp(coastal, designed, inland)

    return base_height


def rect_pad_weight(x: float, z: float, pad: Sequence[float]) -> float:
    cx, cz, _py, hx, hz, falloff = pad
    dx = max(abs(x - cx) - hx, 0.0)
    dz = max(abs(z - cz) - hz, 0.0)
    d = math.hypot(dx, dz)
    return 1.0 - smoothstep(0.0, falloff, d)


def make_padded_sampler(base):
    pads = tuple(PADS.values())

    def padded(x: float, z: float) -> float:
        h = base(x, z)
        for pad in pads:
            w = rect_pad_weight(x, z, pad)
            if w > 0.0:
                h = lerp(h, pad[2], w)
        return h

    return padded


# ---------------------------------------------------------------------------
# Polylines, profiles and carving
# ---------------------------------------------------------------------------
def catmull_rom_polyline(controls: Sequence[Sequence[float]], per_span: int) -> list[tuple[float, float]]:
    points: list[tuple[float, float]] = []
    count = len(controls)
    for i in range(count - 1):
        p0 = controls[max(i - 1, 0)]
        p1 = controls[i]
        p2 = controls[i + 1]
        p3 = controls[min(i + 2, count - 1)]
        for step in range(per_span):
            t = step / float(per_span)
            t2 = t * t
            t3 = t2 * t
            out = []
            for k in (0, 1):
                val = 0.5 * (
                    2.0 * p1[k]
                    + (-p0[k] + p2[k]) * t
                    + (2.0 * p0[k] - 5.0 * p1[k] + 4.0 * p2[k] - p3[k]) * t2
                    + (-p0[k] + 3.0 * p1[k] - 3.0 * p2[k] + p3[k]) * t3
                )
                out.append(val)
            points.append((out[0], out[1]))
    points.append((float(controls[-1][0]), float(controls[-1][1])))
    return points


def cumulative_lengths(polyline: Sequence[tuple[float, float]]) -> list[float]:
    out = [0.0]
    for i in range(len(polyline) - 1):
        out.append(out[-1] + math.hypot(polyline[i + 1][0] - polyline[i][0], polyline[i + 1][1] - polyline[i][1]))
    return out


def gaussian_smooth(values: Sequence[float], sigma: float) -> list[float]:
    radius = max(1, int(math.ceil(3.0 * sigma)))
    weights = [math.exp(-0.5 * (k / sigma) ** 2) for k in range(-radius, radius + 1)]
    n = len(values)
    out: list[float] = []
    for i in range(n):
        acc = 0.0
        wsum = 0.0
        for j, w in enumerate(weights):
            src = min(n - 1, max(0, i + (j - radius)))
            acc += values[src] * w
            wsum += w
        out.append(acc / wsum)
    return out


def closest_point_on_polyline(
    x: float, z: float, polyline: Sequence[tuple[float, float]], cumulative: Sequence[float] | None = None
) -> tuple[float, float, float, int, float, float]:
    """Returns distance^2, arc length, nearest x, segment, u, tangent dot info unused."""
    best_d2 = float("inf")
    best_i = 0
    best_u = 0.0
    best_x = polyline[0][0]
    best_z = polyline[0][1]
    for i in range(len(polyline) - 1):
        ax, az = polyline[i]
        bx, bz = polyline[i + 1]
        abx = bx - ax
        abz = bz - az
        denom = abx * abx + abz * abz
        if denom <= 1e-12:
            continue
        u = clamp(((x - ax) * abx + (z - az) * abz) / denom, 0.0, 1.0)
        cx = ax + abx * u
        cz = az + abz * u
        dx = x - cx
        dz = z - cz
        d2 = dx * dx + dz * dz
        if d2 < best_d2:
            best_d2 = d2
            best_i = i
            best_u = u
            best_x = cx
            best_z = cz
    arc = 0.0
    if cumulative is not None:
        arc = cumulative[best_i] + (cumulative[best_i + 1] - cumulative[best_i]) * best_u
    return best_d2, arc, best_x, best_i, best_u, best_z


def point_and_tangent_at_arc(
    polyline: Sequence[tuple[float, float]], cumulative: Sequence[float], arc: float
) -> tuple[float, float, float, float]:
    target = clamp(arc, 0.0, cumulative[-1])
    for i in range(len(polyline) - 1):
        if cumulative[i + 1] >= target or i == len(polyline) - 2:
            seg = cumulative[i + 1] - cumulative[i]
            u = 0.0 if seg <= 1e-12 else clamp((target - cumulative[i]) / seg, 0.0, 1.0)
            ax, az = polyline[i]
            bx, bz = polyline[i + 1]
            dx = bx - ax
            dz = bz - az
            length = math.hypot(dx, dz)
            if length <= 1e-12:
                return ax, az, 0.0, -1.0
            return ax + dx * u, az + dz * u, dx / length, dz / length
    return (*polyline[-1], 0.0, -1.0)


def tangent_at_arc(polyline: Sequence[tuple[float, float]], cumulative: Sequence[float], arc: float) -> tuple[float, float]:
    """Central-difference tangent over a small arc window for a smooth facing."""
    total = cumulative[-1]
    eps = 1.0
    ax, az, _dx, _dz = point_and_tangent_at_arc(polyline, cumulative, max(0.0, arc - eps))
    bx, bz, _dx, _dz = point_and_tangent_at_arc(polyline, cumulative, min(total, arc + eps))
    dx = bx - ax
    dz = bz - az
    length = math.hypot(dx, dz)
    if length <= 1e-12:
        return (0.0, -1.0)
    return (dx / length, dz / length)


def build_path_profile(raw: Sequence[float], cumulative: Sequence[float], arc_bridge: float) -> list[float]:
    """Smooth, slope-limited trail profile with a level bridge approach."""
    p = gaussian_smooth(gaussian_smooth(raw, 2.8), 2.8)
    floor = 1.04
    p = [max(h, floor) for h in p]
    # Upper cone from the bridge deck: downhill from the deck at no more than
    # MAX_GRADE.  The deck plateau itself is pinned level.
    for i, arc in enumerate(cumulative):
        distance = max(0.0, abs(arc - arc_bridge) - BRIDGE_FLAT_HALF)
        p[i] = min(p[i], BRIDGE_DECK_Y + MAX_GRADE * distance)
    # A rising southern approach to the deck so the flat bridge does not form
    # a step above the town lowland.
    for i, arc in enumerate(cumulative):
        if arc < arc_bridge:
            p[i] = max(p[i], BRIDGE_DECK_Y - MAX_GRADE * max(0.0, arc_bridge - BRIDGE_FLAT_HALF - arc))
    for i, arc in enumerate(cumulative):
        if abs(arc - arc_bridge) <= BRIDGE_FLAT_HALF:
            p[i] = BRIDGE_DECK_Y
    # Lipschitz minorant (lower-only passes) removes every grade above limit.
    for _iteration in range(3):
        for i in range(1, len(p)):
            ds = cumulative[i] - cumulative[i - 1]
            p[i] = min(p[i], p[i - 1] + MAX_GRADE * ds)
        for i in range(len(p) - 2, -1, -1):
            ds = cumulative[i + 1] - cumulative[i]
            p[i] = min(p[i], p[i + 1] + MAX_GRADE * ds)
    for i, arc in enumerate(cumulative):
        if abs(arc - arc_bridge) <= BRIDGE_FLAT_HALF:
            p[i] = BRIDGE_DECK_Y
    return p


def bilinear(height_grid: Sequence[float], samples_x: int, spacing: float, x: float, z: float) -> float:
    gx = clamp(x / spacing, 0.0, samples_x - 1.001)
    gz = clamp(z / spacing, 0.0, (len(height_grid) // samples_x) - 1.001)
    ix = int(gx)
    iz = int(gz)
    ux = gx - ix
    uz = gz - iz
    h00 = height_grid[iz * samples_x + ix]
    h10 = height_grid[iz * samples_x + ix + 1]
    h01 = height_grid[(iz + 1) * samples_x + ix]
    h11 = height_grid[(iz + 1) * samples_x + ix + 1]
    return (h00 * (1.0 - ux) + h10 * ux) * (1.0 - uz) + (h01 * (1.0 - ux) + h11 * ux) * uz


# ---------------------------------------------------------------------------
# Region assembly
# ---------------------------------------------------------------------------
def build_region() -> tuple[dict, dict]:
    rng = random.Random(SEED)
    phases = [rng.uniform(-math.pi, math.pi) for _ in range(3)]
    base = make_base_sampler(phases)
    padded = make_padded_sampler(base)

    polyline = catmull_rom_polyline(PATH_CONTROLS, PATH_SAMPLES_PER_SPAN)
    cumulative = cumulative_lengths(polyline)
    arc_bridge, bridge_i, bridge_u, bridge_pt = _closest_path_arc(BRIDGE_C[0], BRIDGE_C[1], polyline, cumulative)
    path_tangent = tangent_at_arc(polyline, cumulative, arc_bridge)
    # South-east pointing perpendicular to the path: upstream toward the pond.
    perp = (-path_tangent[1], path_tangent[0])
    if perp[0] < 0.0:
        perp = (-perp[0], -perp[1])

    raw_profile = [padded(x, z) for x, z in polyline]
    profile = build_path_profile(raw_profile, cumulative, arc_bridge)

    half_width = PATH_WIDTH * 0.5
    full_weight_distance = half_width + 0.16
    blend_end_distance = half_width + 10.4

    def shaped_height(x: float, z: float) -> float:
        h = padded(x, z)
        d2, _arc, _cx, _i, _u, _cz = closest_point_on_polyline(x, z, polyline, cumulative)
        d = math.sqrt(d2)
        if d < blend_end_distance:
            # Interpolate target profile at nearest segment.
            i = _i
            target_h = profile[i] + (profile[i + 1] - profile[i]) * _u
            weight = 1.0 - smoothstep(full_weight_distance, blend_end_distance, d)
            h = h * (1.0 - weight) + target_h * weight
        # Building pads are authoritative: the smoothed/fitted road profile
        # must never tilt or sink a doorstep.  The road blends out of the pad
        # through the same rectangular falloff used by the raw profile.
        for pad in PADS.values():
            pw = rect_pad_weight(x, z, pad)
            if pw > 0.0:
                h = lerp(h, pad[2], pw)
        return h

    # River centreline.  A symmetric bend through the bridge centre guarantees
    # a perpendicular crossing.  Upstream loops around the pond's east shore.
    c = BRIDGE_C
    # Upstream: the pond's north outlet feeds a meadow stream which bends
    # south-east of the lab and joins the straight upstream approach
    # C + perp * distance.  Keeping it between lab and home avoids the town
    # roads entirely.  The collinear approach makes the crossing orthogonal.
    r_controls: list[tuple[float, float]] = [
        (121.0, 224.2),
        (122.6, 221.2),
        (124.6, 218.0),
        (126.2, 214.8),
        (128.0, 211.6),
        (129.6, 208.8),
    ]
    for dist in (16.8, 13.0, 7.0):
        r_controls.append((c[0] + perp[0] * dist, c[1] + perp[1] * dist))
    r_controls.append((c[0], c[1]))
    # Downstream side: C - perp * distance, then a west-flowing canyon to sea.
    for dist in (6.0, 12.0):
        r_controls.append((c[0] - perp[0] * dist, c[1] - perp[1] * dist))
    r_controls.extend(
        [
            (98.0, 191.6),
            (92.0, 190.2),
            (85.0, 190.1),
            (78.0, 190.6),
            (71.0, 190.0),
            (64.0, 188.2),
            (57.0, 187.4),
            (50.0, 187.2),
            (43.0, 188.0),
            (37.0, 188.2),
        ]
    )
    river_polyline = catmull_rom_polyline(r_controls, 4)
    river_cumulative = cumulative_lengths(river_polyline)
    # Arc value on the river at the bridge: nearest to C.
    river_bridge_arc = min(
        range(len(river_polyline)),
        key=lambda k: (river_polyline[k][0] - c[0]) ** 2 + (river_polyline[k][1] - c[1]) ** 2,
    )
    river_bridge_arc_dist = river_cumulative[river_bridge_arc]
    river_total = river_cumulative[-1]

    def river_half_width(arc: float) -> float:
        # Wider at the lowland bridge, narrower in the upper canyon.
        s = arc - river_bridge_arc_dist
        return 2.55 + 0.48 * math.exp(-0.5 * (s / 24.0) ** 2) + 0.16 * math.sin(arc * 0.11 + 0.5)

    def carved_height(x: float, z: float, h0: float) -> float:
        # --- pond bowl -----------------------------------------------------
        rho = math.hypot((x - POND_CX) / POND_RX, (z - POND_CZ) / POND_RZ)
        if rho < POND_OUTER:
            s = smoothstep(POND_CORE, POND_OUTER, rho)
            carved = h0 * s + POND_BED * (1.0 - s)
            if carved < h0:
                h0 = carved
        # --- river canyon --------------------------------------------------
        d2_r, arc_r, _rx, _ri, _ru, _rz = closest_point_on_polyline(x, z, river_polyline, river_cumulative)
        d_r = math.sqrt(d2_r)
        half = river_half_width(arc_r)
        core = half * 0.62
        outer = half + 3.25
        if d_r < outer:
            bed = -1.08 - 0.09 * math.sin(arc_r * 0.17 + 0.4)
            s = smoothstep(core, outer, d_r)
            carved = h0 * s + bed * (1.0 - s)
            if carved < h0:
                h0 = carved
        return h0

    def shaped_then_carved(x: float, z: float, do_carve: bool = True) -> float:
        h = shaped_height(x, z)
        if do_carve:
            h = carved_height(x, z, h)
        return h

    heights: list[float] = []
    for iz in range(SAMPLES_Z):
        z = iz * SAMPLE_SPACING
        for ix in range(SAMPLES_X):
            x = ix * SAMPLE_SPACING
            heights.append(round3(shaped_then_carved(x, z, True)))

    def grid_height(x: float, z: float) -> float:
        return bilinear(heights, SAMPLES_X, SAMPLE_SPACING, x, z)

    def rel_arc(x: float, z: float) -> float:
        _d2, arc, _cx, _i, _u, _cz = closest_point_on_polyline(x, z, polyline, cumulative)
        return arc - arc_bridge

    # ------------------------------------------------------------------
    # Landmarks: buildings, water, bridge, arch and readable Chinese signs.
    # ------------------------------------------------------------------
    landmarks: list[dict] = []
    diagnostics: dict = {"buildings": [], "signs": []}

    # 1) Birch Pokemon Lab — low town terrace anchor near the spawn.
    landmarks.append(
        {
            "id": "birch_lab",
            "kind": "building",
            "style": "lab",
            "name_zh": "小田卷研究所",
            "position": [PADS["birch_lab"][0], PADS["birch_lab"][1]],
            "yaw_degrees": 0.0,
            "size": [11.2, 7.8],
            "mesh_cost": 70,
        }
    )
    # 2) Town pond in front of the lab, ringed by the southern trail loop.
    landmarks.append(
        {
            "id": "town_pond",
            "kind": "pond",
            "style": "pond",
            "name_zh": "小镇池塘",
            "position": [POND_CX, POND_CZ],
            "yaw_degrees": 0.0,
            "mesh_cost": 0,
            "radius": 8.0,
            "radii": [POND_RX, POND_RZ],
            "bed_y": POND_BED,
            "water_level": SEA_LEVEL,
        }
    )
    # 3) Forest sign (kind=sign) placed beside the mid-terrace trail.
    forest_x, forest_z, forest_dx, forest_dz = _nearest_path_pose((132.8, 171.0), polyline, cumulative)
    f_left = (forest_dz, -forest_dx)
    sign_specs = [
        # id, name_zh, style, target_xz (path near), side(+left/-left), offset, yaw clamp
        ("forest_gate", "树影森林入口", "forest", (132.8, 171.0), +1, 3.25, 24.0),
        ("pond_side_note", "荷风小塘", "wood", (121.5, 232.8), +1, 3.25, 28.0),
        ("bridge_sign", "溪畔木桥", "wood", (109.5, 206.3), -1, 3.25, 28.0),
        ("north_ridge", "北岭林道", "wood", (138.5, 82.3), -1, 3.25, 24.0),
    ]
    sign_diag: list[dict] = []
    for sign_id, name_zh, style, target_xz, side, offset, yaw_limit in sign_specs:
        px, pz, dx_t, dz_t = _nearest_path_pose(target_xz, polyline, cumulative)
        left_x, left_z = dz_t, -dx_t
        sx = round3(px + left_x * offset * side)
        sz = round3(pz + left_z * offset * side)
        approach = math.degrees(math.atan2(-dx_t, -dz_t))
        yaw_degrees = round(clamp(wrap_degrees(approach), -yaw_limit, yaw_limit), 1)
        lm = {
            "id": sign_id,
            "kind": "sign",
            "style": style,
            "name_zh": name_zh,
            "position": [sx, sz],
            "yaw_degrees": yaw_degrees,
            "mesh_cost": 6,
        }
        landmarks.append(lm)
        sign_diag.append(
            {
                "id": sign_id,
                "position": (sx, sz),
                "ground_y": round3(grid_height(sx, sz)),
                "chunk": (int(sx // CHUNK_SIZE), int(sz // CHUNK_SIZE)),
                "distance_to_path": round(offset, 3),
                "arc_fraction": round(_path_fraction_at(px, pz, polyline, cumulative), 4),
            }
        )
    diagnostics["signs"] = sign_diag

    # 4) Bridge — planner exempts shore walls under this oriented rectangle.
    bridge_yaw = round(math.degrees(math.atan2(-path_tangent[0], -path_tangent[1])), 3)
    landmarks.append(
        {
            "id": "river_bridge",
            "kind": "bridge",
            "style": "timber",
            "name_zh": "溪畔木桥",
            "position": [BRIDGE_C[0], BRIDGE_C[1]],
            "yaw_degrees": bridge_yaw,
            "size": [BRIDGE_WIDTH, BRIDGE_SPAN],
            "mesh_cost": 28,
            "deck_y": BRIDGE_DECK_Y,
            "deck_height": BRIDGE_DECK_THICKNESS,
            "clear_height": round(BRIDGE_DECK_Y - SEA_LEVEL, 3),
            "bridge_axis": [round3(path_tangent[0]), round3(path_tangent[1])],
            "span_length": BRIDGE_SPAN,
            "deck_width": BRIDGE_WIDTH,
        }
    )

    # 5) 101 arch, positioned where the trail climbs onto the high terrace.
    arch_arc = _arc_of_nearest((133.0, 112.0), polyline, cumulative)
    arch_x, arch_z, arch_dx, arch_dz = point_and_tangent_at_arc(polyline, cumulative, arch_arc)
    arch_yaw = round(math.degrees(math.atan2(-arch_dx, -arch_dz)), 3)
    landmarks.append(
        {
            "id": "route_101",
            "kind": "arch",
            "style": "route_gate",
            "name_zh": "101 号道路",
            "position": [round3(arch_x), round3(arch_z)],
            "yaw_degrees": arch_yaw,
            "size": [5.8, 1.4],
            "mesh_cost": 20,
            "clear_width": 4.8,
            "clear_height": 3.25,
            "banner_text": "101 号道路",
            "road_direction": "北岭林道",
        }
    )

    # 6) Two orange-roof cottages along the town loop.
    landmarks.append(
        {
            "id": "home_cottage",
            "kind": "building",
            "style": "cottage",
            "variant": "home",
            "name_zh": "自己的家",
            "position": [PADS["home_cottage"][0], PADS["home_cottage"][1]],
            "yaw_degrees": 0.0,
            "size": [8.2, 6.0],
            "mesh_cost": 70,
        }
    )
    landmarks.append(
        {
            "id": "rival_cottage",
            "kind": "building",
            "style": "cottage",
            "variant": "rival",
            "name_zh": "邻居家",
            "position": [PADS["rival_cottage"][0], PADS["rival_cottage"][1]],
            "yaw_degrees": 0.0,
            "size": [8.2, 6.0],
            "mesh_cost": 70,
        }
    )

    # Stable order along the intended exploration route (ids remain unique).
    order = ["birch_lab", "town_pond", "home_cottage", "rival_cottage", "river_bridge", "forest_gate", "route_101", "pond_side_note", "bridge_sign", "north_ridge"]
    lm_by_id = {item["id"]: item for item in landmarks}
    landmarks = [lm_by_id[item_id] for item_id in order]

    spawn_index = int(SPAWN_Z // SAMPLE_SPACING) * SAMPLES_X + int(SPAWN_X // SAMPLE_SPACING)
    spawn_y = round3(grid_height(SPAWN_X, SPAWN_Z))
    spawn = {
        "position": [SPAWN_X, spawn_y, SPAWN_Z],
        "chunk": [int(SPAWN_X // CHUNK_SIZE), int(SPAWN_Z // CHUNK_SIZE)],
        "yaw_degrees": 0.0,
    }

    region = {
        "schema_version": 1,
        "region_id": REGION_ID,
        "display_name_zh": DISPLAY_NAME_ZH,
        "seed": SEED,
        "chunk_size": CHUNK_SIZE,
        "grid_cols": GRID_COLS,
        "grid_rows": GRID_ROWS,
        "view_radius": VIEW_RADIUS,
        "max_loaded_chunks": MAX_LOADED_CHUNKS,
        "terrain": {
            "sample_spacing": SAMPLE_SPACING,
            "samples_x": SAMPLES_X,
            "samples_z": SAMPLES_Z,
            "subdivisions": SUBDIVISIONS,
            "heights": heights,
        },
        "water": {"sea_level": SEA_LEVEL, "walkable_min_height": WALKABLE_MIN_HEIGHT},
        "path": {
            "name": "朝露小径",
            "width": PATH_WIDTH,
            "points": [[round3(x), round3(z)] for x, z in polyline],
        },
        "spawn": spawn,
        "landmarks": landmarks,
        "budgets": dict(BUDGETS),
        # Documentation-only hint; the planner deliberately uses global
        # deterministic density and landmark/path exclusions, not this field.
        "forest_zones": [
            {"id": "shadow_forest", "name_zh": "树影森林", "center": [132.5, 164.0], "radius": 31.0, "note": "mid-terrace broadleaf woodland around the forest gate"}
        ],
    }

    stats = validate_and_summarise(region, polyline, cumulative, profile, arc_bridge, raw_profile)
    stats.update(
        {
            "spawn": spawn,
            "signs": sign_diag,
            "pond": {"center": [POND_CX, POND_CZ], "radii": [POND_RX, POND_RZ], "bed_y": POND_BED},
            "bridge": {
                "center": list(BRIDGE_C),
                "deck_y": BRIDGE_DECK_Y,
                "deck_width": BRIDGE_WIDTH,
                "span": BRIDGE_SPAN,
                "yaw_degrees": bridge_yaw,
                "axis": [round3(path_tangent[0]), round3(path_tangent[1])],
                "arc": round(arc_bridge, 3),
                "river_half_width_near": round(river_half_width(river_bridge_arc_dist), 3),
                "river_bed_near": round(float(grid_height(c[0], c[1])), 3),
            },
            "arch": {
                "position": [round3(arch_x), round3(arch_z)],
                "yaw_degrees": arch_yaw,
                "ground_y": round3(grid_height(arch_x, arch_z)),
                "arc_fraction": round(arch_arc / cumulative[-1], 4),
            },
            "river": {
                "controls": len(r_controls),
                "points": len(river_polyline),
                "length_m": round(river_total, 2),
                "bridge_arc": round(river_bridge_arc_dist, 2),
            },
        }
    )
    return region, stats


def _closest_path_arc(x: float, z: float, polyline: Sequence[tuple[float, float]], cumulative: Sequence[float]) -> tuple[float, int, float, tuple[float, float]]:
    _d2, arc, cx, i, u, cz = closest_point_on_polyline(x, z, polyline, cumulative)
    return arc, i, u, (cx, cz)


def _nearest_path_pose(target: Sequence[float], polyline: Sequence[tuple[float, float]], cumulative: Sequence[float]) -> tuple[float, float, float, float]:
    arc = _arc_of_nearest(target, polyline, cumulative)
    return point_and_tangent_at_arc(polyline, cumulative, arc)


def _arc_of_nearest(target: Sequence[float], polyline: Sequence[tuple[float, float]], cumulative: Sequence[float]) -> float:
    _d2, arc, _cx, _i, _u, _cz = closest_point_on_polyline(float(target[0]), float(target[1]), polyline, cumulative)
    return arc


def _path_fraction_at(px: float, pz: float, polyline: Sequence[tuple[float, float]], cumulative: Sequence[float]) -> float:
    _d2, arc, _cx, _i, _u, _cz = closest_point_on_polyline(px, pz, polyline, cumulative)
    return arc / cumulative[-1]


# ---------------------------------------------------------------------------
# Validation + numerical diagnostics (sign-flipped numbers are docs only)
# ---------------------------------------------------------------------------
def validate_and_summarise(
    region: dict,
    polyline: Sequence[tuple[float, float]],
    cumulative: Sequence[float],
    profile: Sequence[float],
    arc_bridge: float,
    raw_profile: Sequence[float],
) -> dict:
    heights = region["terrain"]["heights"]
    sx = SAMPLES_X
    spacing = SAMPLE_SPACING

    def gh(x: float, z: float) -> float:
        return bilinear(heights, sx, spacing, x, z)

    path_points = [(float(p[0]), float(p[1])) for p in region["path"]["points"]]
    path_chunks = {(int(x // CHUNK_SIZE), int(z // CHUNK_SIZE)) for x, z in path_points}
    assert len(path_points) == len(polyline)
    assert len(path_chunks) >= 7, f"path only spans {len(path_chunks)} chunks"
    assert path_points[0][1] > path_points[-1][1], "path must run south -> north"
    assert len(heights) == SAMPLES_X * SAMPLES_Z and all(math.isfinite(h) for h in heights)

    landmarks = region["landmarks"]
    ids = [item["id"] for item in landmarks]
    assert len(set(ids)) == len(ids), "landmark ids must be unique"
    kinds = {item["id"]: item["kind"] for item in landmarks}
    for required in ("birch_lab", "town_pond", "forest_gate", "route_101", "river_bridge"):
        assert required in kinds, f"missing landmark {required}"
    assert kinds["birch_lab"] == "building" and kinds["home_cottage"] == "building" and kinds["rival_cottage"] == "building"
    assert kinds["river_bridge"] == "bridge" and kinds["route_101"] == "arch" and kinds["town_pond"] == "pond"
    assert kinds["forest_gate"] == "sign"
    sign_lms = [item for item in landmarks if item["kind"] == "sign"]
    assert len(sign_lms) >= 3
    sign_chunks = {(int(item["position"][0] // CHUNK_SIZE), int(item["position"][1] // CHUNK_SIZE)) for item in sign_lms}
    assert len(sign_chunks) == len(sign_lms), "signs must occupy distinct chunks"
    for item in landmarks:
        x, z = item["position"]
        chunk = (int(x // CHUNK_SIZE), int(z // CHUNK_SIZE))
        assert chunk in path_chunks, f"{item['id']} in chunk {chunk} outside path chunks"
        assert item["kind"] == "sign" or isinstance(item.get("mesh_cost"), int), f"{item['id']} missing mesh_cost"
        assert item["mesh_cost"] >= 0

    land_samples = sum(1 for h in heights if h >= WALKABLE_MIN_HEIGHT)
    sea_samples = sum(1 for h in heights if h < SEA_LEVEL)
    peak_index = max(range(len(heights)), key=heights.__getitem__)
    peak_x = (peak_index % sx) * spacing
    peak_z = (peak_index // sx) * spacing

    # Outer chunk ring must stay sea; the island is fully contained.
    outer_land = 0
    for cz in range(GRID_ROWS):
        for cx in range(GRID_COLS):
            if not (cx in (0, GRID_COLS - 1) or cz in (0, GRID_ROWS - 1)):
                continue
            for iz in range(cz * SUBDIVISIONS, cz * SUBDIVISIONS + SUBDIVISIONS + 1):
                for ix in range(cx * SUBDIVISIONS, cx * SUBDIVISIONS + SUBDIVISIONS + 1):
                    if heights[iz * sx + ix] >= WALKABLE_MIN_HEIGHT:
                        outer_land += 1
    assert outer_land == 0, f"outer ring unexpectedly contains {outer_land} land samples"

    # Finish-surface profile: terrain on dry banks, deck top on the bridge.
    def walk_y(x: float, z: float, arc_rel: float) -> float:
        if abs(arc_rel) <= BRIDGE_SPAN * 0.5 - 0.05:
            return BRIDGE_DECK_Y + 0.02
        return gh(x, z)

    max_grade = 0.0
    max_grade_at = (0.0, 0.0)
    max_lateral_delta = 0.0
    max_lateral_at = (0.0, 0.0)
    min_center_height = float("inf")
    min_dry_center = float("inf")
    cumulative_check = [0.0]
    for i in range(len(path_points) - 1):
        cumulative_check.append(cumulative_check[-1] + math.hypot(path_points[i + 1][0] - path_points[i][0], path_points[i + 1][1] - path_points[i][1]))
    scale_arc = cumulative[-1] / max(cumulative_check[-1], 1e-9)
    for i, (x, z) in enumerate(path_points):
        arc = cumulative_check[i] * scale_arc
        rel = arc - arc_bridge
        hy = walk_y(x, z, rel)
        if abs(rel) > BRIDGE_SPAN * 0.5 + 0.05:
            min_dry_center = min(min_dry_center, hy)
        min_center_height = min(min_center_height, hy)
        if i < len(path_points) - 1:
            nx, nz = path_points[i + 1]
            nrel = cumulative_check[i + 1] * scale_arc - arc_bridge
            dist = math.hypot(nx - x, nz - z)
            grade = abs(walk_y(nx, nz, nrel) - hy) / max(dist, 1e-9)
            if grade > max_grade:
                max_grade = grade
                max_grade_at = (x, z)
        if abs(rel) > BRIDGE_SPAN * 0.5 + 1.0 and not (98.0 < x < 139.0 and 223.0 < z < 235.0):
            dx = path_points[min(i + 1, len(path_points) - 1)][0] - path_points[max(i - 1, 0)][0]
            dz = path_points[min(i + 1, len(path_points) - 1)][1] - path_points[max(i - 1, 0)][1]
            length = math.hypot(dx, dz)
            if length > 1e-9:
                left_x, left_z = dz / length, -dx / length
                for sign in (-1.0, 1.0):
                    hx = x + left_x * (PATH_WIDTH * 0.5 * 0.86) * sign
                    hz = z + left_z * (PATH_WIDTH * 0.5 * 0.86) * sign
                    delta = abs(gh(hx, hz) - gh(x, z))
                    if delta > max_lateral_delta:
                        max_lateral_delta = delta
                        max_lateral_at = (x, z)
    near_bridge = [
        (round(cumulative_check[i] * scale_arc - arc_bridge, 2), path_points[i], round(walk_y(*path_points[i], cumulative_check[i] * scale_arc - arc_bridge), 3), round(gh(*path_points[i]), 3))
        for i in range(len(path_points))
        if abs(cumulative_check[i] * scale_arc - arc_bridge) < 16.0
    ]
    min_dry_points = sorted(
        [(round(walk_y(x, z, cumulative_check[i] * scale_arc - arc_bridge), 3), round(cumulative_check[i] * scale_arc - arc_bridge, 2), (x, z)) for i, (x, z) in enumerate(path_points)]
    )[:5]
    assert min_center_height > WALKABLE_MIN_HEIGHT + 0.05, f"route dips to {min_center_height}; low={min_dry_points}; near={near_bridge}"
    assert max_grade < 0.135, f"walkable surface grade too steep: {max_grade:.3f} at {max_grade_at}"

    # Route order along arc: spawn/lab -> pond -> bridge -> forest -> 101 -> beyond.
    def frac_of(x: float, z: float) -> float:
        return _path_fraction_at(x, z, polyline, cumulative)

    fracs = {
        "spawn": 0.0,
        "town_pond": frac_of(POND_CX, POND_CZ),
        "river_bridge": arc_bridge / cumulative[-1],
        "forest_gate": frac_of(*next(item["position"] for item in landmarks if item["id"] == "forest_gate")),
        "route_101": frac_of(*next(item["position"] for item in landmarks if item["id"] == "route_101")),
        "north_end": 1.0,
    }
    assert fracs["spawn"] < fracs["town_pond"] < fracs["river_bridge"] < fracs["forest_gate"] < fracs["route_101"] < fracs["north_end"], str(fracs)
    assert fracs["route_101"] < 0.90, "trail must continue substantially beyond the 101 arch"

    # Pond water continuity.
    pond_center_h = gh(POND_CX, POND_CZ)
    assert pond_center_h < -0.5, f"pond not carved: {pond_center_h}"
    # Most of the inner ellipse should be underwater.
    pond_inside_total = 0
    pond_inside_water = 0
    for zz in range(214, 242):
        for ix in range(112, 132):
            if ((ix - POND_CX) / (POND_RX * 0.86)) ** 2 + ((zz - POND_CZ) / (POND_RZ * 0.86)) ** 2 <= 1.0:
                pond_inside_total += 1
                if gh(ix, zz) < SEA_LEVEL:
                    pond_inside_water += 1
    # Trail dryness outside the bridge footprint.
    wet_path_points = 0
    dry_bridge_span_points = 0
    for arc, (x, z) in zip(cumulative, polyline):
        rel = arc - arc_bridge
        h = gh(x, z)
        if h < SEA_LEVEL:
            wet_path_points += 1
            if abs(rel) <= BRIDGE_SPAN * 0.5 + 0.5:
                dry_bridge_span_points += 1
    # Outside the deck footprint the trail must be dry and above walkable min.
    for arc, (x, z) in zip(cumulative, polyline):
        rel = arc - arc_bridge
        if abs(rel) > BRIDGE_SPAN * 0.5 + 1.2:
            assert gh(x, z) > WALKABLE_MIN_HEIGHT + 0.08, f"trail outside bridge is wet at {(x, z)} h={gh(x,z):.3f} rel={rel:.2f}"

    # Landmark ground assertions.
    for item in sign_lms:
        h = gh(item["position"][0], item["position"][1])
        assert h > WALKABLE_MIN_HEIGHT + 0.08, f"sign {item['id']} ground too low {h:.3f}"
    arch_h = gh(*next(item["position"] for item in landmarks if item["id"] == "route_101"))
    assert arch_h > 6.0, f"101 arch is not on the high terrace: {arch_h:.3f}"
    for pad_id in ("birch_lab", "home_cottage", "rival_cottage"):
        cx, cz, py, *_rest = PADS[pad_id]
        for ox, oz in ((0, 0), (2, 1.5), (-2, -1.5), (3, -1)):
            assert abs(gh(cx + ox, cz + oz) - py) < 0.04, f"{pad_id} pad uneven at {(ox, oz)}: {gh(cx + ox, cz + oz):.3f} vs {py}"
    bridge_bed = gh(*BRIDGE_C)
    assert bridge_bed < -0.4, f"river not carved beneath bridge: {bridge_bed:.3f}"
    # The trail at both bridge abutments should meet the deck.
    abutment_errors = []
    for arc in (arc_bridge - BRIDGE_SPAN * 0.5 - 0.8, arc_bridge + BRIDGE_SPAN * 0.5 + 0.8):
        x, z, _dx, _dz = point_and_tangent_at_arc(polyline, cumulative, arc)
        abutment_errors.append(abs(gh(x, z) - BRIDGE_DECK_Y))
    assert max(abutment_errors) < 0.09, f"bridge abutments do not meet deck: {abutment_errors}"

    # Terrain slope / cliff diagnostics.
    max_slope = 0.0
    max_slope_xy = (0.0, 0.0)
    cliff_vertices = 0
    rock_vertices = 0
    interior_chunks_with_land = set()
    for iz in range(1, SAMPLES_Z - 1):
        for ix in range(1, SAMPLES_X - 1):
            h = heights[iz * sx + ix]
            if h < SEA_LEVEL:
                continue
            gx = (heights[iz * sx + ix + 1] - heights[iz * sx + ix - 1]) / (2.0 * spacing)
            gz = (heights[(iz + 1) * sx + ix] - heights[(iz - 1) * sx + ix]) / (2.0 * spacing)
            slope = math.hypot(gx, gz)
            if slope > max_slope:
                max_slope = slope
                max_slope_xy = (ix * spacing, iz * spacing)
            # Planner maps 1-normal.y >= 0.055..0.20 to rock; gradient>=0.25 gives normal.y<=0.97.
            normal_y = 1.0 / math.sqrt(1.0 + gx * gx + gz * gz)
            color_slope = 1.0 - normal_y
            if color_slope >= 0.13:
                cliff_vertices += 1
            if color_slope >= 0.055:
                rock_vertices += 1
    for cz in range(1, GRID_ROWS - 1):
        for cx in range(1, GRID_COLS - 1):
            for iz in range(cz * SUBDIVISIONS, cz * SUBDIVISIONS + SUBDIVISIONS + 1):
                for ix in range(cx * SUBDIVISIONS, cx * SUBDIVISIONS + SUBDIVISIONS + 1):
                    if heights[iz * sx + ix] >= WALKABLE_MIN_HEIGHT:
                        interior_chunks_with_land.add((cx, cz))

    # Terrace level sample bands (for docs, not a gameplay assertion).
    low_band = sum(1 for h in heights if 0.9 <= h <= 1.9)
    mid_band = sum(1 for h in heights if 3.8 <= h <= 5.4)
    high_band = sum(1 for h in heights if 7.2 <= h <= 10.2)
    assert low_band > 50 and mid_band > 50 and high_band > 50

    stats = {
        "region_id": REGION_ID,
        "heights": len(heights),
        "height_min": min(heights),
        "height_max": max(heights),
        "peak_xy": (peak_x, peak_z),
        "land_samples": land_samples,
        "sea_samples": sea_samples,
        "walkable_chunks_interior": len(interior_chunks_with_land),
        "outer_ring_land": outer_land,
        "path_points": len(polyline),
        "path_length_m": round(cumulative[-1], 2),
        "path_chunks": sorted(path_chunks, key=lambda c: (c[1], c[0])),
        "route_fractions": {key: round(value, 4) for key, value in fracs.items()},
        "profile_raw_min": round(min(raw_profile), 3),
        "profile_raw_max": round(max(raw_profile), 3),
        "profile_min": round(min(profile), 3),
        "profile_max": round(max(profile), 3),
        "path_min_finish_height": round(min_center_height, 3),
        "path_min_dry_terrain_height": round(min_dry_center, 3),
        "max_grade_percent": round(max_grade * 100.0, 2),
        "max_grade_at": max_grade_at,
        "max_dry_lateral_delta": round(max_lateral_delta, 4),
        "max_dry_lateral_at": max_lateral_at,
        "wet_path_points": wet_path_points,
        "wet_path_points_bridge_zone": dry_bridge_span_points,
        "max_terrain_slope": round(max_slope, 3),
        "max_terrain_slope_xy": max_slope_xy,
        "cliff_like_vertices": cliff_vertices,
        "rock_tinted_vertices": rock_vertices,
        "lowland_band_vertices": low_band,
        "forest_band_vertices": mid_band,
        "highland_band_vertices": high_band,
        "pond": {"center_height": pond_center_h, "wet_inner_samples": pond_inside_water, "inner_samples": pond_inside_total},
        "abutment_error_max": round(max(abutment_errors), 4),
        "bridge_center_ground": round(bridge_bed, 3),
    }
    return stats


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------
def parse_args(argv: Iterable[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Generate deterministic H01 region JSON for PokemonWorld Stage 2.")
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT, help="output JSON path (default: data/world/h01_region.json)")
    parser.add_argument("--print-stats", action="store_true", help="print numerical diagnostics to stdout")
    return parser.parse_args(argv)


def main(argv: Iterable[str] | None = None) -> int:
    args = parse_args(argv)
    region, stats = build_region()
    output: Path = args.output
    output.parent.mkdir(parents=True, exist_ok=True)
    text = json.dumps(region, ensure_ascii=False, separators=(",", ":"), allow_nan=False) + "\n"
    output.write_text(text, encoding="utf-8", newline="\n")
    print(f"Wrote {output} ({len(text.encode('utf-8'))} bytes)")
    if args.print_stats:
        print(json.dumps(stats, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
