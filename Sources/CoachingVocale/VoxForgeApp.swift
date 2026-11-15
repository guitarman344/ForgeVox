import SwiftUI

@main
struct VoxForgeApp: App {
    @StateObject private var audio = LiveAudioModel()
    @StateObject private var session = VoiceTestSession()
    @StateObject private var store = ProfileStore()

    var body: some Scene {
        WindowGroup("VoxForge") {
            ContentView()
                .environmentObject(audio)
                .environmentObject(session)
                .environmentObject(store)
                .frame(minWidth: 1180, minHeight: 760)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1320, height: 860)
    }
}
