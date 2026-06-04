import SwiftUI
import MapKit
import CoreLocation
import RollkeeperCore

/// Reusable inline GPS editor: address/place search (primary), tap-to-pin map, and a secondary
/// raw "lat, long" field. It does NOT own where coordinates go — it reports a chosen coordinate
/// (or a clear request) to the host via callbacks, so the sidebar can apply it to the selection
/// or the whole roll, mirroring the tag-editing flow.
struct GPSEditor: View {
    /// The coordinate to render as the current pin (nil = no pin). Drives the map/raw field.
    let coordinate: GPSLocation?
    /// True when the selection's GPS differs across frames (shown as "<mixed>").
    var isMixed: Bool = false
    /// Number of frames currently selected (for clear/apply button labels).
    var selectionCount: Int = 0
    /// How many of the selected frames currently carry a GPS coordinate (gates the Clear button).
    var gpsCount: Int = 0
    /// Called when the user picks/searches/parses a coordinate.
    let onPick: (GPSLocation) -> Void
    /// Called when the user clears GPS from the selected frames.
    let onClear: () -> Void
    /// Called to apply the current pending coordinate to the whole roll.
    let onApplyToRoll: (GPSLocation) -> Void

    @State private var query = ""
    @State private var raw = ""
    @State private var pending: CLLocationCoordinate2D?
    @State private var searchMessage: String?
    @State private var camera = MapCameraPosition.region(
        MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 51.5, longitude: 0),
                           span: MKCoordinateSpan(latitudeDelta: 8, longitudeDelta: 8)))

    private let geocoder = CLGeocoder()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Current GPS summary, mirroring the tag dropdowns' "<mixed>" / value display.
            HStack {
                Text("Current:").foregroundStyle(.secondary)
                Text(currentLabel).font(.callout)
            }

            // Primary input: address / place search.
            HStack {
                TextField("Search address or place", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { search() }
                Button("Search") { search() }
            }
            if let msg = searchMessage {
                Text(msg).font(.caption).foregroundStyle(.secondary)
            }

            // Map is always visible (tap to drop/move the pin for the selected frames).
            MapReader { mapProxy in
                Map(position: $camera) {
                    if let p = pending {
                        Marker("", coordinate: p).tint(.red)
                    }
                }
                .onTapGesture { location in
                    if let coord = mapProxy.convert(location, from: .local) {
                        setPending(coord)
                    }
                }
            }
            .frame(height: 180)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .center) {
                if isMixed {
                    Text("Frames have different locations")
                        .font(.caption)
                        .padding(6)
                        .background(.thinMaterial, in: Capsule())
                }
            }

            // Secondary raw-coordinate field for power users.
            HStack {
                TextField("lat, long", text: $raw)
                    .textFieldStyle(.roundedBorder)
                Button("Parse") { parseRaw() }
            }

            HStack {
                Button(role: .destructive) {
                    pending = nil
                    raw = ""
                    onClear()
                } label: {
                    Text(clearLabel)
                }
                .disabled(gpsCount == 0)
                Spacer()
                Button("Apply to whole roll") {
                    if let g = pendingGPS { onApplyToRoll(g) }
                }
                .disabled(pendingGPS == nil)
            }
        }
        .onAppear(perform: syncFromCoordinate)
        .onChange(of: coordinateKey) { _, _ in syncFromCoordinate() }
    }

    // MARK: - Derived

    private var currentLabel: String {
        if isMixed { return "<mixed>" }
        if let g = coordinate { return String(format: "%.6f, %.6f", g.latitude, g.longitude) }
        return "No GPS set"
    }

    /// Spells out exactly what Clear will do, so it isn't ambiguous about its scope.
    private var clearLabel: String {
        guard gpsCount > 0 else { return "Clear GPS" }
        if selectionCount <= 1 { return "Clear GPS" }
        return "Clear GPS from \(gpsCount) frame\(gpsCount == 1 ? "" : "s")"
    }

    /// A stable identity for the incoming coordinate so we only re-sync when it actually changes.
    private var coordinateKey: String {
        if isMixed { return "mixed" }
        if let g = coordinate { return String(format: "%.6f,%.6f", g.latitude, g.longitude) }
        return "nil"
    }

    private var pendingGPS: GPSLocation? {
        guard let p = pending else { return nil }
        return GPSLocation(latitude: p.latitude, longitude: p.longitude)
    }

    // MARK: - Actions

    private func syncFromCoordinate() {
        if let g = coordinate, !isMixed {
            let c = CLLocationCoordinate2D(latitude: g.latitude, longitude: g.longitude)
            pending = c
            raw = String(format: "%.6f, %.6f", g.latitude, g.longitude)
            recenter(c, span: 0.5)
        } else {
            pending = nil
            raw = ""
        }
    }

    private func setPending(_ coord: CLLocationCoordinate2D) {
        pending = coord
        raw = String(format: "%.6f, %.6f", coord.latitude, coord.longitude)
        onPick(GPSLocation(latitude: coord.latitude, longitude: coord.longitude))
    }

    private func parseRaw() {
        guard let g = GPSEditor.parse(raw) else { searchMessage = "Couldn't parse coordinates."; return }
        searchMessage = nil
        let c = CLLocationCoordinate2D(latitude: g.latitude, longitude: g.longitude)
        recenter(c, span: 0.5)
        setPending(c)
    }

    private func search() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        searchMessage = "Searching…"
        geocoder.geocodeAddressString(q) { placemarks, _ in
            // CLGeocoder calls back on the main queue.
            guard let loc = placemarks?.first?.location else {
                searchMessage = "No results."
                return
            }
            searchMessage = nil
            let c = loc.coordinate
            recenter(c, span: 0.2)
            setPending(c)
        }
    }

    private func recenter(_ c: CLLocationCoordinate2D, span: Double) {
        camera = .region(MKCoordinateRegion(center: c,
                            span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span)))
    }

    /// Parse "lat, long" signed decimals (§7 floor).
    static func parse(_ s: String) -> GPSLocation? {
        let parts = s.split(whereSeparator: { $0 == "," || $0 == " " })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard parts.count == 2, let lat = Double(parts[0]), let lon = Double(parts[1]) else { return nil }
        return GPSLocation(latitude: lat, longitude: lon)
    }
}
