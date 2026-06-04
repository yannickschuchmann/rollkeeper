import Foundation

/// The metadata read back for one file: the owned hierarchy items present and any GPS.
public struct LoadedMetadata: Equatable, Sendable {
    /// All owned-branch hierarchy values found (film/ camera/ lens/ format/).
    public var owned: ExistingOwnedTags
    public var gps: GPSLocation?
    /// The current leaf value per branch, if any (for prefilling the UI).
    public var current: TagSet

    public init(owned: ExistingOwnedTags = .init(), gps: GPSLocation? = nil, current: TagSet = TagSet(format: nil)) {
        self.owned = owned
        self.gps = gps
        self.current = current
    }
}

/// Pure helpers for `MetadataReader`: builds the read args and parses exiftool `-j` JSON.
/// The actual process execution lives in `MetadataReader` (uses `ExifToolRunner`).
public enum MetadataParsing {

    /// Build args for ONE `exiftool -j` invocation reading the four keyword tags + GPS
    /// for the given files. Reads the sidecar if present, else the embedded original.
    ///
    /// For each frame we read the file we should source from: if `<file>.ext.xmp` exists,
    /// read that; otherwise read the original. Caller passes the already-resolved source paths.
    public static func readArguments(sourcePaths: [String]) -> [String] {
        var args = [
            "-j",                          // JSON output
            "-G1",                         // group names (so we can disambiguate)
            "-n",                          // numeric: GPS as SIGNED decimals (refs applied).
                                           // Without -n, embedded EXIF GPSLatitude/Longitude
                                           // come back as unsigned magnitudes and the S/W sign
                                           // lives only in GPSLatitudeRef/GPSLongitudeRef — which
                                           // we don't read — so southern/western coords would be
                                           // silently positive. -n folds the ref into the sign.
            "-XMP-digiKam:TagsList",
            "-XMP-lr:HierarchicalSubject",
            "-XMP-microsoft:LastKeywordXMP",
            "-XMP-dc:Subject",
            "-XMP:GPSLatitude",
            "-XMP:GPSLongitude",
            "-GPSLatitude",                // also embedded EXIF GPS (in case of original)
            "-GPSLongitude"
        ]
        args.append(contentsOf: sourcePaths)
        return args
    }

    /// Parse exiftool `-j` JSON output into per-source-path metadata.
    /// Returns a map keyed by the `SourceFile` exiftool reports.
    public static func parse(jsonData: Data) throws -> [String: LoadedMetadata] {
        var out: [String: LoadedMetadata] = [:]
        for (source, meta) in try parseOrdered(jsonData: jsonData) {
            out[source] = meta
        }
        return out
    }

    /// Parse exiftool `-j` JSON output preserving the array order. exiftool emits one
    /// object per input file in the order the paths were supplied (even files with no
    /// metadata get an object carrying `SourceFile`), so callers can match results back
    /// to inputs by index instead of by fragile path normalisation (finding #3).
    public static func parseOrdered(jsonData: Data) throws -> [(source: String, meta: LoadedMetadata)] {
        guard let arr = try JSONSerialization.jsonObject(with: jsonData) as? [[String: Any]] else {
            return []
        }
        return arr.map { obj in
            ((obj["SourceFile"] as? String) ?? "", parseObject(obj))
        }
    }

    static func parseObject(_ obj: [String: Any]) -> LoadedMetadata {
        // TagsList is the most reliable hierarchy source. Values may be a String or [String]
        // and keys may be group-qualified (e.g. "XMP-digiKam:TagsList") because of -G1.
        let tagsList = stringArray(forSuffix: "TagsList", in: obj)
        let hierarchical = stringArray(forSuffix: "HierarchicalSubject", in: obj)

        // Collect owned hierarchy values from TagsList (slash form) and HierarchicalSubject (pipe form).
        var owned = Set<String>()
        var current = TagSet(format: nil)

        for value in tagsList {
            if let branch = ExifCommandBuilder.ownedBranch(of: value) {
                owned.insert(value)
                setCurrent(&current, branch: branch,
                           leaf: ExifCommandBuilder.leafValue(value, branch: branch))
            }
        }
        // Also fold in HierarchicalSubject (pipe), normalising to slash form. Some files carry
        // the hierarchy ONLY here (not in TagsList), so feed `current` from it too when the
        // branch wasn't already populated from TagsList.
        for value in hierarchical {
            if let slash = slashForm(value), let branch = ExifCommandBuilder.ownedBranch(of: slash) {
                owned.insert(slash)
                if ExifCommandBuilder.value(for: branch, in: current) == nil {
                    setCurrent(&current, branch: branch,
                               leaf: ExifCommandBuilder.leafValue(slash, branch: branch))
                }
            }
        }

        // GPS: prefer XMP, fall back to embedded EXIF.
        let lat = doubleValue(forSuffix: "GPSLatitude", in: obj)
        let lon = doubleValue(forSuffix: "GPSLongitude", in: obj)
        var gps: GPSLocation? = nil
        if let lat = lat, let lon = lon {
            gps = GPSLocation(latitude: lat, longitude: lon)
        }

        return LoadedMetadata(owned: ExistingOwnedTags(owned: owned), gps: gps, current: current)
    }

