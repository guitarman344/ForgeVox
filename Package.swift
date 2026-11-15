// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CoachingVocale",
    platforms: [.macOS(.v14)],
    targets: [
        // Logica pura (rilevamento nota + analisi profilo), senza UI: testabile da riga di comando.
        .target(name: "VoiceCore"),
        // App SwiftUI per macOS.
        .executableTarget(name: "CoachingVocale", dependencies: ["VoiceCore"]),
        // Test con segnali sintetici: `swift run VoiceCoreSelfTest`.
        .executableTarget(name: "VoiceCoreSelfTest", dependencies: ["VoiceCore"]),
        // Analisi di un file audio registrato: `swift run -c release AnalyzeFile voce.wav`.
        .executableTarget(name: "AnalyzeFile", dependencies: ["VoiceCore"]),
    ]
)
