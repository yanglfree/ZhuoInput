#!/usr/bin/env python3
"""Generate deterministic Windows icon assets (multi-resolution PNG-in-ICO).

The artwork mirrors the Volt-Z brand mark used by the macOS asset generator:
an electric-navy squircle, a white geometric Z and a cyan lightning bolt.
Everything is rasterised in pure Python so the Windows build does not need
Pillow, cairosvg or any other native image dependency.
"""

import math
import os
import struct
import sys
import zlib


def make_png_rgba(size: int, pixels: bytearray) -> bytes:
    """Encode an RGBA buffer into a deterministic PNG with zero timestamps."""
    raw = bytearray()
    stride = size * 4
    for y in range(size):
        raw.append(0)  # filter type 0
        start = y * stride
        raw.extend(pixels[start : start + stride])

    compressed = zlib.compress(bytes(raw), level=9)

    def chunk(tag: bytes, data: bytes) -> bytes:
        crc = zlib.crc32(tag + data) & 0xFFFFFFFF
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", crc)

    ihdr = struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", ihdr)
        + chunk(b"IDAT", compressed)
        + chunk(b"IEND", b"")
    )


# --- Geometry (normalised to a 1024x1024 design canvas) ---------------------

_ICON_INSET = 100.0 / 1024.0
_ICON_SIZE = 824.0 / 1024.0
_ICON_RADIUS = 185.0 / 1024.0

_BOLT_NORM = [
    (0.60, 0.06),
    (0.25, 0.555),
    (0.455, 0.555),
    (0.30, 0.94),
    (0.765, 0.40),
    (0.55, 0.40),
]


def _bolt_points() -> list[tuple[float, float]]:
    center_x, center_y = 750.0 / 1024.0, 515.0 / 1024.0
    width, height = 330.0 / 1024.0, 840.0 / 1024.0
    angle = math.radians(5.0)
    cos_a, sin_a = math.cos(angle), math.sin(angle)
    points = []
    for nx, ny in _BOLT_NORM:
        x = (nx - 0.5) * width
        y = (ny - 0.5) * height
        points.append(
            (
                center_x + x * cos_a - y * sin_a,
                center_y + x * sin_a + y * cos_a,
            )
        )
    return points


def _z_points() -> list[tuple[float, float]]:
    x0, x1 = 230.0 / 1024.0, 670.0 / 1024.0
    y0, y1 = 322.0 / 1024.0, 712.0 / 1024.0
    bar = 106.0 / 1024.0
    half_diagonal = (x1 - x0) / 2.0
    middle_top = y0 + bar
    middle_bottom = y1 - bar
    return [
        (x0, y0),
        (x1, y0),
        (x1, middle_top),
        (x1 - half_diagonal, middle_bottom),
        (x1, middle_bottom),
        (x1, y1),
        (x0, y1),
        (x0, middle_bottom),
        (x1 - half_diagonal, middle_top),
        (x0, middle_top),
    ]


BOLT = _bolt_points()
Z = _z_points()

_BG_STOPS = [
    (0.0, (29.0, 50.0, 122.0)),
    (0.42, (18.0, 33.0, 82.0)),
    (0.76, (10.0, 20.0, 52.0)),
    (1.0, (5.0, 10.0, 26.0)),
]
_BOLT_STOPS = [
    (0.0, (228.0, 253.0, 255.0)),
    (0.38, (127.0, 230.0, 255.0)),
    (0.72, (70.0, 184.0, 255.0)),
    (1.0, (47.0, 107.0, 255.0)),
]
_Z_STOPS = [
    (0.0, (255.0, 255.0, 255.0)),
    (1.0, (217.0, 234.0, 255.0)),
]

_BG_A = (150.0 / 1024.0, 110.0 / 1024.0)
_BG_B = (890.0 / 1024.0, 930.0 / 1024.0)
_BOLT_A = (660.0 / 1024.0, 110.0 / 1024.0)
_BOLT_B = (870.0 / 1024.0, 920.0 / 1024.0)


def _inside(x: float, y: float, poly: list[tuple[float, float]]) -> bool:
    inside = False
    count = len(poly)
    previous = count - 1
    for index in range(count):
        xi, yi = poly[index]
        xj, yj = poly[previous]
        if (yi > y) != (yj > y) and x < (xj - xi) * (y - yi) / (yj - yi) + xi:
            inside = not inside
        previous = index
    return inside


def _segment_distance(
    x: float, y: float, a: tuple[float, float], b: tuple[float, float]
) -> float:
    vx, vy = b[0] - a[0], b[1] - a[1]
    wx, wy = x - a[0], y - a[1]
    dot = wx * vx + wy * vy
    if dot <= 0.0:
        return math.hypot(x - a[0], y - a[1])
    length_sq = vx * vx + vy * vy
    if length_sq <= dot:
        return math.hypot(x - b[0], y - b[1])
    t = dot / length_sq
    return math.hypot(x - (a[0] + t * vx), y - (a[1] + t * vy))


def _squircle_distance(x: float, y: float) -> float:
    x0 = y0 = _ICON_INSET
    x1 = y1 = _ICON_INSET + _ICON_SIZE
    radius = _ICON_RADIUS
    nearest_x = min(max(x, x0 + radius), x1 - radius)
    nearest_y = min(max(y, y0 + radius), y1 - radius)
    return math.hypot(x - nearest_x, y - nearest_y) - radius


def _lerp(a: float, b: float, t: float) -> float:
    return a + (b - a) * t


