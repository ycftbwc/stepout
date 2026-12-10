#!/usr/bin/env python3
"""Fetch and compile an offline Overture Maps + Terrarium DEM region pack for Adana, Turkey.

Outputs (under assets/data/adana/):
  - adana_manifest.json : metadata, bounds, projection anchor, DEM grid header, block index summary
  - adana_pack.bin      : compact binary container with O(1) seek index + zlib-compressed
                          1 km x 1 km spatial blocks (each split cleanly by 200m ChunkKey)
                          and seamless 6.25m world-aligned int16 decimeter DEM rows.
"""

from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor, as_completed
import gzip
import json
import math
import os
import pathlib
import struct
import sys
import time
import urllib.request
import zlib

# Central Adana anchor: Sabanci Merkez Camii / Ataturk Parki / Taskopru / Seyhan
ANCHOR_LAT = 36.9914
ANCHOR_LON = 35.3308

# Urban Adana Metro Bounds (~13.7 km E-W x ~11.7 km N-S)
# Covers M1 Real, Sakirpasa, Ziyapasa, Barajyolu, Seyhan, Yuregir, Optimum, Gar, Cukurova
OVERTURE_RELEASE = "2026-11-18.0"
MIN_LAT = 36.9550
MAX_LAT = 37.0500
MIN_LON = 35.2480
MAX_LON = 35.3820

SUPERBLOCK_CHUNKS = 5  # 5 x 5 chunks = 1000m x 1000m per compressed block
CHUNK_SIZE_M = 200.0
DEM_STEP_M = 6.25      # Matches TerrainMeshBuilder 200.0 / 32.0 exact grid lattice

LAT_M_PER_DEG = 111320.0


def lon_m_per_deg(lat_deg: float) -> float:
    return 111320.0 * math.cos(math.radians(lat_deg))


def wgs84_to_chunk_world(lat: float, lon: float) -> tuple[float, float]:
    """Convert WGS84 to global ENU + (100, 100) so anchor sits at center (100, 100) of chunk (0,0)."""
    x = (lon - ANCHOR_LON) * lon_m_per_deg(ANCHOR_LAT) + 100.0
    z = -(lat - ANCHOR_LAT) * LAT_M_PER_DEG + 100.0
    return x, z


def latlon_to_tile(lat: float, lon: float, z: int) -> tuple[int, int]:
    n = 1 << z
    tx = int((lon + 180.0) / 360.0 * n)
    ty = int((1.0 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2.0 * n)
    return tx, ty


def tile_px_to_latlon(z: int, tx: int, ty: int, px: float, py: float, extent: float) -> tuple[float, float]:
    n = float(1 << z)
    fx = (float(tx) + px / extent) / n
    fy = (float(ty) + py / extent) / n
    lon = fx * 360.0 - 180.0
    lat = math.degrees(math.atan(math.sinh(math.pi * (1.0 - 2.0 * fy))))
    return lat, lon


def read_varint(buf: bytes, pos: int) -> tuple[int, int]:
    val = 0
    shift = 0
    ln = len(buf)
    while pos < ln:
        b = buf[pos]
        pos += 1
        val |= (b & 0x7F) << shift
        if not (b & 0x80):
            break
        shift += 7
    return val, pos


def zigzag(n: int) -> int:
    return (n >> 1) ^ (-(n & 1))


def xy_to_hilbert(n: int, x: int, y: int) -> int:
    d = 0
    s = n // 2
    while s > 0:
        rx = 1 if (x & s) > 0 else 0
        ry = 1 if (y & s) > 0 else 0
        d += s * s * ((3 * rx) ^ ry)
        if ry == 0:
            if rx == 1:
                x = n - 1 - x
                y = n - 1 - y
            x, y = y, x
        s //= 2
    return d


def zxy_to_tileid(z: int, x: int, y: int) -> int:
    return sum((1 << (2 * tz)) for tz in range(z)) + xy_to_hilbert(1 << z, x, y)


def http_get_range(url: str, start: int, length: int, retries: int = 3) -> bytes:
    for att in range(retries):
        try:
            req = urllib.request.Request(
                url,
                headers={
                    "Range": f"bytes={start}-{start + length - 1}",
                    "User-Agent": "StepOut-AdanaBuilder/1.0",
                },
            )
            with urllib.request.urlopen(req, timeout=25) as r:
                return r.read()
        except Exception:
            if att == retries - 1:
                raise
            time.sleep(0.4 * (att + 1))
    return b""


def http_get_bytes(url: str, retries: int = 3) -> bytes | None:
    for att in range(retries):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "StepOut-AdanaBuilder/1.0"})
            with urllib.request.urlopen(req, timeout=20) as r:
                return r.read()
        except urllib.error.HTTPError as e:
            if e.code == 404:
                return None
            if att == retries - 1:
                return None
            time.sleep(0.4 * (att + 1))
        except Exception:
            if att == retries - 1:
                return None
            time.sleep(0.4 * (att + 1))
    return None


def parse_dir(raw: bytes) -> list[tuple[int, int, int, int]]:
    pos = 0
    n, pos = read_varint(raw, pos)
    tids = []
    last = 0
    for _ in range(n):
        d, pos = read_varint(raw, pos)
        last += d
        tids.append(last)
    rls = [0] * n
    for i in range(n):
        rls[i], pos = read_varint(raw, pos)
    lns = [0] * n
    for i in range(n):
        lns[i], pos = read_varint(raw, pos)
    offs = [0] * n
    last_off = 0
    for i in range(n):
        o, pos = read_varint(raw, pos)
        offs[i] = (last_off + lns[i - 1]) if (o == 0 and i > 0) else (o - 1)
        last_off = offs[i]
    return list(zip(tids, rls, lns, offs))


