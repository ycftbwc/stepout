# StepOut — System Architecture & Performance Budget

> *Placeholder project name: **StepOut** (`stepout`). If another repository slug is chosen during Step 1 sign-off, update `stepout` references across docs and packaging scripts before Step 3.*

**Engine & Toolchain Baseline (Pinned, CI-Only):**
- **Engine:** Godot `4.7.2-stable` (`gl_compatibility` / `--rendering-driver opengl3`, built-in `JoltPhysics3D`)
- **Language:** Pure **typed GDScript** only (zero Rust/GDExtension, zero native addons, zero SQLite addons)
- **Test Framework:** `gdUnit4 v6.2.3` (`godot-gdunit-labs/gdUnit4`)
- **Procedural Assets:** Headless Blender `5.2.4` LTS (`--background --python`)
- **Packaging:** Linux `x86_64` `.tar.xz` & AppImage (`appimagetool v1.9.1`, `--appimage-extract`), native X11/Wayland, Mesa OpenGL3, zero root, XDG-compliant
- **Target Hardware:** Intel Pentium Silver N5000 (4C/4T, no HT, <= 2.7 GHz), Intel UHD Graphics 605 (integrated UMA), 4 GB total RAM, Linux Mesa

---

## 1. High-Level System Architecture

```mermaid
flowchart TB
    subgraph XDG["Linux XDG Storage - Zero Root"]
        CFG["Config Dir: settings.cfg, home_location.json 0600"]
        DAT["Data Dir: saves, trips, mods, local osm.pbf and GTFS zip"]
        CAC["Cache Dir: raw_osm, raw_dem, raw_gtfs, raw_weather, 512MB LRU gchk"]
    end

    subgraph T1["Worker Thread 1 - IO and Streaming Parse"]
        HTTP["RateLimitedHttp - Overpass, Nominatim, Terrarium, Open-Meteo, GTFS, Nager"]
        PBF["OsmPbfStreamParser - Time-Sliced, Spatial BBox Culled"]
        CACHEIO["ChunkCache gchk v1 - Atomic Write and CRC32"]
    end

    subgraph T2["Worker Thread 2 - Procedural Build"]
        TER["Terrain and Road Builder"]
        BLD["Modular OSM Facade and Roof Builder"]
        IMP["Ring 1 Impostor and MultiMesh Baker"]
    end

    subgraph MAIN["Main Thread - Max 4.0 ms/frame Commit Slicer"]
        STREAM["ChunkStreamer and Floating Origin - 200m Chunks"]
        SIM["Go Outside Sim Engine - AstroSolver, Weather, Crowd, GTFS, TripReport"]
        SYS["Systemic Sandbox - WorldTags, WorldVerbs, FeatureRegistry"]
        PHYS["JoltPhysics3D - 30Hz Low/Med, 80m Active, Primitives Only"]
        REND["OpenGL3 Compatibility Renderer - 6 Shared Materials, 1024px Atlases, 3D LUT"]
        AQM["AdaptiveQuality Manager and F3 Perf Overlay"]
    end

    XDG <--> T1
    T1 -->|"Raw Packed*Array ChunkData"| T2
    T2 -->|"Mesh, MultiMesh, Collider Buffers"| STREAM
    STREAM --> PHYS
    STREAM --> REND
    SIM <--> SYS
    SIM --> STREAM
    SIM --> REND
    AQM -.->|"Shedding and Render Scale"| REND
    AQM -.->|"Entity Caps and Feature Flags"| SYS
```

