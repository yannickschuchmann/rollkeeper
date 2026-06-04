import Foundation

/// Discovers taggable images and resolves sidecar/source paths.
public enum FileSelection {

    /// Taggable extensions: TIFF/JPEG only (no DNG/RAW), §1/§3.
    public static let taggableExtensions: Set<String> = ["tif", "tiff", "jpg", "jpeg"]

    public static func isTaggable(_ url: URL) -> Bool {
        taggableExtensions.contains(url.pathExtension.lowercased())
    }

    /// Discover taggable images directly inside a folder (non-recursive), sorted by name.
    public static func discoverImages(inFolder folder: URL,
                                      fileManager: FileManager = .default) -> [URL] {
        let contents = (try? fileManager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles])) ?? []
        return contents
            .filter { isTaggable($0) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Filter and sort an explicit multi-file selection.
    public static func taggable(in urls: [URL]) -> [URL] {
        urls
            .filter { isTaggable($0) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// The sidecar path for an image: `<file>.ext.xmp`.
    public static func sidecarURL(for image: URL) -> URL {
        URL(fileURLWithPath: image.path + ".xmp")
    }

    /// The path `MetadataReader` should read from: the sidecar if it exists, else the original.
    public static func readSource(for image: URL, fileManager: FileManager = .default) -> URL {
        let sidecar = sidecarURL(for: image)
        return fileManager.fileExists(atPath: sidecar.path) ? sidecar : image
    }
}
