# StepOut

**StepOut** is a native Linux, open-world third-person sandbox and real-world **"digital twin"** built with Godot `4.7.2-stable` (pure typed GDScript, Compatibility OpenGL3 renderer, built-in `JoltPhysics3D`). Turn any real neighborhood into a playable 3D world and test **"What If I Went Outside"** at any past, present, or future time—or toggle on optional **Crime Sandbox** chaos.

> **Current Status:** Phase 0 — CI Smoke & Architecture Foundation (see [PROGRESS.md](PROGRESS.md)).

---

## Downloading & Running CI Builds

All builds, headless tests, Blender prop generation, and Linux packaging run in GitHub Actions on `ubuntu-latest`.

1. Open the repository's **Actions** tab on GitHub and select the latest green **CI** workflow run.
2. Download one of the Linux `x86_64` artifacts:
   - **`StepOut-x86_64.AppImage`** (self-contained portable AppImage):
     ```bash
     unzip StepOut-x86_64.AppImage.zip
     chmod +x StepOut-x86_64.AppImage
     ./StepOut-x86_64.AppImage
     ```
   - **`stepout-linux-x86_64.tar.xz`** (self-contained tarball with `.desktop` launcher):
     ```bash
     tar -xf stepout-linux-x86_64.tar.xz
     ./stepout/stepout.sh
     ```
   *(No root privileges, proprietary libraries, or local Godot installation required. Runs natively on X11 and Wayland via Mesa OpenGL3.)*

---

## Hardware Target & Quality Presets

Designed specifically for low-spec Linux hardware (**Intel Pentium Silver N5000**, **Intel UHD Graphics 605**, **4 GB RAM**):

| Preset | Resolution / Scale | Target FPS | Entity Caps (Cars / Peds / Police) | Notes |
|---|---|---|---|---|
| **Low** *(Default)* | `1280×720` (`0.75–1.0x`) | `30 fps` (floor `24 fps`) | `12 / 15 / 2` | Blob shadows, zero real-time shadow maps/lights, strict `<= 1300 MB` UMA budget |
| **Medium** | `1280×720` (`1.0x`, FXAA) | `30+ fps` | `32 / 40 / 4` | Extended Ring 1 impostors & puddle specular |
| **High** | `1280×720` (`1.0x`, 2x MSAA) | `30–60 fps` | `60 / 80 / 8` | Single `1024²` cascaded sun shadow (`60 m`) + player headlights |
| **Auto** | Dynamic hysteresis | Holds `>= 24–30 fps` | Adaptive | Sheds cosmetic features before lowering render scale |

Press **`F3`** in-game to open the telemetry overlay (`FPS`, `frame_ms p50/p95`, `draw calls`, `triangles`, `RSS`, `VRAM`) and click **Copy Report** to export a short, privacy-safe summary.

---

## Privacy Notes

- Your home address or starting coordinates are stored **locally only** in `$XDG_CONFIG_HOME/stepout/home_location.json` (`0600`).
- Coordinates are sent only to the configured open data APIs (Nominatim, Overpass, Terrarium, Open-Meteo, GTFS) when online mode is active, and **never** appear in logs, crash dumps, or the `F3` Copy Report output.
- Offline mode works cleanly using cached `.gchk` chunks and optional local `.osm.pbf` / GTFS `.zip` files placed in `$XDG_DATA_HOME/stepout/`.

---

## Data Sources & Attribution

- **OpenStreetMap & Nominatim:** `© OpenStreetMap contributors` ([openstreetmap.org/copyright](https://www.openstreetmap.org/copyright), ODbL 1.0)
- **Open-Meteo:** Weather forecast & historical archive ([open-meteo.com](https://open-meteo.com), CC-BY 4.0)
- **AWS Terrain Tiles:** Mapzen / AWS Open Data Terrarium elevation tiles (SRTM, USGS, Copernicus EU-DEM, et al.)
- **Mobility Database & Transit Agencies:** Static GTFS feeds ([mobilitydatabase.org](https://mobilitydatabase.org))
- **Nager.Date:** Public holidays ([date.nager.at](https://date.nager.at), MIT)
- **3D Models & Textures:** 100% CC0 packs & procedural Blender scripts documented in [ASSETS.md](ASSETS.md).

---

## Known Limitations

- **Simulation Disclaimer:** "What If I Went Outside" crowd levels, traffic, and incidents are stochastic estimates derived from open schedules, weather, and map tags—not real-time tracking or predictions of real events.
- **CI vs. Real Hardware:** GitHub Actions visual runs use Mesa `llvmpipe` (CPU software rasterization), which is only a rough proxy for Intel UHD Graphics 605 shader/bandwidth performance. Real N5000 performance must be confirmed on physical hardware via the `F3` report.
- **Offline & Sparse Areas:** Areas with sparse OSM coverage fall back to land-use-matched procedural filler; dead GTFS feeds fall back to synthetic primary-road bus headways labeled as estimates.

---

## Documentation

- [ARCHITECTURE.md](ARCHITECTURE.md) — System design, N5000 budgets, external data sources, `.gchk` format, OpenGL3 pipeline
- [STYLE_GUIDE.md](STYLE_GUIDE.md) — Art direction, palette, poly budgets, Blender harmonization, CI screenshot rubric
- [ASSETS.md](ASSETS.md) — Asset provenance & licenses
- [PROGRESS.md](PROGRESS.md) — Atomic checkpoint ledger for pausing/resuming development anytime