### Repository Layout (`res://`)
- `res://src/core/` — `XdgPaths`, `GeoProjection`, `EventBus`, `FeatureRegistry`, `WorldTags`, `WorldVerbs`, `InteractionSystem`, `AdaptiveQuality`, `PerfOverlay`
- `res://src/data_clients/` — `RateLimitedHttp`, `OverpassClient`, `OsmPbfStreamParser`, `NominatimClient`, `TerrariumDemClient`, `OpenMeteoClient`, `GtfsClient`, `HolidayClient`, `CityDataClient`, `OpeningHoursParser`, `ChunkCache`
- `res://src/world_gen/` — `ChunkStreamer`, terrain, modular buildings, road/sidewalk mesh & graph, impostor baker, prop scatter, 1-slot interior streamer
- `res://src/simulation/` — "What If I Went Outside" controller, `AstroSolver`, weather, crowd/traffic/risk estimator, GTFS runner, `TripReport`, SoA entity records
- `res://src/rendering/` — Compatibility `opengl3` shaders, `LutLoader`, sky/fog, wet roads, blob shadows, fake headlight cones
- `res://src/ai/` — Traffic graph AI, sidewalk pedestrians, transit drivers, optional Crime Sandbox wanted/police AI
- `res://src/gameplay/` — Player controller, raycast vehicle controller, verb handlers, tiered feature modules
- `res://src/ui/` — Home setup, Go Outside wizard, phone, `256×256` minimap, HUD, trip report, feature-flag settings, `F3` overlay
- `res://src/missions/` — POI-generated missions & challenges
- `res://assets/` (`atlases/`, `meshes/cc0/`, `meshes/generated/`, `audio/`, `luts/`, `data/`)
- `res://scenes/` (`main.tscn`, `ci_smoke.tscn`, prefabs)
- `res://tests/` (`unit/`, `integration/`, `fixtures/` — small deterministic offline fixtures only)
- `tools/blender/`, `tools/assets/`, `tools/ci/`, `packaging/linux/`
- Root docs: `README.md`, `ARCHITECTURE.md`, `STYLE_GUIDE.md`, `ASSETS.md`, `PROGRESS.md`

---

## 2. World Coordinate System, Floating Origin & Chunk Rings

### 2.1 Local Tangent-Plane ENU Projection (`GeoProjection.gd`)
- **Runtime World Space:** Right-handed Y-up meters (`1.0 unit = 1.0 real meter`), zero Web Mercator scale distortion: `+X` = East, `+Y` = Up (relative to `anchor_elev_m`), `-Z` = North.
- **Region Anchor (`anchor_lat`, `anchor_lon`):** Snapped to a deterministic `0.25° × 0.25°` WGS84 grid (~27.8 km N-S) so nearby neighborhoods share compiled `.gchk` caches while flat-tangent horizontal error remains `< 0.01%`.
- **Floating-Origin Rebasing:** Whenever player local coordinates satisfy `abs(x) >= 2000.0` or `abs(z) >= 2000.0`, shift `WorldRoot` and active entities by an exact integer multiple of `CHUNK_SIZE_M` (`200.0 m`) and update `origin_chunk_offset: Vector2i` (plus global shader uniform `u_origin_offset_m`). Guarantees `< 0.15 mm` `float32` precision for `JoltPhysics3D` and OpenGL3 shaders without rebuilding chunk meshes or changing chunk IDs.
- **Raw External Tile Indexing:** Raw Overpass bboxes (`z=14`) and AWS Terrarium PNGs (`z=15`) use standard WGS84 Slippy tile keys `(z, tx, ty)` independent of Region Anchor.

### 2.2 Chunk Grid & Streaming Rings (`CHUNK_SIZE_M := 200.0`)
- **Ring 0 — Active Ring (`3×3` = 9 chunks, `600m × 600m`):** Full geometry (`LOD0 < 60m`, `LOD1 60–200m`), `MultiMeshInstance3D` for trees/lamps/signs/parked cars/crowds, `JoltPhysics3D` primitive colliders active within `80m` of player.
- **Ring 1 — Impostor Ring (`5×5` minus `3×3` = up to 16 chunks, `200m–500m`):** Single merged low-poly impostor `MeshInstance3D` per chunk (coarse terrain + simplified building prisms); zero colliders, zero props. Dynamically pruned by `AdaptiveQuality` on Low preset.
- **Ring 2 — Simulation-Only Horizon (`7×7` / active trip corridor):** Zero nodes, zero meshes, zero physics bodies. Traffic, pedestrians, and GTFS transit run solely as packed struct-of-arrays (`Packed*Array`) simulation records.
- **Chunk Lifecycle FSM:**
  `UNLOADED -> QUEUED -> PARSING (Thread 1) -> BUILDING (Thread 2) -> COMMITTING (Main <= 4ms) -> ACTIVE (Ring 0) <-> IMPOSTOR (Ring 1) -> UNLOADING -> UNLOADED`
- **Strict Unload Policy:** Remove `PhysicsServer3D` RIDs first, return pooled entities to pools, drop `Mesh`/`MultiMesh` refs, free chunk root. Enforced in CI via `gdUnit4` orphan-node detection (exit code `101` = CI failure).

---

## 3. Threading, Time-Slicing & Memory-Safe GDScript Rules

- **Worker Cap:** Strictly **at most 2 background threads**:
  - **`Thread 1 (IO/Parse)`:** Disk `.gchk` reads/writes, `RateLimitedHttp`, streaming `.osm.pbf` / Overpass JSON / GTFS ZIP / Terrarium PNG decoding.
  - **`Thread 2 (Build)`:** Procedural terrain, modular building geometry, road/nav graphs, LOD/impostor baking, and `MultiMesh` transform buffers into raw `Packed*Array`s. Zero `Node` or `RenderingServer` calls on workers.
