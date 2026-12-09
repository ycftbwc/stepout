#!/usr/bin/env python3
"""Deterministic offline fixture generator for StepOut CI tests."""

import json
import struct
import zlib
from pathlib import Path


def _encode_varint(value: int) -> bytes:
    out = bytearray()
    v = value & 0xFFFFFFFFFFFFFFFF
    while True:
        b = v & 0x7F
        v >>= 7
        if v:
            out.append(b | 0x80)
        else:
            out.append(b)
            break
    return bytes(out)


def _zigzag(n: int) -> int:
    return (n << 1) ^ (n >> 63)


def _pb_bytes(field_num: int, data: bytes) -> bytes:
    return _encode_varint((field_num << 3) | 2) + _encode_varint(len(data)) + data


def _pb_varint(field_num: int, value: int) -> bytes:
    return _encode_varint((field_num << 3) | 0) + _encode_varint(value)


def _wrap_blob(blob_type: str, payload: bytes) -> bytes:
    compressed = zlib.compress(payload)
    blob = _pb_varint(2, len(payload)) + _pb_bytes(3, compressed)
    header = _pb_bytes(1, blob_type.encode("utf-8")) + _pb_varint(3, len(blob))
    return struct.pack(">I", len(header)) + header + blob


def generate_sample_pbf(out_path: Path) -> None:
    header_block = _pb_bytes(4, b"OsmSchema-V0.6") + _pb_bytes(4, b"DenseNodes")
    pbf_data = bytearray(_wrap_blob("OSMHeader", header_block))

    strings = [b"", b"building", b"yes", b"highway", b"residential"]
    stringtable = b"".join(_pb_bytes(1, s) for s in strings)

    # 4 inside [48.854, 48.859] x [2.349, 2.356], 2 outside at (49.1, 3.1)
    raw_nodes = [
        (1001, 48.8560, 2.3520),
        (1002, 48.8565, 2.3525),
        (1003, 48.8570, 2.3520),
        (1004, 48.8565, 2.3515),
        (2001, 49.1000, 3.1000),
        (2002, 49.1010, 3.1010),
    ]

    granularity = 100
    ids_packed, lats_packed, lons_packed, kv_packed = bytearray(), bytearray(), bytearray(), bytearray()
    prev_id = prev_lat = prev_lon = 0
    for nid, lat, lon in raw_nodes:
        ilat = round(lat * 1e9 / granularity)
        ilon = round(lon * 1e9 / granularity)
        ids_packed.extend(_encode_varint(_zigzag(nid - prev_id)))
        lats_packed.extend(_encode_varint(_zigzag(ilat - prev_lat)))
        lons_packed.extend(_encode_varint(_zigzag(ilon - prev_lon)))
        kv_packed.extend(_encode_varint(0))
        prev_id, prev_lat, prev_lon = nid, ilat, ilon

    dense_nodes = (
        _pb_bytes(1, bytes(ids_packed))
        + _pb_bytes(8, bytes(lats_packed))
        + _pb_bytes(9, bytes(lons_packed))
        + _pb_bytes(10, bytes(kv_packed))
    )

    def _way(wid: int, ki: int, vi: int, ref_list: list[int]) -> bytes:
        wrefs = bytearray()
        pr = 0
        for r in ref_list:
            wrefs.extend(_encode_varint(_zigzag(r - pr)))
            pr = r
        return _pb_varint(1, wid) + _pb_bytes(2, _encode_varint(ki)) + _pb_bytes(3, _encode_varint(vi)) + _pb_bytes(8, bytes(wrefs))

    group_nodes = _pb_bytes(2, dense_nodes)
    group_ways = _pb_bytes(3, _way(5001, 1, 2, [1001, 1002, 1003, 1004, 1001])) + _pb_bytes(3, _way(5002, 3, 4, [1001, 1003]))
    prim_block = _pb_bytes(1, stringtable) + _pb_bytes(2, group_nodes) + _pb_bytes(2, group_ways) + _pb_varint(17, granularity)
    pbf_data.extend(_wrap_blob("OSMData", prim_block))
    out_path.write_bytes(bytes(pbf_data))


def _png_chunk(chunk_type: bytes, data: bytes) -> bytes:
    crc = zlib.crc32(chunk_type + data) & 0xFFFFFFFF
    return struct.pack(">I", len(data)) + chunk_type + data + struct.pack(">I", crc)


