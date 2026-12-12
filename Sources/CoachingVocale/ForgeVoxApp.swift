import SwiftUI
import AppKit

/// Chiudendo la finestra l'app esce: così riaprirla crea sempre una finestra nuova.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct ForgeVoxApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    init() { _ = AppPaths.root }   // sposta i dati della vecchia cartella VoxForge prima di aprire gli archivi
    @StateObject private var audio = LiveAudioModel()
    @StateObject private var session = VoiceTestSession()
    @StateObject private var store = ProfileStore()
    @StateObject private var warmup = WarmupSession()
    @StateObject private var wstore = WarmupStore()
    @StateObject private var songs = SongLibrary()
    @StateObject private var singer = SongSession()
    @StateObject private var metro = MetronomeEngine()
    @StateObject private var pstore = PronunciationStore()
    @StateObject private var pron = PronunciationSession()
    @StateObject private var sep = SeparationEngine()

    var body: some Scene {
        WindowGroup("ForgeVox") {
            ContentView()
                .environmentObject(audio)
                .environmentObject(session)
                .environmentObject(store)
                .environmentObject(warmup)
                .environmentObject(wstore)
                .environmentObject(songs)
                .environmentObject(singer)
                .environmentObject(metro)
                .environmentObject(pstore)
                .environmentObject(pron)
                .environmentObject(sep)
                .frame(minWidth: 1180, minHeight: 760)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1320, height: 860)
    }
}
