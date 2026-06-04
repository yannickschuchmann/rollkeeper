import Foundation

/// The owned hierarchy branches Rollkeeper manages.
public enum TagBranch: String, CaseIterable, Sendable {
    case film
    case camera
    case lens
    case format
    case process
    case scanner
    case lab

    /// The branch prefix used in hierarchy values, e.g. `film/`.
    public var prefix: String { rawValue + "/" }
}

/// Optional copyright / artist / notes payload (§5).
public struct WriteExtras: Equatable, Sendable {
    public var artist: String?
    public var copyright: String?
    public var note: String?

    public init(artist: String? = nil, copyright: String? = nil, note: String? = nil) {
        self.artist = normalize(artist)
        self.copyright = normalize(copyright)
        self.note = normalize(note)
    }

    public var isEmpty: Bool { artist == nil && copyright == nil && note == nil }
}

/// Pure builder: an effective tag set (+ existing owned tags + GPS + extras) → exiftool argument array.
///
/// Implements the **scoped clear-then-set** strategy from §5:
///  1. Remove ONLY the owned branch items (film/ camera/ lens/ format/) that already exist on the file.
///  2. Re-add the effective four-tag set for each present field.
///
/// Emits the coordinated four-tag set per hierarchy entry:
///  - `XMP-digiKam:TagsList`     → `film/Portra 400`   (slash)
///  - `XMP-lr:HierarchicalSubject` → `film|Portra 400` (PIPE)
///  - `XMP-microsoft:LastKeywordXMP` → `film/Portra 400` (slash)
///  - `XMP-dc:Subject`           → `Portra 400`         (flat leaf)
///
/// No I/O. Idempotent and order-independent.
public enum ExifCommandBuilder {

    // Tag names.
    static let tagsList = "XMP-digiKam:TagsList"
    static let hierarchical = "XMP-lr:HierarchicalSubject"
    static let lastKeyword = "XMP-microsoft:LastKeywordXMP"
    static let subject = "XMP-dc:Subject"

    /// Build the full argument list for writing one group of files that share an
    /// identical effective tag set / GPS / extras / existing-owned set.
    ///
    /// - Parameters:
    ///   - effective: the computed-final tag set for the file(s).
    ///   - existing: owned hierarchy values already present on the file (to be removed).
    ///   - gps: optional GPS to write.
    ///   - extras: optional copyright/artist/notes.
    ///   - sidecarPaths: one or more `<file>.ext.xmp` paths to target.
    /// - Returns: the complete argv (without the leading perl/exiftool program path).
    public static func arguments(effective: TagSet,
                                 existing: ExistingOwnedTags,
                                 gps: GPSLocation? = nil,
                                 extras: WriteExtras = .init(),
                                 sidecarPaths: [String]) -> [String] {
        var args: [String] = []

        // --- Step A: scoped clear — remove only owned branch items present on load. ---
        // Sort for deterministic output (testability & stable diffs).
        //
        // The three hierarchical tags (TagsList / HierarchicalSubject / LastKeywordXMP) are
        // removed by their FULL branch-qualified value (`lens/…`, `lens|…`), so removal is
        // precisely scoped to entries Rollkeeper owns; foreign branches (people/, places/)
        // are never touched.
        //
        // dc:Subject is the exception: it is a FLAT leaf-only list with no branch prefix, so
        // `-XMP-dc:Subject-=<leaf>` matches on the bare leaf. If a foreign flat dc:Subject
        // keyword happens to equal an owned leaf (e.g. a hand-added flat "35mm") it would be
        // removed here. That is acceptable and self-correcting: Step B re-adds the leaf for
        // every field still present in the effective set, so any leaf that is both owned-on-load
        // AND effective survives. The only residual case — a leaf owned-on-load but dropped from
        // the effective set that ALSO exists as an independent foreign flat keyword — is an
        // unavoidable consequence of dc:Subject being a flat namespace shared with other apps.
        for value in existing.owned.sorted() {
            guard let branch = ownedBranch(of: value) else { continue }
            let leaf = leafValue(value, branch: branch)
            args.append("-\(tagsList)-=\(value)")
            args.append("-\(hierarchical)-=\(pipeForm(value, branch: branch))")
            args.append("-\(lastKeyword)-=\(value)")
            args.append("-\(subject)-=\(leaf)")
        }

        // --- Step B: re-add the effective four-tag set per present field. ---
        for branch in TagBranch.allCases {
            guard let leaf = value(for: branch, in: effective) else { continue }
            let hier = branch.prefix + leaf            // film/Portra 400
            let pipe = branch.rawValue + "|" + leaf    // film|Portra 400
            args.append("-\(tagsList)+=\(hier)")
            args.append("-\(hierarchical)+=\(pipe)")
            args.append("-\(lastKeyword)+=\(hier)")
            args.append("-\(subject)+=\(leaf)")
        }

        // --- GPS (§7): signed decimals; exiftool derives N/S/E/W refs from the sign. ---
        if let gps = gps {
            args.append("-XMP:GPSLatitude=\(formatCoordinate(gps.latitude))")
            args.append("-XMP:GPSLongitude=\(formatCoordinate(gps.longitude))")
        }

        // --- Optional copyright / artist / notes (§5). ---
        if let artist = extras.artist {
            args.append("-Artist=\(artist)")
            args.append("-XMP-dc:Creator=\(artist)")
        }
        if let copyright = extras.copyright {
            args.append("-Copyright=\(copyright)")
            args.append("-XMP-dc:Rights=\(copyright)")
        }
        if let note = extras.note {
            args.append("-XMP-dc:Description=\(note)")
        }

        // --- Always: no .xmp_original backups on re-write. ---
        args.append("-overwrite_original")

        // --- Target sidecar path(s). ---
        args.append(contentsOf: sidecarPaths)

        return args
    }

