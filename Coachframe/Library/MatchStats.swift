import SwiftUI

/// Counts and timing of a match's markers. Pure; covered by unit tests.
nonisolated enum MarkerStats {
    struct Row: Equatable, Sendable {
        let typeID: String
        let times: [Double]
        var count: Int { times.count }
    }

    /// One row per marker type used, in `order` (types missing from it last, by first use).
    static func rows(_ markers: [(typeID: String, time: Double)], order: [String]) -> [Row] {
        var times: [String: [Double]] = [:]
        var firstUse: [String] = []
        for marker in markers.sorted(by: { $0.time < $1.time }) {
            if times[marker.typeID] == nil { firstUse.append(marker.typeID) }
            times[marker.typeID, default: []].append(marker.time)
        }
        let ordered = order.filter { times[$0] != nil } + firstUse.filter { !order.contains($0) }
        return ordered.map { Row(typeID: $0, times: times[$0] ?? []) }
    }

    /// Goals for and against, from the built-in goal markers.
    static func score(_ typeIDs: [String]) -> (ours: Int, theirs: Int) {
        (typeIDs.filter { $0 == MarkerKind.goalFor.rawValue }.count,
         typeIDs.filter { $0 == MarkerKind.goalAgainst.rawValue }.count)
    }

    /// Distinct type ids in catalog order.
    @MainActor static func typeOrder(of typeIDs: [String]) -> [String] {
        rows(typeIDs.map { ($0, 0) }, order: MarkerCatalog.shared.types.map(\.id)).map(\.typeID)
    }
}

/// Marker counts of one match, with a timeline per type. Shares as an image
/// for the dressing room or the team chat.
struct MatchStatsSheet: View {
    let match: Match
    /// Opens the highlights for one marker type.
    var onHighlights: ((String) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        NavigationStack {
            ScrollView {
                if match.markers.isEmpty {
                    Text("This match has no markers yet. Add them while watching (flag in the top bar) or during a live match.")
                        .font(Theme.Font.body)
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .padding(Theme.Space.xl)
                } else {
                    MatchStatsCard(match: match, onSelect: onHighlights.map { open in
                        { typeID in
                            dismiss()
                            open(typeID)
                        }
                    })
                    .padding(Theme.Space.l)
                }
            }
            .background(Theme.Palette.stage)
            .navigationTitle("Match statistics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { shareImage() } label: { Label("Share as image", systemImage: "square.and.arrow.up") }
                        .disabled(match.markers.isEmpty)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func shareImage() {
        let card = MatchStatsCard(match: match, onSelect: nil)
            .padding(Theme.Space.xl)
            .frame(width: 720)
            .background(Theme.Palette.stage)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: card)
        renderer.scale = max(displayScale, 2)
        guard let image = renderer.uiImage, let data = image.pngData() else { return }
        let name = ExportCenter.fileName(for: String(localized: "Statistics: \(match.title)"), extension: "png")
        ExportCenter.shared.share(data: data, fileName: name)
    }
}

/// The statistics themselves: score, then one row per marker type.
struct MatchStatsCard: View {
    let match: Match
    let onSelect: ((String) -> Void)?

    private var markers: [Marker] { match.markers.sorted { $0.time < $1.time } }
    private var rows: [MarkerStats.Row] {
        MarkerStats.rows(markers.map { ($0.kindRaw, $0.time) }, order: MarkerCatalog.shared.types.map(\.id))
    }
    private var duration: Double { max(match.duration, markers.last?.time ?? 0, 1) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(match.title)
                    .font(Theme.Font.title)
                    .foregroundStyle(Theme.Palette.textPrimary)
                Text(verbatim: match.date.formatted(date: .abbreviated, time: .omitted) + " · " + FrameMath.timecode(match.duration))
                    .font(Theme.Font.label)
                    .monospacedDigit()
                    .foregroundStyle(Theme.Palette.textSecondary)
            }
            let score = MarkerStats.score(markers.map(\.kindRaw))
            if score.ours + score.theirs > 0 {
                Text(verbatim: "\(score.ours) : \(score.theirs)")
                    .font(.system(size: 44, weight: .bold).monospacedDigit())
                    .foregroundStyle(Theme.Palette.textPrimary)
            }
            VStack(spacing: Theme.Space.s) {
                ForEach(rows, id: \.typeID) { row in
                    rowView(row)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func rowView(_ row: MarkerStats.Row) -> some View {
        let sample = markers.first { $0.kindRaw == row.typeID }
        let content = HStack(spacing: Theme.Space.m) {
            Image(systemName: sample?.symbol ?? "flag")
                .font(.system(size: 15, weight: .medium))
                .frame(width: 24)
            Text(verbatim: sample?.displayName ?? "")
                .font(Theme.Font.body)
                .lineLimit(1)
                .frame(width: 130, alignment: .leading)
            Text(verbatim: "\(row.count)")
                .font(.system(size: 20, weight: .semibold).monospacedDigit())
                .frame(width: 36, alignment: .trailing)
            MarkerStrip(times: row.times, duration: duration)
                .frame(height: 24)
        }
        .foregroundStyle(Theme.Palette.textPrimary)
        .padding(.horizontal, Theme.Space.m)
        .frame(minHeight: Theme.Size.touch)
        .background(Theme.Palette.control, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))

        if let onSelect {
            Button { onSelect(row.typeID) } label: { content.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Create highlights"))
        } else {
            content
        }
    }
}

/// When in the match each marker happened: a tick per marker on a line.
struct MarkerStrip: View {
    let times: [Double]
    let duration: Double

    var body: some View {
        Canvas { context, size in
            let mid = size.height / 2
            context.fill(Path(CGRect(x: 0, y: mid - 1, width: size.width, height: 2)),
                         with: .color(Theme.Palette.separator))
            for time in times {
                let x = min(max(time / duration, 0), 1) * (size.width - 3)
                context.fill(Path(roundedRect: CGRect(x: x, y: 2, width: 3, height: size.height - 4), cornerRadius: 1.5),
                             with: .color(Theme.Palette.accent))
            }
        }
        .accessibilityHidden(true)
    }
}
