import SwiftUI
import RollkeeperCore

/// Sentinel shown in a dropdown when the selected frames don't all share the same value.
private let mixed = "<mixed>"

struct TagsSidebar: View {
    @EnvironmentObject var model: AppModel

    // Local editing buffers — the dropdowns are the source of truth. Editing one immediately
    // overrides every selected frame. A buffer equal to `mixed` means "values differ across the
    // selection"; the user picking a real value collapses them.
    @State private var film: String = ""
    @State private var camera: String = ""
    @State private var lens: String = ""
    @State private var format: String = "35mm"
    @State private var process: String = ""
    @State private var scanner: String = ""
    @State private var lab: String = ""

    var body: some View {
        Form {
            Section("Tags") {
                GearPicker(label: "Film", selection: $film, groups: model.config.filmGroups)
                    .onChange(of: film) { old, new in apply(field: \.film, old: old, new: new) }
                FlatPicker(label: "Camera", selection: $camera, options: model.config.cameras)
                    .onChange(of: camera) { old, new in apply(field: \.camera, old: old, new: new) }
                FlatPicker(label: "Lens", selection: $lens, options: model.config.lenses)
                    .onChange(of: lens) { old, new in apply(field: \.lens, old: old, new: new) }
                FlatPicker(label: "Format", selection: $format, options: model.config.formats)
                    .onChange(of: format) { old, new in apply(field: \.format, old: old, new: new) }
                FlatPicker(label: "Process", selection: $process, options: model.config.processes)
                    .onChange(of: process) { old, new in apply(field: \.process, old: old, new: new) }
                FlatPicker(label: "Scanner", selection: $scanner, options: model.config.scanners)
                    .onChange(of: scanner) { old, new in apply(field: \.scanner, old: old, new: new) }
                FlatPicker(label: "Lab", selection: $lab, options: model.config.labs)
                    .onChange(of: lab) { old, new in apply(field: \.lab, old: old, new: new) }
            }

            Section {
                Button("Apply to whole roll") {
                    applyToWholeRoll()
                }
                .buttonStyle(.borderedProminent)

                Button("Reset to roll default") {
                    model.resetSelectionOverrides()
                    syncFromSelection()
                }
                .disabled(resetDisabled)
            }

            Section("GPS") {
                GPSEditor(
                    coordinate: selectionGPS,
                    isMixed: selectionGPSMixed,
                    selectionCount: model.selectedFrames.count,
                    gpsCount: selectionGPSCount,
                    onPick: { g in model.applyToSelection { $0.gps = g } },
                    onClear: { model.applyToSelection { $0.gps = nil } },
                    onApplyToRoll: { g in model.applyToAllFrames { $0.gps = g } }
                )
            }

            CopyrightSection()
        }
        .formStyle(.grouped)
        .onAppear(perform: syncFromSelection)
        .onChange(of: model.selectedFrameIDs) { _, _ in syncFromSelection() }
    }

    // MARK: - Reset enablement

    private var resetDisabled: Bool {
        let sel = model.selectedFrames
        // GPS is excluded: "Reset to roll default" is a tag action and must not wipe per-frame GPS.
        return sel.isEmpty || sel.allSatisfy { $0.override.hasNoTagOverrides }
    }

    // MARK: - GPS helpers

    /// The shared effective GPS across the selection, or nil if none/mixed.
    private var selectionGPS: GPSLocation? {
        let sel = model.selectedFrames
        guard !sel.isEmpty else { return nil }
        let values = sel.map { model.roll.effectiveGPS($0) }
        let first = values.first ?? nil
        return values.allSatisfy { gpsApproxEqual($0, first) } ? first : nil
    }

    /// How many selected frames currently carry a GPS coordinate (drives the Clear button).
    private var selectionGPSCount: Int {
        model.selectedFrames.filter { model.roll.effectiveGPS($0) != nil }.count
    }

    private var selectionGPSMixed: Bool {
        let sel = model.selectedFrames
        guard sel.count > 1 else { return false }
        let values = sel.map { model.roll.effectiveGPS($0) }
        let first = values.first ?? nil
        return !values.allSatisfy { gpsApproxEqual($0, first) }
    }

    // MARK: - Immediate-apply for tag dropdowns

    /// Apply a dropdown change to every selected frame's override. Empty string = inherit
    /// roll default (clears the override field). Ignores programmatic re-syncs to `mixed`.
    private func apply(field: WritableKeyPath<FrameOverride, String?>, old: String, new: String) {
        guard new != old, new != mixed else { return }
        let value: String? = new.isEmpty ? nil : new
        model.applyToSelection { $0[keyPath: field] = value }
        // Re-sync so a previously-mixed buffer collapses to the new shared value, and the
        // dirty indicator (which reads the model) stays consistent.
        syncFromSelection()
    }

