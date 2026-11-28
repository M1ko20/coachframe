import SwiftData
import SwiftUI

@main
struct PlaymakerApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
                .tint(Theme.Palette.accent)
                .preferredColorScheme(.dark)
        }
        .modelContainer(for: [Match.self, Clip.self, Marker.self])
    }
}
