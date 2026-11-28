import ImageIO
import SwiftUI
import UIKit

/// Loads poster images off the main thread, downsampled to the size they are
/// shown at, and keeps recent ones in memory. Scrolling a library of hundreds
/// of videos never decodes a full-size JPEG on the main thread.
nonisolated final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()

    private let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 400
        return cache
    }()

    func cached(_ url: URL, maxPixelSize: Int) -> UIImage? {
        cache.object(forKey: key(url, maxPixelSize))
    }

    func load(_ url: URL, maxPixelSize: Int) async -> UIImage? {
        let key = key(url, maxPixelSize)
        if let hit = cache.object(forKey: key) { return hit }
        let image = await Task.detached(priority: .utility) { () -> UIImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return UIImage(cgImage: cgImage)
        }.value
        if let image { cache.setObject(image, forKey: key) }
        return image
    }

    private func key(_ url: URL, _ size: Int) -> NSString { "\(url.path)#\(size)" as NSString }
}

/// A 16:9 poster frame that fills its frame; black while loading or missing.
struct ThumbnailImage: View {
    let url: URL?
    var maxPixelSize = 640

    @State private var image: UIImage?

    var body: some View {
        Color.black
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                }
            }
            .clipped()
            .task(id: url) {
                guard let url else {
                    image = nil
                    return
                }
                if let hit = ThumbnailCache.shared.cached(url, maxPixelSize: maxPixelSize) {
                    image = hit
                    return
                }
                let loaded = await ThumbnailCache.shared.load(url, maxPixelSize: maxPixelSize)
                withAnimation(.easeOut(duration: 0.15)) { image = loaded }
            }
    }
}