    /// "Apply to whole roll": push each non-mixed buffer into the roll defaults. Mixed fields
    /// are left untouched so a heterogeneous selection doesn't flatten unrelated branches.
    private func applyToWholeRoll() {
        var set = model.defaults
        if film != mixed   { set.film = film.isEmpty ? nil : film }
        if camera != mixed { set.camera = camera.isEmpty ? nil : camera }
        if lens != mixed   { set.lens = lens.isEmpty ? nil : lens }
        if format != mixed { set.format = format.isEmpty ? nil : format }
        if process != mixed { set.process = process.isEmpty ? nil : process }
        if scanner != mixed { set.scanner = scanner.isEmpty ? nil : scanner }
        if lab != mixed { set.lab = lab.isEmpty ? nil : lab }
        model.applyDefaultsToWholeRoll(set)
        syncFromSelection()
    }

    // MARK: - Sync (selection → buffers)

    /// Compute, per field, the set of EFFECTIVE values across the selection. If all share a value
    /// show it (empty for nil); if they differ show `mixed`. Falls back to roll defaults when the
    /// selection is empty.
    private func syncFromSelection() {
        let sel = model.selectedFrames
        guard !sel.isEmpty else {
            film = model.defaults.film ?? ""
            camera = model.defaults.camera ?? ""
            lens = model.defaults.lens ?? ""
            format = model.defaults.format ?? ""
            process = model.defaults.process ?? ""
            scanner = model.defaults.scanner ?? ""
            lab = model.defaults.lab ?? ""
            return
        }
        film = shared { model.roll.effective($0).film }
        camera = shared { model.roll.effective($0).camera }
        lens = shared { model.roll.effective($0).lens }
        format = shared { model.roll.effective($0).format }
        process = shared { model.roll.effective($0).process }
        scanner = shared { model.roll.effective($0).scanner }
        lab = shared { model.roll.effective($0).lab }
    }

    /// Reduce a per-frame value across the selection to a shared string, `""` (nil), or `mixed`.
    private func shared(_ value: (Frame) -> String?) -> String {
        let strings = model.selectedFrames.map { value($0) ?? "" }
        guard let first = strings.first else { return "" }
        return strings.allSatisfy { $0 == first } ? first : mixed
    }
}

/// Flat dropdown allowing a "(none)" selection, free typing, and the `<mixed>` sentinel.
struct FlatPicker: View {
    let label: String
    @Binding var selection: String
    let options: [String]

    var body: some View {
        Picker(label, selection: $selection) {
            Text("(none)").tag("")
            ForEach(options, id: \.self) { Text($0).tag($0) }
            // Show the current selection (free-typed value OR the <mixed> sentinel) so the
            // picker can render it even though it isn't a real menu choice.
            if !selection.isEmpty && !options.contains(selection) {
                Text(selection).tag(selection)
            }
        }
    }
}

/// Brand-grouped film picker; the brand label is UI-only (§4). Renders the `<mixed>` sentinel
/// (or a free-typed value) as a synthetic tag when it isn't one of the listed films.
struct GearPicker: View {
    let label: String
    @Binding var selection: String
    let groups: [FilmGroup]

    private var allFilms: [String] { groups.flatMap { $0.films } }

    /// UI-only disambiguation notes. The tag value written to XMP stays clean (the dict key);
    /// only the picker label gets the suffix.
    private static let displayNotes: [String: String] = [
        "Fujicolor C200": "Fujicolor C200 (until 2023)",
        "Fujicolor 200": "Fujicolor 200 (since 2023)"
    ]

    private func displayLabel(_ film: String) -> String {
        Self.displayNotes[film] ?? film
    }

    var body: some View {
        Picker(label, selection: $selection) {
            Text("(none)").tag("")
            ForEach(groups, id: \.brand) { group in
                Section(group.brand) {
                    ForEach(group.films, id: \.self) { Text(displayLabel($0)).tag($0) }
                }
            }
            if !selection.isEmpty && !allFilms.contains(selection) {
                Text(selection).tag(selection)
            }
        }
    }
}

struct CopyrightSection: View {
    @EnvironmentObject var model: AppModel
    @State private var expanded = false

    var body: some View {
        Section(isExpanded: $expanded) {
            TextField("Artist", text: $model.artist)
            TextField("Copyright", text: $model.copyrightText)
            TextField("Note", text: $model.note, axis: .vertical)
        } header: {
            Text("Copyright / Notes")
        }
    }
}
