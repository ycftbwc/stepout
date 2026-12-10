# StepOut — Asset Provenance & License Ledger

> Every bundled, generated, or downloaded asset in StepOut MUST appear in this file with its exact origin URL, license, and verification hash. Copyrighted third-party assets, unclear licenses, and AI-generated 3D meshes are strictly forbidden.

---

## 1. Repository-Generated Minimal Assets (Phase 0 / CI Smoke)

| Asset Path | Purpose | Generator / Source | License | Date (UTC) |
|---|---|---|---|---|
| `assets/icons/stepout.png` | `256×256` application & `.desktop` icon | Deterministic Python script (`packaging/linux/generate_assets.py`) | **CC0 1.0** (Project original) | 2026-12-09 |
| `assets/luts/stepout_neutral_v1.png` | `256×16` identity `16×16×16` 3D LUT strip | Deterministic Python script (`tools/assets/generate_smoke_assets.py`) | **CC0 1.0** (Project original) | 2026-12-09 |
| `assets/luts/adana_warm_v1.png` | `256×16` Adana warm golden-teal `16×16×16` 3D LUT strip | Deterministic Python script (`tools/assets/generate_smoke_assets.py`) | **CC0 1.0** (Project original) | 2026-12-10 |
| `assets/atlases/building_albedo.png` | `512×512` modular OSM facade albedo atlas | Deterministic Python script (`tools/assets/generate_phase1_atlases.py`) | **CC0 1.0** (Project original) | 2026-12-09 |
| `assets/atlases/building_orm.png` | `512×512` facade AO/roughness/window emissive mask | Deterministic Python script (`tools/assets/generate_phase1_atlases.py`) | **CC0 1.0** (Project original) | 2026-12-09 |
| `assets/atlases/road_terrain_albedo.png` | `512×512` asphalt/sidewalk/grass/water albedo atlas | Deterministic Python script (`tools/assets/generate_phase1_atlases.py`) | **CC0 1.0** (Project original) | 2026-12-09 |
| `assets/atlases/road_terrain_orm.png` | `512×512` terrain roughness & puddle mask | Deterministic Python script (`tools/assets/generate_phase1_atlases.py`) | **CC0 1.0** (Project original) | 2026-12-09 |
| `assets/atlases/fx_blob_shadow.png` | `128×128` radial blob shadow alpha texture | Deterministic Python script (`tools/assets/generate_phase1_atlases.py`) | **CC0 1.0** (Project original) | 2026-12-09 |
| `assets/atlases/building_normal.png` | `512×512` tangent-space facade & storefront normal map | Deterministic Python script (`tools/assets/generate_phase1_atlases.py`) | **CC0 1.0** (Project original) | 2026-12-09 |
| `assets/atlases/road_terrain_normal.png` | `512×512` asphalt/sidewalk/paver normal map | Deterministic Python script (`tools/assets/generate_phase1_atlases.py`) | **CC0 1.0** (Project original) | 2026-12-09 |
| `assets/data/sample_district/overpass_sample.json` | Bundled offline starter district OSM ways & POIs | Deterministic fixture (`tools/ci/generate_fixtures.py`) | **CC0 1.0** (Project synthetic) | 2026-12-09 |
| `assets/data/sample_district/open_meteo_sample.json` | Bundled offline starter district hourly weather | Deterministic fixture (`tools/ci/generate_fixtures.py`) | **CC0 1.0** (Project synthetic) | 2026-12-09 |
| `assets/data/sample_district/terrarium_15_tile.png` | `256×256` bundled Terrarium RGB elevation fixture | Deterministic fixture (`tools/ci/generate_fixtures.py`) | **CC0 1.0** (Project synthetic) | 2026-12-09 |
| `assets/data/adana/adana_manifest.json` | Offline Adana metro area Overture Maps region metadata & districts | Built via `tools/data/build_adana_pack.py` from Overture Maps `2026-11-18.0` (`buildings`, `transportation`, `places`, `base`) & AWS Terrarium DEM | **ODbL 1.0 / CDLA-Permissive-2.0** | 2026-12-10 |
| `assets/data/adana/adana_pack.bin` | Compressed Adana 200m chunk & seamless `z=15` DEM region pack (125k buildings, 52k roads, 24k POIs) | Built via `tools/data/build_adana_pack.py` from Overture Maps `2026-11-18.0` (OSM + Microsoft ML) & Mapzen Terrarium | **ODbL 1.0 / CDLA-Permissive-2.0** | 2026-12-10 |


### Bundled CC0 Photorealistic & 3D Assets (Phase 1 Realism Pass)

