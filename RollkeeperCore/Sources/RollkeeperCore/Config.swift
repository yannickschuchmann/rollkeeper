import Foundation

/// A brand-grouped collection of films (group label is UI-only, not written).
public struct FilmGroup: Codable, Equatable, Sendable {
    public var brand: String
    public var films: [String]

    public init(brand: String, films: [String]) {
        self.brand = brand
        self.films = films
    }
}

/// The persisted gear lists + artist/copyright defaults (§4 config schema).
public struct Config: Codable, Equatable, Sendable {
    public var cameras: [String]
    public var lenses: [String]
    public var filmGroups: [FilmGroup]
    public var formats: [String]
    public var processes: [String]
    public var scanners: [String]
    public var labs: [String]
    public var artist: String
    public var copyright: String
    public var keepBackups: Bool

    public init(cameras: [String], lenses: [String], filmGroups: [FilmGroup],
                formats: [String], processes: [String] = Config.defaultProcesses,
                scanners: [String] = Config.defaultScanners,
                labs: [String] = Config.defaultLabs,
                artist: String, copyright: String, keepBackups: Bool) {
        self.cameras = cameras
        self.lenses = lenses
        self.filmGroups = filmGroups
        self.formats = formats
        self.processes = processes
        self.scanners = scanners
        self.labs = labs
        self.artist = artist
        self.copyright = copyright
        self.keepBackups = keepBackups
    }

    /// Decodes tolerantly so configs written before scanner/lab support (which lack those
    /// keys) still load, falling back to the curated default suggestion lists.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cameras = try c.decode([String].self, forKey: .cameras)
        lenses = try c.decode([String].self, forKey: .lenses)
        filmGroups = try c.decode([FilmGroup].self, forKey: .filmGroups)
        formats = try c.decode([String].self, forKey: .formats)
        processes = try c.decodeIfPresent([String].self, forKey: .processes) ?? Config.defaultProcesses
        scanners = try c.decodeIfPresent([String].self, forKey: .scanners) ?? Config.defaultScanners
        labs = try c.decodeIfPresent([String].self, forKey: .labs) ?? Config.defaultLabs
        artist = try c.decode(String.self, forKey: .artist)
        copyright = try c.decode(String.self, forKey: .copyright)
        keepBackups = try c.decode(Bool.self, forKey: .keepBackups)
    }

    /// Flat list of all film names across groups (for matching / fallbacks).
    public var allFilms: [String] { filmGroups.flatMap { $0.films } }

    /// Curated film development process suggestions (the common color/B&W chemistries).
    public static let defaultProcesses: [String] = [
        "C-41",
        "E-6",
        "ECN-2",
        "Black & White"
    ]

    /// Curated scanner suggestions (Noritsu / Frontier are the dominant lab scanners).
    public static let defaultScanners: [String] = [
        "Noritsu HS-1800",
        "Noritsu LS-600",
        "Frontier SP-3000",
        "Frontier SP-500"
    ]

    /// Curated lab suggestions — popular film labs between Portugal and Germany.
    public static let defaultLabs: [String] = [
        "Carmencita Film Lab",
        "Formosa Film Lab",
        "Silbersalz35",
        "Safelight Berlin",
        "Foto Görtz",
        "Photographique"
    ]

    /// The seed config shipped on first run (§4 — the user's actual gear).
    public static let seed = Config(
        cameras: [
            "Praktica MTL5",
            "Praktica MTL3"
        ],
        lenses: [
            "Carl Zeiss Jena Pancolar MC 50mm f/1.8",
            "Carl Zeiss Jena Pancolar 50mm f/1.8",
            "Carl Zeiss Jena Sonnar MC 135mm f/3.5",
            "Pentacon MC Auto 29mm f/2.8",
            "Pentacon MC Auto 50mm f/1.8",
            "Revuenon Special 35mm f/2.8",
            "Makinon MC Auto 135mm f/2.8",
            "Exaktar 135mm f/2.8",
            "Vivitar 70-210mm f/4.5-5.6",
            "Beroflex MC 80-200mm f/4.5-5.2"
        ],
        filmGroups: [
            FilmGroup(brand: "CineStill", films: ["CineStill 800T", "CineStill 400D", "CineStill 50D"]),
            FilmGroup(brand: "Kodak", films: ["Kodak Gold 200", "Kodak UltraMax 400", "Kodak Portra 160", "Kodak Portra 400", "Kodak Portra 800", "Kodak Ektar 100", "Kodak ColorPlus 200", "Kodak Tri-X 400"]),
            FilmGroup(brand: "Fujifilm", films: ["Fujicolor C200", "Fujicolor 200", "Fujifilm Superia X-TRA 400", "Fujifilm Pro 400H", "Fujifilm Velvia 50", "Fujifilm Velvia 100", "Fujifilm Provia 100F", "Fujifilm Acros 100 II"]),
            FilmGroup(brand: "Ilford", films: ["Ilford HP5 Plus 400", "Ilford Delta 3200", "Ilford XP2 Super 400", "Ilford FP4 Plus 125", "Ilford Pan F Plus 50"]),
            FilmGroup(brand: "Kono", films: ["Kono Rollo Retro 400"]),
            FilmGroup(brand: "Wolfen", films: ["Wolfen NC500"]),
            FilmGroup(brand: "Silbersalz", films: ["Silbersalz35 250D", "Silbersalz35 500T"]),
            FilmGroup(brand: "Film Onehundred", films: ["Film Onehundred 100", "Film Onehundred 400", "Film Onehundred 800"])
        ],
        formats: ["35mm"],
        artist: "Yannick Schuchmann",
        copyright: "© Yannick Schuchmann",
        keepBackups: false
    )

    /// One-time lens additions (2026-06) unioned into an existing on-disk config so users
    /// whose `config.json` predates the seed change still get them. See AppModel.init().
    public static let lensMigration_2026_06: [String] = [
        "Pentacon MC Auto 50mm f/1.8",
        "Revuenon Special 35mm f/2.8",
        "Makinon MC Auto 135mm f/2.8",
        "Exaktar 135mm f/2.8",
        "Vivitar 70-210mm f/4.5-5.6",
        "Beroflex MC 80-200mm f/4.5-5.2"
    ]
}

/// Loads/saves the config at `~/Library/Application Support/<bundle-id>/config.json`,
/// seeding it on first run.
public final class ConfigStore {
    public let url: URL

    public init(bundleID: String = "com.yannickschuchmann.rollkeeper",
                fileManager: FileManager = .default) {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.url = appSupport.appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("config.json")
    }

    /// For tests: an explicit URL.
    public init(url: URL) { self.url = url }

    /// Loads the config, seeding (and writing) the default if none exists.
    public func loadOrSeed() throws -> Config {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode(Config.self, from: data)
        }
        try save(.seed)
        return .seed
    }

    public func save(_ config: Config) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(config).write(to: url, options: .atomic)
    }
}
