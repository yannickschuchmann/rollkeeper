import SwiftUI
import RollkeeperCore

struct FilmstripView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollViewReader { proxy in
            List(selection: $model.selectedFrameIDs) {
                ForEach(model.frames) { frame in
                    FilmstripCell(frame: frame)
                        .tag(frame.id)
                        .id(frame.id)
                }
            }
            .listStyle(.sidebar)
            .onChange(of: model.selectedFrameIDs) { _, ids in
                if let id = model.frames.last(where: { ids.contains($0.id) })?.id {
                    withAnimation { proxy.scrollTo(id) }
                }
            }
        }
    }
}

struct FilmstripCell: View {
    @EnvironmentObject var model: AppModel
    let frame: Frame
    @State private var thumb: NSImage?

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 4).fill(.quaternary)
                if let thumb = thumb {
                    Image(nsImage: thumb).resizable().scaledToFill()
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                } else {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                }
            }
            .frame(width: 56, height: 42)

            VStack(alignment: .leading, spacing: 2) {
                Text(frame.url.lastPathComponent)
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            if model.roll.isDirty(frame) {
                Circle().fill(.orange).frame(width: 8, height: 8)
                    .help("Unwritten changes")
            }
        }
        .task(id: frame.url) {
            thumb = await ThumbnailService.shared.thumbnail(for: frame.url)
        }
    }
}