| Asset Path | Purpose | Source URL | License |
|---|---|---|---|
| `assets/meshes/cc0/player/stepout_human.gltf` | Godot Standard rigged player character (46 animations, clothed vertex colors) | `https://github.com/J-Ponzo/gltf-universal-animation-library` (Quaternius) | **CC0 1.0** |
| `assets/meshes/cc0/player/stepout_human.bin` | Binary geometry/animation buffer for `stepout_human.gltf` | `https://github.com/J-Ponzo/gltf-universal-animation-library` (Quaternius) | **CC0 1.0** |
| `assets/meshes/cc0/bench/bench.gltf` | Slatted teak & cast-iron avenue park bench (`300` tris with curved wrought-iron armrests) | `https://www.innerscene.com/tools/library/3d-parts/avenue-slatted-park-bench-bde5a75b` | **CC0 1.0** |
| `assets/meshes/cc0/bench/bench.bin` | Binary geometry buffer for `bench.gltf` | `https://www.innerscene.com/tools/library/3d-parts/avenue-slatted-park-bench-bde5a75b` | **CC0 1.0** |
| `assets/meshes/cc0/bench/teak_wood.jpg` | `512×512` downscaled teak wood grain albedo texture | `https://www.innerscene.com/tools/library/3d-parts/avenue-slatted-park-bench-bde5a75b` | **CC0 1.0** |
| `assets/meshes/cc0/tree/tree_park.gltf` | Photorealistic European plane/maple street tree (`1,722` tris: branching trunk + scaffold + intersected leaf cards) | `https://www.innerscene.com/tools/library/3d-parts/maple-street-tree-light-canopy-867d03d7` | **CC0 1.0** |
| `assets/meshes/cc0/tree/tree_park.bin` | Binary geometry buffer for `tree_park.gltf` | `https://www.innerscene.com/tools/library/3d-parts/maple-street-tree-light-canopy-867d03d7` | **CC0 1.0** |
| `assets/meshes/cc0/tree/tree_bark.jpg` | `512×512` downscaled seamless plane-tree bark photography (`bark_platanus`) | `https://polyhaven.com/a/bark_platanus` | **CC0 1.0** |
| `assets/meshes/cc0/tree/tree_leaves_rgba.png` | `512×512` alpha-cutout broadleaf maple/plane foliage cluster card | Gemini `image-generator` (studio leaf card keyed cleanly) | **Project asset** |
| `assets/meshes/cc0/lamp/streetlight.glb` | CC0 curved streetlamp (`1,028` tris) | `https://github.com/trebeljahr/quaternius-showcase/blob/main/public/glb/street_pack/Streetlight_Single.glb` | **CC0 1.0** |
| `assets/meshes/cc0/car/sedan.glb` | CC0 low-poly sculpted street car (`brasa.glb`) | `https://github.com/kayquer/scitizia-frota-64/blob/main/modelos/brasa.glb` | **CC0 1.0** |

*Atlas Sources:* Terrain, asphalt, sidewalk, cobblestone, brickwork, lime plaster, architectural concrete, and slate roof channels in `assets/atlases/*` combine **Poly Haven CC0** 1K photography (`asphalt_04`, `concrete_floor_02`, `leafy_grass`, `cobblestone_floor_01`, `concrete`, `plaster_brick_01`, `red_brick`, `grey_roof_01` — `https://api.polyhaven.com`) with orthographic window/storefront cutouts generated cleanly via Gemini `image-generator`.

---

## 2. External CC0 Packs (Downloaded & Harmonized in CI — Upcoming Phases)

*(Populated automatically as Phase 1–3 assets are integrated via `assets.yml` and verified by `tools/assets/verify_assets.py`.)*

| Pack / Asset | Source URL | License | Target Repo Path | SHA-256 / Status |
|---|---|---|---|---|
| Kenney Car Kit | `https://kenney.nl/assets/car-kit` | **CC0 1.0** | `assets/meshes/cc0/vehicles/` | *Scheduled Phase 2* |
| Kenney City Kit (Commercial) | `https://kenney.nl/assets/city-kit-commercial` | **CC0 1.0** | `assets/meshes/cc0/city/` | *Scheduled Phase 1* |
| Quaternius Modular Characters | `https://quaternius.com/packs/ultimatemodularcharacters.html` | **CC0 1.0** | `assets/meshes/cc0/characters/` | *Scheduled Phase 1* |
| Quaternius Ultimate Nature | `https://quaternius.com/packs/ultimatenature.html` | **CC0 1.0** | `assets/meshes/cc0/nature/` | *Scheduled Phase 1* |
| ambientCG Tileable Materials | `https://ambientcg.com/` | **CC0 1.0** | `assets/atlases/sources/` | *Scheduled Phase 1* |
| Poly Haven Public API Textures | `https://api.polyhaven.com` | **CC0 1.0** | `assets/atlases/sources/` | *Scheduled Phase 1* |

---

## 3. Blender `5.2.4` LTS Parametric Props (Generated in CI — Upcoming Phases)

| Prop Asset | Generator Script | License | Target Path | Poly Budget |
|---|---|---|---|---:|
| Streetlamp, bench, bin, barrier, bus stop, sign | `tools/blender/props/*.py` | **CC0 1.0** (Project original) | `assets/meshes/generated/` | `<= 300` tris |

---

## 4. Runtime Real-World Data Attributions (Displayed In-App)

- **OpenStreetMap & Nominatim:** `© OpenStreetMap contributors` (`https://www.openstreetmap.org/copyright`, **ODbL 1.0**)
- **Open-Meteo:** `Weather data by Open-Meteo.com (CC BY 4.0)` (`https://open-meteo.com/en/terms`)
- **AWS Terrain Tiles / Mapzen Joerd:** SRTM, USGS, Copernicus EU-DEM, and national open elevation datasets per `https://github.com/tilezen/joerd/blob/master/docs/attribution.md`
- **Mobility Database & Local Transit Agencies:** `https://mobilitydatabase.org` (agency-specific static GTFS feed licenses)
- **Nager.Date Public Holidays:** `https://date.nager.at` (**MIT**)