class PMTilesReader:
    def __init__(self, url: str) -> None:
        self.url = url
        hdr = http_get_range(url, 0, 127)
        vals = struct.unpack("<QQQQQQQQQQQBBBBBB", hdr[8 : 8 + 8 * 11 + 6])
        (
            self.root_off, self.root_len,
            self.meta_off, self.meta_len,
            self.leaf_off, self.leaf_len,
            self.tile_off, self.tile_len,
            _, _, _, _,
            self.int_comp, self.tile_comp,
            _, _, _,
        ) = vals
        self.root_entries = parse_dir(self._decomp(http_get_range(url, self.root_off, self.root_len), self.int_comp))
        self._leaf_cache: dict[int, list[tuple[int, int, int, int]]] = {}

    def _decomp(self, b: bytes, c: int) -> bytes:
        return gzip.decompress(b) if c == 2 else b

    def find_tile_span(self, z: int, x: int, y: int) -> tuple[int, int] | None:
        target = zxy_to_tileid(z, x, y)
        entries = self.root_entries
        for _ in range(4):
            lo, hi = 0, len(entries) - 1
            hit = None
            while lo <= hi:
                mid = (lo + hi) // 2
                tid, rl, ln, off = entries[mid]
                if rl == 0:
                    if target < tid:
                        hi = mid - 1
                    elif mid + 1 < len(entries) and target >= entries[mid + 1][0]:
                        lo = mid + 1
                    else:
                        if off not in self._leaf_cache:
                            self._leaf_cache[off] = parse_dir(
                                self._decomp(http_get_range(self.url, self.leaf_off + off, ln), self.int_comp)
                            )
                        entries = self._leaf_cache[off]
                        hit = "LEAF"
                        break
                else:
                    if target < tid:
                        hi = mid - 1
                    elif target >= tid + rl:
                        lo = mid + 1
                    else:
                        hit = (self.tile_off + off, ln)
                        break
            if hit is None:
                return None
            if hit != "LEAF":
                return hit
        return None

    def get_tile(self, z: int, x: int, y: int) -> bytes | None:
        span = self.find_tile_span(z, x, y)
        if span is None:
            return None
        raw = http_get_range(self.url, span[0], span[1])
        return self._decomp(raw, self.tile_comp)


def scan_msg(b: bytes) -> dict[int, list]:
    p = 0
    out: dict[int, list] = {}
    ln_b = len(b)
    while p < ln_b:
        tag, p = read_varint(b, p)
        fid, wt = tag >> 3, tag & 7
        if wt == 0:
            v, p = read_varint(b, p)
            out.setdefault(fid, []).append(v)
        elif wt == 2:
            ln, p = read_varint(b, p)
            out.setdefault(fid, []).append(b[p : p + ln])
            p += ln
        elif wt == 5:
            out.setdefault(fid, []).append(b[p : p + 4])
            p += 4
        elif wt == 1:
            out.setdefault(fid, []).append(b[p : p + 8])
            p += 8
        else:
            break
    return out


def decode_mvt_value(vb: bytes):
    d = scan_msg(vb)
    if 1 in d:
        return d[1][0].decode("utf-8", "replace")
    if 2 in d:
        return struct.unpack("<f", d[2][0])[0]
    if 3 in d:
        return struct.unpack("<d", d[3][0])[0]
    if 4 in d:
        return d[4][0]
    if 5 in d:
        return zigzag(d[5][0])
    if 6 in d:
        return zigzag(d[6][0])
    if 7 in d:
        return bool(d[7][0])
    return None


def decode_mvt_geometry(geom_bytes: bytes) -> list[list[tuple[int, int]]]:
    pos = 0
    ints: list[int] = []
    while pos < len(geom_bytes):
        v, pos = read_varint(geom_bytes, pos)
        ints.append(v)
    rings: list[list[tuple[int, int]]] = []
    cur: list[tuple[int, int]] = []
    cx, cy = 0, 0
    i = 0
    ln = len(ints)
    while i < ln:
        cmd_hdr = ints[i]
        i += 1
        cmd = cmd_hdr & 0x7
        cnt = cmd_hdr >> 3
        if cmd == 1:  # MoveTo
            for _ in range(cnt):
                if cur:
                    rings.append(cur)
                cx += zigzag(ints[i])
                cy += zigzag(ints[i + 1])
                i += 2
                cur = [(cx, cy)]
        elif cmd == 2:  # LineTo
            for _ in range(cnt):
                cx += zigzag(ints[i])
                cy += zigzag(ints[i + 1])
                i += 2
                cur.append((cx, cy))
        elif cmd == 7:  # ClosePath
            if cur:
                rings.append(cur)
                cur = []
        else:
            break
    if cur:
        rings.append(cur)
    return rings


def decode_mvt_tile(raw: bytes) -> dict[str, tuple[int, list[tuple[int, dict, list[list[tuple[int, int]]]]]]]:
    top = scan_msg(raw)
    res = {}
    for lb in top.get(3, []):
        ld = scan_msg(lb)
        name = ld.get(1, [b""])[0].decode("utf-8", "replace")
        extent = int(ld.get(5, [4096])[0])
        keys = [k.decode("utf-8", "replace") for k in ld.get(3, [])]
        vals = [decode_mvt_value(v) for v in ld.get(4, [])]
        feats_out = []
        for fb in ld.get(2, []):
            fd = scan_msg(fb)
            gtype = int(fd.get(3, [0])[0])
            tags_raw = fd.get(2, [b""])[0]
            tp = 0
            tlist = []
            while tp < len(tags_raw):
                tv, tp = read_varint(tags_raw, tp)
                tlist.append(tv)
            props = {}
            for k_idx in range(0, len(tlist) - 1, 2):
                k = keys[tlist[k_idx]]
                v = vals[tlist[k_idx + 1]]
                props[k] = v
            geom_raw = fd.get(4, [b""])[0]
            rings = decode_mvt_geometry(geom_raw)
            feats_out.append((gtype, props, rings))
        res[name] = (extent, feats_out)
    return res


