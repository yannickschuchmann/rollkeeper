# Rollkeeper

A focused, native macOS (SwiftUI) app for tagging scanned analog **35mm film** photos
with the keyword metadata [digiKam](https://www.digikam.org/) understands. It replaces a
small `tag-roll.sh` script with a fast GUI: set a whole roll's film, camera, lens, format,
process, scanner, and lab in one go, then navigate frame-by-frame and override individual
frames (most often the lens),
add GPS and copyright, and write.

Rollkeeper writes **XMP sidecars** (`image.ext.xmp`) by shelling out to a **bundled
`exiftool`** — it **never modifies the original scan**. A bad write or crash can at worst
corrupt a regenerable `.xmp`, never your irreplaceable negative scan. Taggable files are
**TIFF and JPEG only** (`.tif`, `.tiff`, `.jpg`, `.jpeg`); no RAW/DNG.

> **Status:** Phases 1–4 implemented and building. Phase 5 (signing / notarize / DMG) is
> not done — see [Status & non-goals](#status--non-goals) and [`BUILD.md`](BUILD.md).

## Requirements

- **macOS 14+** (deployment target).
- **Xcode 16.2+** to build.
- System Perl at `/usr/bin/perl` (ships with macOS Sonoma/Sequoia). The bundled exiftool
  runs via system Perl.
- **No Homebrew needed at runtime** — `exiftool` is bundled into the app. (Homebrew
  `exiftool` is only needed if you want to *re-bundle* the engine; see below.)
- **digiKam must be configured to read XMP sidecars** for the tags to appear there
  (digiKam: Settings → Metadata → enable reading/writing sidecars).

## Building & running

Open `Rollkeeper.xcodeproj` in Xcode and Run, or build headlessly:

```bash
xcodebuild -project Rollkeeper.xcodeproj -scheme Rollkeeper \
  -configuration Debug -destination 'platform=macOS' \
  build CODE_SIGNING_ALLOWED=NO
```

The built `.app` contains `Contents/Resources/exiftool/exiftool` and invokes it via
`/usr/bin/perl`; `ExifToolRunner.bundled(in: .main)` resolves it at runtime.

### Bundling exiftool

The engine already lives in `Rollkeeper/Resources/exiftool/` (currently **exiftool 13.55**),
so a fresh clone builds and runs without this step. Re-run it only to refresh/upgrade the
bundled engine from your installed Homebrew `exiftool`:

```bash
scripts/bundle-exiftool.sh
# or: scripts/bundle-exiftool.sh <dest-dir> <exiftool-libexec-path>
```

It copies the exiftool Perl script plus the required modules (`Image/ExifTool*` and
`File/RandomAccess.pm`) into the layout exiftool expects and writes `VERSION.txt` /
`README.txt` alongside.

### Distribution (codesign / notarize)

Producing a signed, notarized DMG requires your own Developer ID certificate and
`notarytool` credentials. See [`BUILD.md`](BUILD.md) for the exact steps.

## Using the app

1. **Open a folder** (a roll), multiple files, or a single file. Rollkeeper reads existing
   tags + GPS on load (from the sidecar if present, else the embedded original — so legacy
   tags surface), so override badges reflect the real state of each file.
2. **Pick defaults** — film, camera, lens, format, process, scanner, lab — from the
   dropdowns in the tags sidebar, then **Apply to whole roll**. Dropdowns are the fast path;
   free typing is
   allowed. Applying defaults leaves existing per-frame overrides intact.
3. **Navigate the filmstrip** (arrow keys), select a frame, and change a field (commonly
   the **lens**) to **override** just that frame. Overridden frames get an **override
   badge**; "Reset to roll default" clears one frame, and **Clear all overrides** resets
   every frame to the roll default.
4. **GPS (optional)** — paste/type decimal `lat, long` or drop a MapKit pin. GPS can apply
   to the whole roll/selection or be set per frame, mirroring the tag fields.
5. **Copyright (optional)** — artist/copyright (and optional notes) as roll-level defaults.
6. **Write metadata** — runs exiftool off the main thread with a progress bar and per-file
   status; per-file exit codes are validated before reporting success.

## What it writes

Into each frame's sidecar (`<file>.ext.xmp`), for every owned hierarchy entry — `film/`,
`camera/`, `lens/`, `format/`, `process/`, `scanner/`, `lab/` — Rollkeeper writes a
coordinated **four-tag set** so digiKam DB
sync, flat-keyword views, and other apps (Lightroom/Bridge/Photos) all see the tags:

- `XMP-digiKam:TagsList` (slash-separated)
- `XMP-lr:HierarchicalSubject` (**pipe**-separated)
- `XMP-microsoft:LastKeywordXMP` (slash-separated)
- `XMP-dc:Subject` (flat leaf only)

GPS is written as XMP GPS (`XMP:GPSLatitude` / `XMP:GPSLongitude`, signed decimals).
Optional copyright/artist/notes map to `Artist`/`XMP-dc:Creator`, `Copyright`/`XMP-dc:Rights`,
and `XMP-dc:Description`.

Writes use a **scoped clear-then-set**: only the branches Rollkeeper owns
(`film/`, `camera/`, `lens/`, `format/`, `process/`, `scanner/`, `lab/`) are cleared and
re-added, so unrelated digiKam tags (e.g. `people/`, `places/`) are preserved. Each write is idempotent and
order-independent. See [`exif-tagger-plan.md`](exif-tagger-plan.md) §5 for the full
strategy. (The original `tag-roll.sh` wrote only `TagsList`; Rollkeeper fixes that.)

## Configuration

Gear lists (cameras, lenses, films grouped by brand, formats, processes, scanners, labs)
plus the default artist/copyright live in:

```
~/Library/Application Support/com.yannickschuchmann.rollkeeper/config.json
```

It is **seeded on first run** and editable via the **Settings pane** — no code edits
needed to change your gear. The JSON schema is documented in
[`exif-tagger-plan.md`](exif-tagger-plan.md) §4.

## Project structure

| Path | What it is |
|---|---|
| `Rollkeeper.xcodeproj` | The GUI app project — open this in Xcode. |
| `Rollkeeper/Rollkeeper/` | SwiftUI app sources: `AppModel`, `ContentView`, `FilmstripView`, `PreviewView`, `TagsSidebar`, `GPSPopover`, `SettingsView`, `ThumbnailService`, entitlements/Info.plist. |
| `Rollkeeper/Resources/exiftool/` | Bundled exiftool (Perl script + `Image/ExifTool*` + `File/RandomAccess.pm`) + version/license. |
| `RollkeeperCore/` | Testable Swift package — pure logic + process layer: `Model`, `ExifCommandBuilder`, `MetadataReader`, `ExifToolRunner`, `FileSelection`, `Config`, `Coordinators`. The app target depends on this as a local package. |
| `scripts/bundle-exiftool.sh` | (Re)bundles exiftool into `Rollkeeper/Resources/exiftool/`. |
| `BUILD.md` | Build, codesign, notarize, and distribution notes. |
| `exif-tagger-plan.md` | The full design spec (goal/scope, architecture, exiftool integration, UI flow, decisions). |
| `tag-roll.sh` | The original script Rollkeeper replaces (kept for reference). |

## Running the tests

```bash
cd RollkeeperCore
swift build
swift test                                  # hermetic unit tests

# Optional end-to-end tests against the REAL bundled exiftool:
RK_EXIFTOOL="$PWD/../Rollkeeper/Resources/exiftool/exiftool" swift test
```

Tests focus on `ExifCommandBuilder` (the crux): four-tag emission, scoped clear-then-set
with pre-existing owned and foreign tags, per-frame override → effective set, GPS args, and
grouping of files that share an identical effective set. The live integration tests prove
the clear-then-set is idempotent and preserves foreign tags (e.g. `people/`). **Integration
tests are skipped when `RK_EXIFTOOL` is unset.**

## Status & non-goals

Implemented: **Phase 1** (folder select, gear dropdowns, read existing metadata, bulk
four-tag write), **Phase 2** (filmstrip navigation, per-frame overrides, thumbnails/preview),
**Phase 3** (GPS — paste coords + MapKit pin, roll/selection/per-frame), **Phase 4**
(copyright/artist/notes, Settings pane + persisted config).

**Pending — Phase 5:** universal Release build, bottom-up codesign, notarize, DMG.
Intentionally not automated; it needs your Developer ID cert and `notarytool` credentials.
Hardened-runtime + entitlements scaffolding is in place. See [`BUILD.md`](BUILD.md).

Explicit **non-goals** (to keep the tool small): not a photo manager, browser, or RAW
editor (digiKam already does that); no image editing/cropping/color/export; no cloud, sync,
accounts, telemetry, or auto-update; no RAW/DNG; no video, scanning, or negative inversion;
no generic "tag anything" UI — the tag vocabulary is a small fixed set. See
[`exif-tagger-plan.md`](exif-tagger-plan.md) §1.
