# StepOut Development Progress

> *Tracking file for pause/resume safety across power interruptions or user pauses.*

- **Current Phase:** Phase 0 — Step 3 CI Smoke Verification
- **Active Gate:** Confirming `Assets Verification` (`assets.yml` Blender 5.2.4 mirror fix) alongside green `CI` (`48320143777`)
- **Last Green CI Run:** `5fbcfda` — Run `48320143777` (2026-12-09 UTC: `gdUnit4` 2/2 passed, `xvfb` PNG `cam_01.png` + `ImageTexture3D` LUT valid, `3` draw calls, `154` tris, AppImage `252.2 MB` RSS)
- **Active Branch:** `main`
- **Repository:** `https://github.com/ycftbwc/stepout`
- **Pinned Toolchain:** Godot `4.7.2-stable` (`gl_compatibility` / `opengl3`), `gdUnit4 v6.2.3`, Blender `5.2.4` LTS, `appimagetool v1.9.1`

## Checkpoint Ledger

| ID | Milestone | Status | Commit | CI Verified | Notes |
|---|---|---|---|---|---|
| P0.1 | `ARCHITECTURE.md` + Implementation Plan Artifact + Repo Name (`stepout`) | **DONE** | `98564be` | — | Approved by user |
| P0.2 | GitHub Repo + `STYLE_GUIDE.md` + `ASSETS.md` + `README.md` + `release.yml` | **DONE** | `98564be` | — | Provenance & release workflow committed |
| P0.3 | Step 3 CI Smoke (`ci.yml`, `ci_smoke.tscn`, `gdUnit4`, `xvfb` PNG, AppImage) | **DONE** | `5fbcfda` | Run `48320143777` | `gdUnit4` 2/2, AppImage 26.5 MB (`252.2 MB` RSS), `.tar.xz` 20.1 MB |
| P0.4 | `assets.yml` Headless Blender `5.2.4` LTS + `verify_assets.py` | **IN_PROGRESS** | Pending push | Pending | Switched to `ftp.nluug.nl` + `blender-5.2.4.sha256` |
| P1.0 | Phase 1 / Tier 1A (Walkable digital twin + Go Outside + weather/sun) | PENDING | — | — | Blocked on P0.4 |
| P2.0 | Phase 2 / Tier 1B (Raycast vehicles, Tag/Verb props, Phone, Photo mode) | PENDING | — | — | Blocked on P1.0 |
| P3.0 | Phase 3 / Tier 2A (Traffic/Ped AI, GTFS transit, 1-slot interiors) | PENDING | — | — | Blocked on P2.0 |
| P4.0 | Phase 4 / Tier 2B & 3 (Crowd model, Trip Report, Scenarios, Jobs/Economy) | PENDING | — | — | Blocked on P3.0 |
| P5.0 | Phase 5 / Tier 4 (Crime Sandbox toggle, Wanted/Police, Heists, Combat) | PENDING | — | — | Blocked on P4.0 |
| P6.0 | Phase 6 / Tier 5 & 6 (Missions, Minimap, Audio/Radio, Replays, Mods) | PENDING | — | — | Blocked on P5.0 |

## Resume Instructions (Next Atomic Step)
1. Confirm `Assets Verification` (`assets.yml`) passes green with `Blender 5.2.4` + `verify_assets.py`.
2. Begin **Phase 1 / Tier 1A**: build `GeoProjection`, `RateLimitedHttp`, `OverpassClient`, `OsmPbfStreamParser`, `TerrariumDemClient`, `ChunkCache` (`.gchk`), `ChunkStreamer`, `JoltPhysics3D` ground/building boxes, walkable player + camera, `AstroSolver`, Open-Meteo client, and `AdaptiveQuality` + `F3` overlay.
