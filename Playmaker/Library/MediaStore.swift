import AVFoundation
import UIKit

/// Video files on the device. The database stores only paths relative to
/// `root`, so the app container can move (restore, reinstall) without
/// breaking links.
nonisolated enum MediaStore {
    static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appending(path: "Media", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func url(for relativePath: String) -> URL {
        root.appending(path: relativePath)
    }

    /// Copies a video into the store. Returns its relative path.
    static func importVideo(from source: URL) throws -> String {
        let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension.lowercased()
        let relative = "videos/\(UUID().uuidString).\(ext)"
        let destination = url(for: relative)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: destination)
        return relative
    }

    static func remove(_ relativePath: String?) {
        guard let relativePath else { return }
        try? FileManager.default.removeItem(at: url(for: relativePath))
    }

    static func duration(of url: URL) async -> Double {
        let asset = AVURLAsset(url: url)
        return (try? await asset.load(.duration))?.finiteSeconds ?? 0
    }

    /// Writes a JPEG poster frame and returns its relative path.
    static func makeThumbnail(for videoURL: URL, at seconds: Double = 1) async -> String? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: videoURL))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)
        guard let (image, _) = try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)),
              let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.8) else { return nil }
        let relative = "thumbnails/\(UUID().uuidString).jpg"
        let destination = url(for: relative)
        try? FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try data.write(to: destination)
            return relative
        } catch {
            return nil
        }
    }
}
