import XCTest
@testable import RollkeeperCore

/// End-to-end tests that run the REAL bundled exiftool against temp sidecars.
/// Gated on the `RK_EXIFTOOL` env var pointing at the bundled exiftool script,
/// so the default `swift test` stays hermetic. Run with:
///   RK_EXIFTOOL=/abs/path/to/Rollkeeper/Resources/exiftool/exiftool swift test
final class IntegrationTests: XCTestCase {

    private func runnerOrSkip() throws -> ExifToolRunner {
        guard let path = ProcessInfo.processInfo.environment["RK_EXIFTOOL"],
              FileManager.default.fileExists(atPath: path) else {
            throw XCTSkip("Set RK_EXIFTOOL to the bundled exiftool script path to run integration tests.")
        }
        return ExifToolRunner(exiftoolScriptPath: path)
    }

    func testWriteThenReadRoundtrip() throws {
        let runner = try runnerOrSkip()
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("rk-int-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let image = tmp.appendingPathComponent("frame_017.tif")
        let frame = Frame(url: image)
        let roll = Roll(
            frames: [frame],
            defaults: TagSet(film: "Kodak Portra 400", camera: "Praktica MTL5",
                             lens: "Carl Zeiss Jena Sonnar MC 135mm f/3.5", format: "35mm"),
            gps: GPSLocation(latitude: 51.48, longitude: -0.006))

        // Write.
        let coordinator = WriteCoordinator(runner: runner)
        let report = try coordinator.write(roll: roll)
        XCTAssertTrue(report.allOK, "write failed: \(report.failures.map { $0.runResult.stderr })")
        XCTAssertTrue(FileManager.default.fileExists(atPath: frame.sidecarURL.path),
                      "sidecar was not created")

        // Read back via MetadataReader.
        let reader = MetadataReader(runner: runner)
        let loaded = try reader.load(images: [image])
        let meta = try XCTUnwrap(loaded[image])
        XCTAssertTrue(meta.owned.owned.contains("film/Kodak Portra 400"))
        XCTAssertTrue(meta.owned.owned.contains("camera/Praktica MTL5"))
        XCTAssertTrue(meta.owned.owned.contains("lens/Carl Zeiss Jena Sonnar MC 135mm f/3.5"))
        XCTAssertTrue(meta.owned.owned.contains("format/35mm"))
        XCTAssertEqual(meta.gps?.latitude ?? 0, 51.48, accuracy: 0.0001)
        XCTAssertEqual(meta.gps?.longitude ?? 0, -0.006, accuracy: 0.0001)

        // Finding #2: verify the flat dc:Subject leaves round-trip (they're written but the
        // reader's `owned` is keyed off hierarchical tags, so check the sidecar directly).
        let subjectJSON = try runner.run(["-j", "-XMP-dc:Subject", frame.sidecarURL.path]).stdout
        let subjArr = try JSONSerialization.jsonObject(with: subjectJSON.data(using: .utf8)!) as! [[String: Any]]
        let subjects = (subjArr[0]["Subject"] as? [String])
            ?? (subjArr[0]["Subject"] as? String).map { [$0] } ?? []
        XCTAssertTrue(subjects.contains("Kodak Portra 400"), "dc:Subject leaf missing: \(subjects)")
        XCTAssertTrue(subjects.contains("Carl Zeiss Jena Sonnar MC 135mm f/3.5"),
                      "dc:Subject leaf missing: \(subjects)")
        XCTAssertTrue(subjects.contains("35mm"), "dc:Subject leaf missing: \(subjects)")
    }

    /// Finding #1: a southern/western coordinate written into the sidecar must read back
    /// SIGNED (not as an unsigned magnitude). Locks in the `-n` read-arg fix.
    func testNegativeGPSReadsBackSigned() throws {
        let runner = try runnerOrSkip()
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("rk-int-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let image = tmp.appendingPathComponent("south.tif")
        let roll = Roll(frames: [Frame(url: image)],
                        defaults: TagSet(format: nil),
                        gps: GPSLocation(latitude: -33.8688, longitude: 151.2093))
        XCTAssertTrue(try WriteCoordinator(runner: runner).write(roll: roll).allOK)

        let meta = try XCTUnwrap(try MetadataReader(runner: runner).load(images: [image])[image])
        XCTAssertEqual(meta.gps?.latitude ?? 0, -33.8688, accuracy: 0.0001,
                       "southern latitude lost its sign on read")
        XCTAssertEqual(meta.gps?.longitude ?? 0, 151.2093, accuracy: 0.0001)
    }

    /// Finding #2: dc:Subject scoped clear-then-set round-trips — old owned leaf removed,
    /// new leaf present exactly once, and a foreign flat keyword is preserved.
    func testDCSubjectScopedClearPreservesForeignFlatKeyword() throws {
        let runner = try runnerOrSkip()
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("rk-int-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let image = tmp.appendingPathComponent("s.tif")
        let sidecar = FileSelection.sidecarURL(for: image)

        // Seed: an owned lens (full hierarchy + flat leaf) plus a foreign flat keyword "Sunset".
        _ = try runner.run([
            "-XMP-digiKam:TagsList+=lens/Pancolar 50mm",
            "-XMP-lr:HierarchicalSubject+=lens|Pancolar 50mm",
            "-XMP-dc:Subject+=Pancolar 50mm",
            "-XMP-dc:Subject+=Sunset",
            "-overwrite_original", sidecar.path
        ])

        let reader = MetadataReader(runner: runner)
        var frame = Frame(url: image)
        frame.existingOwned = try reader.load(images: [image])[image]?.owned ?? .init()
        let roll = Roll(frames: [frame], defaults: TagSet(lens: "Sonnar 135mm", format: nil))
        XCTAssertTrue(try WriteCoordinator(runner: runner).write(roll: roll).allOK)

        let json = try runner.run(["-j", "-XMP-dc:Subject", sidecar.path]).stdout
        let arr = try JSONSerialization.jsonObject(with: json.data(using: .utf8)!) as! [[String: Any]]
        let subjects = (arr[0]["Subject"] as? [String])
            ?? (arr[0]["Subject"] as? String).map { [$0] } ?? []

        XCTAssertTrue(subjects.contains("Sunset"), "foreign flat keyword lost: \(subjects)")
        XCTAssertEqual(subjects.filter { $0 == "Sonnar 135mm" }.count, 1, "\(subjects)")
        XCTAssertFalse(subjects.contains("Pancolar 50mm"), "old owned leaf not removed: \(subjects)")
    }

    func testScopedClearThenSetIsIdempotentAndPreservesForeignTags() throws {
        let runner = try runnerOrSkip()
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("rk-int-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let image = tmp.appendingPathComponent("f.tif")
        let sidecar = FileSelection.sidecarURL(for: image)

        // Seed the sidecar with a foreign people/Alice tag + an old owned lens.
        _ = try runner.run([
            "-XMP-digiKam:TagsList+=people/Alice",
            "-XMP-lr:HierarchicalSubject+=people|Alice",
            "-XMP-digiKam:TagsList+=lens/Carl Zeiss Jena Pancolar MC 50mm f/1.8",
            "-XMP-lr:HierarchicalSubject+=lens|Carl Zeiss Jena Pancolar MC 50mm f/1.8",
            "-overwrite_original", sidecar.path
        ])

        // Load existing owned, then rewrite with a new lens.
        let reader = MetadataReader(runner: runner)
        let loaded = try reader.load(images: [image])
        var frame = Frame(url: image)
        frame.existingOwned = loaded[image]?.owned ?? .init()
        let roll = Roll(frames: [frame],
                        defaults: TagSet(lens: "Carl Zeiss Jena Sonnar MC 135mm f/3.5", format: nil))

        let coordinator = WriteCoordinator(runner: runner)
        // Write twice — must be idempotent (no duplicate lens, no duplicate Alice).
        XCTAssertTrue(try coordinator.write(roll: roll).allOK)
        let after1 = try reader.load(images: [image])[image]!
        frame.existingOwned = after1.owned
        let roll2 = Roll(frames: [frame],
                         defaults: TagSet(lens: "Carl Zeiss Jena Sonnar MC 135mm f/3.5", format: nil))
        XCTAssertTrue(try coordinator.write(roll: roll2).allOK)

        // Verify final state via raw exiftool.
        let json = try runner.run(["-j", "-XMP-digiKam:TagsList", sidecar.path]).stdout
        let arr = try JSONSerialization.jsonObject(with: json.data(using: .utf8)!) as! [[String: Any]]
        let tags = (arr[0]["TagsList"] as? [String]) ?? (arr[0]["TagsList"] as? String).map { [$0] } ?? []

        // Foreign tag preserved.
        XCTAssertTrue(tags.contains("people/Alice"), "foreign tag lost: \(tags)")
        // New lens present exactly once.
        XCTAssertEqual(tags.filter { $0 == "lens/Carl Zeiss Jena Sonnar MC 135mm f/3.5" }.count, 1, "\(tags)")
        // Old owned lens removed.
        XCTAssertFalse(tags.contains("lens/Carl Zeiss Jena Pancolar MC 50mm f/1.8"), "\(tags)")
    }
}
