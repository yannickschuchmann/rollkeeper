import SwiftUI
import AppKit
import UniformTypeIdentifiers
import RollkeeperCore

/// Observable app state bridging RollkeeperCore to the SwiftUI views.
@MainActor
final class AppModel: ObservableObject {
    // Config / gear lists.
    @Published var config: Config = .seed
    private let configStore = ConfigStore()

    // Roll state.
    @Published var frames: [Frame] = []
    @Published var defaults = TagSet(film: nil, camera: nil, lens: nil, format: "35mm", process: nil)
    @Published var selectedFrameIDs: Set<Frame.ID> = []

    // Extras.
    @Published var artist: String = ""
    @Published var copyrightText: String = ""
    @Published var note: String = ""

    // UI status.
    @Published var statusMessage: String = "Open a folder or files to begin."
    @Published var isBusy = false
    @Published var progress: Double = 0
    @Published var lastErrors: [String] = []

    private lazy var runner: ExifToolRunner? = ExifToolRunner.bundled(in: .main)

    init() {
        do {
            config = try configStore.loadOrSeed()
            // One-time migration: union the 2026-06 lens additions into an existing on-disk
            // config (the new seed only applies on first run). Guarded by a UserDefaults flag so
            // we never re-add lenses the user later deletes.
            let migrationKey = "didSeedLenses_2026_06"
            if !UserDefaults.standard.bool(forKey: migrationKey) {
                let missing = Config.lensMigration_2026_06.filter { !config.lenses.contains($0) }
                if !missing.isEmpty {
                    config.lenses.append(contentsOf: missing)
                    try? configStore.save(config)
                }
                UserDefaults.standard.set(true, forKey: migrationKey)
            }
            artist = config.artist
            copyrightText = config.copyright
        } catch {
            statusMessage = "Failed to load config: \(error.localizedDescription)"
        }
        if runner == nil {
            statusMessage = "Warning: bundled exiftool not found in app resources."
        }
    }

    // GPS is purely per-frame (each `Frame.override.gps` is authoritative; nil = no GPS). There is
    // no roll-level GPS default — coordinates legitimately differ from frame to frame, so a single
    // fallback would smear one frame's location across the whole roll (the old reopen bug).
    var roll: Roll {
        Roll(frames: frames, defaults: defaults, gps: nil)
    }

    /// The frames currently selected, in roll order.
    var selectedFrames: [Frame] {
        frames.filter { selectedFrameIDs.contains($0.id) }
    }

    func saveConfig() {
        config.artist = artist
        config.copyright = copyrightText
        try? configStore.save(config)
    }

    // MARK: - File selection

