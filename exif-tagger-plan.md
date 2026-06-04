# Rollkeeper — Implementation Plan

_Last updated: 2026-06-03_

**App name:** Rollkeeper · **Bundle id:** `com.yannickschuchmann.rollkeeper`

A focused, native macOS GUI to replace the `tag-roll.sh` script for tagging scanned analog 35mm photos with EXIF/XMP metadata that digiKam understands.

> **Implementation status (2026-06-03): Phases 1–4 implemented and building.** SwiftUI app
> (`Rollkeeper.xcodeproj`) + a `RollkeeperCore` Swift package (pure logic + process layer) with
> 21 unit tests + 2 live-exiftool integration tests, all passing. exiftool 13.55 bundled. Phase 5
> (codesign/notarize/DMG) is left for the user — see `BUILD.md`.

---

## 1. Goal & Scope

### Goal
Replace `scripts/tag-roll.sh` with a small, fast, native macOS app that lets a film photographer tag a scanned roll (folder), a multi-file selection, or a single file with metadata picked from **dropdowns of fixed values** (2 cameras, a fixed lens set, favorite films, formats). Core workflow: **set the whole roll to one default lens/film/camera in one go, then navigate frame-by-frame and override the lens (or other fields) on individual frames.** Plus a simple way to set GPS for the roll.

### In scope
- Folder / multi-file / single-file selection.
- Bulk-set the digiKam keyword hierarchy (`film/`, `camera/`, `lens/`, `format/`) by writing the **full four-tag set** — `XMP-digiKam:TagsList`, `XMP-lr:HierarchicalSubject`, `XMP-microsoft:LastKeywordXMP`, and flat `XMP-dc:Subject` (leaf) — so digiKam DB sync, flat-keyword views, and other apps (Lightroom/Bridge/Photos) all see the tags. (The original `tag-roll.sh` only wrote `TagsList`; this fixes that latent bug.)
- Write to **XMP sidecars** (`image.ext.xmp`) — never modify the original scan. Taggable scans are TIFF/JPEG only (`.tif/.tiff/.jpg/.jpeg`); no DNG/RAW.
- Read existing metadata on load (sidecar if present, else embedded) so the UI reflects current file state and writes are computed from it.
- Per-frame override of the lens (and optionally other fields).
- GPS (written as XMP GPS into the sidecar): paste decimal coords (floor) and a MapKit pin (ceiling).
- Optional: copyright/artist, notes, persisted gear lists.
- Bundled `exiftool` (no Homebrew dependency). Universal (Intel + Apple Silicon), codesigned, notarized.

### Explicit non-goals (keep it un-bloated)
- **Not** a photo manager, browser, or RAW editor — digiKam already does that.
- **No** image editing, cropping, color, or export.
- **No** cloud, sync, accounts, telemetry, or auto-update server.
- **No** support for arbitrary metadata schemas or a generic "tag anything" UI. The tag vocabulary is intentionally a small fixed set.
- **No** writing of metadata standards beyond what digiKam reads (no IPTC mapping editor, no plugins).
- **No** video, no scanning/acquisition, no negative inversion.

When a feature request arrives, the test is: _does it serve "tag a roll of film scans for digiKam, fast"?_ If not, decline.

---

## 2. Recommended Stack & Rationale

**Native Swift + SwiftUI, shelling out to a bundled `exiftool` Perl script (sidecar) via `Process`, invoked with the system `/usr/bin/perl`.**

Why:
- macOS-only target removes the only real reason to pick a cross-platform framework.
- SwiftUI gives native folder/multi/single file pickers (`fileImporter` / `NSOpenPanel`), native list+detail navigation, free universal binaries, smallest footprint, and the smoothest Xcode codesign + notarize path.
- Built-in **MapKit** (GPS pin) and **QuickLookThumbnailing** (filmstrip previews) — no third-party deps.
- `Process`/`NSTask` shells to `exiftool` trivially; one invocation can take a whole folder or a file list.

### Alternatives considered and rejected

