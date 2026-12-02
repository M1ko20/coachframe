import Foundation
import Testing
@testable import Coachframe

struct MarkerStatsTests {
    @Test func rowsFollowTheCatalogOrderAndCountTimes() {
        let markers: [(typeID: String, time: Double)] = [
            ("chance", 50), ("goalFor", 30), ("custom-a", 10), ("chance", 20), ("goalFor", 90),
        ]
        let rows = MarkerStats.rows(markers, order: ["goalFor", "goalAgainst", "chance"])
        #expect(rows.map(\.typeID) == ["goalFor", "chance", "custom-a"])
        #expect(rows[0].times == [30, 90])
        #expect(rows[1].count == 2)
        #expect(rows[1].times == [20, 50])
    }

    @Test func scoreCountsGoalMarkers() {
        let score = MarkerStats.score(["goalFor", "chance", "goalAgainst", "goalFor"])
        #expect(score.ours == 2)
        #expect(score.theirs == 1)
    }
}

@MainActor
struct MarkerCatalogTests {
    private func freshDefaults() -> UserDefaults {
        let name = "markers-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func startsWithTheBuiltInsAndKeepsEdits() {
        let defaults = freshDefaults()
        let catalog = MarkerCatalog(defaults: defaults)
        #expect(catalog.types.map(\.id) == MarkerKind.allCases.map(\.rawValue))

        let faceoff = catalog.add(name: "Faceoff", symbol: "circle.circle")
        var chance = catalog.type(id: "chance")!
        chance.isHidden = true
        catalog.update(chance)
        catalog.move(fromOffsets: [catalog.types.count - 1], toOffset: 0)

        let reloaded = MarkerCatalog(defaults: defaults)
        #expect(reloaded.types.first?.id == faceoff.id)
        #expect(reloaded.types.first?.name == "Faceoff")
        #expect(reloaded.type(id: "chance")?.isHidden == true)
        #expect(!reloaded.visible.contains { $0.id == "chance" })
    }

    @Test func builtInsCannotBeDeleted() {
        let catalog = MarkerCatalog(defaults: freshDefaults())
        let own = catalog.add(name: "Pressing", symbol: "bolt")
        catalog.delete(id: "goalFor")
        catalog.delete(id: own.id)
        #expect(catalog.type(id: "goalFor") != nil)
        #expect(catalog.type(id: own.id) == nil)
    }

    @Test func mergeAddsBuiltInsMissingFromStorage() {
        let merged = MarkerCatalog.merged([MarkerType.custom(name: "X", symbol: "flag")])
        #expect(merged.count == MarkerKind.allCases.count + 1)
        #expect(merged.first?.name == "X")
    }
}

struct TeamFolderTests {
    @Test func descendantsFollowEveryLevel() {
        // a ⊃ b ⊃ c, a ⊃ d; e is elsewhere.
        let parents: [String: String?] = ["a": nil, "b": "a", "c": "b", "d": "a", "e": nil]
        #expect(TeamStore.descendants(of: "a", parents: parents) == ["b", "c", "d"])
        #expect(TeamStore.descendants(of: "b", parents: parents) == ["c"])
        #expect(TeamStore.descendants(of: "e", parents: parents).isEmpty)
    }

    @Test func markersTravelWithTheirTimeInTheClip() {
        let goal = Marker(match: nil, time: 12, type: MarkerType(id: MarkerKind.goalFor.rawValue, symbol: "plus.circle"))
        let early = Marker(match: nil, time: 2, type: MarkerType(id: MarkerKind.chance.rawValue, symbol: "scope"))
        let whole = TeamMarker.from([goal, early], window: nil)
        #expect(whole.map(\.time) == [2, 12])
        let clip = TeamMarker.from([goal, early], window: 10...20)
        #expect(clip.map(\.time) == [2])
        #expect(clip.first?.kind == MarkerKind.goalFor.rawValue)
        #expect(TeamMarker.decode(TeamMarker.encode(clip)) == clip)
    }
}

struct MarkerClipWindowTests {
    @Test func endsAfterTheMarker() {
        #expect(MarkerClipWindow.window(at: 100, length: 30, after: 4, duration: 600) == 74...104)
    }

    @Test func staysInsideTheVideo() {
        #expect(MarkerClipWindow.window(at: 5, length: 30, after: 4, duration: 600) == 0...30)
        #expect(MarkerClipWindow.window(at: 598, length: 30, after: 4, duration: 600) == 570...600)
        #expect(MarkerClipWindow.window(at: 5, length: 30, after: 4, duration: 12) == 0...12)
    }

    @Test func noWindowWithoutVideo() {
        #expect(MarkerClipWindow.window(at: 5, length: 30, after: 4, duration: 0) == nil)
    }
}
