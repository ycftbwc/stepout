#!/usr/bin/env python3
"""Deterministic Phase 1 atlas generator using Python 3 stdlib only."""

import math
import os
import struct
import zlib


def write_png(path: str, width: int, height: int, channels: int, data: bytearray) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    color_type = 2 if channels == 3 else 6  # 2=RGB, 6=RGBA

    def chunk(tag: bytes, payload: bytes) -> bytes:
        return (
            struct.pack(">I", len(payload))
            + tag
            + payload
            + struct.pack(">I", zlib.crc32(tag + payload) & 0xFFFFFFFF)
        )

    raw = bytearray()
    stride = width * channels
    for y in range(height):
        raw.append(0)  # filter type 0 (None)
        start = y * stride
        raw.extend(data[start : start + stride])

    ihdr = struct.pack(">IIBBBBB", width, height, 8, color_type, 0, 0, 0)
    idat = zlib.compress(bytes(raw), level=6)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", idat) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def clamp_albedo(v: float) -> int:
    # STYLE_GUIDE.md contrast floor: #1C1E22 (28) .. #E8E6E1 (232)
    return max(28, min(232, int(round(v))))


def clamp_byte(v: float) -> int:
    return max(0, min(255, int(round(v))))


def hash2d(x: int, y: int, seed: int = 0) -> float:
    n = (x * 374761393 + y * 668265263 + seed * 1442695041) & 0xFFFFFFFF
    n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
    return ((n ^ (n >> 16)) & 0xFFFF) / 65535.0


def value_noise(x: float, y: float, seed: int = 0) -> float:
    ix = int(math.floor(x))
    iy = int(math.floor(y))
    fx = x - ix
    fy = y - iy
    ux = fx * fx * (3.0 - 2.0 * fx)
    uy = fy * fy * (3.0 - 2.0 * fy)
    a = hash2d(ix, iy, seed)
    b = hash2d(ix + 1, iy, seed)
    c = hash2d(ix, iy + 1, seed)
    d = hash2d(ix + 1, iy + 1, seed)
    return (a + (b - a) * ux) + ((c + (d - c) * ux) - (a + (b - a) * ux)) * uy


