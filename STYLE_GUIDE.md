# StepOut — Visual Style Guide

> **Scope:** Authoritative visual specification for **StepOut** (`stepout`), targeting Godot `4.7.2-stable` (`gl_compatibility` / OpenGL3), Intel Pentium Silver N5000 + Intel UHD Graphics 605 (4 GB shared UMA), and headless Blender `5.2.4` LTS asset pipelines. Every procedural generator, shader, texture atlas, and CC0 asset MUST conform to this document. Never mix art styles.

---

## 1. Art Direction & Visual Identity

- **Core Aesthetic:** **Stylized-Realistic Soft-Flat / Low-Poly**, blending the crisp legibility of architectural maquettes with grounded European and North American street photography.
- **Where Realism Comes From:** Visual authenticity is achieved through **data fidelity and baked techniques**—exact OpenStreetMap building footprints, real road and sidewalk widths, accurate local sun/moon angles, weather-reactive surfaces, and real-time open/closed shop lighting—**never** through expensive real-time effects or noisy photorealistic bump maps.
- **Strict Prohibitions:**
  - **No hand-authored complex 3D models** and **no AI / text-to-3D generated meshes**.
  - **No photorealistic normal/displacement maps** or high-frequency grunge textures that shimmer at `720p` (or `540p` scaled Low).
  - **No style mixing:** Every CC0 asset and procedural mesh must pass the unified harmonization pipeline before entering `assets/`.
  - **Zero copyrighted third-party/Rockstar/GTA assets, names, liveries, or characters.**

---

## 2. Strict Color Palette & Saturation Rules

### 2.1 Saturation & Value Discipline
- **World Architecture & Roads (`S <= 38%`, `V: 22%–82%`):** All buildings, roads, sidewalks, terrain, and natural foliage stay in low-to-mid saturation so gameplay-critical elements read immediately at `720p`.
- **Interactive & Signal Accents (`S: 65%–85%`):** High saturation is reserved strictly for traffic lights, street signage, taxis, emergency vehicles, interactive markers, and UI highlights.
- **Contrast Floor (Hard Clamps in Albedo):**
  - Never use pure black `#000000` — minimum albedo value is **`#1C1E22`**.
  - Never use pure white `#FFFFFF` — maximum albedo value is **`#E8E6E1`**.

### 2.2 Master sRGB Hex Anchors

| Surface / Category | Anchor Swatches (sRGB Hex) | Saturation / Value Rule |
|---|---|---|
| **Dry Asphalt** | `#3A3D42` | `S <= 12%`, `V ~26%` |
| **Wet Asphalt (Shader-Darkened)** | `#24272B` | Up to 35% darker than dry via `u_wetness` |
| **Concrete Sidewalk & Curb** | `#9A9892`, `#87857F` | `S <= 10%`, `V ~55–60%` |
| **Building Facades — Plaster / Stucco** | `#C4B9A8`, `#C7C4BC`, `#B8AFA2` | `S <= 20%`, `V: 68–78%` |
| **Building Facades — Brick / Terracotta** | `#B37B67`, `#9E6D5B`, `#8C5F50` | `S <= 35%`, `V: 55–70%` |
| **Building Facades — Concrete / Slate** | `#9EA6AD`, `#7D848B`, `#686E75` | `S <= 15%`, `V: 42–68%` |
| **Building Facades — Timber** | `#8C7258`, `#755E49` | `S <= 35%`, `V: 46–55%` |
| **Foliage — Seasonal Muted** | Summer `#4F6D45`, Spring `#6A8455`, Autumn `#8E6B3E`, Winter `#6E786A` | `S <= 38%` (driven by local date/hemisphere) |
| **Accent Signals & Gameplay** | Traffic Red `#D93829`, Amber `#E69F24`, Signal Green `#2EA854`, Taxi `#E0B422`, Emergency Blue `#246BCE` | `S: 65%–85%`; high silhouette contrast |

### 2.3 Vehicle Fleet Color Distribution
Recolored dynamically via `mat_vehicle_uber` (`INSTANCE_CUSTOM` paint tint):
- **70%** muted real-world neutrals (off-white `#DEDCD7`, silver `#A8ADB2`, charcoal `#3C4045`, slate `#59616B`).
- **20%** muted automotive colors (deep navy `#2F4663`, burgundy `#6E3236`, forest `#334F3E`, muted steel blue `#557187`).
- **10%** high-visibility service liveries (taxi yellow, municipal/transit accents, emergency units).

