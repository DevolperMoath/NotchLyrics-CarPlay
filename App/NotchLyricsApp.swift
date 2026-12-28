import SwiftUI

@main
@MainActor
struct NotchLyricsApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
                .preferredColorScheme(.dark)
                .task { await model.prepare() }
                .onOpenURL { url in model.handleSpotifyCallback(url) }
                .onChange(of: scenePhase, initial: true) { _, phase in
                    model.phaseChanged(active: phase == .active, background: phase == .background)
                }
        }
    }
}
