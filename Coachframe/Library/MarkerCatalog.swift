import Foundation
import Observation
import SwiftUI

/// One kind of marker the coach can tag: a built-in one (goal, chance…) or
/// one of their own. Built-ins can be renamed and hidden, own ones also deleted.
nonisolated struct MarkerType: Codable, Hashable, Identifiable, Sendable {
    /// Built-in: the `MarkerKind` raw value. Own: `custom-<uuid>`.
    var id: String
    /// Own name; `nil` uses the built-in (translated) one.
    var customName: String?
    var symbol: String
    var isHidden = false

    var builtIn: MarkerKind? { MarkerKind(rawValue: id) }
    var isCustom: Bool { builtIn == nil }

    var name: String {
        if let customName, !customName.isEmpty { return customName }
        return builtIn.map { String(localized: $0.label) } ?? ""
    }

    static func builtIn(_ kind: MarkerKind) -> MarkerType {
        MarkerType(id: kind.rawValue, customName: nil, symbol: kind.systemImage)
    }

    static func custom(name: String, symbol: String) -> MarkerType {
        MarkerType(id: "custom-\(UUID().uuidString)", customName: name, symbol: symbol)
    }
}

/// The coach's marker types, in their order. Kept in UserDefaults on this device.
@Observable
final class MarkerCatalog {
    static let shared = MarkerCatalog()

    private(set) var types: [MarkerType]
    @ObservationIgnored private let defaults: UserDefaults

    static let storageKey = "markerTypes"

    /// Symbols to choose from for an own marker.
    static let symbols = [
        "flag", "star", "bolt", "target", "scope", "figure.run", "arrow.triangle.2.circlepath",
        "arrow.up.forward", "arrow.down.backward", "shield", "hand.raised", "exclamationmark.triangle",
        "checkmark.circle", "xmark.circle", "circle.circle", "square.grid.2x2", "stopwatch", "eye",
        "hare", "tortoise", "flame", "sportscourt", "person.2", "questionmark.circle",
    ]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode([MarkerType].self, from: $0) } ?? []
        types = Self.merged(stored)
    }

    var visible: [MarkerType] { types.filter { !$0.isHidden } }

    func type(id: String) -> MarkerType? { types.first { $0.id == id } }

    @discardableResult
    func add(name: String, symbol: String) -> MarkerType {
        let type = MarkerType.custom(name: name, symbol: symbol)
        types.append(type)
        save()
        return type
    }

    func update(_ type: MarkerType) {
        guard let index = types.firstIndex(where: { $0.id == type.id }) else { return }
        types[index] = type
        save()
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        types.move(fromOffsets: source, toOffset: destination)
        save()
    }

    /// Own types only; markers already made keep their name.
    func delete(id: String) {
        types.removeAll { $0.id == id && $0.isCustom }
        save()
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(types), forKey: Self.storageKey)
    }

    /// Stored order and edits, plus any built-in missing from storage (new in an update).
    nonisolated static func merged(_ stored: [MarkerType]) -> [MarkerType] {
        var result = stored.filter { !$0.id.isEmpty }
        for kind in MarkerKind.allCases where !result.contains(where: { $0.id == kind.rawValue }) {
            result.append(.builtIn(kind))
        }
        return result
    }
}

@MainActor extension Marker {
    var type: MarkerType? { MarkerCatalog.shared.type(id: kindRaw) }
    var displayName: String {
        if let type = type { return type.name }
        return name ?? String(localized: "Marker")
    }
    var symbol: String { type?.symbol ?? "flag" }
}

// MARK: Editing

/// Rename, reorder, hide and add marker types.
struct MarkerTypesEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var catalog = MarkerCatalog.shared
    @State private var editing: MarkerType?
    @State private var adding = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(catalog.types) { type in
                        HStack(spacing: Theme.Space.m) {
                            Button { editing = type } label: {
                                Label(type.name, systemImage: type.symbol)
                                    .foregroundStyle(type.isHidden ? Theme.Palette.textTertiary : Theme.Palette.textPrimary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Toggle(isOn: Binding(get: { !type.isHidden }, set: { shown in
                                var changed = type
                                changed.isHidden = !shown
                                catalog.update(changed)
                            })) {
                                Text("Show")
                            }
                            .labelsHidden()
                        }
                        .deleteDisabled(!type.isCustom)
                    }
                    .onMove { catalog.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { offsets in
                        for index in offsets { catalog.delete(id: catalog.types[index].id) }
                    }
                } footer: {
                    Text("Hidden markers are not offered during a match. Markers you already added keep their name.")
                }
                Section {
                    Button { adding = true } label: { Label("New marker", systemImage: "plus") }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Markers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(item: $editing) { type in
                MarkerTypeForm(initial: type) { catalog.update($0) }
            }
            .sheet(isPresented: $adding) {
                MarkerTypeForm(initial: nil) { catalog.add(name: $0.name, symbol: $0.symbol) }
            }
        }
        .preferredColorScheme(.dark)
    }
}

/// Name and symbol of one marker type.
struct MarkerTypeForm: View {
    let initial: MarkerType?
    let onSave: (MarkerType) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var symbol = "flag"

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .submitLabel(.done)
                } footer: {
                    if let builtIn = initial?.builtIn {
                        Text("Leave empty for the original name: \(String(localized: builtIn.label))")
                    }
                }
                Section("Symbol") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: Theme.Space.s) {
                        ForEach(MarkerCatalog.symbols, id: \.self) { candidate in
                            Button { symbol = candidate } label: {
                                Image(systemName: candidate)
                                    .font(.system(size: 18, weight: .medium))
                                    .frame(width: Theme.Size.touch, height: Theme.Size.touch)
                                    .foregroundStyle(symbol == candidate ? Theme.Palette.onAccent : Theme.Palette.textPrimary)
                                    .background(symbol == candidate ? Theme.Palette.accent : Theme.Palette.control,
                                                in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(verbatim: candidate))
                        }
                    }
                    .padding(.vertical, Theme.Space.xs)
                }
            }
            .navigationTitle(initial == nil ? "New marker" : "Edit marker")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(initial?.builtIn == nil && trimmed.isEmpty)
                }
            }
            .onAppear {
                if let initial {
                    name = initial.customName ?? ""
                    symbol = initial.symbol
                }
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    private func save() {
        if var type = initial {
            type.customName = trimmed.isEmpty ? nil : trimmed
            type.symbol = symbol
            onSave(type)
        } else {
            onSave(MarkerType(id: "", customName: trimmed, symbol: symbol))
        }
        dismiss()
    }
}
