import SwiftData
import SwiftUI

@main
struct CoachframeApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    /// The local library. Not synced: with the iCloud entitlement present,
    /// SwiftData would otherwise mirror it to CloudKit on its own. Sharing
    /// between coaches goes through `TeamStore` instead.
    private let container: ModelContainer = {
        let schema = Schema([Match.self, Clip.self, Marker.self, Board.self, Playlist.self, SharedVideo.self,
                             SharedFolder.self, SharedPlaylist.self])
        let configuration = ModelConfiguration(schema: schema, cloudKitDatabase: .none)
        do {
            return try ModelContainer(for: schema, configurations: configuration)
        } catch {
            fatalError("Cannot open the library: \(error)")
        }
    }()

    init() {
        LiveRecovery.launchDate = .now
        ExportCenter.removeOldExports()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .tint(Theme.Palette.accent)
                .preferredColorScheme(.dark)
        }
        .modelContainer(container)
    }
}
