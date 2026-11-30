import Observation
import SwiftData
import SwiftUI
import UIKit

/// Runs exports for players and hands the file to the share sheet. One at a
/// time; progress shows in `ExportBanner` wherever the user is.
@Observable
final class ExportCenter {
    static let shared = ExportCenter()

    struct Job: Equatable {
        var title: String
        var progress: Double = 0
        var error: String?
    }

    private(set) var job: Job?

    private init() {}

    var isBusy: Bool { job != nil && job?.error == nil }

    /// Exports the item as the user sees it: its time window and its drawings.
    func export(_ item: any Analyzable) {
        guard !isBusy else { return }
        let title = Self.exportTitle(for: item)
        guard let url = item.mediaURL, FileManager.default.fileExists(atPath: url.path) else {
            job = Job(title: title, error: String(localized: "Open the video first so it downloads, then export it."))
            return
        }
        let window = item.playWindow
        let annotations = AnnotationCoding.decode(item.annotationsData)
        run(title: title) { output, progress in
            try await VideoExporter.export(url, window: window, annotations: annotations, to: output, progress: progress)
        }
    }

    /// Shares a finished file (e.g. a recorded analysis) under a readable name.
    func share(file: URL, title: String) {
        do {
            let output = try Self.outputURL(title: title)
            try FileManager.default.copyItem(at: file, to: output)
            Self.present(output)
        } catch {
            job = Job(title: title, error: error.localizedDescription)
        }
    }

    func dismiss() { job = nil }

    /// Joins `parts` of the match into a new clip in the library (no re-encoding).
    func makeReel(from match: Match, parts: [ClosedRange<Double>], title: String, context: ModelContext,
                  onDone: @escaping (Clip) -> Void) {
        guard !isBusy, let source = match.mediaURL else { return }
        let path = "videos/\(UUID().uuidString).mp4"
        let output = MediaStore.url(for: path)
        job = Job(title: title)
        Task {
            do {
                try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
                try await VideoExporter.exportReel(source, parts: parts, to: output, progress: Self.reportProgress)
                let duration = await MediaStore.duration(of: output)
                let clip = Clip(title: title, match: match, videoPath: path, start: 0, end: duration, kind: .reel)
                clip.thumbnailPath = await MediaStore.makeThumbnail(for: output, at: min(1, duration / 2))
                context.insert(clip)
                try context.save()
                job = nil
                onDone(clip)
            } catch {
                try? FileManager.default.removeItem(at: output)
                job?.error = error.localizedDescription
            }
        }
    }

    private static let reportProgress: @Sendable (Double) -> Void = { value in
        Task { @MainActor in
            if ExportCenter.shared.job?.error == nil { ExportCenter.shared.job?.progress = value }
        }
    }

    private func run(title: String,
                     work: @escaping (URL, @escaping @Sendable (Double) -> Void) async throws -> Void) {
        job = Job(title: title)
        Task {
            do {
                let output = try Self.outputURL(title: title)
                try await work(output, Self.reportProgress)
                job = nil
                Self.present(output)
            } catch {
                job?.error = error.localizedDescription
            }
        }
    }

    // MARK: Files

    private static var directory: URL {
        FileManager.default.temporaryDirectory.appending(path: "Exports", directoryHint: .isDirectory)
    }

    /// A fresh folder per export, so the file keeps the title as its name.
    private static func outputURL(title: String) throws -> URL {
        let folder = directory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appending(path: fileName(for: title))
    }

    /// Shares data (an image) as a file named `fileName`.
    func share(data: Data, fileName: String) {
        do {
            let folder = Self.directory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let output = folder.appending(path: fileName)
            try data.write(to: output)
            Self.present(output)
        } catch {
            job = Job(title: fileName, error: error.localizedDescription)
        }
    }

    nonisolated static func fileName(for title: String, extension ext: String = "mp4") -> String {
        let forbidden = CharacterSet(charactersIn: "/\\?%*|\"<>:").union(.newlines).union(.controlCharacters)
        let cleaned = title.components(separatedBy: forbidden).joined(separator: " ")
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        return (cleaned.isEmpty ? "Video" : String(cleaned.prefix(80))) + "." + ext
    }

    /// Old exports are only needed until the share sheet is done.
    static func removeOldExports() {
        try? FileManager.default.removeItem(at: directory)
    }

    static func exportTitle(for item: any Analyzable) -> String {
        if let clip = item as? Clip, clip.kind == .clip, let match = clip.match {
            return "\(match.title) – \(clip.title)"
        }
        return item.displayTitle
    }

    // MARK: Share sheet

    /// Presents the share sheet over whatever is on screen (library or a full-screen cover).
    static func present(_ file: URL) {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
            let window = scene.keyWindow,
            var top = window.rootViewController else { return }
        while let presented = top.presentedViewController { top = presented }
        let controller = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        if let popover = controller.popoverPresentationController {
            popover.sourceView = window
            popover.sourceRect = CGRect(x: window.bounds.maxX - 80, y: window.safeAreaInsets.top + 44, width: 1, height: 1)
            popover.permittedArrowDirections = .up
        }
        top.present(controller, animated: true)
    }
}

/// Export progress or error, shown at the bottom of the screen.
struct ExportBanner: View {
    @State private var center = ExportCenter.shared

    var body: some View {
        VStack {
            if let job = center.job {
                HStack(spacing: Theme.Space.m) {
                    if job.error != nil {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.Palette.warning)
                    } else {
                        ProgressView(value: job.progress).progressViewStyle(.circular).frame(width: 20)
                    }
                    VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                        Text(job.title).font(Theme.Font.label).lineLimit(1)
                        Text(job.error ?? String(localized: "Exporting video") + " · \(Int(job.progress * 100)) %")
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.Palette.textSecondary)
                            .monospacedDigit()
                            .lineLimit(2)
                    }
                    Spacer()
                    if job.error != nil {
                        Button("Dismiss") { center.dismiss() }.font(Theme.Font.label)
                    }
                }
                .padding(Theme.Space.m)
                .frame(maxWidth: 480)
                .background(Theme.Palette.control, in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(Theme.Space.l)
        .animation(.snappy(duration: 0.2), value: center.job == nil)
    }
}

/// "Export video" for context menus.
struct ExportButton: View {
    let item: any Analyzable

    var body: some View {
        Button { ExportCenter.shared.export(item) } label: {
            Label("Export video", systemImage: "square.and.arrow.up")
        }
        .disabled(ExportCenter.shared.isBusy)
    }
}
