import Foundation

/// Runs one `exiftool -j` pass to load existing metadata for a set of images.
public final class MetadataReader {
    private let runner: ExifToolRunner

    public init(runner: ExifToolRunner) {
        self.runner = runner
    }

    public enum ReadError: Error, LocalizedError {
        /// exiftool produced no parseable JSON (genuine read failure, distinct from
        /// "files simply have no metadata" which yields a valid empty-object array).
        case noJSON(stderr: String)

        public var errorDescription: String? {
            switch self {
            case .noJSON(let stderr):
                let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                return "Failed to read existing metadata."
                    + (detail.isEmpty ? "" : " exiftool: \(detail)")
            }
        }
    }

    /// Reads the four keyword tags + GPS for the given images (sidecar if present,
    /// else embedded). Returns a map keyed by the original image URL.
    /// Blocks — call off the main thread.
    ///
    /// Throws `ReadError.noJSON` on a genuine read failure (so the caller can surface it)
    /// rather than silently returning `[:]`, which would make the next write skip the
    /// scoped clear-then-set and leave stale owned tags behind (finding #4).
    public func load(images: [URL], fileManager: FileManager = .default) throws -> [URL: LoadedMetadata] {
        guard !images.isEmpty else { return [:] }

        // Resolve each image to the path we read from. exiftool echoes results in input
        // order, so we match by index rather than by normalising `SourceFile` paths
        // (relative/symlink/`//` differences silently dropped files before — finding #3).
        var sources: [String] = []
        sources.reserveCapacity(images.count)
        for image in images {
            sources.append(FileSelection.readSource(for: image, fileManager: fileManager).path)
        }

        let args = MetadataParsing.readArguments(sourcePaths: sources)
        let result = try runner.run(args)
        // exiftool returns nonzero when SOME files have no metadata, but still emits a
        // valid JSON array. Treat "no parseable JSON at all" as a genuine failure.
        guard let data = result.stdout.data(using: .utf8),
              let ordered = try? MetadataParsing.parseOrdered(jsonData: data) else {
            throw ReadError.noJSON(stderr: result.stderr)
        }

        // Match exiftool's ordered output back to the input images by position.
        var out: [URL: LoadedMetadata] = [:]
        for (i, image) in images.enumerated() where i < ordered.count {
            out[image] = ordered[i].meta
        }
        return out
    }
}

/// Orchestrates writes: builds per-group invocations and runs them, validating exit codes.
public final class WriteCoordinator {
    private let runner: ExifToolRunner

    public init(runner: ExifToolRunner) {
        self.runner = runner
    }

    public struct GroupResult: Sendable {
        public let group: WriteGroup
        public let runResult: ExifToolRunner.Result
        public var ok: Bool { runResult.ok }
    }

    public struct WriteReport: Sendable {
        public var results: [GroupResult]
        public var allOK: Bool { results.allSatisfy { $0.ok } }
        public var failures: [GroupResult] { results.filter { !$0.ok } }
    }

    /// Write a whole roll. Groups files sharing an identical effective set into one
    /// invocation. Validates per-group exit codes. Blocks — call off the main thread.
    public func write(roll: Roll, extras: WriteExtras = .init(),
                      progress: ((Int, Int) -> Void)? = nil) throws -> WriteReport {
        let groups = roll.writeGroups(extras: extras)
        var results: [GroupResult] = []
        for (i, group) in groups.enumerated() {
            let res = try runner.run(group.arguments())
            results.append(GroupResult(group: group, runResult: res))
            progress?(i + 1, groups.count)
        }
        return WriteReport(results: results)
    }
}
