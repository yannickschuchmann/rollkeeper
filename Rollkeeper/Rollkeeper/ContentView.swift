import SwiftUI
import RollkeeperCore

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            if model.frames.isEmpty {
                emptyState
            } else {
                HSplitView {
                    FilmstripView()
                        .frame(minWidth: 140, idealWidth: 170, maxWidth: 220)
                    PreviewView()
                        .frame(minWidth: 320)
                    TagsSidebar()
                        .frame(minWidth: 260, idealWidth: 300, maxWidth: 360)
                }
            }
            Divider()
            statusBar
        }
    }

    private var toolbar: some View {
        HStack {
            Button("Open Folder") { model.openFolderPanel() }
            Button("Open Files…") { model.openFilesPanel() }
            if !model.frames.isEmpty {
                Button(role: .destructive) {
                    model.clearAllOverrides()
                } label: {
                    Label("Clear all overrides", systemImage: "trash")
                }
            }
            Spacer()
            if !model.frames.isEmpty {
                Text("roll: \(model.frames.count) frames")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "film.stack")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Text("Open a folder (roll), multiple files, or one file.")
                .foregroundStyle(.secondary)
            Text("Taggable: .tif / .tiff / .jpg / .jpeg")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var statusBar: some View {
        VStack(spacing: 4) {
            HStack {
                Text(model.statusMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Button {
                    model.write()
                } label: {
                    Label("Write metadata", systemImage: "square.and.arrow.down")
                }
                .disabled(model.frames.isEmpty || model.isBusy)
                .keyboardShortcut("s", modifiers: .command)
            }
            if model.isBusy {
                ProgressView(value: model.progress)
            }
            if !model.lastErrors.isEmpty {
                DisclosureGroup("Errors (\(model.lastErrors.count))") {
                    ForEach(Array(model.lastErrors.enumerated()), id: \.offset) { _, e in
                        Text(e).font(.caption.monospaced()).foregroundStyle(.red)
                    }
                }
            }
        }
        .padding(10)
    }
}
