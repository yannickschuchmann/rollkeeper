import SwiftUI
import RollkeeperCore

struct PreviewView: View {
    @EnvironmentObject var model: AppModel
    @State private var image: NSImage?
    @State private var loadingURL: URL?

    var body: some View {
        ZStack {
            Color(nsColor: .underPageBackgroundColor)
            if let image = image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(16)
            } else if model.selectedFrames.first != nil {
                ProgressView()
            } else {
                Text("Select a frame").foregroundStyle(.secondary)
            }
        }
        .focusable()
        .onMoveCommand { direction in
            switch direction {
            case .up: model.selectFrame(offset: -1)
            case .down: model.selectFrame(offset: 1)
            default: break
            }
        }
        // On multi-select the preview shows the first selected frame (roll order).
        .task(id: model.selectedFrames.first?.id) {
            guard let frame = model.selectedFrames.first else { image = nil; return }
            loadingURL = frame.url
            image = nil
            let loaded = await ThumbnailService.shared.preview(for: frame.url)
            if loadingURL == frame.url { image = loaded }
        }
    }
}