- **Main-Thread Commit Slicer:** Strict **`<= 4.0 ms/frame`** cumulative budget (measured via `Time.get_ticks_usec()`) to upload `ArrayMesh` surfaces, fill `MultiMesh` buffers, register `PhysicsServer3D` primitive shapes, and step incremental simulation.
- **Zero Per-Frame Allocations:** Pre-allocated `VehiclePool`, `PedPool`, `PropPool`, and `EffectPoolManager` using `PackedInt32Array` free-lists; typed GDScript (`class_name`, explicit static types) and `Packed*Array` SoA storage instead of per-entity `Dictionary`/`Object` graphs.

---

## 4. Per-System N5000 Memory & Frame-Time Budget Table

On Intel Pentium Silver N5000 + Intel UHD Graphics 605, GPU memory is carved from the 4 GB system RAM (UMA). Both **Process RSS** and **Shared VRAM** are budgeted explicitly so **Combined UMA** never exceeds `1300 MB`, preserving headroom for Linux + Mesa.

- **Hard Ceilings (Never Exceed):** Combined UMA `<= 1300.0 MB` (Process RSS `< 1300 MB`), Shared VRAM `<= 400.0 MB`, Frame Time `<= 33.3 ms` (30 fps at 720p Low; absolute floor `<= 41.6 ms` / 24 fps).
- **Low Preset Steady-State Targets:** Process RSS `<= 800.0 MB`, Shared VRAM `<= 240.0 MB`, Combined UMA `<= 1040.0 MB`, Frame Time `<= 28.0 ms`.

| System / Subsystem | Process RSS (MB) | Shared VRAM (MB) | Main-Thread CPU (ms/frame) | Worker Thread | Notes & Hard Limits (720p Low Preset) |
|---|---:|---:|---:|---|---|
| **Godot 4.7 + OpenGL3 Mesa + Jolt Baseline** | 180.0 | 35.0 | 2.0 | — | 720p backbuffer, Compatibility GL context, core singletons |
| **Terrain & Buildings (Ring 0 `3×3` + Ring 1 `16` Impostors)** | 140.0 | 60.0 | 3.5 | `Thread 2` | `ArrayMesh` static chunks; LOD0 `< 60m`, LOD1 `60–200m`, 1 impostor/chunk |
| **MultiMesh Props & Crowds** | 42.0 | 18.0 | 1.5 | `Thread 2` | Batched `MultiMeshInstance3D` (trees, lamps, signs, parked cars) |
| **Shared Atlases, Shaders & LUT** | 24.0 | 60.0 | 0.5 | — | `<= 1024×1024` BC1/BC3 atlases (~6.3 MB core + mipmaps/staging/shaders) |
| **JoltPhysics3D (`30 Hz` Fixed, `80m` Active)** | 38.0 | 0.0 | 3.2 | — | Primitives/convex only; **0** building trimeshes; sleeping bodies |
| **Vehicles & Characters (Pooled Active)** | 72.0 | 34.0 | 3.8 | — | Low caps: `12` traffic, `15` peds, `2` police + player; shared skeletons |
| **Data/Chunk Cache & Worker Buffers** | 105.0 | 0.0 | 0.8 | `Thread 1+2` | In-memory `.gchk` LRU + PBF/GTFS scratch; commit slice `<= 4.0 ms` peak |
| **Simulation & AI (Ring 2 + Go Outside)** | 34.0 | 0.0 | 2.5 | — | `Packed*Array` SoA records, `AstroSolver`, GTFS runner, road/ped graph AI |
| **UI, Minimap, Phone & Debug Overlay** | 38.0 | 15.0 | 1.5 | — | `256×256` minimap texture updated on chunk/heading delta only |
| **Active Interior Slot (Max 1 Streamed)** | 28.0 | 10.0 | 0.5 | `Thread 2` | Strictly `<= 1` procedural interior resident; freed immediately on exit |
| **Active Low-Preset Subtotal** | **701.0** | **232.0** | **19.8** | **<= 2 Threads** | **Combined UMA: `933.0 MB`** (+ `~8.0 ms` Mesa/UHD 605 raster = **`27.8 ms`**) |
| **Headroom to Low Steady Target** | `99.0` | `8.0` | `0.2` (to 28ms) | — | Low steady targets: `800 MB` RSS, `240 MB` VRAM, `1040 MB` UMA |
| **Headroom to Hard Ceiling** | *(Combined UMA: `367.0 MB`)* | `168.0` | `5.5` (to 33.3ms) | — | Absorbs transient `<= 4.0 ms` chunk commits & Mesa driver spikes |
| **Hard Ceiling (Never Exceed)** | **<= 1300.0 (Combined UMA)** | **<= 400.0** | **<= 33.3 ms (30 fps)** | **<= 2 Threads** | Degrade quality via `AdaptiveQuality` before dropping below 24 fps |

