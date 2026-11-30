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
    @State private var kinds: Set<MarkerKind> = []
    @AppStorage("reelBefore") private var before = 8.0
    @AppStorage("reelAfter") private var after = 4.0

    private var markers: [Marker] { match.markers.sorted { $0.time < $1.time } }
    private var presentKinds: [MarkerKind] { MarkerKind.allCases.filter { kind in markers.contains { $0.kind == kind } } }
    private var parts: [ClosedRange<Double>] {
        ReelPlanner.parts(times: markers.filter { kinds.contains($0.kind) }.map(\.time),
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
                            Toggle(isOn: Binding(get: { kinds.contains(kind) },
                                                 set: { if $0 { kinds.insert(kind) } else { kinds.remove(kind) } })) {
                                Label {
                                    Text(kind.label) + Text(verbatim: "  \(markers.filter { $0.kind == kind }.count)")
                                        .foregroundStyle(Theme.Palette.textTertiary)
                                } icon: {
                                    Image(systemName: kind.systemImage)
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
                                Label(String(localized: marker.kind.label), systemImage: marker.kind.systemImage)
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
            .onAppear { kinds = Set(presentKinds) }
        }
    }

    private func seconds(_ value: Double) -> String {
        String(localized: "\(Int(value)) s")
    }

    private func create() {
        let selected = MarkerKind.allCases.filter { kinds.contains($0) }
        let names = selected.map { String(localized: $0.label) }.joined(separator: ", ")
        let title = String(localized: "Highlights: \(match.title)") + (selected.count == presentKinds.count ? "" : " (\(names))")
        ExportCenter.shared.makeReel(from: match, parts: parts, title: title, context: context, onDone: onDone)
        dismiss()
    }
}

/// Adds a marker at the playhead; for the analysis top bar.
struct MarkerMenu: View {
    let onAdd: (MarkerKind) -> Void
    var onHighlights: (() -> Void)?

    var body: some View {
        Menu {
            Section("Add marker") {
                ForEach(MarkerKind.allCases, id: \.self) { kind in
                    Button { onAdd(kind) } label: { Label(String(localized: kind.label), systemImage: kind.systemImage) }
                }
            }
            if let onHighlights {
                Button { onHighlights() } label: { Label("Create highlights", systemImage: "film.stack") }
            }
        } label: {
            Image(systemName: "flag")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Theme.Palette.textPrimary)
                .frame(width: Theme.Size.touch, height: Theme.Size.touch)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Markers"))
    }
}
