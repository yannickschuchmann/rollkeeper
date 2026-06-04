import XCTest
@testable import RollkeeperCore

final class ExifCommandBuilderTests: XCTestCase {

    // MARK: - Four-tag emission

    func testFourTagEmissionPerField() {
        let effective = TagSet(film: "Kodak Portra 400", camera: "Praktica MTL5",
                               lens: "Carl Zeiss Jena Sonnar MC 135mm f/3.5", format: "35mm")
        let args = ExifCommandBuilder.arguments(
            effective: effective, existing: .init(), sidecarPaths: ["/r/f.tif.xmp"])

        // film: all four tags, correct separators.
        XCTAssertTrue(args.contains("-XMP-digiKam:TagsList+=film/Kodak Portra 400"))
        XCTAssertTrue(args.contains("-XMP-lr:HierarchicalSubject+=film|Kodak Portra 400"))
        XCTAssertTrue(args.contains("-XMP-microsoft:LastKeywordXMP+=film/Kodak Portra 400"))
        XCTAssertTrue(args.contains("-XMP-dc:Subject+=Kodak Portra 400"))

        // camera
        XCTAssertTrue(args.contains("-XMP-digiKam:TagsList+=camera/Praktica MTL5"))
        XCTAssertTrue(args.contains("-XMP-lr:HierarchicalSubject+=camera|Praktica MTL5"))
        XCTAssertTrue(args.contains("-XMP-microsoft:LastKeywordXMP+=camera/Praktica MTL5"))
        XCTAssertTrue(args.contains("-XMP-dc:Subject+=Praktica MTL5"))

        // lens
        XCTAssertTrue(args.contains("-XMP-digiKam:TagsList+=lens/Carl Zeiss Jena Sonnar MC 135mm f/3.5"))
        XCTAssertTrue(args.contains("-XMP-lr:HierarchicalSubject+=lens|Carl Zeiss Jena Sonnar MC 135mm f/3.5"))

        // format
        XCTAssertTrue(args.contains("-XMP-digiKam:TagsList+=format/35mm"))
        XCTAssertTrue(args.contains("-XMP-dc:Subject+=35mm"))

        // overwrite + path present
        XCTAssertTrue(args.contains("-overwrite_original"))
        XCTAssertEqual(args.last, "/r/f.tif.xmp")
    }

    func testScannerAndLabEmittedAsHierarchyBranches() {
        let effective = TagSet(film: nil, camera: nil, lens: nil, format: nil,
                               process: "C-41", scanner: "Frontier SP-3000",
                               lab: "Formosa Film Lab")
        let args = ExifCommandBuilder.arguments(
            effective: effective, existing: .init(), sidecarPaths: ["/r/f.tif.xmp"])

        // scanner: all four tags, correct separators.
        XCTAssertTrue(args.contains("-XMP-digiKam:TagsList+=scanner/Frontier SP-3000"))
        XCTAssertTrue(args.contains("-XMP-lr:HierarchicalSubject+=scanner|Frontier SP-3000"))
        XCTAssertTrue(args.contains("-XMP-microsoft:LastKeywordXMP+=scanner/Frontier SP-3000"))
        XCTAssertTrue(args.contains("-XMP-dc:Subject+=Frontier SP-3000"))

        // lab
        XCTAssertTrue(args.contains("-XMP-digiKam:TagsList+=lab/Formosa Film Lab"))
        XCTAssertTrue(args.contains("-XMP-lr:HierarchicalSubject+=lab|Formosa Film Lab"))
        XCTAssertTrue(args.contains("-XMP-microsoft:LastKeywordXMP+=lab/Formosa Film Lab"))
        XCTAssertTrue(args.contains("-XMP-dc:Subject+=Formosa Film Lab"))

        // process: all four tags, correct separators.
        XCTAssertTrue(args.contains("-XMP-digiKam:TagsList+=process/C-41"))
        XCTAssertTrue(args.contains("-XMP-lr:HierarchicalSubject+=process|C-41"))
        XCTAssertTrue(args.contains("-XMP-microsoft:LastKeywordXMP+=process/C-41"))
        XCTAssertTrue(args.contains("-XMP-dc:Subject+=C-41"))
    }