| Option | Verdict | Why rejected |
|---|---|---|
| **Swift + SwiftUI** (chosen) | ✅ Strongly recommended | Native pickers, MapKit, QuickLook, free universal binary, cleanest notarize. |
| Tauri (Rust + web UI) | 2nd | Sidecar codesign friction, more moving parts, web UI feels less native for a tiny tool. |
| Rust egui | No | Non-native feel; reinvents file pickers/map/thumbnails. |
| Python + PySide | No | Easy to write, painful to notarize (large bundles, `base_library.zip` notarization failures). |
| Electron | No | Bloated; antithetical to the "not bloated" ethos. |

### Metadata engine: keep `exiftool` — do NOT replace with a native lib
Only `exiftool` reliably reproduces the exact digiKam keyword set — `XMP-digiKam:TagsList`, `XMP-lr:HierarchicalSubject`, `XMP-microsoft:LastKeywordXMP`, and `XMP-dc:Subject` — with the serialization digiKam expects, and reads them back consistently (`-j`).

| Native lib evaluated | Why rejected |
|---|---|
| Swift ImageIO / `CGImageMetadata` | Drops custom XMP namespaces; would require reverse-engineering digiKam's serialization. |
| `rexiv2` (gexiv2/Exiv2) | Capable but heavy native dependency chain; awkward to bundle and codesign. |
| `little_exif`, `kamadak-exif` | No / insufficient XMP write. |
| `libexif` | EXIF only, no XMP. |

---

## 3. Architecture Overview

Small, single-window SwiftUI app. Suggested modules:

