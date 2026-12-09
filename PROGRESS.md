# StepOut Development Progress

> *Tracking file for pause/resume safety across power interruptions or user pauses.*

- **Current Phase:** Phase 0 — Step 3 CI Smoke Verification
- **Active Gate:** Verifying initial CI smoke build (`gdUnit4`, `xvfb` screenshot, `.tar.xz`, `StepOut-x86_64.AppImage`) and `assets.yml`
- **Last Green CI Run:** Pending initial push
- **Active Branch:** `main`
- **Repository:** `https://github.com/ycftbwc/stepout`
- **Pinned Toolchain:** Godot `4.7.2-stable` (`gl_compatibility` / `opengl3`), `gdUnit4 v6.2.3`, Blender `5.2.4` LTS, `appimagetool v1.9.1`

## Checkpoint Ledger

| ID | Milestone | Status | Commit | CI Verified | Notes |
|---|---|---|---|---|---|
| P0.1 | `ARCHITECTURE.md` + Implementation Plan Artifact + Repo Name (`stepout`) | **DONE** | Initial | — | Approved by user |
| P0.2 | GitHub Repo + `STYLE_GUIDE.md` + `ASSETS.md` + `README.md` + `assets.yml`/`release.yml` | **DONE** | Initial | — | Provenance & workflows committed |
| P0.3 | Step 3 CI Smoke (`ci.yml`, `ci_smoke.tscn`, `gdUnit4`, `xvfb` PNG, AppImage) | **IN_PROGRESS** | Initial | Pending | Pushed to `main`; checking Actions artifacts |
| P1.0 | Phase 1 / Tier 1A (Walkable digital twin + Go Outside + weather/sun) | PENDING | — | — | Blocked on P0.3 |
| P2.0 | Phase 2 / Tier 1B (Raycast vehicles, Tag/Verb props, Phone, Photo mode) | PENDING | — | — | Blocked on P1.0 |
| P3.0 | Phase 3 / Tier 2A (Traffic/Ped AI, GTFS transit, 1-slot interiors) | PENDING | — | — | Blocked on P2.0 |
| P4.0 | Phase 4 / Tier 2B & 3 (Crowd model, Trip Report, Scenarios, Jobs/Economy) | PENDING | — | — | Blocked on P3.0 |
| P5.0 | Phase 5 / Tier 4 (Crime Sandbox toggle, Wanted/Police, Heists, Combat) | PENDING | — | — | Blocked on P4.0 |
| P6.0 | Phase 6 / Tier 5 & 6 (Missions, Minimap, Audio/Radio, Replays, Mods) | PENDING | — | — | Blocked on P5.0 |

## Resume Instructions (Next Atomic Step)
1. Confirm green GitHub Actions runs for `CI` (`ci.yml`) and `Assets Verification` (`assets.yml`), inspect `cam_01.png` + `telemetry.json` artifacts, and record the green commit SHA in this file.
2. Begin **Phase 1 / Tier 1A**: implement `GeoProjection`, `RateLimitedHttp`, `OverpassClient`, `OsmPbfStreamParser` (with `COMPRESSION_DEFLATE` zlib fixture test), `TerrariumDemClient`, `ChunkCache` (`.gchk`), `ChunkStreamer`, `JoltPhysics3D` ground/building boxes, walkable player + camera, `AstroSolver`, Open-Meteo client, and `AdaptiveQuality` + `F3` overlay.