    func testScannerAndLabAppearInEffectiveOwned() {
        let roll = Roll(frames: [], defaults: TagSet(
            film: nil, camera: nil, lens: nil, format: nil,
            process: "E-6", scanner: "Noritsu HS-1800", lab: "Carmencita Film Lab"))
        let frame = Frame(url: URL(fileURLWithPath: "/r/001.tif"))
        let owned = roll.effectiveOwned(frame)
        XCTAssertTrue(owned.contains("scanner/Noritsu HS-1800"))
        XCTAssertTrue(owned.contains("lab/Carmencita Film Lab"))
        XCTAssertTrue(owned.contains("process/E-6"))
    }

    func testScopedClearRemovesOwnedScannerAndLab() {
        // File already owns a process + scanner + lab; re-write with new values must remove the
        // old owned four-tag sets and add the new ones.
        let existing = ExistingOwnedTags(owned: [
            "process/E-6",
            "scanner/Noritsu LS-600",
            "lab/Silbersalz35"
        ])
        let effective = TagSet(film: nil, camera: nil, lens: nil, format: nil,
                               process: "ECN-2", scanner: "Frontier SP-500",
                               lab: "Safelight Berlin")
        let args = ExifCommandBuilder.arguments(
            effective: effective, existing: existing, sidecarPaths: ["/r/f.tif.xmp"])
        // Old removed.
        XCTAssertTrue(args.contains("-XMP-digiKam:TagsList-=process/E-6"))
        XCTAssertTrue(args.contains("-XMP-digiKam:TagsList-=scanner/Noritsu LS-600"))
        XCTAssertTrue(args.contains("-XMP-digiKam:TagsList-=lab/Silbersalz35"))
        // New added.
        XCTAssertTrue(args.contains("-XMP-digiKam:TagsList+=process/ECN-2"))
        XCTAssertTrue(args.contains("-XMP-digiKam:TagsList+=scanner/Frontier SP-500"))
        XCTAssertTrue(args.contains("-XMP-digiKam:TagsList+=lab/Safelight Berlin"))
    }

    func testNilFieldsAreOmitted() {
        // No camera/lens set, format nil → only film branch added.
        let effective = TagSet(film: "Kodak Gold 200", camera: nil, lens: nil, format: nil)
        let args = ExifCommandBuilder.arguments(
            effective: effective, existing: .init(), sidecarPaths: ["/r/f.tif.xmp"])
        XCTAssertTrue(args.contains("-XMP-digiKam:TagsList+=film/Kodak Gold 200"))
        XCTAssertFalse(args.contains(where: { $0.contains("camera/") }))
        XCTAssertFalse(args.contains(where: { $0.contains("lens/") }))
        XCTAssertFalse(args.contains(where: { $0.contains("format/") }))
    }

    func testEmptyStringTreatedAsNil() {
        let effective = TagSet(film: "  ", camera: "", lens: "Lens X", format: "35mm")
        let args = ExifCommandBuilder.arguments(
            effective: effective, existing: .init(), sidecarPaths: ["/r/f.tif.xmp"])
        XCTAssertFalse(args.contains(where: { $0.contains("film/") }))
        XCTAssertFalse(args.contains(where: { $0.contains("camera/") }))
        XCTAssertTrue(args.contains("-XMP-digiKam:TagsList+=lens/Lens X"))
    }

    // MARK: - Scoped clear-then-set with pre-existing owned + foreign tags

    func testScopedClearRemovesOnlyOwnedExistingBranches() {
        // File already has: a previously-owned lens (Pancolar) AND a foreign people/Alice tag.
        // We re-write with a new lens (Sonnar). Expect: remove the old lens four-tag set,
        // add the new lens four-tag set, and NEVER touch people/Alice.
        let existing = ExistingOwnedTags(owned: [
            "lens/Carl Zeiss Jena Pancolar MC 50mm f/1.8",
            "people/Alice"   // foreign — not an owned branch, must be ignored.
        ])
        let effective = TagSet(film: nil, camera: nil,
                               lens: "Carl Zeiss Jena Sonnar MC 135mm f/3.5", format: nil)
        let args = ExifCommandBuilder.arguments(
            effective: effective, existing: existing, sidecarPaths: ["/r/frame_017.tif.xmp"])

        // Removal of the old owned lens (all four tags).
        XCTAssertTrue(args.contains("-XMP-digiKam:TagsList-=lens/Carl Zeiss Jena Pancolar MC 50mm f/1.8"))
        XCTAssertTrue(args.contains("-XMP-lr:HierarchicalSubject-=lens|Carl Zeiss Jena Pancolar MC 50mm f/1.8"))
        XCTAssertTrue(args.contains("-XMP-microsoft:LastKeywordXMP-=lens/Carl Zeiss Jena Pancolar MC 50mm f/1.8"))
        XCTAssertTrue(args.contains("-XMP-dc:Subject-=Carl Zeiss Jena Pancolar MC 50mm f/1.8"))

        // foreign tag never appears in any arg.
        XCTAssertFalse(args.contains(where: { $0.contains("Alice") }))

        // Add the new lens.
        XCTAssertTrue(args.contains("-XMP-digiKam:TagsList+=lens/Carl Zeiss Jena Sonnar MC 135mm f/3.5"))

        // Removal args come before add args (clear-then-set ordering).
        let removeIdx = args.firstIndex(of: "-XMP-digiKam:TagsList-=lens/Carl Zeiss Jena Pancolar MC 50mm f/1.8")!
        let addIdx = args.firstIndex(of: "-XMP-digiKam:TagsList+=lens/Carl Zeiss Jena Sonnar MC 135mm f/3.5")!
        XCTAssertLessThan(removeIdx, addIdx)
    }

