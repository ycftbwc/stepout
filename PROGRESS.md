# StepOut Development Progress

> *Tracking file for pause/resume safety across power interruptions or user pauses.*

- **Current Phase:** Phase 1 / Tier 1A COMPLETE — Ready for Phase 2 / Tier 1B (`vehicle_driving`, `props_interaction`)
- **Active Gate:** Awaiting user confirmation of real N5000 `F3` perf on `StepOut-x86_64.AppImage` or go-ahead for Phase 2 / Tier 1B
- **Last Green CI Run:** `359364f` — CI Run [`48328994045`](https://github.com/ycftbwc/stepout/actions/runs/48328994045) (`33/33` `gdUnit4` tests, `0` orphans, 5 Phase 1 PNGs + `AppImage` smoke green) & Assets Run [`48325191386`](https://github.com/ycftbwc/stepout/actions/runs/48325191386)
- **Active Branch:** `main`
- **Repository:** `https://github.com/ycftbwc/stepout`
- **Pinned Toolchain:** Godot `4.7.2-stable` (`gl_compatibility` / `opengl3`), `gdUnit4 v6.2.3`, Blender `5.2.4` LTS, `appimagetool v1.9.1`

## Phase 1 Visual & Telemetry Sign-Off (`359364f`, Run `48328994045`)
- **5-Angle Screenshot Critique (`STYLE_GUIDE.md`):** Inspected all 5 `1280×720` OpenGL3 renders (`ci_artifacts/phase1/01_street_eye_day.png` through `05_closeup_hero.png`):
  - **`01_street_eye_day.png`**: Warm sunlit plaster (`#C7C4BC` / `#B8AFA2`) & slate towers frame the cross-street clearly; column-isolated building UVs ensure slate roofs stay unlit (`no window tiles on roofs`), sky-matched horizon fog (`140–260 m`) reads cleanly, and the top-right corner bar (`"2024-06-15 12:00 UTC | Clear · 18.2°C  Setup [Tab]"`) + OSM/Open-Meteo attribution sit inside the right border without clipping.
  - **`02_street_eye_rain_dusk.png`**: Twilight sky (`~20:05 UTC`), glossy wet asphalt highlights (`u_wetness = 0.85`), unlit rooftops (`orm.b = 0.0`), and seeded warm tungsten window lighting across open commercial/residential buildings match `STYLE_GUIDE.md`.
  - **`03_intersection_elevated.png` & `04_horizon_ring1.png`**: Raising asphalt (`+0.13 m`) above sidewalks (`+0.10 m`) eliminated the perpendicular concrete bar across intersections; `9` Ring 0 + `16` Ring 1 terrain chunks blend continuously into horizon fog with zero boundary cliffs.
  - **`05_closeup_hero.png`**: `1.75 m` hero silhouette (jacket, torso, arms, neck, head) stands flush on the `road_slabs` collider with radial `fx_blob_shadow.png` contact shadow beneath feet and zero waist/neck gaps.
- **Measured CI Telemetry (`phase1_telemetry.json`, `appimage_check/telemetry.json`, `results.xml`):**
  - `gdUnit4`: **`33/33` tests passed**, `0` failures, `0` errors, **`0` orphan leaks** across 8 suites (`383 ms`).
  - Rendering (`gl_compatibility` / `opengl3` on `llvmpipe`): **`26` draw calls** (`<= 90`), **`13,040` tris** (`<= 85,000`), **`26.6 MB` VRAM** (`<= 400 MB`), **`394.1 MB` editor RSS** (**`298.1 MB` standalone AppImage RSS** vs `<= 1300 MB` UMA budget).
  - Movement & Streaming: **`9` Ring 0 active chunks**, **`16` Ring 1 impostor chunks**, player walked **`4.84 m`** in 25 scripted frames; `StepOut-x86_64.AppImage` (`25.6 MiB` / `26.8 MB`) and `StepOut-linux-x86_64.tar.xz` (`19.5 MiB` / `20.4 MB`) built and passed smoke run.
  - **N5000 Proxy Caveat:** CI runs under Mesa `llvmpipe` (CPU rasterizer). Confirm physical Intel Pentium Silver N5000 / UHD Graphics 605 frame pacing (`target 30 fps`, floor `24 fps`) via `F3` Copy Report on `StepOut-x86_64.AppImage`.

## Phase 0 Visual & Telemetry Sign-Off (`7b7c513`)
- Inspected `cam_01.png` (`3` draw calls, `154` primitives, `252.2 MB` AppImage RSS); `Blender 5.2.4 LTS` + `verify_assets.py` green.

## Checkpoint Ledger

| ID | Milestone | Status | Commit | CI Verified | Notes |
|---|---|---|---|---|---|
| P0.1 | `ARCHITECTURE.md` + Implementation Plan Artifact + Repo (`stepout`) | **DONE** | `98564be` | — | Approved by user |
| P0.2 | GitHub Repo + `STYLE_GUIDE.md` + `ASSETS.md` + `README.md` + `release.yml` | **DONE** | `98564be` | — | Provenance & workflows committed |
| P0.3 | Step 3 CI Smoke (`ci.yml`, `ci_smoke.tscn`, `gdUnit4`, `xvfb` PNG, AppImage) | **DONE** | `7b7c513` | Run `48320770341` | `gdUnit4` 2/2, `252.2 MB` AppImage RSS, `3` draw calls |
| P0.4 | `assets.yml` Headless Blender `5.2.4` LTS + `verify_assets.py` | **DONE** | `7b7c513` | Run `48320770266` | `Blender 5.2.4 LTS` verified via `ftp.nluug.nl` + SHA-256 |
| P1.1 | Core Math, Registry, AstroSolver, OpeningHours, `.gchk` ChunkCache | **DONE** | `aaa384c` | Run `48323822642` | `GeoProjection` + `AstroSolver` + `.gchk` LRU green |
| P1.2 | Data Clients (`OsmPbfStreamParser`, Terrarium, Overpass, Nominatim, Open-Meteo) + Fixtures | **DONE** | `aaa384c` | Run `48323822642` | `23/23` `gdUnit4` tests passing (incl. zlib PBF & DEM) |
| P1.3 | OpenGL3 Shaders, Atlases, Modular Buildings & 2-Thread `ChunkStreamer` | **DONE** | `359364f` | Run `48328994045` | `repeat_disable` fix, per-type atlas cols, `road_slabs` colliders |
| P1.4 | Walkable `PlayerController`, `ThirdPersonCamera`, `AdaptiveQuality`, `F3` Overlay | **DONE** | `359364f` | Run `48328994045` | Hysteresis Tier 3–6 restore, arms/neck silhouette, radial blob shadow |
| P1.5 | Go Outside Integration, `MainScene`, `GoOutsideHud`, `main.tscn`, 5-Angle CI | **DONE** | `359364f` | Run `48328994045` | `33/33` tests, `26` draws, `13,040` tris, `298.1 MB` AppImage RSS |
| **P1.0** | **Phase 1 / Tier 1A (Walkable digital twin + Go Outside + weather/sun)** | **DONE** | `359364f` | **Run `48328994045`** | Visual & budget critique passed; ready for Phase 2 |
| P2.0 | Phase 2 / Tier 1B (Raycast vehicles, Tag/Verb props, Phone, Photo mode) | PENDING | — | — | Next up on user go-ahead |
| P3.0 | Phase 3 / Tier 2A (Traffic/Ped AI, GTFS transit, 1-slot interiors) | PENDING | — | — | Blocked on P2.0 |
| P4.0 | Phase 4 / Tier 2B & 3 (Crowd model, Trip Report, Scenarios, Jobs/Economy) | PENDING | — | — | Blocked on P3.0 |
| P5.0 | Phase 5 / Tier 4 (Crime Sandbox toggle, Wanted/Police, Heists, Combat) | PENDING | — | — | Blocked on P4.0 |
| P6.0 | Phase 6 / Tier 5 & 6 (Missions, Minimap, Audio/Radio, Replays, Mods) | PENDING | — | — | Blocked on P5.0 |

## Resume Instructions (Next Atomic Step)
1. Start **Phase 2 / Tier 1B (`P2.0`)** upon user go-ahead:
   - Procedural low-poly Blender CC0 vehicle + prop assets via `assets.yml` (`512²` vehicle palette + `1024²` prop/foliage atlas)
   - 4-wheel raycast `VehicleController` (enter/exit, arcade handling, headlight fake cones, pooled `VEHICLE_DESTROYED` wreck)
   - `InteractionSystem` + data-driven `interactions/*.json` (`WorldTags` / `WorldVerbs`: bench, trashcan, hydrant, streetlamp, mailbox)
   - Radial weapon/item wheel (`unarmed`, `flashlight`, `camera`, `wrench`) + In-Game Phone UI + Photo Mode (`PNG` capture).
