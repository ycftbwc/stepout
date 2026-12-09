#!/usr/bin/env python3
"""Deterministic Phase 1 atlas + tangent normal map generator using Python 3 stdlib only."""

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
        raw.append(0)
        start = y * stride
        raw.extend(data[start : start + stride])

    ihdr = struct.pack(">IIBBBBB", width, height, 8, color_type, 0, 0, 0)
    idat = zlib.compress(bytes(raw), level=6)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", idat) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def clamp_albedo(v: float) -> int:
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


def height_to_normal_rgb(hbuf: list[float], w: int, h: int, strength: float = 2.6) -> bytearray:
    out = bytearray(w * h * 3)
    for y in range(h):
        ym = (y - 1) % h
        yp = (y + 1) % h
        for x in range(w):
            xm = (x - 1) % w
            xp = (x + 1) % w
            dx = (hbuf[y * w + xp] - hbuf[y * w + xm]) * strength
            dy = (hbuf[yp * w + x] - hbuf[ym * w + x]) * strength
            nx, ny, nz = -dx, -dy, 1.0
            inv = 1.0 / math.sqrt(nx * nx + ny * ny + nz * nz)
            idx = (y * w + x) * 3
            out[idx] = clamp_byte((nx * inv * 0.5 + 0.5) * 255.0)
            out[idx + 1] = clamp_byte((ny * inv * 0.5 + 0.5) * 255.0)
            out[idx + 2] = clamp_byte((nz * inv * 0.5 + 0.5) * 255.0)
    return out


