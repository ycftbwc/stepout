#!/usr/bin/env python3
"""Generate deterministic smoke/baseline PNG assets using Python 3 stdlib only."""

import pathlib
import struct
import zlib


def _png_chunk(chunk_type: bytes, data: bytes) -> bytes:
    crc = zlib.crc32(chunk_type + data) & 0xFFFFFFFF
    return struct.pack(">I", len(data)) + chunk_type + data + struct.pack(">I", crc)


def write_png(path: pathlib.Path, width: int, height: int, rows: list[bytes], rgba: bool) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    color_type = 6 if rgba else 2
    ihdr = struct.pack(">IIBBBBB", width, height, 8, color_type, 0, 0, 0)
    raw = b"".join(b"\x00" + row for row in rows)
    idat = zlib.compress(raw, 9)
    png = b"\x89PNG\r\n\x1a\n" + _png_chunk(b"IHDR", ihdr) + _png_chunk(b"IDAT", idat) + _png_chunk(b"IEND", b"")
    path.write_bytes(png)


def generate_icon(out_path: pathlib.Path) -> None:
    """Generate a 256x256 RGBA icon conforming to the StepOut palette."""
    w, h = 256, 256
    bg = (0x24, 0x27, 0x2B, 0xFF)
    asphalt = (0x3A, 0x3D, 0x42, 0xFF)
    stone = (0xC4, 0xB9, 0xA8, 0xFF)
    amber = (0xE6, 0x9F, 0x24, 0xFF)
    green = (0x2E, 0xA8, 0x54, 0xFF)

    rows: list[bytes] = []
    for y in range(h):
        row = bytearray()
        for x in range(w):
            dx = max(0, 16 - x, x - (w - 17))
            dy = max(0, 16 - y, y - (h - 17))
            if dx * dx + dy * dy > 16 * 16:
                px = (0, 0, 0, 0)
            elif 176 <= y <= 220:
                if 195 <= y <= 201 and (x % 48) < 26:
                    px = amber
                else:
                    px = asphalt
            elif 48 <= x <= 116 and 56 <= y <= 175:
                px = stone
            elif 132 <= x <= 208 and 84 <= y <= 175:
                px = green if (152 <= x <= 188 and 104 <= y <= 136) else (0x9E, 0xA6, 0xAD, 0xFF)
            else:
                px = bg
            row.extend(px)
        rows.append(bytes(row))
    write_png(out_path, w, h, rows, rgba=True)


def generate_identity_lut(out_path: pathlib.Path) -> None:
    """Generate a 256x16 RGB identity 3D LUT (16x16x16 slices)."""
    w, h = 256, 16
    rows: list[bytes] = []
    for y in range(h):
        g = round(y * 255 / 15)
        row = bytearray()
        for b_slice in range(16):
            b = round(b_slice * 255 / 15)
            for x in range(16):
                r = round(x * 255 / 15)
                row.extend((r, g, b))
        rows.append(bytes(row))
    write_png(out_path, w, h, rows, rgba=False)


def _clamp01(v: float) -> float:
    return 0.0 if v < 0.0 else (1.0 if v > 1.0 else v)


def generate_adana_warm_lut(out_path: pathlib.Path) -> None:
    """Generate a 256x16 RGB 3D LUT with warm golden highlights, richer shadow contrast, and Mediterranean teal-sunset warmth."""
    w, h = 256, 16
    rows: list[bytes] = []
    for y in range(h):
        g_in = y / 15.0
        row = bytearray()
        for b_slice in range(16):
            b_in = b_slice / 15.0
            for x in range(16):
                r_in = x / 15.0
                r_s = r_in * r_in * (3.0 - 2.0 * r_in)
                g_s = g_in * g_in * (3.0 - 2.0 * g_in)
                b_s = b_in * b_in * (3.0 - 2.0 * b_in)
                r = r_in * 0.80 + r_s * 0.20
                g = g_in * 0.80 + g_s * 0.20
                b = b_in * 0.80 + b_s * 0.20

                lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
                shadow_w = _clamp01((0.40 - lum) / 0.40)
                high_w = _clamp01((lum - 0.35) / 0.65)

                r = _clamp01(r - 0.018 * shadow_w + 0.065 * high_w)
                g = _clamp01(g + 0.008 * shadow_w + 0.025 * high_w)
                b = _clamp01(b + 0.024 * shadow_w - 0.055 * high_w)

                row.extend((round(r * 255.0), round(g * 255.0), round(b * 255.0)))
        rows.append(bytes(row))
    write_png(out_path, w, h, rows, rgba=False)


def main() -> None:
    root = pathlib.Path(__file__).resolve().parents[2]
    generate_icon(root / "assets" / "icons" / "stepout.png")
    generate_identity_lut(root / "assets" / "luts" / "stepout_neutral_v1.png")
    generate_adana_warm_lut(root / "assets" / "luts" / "adana_warm_v1.png")
    print("Generated assets/icons/stepout.png, assets/luts/stepout_neutral_v1.png, and assets/luts/adana_warm_v1.png")


if __name__ == "__main__":
    main()