    func openFolderPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            loadFolder(url)
        }
    }

    func openFilesPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        // Constrain the panel to taggable types (TIFF/JPEG only, §1/§3) so non-taggable
        // files are visually greyed out instead of relying solely on the post-filter (#14).
        panel.allowedContentTypes = [.tiff, .jpeg]
        if panel.runModal() == .OK {
            loadFiles(panel.urls)
        }
    }

    func loadFolder(_ folder: URL) {
        let images = FileSelection.discoverImages(inFolder: folder)
        loadImages(images, label: folder.lastPathComponent)
    }

    func loadFiles(_ urls: [URL]) {
        let images = FileSelection.taggable(in: urls)
        loadImages(images, label: "\(images.count) files")
    }

    private func loadImages(_ images: [URL], label: String) {
        guard !images.isEmpty else {
            statusMessage = "No taggable images (.tif/.tiff/.jpg/.jpeg) found."
            return
        }
        // Opening a new folder/file set starts a fresh roll: reset the in-memory roll defaults
        // (and roll-level GPS/note) to initial values so folder B never inherits folder A's
        // manually-set defaults. The subsequent metadata read may still prefill these from disk.
        defaults = TagSet(film: nil, camera: nil, lens: nil, format: "35mm", process: nil)
        note = ""
        frames = images.map { Frame(url: $0) }
        selectedFrameIDs = frames.first.map { [$0.id] } ?? []
        statusMessage = "Loaded \(images.count) frames from \(label). Reading metadata…"
        readExistingMetadata(images)
    }

    /// Monotonic token so a stale read task (from a previously-opened folder) can't clobber
    /// state or flip `isBusy` after a newer load has started (finding #12).
    private var loadToken = 0

    private func readExistingMetadata(_ images: [URL]) {
        guard let runner = runner else { return }
        loadToken += 1
        let token = loadToken
        isBusy = true
        Task.detached { [weak self] in
            let reader = MetadataReader(runner: runner)
            let result = Result { try reader.load(images: images) }
            await MainActor.run {
                guard let self = self, token == self.loadToken else { return }
                switch result {
                case .failure(let error):
                    self.isBusy = false
                    self.statusMessage = "Failed to read existing metadata: \(error.localizedDescription)"
                    self.lastErrors = [error.localizedDescription]
                case .success(let loaded):
                    var prefill: TagSet? = nil
                    for i in self.frames.indices {
                        if let meta = loaded[self.frames[i].url] {
                            self.frames[i].existingOwned = meta.owned
                            self.frames[i].existingGPS = meta.gps
                            // Restore the on-disk GPS as this frame's authoritative override so each
                            // frame shows its OWN location and reads back non-dirty. (Unlike tags,
                            // GPS is per-frame, so it must NOT be funnelled through a single roll
                            // default — that was what made every frame show frame 1's coords.)
                            self.frames[i].override.gps = meta.gps
                            // Remember the first frame's current leaf values to prefill the
                            // tag defaults so the sidebar reflects existing file state (§4, #6).
                            if prefill == nil, !meta.current.isAllNil { prefill = meta.current }
                        }
                    }
                    // Only prefill defaults the user hasn't set yet (don't clobber a manual pick).
                    if let p = prefill {
                        if self.defaults.film == nil { self.defaults.film = p.film }
                        if self.defaults.camera == nil { self.defaults.camera = p.camera }
                        if self.defaults.lens == nil { self.defaults.lens = p.lens }
                        if self.defaults.format == nil { self.defaults.format = p.format }
                        if self.defaults.process == nil { self.defaults.process = p.process }
                        if self.defaults.scanner == nil { self.defaults.scanner = p.scanner }
                        if self.defaults.lab == nil { self.defaults.lab = p.lab }
                    }
                    self.isBusy = false
                    self.statusMessage = "Loaded \(self.frames.count) frames."
                }
            }
        }
    }

    // MARK: - Tag editing

    func applyDefaultsToWholeRoll(_ set: TagSet) {
        defaults = set
        statusMessage = "Applied defaults to whole roll. Existing per-frame overrides kept."
        objectWillChange.send()
    }

    func clearAllOverrides() {
        for i in frames.indices {
            // Reset tag/note overrides to roll default, but preserve per-frame GPS — GPS isn't a
            // roll-inherited tag and has its own dedicated "Clear GPS" action.
            frames[i].override = FrameOverride(gps: frames[i].override.gps)
        }
        statusMessage = "Cleared all per-frame tag overrides."
    }

    /// Apply a mutation to the override of every selected frame (immediate-apply editing).
    func applyToSelection(_ mutate: (inout FrameOverride) -> Void) {
        for i in frames.indices where selectedFrameIDs.contains(frames[i].id) {
            mutate(&frames[i].override)
        }
    }

    /// Apply a mutation to the override of every frame in the roll (used by "apply to whole roll").
    func applyToAllFrames(_ mutate: (inout FrameOverride) -> Void) {
        for i in frames.indices {
            mutate(&frames[i].override)
        }
    }

    /// Reset the selected frames' tag/note overrides to roll default, preserving per-frame GPS.
    func resetSelectionOverrides() {
        for i in frames.indices where selectedFrameIDs.contains(frames[i].id) {
            frames[i].override = FrameOverride(gps: frames[i].override.gps)
        }
    }

    /// Keyboard navigation: collapse the selection to a single frame at `offset` relative to the
    /// current anchor (the last selected frame in roll order, or the first if none).
    func selectFrame(offset: Int) {
        guard !frames.isEmpty else { return }
        let anchorIdx: Int
        if let id = frames.last(where: { selectedFrameIDs.contains($0.id) })?.id,
           let idx = frames.firstIndex(where: { $0.id == id }) {
            anchorIdx = idx
        } else {
            anchorIdx = 0
        }
        let next = max(0, min(frames.count - 1, anchorIdx + offset))
        selectedFrameIDs = [frames[next].id]
    }

    var extras: WriteExtras {
        WriteExtras(artist: artist, copyright: copyrightText, note: note.isEmpty ? nil : note)
    }

    // MARK: - Write

    func write() {
        guard let runner = runner else {
            statusMessage = "Cannot write: bundled exiftool not found."
            return
        }
        guard !frames.isEmpty else { return }
        isBusy = true
        progress = 0
        lastErrors = []
        let roll = self.roll
        let extras = self.extras
        Task.detached { [weak self] in
            let coordinator = WriteCoordinator(runner: runner)
            do {
                let report = try coordinator.write(roll: roll, extras: extras) { done, total in
                    Task { @MainActor in self?.progress = Double(done) / Double(max(total, 1)) }
                }
                await MainActor.run {
                    guard let self = self else { return }
                    self.progress = 1
                    if report.allOK {
                        self.statusMessage = "Wrote metadata to \(self.frames.count) sidecar(s) successfully."
                    } else {
                        self.lastErrors = report.failures.map { $0.runResult.stderr }
                        self.statusMessage = "Write completed with \(report.failures.count) error group(s)."
                    }
                    // Re-read existingOwned from disk so subsequent writes stay scoped. This is
                    // robust to partial failures (we read the actual file state rather than
                    // reconstructing from the intended effective set, finding #9). isBusy stays
                    // true until the refresh completes.
                    self.refreshOwnedAfterWrite()
                }
            } catch {
                await MainActor.run {
                    self?.isBusy = false
                    self?.statusMessage = "Write failed: \(error.localizedDescription)"
                }
            }
        }
    }

    /// Re-read the sidecars after a write to refresh each frame's `existingOwned` from the
    /// actual on-disk state. Robust to partial-failure groups (finding #9): a group that
    /// failed keeps its real owned set rather than the intended-but-unwritten effective set.
    private func refreshOwnedAfterWrite() {
        guard let runner = runner else { isBusy = false; return }
        let images = frames.map { $0.url }
        loadToken += 1
        let token = loadToken
        Task.detached { [weak self] in
            let reader = MetadataReader(runner: runner)
            let loaded = (try? reader.load(images: images)) ?? [:]
            await MainActor.run {
                guard let self = self, token == self.loadToken else { return }
                for i in self.frames.indices {
                    let meta = loaded[self.frames[i].url]
                    self.frames[i].existingOwned = meta?.owned ?? .init()
                    self.frames[i].existingGPS = meta?.gps
                    // Re-sync the override to the actual on-disk GPS so nothing is left "dirty"
                    // after a successful write (and a partial-failure group keeps its real state).
                    self.frames[i].override.gps = meta?.gps
                }
                self.isBusy = false
            }
        }
    }
}