    func testIdempotentReWriteRemovesThenReAddsSameValue() {
        // Re-running "Apply to whole roll" with same value: existing == effective.
        // The owned value is removed then re-added → no duplication (the -= then += is
        // exiftool's dedup-by-clear; never two += of the same value).
        let value = "film/Kodak Portra 400"
        let existing = ExistingOwnedTags(owned: [value])
        let effective = TagSet(film: "Kodak Portra 400", camera: nil, lens: nil, format: nil)
        let args = ExifCommandBuilder.arguments(
            effective: effective, existing: existing, sidecarPaths: ["/r/f.tif.xmp"])
        let adds = args.filter { $0 == "-XMP-digiKam:TagsList+=\(value)" }
        let removes = args.filter { $0 == "-XMP-digiKam:TagsList-=\(value)" }
        XCTAssertEqual(adds.count, 1)
        XCTAssertEqual(removes.count, 1)
    }

    // MARK: - Per-frame override → correct effective set

    func testPerFrameOverrideProducesCorrectEffectiveSet() {
        let roll = Roll(
            frames: [],
            defaults: TagSet(film: "Kodak Portra 400", camera: "Praktica MTL5",
                             lens: "Pancolar 50mm", format: "35mm"))
        var frame = Frame(url: URL(fileURLWithPath: "/r/frame_017.tif"))
        frame.override = FrameOverride(lens: "Sonnar 135mm")  // override only the lens
        let eff = roll.effective(frame)

        XCTAssertEqual(eff.film, "Kodak Portra 400")     // inherited
        XCTAssertEqual(eff.camera, "Praktica MTL5")       // inherited
        XCTAssertEqual(eff.lens, "Sonnar 135mm")          // overridden
        XCTAssertEqual(eff.format, "35mm")                // inherited

        let args = ExifCommandBuilder.arguments(
            effective: eff, existing: .init(), sidecarPaths: [frame.sidecarURL.path])
        XCTAssertTrue(args.contains("-XMP-digiKam:TagsList+=lens/Sonnar 135mm"))
        XCTAssertTrue(args.contains("-XMP-digiKam:TagsList+=film/Kodak Portra 400"))
        XCTAssertEqual(args.last, "/r/frame_017.tif.xmp")
    }

    // MARK: - GPS args

    func testGPSSignedDecimals() {
        let args = ExifCommandBuilder.arguments(
            effective: TagSet(format: nil),
            existing: .init(),
            gps: GPSLocation(latitude: 51.48, longitude: -0.006),
            sidecarPaths: ["/r/f.tif.xmp"])
        XCTAssertTrue(args.contains("-XMP:GPSLatitude=51.48"))
        XCTAssertTrue(args.contains("-XMP:GPSLongitude=-0.006"))
    }

    func testGPSCoordinateFormattingTrimsTrailingZeros() {
        XCTAssertEqual(ExifCommandBuilder.formatCoordinate(51.0), "51")
        XCTAssertEqual(ExifCommandBuilder.formatCoordinate(-0.006), "-0.006")
        XCTAssertEqual(ExifCommandBuilder.formatCoordinate(51.48), "51.48")
    }

    // MARK: - Extras