---

## 3. Shading Model & Compatibility (`opengl3`) Lighting Rules

All rendering runs strictly on Godot's `gl_compatibility` (OpenGL3) backend. Forbidden features: SDFGI, VoxelGI, SSAO, SSR, SSIL, Volumetric Fog, Glow/Bloom (Low/Med), `Decal` nodes (unsupported in `gl_compatibility`), and real-time `OmniLight3D`/`SpotLight3D` on Low/Med.

### 3.1 Geometry Shading & Vertex Color Packing
- **Silhouette Shading:** Crisp soft-flat / beveled low-poly surfaces using **`45°` auto-smooth edge splits**. No high-frequency normal maps on Low/Medium presets.
- **Standardized Vertex Color Layout (Procedural Meshes + Blender Exports):**
  - `COLOR.rgb` = Linearized per-building or per-prop albedo tint (clamped to §2 saturation rules).
  - `COLOR.a` = Baked Ambient Occlusion in range **`[0.35, 1.0]`** (`0.35` in deep crevices/under eaves, `1.0` on exposed surfaces; never `0.0` to prevent crushed blacks).

### 3.2 Wear, Dirt & Grime Rules
- **Placement Discipline:** Wear and dirt occur **exclusively** in two places:
  1. **Ground Contact (`0.0 m – 0.8 m` height):** Subtle vertical grime gradient where buildings, curbs, and props meet the street.
  2. **Concavities:** Handled via baked `COLOR.a` AO.
- **Zero-Texture Vertex-Stage Wear Noise:** Computed in the **vertex shader** (zero extra texture fetch) using a 3-tap sine-hash anchored to `wpos + vec3(u_origin_offset_m.x, 0.0, u_origin_offset_m.y)` so floating-origin rebasing never causes wear patterns to pop. Fragment multiplies `albedo *= mix(1.0, 0.86, v_wear) * COLOR.a`. No random grunge decals or blotchy overlays.

### 3.3 Shared Uber-Materials (6 Total, `~6.3 MB` Core Atlas VRAM)

| Material ID | Atlas Resolution & Format | Purpose & Channel Packing |
|---|---|---|
| `mat_building_uber` | `1024×1024` BC1 Albedo + `1024×1024` BC1 ORM/Emissive | All modular OSM buildings & Ring 1 impostors (`R`=AO-detail, `G`=Roughness, `B`=WindowEmissiveMask) |
| `mat_road_terrain_uber` | `1024×1024` BC1 Albedo + `1024×1024` BC1 Rough/Puddle | 4×4 tile grid (asphalt, sidewalk, crosswalk, grass, dirt, gravel, water-edge); `B`=PuddleMask |
| `mat_props_foliage_uber` | `1024×1024` BC3 Albedo+Alpha (`alpha_scissor=0.5`) | Street props, trees, benches, lamps, signs, bus stops (`MultiMeshInstance3D`) |
| `mat_vehicle_uber` | `512×512` BC1 Albedo + `512×512` BC1 PaintMask | All CC0 vehicles (`R`=PrimaryPaintMask, `G`=Metallic, `B`=LightEmissiveMask) |
| `mat_character_uber` | `512×512` BC1 Palette Atlas | Player + all pedestrians (shared 24-bone rig, swatch UV offset) |
| `mat_fx_unlit` | `256×256` BC3 Radial/Cone Atlas | Blob shadows, fake headlight cones, rain streaks, minimal smoke |

