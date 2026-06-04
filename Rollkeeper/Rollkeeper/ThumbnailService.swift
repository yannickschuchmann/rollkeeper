import SwiftUI
import AppKit
import ImageIO
import QuickLookThumbnailing

/// Generates filmstrip thumbnails (QuickLook) and the larger preview (ImageIO downsampling),
/// caching by path + mtime. Never decodes full-resolution scans (§8).
@MainActor
final class ThumbnailService: ObservableObject {
    static let shared = ThumbnailService()

    /// Max number of decoded images kept in memory. Bounded so stale per-path entries
    /// (and the larger preview decodes) can't accumulate without limit (#10).
    private let capacity = 128

    private var cache: [String: NSImage] = [:]
    /// Insertion/use order for simple LRU eviction (oldest first).
    private var lru: [String] = []
    /// In-flight preview decodes keyed by cache key, so two concurrent misses for the same
    /// key share one decode instead of both decoding (#11).
    /// Holds the decoded `CGImage` (which is `Sendable`) rather than `NSImage` (which is not),
    /// so the in-flight decode result can safely cross the `Task` boundary. The `NSImage` is
    /// constructed on the `@MainActor` once the decode completes.
    private var inFlightPreviews: [String: Task<CGImage?, Never>] = [:]

    private func key(_ url: URL, max: Int) -> String {
        let mtime = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)?
            .timeIntervalSince1970 ?? 0
        return "\(url.path)|\(mtime)|\(max)"
    }

    private func cached(_ k: String) -> NSImage? {
        guard let image = cache[k] else { return nil }
        touch(k)
        return image
    }

    private func store(_ image: NSImage, for k: String) {
        cache[k] = image
        touch(k)
        evictIfNeeded()
    }

    private func touch(_ k: String) {
        if let idx = lru.firstIndex(of: k) { lru.remove(at: idx) }
        lru.append(k)
    }

    private func evictIfNeeded() {
        while cache.count > capacity, let oldest = lru.first {
            lru.removeFirst()
            cache.removeValue(forKey: oldest)
        }
    }

    /// Filmstrip thumbnail via QuickLook.
    func thumbnail(for url: URL, size: CGFloat = 96) async -> NSImage? {
        let k = key(url, max: Int(size))
        if let cached = cached(k) { return cached }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let request = QLThumbnailGenerator.Request(
            fileAt: url, size: CGSize(width: size, height: size),
            scale: scale, representationTypes: .thumbnail)
        return await withCheckedContinuation { cont in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { rep, _ in
                let image = rep.map { NSImage(cgImage: $0.cgImage, size: .zero) }
                if let image = image { Task { @MainActor in self.store(image, for: k) } }
                cont.resume(returning: image)
            }
        }
    }

    /// Larger preview via ImageIO downsampling — decodes only the downsampled version.
    func preview(for url: URL, maxPixel: CGFloat = 1400) async -> NSImage? {
        let k = key(url, max: Int(maxPixel))
        if let cached = cached(k) { return cached }
        // Coalesce concurrent misses for the same key onto one decode task (#11).
        if let existing = inFlightPreviews[k] {
            return (await existing.value).map { NSImage(cgImage: $0, size: .zero) }
        }

        let task = Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel
            ]
            return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        }
        inFlightPreviews[k] = task
        let cg = await task.value
        inFlightPreviews.removeValue(forKey: k)
        let image = cg.map { NSImage(cgImage: $0, size: .zero) }
        if let image = image { store(image, for: k) }
        return image
    }
}