---

## 5. External Data Sources, Streaming Parsers & `.gchk` Binary Cache

### 5.1 External Data Sources Table

All HTTP clients share `RateLimitedHttp.gd` on `Thread 1` with descriptive `User-Agent: StepOut/0.1 (Linux; +https://github.com/ycftbwc/stepout)`, `Accept-Encoding: gzip`, exponential backoff, and strict offline short-circuiting. Home address/coordinates are stored **only** in `$XDG_CONFIG_HOME/stepout/home_location.json` (`0600`) and never logged or included in telemetry/perf reports.

| Source | Endpoint | Auth | Rate Limit & Retry | License | Required Attribution String | Offline / Sparse / Ocean Fallback |
|---|---|---|---|---|---|---|
| **OSM Overpass** | `https://overpass-api.de/api/interpreter` (POST, `z=14` tile-snapped) | None (`User-Agent` req.) | Max 1 concurrent, `>= 2.0s` spacing; `30s`+jitter backoff on `429`/`504` | **ODbL 1.0** | `"© OpenStreetMap contributors"` (`openstreetmap.org/copyright`) | Cached `raw_osm/` -> local `.osm.pbf` -> procedural land-use filler -> ocean plane |
| **Geofabrik `.osm.pbf`** | User local file in `$XDG_DATA_HOME/stepout/` | None | Local streaming disk I/O | **ODbL 1.0** | `"© OpenStreetMap contributors"` | Overpass API -> procedural land-use filler |
| **Nominatim** | `https://nominatim.openstreetmap.org/search`, `/reverse` | None (`User-Agent` req.) | Strict token bucket **`<= 1.0 req/sec`** (`1100 ms` min gap); backoff `10s+` on `403`/`429` | **ODbL 1.0** | `"© OpenStreetMap contributors"` | Manual `lat, lon` entry; reverse lookup skipped offline |
| **AWS Terrarium DEM** | `https://elevation-tiles-prod.s3.amazonaws.com/terrarium/15/{x}/{y}.png` | None | Permanent local cache (`raw_dem/`) | Public / SRTM-derived | `"Elevation tiles: Mapzen / AWS Open Data (SRTM, USGS, et al.)"` | Cached PNG -> flat `0.0 m` ground/ocean plane |
| **Open-Meteo** | `https://api.open-meteo.com/v1/forecast` & `https://archive-api.open-meteo.com/v1/archive` | None (non-commercial) | Client cap `<= 10 req/min` (limit `< 600/min`, `< 10k/day`); cached per `0.1°`/date | **CC-BY 4.0** | `"Weather data by Open-Meteo.com (CC BY 4.0)"` | Cached weather -> latitude/season clear default + clear UI notice |
| **Mobility Database & GTFS** | `https://files.mobilitydatabase.org/feeds_v2.csv` + agency `.zip` | None | 7-day catalog cache; local `.zip` override in `$XDG_DATA_HOME/stepout/gtfs/` | Agency-specific (CC0/ODbL/etc.) | `"Transit schedules via Mobility Database & local transit agencies"` | Cached `.zip` -> user `.zip` -> synthetic bus headway on primary roads ("Estimated Transit") |
| **Nager.Date** | `https://date.nager.at/api/v3/PublicHolidays/{Year}/{CountryCode}` | None | 30-day cache per `(CountryCode, Year)` | **MIT** | `"Public holiday data via Nager.Date (MIT)"` | Cached JSON -> weekend-only holiday heuristic |
| **Open City Data (Optional)** | City-specific Socrata/CKAN adapters | Optional/None | Adapter-specific | Public Domain / OGL | Per-city dataset credit | Neutral baseline rates (`1.0x`) + UI notice |