### 3.4 Unifying Cheap Effects
- **Procedural Sky + Matched Horizon Fog:** 3-band analytical sky driven by `AstroSolver` sun/moon elevation and Open-Meteo `cloud_cover`/`visibility_m`. Depth fog (`u_fog_start` to `u_fog_end`) matches exact horizon color so Ring 1 impostors dissolve seamlessly without pop-in.
- **Single Inline `16×16×16` 3D Colour-Grading LUT:** Authored as an uncompressed `256×16` PNG (`res://assets/luts/stepout_neutral_v1.png`), sliced at startup into an `ImageTexture3D` (`16×16×16`, `16 KB` VRAM) bound to `WorldEnvironment.environment.adjustment_color_correction`. Executes inline inside Godot's tonemap/blit pass (zero extra fullscreen pass). Swappable for color-blindness accessibility and photo-mode filters.
- **Wet-Road Darkening & Sheen:** Driven by global `u_wetness` (`0..1`) and `tex_orm.b` puddle mask. Darkens asphalt albedo up to **35%** and drops roughness (`0.28` damp -> `0.08` puddle) with elevated specular (`0.75`) in 4 ALU ops—zero planar or SSR reflections.
- **Emissive Night Windows:** Per-window UV cell hash using `CUSTOM0.r` (`building_seed`) and `CUSTOM0.g` (`open_ratio` from OSM `opening_hours`), gated by `u_night_factor * (1.0 - u_power_cut)`. Open cafes/shops glow warmly (`#FFC77A`) at dusk/night; closed storefronts go dark; power-cut scenarios extinguish all windows and streetlamps.
- **Blob Shadows:** Single pooled `MultiMeshInstance3D` (`blend_mul`, `depth_draw_never`, `+0.04 m` Y terrain-aligned quads) beneath every active vehicle and pedestrian. Fades smoothly with height above ground via `INSTANCE_CUSTOM.a`.
- **Additive Fake Headlight Cones:** Single pooled `MultiMeshInstance3D` (`blend_add`, `depth_draw_never`) of low-poly 10-tri truncated cones with grazing-angle view fade (`pow(abs(dot(NORMAL, VIEW)), 1.5)`), active when `u_night_factor > 0.25` and `u_power_cut < 0.5`.
- **Sun Shadow (High Preset Only):** Single `DirectionalLight3D` with `SHADOW_ORTHOGONAL` (1 cascade, `1024×1024`, `max_distance = 60.0 m`). Enabled **only** on High preset for LOD0 buildings, vehicles, and characters; disabled on Low and Medium.

---

## 4. Proportions, Texel Density & Poly Budgets

### 4.1 Real-World Metric Proportions (`1.0 unit = 1.0 meter`)
- **Adult Pedestrian / Player Height:** `1.75 m` (`1:7` head-to-body ratio, slightly chunky limb silhouettes for `720p`/`540p` legibility).
- **Doorway:** `2.10 m` high x `0.95 m` wide.
- **Building Floors:** Commercial ground floor `3.40 m`; residential ground floor `2.80 m`; standard mid floor `3.00 m`; cornice `0.35 m`; roof parapet `0.50 m`.
- **Streets:** Standard vehicle lane `3.20 m`; sidewalk curb height `0.15 m`; streetlamp pole height `5.5 m–7.5 m`.

### 4.2 Texel Density & Atlas Ceiling
- **World Geometry (LOD0 Buildings, Roads, Sidewalks):** Target **`64 px/m`**, achieved via modular UV tiling inside `<= 1024×1024` BC1 atlases.
- **Hero Assets (Vehicles, Characters, Interactive Street Props):** Target **`128 px/m`** within `<= 1024×1024` (or `512×512`) atlases.
- **Hard Texture Cap:** No texture in the repository may exceed **`1024×1024`**.

### 4.3 Strict Per-Asset Poly Budgets

| Asset Class | LOD0 Budget (`< 60 m`) | LOD1 / Impostor Budget (`60–200 m`+) | Implementation Rule |
|---|---|---|---|
| **Cars / Vans / Taxis / Police** | `3,000 – 5,000` tris | `600 – 1,000` tris | 4 separate wheel meshes; shared `mat_vehicle_uber` |
| **Buses / Trams** | `4,500 – 6,500` tris | `1,000` tris | Simple interior shell visible through tinted glass |
| **Pedestrians / Player** | `1,200 – 1,600` tris | `400` tris | Shared 24-bone humanoid rig; `mat_character_uber` |
| **Street Props** (lamp, bench, bin, stop, barrier, sign) | `60 – 300` tris | Culled `> 90 m` | Parametric Blender `5.2.4` scripts; `MultiMeshInstance3D` |
| **Trees (Stylized Canopy)** | `250 – 450` tris | `60` tris (`> 80 m`) | Faceted low-poly canopy clusters (no alpha-overdraw leaf clouds) |
| **Modular Building (avg footprint)** | `120 – 450` tris | `12 – 24` tris/building | Merged into **1 `ArrayMesh` per `200 m` chunk** (never 1 node/building) |
| **Ring 1 Chunk Impostor (`200–500 m`)** | — | `<= 2,500` tris/chunk | Single merged coarse terrain + simplified building prism mesh |