def ring_signed_area_2d(pts: list[tuple[float, float]]) -> float:
    a = 0.0
    n = len(pts)
    for i in range(n):
        x0, y0 = pts[i]
        x1, y1 = pts[(i + 1) % n]
        a += x0 * y1 - x1 * y0
    return 0.5 * a


def clean_poly(pts: list[tuple[float, float]], min_edge_sq: float = 0.16) -> list[tuple[float, float]]:
    if len(pts) < 3:
        return []
    out: list[tuple[float, float]] = []
    for p in pts:
        if not out:
            out.append(p)
        else:
            dx = p[0] - out[-1][0]
            dy = p[1] - out[-1][1]
            if dx * dx + dy * dy >= min_edge_sq:
                out.append(p)
    if len(out) >= 2:
        dx = out[0][0] - out[-1][0]
        dy = out[0][1] - out[-1][1]
        if dx * dx + dy * dy < min_edge_sq:
            out.pop()
    if len(out) < 3:
        return []
    return out


def decode_terrarium_png(png_bytes: bytes) -> list[list[float]] | None:
    """Pure-Python 256x256 RGB/RGBA PNG decoder for AWS Terrarium DEM tiles."""
    if not png_bytes or png_bytes[:8] != b"\x89PNG\r\n\x1a\n":
        return None
    pos = 8
    w = h = color_type = 0
    idat = bytearray()
    while pos + 8 <= len(png_bytes):
        ln = struct.unpack(">I", png_bytes[pos : pos + 4])[0]
        ctype = png_bytes[pos + 4 : pos + 8]
        chunk = png_bytes[pos + 8 : pos + 8 + ln]
        pos += 12 + ln
        if ctype == b"IHDR":
            w, h, bit_depth, color_type, _, _, _ = struct.unpack(">IIBBBBB", chunk)
            if bit_depth != 8 or color_type not in (2, 6):
                return None
        elif ctype == b"IDAT":
            idat.extend(chunk)
        elif ctype == b"IEND":
            break
    raw = zlib.decompress(bytes(idat))
    bpp = 3 if color_type == 2 else 4
    stride = w * bpp
    rows_byte: list[bytes] = []
    prev = bytearray(stride)
    p = 0
    for _ in range(h):
        ftype = raw[p]
        p += 1
        scan = bytearray(raw[p : p + stride])
        p += stride
        if ftype == 1:  # Sub
            for i in range(bpp, stride):
                scan[i] = (scan[i] + scan[i - bpp]) & 0xFF
        elif ftype == 2:  # Up
            for i in range(stride):
                scan[i] = (scan[i] + prev[i]) & 0xFF
        elif ftype == 3:  # Avg
            for i in range(stride):
                left = scan[i - bpp] if i >= bpp else 0
                scan[i] = (scan[i] + ((left + prev[i]) >> 1)) & 0xFF
        elif ftype == 4:  # Paeth
            for i in range(stride):
                a = scan[i - bpp] if i >= bpp else 0
                b = prev[i]
                c = prev[i - bpp] if i >= bpp else 0
                pa = abs(b - c)
                pb = abs(a - c)
                pc = abs(a + b - 2 * c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                scan[i] = (scan[i] + pr) & 0xFF
        prev = scan
        rows_byte.append(bytes(scan))

    grid: list[list[float]] = []
    for rbuf in rows_byte:
        row: list[float] = []
        for x in range(w):
            o = x * bpp
            r, g, b = rbuf[o], rbuf[o + 1], rbuf[o + 2]
            row.append((r * 256.0 + g + b / 256.0) - 32768.0)
        grid.append(row)
    return grid


def sample_terrarium(dem_tiles: dict[tuple[int, int], list[list[float]]], lat: float, lon: float) -> float:
    n = float(1 << 15)
    fx = (lon + 180.0) / 360.0 * n
    fy = (1.0 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2.0 * n
    tx = int(math.floor(fx))
    ty = int(math.floor(fy))
    tile = dem_tiles.get((tx, ty))
    if tile is None:
        return 24.0
    px = max(0.0, min(255.0, (fx - tx) * 256.0))
    py = max(0.0, min(255.0, (fy - ty) * 256.0))
    x0 = int(px)
    y0 = int(py)
    x1 = min(255, x0 + 1)
    y1 = min(255, y0 + 1)
    txf = px - x0
    tyf = py - y0
    h00 = tile[y0][x0]
    h10 = tile[y0][x1]
    h01 = tile[y1][x0]
    h11 = tile[y1][x1]
    hx0 = h00 + (h10 - h00) * txf
    hx1 = h01 + (h11 - h01) * txf
    return hx0 + (hx1 - hx0) * tyf


def road_defaults(road_class: str, subclass: str) -> tuple[float, float, bool]:
    """Return (width_m, sidewalk_width_m, has_sidewalk)."""
    rc = road_class.lower()
    if rc in ("motorway", "trunk"):
        return (11.5, 1.5, subclass != "link")
    if rc == "primary":
        return (9.8, 2.0, True)
    if rc == "secondary":
        return (8.4, 1.8, True)
    if rc == "tertiary":
        return (7.4, 1.6, True)
    if rc in ("residential", "living_street", "unclassified"):
        return (6.2, 1.5, True)
    if rc == "service":
        return (4.2, 0.8, False)
    if rc == "pedestrian":
        return (4.8, 0.0, False)
    if rc in ("footway", "path", "steps", "cycleway"):
        return (2.2, 0.0, False)
    return (5.8, 1.2, True)


def extract_primary_name(props: dict) -> str:
    nm = props.get("@name")
    if isinstance(nm, str) and nm.strip():
        return nm.strip()
    names_raw = props.get("names")
    if isinstance(names_raw, str) and names_raw.startswith("{"):
        try:
            d = json.loads(names_raw)
            p = d.get("primary")
            if isinstance(p, str) and p.strip():
                return p.strip()
        except Exception:
            pass
    return ""


def parse_json_prop(val, default=None):
    if isinstance(val, str) and (val.startswith("{") or val.startswith("[")):
        try:
            return json.loads(val)
        except Exception:
            return default
    return default


def stable_int_id(s: str) -> int:
    h = 2166136261
    for ch in s.encode("utf-8"):
        h = ((h ^ ch) * 16777619) & 0x7FFFFFFF
    return h


def widen_line_to_poly(pts: list[tuple[float, float]], half_w: float) -> list[tuple[float, float]]:
    if len(pts) < 2:
        return []
    left: list[tuple[float, float]] = []
    right: list[tuple[float, float]] = []
    for i in range(len(pts)):
        p = pts[i]
        if i == 0:
            dx, dy = pts[1][0] - p[0], pts[1][1] - p[1]
        elif i == len(pts) - 1:
            dx, dy = p[0] - pts[i - 1][0], p[1] - pts[i - 1][1]
        else:
            dx, dy = pts[i + 1][0] - pts[i - 1][0], pts[i + 1][1] - pts[i - 1][1]
        ln = math.hypot(dx, dy)
        if ln < 1e-4:
            continue
        nx, ny = -dy / ln * half_w, dx / ln * half_w
        left.append((p[0] + nx, p[1] + ny))
        right.append((p[0] - nx, p[1] - ny))
    if len(left) < 2:
        return []
    return left + list(reversed(right))


def clip_polyline_to_rect(pts: list[tuple[float, float]], rminx: float, rminz: float, rmaxx: float, rmaxz: float) -> list[list[tuple[float, float]]]:
    """Split a polyline strictly at rect bounds into clipped segments so crossing chunks have clean overlaps."""
    if len(pts) < 2:
        return []
    out: list[list[tuple[float, float]]] = []
    cur: list[tuple[float, float]] = []
    # Liang-Barsky clip per segment
    for i in range(len(pts) - 1):
        x0, z0 = pts[i]
        x1, z1 = pts[i + 1]
        dx = x1 - x0
        dz = z1 - z0
        t0, t1 = 0.0, 1.0
        ok = True
        for p, q in [(-dx, x0 - rminx), (dx, rmaxx - x0), (-dz, z0 - rminz), (dz, rmaxz - z0)]:
            if abs(p) < 1e-9:
                if q < 0.0:
                    ok = False
                    break
            else:
                r = q / p
                if p < 0.0:
                    if r > t1:
                        ok = False; break
                    if r > t0:
                        t0 = r
                else:
                    if r < t0:
                        ok = False; break
                    if r < t1:
                        t1 = r
        if not ok:
            if len(cur) >= 2:
                out.append(cur)
            cur = []
            continue
        ax, az = x0 + t0 * dx, z0 + t0 * dz
        bx, bz = x0 + t1 * dx, z0 + t1 * dz
        if not cur:
            cur = [(ax, az), (bx, bz)]
        else:
            if math.hypot(cur[-1][0] - ax, cur[-1][1] - az) < 0.2:
                cur.append((bx, bz))
            else:
                if len(cur) >= 2:
                    out.append(cur)
                cur = [(ax, az), (bx, bz)]
        if t1 < 1.0 - 1e-5:
            if len(cur) >= 2:
                out.append(cur)
            cur = []
    if len(cur) >= 2:
        out.append(cur)
    return out


def quant_pts(pts: list[tuple[float, float]], base_x: float, base_z: float) -> list[float]:
    arr: list[float] = []
    for x, z in pts:
        arr.append(round(x - base_x, 2))
        arr.append(round(z - base_z, 2))
    return arr


def main() -> int:
    t_start = time.time()
    repo_root = pathlib.Path(__file__).resolve().parents[2]
    out_dir = repo_root / "assets" / "data" / "adana"
    out_dir.mkdir(parents=True, exist_ok=True)

    # 1. Compute tile ranges
    x0_14, y1_14 = latlon_to_tile(MIN_LAT, MIN_LON, 14)
    x1_14, y0_14 = latlon_to_tile(MAX_LAT, MAX_LON, 14)
    z14_coords = [(tx, ty) for ty in range(y0_14, y1_14 + 1) for tx in range(x0_14, x1_14 + 1)]

    x0_13, y1_13 = latlon_to_tile(MIN_LAT, MIN_LON, 13)
    x1_13, y0_13 = latlon_to_tile(MAX_LAT, MAX_LON, 13)
    z13_coords = [(tx, ty) for ty in range(y0_13, y1_13 + 1) for tx in range(x0_13, x1_13 + 1)]

    x0_15, y1_15 = latlon_to_tile(MIN_LAT, MIN_LON, 15)
    x1_15, y0_15 = latlon_to_tile(MAX_LAT, MAX_LON, 15)
    z15_coords = [(tx, ty) for ty in range(y0_15, y1_15 + 1) for tx in range(x0_15, x1_15 + 1)]

    print(f"Fetching Adana Overture {OVERTURE_RELEASE}: z14={len(z14_coords)}, z13={len(z13_coords)}, DEM z15={len(z15_coords)}")

    base_url = f"https://overturemaps-extras-us-west-2.s3.us-west-2.amazonaws.com/tiles/{OVERTURE_RELEASE}"
    readers = {
        "buildings": PMTilesReader(f"{base_url}/buildings.pmtiles"),
        "transportation": PMTilesReader(f"{base_url}/transportation.pmtiles"),
        "places": PMTilesReader(f"{base_url}/places.pmtiles"),
        "base": PMTilesReader(f"{base_url}/base.pmtiles"),
    }

    # Pre-resolve spans sequentially (binary search hits leaf cache once) then fetch raw tile bytes in parallel
    fetch_jobs: list[tuple[str, int, int, int, tuple[int, int]]] = []
    for theme in ("buildings", "transportation", "places"):
        rd = readers[theme]
        for tx, ty in z14_coords:
            sp = rd.find_tile_span(14, tx, ty)
            if sp is not None:
                fetch_jobs.append((theme, 14, tx, ty, sp))
    for tx, ty in z13_coords:
        sp = readers["base"].find_tile_span(13, tx, ty)
        if sp is not None:
            fetch_jobs.append(("base", 13, tx, ty, sp))

    tile_bytes: dict[tuple[str, int, int, int], bytes] = {}
    with ThreadPoolExecutor(max_workers=12) as ex:
        fut_map = {
            ex.submit(http_get_range, f"{base_url}/{t}.pmtiles", sp[0], sp[1]): (t, z, tx, ty, readers[t].tile_comp)
            for (t, z, tx, ty, sp) in fetch_jobs
        }
        for fut in as_completed(fut_map):
            t, z, tx, ty, tc = fut_map[fut]
            raw = fut.result()
            tile_bytes[(t, z, tx, ty)] = gzip.decompress(raw) if tc == 2 else raw

    print(f"Fetched {len(tile_bytes)} Overture vector tiles in {time.time() - t_start:.1f}s")

    # Fetch DEM z=15 Terrarium PNGs in parallel
    dem_tiles: dict[tuple[int, int], list[list[float]]] = {}
    with ThreadPoolExecutor(max_workers=12) as ex:
        fut_dem = {
            ex.submit(http_get_bytes, f"https://elevation-tiles-prod.s3.amazonaws.com/terrarium/15/{tx}/{ty}.png"): (tx, ty)
            for (tx, ty) in z15_coords
        }
        for fut in as_completed(fut_dem):
            tx, ty = fut_dem[fut]
            pb = fut.result()
            if pb:
                g = decode_terrarium_png(pb)
                if g is not None:
                    dem_tiles[(tx, ty)] = g

    print(f"Fetched & decoded {len(dem_tiles)} Terrarium z=15 PNG tiles in {time.time() - t_start:.1f}s")

    # Determine chunk grid bounds in Adana
    wx0, wz1 = wgs84_to_chunk_world(MIN_LAT, MIN_LON)
    wx1, wz0 = wgs84_to_chunk_world(MAX_LAT, MAX_LON)
    min_cx = math.floor(wx0 / CHUNK_SIZE_M)
    max_cx = math.ceil(wx1 / CHUNK_SIZE_M)
    min_cz = math.floor(wz0 / CHUNK_SIZE_M)
    max_cz = math.ceil(wz1 / CHUNK_SIZE_M)
    print(f"Chunk bounds: cx={min_cx}..{max_cx}, cz={min_cz}..{max_cz}")

    # Decode Overture layers, deduplicate across MVT seams, convert to world meters
    buildings_by_id: dict[str, tuple[float, dict]] = {}
    roads_list: list[dict] = []
    roads_seen_seg: set[tuple[str, int, int, int, int]] = set()
    pois_by_id: dict[str, dict] = {}
    parks_by_id: dict[str, tuple[float, dict]] = {}
    water_by_id: dict[str, tuple[float, dict]] = {}

    for (theme, z, tx, ty), raw in tile_bytes.items():
        layers = decode_mvt_tile(raw)
        if theme == "buildings":
            b_layer = layers.get("building")
            if not b_layer:
                continue
            ext, feats = b_layer
            for gtype, props, rings in feats:
                if gtype != 3 or not rings or bool(props.get("is_underground", False)):
                    continue
                fid = str(props.get("id", ""))
                # Largest CW outer ring (in MVT Y-down, area > 0 is outer)
                outer = None
                outer_area = 0.0
                for rg in rings:
                    if len(rg) < 3:
                        continue
                    pts_w: list[tuple[float, float]] = []
                    for px, py in rg:
                        lat, lon = tile_px_to_latlon(z, tx, ty, float(px), float(py), float(ext))
                        pts_w.append(wgs84_to_chunk_world(lat, lon))
                    pts_c = clean_poly(pts_w, 0.25)
                    if not pts_c:
                        continue
                    ar = abs(ring_signed_area_2d(pts_c))
                    if ar > outer_area and ar >= 6.0:
                        outer_area = ar
                        outer = pts_c
                if not outer or outer_area > 90000.0:
                    continue
                iid = stable_int_id(fid) if fid else len(buildings_by_id)
                floors = props.get("num_floors")
                h_raw = props.get("height")
                bclass = str(props.get("class", props.get("subtype", "residential"))).lower()
                if isinstance(h_raw, (int, float)) and h_raw >= 2.5:
                    h_m = min(140.0, float(h_raw))
                elif isinstance(floors, (int, float)) and floors >= 1:
                    h_m = min(140.0, float(floors) * 3.2)
                else:
                    # Realistic Adana urban heights based on footprint area & class
                    if outer_area >= 450.0 or bclass in ("commercial", "apartments", "public", "civic", "retail", "hospital"):
                        h_m = 11.5 + float(iid % 6) * 3.1
                    elif outer_area >= 160.0:
                        h_m = 8.4 + float(iid % 4) * 3.0
                    else:
                        h_m = 5.4 + float(iid % 3) * 2.6
                roof = "gabled" if (bclass in ("house", "detached", "residential") and h_m <= 8.5 and len(outer) <= 6) else "flat"
                b_rec = {
                    "id": iid,
                    "pts": outer,
                    "h": round(h_m, 1),
                    "cls": bclass,
                    "roof": roof,
                    "name": extract_primary_name(props),
                }
                prev_b = buildings_by_id.get(fid)
                if not fid or prev_b is None or outer_area > prev_b[0]:
                    buildings_by_id[fid if fid else str(len(buildings_by_id))] = (outer_area, b_rec)

        elif theme == "transportation":
            s_layer = layers.get("segment")
            if not s_layer:
                continue
            ext, feats = s_layer
            for gtype, props, rings in feats:
                if gtype != 2 or str(props.get("subtype", "road")) != "road":
                    continue
                rclass = str(props.get("class", "residential")).lower()
                if rclass in ("track", "bridleway", "unknown"):
                    continue
                subclass = str(props.get("subclass", "")).lower()
                # Skip underground/tunnel segments
                rf = parse_json_prop(props.get("road_flags"), [])
                is_tunnel = False
                if isinstance(rf, list):
                    for fl in rf:
                        if isinstance(fl, dict) and "is_tunnel" in (fl.get("values") or []):
                            is_tunnel = True
                if is_tunnel:
                    continue
                width_m, sw_w, has_sw = road_defaults(rclass, subclass)
                name = extract_primary_name(props)
                iid = stable_int_id(str(props.get("id", "")))
                for rg in rings:
                    if len(rg) < 2:
                        continue
                    pts_w = []
                    for px, py in rg:
                        lat, lon = tile_px_to_latlon(z, tx, ty, float(px), float(py), float(ext))
                        pts_w.append(wgs84_to_chunk_world(lat, lon))
                    # Deduplicate identical segments at MVT overlap borders
                    sig = (
                        rclass,
                        int(round(pts_w[0][0] * 2.0)),
                        int(round(pts_w[0][1] * 2.0)),
                        int(round(pts_w[-1][0] * 2.0)),
                        int(round(pts_w[-1][1] * 2.0)),
                    )
                    if sig in roads_seen_seg:
                        continue
                    roads_seen_seg.add(sig)
                    roads_list.append({
                        "id": iid,
                        "pts": pts_w,
                        "cls": rclass,
                        "w": round(width_m, 1),
                        "sw": round(sw_w, 1),
                        "has_sw": 1 if has_sw else 0,
                        "name": name,
                    })

        elif theme == "places":
            p_layer = layers.get("place")
            if not p_layer:
                continue
            ext, feats = p_layer
            for gtype, props, rings in feats:
                if gtype != 1 or not rings or not rings[0]:
                    continue
                conf = float(props.get("confidence", 0.0) or 0.0)
                name = extract_primary_name(props)
                if conf < 0.45 or not name:
                    continue
                fid = str(props.get("id", ""))
                px, py = rings[0][0]
                lat, lon = tile_px_to_latlon(z, tx, ty, float(px), float(py), float(ext))
                wx, wz = wgs84_to_chunk_world(lat, lon)
                cat = str(props.get("basic_category", "shop")).lower()
                if fid not in pois_by_id or conf > pois_by_id[fid]["conf"]:
                    pois_by_id[fid] = {
                        "id": stable_int_id(fid),
                        "x": round(wx, 1),
                        "z": round(wz, 1),
                        "name": name,
                        "type": cat,
                        "conf": conf,
                    }

        elif theme == "base":
            lu_layer = layers.get("land_use")
            if lu_layer:
                ext, feats = lu_layer
                for gtype, props, rings in feats:
                    if gtype != 3 or not rings:
                        continue
                    sub = str(props.get("subtype", "")).lower()
                    cls = str(props.get("class", "")).lower()
                    if sub not in ("park", "recreation", "horticulture") and cls not in ("park", "garden", "grass", "recreation_ground", "playground"):
                        continue
                    fid = str(props.get("id", ""))
                    for rg in rings[:1]:
                        pts_w = [wgs84_to_chunk_world(*tile_px_to_latlon(z, tx, ty, float(px), float(py), float(ext))) for px, py in rg]
                        pts_c = clean_poly(pts_w, 1.0)
                        if not pts_c:
                            continue
                        ar = abs(ring_signed_area_2d(pts_c))
                        if ar < 40.0:
                            continue
                        rec = {"id": stable_int_id(fid), "pts": pts_c, "name": extract_primary_name(props)}
                        prev = parks_by_id.get(fid)
                        if not fid or prev is None or ar > prev[0]:
                            parks_by_id[fid if fid else str(len(parks_by_id))] = (ar, rec)

            w_layer = layers.get("water")
            if w_layer:
                ext, feats = w_layer
                for gtype, props, rings in feats:
                    cls = str(props.get("class", props.get("subtype", "water"))).lower()
                    if cls in ("drain", "ditch"):
                        continue
                    fid = str(props.get("id", ""))
                    for idx_r, rg in enumerate(rings[:1]):
                        pts_w = [wgs84_to_chunk_world(*tile_px_to_latlon(z, tx, ty, float(px), float(py), float(ext))) for px, py in rg]
                        if gtype == 2 and len(pts_w) >= 2:
                            hw = 18.0 if cls == "river" else (5.0 if cls == "canal" else 3.0)
                            pts_c = clean_poly(widen_line_to_poly(pts_w, hw), 1.0)
                        elif gtype == 3:
                            pts_c = clean_poly(pts_w, 1.0)
                        else:
                            continue
                        if not pts_c:
                            continue
                        ar = abs(ring_signed_area_2d(pts_c))
                        if ar < 40.0:
                            continue
                        rec = {"id": stable_int_id(f"{fid}_{idx_r}"), "pts": pts_c}
                        key_w = f"{fid}_{idx_r}"
                        prev = water_by_id.get(key_w)
                        if not fid or prev is None or ar > prev[0]:
                            water_by_id[key_w] = (ar, rec)

    print(
        f"Decoded Adana: buildings={len(buildings_by_id)}, roads={len(roads_list)}, "
        f"pois={len(pois_by_id)}, parks={len(parks_by_id)}, water={len(water_by_id)}"
    )

    # Spatial bucketing into 200m chunks grouped by 1km (5x5) superblocks
    chunks_data: dict[tuple[int, int], dict] = {}

    def get_chunk_bucket(cx: int, cz: int) -> dict:
        k = (cx, cz)
        d = chunks_data.get(k)
        if d is None:
            d = {"b": [], "r": [], "pk": [], "wt": [], "poi": []}
            chunks_data[k] = d
        return d

    for _, brec in buildings_by_id.values():
        pts = brec["pts"]
        sx = sum(p[0] for p in pts) / len(pts)
        sz = sum(p[1] for p in pts) / len(pts)
        cx = math.floor(sx / CHUNK_SIZE_M)
        cz = math.floor(sz / CHUNK_SIZE_M)
        if cx < min_cx or cx > max_cx or cz < min_cz or cz > max_cz:
            continue
        bx0, bz0 = cx * CHUNK_SIZE_M, cz * CHUNK_SIZE_M
        entry = [
            brec["id"],
            round(brec["h"], 1),
            brec["cls"],
            brec["roof"],
            quant_pts(pts, bx0, bz0),
        ]
        if brec["name"]:
            entry.append(brec["name"])
        get_chunk_bucket(cx, cz)["b"].append(entry)

    for rrec in roads_list:
        pts = rrec["pts"]
        rminx = min(p[0] for p in pts)
        rmaxx = max(p[0] for p in pts)
        rminz = min(p[1] for p in pts)
        rmaxz = max(p[1] for p in pts)
        cx0 = max(min_cx, math.floor(rminx / CHUNK_SIZE_M))
        cx1 = min(max_cx, math.floor(rmaxx / CHUNK_SIZE_M))
        cz0 = max(min_cz, math.floor(rminz / CHUNK_SIZE_M))
        cz1 = min(max_cz, math.floor(rmaxz / CHUNK_SIZE_M))
        for cz in range(cz0, cz1 + 1):
            for cx in range(cx0, cx1 + 1):
                cminx = cx * CHUNK_SIZE_M - 8.0
                cmaxx = (cx + 1) * CHUNK_SIZE_M + 8.0
                cminz = cz * CHUNK_SIZE_M - 8.0
                cmaxz = (cz + 1) * CHUNK_SIZE_M + 8.0
                pieces = clip_polyline_to_rect(pts, cminx, cminz, cmaxx, cmaxz)
                if not pieces:
                    continue
                bx0, bz0 = cx * CHUNK_SIZE_M, cz * CHUNK_SIZE_M
                bkt = get_chunk_bucket(cx, cz)["r"]
                for pc in pieces:
                    bkt.append([
                        rrec["id"],
                        rrec["cls"],
                        rrec["w"],
                        rrec["sw"],
                        rrec["has_sw"],
                        rrec["name"],
                        quant_pts(pc, bx0, bz0),
                    ])

    def bucket_poly_map(src_map: dict, key_name: str) -> None:
        for _, prec in src_map.values():
            pts = prec["pts"]
            pminx = min(p[0] for p in pts)
            pmaxx = max(p[0] for p in pts)
            pminz = min(p[1] for p in pts)
            pmaxz = max(p[1] for p in pts)
            cx0 = max(min_cx, math.floor(pminx / CHUNK_SIZE_M))
            cx1 = min(max_cx, math.floor(pmaxx / CHUNK_SIZE_M))
            cz0 = max(min_cz, math.floor(pminz / CHUNK_SIZE_M))
            cz1 = min(max_cz, math.floor(pmaxz / CHUNK_SIZE_M))
            for cz in range(cz0, cz1 + 1):
                for cx in range(cx0, cx1 + 1):
                    bx0, bz0 = cx * CHUNK_SIZE_M, cz * CHUNK_SIZE_M
                    get_chunk_bucket(cx, cz)[key_name].append([prec["id"], quant_pts(pts, bx0, bz0)])

    bucket_poly_map(parks_by_id, "pk")
    bucket_poly_map(water_by_id, "wt")

    # Group top 8 highest-confidence POIs per chunk
    chunk_pois_tmp: dict[tuple[int, int], list[dict]] = {}
    for poi in pois_by_id.values():
        cx = math.floor(poi["x"] / CHUNK_SIZE_M)
        cz = math.floor(poi["z"] / CHUNK_SIZE_M)
        if cx < min_cx or cx > max_cx or cz < min_cz or cz > max_cz:
            continue
        chunk_pois_tmp.setdefault((cx, cz), []).append(poi)
    for (cx, cz), plist in chunk_pois_tmp.items():
        plist.sort(key=lambda d: -d["conf"])
        dst = get_chunk_bucket(cx, cz)["poi"]
        for p in plist[:8]:
            dst.append([p["id"], p["x"], p["z"], p["name"], p["type"]])

    # Group into Superblocks (5x5 chunks = 1 km x 1 km)
    superblocks: dict[tuple[int, int], dict[str, dict]] = {}
    for (cx, cz), cdata in chunks_data.items():
        sbx = math.floor(cx / SUPERBLOCK_CHUNKS)
        sbz = math.floor(cz / SUPERBLOCK_CHUNKS)
        superblocks.setdefault((sbx, sbz), {})[f"{cx}_{cz}"] = cdata

    # Build world-locked seamless DEM grid at 6.25m spacing across [min_cx..max_cx+1] x [min_cz..max_cz+1]
    dem_x0 = min_cx * 32
    dem_z0 = min_cz * 32
    dem_w = (max_cx - min_cx + 1) * 32 + 1
    dem_h = (max_cz - min_cz + 1) * 32 + 1
    lon_m = lon_m_per_deg(ANCHOR_LAT)
    elev_samples: list[int] = []
    min_elev = 1e9
    max_elev = -1e9
    for gz in range(dem_h):
        wz = (dem_z0 + gz) * DEM_STEP_M
        lat = ANCHOR_LAT - (wz - 100.0) / LAT_M_PER_DEG
        for gx in range(dem_w):
            wx = (dem_x0 + gx) * DEM_STEP_M
            lon = ANCHOR_LON + (wx - 100.0) / lon_m
            hm = sample_terrarium(dem_tiles, lat, lon)
            if hm < min_elev:
                min_elev = hm
            if hm > max_elev:
                max_elev = hm
            elev_samples.append(max(-32000, min(32000, int(round(hm * 10.0)))))

    # Mild 3x3 smoothing pass on DEM to eliminate 1-tile Terrarium stairstep micro-jitter while preserving hills
    smoothed = list(elev_samples)
    for gz in range(1, dem_h - 1):
        row_off = gz * dem_w
        for gx in range(1, dem_w - 1):
            acc = (
                elev_samples[row_off + gx] * 4
                + elev_samples[row_off + gx - 1]
                + elev_samples[row_off + gx + 1]
                + elev_samples[row_off - dem_w + gx]
                + elev_samples[row_off + dem_w + gx]
            )
            smoothed[row_off + gx] = int(round(acc / 8.0))

    dem_raw_bytes = struct.pack(f"<{len(smoothed)}h", *smoothed)
    dem_comp_bytes = zlib.compress(dem_raw_bytes, 9)
    print(f"Adana DEM grid: {dem_w}x{dem_h} ({min_elev:.1f}m..{max_elev:.1f}m), comp={len(dem_comp_bytes)/1024:.1f} KB")

    # Write binary pack container:
    # Header: "ADPK"(4s) + version(u32=1) + anchor_lat(d) + anchor_lon(d) + anchor_elev_m(f32)
    #       + dem_x0(i32) + dem_z0(i32) + dem_w(u32) + dem_h(u32) + dem_off(u64) + dem_comp(u32) + dem_raw(u32)
    #       + num_blocks(u32)
    # Index entries (each 20 bytes): sbx(i32), sbz(i32), off(u32), comp_len(u32), raw_len(u32)
    anchor_elev = sample_terrarium(dem_tiles, ANCHOR_LAT, ANCHOR_LON)
    block_blobs: list[tuple[int, int, bytes, int]] = []
    for (sbx, sbz), payload_dict in sorted(superblocks.items()):
        raw_j = json.dumps(payload_dict, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
        comp_j = zlib.compress(raw_j, 9)
        block_blobs.append((sbx, sbz, comp_j, len(raw_j)))

    header_size = 4 + 4 + 8 + 8 + 4 + 4 * 4 + 8 + 4 + 4 + 4  # 64 bytes exact!
    assert header_size == 64
    index_size = len(block_blobs) * 20
    data_offset = header_size + index_size

    dem_off = data_offset
    cursor = dem_off + len(dem_comp_bytes)

    idx_buf = bytearray()
    for sbx, sbz, comp_j, raw_len in block_blobs:
        idx_buf.extend(struct.pack("<iiIII", sbx, sbz, cursor, len(comp_j), raw_len))
        cursor += len(comp_j)

    hdr_buf = struct.pack(
        "<4sIddfiiIIQIII",
        b"ADPK",
        1,
        ANCHOR_LAT,
        ANCHOR_LON,
        float(anchor_elev),
        dem_x0,
        dem_z0,
        dem_w,
        dem_h,
        dem_off,
        len(dem_comp_bytes),
        len(dem_raw_bytes),
        len(block_blobs),
    )
    assert len(hdr_buf) == 64

    pack_path = out_dir / "adana_pack.bin"
    with pack_path.open("wb") as f:
        f.write(hdr_buf)
        f.write(idx_buf)
        f.write(dem_comp_bytes)
        for _, _, comp_j, _ in block_blobs:
            f.write(comp_j)

    manifest = {
        "name": "Adana, Turkey",
        "release": OVERTURE_RELEASE,
        "anchor_lat": ANCHOR_LAT,
        "anchor_lon": ANCHOR_LON,
        "anchor_elev_m": round(anchor_elev, 2),
        "bounds": {"min_lat": MIN_LAT, "max_lat": MAX_LAT, "min_lon": MIN_LON, "max_lon": MAX_LON},
        "chunk_bounds": {"min_cx": min_cx, "max_cx": max_cx, "min_cz": min_cz, "max_cz": max_cz},
        "superblock_chunks": SUPERBLOCK_CHUNKS,
        "counts": {
            "buildings": len(buildings_by_id),
            "roads": len(roads_list),
            "pois": len(pois_by_id),
            "parks": len(parks_by_id),
            "water": len(water_by_id),
            "superblocks": len(block_blobs),
        },
        "districts": [
            {"name": "Merkez Park · Sabancı Camii (Merkez)", "lat": 36.9914, "lon": 35.3308},
            {"name": "Taşköprü · Seyhan Nehri", "lat": 36.9862, "lon": 35.3350},
            {"name": "Atatürk Caddesi · Ziyapaşa", "lat": 36.9958, "lon": 35.3242},
            {"name": "Adana Garı · İnönü Cd.", "lat": 37.0012, "lon": 35.3170},
            {"name": "Barajyolu · Seyhan", "lat": 37.0185, "lon": 35.3125},
            {"name": "Çukurova · Turgut Özal", "lat": 37.0320, "lon": 35.2995},
            {"name": "M1 Real · Yeni Adana", "lat": 37.0205, "lon": 35.2525},
            {"name": "Yüreğir · Optimum AVM", "lat": 36.9810, "lon": 35.3442},
        ],
    }
    manifest_path = out_dir / "adana_manifest.json"
    manifest_path.write_text(json.dumps(manifest, indent=2, ensure_ascii=False), encoding="utf-8")

    sz_mb = pack_path.stat().st_size / (1024.0 * 1024.0)
    print(f"Wrote {pack_path} ({sz_mb:.2f} MB) and {manifest_path} in {time.time() - t_start:.1f}s")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