### 5.2 Key Pure-GDScript Parsers
- **`OsmPbfStreamParser.gd`:** Time/byte-sliced state machine (`READ_BLOB_HEADER_LEN -> READ_BLOB_HEADER -> READ_BLOB_BODY -> DECODE_PRIMITIVE_BLOCK`) decoding `DenseNodes` (delta + zigzag varints) and `Ways`/`Relations` with **pre-allocation spatial bbox culling** so regional `.osm.pbf` files never spike RAM.
  - *Implementation Verification Note:* `PackedByteArray.decompress(..., FileAccess.COMPRESSION_DEFLATE)` RFC 1950 zlib framing vs. raw-deflate behavior for `.osm.pbf` `Blob.zlib_data` **must be verified against `res://tests/fixtures/sample_micro.osm.pbf` in Phase 1 CI `gdUnit4`**, with a 2-byte zlib header + 4-byte Adler-32 trailer strip fallback if Godot's `COMPRESSION_DEFLATE` expects raw deflate.
- **`TerrariumDemClient.gd`:** Decodes `z=15` RGB8 PNG bytes directly via `height_m = (r*256.0 + g + b/256.0) - 32768.0` and bilinearly samples a `33×33` heightgrid (`6.25m` spacing) per `200m` chunk.
- **`GtfsClient.gd`:** Uses built-in `ZIPReader` to stream-parse `agency/stops/routes/calendar/calendar_dates/trips/stop_times/shapes.txt`, culling stops/trips to the region bbox and active `service_id`.
- **`OpeningHoursParser.gd`:** Pure-GDScript OSM `opening_hours` evaluator supporting `24/7`, day ranges/lists, `PH` (from Nager.Date), `off`/`closed`, and overnight spans (`22:00-02:00`), returning `OPEN / CLOSING_SOON / CLOSED / UNKNOWN`.

### 5.3 `.gchk` v1 Binary Chunk Cache (`ChunkCache.gd`)
Stored at `$XDG_CACHE_HOME/stepout/chunks/<region_id>/<cx>_<cz>.gchk`:
- **64-Byte Little-Endian Header:** `magic="GCHK"`, `version=1`, `flags` (has_dem/has_osm/procedural_filler), `anchor_lat: float64`, `anchor_lon: float64`, `cx: int32`, `cz: int32`, `created_unix: uint64`, `payload_crc32: uint32`, `section_sizes: uint32[4]`.
- **4 `Packed*Array`-Aligned Payload Sections:** (0) `33×33` `float32` heightmap + min/max Y; (1) building footprints/levels/roof/material/color; (2) road graph nodes & edges (`road_class`, `lanes`, `speed_kph`, `oneway`, `width_m`); (3) POIs & transit stops with `opening_hours`.
- **Durability & Eviction:** Atomic write-to-`.tmp.<pid>` then rename; CRC32 validated on load (corrupt files deleted and rebuilt); LRU evictor caps total cache at **`512 MB`** (pruning to `448 MB` for hysteresis).

---

## 6. Compatibility (`opengl3`) Rendering & Shader Pipeline

- **Hard Rendering Locks (`project.godot`):** `rendering_method="gl_compatibility"`, `import_s3tc_bptc=true`, `msaa_3d=0` (Low/Med), zero Vulkan probes. Forbidden: SDFGI, VoxelGI, SSAO, SSR, SSIL, Volumetric Fog, `Decal` nodes (unsupported in `gl_compatibility`), and real-time `OmniLight3D`/`SpotLight3D` on Low/Med.
- **Preset Targets (Base `1280×720`):**

| Preset | Internal Scale | AA | Draw Dist / Fog | Sun Shadow | Draw Calls | Triangles | Target VRAM |
|---|---|---|---|---|---:|---:|---:|
| **Low** (N5000 Default) | `0.75–1.0` (Auto scales) | Off | `260 m` | Off (blob + VCol AO) | `<= 90` | `<= 85k` | `<= 240 MB` |
| **Medium** | `1.0` | FXAA | `400 m` | Off | `<= 120` | `<= 140k` | `<= 310 MB` |
| **High** | `1.0` | 2x MSAA | `550 m` | 1 Cascade (`1024²`, `60m`, `SHADOW_ORTHOGONAL`) | `<= 160` | `<= 220k` | `<= 380 MB` |

- **6 Shared Uber-Materials & `<= 1024×1024` BC1/BC3 Atlases (~6.3 MB Core VRAM):**
  1. `mat_building_uber` (`1024²` BC1 Albedo + `1024²` BC1 ORM/WindowEmissiveMask)
  2. `mat_road_terrain_uber` (`1024²` BC1 Albedo + `1024²` BC1 Rough/PuddleMask)
  3. `mat_props_foliage_uber` (`1024²` BC3 Albedo+Alpha, `alpha_scissor=0.5`)
  4. `mat_vehicle_uber` (`512²` BC1 Albedo + `512²` BC1 PaintMask; recolored via `INSTANCE_CUSTOM` fleet palette)
  5. `mat_character_uber` (`512²` BC1 Palette Atlas)
  6. `mat_fx_unlit` (`256²` BC3 Radial Blob Shadow, Headlight Cone, Weather FX)
