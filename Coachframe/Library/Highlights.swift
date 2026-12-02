import SwiftData
import SwiftUI

/// Which parts of a match a highlight reel is made of.
nonisolated enum ReelPlanner {
    /// A window around every marker time, clamped to the video; windows that
    /// overlap or touch are merged so no moment plays twice.
    static func parts(times: [Double], before: Double, after: Double, duration: Double) -> [ClosedRange<Double>] {
        var parts: [ClosedRange<Double>] = []
        for time in times.sorted() {
            let start = max(0, time - before), end = min(duration, time + after)
            guard end > start else { continue }
            if let last = parts.last, start <= last.upperBound {
                parts[parts.count - 1] = last.lowerBound...max(last.upperBound, end)
            } else {
                parts.append(start...end)
            }
        }
        return parts
    }

    static func totalDuration(_ parts: [ClosedRange<Double>]) -> Double {
        parts.reduce(0) { $0 + $1.upperBound - $1.lowerBound }
    }
}

/// Builds a highlight reel from the markers of a match.
struct HighlightsSheet: View {
    let match: Match
    let onDone: (Clip) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    /// Preselected marker types; all present ones when empty.
    var initialTypes: Set<String> = []
    @State private var kinds: Set<String> = []
    @AppStorage("reelBefore") private var before = 8.0
    @AppStorage("reelAfter") private var after = 4.0

    private var markers: [Marker] { match.markers.sorted { $0.time < $1.time } }
    /// Marker types used in this match, in the catalog order (deleted own types last).
    private var presentKinds: [String] { MarkerStats.typeOrder(of: markers.map(\.kindRaw)) }
    private var parts: [ClosedRange<Double>] {
        ReelPlanner.parts(times: markers.filter { kinds.contains($0.kindRaw) }.map(\.time),
                          before: before, after: after, duration: match.duration)
    }

    var body: some View {
        NavigationStack {
            Form {
                if markers.isEmpty {
                    Text("This match has no markers yet. Add them while watching (flag in the top bar) or during a live match.")
                        .foregroundStyle(Theme.Palette.textSecondary)
                } else {
                    Section("Moments") {
                        ForEach(presentKinds, id: \.self) { kind in
                            let sample = markers.first { $0.kindRaw == kind }
                            Toggle(isOn: Binding(get: { kinds.contains(kind) },
                                                 set: { if $0 { kinds.insert(kind) } else { kinds.remove(kind) } })) {
                                Label {
                                    Text(verbatim: sample?.displayName ?? "")
                                        + Text(verbatim: "  \(markers.filter { $0.kindRaw == kind }.count)")
                                        .foregroundStyle(Theme.Palette.textTertiary)
                                } icon: {
                                    Image(systemName: sample?.symbol ?? "flag")
                                }
                            }
                        }
                    }
                    Section("Around each marker") {
                        Stepper(value: $before, in: 2...30, step: 1) {
                            LabeledContent("Before", value: seconds(before))
                        }
                        Stepper(value: $after, in: 0...20, step: 1) {
                            LabeledContent("After", value: seconds(after))
                        }
                    }
                    Section {
                        LabeledContent("Length", value: FrameMath.timecode(ReelPlanner.totalDuration(parts)))
                            .monospacedDigit()
                    } footer: {
                        Text("Overlapping moments are joined. The video is not re-encoded, so it is ready in seconds.")
                    }
                    Section("Markers") {
                        ForEach(markers) { marker in
                            HStack {
                                Label(marker.displayName, systemImage: marker.symbol)
                                Spacer()
                                Text(FrameMath.timecode(marker.time))
                                    .font(Theme.Font.timecodeSmall)
                                    .foregroundStyle(Theme.Palette.textSecondary)
                            }
                        }
                        .onDelete { offsets in
                            for index in offsets { context.delete(markers[index]) }
                            try? context.save()
                        }
                    }
                }
            }
            .navigationTitle("Highlights")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { create() }
                        .disabled(parts.isEmpty || ExportCenter.shared.isBusy)
                }
            }
            .onAppear {
                let preselected = initialTypes.intersection(presentKinds)
                kinds = preselected.isEmpty ? Set(presentKinds) : preselected
            }
        }
    }

    private func seconds(_ value: Double) -> String {
        String(localized: "\(Int(value)) s")
    }

    private func create() {
        let selected = presentKinds.filter { kinds.contains($0) }
        let names = selected.compactMap { kind in markers.first { $0.kindRaw == kind }?.displayName }.joined(separator: ", ")
        let title = String(localized: "Highlights: \(match.title)") + (selected.count == presentKinds.count ? "" : " (\(names))")
        ExportCenter.shared.makeReel(from: match, parts: parts, title: title, context: context, onDone: onDone)
        dismiss()
    }
}

/// Adds a marker at the playhead; for the analysis top bar.
struct MarkerMenu: View {
    /// The type, and the length of the clip to make with it (nil: only the marker).
    let onAdd: (MarkerType, ClipLength?) -> Void
    var onHighlights: (() -> Void)?
    var onStats: (() -> Void)?
    let onEdit: () -> Void

    var body: some View {
        Menu { MarkerMenuItems(onAdd: onAdd, onHighlights: onHighlights, onStats: onStats, onEdit: onEdit) } label: {
            Image(systemName: "flag")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Theme.Palette.textPrimary)
                .frame(width: Theme.Size.touch, height: Theme.Size.touch)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Markers"))
    }
}

/// The marker menu's items; also part of the "More" menu on narrow screens.
struct MarkerMenuItems: View {
    let onAdd: (MarkerType, ClipLength?) -> Void
    var onHighlights: (() -> Void)?
    var onStats: (() -> Void)?
    let onEdit: () -> Void

    var body: some View {
        Section("Add marker") {
            // Each type asks for the clip's length, so a marker added after the game is a clip at once.
            ForEach(MarkerCatalog.shared.visible) { type in
                Menu {
                    Section("Clip length") {
                        ForEach(ClipLength.allCases, id: \.self) { length in
                            Button("\(length.rawValue) s") { onAdd(type, length) }
                        }
                    }
                    Button { onAdd(type, nil) } label: { Label("Marker only", systemImage: "flag") }
                } label: {
                    Label(type.name, systemImage: type.symbol)
                }
            }
        }
        Section {
            if let onStats {
                Button { onStats() } label: { Label("Match statistics", systemImage: "chart.bar") }
            }
            if let onHighlights {
                Button { onHighlights() } label: { Label("Create highlights", systemImage: "film.stack") }
            }
            Button { onEdit() } label: { Label("Edit markers", systemImage: "slider.horizontal.3") }
        }
    }
}
