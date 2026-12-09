# StepOut Development Progress

> *Tracking file for pause/resume safety across power interruptions or user pauses.*

- **Current Phase:** Phase 1 / Tier 1A — P1.5 Go Outside Integration & 5-Angle Visual Sign-Off
- **Active Gate:** Running full `CI` across `P1.1`–`P1.5` (`gdUnit4` + 5-angle OpenGL3 screenshot capture + budget verification + AppImage smoke)
- **Last Green CI Run:** `aaa384c` (`P1.1`+`P1.2`, `23/23` `gdUnit4` — Run [`48323822642`](https://github.com/ycftbwc/stepout/actions/runs/48323822642)) + Phase 0 (`7b7c513` — CI [`48320770341`](https://github.com/ycftbwc/stepout/actions/runs/48320770341))
- **Active Branch:** `main`
- **Repository:** `https://github.com/ycftbwc/stepout`
- **Pinned Toolchain:** Godot `4.7.2-stable` (`gl_compatibility` / `opengl3`), `gdUnit4 v6.2.3`, Blender `5.2.4` LTS, `appimagetool v1.9.1`

## Phase 0 Visual & Telemetry Sign-Off (`cam_01.png`)
- **Screenshot Critique (`STYLE_GUIDE.md`):** Inspected `ci_artifacts/cam_01.png` (`1280×720`, Mesa `llvmpipe` LLVM `20.1.2`). The plaster maquette cube (`#C4B9A8`) sits cleanly on dry asphalt (`#3A3D42`) with soft-flat shading, matched horizon fog, `ProceduralSkyMaterial`, and active `16×16×16` `ImageTexture3D` LUT (`lut_valid: true`). Zero crushed blacks or blown highlights.
- **CI Telemetry (`telemetry.json` & `results.xml`):** `gdUnit4` passed `2/2` tests (`0` failures, `0` errors, `0` orphan leaks); smoke scene `3` draw calls, `154` primitives, `334.0 MB` editor RSS (`252.2 MB` AppImage RSS); `StepOut-x86_64.AppImage` (`26.5 MB`) and `StepOut-linux-x86_64.tar.xz` (`20.1 MB`) built and passed AppImage smoke execution under `xvfb`.
- **N5000 Proxy Caveat:** `llvmpipe` reported `21–25 fps` under CPU rasterization; real Intel Pentium Silver N5000 / UHD 605 performance must be confirmed on physical hardware once Phase 1 gameplay lands.

## Checkpoint Ledger

| ID | Milestone | Status | Commit | CI Verified | Notes |
|---|---|---|---|---|---|
| P0.1 | `ARCHITECTURE.md` + Implementation Plan Artifact + Repo (`stepout`) | **DONE** | `98564be` | — | Approved by user |
| P0.2 | GitHub Repo + `STYLE_GUIDE.md` + `ASSETS.md` + `README.md` + `release.yml` | **DONE** | `98564be` | — | Provenance & workflows committed |
| P0.3 | Step 3 CI Smoke (`ci.yml`, `ci_smoke.tscn`, `gdUnit4`, `xvfb` PNG, AppImage) | **DONE** | `7b7c513` | Run `48320770341` | `gdUnit4` 2/2, `252.2 MB` AppImage RSS, `3` draw calls |
| P0.4 | `assets.yml` Headless Blender `5.2.4` LTS + `verify_assets.py` | **DONE** | `7b7c513` | Run `48320770266` | `Blender 5.2.4 LTS` verified via `ftp.nluug.nl` + SHA-256 |
| P1.1 | Core Math, Registry, AstroSolver, OpeningHours, `.gchk` ChunkCache | **DONE** | `aaa384c` | Run `48323822642` | 18+ `gdUnit4` tests verified green |
| P1.2 | Data Clients (`OsmPbfStreamParser`, Terrarium, Overpass, Nominatim, Open-Meteo) + Fixtures | **DONE** | `aaa384c` | Run `48323822642` | 23/23 `gdUnit4` tests passing (incl. zlib PBF & DEM) |
| P1.3 | OpenGL3 Shaders, Atlases, Modular Buildings & 2-Thread `ChunkStreamer` | **DONE** | Pending CI | Run `48326649654` (`3/3` suite) | Fixed `fx_blob_shadow.gdshader` `repeat_disable` + sky ambient |
| P1.4 | Walkable `PlayerController`, `ThirdPersonCamera`, `AdaptiveQuality`, `F3` Overlay | **DONE** | Pending CI | Run `48326649654` + fix | Broke `AdaptiveQuality`<->`PerfOverlay` cycle, fixed Tier 3-6 restore |
| P1.5 | Go Outside Integration, `MainScene`, `GoOutsideHud`, `main.tscn`, 5-Angle CI | **IN_PROGRESS** | Pending push | Pending | Mutex-safe `ChunkStreamer` provider + continuous terrain + 5 PNG checks |
| P1.0 | Phase 1 / Tier 1A (Walkable digital twin + Go Outside + weather/sun) | IN_PROGRESS | — | — | Pending green `P1.5` CI + 5-angle screenshot visual critique |
| P2.0 | Phase 2 / Tier 1B (Raycast vehicles, Tag/Verb props, Phone, Photo mode) | PENDING | — | — | Blocked on P1.0 |
| P3.0 | Phase 3 / Tier 2A (Traffic/Ped AI, GTFS transit, 1-slot interiors) | PENDING | — | — | Blocked on P2.0 |
| P4.0 | Phase 4 / Tier 2B & 3 (Crowd model, Trip Report, Scenarios, Jobs/Economy) | PENDING | — | — | Blocked on P3.0 |
| P5.0 | Phase 5 / Tier 4 (Crime Sandbox toggle, Wanted/Police, Heists, Combat) | PENDING | — | — | Blocked on P4.0 |
| P6.0 | Phase 6 / Tier 5 & 6 (Missions, Minimap, Audio/Radio, Replays, Mods) | PENDING | — | — | Blocked on P5.0 |

## Resume Instructions (Next Atomic Step)
1. Verify `CI` green for `P1.5` (`gdUnit4` `33/33` tests + 0 orphans, `phase1_telemetry.json`, `.tar.xz` + `.AppImage` smoke).
2. Download `ci_artifacts/phase1/*.png`, inspect all 5 screenshots with `read_file`, and critique against `STYLE_GUIDE.md` before finishing Phase 1.