- **Cheap Unifying Effects:**
  - **Baked VCol AO + Vertex-Stage Wear Noise:** `COLOR.rgb` = tint, `COLOR.a` = baked AO `[0.35..1.0]`; 3-tap sine-hash wear + ground grime computed in vertex shader using `u_origin_offset_m` (zero extra texture fetch).
  - **Procedural Sky + Horizon Fog:** Analytical 3-band sky driven by `AstroSolver` sun/moon elevation + Open-Meteo `cloud_cover`, matched to depth fog so Ring 1 impostors dissolve smoothly.
  - **Inline 3D Colour-Grading LUT:** `256×16` PNG sliced into `ImageTexture3D` (`16×16×16`, `16 KB` VRAM) bound to `WorldEnvironment.environment.adjustment_color_correction` (zero extra fullscreen pass; verified in Godot `4.7.2-stable` `gl_compatibility` during Step 3 / Phase 1 `xvfb` smoke test).
  - **Wet Roads:** `u_wetness` darkens asphalt up to 35% and modulates roughness/specular via puddle mask (4 ALU ops, zero reflections).
  - **Emissive Night Windows:** Per-window UV cell hash gated by `u_night_factor`, `u_power_cut`, and `opening_hours` `open_ratio` so open shops glow at dusk.
  - **Blob Shadows & Fake Headlight Cones:** Two pooled `MultiMeshInstance3D` draw calls (`blend_mul` ground quads at `+0.04m` Y, `blend_add` grazing-faded cones).

---

## 7. Physics (`JoltPhysics3D`), Simulation Engine & Adaptive Quality

### 7.1 `JoltPhysics3D` Design (Reconciled Tick Rate & Godot 4.7 Mitigations)
- **Fixed Physics Tick Rate (Reconciled):** **`30 Hz`** (`physics_ticks_per_second = 30`, `max_physics_steps_per_frame = 2`) on **Low and Medium presets** to hold Jolt `<= 3.2 ms/frame` and avoid executing 2 physics ticks every `33.3 ms` render frame on N5000. Optional **`60 Hz`** on **High preset**.
- **Shape & Radius Rules:** `HeightMapShape3D` (`33×33` per chunk) for terrain, `BoxShape3D`/`ConvexPolygonShape3D` for buildings (**never** building trimeshes), `BoxShape3D` road decks overlapped by `0.02 m` to prevent Jolt seam snags; active within `80m`, sleeping bodies, pure kinematic spline fallback beyond `80m`.
- **Godot 4.7 Built-in Jolt Mitigations:**
  1. *Unsupported joint soft-limits:* Vehicles use a **4-wheel raycast spring-damper controller** with clamped 2-substep analytical spring integration inside `_physics_process` (stable at `30 Hz` without `Generic6DOFJoint3D` soft-limits).
  2. *Single-body joint inversion:* Always bind `node_a` to parent/static anchor and `node_b` to child dynamic body.
  3. *Raycast `face_index` RAM overhead:* Keep `enable_ray_cast_face_index = false`; detect road/grass/water surfaces via collider `collision_layer` bits + chunk surface grid lookup.

### 7.2 "What If I Went Outside" Simulation Engine
- **`AstroSolver.gd`:** Local NOAA/Meeus solar & lunar position, twilight, and moon phase (`< 0.1°` accuracy, zero network).
- **Seeded Determinism:** `sim_seed = hash([region_id, int(target_unix_utc / 900), scenario_flags, route_hash])` so replaying "yesterday 6pm" is reproducible.
- **Data-Driven Crowd/Traffic/Risk Model (`res://assets/data/sim_curves.json`):** Tunable curves combining hour, weekday, holiday (Nager.Date), OSM landuse/road class, open POIs, Open-Meteo weather, and optional city risk multiplier—explicitly labeled in UI/reports as an **estimate**.
- **GTFS Transit Runner & Time Modes:** Real timetables interpolated along `shapes.txt` across Ring 0–2; supports `1:1`, accelerated up to `30x`, and **headless fast-forward route reports** (`< 200 ms`).
- **End-of-Trip Report & Disclaimer:** Distance, time, weather, POIs passed (open/closed), transit caught/missed, estimated crowds, simulated incidents, plus mandatory disclaimer that this is a data-driven simulation, not a record or prediction of real events.
- **Crime Sandbox Toggle:** Default `OFF` (`requires_crime_sandbox = true` modules stay unloaded: `0 MB` RSS, `0.0 ms` CPU).