### 4.4 Per-Frame Rendering Ceilings

| Preset (`1280×720` Base) | Max Draw Calls | Max Visible Triangles | Target VRAM | Sun Shadow |
|---|---:|---:|---:|---|
| **Low** (N5000 Default, `0.75–1.0` scale) | `<= 90` | `<= 85,000` | `<= 240 MB` | Off |
| **Medium** (`1.0` scale, FXAA) | `<= 120` | `<= 140,000` | `<= 310 MB` | Off |
| **High** (`1.0` scale, 2x MSAA) | `<= 160` | `<= 220,000` | `<= 380 MB` | 1 Cascade (`1024²`, `60 m`) |

---

## 5. Modular OSM Facade & Roof Grammar

Buildings are assembled procedurally on Worker Thread 2 directly from OSM tags into a **single merged `ArrayMesh` per `200 m` chunk** (zero per-building `Node3D` instances):

| OSM Tag Input | Resolution & Fallback Rule | Modular Geometry Slice | Atlas & Vertex-Color Mapping |
|---|---|---|---|
| `height` / `building:levels` | Use `height` if present; else `levels * 3.1 m`; else landuse default (`residential=6.2m`, `commercial=9.3m`, `industrial=6.0m`, `house=5.5m`) | Ground (`3.4m` commercial / `2.8m` res) + `N` repeating mid floors (`3.0m`) + Cornice (`0.35m`) | UV V-coordinates snap strictly to integer floor counts (no stretched windows) |
| `building` / `shop` / `amenity` | Classifies ground-floor archetype | **Commercial:** wide glazed shopfront + awning trim; **Residential:** stoop/door + smaller windows; **Industrial:** corrugated bay | Selects atlas column `0..3` in `mat_building_uber`; sets `CUSTOM0.g` (`open_ratio`) |
| `roof:shape` | `flat` (default apt/commercial), `gabled` (default `house`/`detached`), `hipped`, `pyramidal` | Simple polygons (`<= 8` verts): oriented-bbox ridge/hip cap (`+1.8 m – 3.2 m`); complex footprints (`> 8` verts): `flat` + `0.5 m` parapet lip | Roof tile/tar/metal row in atlas; `COLOR.a` darkened (`0.45`) along parapet/eave crease |
| `building:colour` / `building:material` | Parse explicit OSM hex/CSS colour and clamp to `S <= 38%`, `V: 22%–82%`; else deterministic hash of `osm_way_id` into regional palette (§2.2) | Written to `COLOR.rgb` per building | Modulates neutral desaturated atlas tiles for wide variety with 1 material |
| Complex / Malformed Polygons | Footprints `> 24` verts simplified via Douglas-Peucker (`0.5 m` tol); self-intersecting rings fall back to oriented bounding box (OBB) | Clean manifold extrusion | Prevents triangulation spikes and Z-fighting |

---

## 6. CC0 Asset Sourcing & Blender `5.2.4` LTS Harmonization Rules

### 6.1 Approved Asset Sources & Provenance (`ASSETS.md`)
- **Approved External Libraries ONLY (100% CC0):**
  - **3D Models:** **Kenney** (Car Kit, City assets), **Quaternius** (Modular Characters, Nature).
  - **Tileable Base Textures:** **ambientCG**, **Poly Haven** (downscaled and packed into `<= 1024×1024` atlases in CI).
- **Parametric Street Props:** Lamps, benches, bins, barriers, bus stops, and road signs are generated by deterministic Python scripts executed under headless **Blender `5.2.4` LTS** (`--background --python`) in GitHub Actions.
- **`ASSETS.md` Mandatory Ledger:** Every downloaded or generated asset MUST be recorded in `ASSETS.md` with its exact source URL, download/generation date, license (`CC0 1.0`), and SHA-256 checksum. Assets with unclear licenses or any Rockstar/GTA provenance are strictly forbidden.