def _gradient(stops: list[tuple[float, tuple[float, float, float]]], t: float):
    t = max(0.0, min(1.0, t))
    for index in range(len(stops) - 1):
        pos0, color0 = stops[index]
        pos1, color1 = stops[index + 1]
        if t <= pos1:
            u = 0.0 if pos1 == pos0 else (t - pos0) / (pos1 - pos0)
            return (
                _lerp(color0[0], color1[0], u),
                _lerp(color0[1], color1[1], u),
                _lerp(color0[2], color1[2], u),
            )
    return stops[-1][1]


def _axis_t(x: float, y: float, a: tuple[float, float], b: tuple[float, float]) -> float:
    ax, ay = b[0] - a[0], b[1] - a[1]
    return ((x - a[0]) * ax + (y - a[1]) * ay) / (ax * ax + ay * ay)


def _supersample(size: int) -> int:
    if size <= 32:
        return 8
    if size <= 64:
        return 6
    if size <= 128:
        return 4
    return 2


def render_icon_rgba(size: int) -> bytearray:
    """Rasterise the Volt-Z mark at `size`x`size` with supersampled anti-aliasing."""
    ss = _supersample(size)
    samples = size * ss
    step = 1.0 / samples

    color_sum = [0.0] * (size * size * 3)
    alpha_sum = [0.0] * (size * size)

    for sample_y in range(samples):
        y = (sample_y + 0.5) * step
        row_base = (sample_y // ss) * size
        for sample_x in range(samples):
            x = (sample_x + 0.5) * step
            if _squircle_distance(x, y) > 0.0008:
                continue

            red, green, blue = _gradient(_BG_STOPS, _axis_t(x, y, _BG_A, _BG_B))

            # Cyan storm glow behind the bolt.
            glow_distance = math.hypot(x - 730.0 / 1024.0, y - 530.0 / 1024.0) / (440.0 / 1024.0)
            if glow_distance < 1.0:
                if glow_distance <= 0.6:
                    glow_alpha = _lerp(0.30, 0.10, glow_distance / 0.6)
                else:
                    glow_alpha = _lerp(0.10, 0.0, (glow_distance - 0.6) / 0.4)
                red = _lerp(red, 79.0, glow_alpha)
                green = _lerp(green, 200.0, glow_alpha)
                blue = _lerp(blue, 255.0, glow_alpha)

            # Lightning bolt with a hairline ice rim.
            if _inside(x, y, BOLT):
                red, green, blue = _gradient(_BOLT_STOPS, _axis_t(x, y, _BOLT_A, _BOLT_B))
                rim_distance = min(
                    _segment_distance(x, y, BOLT[i], BOLT[(i + 1) % 6]) for i in range(6)
                )
                if rim_distance < 0.0022:
                    u = (1.0 - rim_distance / 0.0022) * 0.45
                    red = _lerp(red, 232.0, u)
                    green = _lerp(green, 254.0, u)
                    blue = _lerp(blue, 255.0, u)

            # White Z monogram on top.
            if _inside(x, y, Z):
                red, green, blue = _gradient(
                    _Z_STOPS, _axis_t(x, y, (0.5, 322.0 / 1024.0), (0.5, 712.0 / 1024.0))
                )

            # Vignette and glassy sheen, matching the macOS artwork.
            vignette_distance = math.hypot(x - 0.5, y - 0.5) / (580.0 / 1024.0)
            if vignette_distance > 0.62:
                vignette = 0.28 * min(1.0, (vignette_distance - 0.62) / 0.38)
                red *= 1.0 - vignette
                green *= 1.0 - vignette
                blue *= 1.0 - vignette

            if y < 640.0 / 1024.0:
                sheen = 0.16 * max(0.0, 1.0 - (y - 100.0 / 1024.0) / (540.0 / 1024.0))
                red = _lerp(red, 255.0, sheen)
                green = _lerp(green, 255.0, sheen)
                blue = _lerp(blue, 255.0, sheen)

            pixel = (row_base + sample_x // ss) * 3
            color_sum[pixel] += red
            color_sum[pixel + 1] += green
            color_sum[pixel + 2] += blue
            alpha_sum[row_base + sample_x // ss] += 1.0

    count = float(ss * ss)
    pixels = bytearray(size * size * 4)
    for index in range(size * size):
        coverage = alpha_sum[index]
        if coverage <= 0.0:
            continue
        base = index * 3
        out = index * 4
        pixels[out] = int(round(color_sum[base] / coverage))
        pixels[out + 1] = int(round(color_sum[base + 1] / coverage))
        pixels[out + 2] = int(round(color_sum[base + 2] / coverage))
        pixels[out + 3] = int(round(255.0 * coverage / count))
    return pixels


def build_ico(sizes: list[int]) -> bytes:
    images = [(size, make_png_rgba(size, render_icon_rgba(size))) for size in sizes]
    header = struct.pack("<HHH", 0, 1, len(images))
    offset = 6 + 16 * len(images)
    entries = bytearray()
    payload = bytearray()
    for size, png in images:
        dimension = 0 if size >= 256 else size
        entries.extend(
            struct.pack("<BBBBHHII", dimension, dimension, 0, 0, 1, 32, len(png), offset)
        )
        payload.extend(png)
        offset += len(png)
    return header + bytes(entries) + bytes(payload)


def main() -> int:
    if len(sys.argv) != 2:
        print(f"Usage: {sys.argv[0]} <output.ico>", file=sys.stderr)
        return 1
    out_path = sys.argv[1]
    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    ico_bytes = build_ico([16, 24, 32, 48, 64, 128, 256])
    with open(out_path, "wb") as f:
        f.write(ico_bytes)
    print(f"Generated deterministic icon: {out_path} ({len(ico_bytes)} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