### 7.3 Adaptive Quality Manager & `F3` Copy-Report
- **Hysteresis Loop (`Auto` mode):** Step down if `ema_frame_ms > 31.0 ms` for `2.0 s` (or `p95 > 36.0 ms` for `1.0 s`, or `UMA > 1180 MB`), cooldown `4.0 s`; step up if `ema_frame_ms < 22.0 ms` for `10.0 s` and `UMA < 1000 MB`, cooldown `15.0 s`.
- **Shedding Priority (`100 -> 0`):** `100` High sun shadow/wet specular -> `90` wildlife/distant crowd impostors -> `80` Ring 1 impostor horizon + fog pull-in -> `70` AI headlight cones & prop radius -> `60` weather particles -> `50` halve active AI caps (`12/15 -> 6/8`) -> `40` render scale (`1.0 -> 0.85 -> 0.75`) -> `10` visual GTFS buses (keep sim records) -> **`0` Never Shed** (player movement, active vehicle physics, Ring 0 terrain/roads, collisions).
- **`F3` Debug Overlay "Copy Report":** Copies a privacy-safe plain-text report (build SHA, GL/CPU strings, preset/scale, FPS p50/p95/1%-low, draw calls, tris, RSS/VRAM, per-system ms; **never** home address or coordinates) so real N5000 performance can be confirmed by the user, since CI `llvmpipe` is only a CPU-rasterizer proxy.

---

## 8. Systemic Sandbox: Tag/Verb Matrix, Feature Registry & Cost Table

- **Tags (`WorldTags.gd`):** 64-bit bitmask (`FLAMMABLE`, `BREAKABLE`, `ENTERABLE`, `OWNABLE`, `DRIVABLE`, `SELLABLE`, `EDIBLE`, `CARRYABLE`, `LOCKABLE`, `RIDEABLE`, `TALKABLE`, `HIDEABLE`) + optional mod `StringName` tags.
- **Verbs (`WorldVerbs.gd`):** `USE, ENTER, TAKE, BREAK, BURN, BUY, SELL, HIDE, DRIVE, RIDE, REPAIR, PAINT, TALK, FOLLOW, TRADE`, dispatched via data-driven `res://assets/data/interactions/*.json` through `InteractionSystem.execute(...)`.
- **Global Heavy-Effect Caps (`EffectPoolManager.gd`, Low / Med / High):** Fires `4 / 8 / 16`, Explosions `1 / 2 / 4`, Ragdolls `2 / 5 / 10`, Particle Systems `8 / 16 / 32`.
- **Entity Caps (Low / Med / High):** Traffic cars `12 / 32 / 60`, Pedestrians `15 / 40 / 80`, Police cars `2 / 4 / 8`.

### Feature Registry Cost Table (Skeleton — Updated from CI & N5000 Measurements)

| Feature ID | Tier | Shed Priority | Crime Only | Est. RSS (MB) | Est. VRAM (MB) | Est. CPU (ms) | Measured (CI / N5000) |
|---|---:|---:|---|---:|---:|---:|---|
| `core_movement` | 0 | 0 | No | 12.0 | 4.0 | 0.8 | CI `359364f`: `4.84m`/25f walk, `0` orphans; N5000 TBD |
| `chunk_streaming` | 0 | 0 | No | 140.0 | 60.0 | 3.5 | CI `359364f`: 9+16 chunks, `26` draws, `13,040` tris, `26.6 MB` VRAM, `298.1 MB` AppImage RSS; N5000 TBD |
| `go_outside_sim` | 0 | 10 | No | 18.0 | 0.0 | 1.2 | *TBD Phase 1* |
| `vehicle_driving` | 1 | 0 | No | 35.0 | 18.0 | 2.0 | *TBD Phase 2* |
| `props_interaction` | 1 | 70 | No | 16.0 | 8.0 | 0.6 | *TBD Phase 2* |
| `traffic_ped_ai` | 1 | 50 | No | 28.0 | 16.0 | 1.8 | *TBD Phase 3* |
| `gtfs_transit` | 2 | 10 | No | 22.0 | 6.0 | 0.6 | *TBD Phase 3* |
| `interior_streaming` | 2 | 30 | No | 28.0 | 10.0 | 0.5 | *TBD Phase 3* |
| `jobs_economy` | 3 | 60 | No | 14.0 | 2.0 | 0.4 | *TBD Phase 4* |
| `wanted_police_combat` | 4 | 40 | Yes | 24.0 | 8.0 | 1.5 | *TBD Phase 5* |
| `living_world_audio` | 5 | 90 | No | 26.0 | 4.0 | 0.9 | *TBD Phase 6* |
| `meta_replay_mods` | 6 | 80 | No | 10.0 | 0.0 | 0.2 | *TBD Phase 6* |

