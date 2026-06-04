# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

Rollkeeper is a native macOS (SwiftUI) app for tagging scanned 35mm film photos with the
[digiKam](https://www.digikam.org/) keyword hierarchy. It writes **XMP sidecars**
(`<file>.ext.xmp`) by shelling out to a **bundled exiftool** — it never modifies the
original scan. Taggable files are TIFF and JPEG only.

The design spec is [`exif-tagger-plan.md`](exif-tagger-plan.md); section references in the
code comments (e.g. "§5", "finding #9") point there. Read it for the full rationale behind
the write strategy.

## Commands

```bash
# Build the GUI app headlessly
xcodebuild -project Rollkeeper.xcodeproj -scheme Rollkeeper \
  -configuration Debug -destination 'platform=macOS' build CODE_SIGNING_ALLOWED=NO

# Core logic: build + test (hermetic unit tests, no exiftool needed)
cd RollkeeperCore && swift build && swift test

# Run a single test
cd RollkeeperCore && swift test --filter ExifCommandBuilderTests

# Optional: run the gated integration tests against the REAL bundled exiftool
cd RollkeeperCore && RK_EXIFTOOL="$PWD/../Rollkeeper/Resources/exiftool/exiftool" swift test
```

Integration tests in `IntegrationTests.swift` are **skipped unless `RK_EXIFTOOL` is set** —
they prove the scoped clear-then-set is idempotent and preserves foreign tags against a live
exiftool. Most logic work only needs the hermetic `swift test`.

Requires Xcode 16.2+, macOS 14+ deployment target, system Perl at `/usr/bin/perl`.

## Architecture

The codebase is split into two targets with a deliberate boundary:

- **`RollkeeperCore/`** — a local Swift package holding all pure logic + the process layer.
  Has no SwiftUI/AppKit dependency, so it is unit-testable in isolation.
- **`Rollkeeper/Rollkeeper/`** — the SwiftUI app. `AppModel` (an `@MainActor ObservableObject`)
  is the only bridge: it owns `@Published` UI state and calls into Core off the main thread.

The app target depends on Core as a local package. **Put logic in Core, not in views or
AppModel.** AppModel orchestrates and holds UI state; it should not contain tag/write logic.

### The data model (`Model.swift`)

- A `Roll` has roll-level `defaults: TagSet` + `gps`, and a list of `Frame`s.
- Each `Frame` carries a `FrameOverride` (per-field deltas; `nil` = inherit roll default)
  plus `existingOwned`/`existingGPS` — the on-disk state read at load time.
- `roll.effective(frame)` = defaults with non-nil override fields winning. This is the
  single source of truth for what gets written; overrides never drive the write directly.
- `roll.isDirty(frame)` compares the effective set against `existingOwned`/`existingGPS`.

### The write strategy (`ExifCommandBuilder.swift`) — the crux

This is the most important and most-tested code. `ExifCommandBuilder.arguments(...)` is a
**pure** function: effective TagSet + existing-owned tags + GPS + extras → an exiftool argv
array (no I/O). Two invariants drive everything:

1. **Four coordinated tags per hierarchy entry.** Every `film/`, `camera/`, `lens/`,
   `format/` (also `scanner/`, `lab/`) entry is written to all four of: `XMP-digiKam:TagsList`
   (slash), `XMP-lr:HierarchicalSubject` (**pipe** separator), `XMP-microsoft:LastKeywordXMP`
   (slash), `XMP-dc:Subject` (flat leaf only). The original `tag-roll.sh` wrote only TagsList;
   missing the others breaks digiKam DB sync / cross-app visibility.
2. **Scoped clear-then-set.** Only the owned branches present on the file at load
   (`existingOwned`) are removed (`-tag-=value`), then the effective set is re-added
   (`-tag+=value`). Foreign branches (`people/`, `places/`) are never touched. `dc:Subject`
   is the one leaky case (flat namespace, no branch prefix) — see the long comment in
   `arguments(...)` for why that's acceptable and self-correcting.

The owned branches are enumerated by `TagBranch`. To add a new owned tag dimension, extend
that enum and the `TagSet`/`FrameOverride`/`value(for:in:)` switches — the four-tag emission
and clear-then-set then cover it automatically.

`Roll.writeGroups()` deduplicates: frames whose full effective write (tags + existing-owned +
GPS + extras) is byte-identical are grouped into a single exiftool invocation. It keys on the
materialised argv (minus paths), so the grouping is always consistent with what gets written.

### Read path (`MetadataReader.swift` + `MetadataParsing`)

One `exiftool -j -G1 -n` pass reads the four keyword tags + GPS. `-n` is load-bearing: it
folds the GPS hemisphere ref into the coordinate sign (without it, southern/western coords
come back silently positive). Results are matched back to inputs **by array index**, not by
path — exiftool echoes one JSON object per input in order, and path normalisation
(relative/symlink/`//`) silently dropped files before. A genuine parse failure throws
`ReadError.noJSON` rather than returning `[:]` (which would let the next write skip the clear
and leave stale tags).

### Process layer (`ExifToolRunner.swift`)

Locates the bundled exiftool (`Resources/exiftool/exiftool`) and runs it via `/usr/bin/perl`,
synchronously. **Blocks the calling thread — always call off the main thread.** AppModel uses
`Task.detached` for both reads and writes; after a write it re-reads the sidecars to refresh
`existingOwned` from the *actual* on-disk state (robust to partial-failure groups), and uses a
monotonic `loadToken` so a stale read from a previously-opened folder can't clobber newer state.

### Config (`Config.swift` + `ConfigStore`)

Gear lists (cameras, lenses, films-by-brand, formats) + default artist/copyright live in
`~/Library/Application Support/com.yannickschuchmann.rollkeeper/config.json`, seeded on first
run and editable via the Settings pane. One-time seed migrations (e.g. adding new lenses to an
existing on-disk config without re-adding user-deleted ones) are gated by a UserDefaults flag
in `AppModel.init`.

## Conventions

- `normalize(_:)` (in `Model.swift`) trims whitespace and maps empty strings to `nil`. All
  `TagSet`/`FrameOverride`/`WriteExtras` inits run their string fields through it, so blank
  dropdowns/typing never create empty `film/` branches. Preserve this when adding fields.
- Builder output is **sorted/deterministic** for testability and stable diffs — keep it so.
- Core types are `Sendable`; reads/writes cross actor boundaries. Keep new Core types value
  types / `Sendable`.

## Bundled exiftool

`Rollkeeper/Resources/exiftool/` contains the exiftool Perl script + required modules under
`lib/` (`lib/Image/ExifTool*`, `lib/File/RandomAccess.pm`) — currently **13.55**. A fresh clone builds and
runs without re-bundling. To refresh from Homebrew exiftool: `scripts/bundle-exiftool.sh`.
The `.pl`/`.pm` files are data (not Mach-O), so no signing/lipo is needed on the system-Perl path.

## Status

Phases 1–4 implemented (folder/file select, four dropdowns + bulk write, filmstrip + per-frame
overrides, GPS, copyright/notes + Settings/config). **Phase 5 (codesign / notarize / DMG) is
not done** and is intentionally not automated — it needs the user's Developer ID. See
[`BUILD.md`](BUILD.md). Explicit non-goals: not a photo manager/browser/RAW editor, no editing,
no cloud/sync/telemetry, no RAW/DNG/video.