    static func setCurrent(_ t: inout TagSet, branch: TagBranch, leaf: String) {
        switch branch {
        case .film: t.film = leaf
        case .camera: t.camera = leaf
        case .lens: t.lens = leaf
        case .format: t.format = leaf
        case .process: t.process = leaf
        case .scanner: t.scanner = leaf
        case .lab: t.lab = leaf
        }
    }

    /// `film|Portra 400` → `film/Portra 400` if it's an owned branch, else nil.
    static func slashForm(_ piped: String) -> String? {
        for branch in TagBranch.allCases {
            let p = branch.rawValue + "|"
            if piped.hasPrefix(p) {
                return branch.prefix + String(piped.dropFirst(p.count))
            }
        }
        return nil
    }

    // MARK: - JSON value extraction (tolerant of -G1 group prefixes)

    /// Look up a value by its (group-stripped) tag name, tolerating `-G1` group prefixes
    /// like `XMP-digiKam:TagsList`. NOTE: this matches on the segment AFTER the last colon,
    /// so it is only unambiguous because the tags we request have distinct final segments
    /// (TagsList, HierarchicalSubject, LastKeywordXMP, Subject, GPSLatitude, GPSLongitude).
    /// If the read arg list ever grows tags that share a final segment, switch to matching
    /// the full `group:tag` name instead.
    static func value(forSuffix suffix: String, in obj: [String: Any]) -> Any? {
        if let exact = obj[suffix] { return exact }
        for (k, v) in obj where k == suffix || k.hasSuffix(":" + suffix) {
            return v
        }
        return nil
    }

    static func stringArray(forSuffix suffix: String, in obj: [String: Any]) -> [String] {
        guard let v = value(forSuffix: suffix, in: obj) else { return [] }
        if let s = v as? String {
            // exiftool may join multi-values with ", " when not in struct mode; but with -j
            // a list is usually an array. Guard the single-string case anyway.
            return [s]
        }
        if let arr = v as? [Any] {
            return arr.compactMap { $0 as? String }
        }
        return []
    }

    static func doubleValue(forSuffix suffix: String, in obj: [String: Any]) -> Double? {
        guard let v = value(forSuffix: suffix, in: obj) else { return nil }
        if let d = v as? Double { return d }
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return parseCoordinate(s) }
        return nil
    }

    /// Parse a coordinate string. exiftool with `-n` would give a number; without, it may give
    /// a signed decimal string or DMS. We accept signed decimal and "DD deg MM' SS.ss\" N".
    static func parseCoordinate(_ s: String) -> Double? {
        let trimmed = s.trimmingCharacters(in: .whitespaces)
        if let d = Double(trimmed) { return d }
        // DMS with hemisphere ref, e.g. "51 deg 28' 48.00\" N"
        let scanner = Scanner(string: trimmed)
        guard let deg = scanner.scanDouble() else { return nil }
        _ = scanner.scanUpToCharacters(from: .decimalDigits)
        var min = 0.0, sec = 0.0
        if let m = scanner.scanDouble() {
            min = m
            _ = scanner.scanUpToCharacters(from: .decimalDigits)
            sec = scanner.scanDouble() ?? 0
        }
        var decimal = deg + min / 60 + sec / 3600
        let upper = trimmed.uppercased()
        if upper.contains("S") || upper.contains("W") { decimal = -decimal }
        return decimal
    }
}
