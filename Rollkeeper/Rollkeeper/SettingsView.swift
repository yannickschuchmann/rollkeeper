import SwiftUI
import RollkeeperCore

/// Settings pane (Phase 4): edit persisted gear lists + artist/copyright defaults.
struct SettingsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        TabView {
            GearListEditor(title: "Cameras",
                           items: Binding(get: { model.config.cameras },
                                          set: { model.config.cameras = $0 }))
                .tabItem { Label("Cameras", systemImage: "camera") }

            GearListEditor(title: "Lenses",
                           items: Binding(get: { model.config.lenses },
                                          set: { model.config.lenses = $0 }))
                .tabItem { Label("Lenses", systemImage: "camera.aperture") }

            GearListEditor(title: "Formats",
                           items: Binding(get: { model.config.formats },
                                          set: { model.config.formats = $0 }))
                .tabItem { Label("Formats", systemImage: "ruler") }

            GearListEditor(title: "Processes",
                           items: Binding(get: { model.config.processes },
                                          set: { model.config.processes = $0 }))
                .tabItem { Label("Processes", systemImage: "flask") }

            GearListEditor(title: "Scanners",
                           items: Binding(get: { model.config.scanners },
                                          set: { model.config.scanners = $0 }))
                .tabItem { Label("Scanners", systemImage: "scanner") }

            GearListEditor(title: "Labs",
                           items: Binding(get: { model.config.labs },
                                          set: { model.config.labs = $0 }))
                .tabItem { Label("Labs", systemImage: "building.2") }

            DefaultsEditor()
                .tabItem { Label("Defaults", systemImage: "person") }
        }
        .frame(width: 460, height: 380)
        .onDisappear { model.saveConfig() }
    }
}

struct GearListEditor: View {
    let title: String
    @Binding var items: [String]
    @State private var newItem = ""

    var body: some View {
        VStack(alignment: .leading) {
            List {
                ForEach(items.indices, id: \.self) { i in
                    TextField("", text: Binding(get: { items[i] }, set: { items[i] = $0 }))
                }
                .onDelete { items.remove(atOffsets: $0) }
            }
            HStack {
                TextField("Add \(title.dropLast())…", text: $newItem)
                Button("Add") {
                    let t = newItem.trimmingCharacters(in: .whitespaces)
                    if !t.isEmpty { items.append(t); newItem = "" }
                }
            }
        }
        .padding()
    }
}

struct DefaultsEditor: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            TextField("Artist", text: $model.artist)
            TextField("Copyright", text: $model.copyrightText)
            Toggle("Keep .xmp backups", isOn: $model.config.keepBackups)
            Text("Config: ~/Library/Application Support/com.yannickschuchmann.rollkeeper/config.json")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding()
    }
}
