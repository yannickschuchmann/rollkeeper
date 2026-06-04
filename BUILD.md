# Building Rollkeeper

Rollkeeper is a native macOS (SwiftUI) app that tags scanned 35mm film photos with
the digiKam keyword hierarchy via a bundled `exiftool`, writing XMP **sidecars**.

## Layout

```
Rollkeeper.xcodeproj/            # the GUI app project (open this in Xcode)
Rollkeeper/Rollkeeper/           # SwiftUI app sources (views, AppModel, ThumbnailService)
Rollkeeper/Resources/exiftool/   # bundled exiftool (Perl script + Image/ExifTool + File/RandomAccess)
RollkeeperCore/                  # Swift package: pure logic + process layer + unit tests
  Sources/RollkeeperCore/        #   Model, ExifCommandBuilder, MetadataReader, ExifToolRunner,
                                 #   FileSelection, Config/ConfigStore, Coordinators
  Tests/RollkeeperCoreTests/     #   unit tests (+ gated integration tests)
scripts/bundle-exiftool.sh       # copies exiftool into Rollkeeper/Resources/exiftool
```

The app target depends on `RollkeeperCore` as a **local Swift package** (so the pure
logic is unit-testable in isolation and the GUI just consumes it).

## Requirements

- Xcode 16.2+, macOS 14+ deployment target.
- System Perl at `/usr/bin/perl` (ships with macOS Sonoma/Sequoia).
- Homebrew `exiftool` installed **only to (re)bundle** the engine — it is NOT a
  runtime dependency once bundled.

## Build & run the GUI app

Open `Rollkeeper.xcodeproj` in Xcode and Run, or headlessly:

```bash
xcodebuild -project Rollkeeper.xcodeproj -scheme Rollkeeper \
  -configuration Debug -destination 'platform=macOS' \
  build CODE_SIGNING_ALLOWED=NO
```

The built `.app` contains `Contents/Resources/exiftool/exiftool` and runs it via
`/usr/bin/perl`. `ExifToolRunner.bundled(in: .main)` resolves it at runtime.

## Core logic: build & test

```bash
cd RollkeeperCore
swift build
swift test                                  # 21 hermetic unit tests
# Optional end-to-end tests against the REAL bundled exiftool:
RK_EXIFTOOL="$PWD/../Rollkeeper/Resources/exiftool/exiftool" swift test   # 23 tests
```

The most important tests cover `ExifCommandBuilder` (the pure crux): four-tag emission,
scoped clear-then-set with pre-existing owned + foreign tags, per-frame override → effective
set, GPS args, and grouping of files with identical effective sets. The gated integration
tests prove the scoped clear-then-set is idempotent and preserves foreign (e.g. `people/`)
tags against a live exiftool.

## (Re)bundling exiftool

The bundled engine lives in `Rollkeeper/Resources/exiftool/` in the layout exiftool expects:

```
exiftool/
├── exiftool                  # the Perl script (data, not signed)
├── lib/Image/ExifTool.pm
├── lib/Image/ExifTool/...    # all modules
└── lib/File/RandomAccess.pm  # required by ExifTool.pm
```

To refresh it from the installed Homebrew exiftool:

```bash
scripts/bundle-exiftool.sh
# or: scripts/bundle-exiftool.sh <dest-dir> <exiftool-libexec-path>
```

`VERSION.txt` and `README.txt` (exiftool license/readme) are written alongside.
Currently bundled: **exiftool 13.55**.

> Note: only `File/RandomAccess.pm` is needed beyond `Image/ExifTool*` for the read/write
> paths this app uses. The script resolves its modules from `$0/../lib` (verified).

## Config

On first run, `ConfigStore` seeds
`~/Library/Application Support/com.yannickschuchmann.rollkeeper/config.json`
with the gear lists from the plan (§4). Editable via the Settings pane.

## Phase 5 — Ship (NOT done; needs the user's Developer ID)

Phase 5 (universal build, bottom-up codesign, notarize, DMG) is intentionally **not**
automated — it requires the user's Developer ID Application certificate, an Apple ID /
App Store Connect API key for `notarytool`, and a Team ID. Steps for the user, per plan §9:

1. **Build universal Release**: Xcode produces arm64+x86_64 by default. The exiftool
   `.pl`/`.pm` are data (no `lipo` needed on the system-Perl path).
2. **Codesign** the `.app` with Developer ID, **hardened runtime + secure timestamp**,
   using `Rollkeeper.entitlements`. Avoid `--deep`. (The `.pl`/`.pm` are data and need no
   signing; if a future build bundles a Mach-O Perl, sign it bottom-up first.)
   ```bash
   codesign --force --options runtime --timestamp \
     --entitlements Rollkeeper/Rollkeeper/Rollkeeper.entitlements \
     --sign "Developer ID Application: <NAME> (<TEAMID>)" Rollkeeper.app
   ```
3. **Verify** that executing out-of-bundle `/usr/bin/perl` works under hardened runtime.
   If Gatekeeper blocks it, add `com.apple.security.cs.allow-dyld-environment-variables`
   to the entitlements and re-sign.
4. **Notarize** the container (DMG/PKG) with `notarytool`, then `xcrun stapler staple`.
5. **Distribute** the signed, notarized DMG.
```