    // MARK: - Branch helpers

    static func value(for branch: TagBranch, in set: TagSet) -> String? {
        switch branch {
        case .film: return set.film
        case .camera: return set.camera
        case .lens: return set.lens
        case .format: return set.format
        case .process: return set.process
        case .scanner: return set.scanner
        case .lab: return set.lab
        }
    }

    /// Returns the branch a hierarchy value belongs to, if it is an owned branch.
    static func ownedBranch(of value: String) -> TagBranch? {
        for branch in TagBranch.allCases where value.hasPrefix(branch.prefix) {
            return branch
        }
        return nil
    }

    /// `film/Portra 400` → `Portra 400`
    static func leafValue(_ value: String, branch: TagBranch) -> String {
        String(value.dropFirst(branch.prefix.count))
    }

    /// `film/Portra 400` → `film|Portra 400`
    static func pipeForm(_ value: String, branch: TagBranch) -> String {
        branch.rawValue + "|" + leafValue(value, branch: branch)
    }

    /// Format a signed decimal coordinate without locale/exponent surprises.
    static func formatCoordinate(_ d: Double) -> String {
        // Trim trailing zeros but keep it a plain decimal.
        var s = String(format: "%.8f", d)
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        return s
    }
}

// MARK: - Grouping (§3 WriteCoordinator helper, pure)

/// A unit of work: one exiftool invocation covering N sidecar paths sharing identical args.
public struct WriteGroup: Equatable, Sendable {
    public let effective: TagSet
    public let existing: ExistingOwnedTags
    public let gps: GPSLocation?
    public let extras: WriteExtras
    public let sidecarPaths: [String]

    public init(effective: TagSet, existing: ExistingOwnedTags, gps: GPSLocation?,
                extras: WriteExtras, sidecarPaths: [String]) {
        self.effective = effective
        self.existing = existing
        self.gps = gps
        self.extras = extras
        self.sidecarPaths = sidecarPaths
    }

    public func arguments() -> [String] {
        ExifCommandBuilder.arguments(effective: effective, existing: existing,
                                     gps: gps, extras: extras, sidecarPaths: sidecarPaths)
    }
}

extension Roll {
    /// Effective extras for a frame: the per-frame `note` override wins over the roll-level
    /// note (finding #13); artist/copyright remain roll-level (no per-frame field for them).
    public func effectiveExtras(_ frame: Frame, roll extras: WriteExtras) -> WriteExtras {
        guard let note = frame.override.note else { return extras }
        return WriteExtras(artist: extras.artist, copyright: extras.copyright, note: note)
    }

    /// Group frames whose **effective write** (tag set + existing-owned + GPS + extras) is
    /// identical into single invocations (§5 "Files that share an identical effective set are
    /// grouped"). Per-frame note overrides are folded into each group's extras.
    public func writeGroups(extras: WriteExtras = .init()) -> [WriteGroup] {
        // Key by the materialised arguments minus the trailing path(s), preserving frame order.
        var keyed: [(sig: [String], effective: TagSet, existing: ExistingOwnedTags,
                     gps: GPSLocation?, extras: WriteExtras, paths: [String])] = []

        for frame in frames {
            let eff = effective(frame)
            let gps = effectiveGPS(frame)
            let frameExtras = effectiveExtras(frame, roll: extras)
            let sig = ExifCommandBuilder.arguments(effective: eff, existing: frame.existingOwned,
                                                   gps: gps, extras: frameExtras, sidecarPaths: [])
            if let idx = keyed.firstIndex(where: { $0.sig == sig }) {
                keyed[idx].paths.append(frame.sidecarURL.path)
            } else {
                keyed.append((sig, eff, frame.existingOwned, gps, frameExtras, [frame.sidecarURL.path]))
            }
        }

        return keyed.map { _, eff, existing, gps, frameExtras, paths in
            WriteGroup(effective: eff, existing: existing, gps: gps, extras: frameExtras, sidecarPaths: paths)
        }
    }
}