    func testExtrasEmitArtistCopyrightNote() {
        let extras = WriteExtras(artist: "Yannick Schuchmann",
                                 copyright: "© Yannick Schuchmann",
                                 note: "Sunny day")
        let args = ExifCommandBuilder.arguments(
            effective: TagSet(format: nil), existing: .init(), extras: extras,
            sidecarPaths: ["/r/f.tif.xmp"])
        XCTAssertTrue(args.contains("-Artist=Yannick Schuchmann"))
        XCTAssertTrue(args.contains("-XMP-dc:Creator=Yannick Schuchmann"))
        XCTAssertTrue(args.contains("-Copyright=© Yannick Schuchmann"))
        XCTAssertTrue(args.contains("-XMP-dc:Rights=© Yannick Schuchmann"))
        XCTAssertTrue(args.contains("-XMP-dc:Description=Sunny day"))
    }

    // MARK: - Grouping (files with identical effective sets)

    func testGroupingMergesIdenticalEffectiveSets() {
        let defaults = TagSet(film: "Kodak Portra 400", camera: "Praktica MTL5",
                              lens: "Pancolar 50mm", format: "35mm")
        var f1 = Frame(url: URL(fileURLWithPath: "/r/001.tif"))
        var f2 = Frame(url: URL(fileURLWithPath: "/r/002.tif"))
        let f3 = Frame(url: URL(fileURLWithPath: "/r/003.tif"))
        // f1 and f2 both override lens to the same value → identical effective set → one group.
        f1.override = FrameOverride(lens: "Sonnar 135mm")
        f2.override = FrameOverride(lens: "Sonnar 135mm")
        // f3 uses default → different effective set → its own group.
        let roll = Roll(frames: [f1, f2, f3], defaults: defaults)

        let groups = roll.writeGroups()
        XCTAssertEqual(groups.count, 2)

        let sonnarGroup = groups.first { $0.effective.lens == "Sonnar 135mm" }!
        XCTAssertEqual(Set(sonnarGroup.sidecarPaths), ["/r/001.tif.xmp", "/r/002.tif.xmp"])

        let defaultGroup = groups.first { $0.effective.lens == "Pancolar 50mm" }!
        XCTAssertEqual(defaultGroup.sidecarPaths, ["/r/003.tif.xmp"])
    }

    func testGroupingSeparatesDifferentExistingOwnedSets() {
        // Same effective set but different existing-owned → must NOT merge (different remove args).
        let defaults = TagSet(film: "Kodak Portra 400", camera: nil, lens: nil, format: nil)
        var f1 = Frame(url: URL(fileURLWithPath: "/r/001.tif"))
        var f2 = Frame(url: URL(fileURLWithPath: "/r/002.tif"))
        f1.existingOwned = ExistingOwnedTags(owned: ["film/Old Film"])
        f2.existingOwned = ExistingOwnedTags(owned: [])  // clean file
        let roll = Roll(frames: [f1, f2], defaults: defaults)

        let groups = roll.writeGroups()
        XCTAssertEqual(groups.count, 2)
    }

    func testPerFrameNoteOverridesRollNoteInGroup() {
        // Finding #13: a per-frame note override is folded into that frame's write extras,
        // and a frame without an override inherits the roll-level note.
        let defaults = TagSet(film: "Kodak Gold 200", format: nil)
        var f1 = Frame(url: URL(fileURLWithPath: "/r/001.tif"))
        let f2 = Frame(url: URL(fileURLWithPath: "/r/002.tif"))
        f1.override = FrameOverride(note: "frame-specific note")
        let roll = Roll(frames: [f1, f2], defaults: defaults)
        let extras = WriteExtras(note: "roll note")

        let groups = roll.writeGroups(extras: extras)
        // Different effective notes → two groups.
        XCTAssertEqual(groups.count, 2)
        let overridden = groups.first { $0.sidecarPaths == ["/r/001.tif.xmp"] }!
        let inherited = groups.first { $0.sidecarPaths == ["/r/002.tif.xmp"] }!
        XCTAssertTrue(overridden.arguments().contains("-XMP-dc:Description=frame-specific note"))
        XCTAssertTrue(inherited.arguments().contains("-XMP-dc:Description=roll note"))
    }

    func testGroupingSeparatesDifferentGPS() {
        let defaults = TagSet(film: "Kodak Gold 200", format: nil)
        var f1 = Frame(url: URL(fileURLWithPath: "/r/001.tif"))
        let f2 = Frame(url: URL(fileURLWithPath: "/r/002.tif"))
        f1.override = FrameOverride(gps: GPSLocation(latitude: 1, longitude: 2))
        let roll = Roll(frames: [f1, f2], defaults: defaults,
                        gps: GPSLocation(latitude: 9, longitude: 9))
        let groups = roll.writeGroups()
        XCTAssertEqual(groups.count, 2)
    }
}
