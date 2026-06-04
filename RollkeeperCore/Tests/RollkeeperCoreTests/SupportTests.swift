import XCTest
@testable import RollkeeperCore

final class MetadataParsingTests: XCTestCase {

    func testReadArgumentsIncludeFourTagsAndGPS() {
        let args = MetadataParsing.readArguments(sourcePaths: ["/r/a.tif", "/r/b.tif.xmp"])
        XCTAssertEqual(args.first, "-j")
        XCTAssertTrue(args.contains("-XMP-digiKam:TagsList"))
        XCTAssertTrue(args.contains("-XMP-lr:HierarchicalSubject"))
        XCTAssertTrue(args.contains("-XMP-microsoft:LastKeywordXMP"))
        XCTAssertTrue(args.contains("-XMP-dc:Subject"))
        XCTAssertTrue(args.contains("-XMP:GPSLatitude"))
        XCTAssertEqual(args.suffix(2), ["/r/a.tif", "/r/b.tif.xmp"])
    }

    /// Finding #1: read args MUST include `-n` so embedded EXIF GPS comes back as a SIGNED
    /// decimal (the S/W sign lives only in the Ref tag otherwise, which we don't read).
    func testReadArgumentsIncludeNumericFlagForSignedGPS() {
        let args = MetadataParsing.readArguments(sourcePaths: ["/r/a.tif"])
        XCTAssertTrue(args.contains("-n"), "missing -n: GPS sign from EXIF would be lost")
    }

    /// Finding #1: with `-n`, exiftool returns the already-signed numeric coordinate; a southern/
    /// western coordinate must surface negative (not the unsigned magnitude).
    func testParseSignedNumericGPSFromEmbeddedEXIF() throws {
        let json = """
        [{
          "SourceFile": "/r/original.tif",
          "GPSLatitude": -33.8688,
          "GPSLongitude": 151.2093
        }]
        """.data(using: .utf8)!
        let meta = try MetadataParsing.parse(jsonData: json)["/r/original.tif"]!
        XCTAssertEqual(meta.gps?.latitude ?? 0, -33.8688, accuracy: 0.0001)
        XCTAssertEqual(meta.gps?.longitude ?? 0, 151.2093, accuracy: 0.0001)
    }

    /// Finding #5: hierarchy present ONLY in HierarchicalSubject (pipe) must still populate
    /// `current` (and `owned`), not just TagsList.
    func testParseHierarchicalSubjectOnlyPopulatesCurrent() throws {
        let json = """
        [{
          "SourceFile": "/r/h.tif.xmp",
          "XMP-lr:HierarchicalSubject": ["lens|Sonnar 135mm", "people|Bob"]
        }]
        """.data(using: .utf8)!
        let meta = try MetadataParsing.parse(jsonData: json)["/r/h.tif.xmp"]!
        XCTAssertTrue(meta.owned.owned.contains("lens/Sonnar 135mm"))
        XCTAssertEqual(meta.current.lens, "Sonnar 135mm")     // folded into current (#5)
        XCTAssertFalse(meta.owned.owned.contains(where: { $0.contains("Bob") }))
    }

    /// Finding #3/#4: parseOrdered preserves input order (including a metadata-less object)
    /// so callers can match results to inputs by index.
    func testParseOrderedPreservesInputOrder() throws {
        let json = """
        [{ "SourceFile": "/r/1.tif", "XMP-digiKam:TagsList": "film/A" },
         { "SourceFile": "/r/2.tif" },
         { "SourceFile": "/r/3.tif.xmp", "XMP-digiKam:TagsList": "lens/C" }]
        """.data(using: .utf8)!
        let ordered = try MetadataParsing.parseOrdered(jsonData: json)
        XCTAssertEqual(ordered.map { $0.source }, ["/r/1.tif", "/r/2.tif", "/r/3.tif.xmp"])
        XCTAssertTrue(ordered[1].meta.owned.owned.isEmpty)  // metadata-less object preserved
    }

    func testParseTagsListAndGPS() throws {
        let json = """
        [{
          "SourceFile": "/r/frame.tif.xmp",
          "XMP-digiKam:TagsList": ["film/Kodak Portra 400", "lens/Sonnar 135mm", "people/Alice"],
          "XMP-dc:Subject": ["Kodak Portra 400", "Sonnar 135mm", "Alice"],
          "XMP:GPSLatitude": 51.48,
          "XMP:GPSLongitude": -0.006
        }]
        """.data(using: .utf8)!
        let parsed = try MetadataParsing.parse(jsonData: json)
        let meta = parsed["/r/frame.tif.xmp"]!
        // Owned branches captured (film, lens) but NOT foreign people/Alice.
        XCTAssertTrue(meta.owned.owned.contains("film/Kodak Portra 400"))
        XCTAssertTrue(meta.owned.owned.contains("lens/Sonnar 135mm"))
        XCTAssertFalse(meta.owned.owned.contains("people/Alice"))
        // Current leaf values prefill.
        XCTAssertEqual(meta.current.film, "Kodak Portra 400")
        XCTAssertEqual(meta.current.lens, "Sonnar 135mm")
        // GPS.
        XCTAssertEqual(meta.gps?.latitude, 51.48)
        XCTAssertEqual(meta.gps?.longitude, -0.006)
    }

