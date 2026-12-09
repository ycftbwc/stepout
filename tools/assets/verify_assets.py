#!/usr/bin/env python3
"""Verify asset texture dimension limits (<= 1024x1024) and ASSETS.md provenance entries."""

import pathlib
import struct
import sys

PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
MAX_TEX_DIM = 1024
IGNORED_SUFFIXES = {".import", ".md"}
IGNORED_NAMES = {".gitkeep", ".DS_Store"}


def read_png_dimensions(png_path: pathlib.Path) -> tuple[int, int]:
    with png_path.open("rb") as f:
        header = f.read(24)
    if len(header) < 24 or header[:8] != PNG_SIGNATURE or header[12:16] != b"IHDR":
        raise ValueError(f"Invalid PNG header: {png_path}")
    width, height = struct.unpack(">II", header[16:24])
    return width, height


def main() -> int:
    root = pathlib.Path(__file__).resolve().parents[2]
    assets_dir = root / "assets"
    assets_md = root / "ASSETS.md"

    if not assets_md.is_file():
        print(f"ERROR: Missing provenance ledger {assets_md}", file=sys.stderr)
        return 1

    ledger_text = assets_md.read_text(encoding="utf-8")
    errors: list[str] = []

    if assets_dir.is_dir():
        for path in sorted(assets_dir.rglob("*")):
            if not path.is_file():
                continue
            if path.name in IGNORED_NAMES or path.suffix.lower() in IGNORED_SUFFIXES:
                continue

            rel_path = path.relative_to(root).as_posix()
            if rel_path not in ledger_text:
                errors.append(f"Asset '{rel_path}' is not listed in ASSETS.md")

            if path.suffix.lower() == ".png":
                try:
                    w, h = read_png_dimensions(path)
                except ValueError as exc:
                    errors.append(str(exc))
                    continue
                if w > MAX_TEX_DIM or h > MAX_TEX_DIM:
                    errors.append(
                        f"PNG '{rel_path}' exceeds {MAX_TEX_DIM}x{MAX_TEX_DIM} cap: {w}x{h}"
                    )

    if errors:
        for err in errors:
            print(f"ERROR: {err}", file=sys.stderr)
        return 1

    print("Asset verification passed: all PNGs <= 1024x1024 and all bundled assets recorded in ASSETS.md.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