---

## 9. Top-6 Technical Risk Audit & Mitigations

| # | Risk & Severity | Trigger Metric | Architectural Mitigation | Hard Fallback |
|---|---|---|---|---|
| **1** | **N5000 / UHD 605 Fill-Rate & 4 GB Shared-UMA OOM** *(CRITICAL)* | N5000 frame time `> 33.3 ms` at 720p Low, Combined UMA `> 1180 MB`, or VRAM `> 340 MB` | Strict `gl_compatibility`, 6 shared uber-materials, `<= 1024px` BC1/BC3 atlases, 0 real lights/shadows on Low/Med, inline 3D LUT, `AdaptiveQuality` shedding + render scale (`1.0 -> 0.75`). | Lock Low to `0.67` render scale (`854×480`), disable Ring 1 impostors (`fog_end=180m`), cap active entities `8/10/1`. |
| **2** | **Pure-GDScript `.osm.pbf` Parsing & Ear-Clipping Spikes** *(HIGH)* | Main-thread spike `> 8.0 ms` or chunk build `> 2.5 s` | All PBF/DEM/ear-clipping on `Thread 1+2` with `Packed*Array` + pre-allocation bbox culling; main-thread commit sliced `<= 4.0 ms/frame`; `.gchk` cache eliminates repeat parsing. Verify `COMPRESSION_DEFLATE` zlib framing in Phase 1 CI. | Douglas-Peucker simplify footprints `> 24` verts (`0.5m` tol); OBB extrusion fallback for malformed multipolygons. |
| **3** | **`JoltPhysics3D` Vehicle, Joint & Raycast Quirks at `30 Hz`** *(HIGH)* | Vehicle suspension oscillation/tunneling at `30 Hz`, joint inversion, or surface-ID failure | Reconciled **`30 Hz`** fixed tick (`max_physics_steps_per_frame=2`) on Low/Med with **4-wheel raycast spring-damper** + clamped 2-substep analytical integration (no `Generic6DOFJoint3D` soft-limits); `0.02m` road slab overlap; `enable_ray_cast_face_index=false` (use collision layers + chunk grid). | Switch traffic `> 45m` from player to pure kinematic spline followers (zero Jolt bodies). |
| **4** | **`llvmpipe` CI Proxy Blind Spots vs. Real UHD 605** *(MEDIUM-HIGH)* | CI passes under `llvmpipe`, but real N5000 fails 30 fps due to GPU bandwidth/shader stalls | Treat `llvmpipe` frame times only as regression deltas; gate CI on hardware-invariant proxies (draw calls `<= 90/120`, tris `<= 85k/140k`, VRAM `<= 240 MB`, RSS `<= 1100 MB`, `0` orphan nodes). Use `F3` **"Copy Report"** for real N5000 confirmation after each phase. | Cut fragment ALU on Low (disable wet-road specular and foliage alpha-scissor). |
| **5** | **Noisy, Sparse, or Throttled Real-World Data (OSM/GTFS/DEM)** *(MEDIUM-HIGH)* | Missing heights, Overpass `429/504`, dead GTFS URLs, empty rural/ocean tiles | Deterministic fallbacks: landuse height defaults, procedural landuse filler, synthetic bus headway on primary roads, `0m` flat DEM, offline `.gchk` cache + clear UI banner. CI uses frozen `res://tests/fixtures/`. | Local Geofabrik `.osm.pbf` + GTFS `.zip` drop-in under `$XDG_DATA_HOME/stepout/` for 100% offline play. |
| **6** | **Tier 1–6 Systemic Scope Bloat Breaking Core Budget** *(HIGH)* | Any Tier `N` feature pushes Low UMA `> 1200 MB` or frame time `> 30 ms` | Enforce Tag/Verb JSON data-driven design, `FeatureRegistry` cost tracking, strict Tier `N` -> `N+1` CI/budget gates, max 1 streamed interior, global heavy-effect caps. | Default heavy Tier 3–6 modules to `min_preset = 1` (Med+) and report measured costs to user before cutting or scaling down. |
