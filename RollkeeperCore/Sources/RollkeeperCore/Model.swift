import Foundation

// MARK: - Tag model (§4)

/// The digiKam keyword hierarchy values for a frame/roll. Each non-nil field maps
/// to a `<field>/<value>` hierarchy entry (e.g. `film/Portra 400`).
public struct TagSet: Equatable, Sendable {
    public var film: String?
    public var camera: String?
    public var lens: String?
    /// Format defaults to "35mm". May be empty/nil meaning "no format branch".
    public var format: String?
    public var process: String?
    public var scanner: String?
    public var lab: String?

    public init(film: String? = nil, camera: String? = nil, lens: String? = nil,
                format: String? = "35mm", process: String? = nil,
                scanner: String? = nil, lab: String? = nil) {
        self.film = normalize(film)
        self.camera = normalize(camera)
        self.lens = normalize(lens)
        self.format = normalize(format)
        self.process = normalize(process)
        self.scanner = normalize(scanner)
        self.lab = normalize(lab)
    }

    /// True when no branch carries a value (used to decide whether read-in `current`
    /// values are worth prefilling the UI with).
    public var isAllNil: Bool {
        film == nil && camera == nil && lens == nil && format == nil
            && process == nil && scanner == nil && lab == nil
    }
}

/// Per-frame override deltas. `nil` means "inherit the roll default" for that field.
/// This is purely the in-memory UI representation — it never drives the write strategy.
public struct FrameOverride: Equatable, Sendable {
    public var film: String?
    public var camera: String?
    public var lens: String?
    public var format: String?
    public var process: String?
    public var scanner: String?
    public var lab: String?
    public var gps: GPSLocation?
    public var note: String?

    public init(film: String? = nil, camera: String? = nil, lens: String? = nil,
                format: String? = nil, process: String? = nil,
                scanner: String? = nil, lab: String? = nil,
                gps: GPSLocation? = nil, note: String? = nil) {
        self.film = normalize(film)
        self.camera = normalize(camera)
        self.lens = normalize(lens)
        self.format = normalize(format)
        self.process = normalize(process)
        self.scanner = normalize(scanner)
        self.lab = normalize(lab)
        self.gps = gps
        self.note = normalize(note)
    }

    /// True when no field is overridden (used to derive the "override" badge).
    public var isEmpty: Bool {
        film == nil && camera == nil && lens == nil && format == nil
            && process == nil && scanner == nil && lab == nil && gps == nil && note == nil
    }

    /// True when no tag/note field is overridden, *ignoring GPS*. GPS is per-frame data read
    /// from disk (not a roll-inherited "override"), so it has its own dedicated clear action and
    /// must not gate or be wiped by the tag-level "Reset to roll default".
    public var hasNoTagOverrides: Bool {
        film == nil && camera == nil && lens == nil && format == nil
            && process == nil && scanner == nil && lab == nil && note == nil
    }
}

public struct GPSLocation: Equatable, Sendable {
    public var latitude: Double   // signed decimal
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

public struct Frame: Identifiable, Sendable {
    public let id: UUID
    public let url: URL
    public var override: FrameOverride
    /// Owned hierarchy items (film/ camera/ lens/ format/ scanner/ lab/) found on the file at load.
    /// Drives the scoped clear-then-set so re-writes remove exactly the previously-owned entries.
    public var existingOwned: ExistingOwnedTags
    /// The GPS present on the file at load/refresh time. Used (with `existingOwned`) to detect
    /// whether a write would change the file (the dirty indicator).
    public var existingGPS: GPSLocation?

    public init(id: UUID = UUID(), url: URL, override: FrameOverride = .init(),
                existingOwned: ExistingOwnedTags = .init(), existingGPS: GPSLocation? = nil) {
        self.id = id
        self.url = url
        self.override = override
        self.existingOwned = existingOwned
        self.existingGPS = existingGPS
    }

    /// The XMP sidecar path for this frame: `<file>.ext.xmp`.
    public var sidecarURL: URL {
        URL(fileURLWithPath: url.path + ".xmp")
    }
}

public struct Roll: Sendable {
    public var frames: [Frame]
    public var defaults: TagSet
    public var gps: GPSLocation?

    public init(frames: [Frame] = [], defaults: TagSet = .init(), gps: GPSLocation? = nil) {
        self.frames = frames
        self.defaults = defaults
        self.gps = gps
    }
}

// MARK: - Existing owned tags (read on load)

/// The hierarchy leaves Rollkeeper "owns" that already exist on a file, by branch.
/// Captured from the keyword tags read by `MetadataReader`. The builder removes
/// exactly these before re-adding the effective set, leaving foreign tags untouched.
public struct ExistingOwnedTags: Equatable, Sendable {
    /// Full hierarchy values like `film/Portra 400`, `lens/...`, `camera/...`, `format/35mm`
    /// that belong to an owned branch and were present at load time.
    public var owned: Set<String>

    public init(owned: Set<String> = []) {
        self.owned = owned
    }
}

// MARK: - Effective tags (§4)

extension Roll {
    /// `effective(frame) = defaults` with non-nil override fields taking precedence.
    public func effective(_ frame: Frame) -> TagSet {
        var t = defaults
        if let v = frame.override.film { t.film = v }
        if let v = frame.override.camera { t.camera = v }
        if let v = frame.override.lens { t.lens = v }
        if let v = frame.override.format { t.format = v }
        if let v = frame.override.process { t.process = v }
        if let v = frame.override.scanner { t.scanner = v }
        if let v = frame.override.lab { t.lab = v }
        return t
    }

    /// Effective GPS for a frame: per-frame override wins over roll default.
    public func effectiveGPS(_ frame: Frame) -> GPSLocation? {
        frame.override.gps ?? gps
    }

    /// The owned hierarchy leaves the effective tag set would write for `frame`. Mirrors exactly
    /// the slash form stored in `ExistingOwnedTags.owned` (e.g. `film/Portra 400`).
    public func effectiveOwned(_ frame: Frame) -> Set<String> {
        let t = effective(frame)
        var s = Set<String>()
        if let v = t.film   { s.insert("film/\(v)") }
        if let v = t.camera { s.insert("camera/\(v)") }
        if let v = t.lens   { s.insert("lens/\(v)") }
        if let v = t.format { s.insert("format/\(v)") }
        if let v = t.process { s.insert("process/\(v)") }
        if let v = t.scanner { s.insert("scanner/\(v)") }
        if let v = t.lab    { s.insert("lab/\(v)") }
        return s
    }

    /// True when a write would change the file: effective tags or GPS differ from on-disk state.
    public func isDirty(_ frame: Frame) -> Bool {
        if effectiveOwned(frame) != frame.existingOwned.owned { return true }
        return !gpsApproxEqual(effectiveGPS(frame), frame.existingGPS)
    }
}

/// Compares two optional GPS values tolerantly: nil==nil is true, nil-vs-value is false, and
/// present coordinates are compared rounded to ~5 decimals to absorb exiftool round-trip drift.
public func gpsApproxEqual(_ a: GPSLocation?, _ b: GPSLocation?) -> Bool {
    switch (a, b) {
    case (nil, nil): return true
    case let (x?, y?):
        func r(_ d: Double) -> Double { (d * 100_000).rounded() / 100_000 }
        return r(x.latitude) == r(y.latitude) && r(x.longitude) == r(y.longitude)
    default:
        return false
    }
}

// MARK: - Helpers

/// Trims whitespace and treats empty strings as `nil` so blank dropdowns/typing
/// don't create empty `film/` branches.
func normalize(_ s: String?) -> String? {
    guard let s = s else { return nil }
    let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
}