| Module | Status | Responsibility |
|---|---|---|
| `FileSelection` | ✅ | Folder / multi-file / single-file pickers; discover taggable images in a folder; produce an ordered list of file URLs. Taggable set: `.tif/.tiff/.jpg/.jpeg` only (no DNG/RAW). Each frame maps to its sidecar `<file>.xmp`. |
| `Roll` / `Frame` data model | ✅ | The roll's default tag set + per-frame override deltas + **read-in existing state** (see §4). |
| `MetadataReader` | ✅ | On load, runs ONE `exiftool -j` (JSON) invocation reading the four keyword tags + GPS. Reads the **sidecar if present, else the embedded original** (so legacy tags written by `tag-roll.sh` still surface); populates the model so the UI reflects current state and the scoped clear-then-set knows what `film/ camera/ lens/ format/` items already exist. |
| `ExifCommandBuilder` | ✅ | Pure function: effective tag set per file → array of `exiftool` argument strings (emits the full four-tag set per hierarchy entry; computes a scoped clear-then-set, see §5). No I/O. Unit-testable. **Fully unit-tested (12 tests) + live-exiftool integration tests.** |
| `ExifToolRunner` | ✅ | Process layer. Locates bundled `exiftool`, invokes via `/usr/bin/perl`, streams output, parses progress/errors. One invocation per batch (no long-lived process — see §5). |
| `ThumbnailService` | ✅ | `QLThumbnailGenerator` for filmstrip; ImageIO downsampling for the large preview; mtime+path cache. |
| `GPSPicker` | ✅ | Decimal-coords text entry + MapKit pin; converts to signed lat/long. (`GPSPopover`) |
| `ConfigStore` | ✅ | Loads/saves fixed gear lists (cameras, lenses, films, formats) + artist/copyright defaults from Application Support JSON. |
| `WriteCoordinator` | ✅ | Orchestrates: for each file compute its **effective** tag set (roll defaults + that frame's overrides), then build ONE self-contained idempotent, order-independent write per file (scoped clear-then-set). Group files sharing an identical effective set into a single exiftool invocation. Run, report progress, surface results/errors. |

Threading: all `exiftool` invocations and thumbnail generation run **off the main thread**; results marshalled back to the UI.

---

## 4. Data Model

```swift
struct TagSet {              // the digiKam TagsList hierarchy values
    var film: String?        // -> film/<film>
    var camera: String?      // -> camera/<camera>
    var lens: String?        // -> lens/<lens>
    var format: String       // -> format/<format>, default "35mm"
}

struct FrameOverride {       // deltas only; nil means "inherit roll default"
    var film: String?        // any of the four tag fields can be overridden
    var camera: String?
    var lens: String?        // most common override in practice
    var format: String?
    var gps: GPSLocation?    // GPS is also a per-frame-capable override (see §7)
    var note: String?
}

struct Frame: Identifiable {
    let id: UUID
    let url: URL
    var override: FrameOverride
}

struct GPSLocation {
    var latitude: Double       // signed decimal
    var longitude: Double
}

struct Roll {
    var frames: [Frame]
    var defaults: TagSet       // applied to every frame
    var gps: GPSLocation?      // roll-level default location (overridable per frame)
}
```

### Loading existing state
On folder/multi/single selection, `MetadataReader` runs one `exiftool -j` pass reading the four keyword tags + GPS for all files (sidecar if present, else the embedded original — so legacy `tag-roll.sh` tags still surface). This populates the model so: the UI shows the current tags, each frame's **override badge derives from real file state**, and the write step (§5) knows which `film/ camera/ lens/ format/` items already exist in the sidecar so it can scope its clear-then-set. This is Phase 1/2 work, not optional.

### Effective tags for a frame (drives the write)
`effective(frame) = roll.defaults` with any non-nil fields of `frame.override` taking precedence. The override dict stores **only deltas** — this is purely the **in-memory UI representation** (an "unchanged" frame shows no badge; a "reset" just clears the override). It does **NOT** drive the write strategy: the `WriteCoordinator` materialises the full effective tag set per file and emits one idempotent, order-independent write (§5). The delta model never produces `-=`/`+=` args.

### Config schema (`~/Library/Application Support/<bundle-id>/config.json`)

Seeded with the user's actual gear. The dropdown values are the full strings; everything after the `/` becomes the `film/…`, `camera/…`, etc. TagsList value. Films are grouped by brand so the film dropdown can render clean sections (the group label is UI-only and is **not** part of the written value).

```json
{
  "cameras": [
    "Praktica MTL5",
    "Praktica MTL3"
  ],
  "lenses": [
    "Carl Zeiss Jena Pancolar MC 50mm f/1.8",
    "Carl Zeiss Jena Pancolar 50mm f/1.8",
    "Carl Zeiss Jena Sonnar MC 135mm f/3.5",
    "Pentacon MC Auto 29mm f/2.8"
  ],
  "filmGroups": [
    { "brand": "CineStill",       "films": ["CineStill 800T", "CineStill 400D", "CineStill 50D"] },
    { "brand": "Kodak",           "films": ["Kodak Gold 200", "Kodak UltraMax 400", "Kodak Portra 160", "Kodak Portra 400", "Kodak Portra 800", "Kodak Ektar 100", "Kodak ColorPlus 200", "Kodak Tri-X 400"] },
    { "brand": "Ilford",          "films": ["Ilford HP5 Plus 400", "Ilford Delta 3200", "Ilford XP2 Super 400", "Ilford FP4 Plus 125", "Ilford Pan F Plus 50"] },
    { "brand": "Kono",            "films": ["Kono Rollo Retro 400"] },
    { "brand": "Wolfen",          "films": ["Wolfen NC500"] },
    { "brand": "Silbersalz",      "films": ["Silbersalz35 250D", "Silbersalz35 500T"] },
    { "brand": "Film Onehundred", "films": ["Film Onehundred 100"] }
  ],
  "formats": ["35mm"],
  "artist": "Yannick Schuchmann",
  "copyright": "© Yannick Schuchmann",
  "keepBackups": false
}
```
The dropdowns are populated from this file. Editing gear no longer requires editing code (replaces the hardcoded script args). Ship this config on first run; expose it via the Settings pane (Phase 4).

---

## 5. exiftool Integration Details

### Bundling layout (no Homebrew)
Bundle the `exiftool` Perl **script** plus its modules under the app's resources:

```
YourApp.app/Contents/Resources/exiftool/
├── exiftool                 # the Perl script
└── lib/Image/ExifTool/...   # all Perl modules
```
Invoke with the system universal Perl — **no native lipo needed**:

```bash
/usr/bin/perl <Resources>/exiftool/exiftool <args...>
```
Locate the script via `Bundle.main.url(forResource:)`. Never fetch at runtime (avoids Gatekeeper/quarantine on downloaded binaries). Include exiftool's license text in the app (see §11).

### The four keyword tags (write ALL of them)
For each hierarchy entry the builder writes a coordinated **four-tag set** — not just `TagsList`. digiKam DB sync, flat keyword views, and other apps (Lightroom/Bridge/Photos) each rely on a different one. Note the separators differ:

| Tag | Value form | Separator |
|---|---|---|
| `XMP-digiKam:TagsList` | `film/Portra 400` | slash `/` |
| `XMP-lr:HierarchicalSubject` | `film\|Portra 400` | **pipe `\|`** (NOT slash) |
| `XMP-microsoft:LastKeywordXMP` | `film/Portra 400` | slash `/` |
| `XMP-dc:Subject` | `Portra 400` | flat **leaf only** |

The `ExifCommandBuilder` emits this four-tag set for each of film/camera/lens/format. (Recommended: confirm exact serialization against a real digiKam test file, but writing all four is the safe, standard recipe digiKam round-trips.)

### Write strategy: compute-final clear-then-set (NOT `-=`/`+=` deltas)
Rather than mutate lists with `+=`/`-=`, each file gets ONE self-contained write of its full **effective** tag set. Why not deltas:
- `-=` requires an **exact, case-sensitive, whole-value** match and silently no-ops if the value is absent → can leave BOTH the default and the override in the list.
- The two-pass model assumes the roll default was physically written before any override `-=` runs, but the UI lets you override a frame independently — that ordering invariant is unguarded and fragile.
- `+=` does **not** dedup → re-running "Apply to whole roll" duplicates every tag.

Strategy: for each file, compute its effective tag set (roll defaults + that frame's overrides), then **clear the items Rollkeeper owns and re-add the effective ones**. A blanket `TagsList=` wipe would destroy unrelated digiKam tags (people/places), so the builder scopes removal to only the branches it owns (`film/`, `camera/`, `lens/`, `format/`): using the existing items read on load (§4), it removes just those owned entries and re-adds the effective ones. The same clear+set applies to all four tags (`HierarchicalSubject` with `|`; `dc:Subject` is leaf-only, so it manages only the leaf values it owns). Each write is idempotent and order-independent.

**Per-file write** (effective set = film Portra 400 / camera Praktica MTL5 / lens Sonnar 135mm / format 35mm; assume a pre-existing `people/Alice` tag is left untouched). The write **targets the sidecar** `frame_017.tif.xmp` — the original `.tif` is never touched (see "Sidecar mode" below):
```bash
# Step A — remove ONLY the owned branches that already exist in the sidecar (read on load).
# Step B — add the effective four-tag set for each field (film/camera/lens/format).
# camera/ and format/ entries omitted for brevity. A pre-existing people/Alice stays untouched.
/usr/bin/perl .../exiftool \
  -XMP-digiKam:TagsList-="lens/Carl Zeiss Jena Pancolar MC 50mm f/1.8" \
  -XMP-lr:HierarchicalSubject-="lens|Carl Zeiss Jena Pancolar MC 50mm f/1.8" \
  -XMP-microsoft:LastKeywordXMP-="lens/Carl Zeiss Jena Pancolar MC 50mm f/1.8" \
  -XMP-dc:Subject-="Carl Zeiss Jena Pancolar MC 50mm f/1.8" \
  -XMP-digiKam:TagsList+="film/Portra 400" -XMP-lr:HierarchicalSubject+="film|Portra 400" \
  -XMP-microsoft:LastKeywordXMP+="film/Portra 400" -XMP-dc:Subject+="Portra 400" \
  -XMP-digiKam:TagsList+="lens/Carl Zeiss Jena Sonnar MC 135mm f/3.5" \
  -XMP-lr:HierarchicalSubject+="lens|Carl Zeiss Jena Sonnar MC 135mm f/3.5" \
  -XMP-microsoft:LastKeywordXMP+="lens/Carl Zeiss Jena Sonnar MC 135mm f/3.5" \
  -XMP-dc:Subject+="Carl Zeiss Jena Sonnar MC 135mm f/3.5" \
  -overwrite_original \
  /path/to/roll/frame_017.tif.xmp
```
exiftool creates the `.xmp` if it doesn't exist and updates it in place otherwise; `-overwrite_original` suppresses the `.xmp_original` backup on re-writes. Files that share an identical effective set are grouped into one invocation (multiple sidecar path args). There is no separate "default" vs "override" pass — every file just gets its computed-final write.

### GPS
Because Rollkeeper writes **sidecars** (no EXIF block), GPS is written as **XMP GPS**. Simplest robust form: write **signed decimals** — exiftool derives the N/S/E/W refs from the sign:
```bash
-XMP:GPSLatitude=51.48 -XMP:GPSLongitude=-0.006   # written into frame.tif.xmp
```
GPS is typically one location for the whole roll → "Set GPS for entire selection" mirrors the bulk model (but is also settable per frame, §7).

### Copyright / notes (optional)
> Shooting **date is out of scope** — the scans already carry it (user decision). No `-DateTimeOriginal` handling.
```bash
-Artist="Yannick Schuchmann" -XMP-dc:Creator="Yannick Schuchmann"
-Copyright="© ..." -XMP-dc:Rights="© ..."
-XMP-dc:Description="<note>"               # optional shooting notes
```

### Sidecar mode (decided)
Rollkeeper writes **XMP sidecars** (`image.ext.xmp`, e.g. `Roll0445_017.tif.xmp`) — the **decided mode** (§12.9). The original scan is **never modified**, which is the right safety posture given irreplaceable scans and no backups. digiKam has first-class sidecar support; the user must have digiKam set to read (and ideally write) sidecars for the tags to surface there. Naming follows digiKam's default `filename.ext.xmp` convention. exiftool writes sidecars trivially by targeting the `.xmp` path. (Embedded-in-original mode was considered and rejected for this workflow; not building it keeps the app focused.)

### Backups & safety
Sidecar mode makes this largely moot — **the irreplaceable original is never touched**, so a buggy command or crash can at worst corrupt a regenerable `.xmp`, never the scan.
- `-overwrite_original` is used so re-writes don't litter `.xmp_original` files. `keepBackups` (config, default `false`) is retained only as a future escape hatch and is off.
- Baseline robustness (still worth doing): **per-file exit-code validation before reporting success**, and show a clear confirm + the exact tag changes before writing. The dropdowns make malformed input unlikely.

### Performance
- **One invocation per batch** (per group of files sharing an effective tag set), not one process per image — exiftool accepts a folder or multiple file paths, so Perl startup cost is amortised and irrelevant.
- A long-lived `-stay_open` process is **not** planned: do not build it unless profiling proves a need — it adds stateful complexity against the not-bloated ethos.
- Use `-progress` to parse per-file progress for the progress bar.

---

## 6. UI / UX Flow

Single window, three regions:

```
┌──────────────────────────────────────────────────────────┐
│  [ Open Folder ]  [ Open Files… ]      roll: 36 frames    │
├───────────────┬──────────────────────────┬───────────────┤
│  Filmstrip    │   Preview (downsampled)   │  Tags sidebar │
│  (thumbs,     │   of selected frame       │  Film   ▼     │
│   scrollable, │                           │  Camera ▼     │
│   ↑↓ select)  │                           │  Lens   ▼     │
│               │                           │  Format ▼     │
│  ● override   │                           │  ──────────   │
│    badge on   │                           │  [Apply to    │
│    edited     │                           │   whole roll] │
│    frames     │                           │  [Override    │
│               │                           │   this frame] │
├───────────────┴──────────────────────────┴───────────────┤
│  GPS ▸   Copyright ▸           [ Write metadata ]   ▓▓▓░ │
└──────────────────────────────────────────────────────────┘
```

Core workflow:
1. Open a folder (roll), multiple files, or one file. Existing tags/GPS are read in (§4) so badges reflect real file state.
2. Pick **defaults** (film/camera/lens/format) in the sidebar → **Apply to whole roll**. This sets `roll.defaults` and **leaves existing per-frame `FrameOverride`s intact**; a separate **"Clear all overrides"** action resets every frame to the roll default.
3. Navigate the filmstrip (arrow keys), select a frame, change its **lens** (or other field) → **Override this frame**. An override badge marks edited frames; a "Reset to roll default" clears that frame's override.
4. Optionally open GPS / Copyright panels (roll-level defaults).
5. **Write metadata** → progress bar + per-file status. Result toast with error list if any.

Keep the chrome minimal — no toolbars full of rarely-used buttons. Dropdowns are the primary input; free typing is allowed but the fixed lists are the fast path.

---

## 7. GPS Feature

Two tiers, both backed by the same `GPSLocation`:

- **Floor (MVP): paste/type decimal `lat, long`.** Trivial, fully offline. Parse into signed decimals.
- **Ceiling: MapKit pin.** A draggable annotation on a `Map`; dragging updates `GPSLocation`. Pin logic is local; only map tiles need network. Optional `CLGeocoder` place-name search to drop the pin.

**Scope, like the tag fields (user decision):** GPS can be applied to the whole roll, a multi-file selection, **or** a single frame. The roll carries a default location; a frame can override it. No list mechanics needed for GPS (coords are plain values, not list items) — just set the GPS tags on whichever files are in scope.

Mapping to exiftool (apply to whatever files are in scope — roll, selection, or one frame). Since Rollkeeper writes sidecars, GPS goes in as **XMP GPS** with signed decimals (exiftool derives the refs):
```bash
-XMP:GPSLatitude=<signed-lat> -XMP:GPSLongitude=<signed-long>   # into <file>.xmp
```

---

## 8. Thumbnails / Preview

Film scans are large TIFF/JPEG — **never load full resolution.** Taggable file set is `.tif/.tiff/.jpg/.jpeg` (no DNG/RAW).

- **Filmstrip thumbnails:** `QLThumbnailGenerator` (`QuickLookThumbnailing`) on a background thread; request low-quality then high-quality tiers.
- **Larger preview pane:** ImageIO downsampling — `CGImageSourceCreateThumbnailAtIndex` with `kCGImageSourceThumbnailMaxPixelSize` + `kCGImageSourceCreateThumbnailFromImageAlways`. Decodes only the downsampled version → fast and low-memory even on 100 MB TIFFs.
- **Cache** thumbnails keyed by `path + mtime`. (Writes go to the sidecar, so the scan's mtime is unaffected — thumbnail caches stay valid across tagging.)

---

## 9. Build, Codesign, Notarize, Distribute

- **Universal binary:** Xcode produces a universal app binary by default (arm64 + x86_64). For the **system-Perl path** (MVP), bundling only the exiftool *script* (`.pl`/`.pm` are data) + using the system universal `/usr/bin/perl` avoids any native `lipo` work. This "no lipo" claim holds ONLY for that path — a future **bundled standalone exiftool** (see §11 / I1) is a Mach-O executable needing real universal/lipo handling and signing.
- **Codesign bottom-up:** the exiftool `.pl` script and `.pm` modules are **data** (not signed). Any compiled XS modules or bundled-Perl Mach-O binaries must be signed **bottom-up first**, then the app bundle, each with **hardened runtime + secure timestamp**. Avoid `--deep`.
- **Entitlements (named explicitly):**
  - *MVP system-Perl path:* hardened runtime; executing the out-of-bundle platform `/usr/bin/perl` from a hardened-runtime app must be **verified in testing** (it may need no extra entitlement, or `com.apple.security.cs.allow-dyld-environment-variables` depending on how Perl is invoked).
  - *Bundled-Perl path:* will likely need `com.apple.security.cs.disable-library-validation` (and possibly `com.apple.security.cs.allow-unsigned-executable-memory` / `com.apple.security.cs.allow-jit` depending on the Perl build).
  - If sandboxed later, add user-selected-file read/write + (for MapKit) network entitlements — but a non-sandboxed Developer ID app is simpler for this tool.
- **Notarize the container** (`.app` inside a DMG or PKG) with `notarytool`; staple the ticket. Do not try to notarize the CLI itself.
- **Distribute** as a signed, notarized **DMG**. No auto-updater.

---

## 10. Phased Milestones (MVP-first)

| Phase | Status | Deliverable | Notes |
|---|---|---|---|
| **1 — MVP** | ✅ Done | Folder select + 4 dropdowns + **read existing metadata (`-j`)** + **bulk write of the full four-tag set via bundled exiftool**, using the scoped clear-then-set strategy. | Includes `MetadataReader`, `ExifCommandBuilder` (four tags + clear-then-set), `ExifToolRunner`, bundled exiftool (13.55), per-group exit-code validation, basic window. This is the whole point — ship it first. (Note: this corrects `tag-roll.sh`, which only wrote `TagsList`.) Verified end-to-end against live exiftool. |
| **2 — Override** | ✅ Done | Filmstrip navigation + per-frame override of **any** field (lens/camera/film/format) + thumbnails/preview; override badges derived from the read-in file state. | Adds `ThumbnailService`, `Frame`/override model, "Clear all overrides". Arrow-key nav on preview. |
| **3 — GPS** | ✅ Done | Paste-coords floor, then MapKit pin ceiling; applicable to roll, selection, or single frame. | `GPSPicker` (`GPSPopover`): decimal parse + tap-to-pin Map + per-frame toggle. |
| **4 — Extras** | ✅ Done | Copyright/artist + optional notes; **Settings pane + persisted config** for gear lists. | `ConfigStore` seeds & persists; Settings pane edits cameras/lenses/formats/defaults. No date handling (out of scope). |
| **5 — Ship** | ☐ Not done | Universal build, bottom-up codesign, notarize, DMG. | Per §9. **Intentionally not automated — needs the user's Developer ID cert + notarytool credentials.** Hardened-runtime + entitlements scaffolding is in place; see `BUILD.md` for the exact steps. |

Keep Phase 1 tight: a single screen that does exactly what the script does, no more.

---

## 11. Risks & Gotchas

- **exiftool licensing:** dual-licensed same-as-Perl (Artistic-1.0-Perl OR GPL-1.0-or-later). Free to bundle/redistribute even in a closed app because it's invoked as a separate binary, not linked. **Include its license text** in the app.
- **System `/usr/bin/perl` deprecation:** system Perl ships and is universal on current macOS (Sonoma/Sequoia), so the MVP is fine — but Apple has **deprecated** bundled scripting runtimes, and a future macOS may omit Perl, with **no auto-updater** to push a fix. Migration path: bundle the official standalone exiftool macOS package (or a minimal Perl). Tradeoff: that is a Mach-O executable → it needs real universal/lipo handling and signing, so the plan's "no lipo needed" claim holds **only for the system-Perl path**.
- **Codesign / entitlements (see §9):** `.pl`/`.pm` are data (unsigned); compiled XS / bundled-Perl Mach-O binaries are signed bottom-up first with hardened runtime + secure timestamp; avoid `--deep`. System-Perl execution from a hardened-runtime app must be verified in testing; a bundled-Perl path likely needs `com.apple.security.cs.disable-library-validation` (and possibly `allow-unsigned-executable-memory`/`allow-jit`).
- **Notarize the container** (.app in DMG/PKG) via `notarytool`, not the CLI.
- **First-run Gatekeeper/quarantine:** bundle exiftool inside the signed/notarized bundle; never download it at runtime.
- **Data safety:** resolved by **sidecar mode** (§5) — the irreplaceable scan is never modified; a bad write can at worst corrupt a regenerable `.xmp`. Still validate per-file exit codes before reporting success. (No-backup `keepBackups=false` is therefore low-risk.)
- **Large files:** always downsample for preview; never decode full-res TIFFs into memory.

---

## 12. Decisions

All questions are resolved.

1. **Sandbox vs. Developer ID** → **No sandbox.** Developer ID, non-sandboxed (simpler given we execute a bundled interpreter; no Mac App Store).
2. **Override fields beyond lens** → **Support all** (film/camera/lens/format per frame).
3. **Default backup behavior** → **No backup.** `keepBackups` defaults `false`. Low-risk because sidecar mode (decision 9) never touches the original; `-overwrite_original` keeps `.xmp` re-writes clean.
4. **Date handling** → **Skip.** Scans already carry the date; no `DateTimeOriginal` feature.
5. **Filename / frame ordering** → **Skip.** Files already follow a pattern; just sort by name.
6. **GPS granularity** → Same model as the tag fields: a roll/selection default, but also settable on multiple files or a single frame.
7. **Gear lists** → Seeded into the config in §4 (2 Praktica bodies, 4 lenses, the grouped film list, format `35mm`).
8. **App name / bundle id** → **Rollkeeper**, `com.yannickschuchmann.rollkeeper`. Config lives at `~/Library/Application Support/com.yannickschuchmann.rollkeeper/config.json`.

9. **Write target** → **Sidecar `.xmp`** (`image.ext.xmp`). Never modifies the original scan; GPS written as XMP GPS. The user must have digiKam set to read sidecars. This also resolves the no-backup safety question.
10. **DNG/RAW handling** → **Out of scope.** Taggable set is `.tif/.tiff/.jpg/.jpeg` only.
11. **Per-file safety net** → per-file exit-code validation before reporting success (cheap; kept regardless).
