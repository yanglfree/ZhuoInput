#!/usr/bin/env python3
"""Generate deterministic Windows icon assets (multi-resolution PNG-in-ICO)."""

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


def render_zhuo_icon(size: int) -> bytes:
    """Render a crisp rounded-square Zhuo emblem deterministically at `size`x`size`."""
    buf = bytearray(size * size * 4)
    radius = size * 0.22
    pad = size * 0.05
    inner_min = pad
    inner_max = size - pad

    # Simple normalized stroke segments for stylized "卓" glyph in [0..1]x[0..1]
    strokes = [
        ((0.50, 0.16), (0.50, 0.34), 0.065),  # top vertical
        ((0.50, 0.24), (0.72, 0.24), 0.055),  # top right tick
        ((0.28, 0.34), (0.72, 0.34), 0.055),  # box top
        ((0.28, 0.34), (0.28, 0.60), 0.055),  # box left
        ((0.72, 0.34), (0.72, 0.60), 0.055),  # box right
        ((0.28, 0.47), (0.72, 0.47), 0.048),  # box middle
        ((0.28, 0.60), (0.72, 0.60), 0.055),  # box bottom
        ((0.18, 0.72), (0.82, 0.72), 0.060),  # wide cross bar
        ((0.50, 0.60), (0.50, 0.87), 0.068),  # bottom stem
    ]

    def dist_to_segment(px: float, py: float, a: tuple[float, float], b: tuple[float, float]) -> float:
        vx, vy = b[0] - a[0], b[1] - a[1]
        wx, wy = px - a[0], py - a[1]
        c1 = wx * vx + wy * vy
        if c1 <= 0.0:
            return math.hypot(px - a[0], py - a[1])
        c2 = vx * vx + vy * vy
        if c2 <= c1:
            return math.hypot(px - b[0], py - b[1])
        t = c1 / c2
        proj_x = a[0] + t * vx
        proj_y = a[1] + t * vy
        return math.hypot(px - proj_x, py - proj_y)

    for y in range(size):
        for x in range(size):
            px = x + 0.5
            py = y + 0.5
            # Signed distance to rounded rectangle
            cx = min(max(px, inner_min + radius), inner_max - radius)
            cy = min(max(py, inner_min + radius), inner_max - radius)
            outside_dist = math.hypot(px - cx, py - cy) - radius
            bg_alpha = max(0.0, min(1.0, 0.5 - outside_dist))
            if bg_alpha <= 0.0:
                continue

            # Subtle vertical blue gradient matching ZhuoInput branding
            t = y / max(1.0, float(size - 1))
            r = 28.0 * (1.0 - t) + 14.0 * t
            g = 128.0 * (1.0 - t) + 86.0 * t
            b = 244.0 * (1.0 - t) + 212.0 * t

            # Anti-aliased white glyph overlay
            nx = px / size
            ny = py / size
            fg_cov = 0.0
            aa = max(0.015, 0.85 / size)
            for a, seg_b, half_w in strokes:
                d = dist_to_segment(nx, ny, a, seg_b) - (half_w * 0.5)
                cov = max(0.0, min(1.0, 0.5 - d / aa))
                if cov > fg_cov:
                    fg_cov = cov

            r_out = int(round(r * (1.0 - fg_cov) + 255.0 * fg_cov))
            g_out = int(round(g * (1.0 - fg_cov) + 255.0 * fg_cov))
            b_out = int(round(b * (1.0 - fg_cov) + 255.0 * fg_cov))
            a_out = int(round(255.0 * bg_alpha))

            idx = (y * size + x) * 4
            buf[idx + 0] = r_out
            buf[idx + 1] = g_out
            buf[idx + 2] = b_out
            buf[idx + 3] = a_out

    return make_png_rgba(size, buf)


def build_ico(sizes: list[int]) -> bytes:
    images = [(sz, render_zhuo_icon(sz)) for sz in sizes]
    header = struct.pack("<HHH", 0, 1, len(images))
    offset = 6 + 16 * len(images)
    entries = bytearray()
    payload = bytearray()
    for sz, png in images:
        dim = 0 if sz >= 256 else sz
        entries.extend(struct.pack("<BBBBHHII", dim, dim, 0, 0, 1, 32, len(png), offset))
        payload.extend(png)
        offset += len(png)
    return header + bytes(entries) + bytes(payload)


def main() -> int:
    if len(sys.argv) != 2:
        print(f"Usage: {sys.argv[0]} <output.ico>", file=sys.stderr)
        return 1
    out_path = sys.argv[1]
    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    ico_bytes = build_ico([16, 32, 48, 256])
    with open(out_path, "wb") as f:
        f.write(ico_bytes)
    print(f"Generated deterministic icon: {out_path} ({len(ico_bytes)} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