def generate_terrarium_png(out_path: Path) -> None:
    width, height = 256, 256
    rows = bytearray()
    for y in range(height):
        rows.append(0)
        for x in range(width):
            h = 10.0 + (x + y) * 0.1
            val = h + 32768.0
            r = int(val // 256.0) & 0xFF
            g = int(val % 256.0) & 0xFF
            b = int((val - int(val)) * 256.0) & 0xFF
            rows.extend((r, g, b))

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    idat = zlib.compress(bytes(rows))
    png = b"\x89PNG\r\n\x1a\n" + _png_chunk(b"IHDR", ihdr) + _png_chunk(b"IDAT", idat) + _png_chunk(b"IEND", b"")
    out_path.write_bytes(png)


def generate_overpass_json(out_path: Path) -> None:
    elements = []
    # 6 building rectangles in ENU-scale around (48.8566, 2.3522) (~15-30m footprints)
    building_specs = [
        (101, 48.85620, 2.35160, 0.00018, 0.00024, {"building": "apartments", "building:levels": "5", "roof:shape": "flat", "building:colour": "#c4b9a8", "building:material": "plaster", "shop": "bakery", "opening_hours": "Mo-Sa 07:00-20:00"}),
        (102, 48.85620, 2.35205, 0.00018, 0.00022, {"building": "commercial", "building:levels": "3", "roof:shape": "gabled", "building:colour": "#b37b67", "building:material": "brick", "amenity": "cafe", "opening_hours": "Mo-Su 08:00-22:00"}),
        (103, 48.85620, 2.35255, 0.00018, 0.00024, {"building": "residential", "building:levels": "4", "roof:shape": "hipped", "building:colour": "#9ea6ad", "building:material": "concrete"}),
        (104, 48.85690, 2.35160, 0.00020, 0.00024, {"building": "retail", "building:levels": "2", "roof:shape": "flat", "building:colour": "#b8afa2", "building:material": "concrete", "shop": "supermarket", "opening_hours": "Mo-Su 07:30-22:30"}),
        (105, 48.85690, 2.35205, 0.00020, 0.00022, {"building": "office", "building:levels": "6", "roof:shape": "flat", "building:colour": "#7d848b", "building:material": "concrete"}),
        (106, 48.85690, 2.35255, 0.00016, 0.00022, {"building": "house", "building:levels": "2", "roof:shape": "gabled", "building:colour": "#c7c4bc", "building:material": "plaster"}),
    ]
    nid = 1
    for wid, lat0, lon0, dlat, dlon, tags in building_specs:
        pts = [(lat0, lon0), (lat0, lon0 + dlon), (lat0 + dlat, lon0 + dlon), (lat0 + dlat, lon0)]
        nids = []
        for la, lo in pts:
            elements.append({"type": "node", "id": nid, "lat": round(la, 6), "lon": round(lo, 6)})
            nids.append(nid)
            nid += 1
        nids.append(nids[0])
        elements.append({"type": "way", "id": wid, "nodes": nids, "tags": tags})

    # Roads
    road_specs = [
        (201, [(48.85660, 2.35120), (48.85660, 2.35215), (48.85660, 2.35320)], {"highway": "primary", "lanes": "2", "oneway": "yes", "maxspeed": "50"}),
        (202, [(48.85660, 2.35215), (48.85580, 2.35215), (48.85740, 2.35215)], {"highway": "residential", "lanes": "2", "maxspeed": "30"}),
        (203, [(48.85660, 2.35320), (48.85720, 2.35320)], {"highway": "footway"}),
    ]
    for wid, pts, tags in road_specs:
        nids = []
        for la, lo in pts:
            elements.append({"type": "node", "id": nid, "lat": round(la, 6), "lon": round(lo, 6)})
            nids.append(nid)
            nid += 1
        elements.append({"type": "way", "id": wid, "nodes": nids, "tags": tags})

    # Park landuse
    park_pts = [(48.85570, 2.35245), (48.85570, 2.35310), (48.85605, 2.35310), (48.85605, 2.35245)]
    park_nids = []
    for la, lo in park_pts:
        elements.append({"type": "node", "id": nid, "lat": round(la, 6), "lon": round(lo, 6)})
        park_nids.append(nid)
        nid += 1
    park_nids.append(park_nids[0])
    elements.append({"type": "way", "id": 301, "nodes": park_nids, "tags": {"landuse": "park", "name": "Square Sample"}})

    # POIs
    elements.append({"type": "node", "id": 401, "lat": 48.85655, "lon": 2.35220, "tags": {"amenity": "pharmacy", "name": "Pharmacie Centrale", "opening_hours": "24/7"}})
    elements.append({"type": "node", "id": 402, "lat": 48.85662, "lon": 2.35280, "tags": {"public_transport": "platform", "name": "Hotel de Ville"}})

    out_path.write_text(json.dumps({"version": 0.6, "elements": elements}, indent=2), encoding="utf-8")


def generate_open_meteo_json(out_path: Path) -> None:
    times = [f"2026-04-12T{h:02d}:00" for h in range(24)]
    wmo_codes = [0] * 8 + [45] * 4 + [63] * 6 + [0] * 6
    temps = [11.0 + (h if h < 14 else 28 - h) * 0.6 for h in range(24)]
    rain = [3.4 if c == 63 else 0.0 for c in wmo_codes]
    precip = [0.0 if c == 0 else (0.1 if c == 45 else 3.4) for c in wmo_codes]
    vis = [24000.0 if c == 0 else (350.0 if c == 45 else 4500.0) for c in wmo_codes]
    payload = {
        "latitude": 48.8566,
        "longitude": 2.3522,
        "hourly": {
            "time": times,
            "temperature_2m": temps,
            "precipitation": precip,
            "rain": rain,
            "snowfall": [0.0] * 24,
            "weather_code": wmo_codes,
            "cloud_cover": [10 if c == 0 else 85 for c in wmo_codes],
            "visibility": vis,
            "wind_speed_10m": [12.0] * 24,
            "wind_direction_10m": [210.0] * 24,
        },
    }
    out_path.write_text(json.dumps(payload, indent=2), encoding="utf-8")


def main() -> None:
    root = Path(__file__).resolve().parents[2]
    fixtures_dir = root / "tests" / "fixtures"
    fixtures_dir.mkdir(parents=True, exist_ok=True)
    generate_sample_pbf(fixtures_dir / "sample_micro.osm.pbf")
    generate_terrarium_png(fixtures_dir / "terrarium_15_tile.png")
    generate_overpass_json(fixtures_dir / "overpass_sample.json")
    generate_open_meteo_json(fixtures_dir / "open_meteo_sample.json")
    print("Generated offline CI fixtures in", fixtures_dir)


if __name__ == "__main__":
    main()