def generate_building_atlases(out_dir: str) -> None:
    """4 columns x 4 rows (128px cells):
       Col 0=Commercial, Col 1=Residential, Col 2=Industrial, Col 3=Roof/StoneTrim
       Row 0..2 (v 0.0..0.75) = Upper stories with frames/sills/masonry relief
       Row 3 (v 0.75..1.0) = Ground floor storefronts, recessed entry doors & rusticated pilasters"""
    w, h = 512, 512
    albedo = bytearray(w * h * 3)
    orm = bytearray(w * h * 3)
    height_map = [0.5] * (w * h)

    for y in range(h):
        row = y // 128
        ly = (y % 128) / 128.0
        for x in range(w):
            col = x // 128
            lx = (x % 128) / 128.0
            n = (value_noise(x * 0.08, y * 0.08, 11) - 0.5) * 12.0

            base = 205.0 + n
            ao = 240.0
            rough = 205.0
            win_mask = 0.0
            hm = 0.55 + n * 0.008

            if col == 3:
                # Roof slate / shingle / concrete stone trim
                course = 1.0 if (y % 24) < 3 else 0.0
                slate = ((y // 24) % 2) * 8.0
                base = 152.0 + slate - course * 14.0 + n * 0.9
                rough = 222.0
                ao = 225.0 - course * 20.0
                hm = 0.55 - course * 0.14
            elif row == 3:
                # Dedicated Ground-Floor Storefronts & Entryways
                if col == 2:
                    # Industrial roller gate + metal framing
                    rib = math.sin(lx * math.pi * 12.0) * 6.0
                    in_gate = (0.14 < lx < 0.86) and (0.02 < ly < 0.86)
                    if in_gate:
                        base = 122.0 + math.sin(ly * math.pi * 24.0) * 14.0
                        rough = 140.0
                        hm = 0.35 + math.sin(ly * math.pi * 24.0) * 0.08
                    else:
                        base = 180.0 + rib
                        hm = 0.65
                else:
                    # Stone piers + plate glass shop window + recessed door on left/right
                    in_door = (0.12 < lx < 0.34) and (0.04 < ly < 0.82)
                    in_vitrine = (0.42 < lx < 0.88) and (0.18 < ly < 0.80)
                    if in_door:
                        is_door_glass = (0.16 < lx < 0.30) and (0.36 < ly < 0.76)
                        if is_door_glass:
                            base = 72.0
                            rough = 48.0
                            win_mask = 255.0
                            hm = 0.22
                        else:
                            base = 92.0 + n * 0.3
                            rough = 155.0
                            ao = 175.0
                            hm = 0.28
                    elif in_vitrine:
                        # Wide illuminated storefront display window with vertical mullion
                        is_mullion = abs(lx - 0.65) < 0.018
                        if is_mullion:
                            base = 148.0
                            rough = 135.0
                            hm = 0.42
                        else:
                            base = 66.0 + n * 0.3
                            rough = 42.0
                            win_mask = 255.0
                            hm = 0.20
                    else:
                        # Rusticated stone piers & lintel beam
                        rust = -14.0 if (y % 16) < 2 else 0.0
                        base = 178.0 + rust + n * 0.5
                        rough = 215.0
                        ao = 215.0 - abs(rust)
                        hm = 0.75 - abs(rust) * 0.01
            else:
                # Upper Floors (Rows 0..2)
                if col == 0:
                    # Commercial curtain / framed glass bays + spandrel bands
                    in_win_x = (0.12 < lx < 0.44) or (0.56 < lx < 0.88)
                    in_win_y = 0.20 < ly < 0.76
                    if in_win_x and in_win_y:
                        base = 68.0 + n * 0.3
                        rough = 48.0
                        win_mask = 255.0
                        hm = 0.22
                    elif ((0.10 < lx < 0.46) or (0.54 < lx < 0.90)) and (0.16 < ly < 0.82):
                        base = 156.0
                        ao = 185.0
                        hm = 0.45
                    if ly < 0.09 or ly > 0.92:
                        base -= 16.0
                        ao = 185.0
                        hm = 0.74
                elif col == 1:
                    # Residential brick/plaster with stone window sills, lintels & subtle brick courses
                    brick_line = 1.0 if ((y % 12) == 0 or (((x + (y // 12) * 16) % 32) == 0)) else 0.0
                    base = 204.0 + n * 0.7 - brick_line * 12.0
                    hm = 0.64 - brick_line * 0.12
                    in_win_x = (0.16 < lx < 0.40) or (0.60 < lx < 0.84)
                    in_win_y = 0.24 < ly < 0.72
                    is_sill = ((0.14 < lx < 0.42) or (0.58 < lx < 0.86)) and (0.18 < ly <= 0.24 or 0.72 <= ly < 0.78)
                    if in_win_x and in_win_y:
                        is_cross = abs(ly - 0.48) < 0.018 or abs(lx - 0.28) < 0.015 or abs(lx - 0.72) < 0.015
                        if is_cross:
                            base = 176.0
                            rough = 165.0
                            hm = 0.38
                        else:
                            base = 76.0 + n * 0.3
                            rough = 52.0
                            win_mask = 255.0
                            hm = 0.20
                    elif is_sill:
                        base = 222.0
                        ao = 215.0
                        hm = 0.84
                else:
                    # Industrial corrugated siding + high clerestory ribbon
                    rib = math.sin(lx * math.pi * 16.0) * 10.0
                    base = 184.0 + rib + n * 0.6
                    rough = 185.0
                    hm = 0.58 + math.sin(lx * math.pi * 16.0) * 0.18
                    if 0.10 < lx < 0.90 and 0.58 < ly < 0.82:
                        base = 74.0
                        rough = 62.0
                        win_mask = 255.0
                        hm = 0.22

            idx = (y * w + x) * 3
            c = clamp_albedo(base)
            albedo[idx] = c
            albedo[idx + 1] = c
            albedo[idx + 2] = c

            orm[idx] = clamp_byte(ao)
            orm[idx + 1] = clamp_byte(rough)
            orm[idx + 2] = clamp_byte(win_mask)
            height_map[y * w + x] = hm

    normal_rgb = height_to_normal_rgb(height_map, w, h, 3.0)
    write_png(os.path.join(out_dir, "building_albedo.png"), w, h, 3, albedo)
    write_png(os.path.join(out_dir, "building_orm.png"), w, h, 3, orm)
    write_png(os.path.join(out_dir, "building_normal.png"), w, h, 3, normal_rgb)


def generate_road_terrain_atlases(out_dir: str) -> None:
    w, h = 512, 512
    albedo = bytearray(w * h * 3)
    orm = bytearray(w * h * 3)
    height_map = [0.5] * (w * h)

    for y in range(h):
        for x in range(w):
            qx = 0 if x < 256 else 1
            qy = 0 if y < 256 else 1
            n1 = (value_noise(x * 0.14, y * 0.14, 23) - 0.5) * 14.0
            n2 = (value_noise(x * 0.45, y * 0.45, 59) - 0.5) * 8.0
            puddle = value_noise(x * 0.04, y * 0.04, 37)
            hm = 0.5

            if qx == 0 and qy == 0:
                # Dry asphalt #3A3D42 with aggregate grain
                r, g, b = 60 + n1 + n2 * 0.6, 63 + n1 + n2 * 0.6, 68 + n1 + n2 * 0.6
                rough = 212.0 + n2
                hm = 0.5 + (n1 + n2) * 0.015
            elif qx == 1 and qy == 0:
                # Concrete sidewalk pavers with recessed expansion joints
                gx = x % 48
                gy = y % 48
                joint = -20.0 if (gx < 2 or gy < 2) else 0.0
                r = 166 + n1 * 0.5 + joint
                g = 163 + n1 * 0.5 + joint
                b = 156 + n1 * 0.5 + joint
                rough = 218.0
                hm = 0.62 if joint == 0.0 else 0.25
            elif qx == 0 and qy == 1:
                # Natural grass with textured blade noise
                r, g, b = 78 + n1 * 0.8, 110 + n1 * 1.1, 67 + n1 * 0.8
                rough = 232.0
                puddle *= 0.25
                hm = 0.5 + (n1 + n2) * 0.02
            else:
                # Urban Courtyard Paving Stones (warm sandstone-slate mix)
                gx = (x + (y // 32) * 16) % 32
                gy = y % 32
                joint = -18.0 if (gx < 2 or gy < 2) else 0.0
                tile_var = (((x // 32) + (y // 32) * 3) % 3 - 1) * 5.0
                r = 148 + tile_var + n1 * 0.4 + joint
                g = 144 + tile_var + n1 * 0.4 + joint
                b = 138 + tile_var + n1 * 0.4 + joint
                rough = 220.0
                puddle *= 0.6
                hm = 0.60 if joint == 0.0 else 0.28

            idx = (y * w + x) * 3
            albedo[idx] = clamp_albedo(r)
            albedo[idx + 1] = clamp_albedo(g)
            albedo[idx + 2] = clamp_albedo(b)

            orm[idx] = clamp_byte(225.0 + n1)
            orm[idx + 1] = clamp_byte(rough)
            orm[idx + 2] = clamp_byte(puddle * 255.0)
            height_map[y * w + x] = hm

    normal_rgb = height_to_normal_rgb(height_map, w, h, 2.4)
    write_png(os.path.join(out_dir, "road_terrain_albedo.png"), w, h, 3, albedo)
    write_png(os.path.join(out_dir, "road_terrain_orm.png"), w, h, 3, orm)
    write_png(os.path.join(out_dir, "road_terrain_normal.png"), w, h, 3, normal_rgb)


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
    print(f"Generated atlases + normal maps cleanly in {out_dir}")


if __name__ == "__main__":
    main()
