import SwiftUI
import AppKit

/// Chiudendo la finestra l'app esce: così riaprirla crea sempre una finestra nuova.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct VoxForgeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var audio = LiveAudioModel()
    @StateObject private var session = VoiceTestSession()
    @StateObject private var store = ProfileStore()
    @StateObject private var warmup = WarmupSession()
    @StateObject private var wstore = WarmupStore()

    var body: some Scene {
        WindowGroup("VoxForge") {
            ContentView()
                .environmentObject(audio)
                .environmentObject(session)
                .environmentObject(store)
                .environmentObject(warmup)
                .environmentObject(wstore)
                .frame(minWidth: 1180, minHeight: 760)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1320, height: 860)
    }
}