def generate_building_atlases(out_dir: str) -> None:
    w, h = 512, 512
    albedo = bytearray(w * h * 3)
    orm = bytearray(w * h * 3)

    for y in range(h):
        v = y / float(h)
        for x in range(w):
            col = x // 128  # 0=commercial, 1=residential, 2=industrial, 3=roof
            lx = (x % 128) / 128.0
            ly = (y % 128) / 128.0
            n = (value_noise(x * 0.08, y * 0.08, 11) - 0.5) * 10.0

            base = 205.0 + n
            ao = 240.0
            rough = 210.0
            win_mask = 0.0

            if col == 0:
                # Commercial: wide glazed storefront / office bands
                in_win_x = 0.14 < lx < 0.86
                in_win_y = (0.18 < ly < 0.78)
                if in_win_x and in_win_y:
                    base = 76.0 + n * 0.4
                    rough = 64.0
                    win_mask = 255.0
                elif 0.12 < lx < 0.88 and 0.15 < ly < 0.81:
                    base = 165.0  # frame
                    ao = 190.0
                if ly < 0.08:
                    base -= 18.0  # cornice / slab band
                    ao = 175.0
            elif col == 1:
                # Residential: smaller paired windows + subtle courses
                in_win_x = (0.16 < lx < 0.42) or (0.58 < lx < 0.84)
                in_win_y = 0.22 < ly < 0.74
                if in_win_x and in_win_y:
                    base = 82.0 + n * 0.4
                    rough = 68.0
                    win_mask = 255.0
                else:
                    if (y % 16) == 0:
                        base -= 8.0
                if ly < 0.06:
                    ao = 195.0
            elif col == 2:
                # Industrial: vertical corrugated ribs + clerestory
                rib = math.sin(lx * math.pi * 16.0) * 8.0
                base = 185.0 + rib + n * 0.6
                rough = 195.0
                if 0.12 < lx < 0.88 and 0.16 < ly < 0.34:
                    base = 78.0
                    rough = 72.0
                    win_mask = 255.0
            else:
                # Roof tar / slate / tile
                slate = ((y // 16) % 2) * 6.0
                base = 148.0 + slate + n * 0.8
                rough = 225.0
                ao = 220.0

            idx = (y * w + x) * 3
            c = clamp_albedo(base)
            albedo[idx] = c
            albedo[idx + 1] = c
            albedo[idx + 2] = c

            orm[idx] = clamp_byte(ao)
            orm[idx + 1] = clamp_byte(rough)
            orm[idx + 2] = clamp_byte(win_mask)

    write_png(os.path.join(out_dir, "building_albedo.png"), w, h, 3, albedo)
    write_png(os.path.join(out_dir, "building_orm.png"), w, h, 3, orm)


def generate_road_terrain_atlases(out_dir: str) -> None:
    w, h = 512, 512
    albedo = bytearray(w * h * 3)
    orm = bytearray(w * h * 3)

    for y in range(h):
        for x in range(w):
            qx = 0 if x < 256 else 1
            qy = 0 if y < 256 else 1
            n1 = (value_noise(x * 0.12, y * 0.12, 23) - 0.5) * 10.0
            puddle = value_noise(x * 0.04, y * 0.04, 37)

            if qx == 0 and qy == 0:
                # Dry asphalt #3A3D42 (58, 61, 66)
                r, g, b = 58 + n1, 61 + n1, 66 + n1
                rough = 216.0
            elif qx == 1 and qy == 0:
                # Concrete sidewalk #9A9892 (154, 152, 146)
                joint = -12.0 if ((x % 64) == 0 or (y % 64) == 0) else 0.0
                r, g, b = 154 + n1 * 0.6 + joint, 152 + n1 * 0.6 + joint, 146 + n1 * 0.6 + joint
                rough = 224.0
            elif qx == 0 and qy == 1:
                # Natural grass #4F6D45 (79, 109, 69)
                r, g, b = 79 + n1 * 0.8, 109 + n1, 69 + n1 * 0.8
                rough = 235.0
                puddle *= 0.25
            else:
                # Water #2B4C5E (43, 76, 94)
                wave = math.sin(x * 0.18 + y * 0.11) * 4.0
                r, g, b = 43 + wave, 76 + wave, 94 + wave
                rough = 46.0
                puddle = 1.0

            idx = (y * w + x) * 3
            albedo[idx] = clamp_albedo(r)
            albedo[idx + 1] = clamp_albedo(g)
            albedo[idx + 2] = clamp_albedo(b)

            orm[idx] = clamp_byte(225.0 + n1)
            orm[idx + 1] = clamp_byte(rough)
            orm[idx + 2] = clamp_byte(puddle * 255.0)

    write_png(os.path.join(out_dir, "road_terrain_albedo.png"), w, h, 3, albedo)
    write_png(os.path.join(out_dir, "road_terrain_orm.png"), w, h, 3, orm)


def generate_blob_shadow(out_dir: str) -> None:
    w, h = 128, 128
    rgba = bytearray(w * h * 4)
    cx = (w - 1) * 0.5
    cy = (h - 1) * 0.5
    radius = w * 0.46

    for y in range(h):
        for x in range(w):
            dx = (x - cx) / radius
            dy = (y - cy) / radius
            d = math.sqrt(dx * dx + dy * dy)
            falloff = max(0.0, min(1.0, 1.0 - d))
            alpha = falloff * falloff * 0.65
            idx = (y * w + x) * 4
            rgba[idx] = 40
            rgba[idx + 1] = 42
            rgba[idx + 2] = 46
            rgba[idx + 3] = clamp_byte(alpha * 255.0)

    write_png(os.path.join(out_dir, "fx_blob_shadow.png"), w, h, 4, rgba)


def main() -> None:
    repo_root = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
    out_dir = os.path.join(repo_root, "assets", "atlases")
    generate_building_atlases(out_dir)
    generate_road_terrain_atlases(out_dir)
    generate_blob_shadow(out_dir)
    print(f"Generated Phase 1 atlases in {out_dir}")


if __name__ == "__main__":
    main()