### 6.2 Mandatory CI Harmonization Pipeline (`tools/blender/harmonize_asset.py`)
Every CC0 mesh imported into the project MUST pass through the headless Blender `5.2.4` LTS harmonization script before export to `res://assets/meshes/`:
1. **Metric Scale, Axes & Pivot:** Apply transforms so `1.0 unit = 1.0 m`, forward faces **`-Z`**, up faces **`+Y`** (via glTF `export_yup=True`), and object origin sits at exact **bottom-center** (`Z = 0.0` in Blender -> `Y = 0.0` in Godot).
2. **Material Stripping & Remapping:** Strip all source materials and unused texture slots; assign the single target uber-material slot (`mat_vehicle_uber`, `mat_character_uber`, or `mat_props_foliage_uber`) and remap UVs to its atlas/palette coordinates.
3. **Soft-Flat Silhouette Unity:** Apply bevel/edge-split at **`45°`** auto-smooth so Kenney, Quaternius, and procedural props share identical facet crispness.
4. **Vertex-Color AO Bake:** Bake ambient occlusion directly into vertex color attribute `Col` (`COLOR.a` remapped to `[0.35, 1.0]`, `COLOR.rgb` = linear base tint).
5. **Hard Triangle-Budget Assertion:** Count triangulated faces against the §4.3 table; **fail the CI workflow immediately** if any mesh exceeds its class poly budget.
6. **Deterministic `.glb` Export:** Export binary glTF (`.glb`) with `export_yup=True`, `export_apply=True`, vertex colors enabled, and tangents disabled (no normal maps on Low/Med).

---

## 7. Post-Phase 5-Angle CI Screenshot Critique Rubric

At the end of every gameplay phase, the CI smoke workflow runs the game under `xvfb-run` + Mesa `llvmpipe` (`--rendering-driver opengl3`) on the deterministic fixture neighborhood and captures **5 fixed-angle PNGs**:

| # | Filename | Camera Pose & Scenario | Primary Visual Inspection Target |
|---|---|---|---|
| **1** | `01_street_eye_day.png` | `1.7 m` eye height, noon, clear sky | Palette discipline, facade modularity, road/sidewalk contrast, sunlight |
| **2** | `02_street_eye_rain_dusk.png` | `1.7 m` eye height, dusk + rain (`u_wetness=0.85`) | Wet-road darkening/sheen, fake headlight cones, emissive open-shop windows |
| **3** | `03_intersection_elevated.png` | `12.0 m` height, `35°` downward pitch | Real road widths, curbs, crosswalks, MultiMesh props, vehicle/ped spacing |
| **4** | `04_horizon_ring1.png` | `25.0 m` height, horizontal vista | Ring 0 (`3×3`) to Ring 1 impostor transition & horizon fog dissolve |
| **5** | `05_closeup_hero.png` | `3.0 m` from player + car + street prop | `1.75 m` scale proportions, `45°` soft-flat unity, baked VCol AO, blob shadows |

### Mandatory Pass/Fail Sign-Off Checklist
Before closing any phase or advancing to the next tier, write a short critique against these 6 gates and fix all failures:
- [ ] **Style Unity:** Zero mismatched photorealistic/normal-mapped assets next to soft-flat geometry; consistent `45°` shading across procedural buildings, CC0 models, and Blender props.
- [ ] **Value & Saturation Discipline:** Buildings and roads stay muted (`S <= 38%`); vehicles, signs, traffic signals, and player read cleanly at `720p` with zero crushed blacks (`< #1C1E22`) or blown whites (`> #E8E6E1`).
- [ ] **Grounding & Contact:** Every vehicle, pedestrian, and street prop sits flush on terrain/sidewalk with a grounded blob shadow—zero floating objects, sunk wheels, or Z-fighting.
- [ ] **Fog & Impostor Seam:** Ring 1 impostors match Ring 0 average facade tone and dissolve smoothly into horizon fog with no hard pop-in edge.
- [ ] **Night & Weather Readability:** Wet roads visibly darken with puddle sheen; open POIs emit warm window light while closed shops remain dark; additive headlight cones read cleanly without overexposing the frame.
- [ ] **Budget Telemetry:** CI log confirms hardware-invariant proxies within preset ceilings (`<= 90` Low / `<= 120` Med draw calls, `<= 85k` / `<= 140k` tris, RSS `< 1300 MB`, `0` orphan nodes).