    func testParseScannerAndLabBranches() throws {
        let json = """
        [{
          "SourceFile": "/r/frame.tif.xmp",
          "XMP-digiKam:TagsList": ["process/C-41", "scanner/Frontier SP-3000", "lab/Formosa Film Lab", "people/Alice"]
        }]
        """.data(using: .utf8)!
        let meta = try MetadataParsing.parse(jsonData: json)["/r/frame.tif.xmp"]!
        // Owned branches captured (process, scanner, lab) but NOT foreign people/Alice.
        XCTAssertTrue(meta.owned.owned.contains("process/C-41"))
        XCTAssertTrue(meta.owned.owned.contains("scanner/Frontier SP-3000"))
        XCTAssertTrue(meta.owned.owned.contains("lab/Formosa Film Lab"))
        XCTAssertFalse(meta.owned.owned.contains("people/Alice"))
        // Current leaf values prefill.
        XCTAssertEqual(meta.current.process, "C-41")
        XCTAssertEqual(meta.current.scanner, "Frontier SP-3000")
        XCTAssertEqual(meta.current.lab, "Formosa Film Lab")
    }

    func testParseHandlesGroupPrefixedKeysFromG1() throws {
        // -G1 may produce different group qualifiers; suffix-matching must still work.
        let json = """
        [{
          "SourceFile": "/r/x.tif",
          "TagsList": "camera/Praktica MTL5"
        }]
        """.data(using: .utf8)!
        let parsed = try MetadataParsing.parse(jsonData: json)
        let meta = parsed["/r/x.tif"]!
        XCTAssertTrue(meta.owned.owned.contains("camera/Praktica MTL5"))
        XCTAssertEqual(meta.current.camera, "Praktica MTL5")
    }

    func testParseDMSCoordinateString() {
        XCTAssertEqual(MetadataParsing.parseCoordinate("51.48"), 51.48)
        let dms = MetadataParsing.parseCoordinate("51 deg 28' 48.00\" N")!
        XCTAssertEqual(dms, 51.48, accuracy: 0.001)
        let west = MetadataParsing.parseCoordinate("0 deg 0' 21.60\" W")!
        XCTAssertEqual(west, -0.006, accuracy: 0.001)
    }
}

final class FileSelectionTests: XCTestCase {

    func testTaggableExtensions() {
        XCTAssertTrue(FileSelection.isTaggable(URL(fileURLWithPath: "/r/a.TIF")))
        XCTAssertTrue(FileSelection.isTaggable(URL(fileURLWithPath: "/r/a.jpeg")))
        XCTAssertFalse(FileSelection.isTaggable(URL(fileURLWithPath: "/r/a.dng")))
        XCTAssertFalse(FileSelection.isTaggable(URL(fileURLWithPath: "/r/a.png")))
    }

    func testSidecarPath() {
        let s = FileSelection.sidecarURL(for: URL(fileURLWithPath: "/r/Roll0445_017.tif"))
        XCTAssertEqual(s.path, "/r/Roll0445_017.tif.xmp")
    }

    func testTaggableSortsByName() {
        let urls = [URL(fileURLWithPath: "/r/10.tif"),
                    URL(fileURLWithPath: "/r/2.tif"),
                    URL(fileURLWithPath: "/r/notes.txt")]
        let result = FileSelection.taggable(in: urls).map { $0.lastPathComponent }
        XCTAssertEqual(result, ["2.tif", "10.tif"])  // localizedStandard numeric sort
    }
}

final class ConfigStoreTests: XCTestCase {

    func testSeedConfigMatchesPlan() {
        let c = Config.seed
        XCTAssertEqual(c.cameras, ["Praktica MTL5", "Praktica MTL3"])
        XCTAssertEqual(c.lenses.count, 10)
        XCTAssertEqual(c.formats, ["35mm"])
        XCTAssertEqual(c.processes, Config.defaultProcesses)
        XCTAssertEqual(c.processes, ["C-41", "E-6", "ECN-2", "Black & White"])
        XCTAssertEqual(c.scanners, Config.defaultScanners)
        XCTAssertEqual(c.labs, Config.defaultLabs)
        XCTAssertEqual(c.artist, "Yannick Schuchmann")
        XCTAssertFalse(c.keepBackups)
        XCTAssertEqual(c.filmGroups.first?.brand, "CineStill")
        XCTAssertTrue(c.allFilms.contains("Kodak Portra 400"))
    }

    func testLoadOrSeedWritesAndReadsBack() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("rk-test-\(UUID().uuidString)")
            .appendingPathComponent("config.json")
        defer { try? FileManager.default.removeItem(at: tmp.deletingLastPathComponent()) }

        let store = ConfigStore(url: tmp)
        let seeded = try store.loadOrSeed()
        XCTAssertEqual(seeded, .seed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmp.path))

        // Second load reads from disk (no reseed).
        let again = try store.loadOrSeed()
        XCTAssertEqual(again, .seed)
    }
}
