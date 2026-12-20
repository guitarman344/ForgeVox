// swift-tools-version:5.9
import Foundation
import PackageDescription

/// Cartella del progetto (per incorporare Support/Info.plist nell'eseguibile).
let projectRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path

let package = Package(
    name: "CoachingVocale",
    platforms: [.macOS(.v14)],
    targets: [
        // Logica pura (rilevamento nota + analisi profilo), senza UI: testabile da riga di comando.
        .target(name: "VoiceCore"),
        // App SwiftUI per macOS.
        // L'Info.plist è incorporato anche nell'eseguibile: così, lanciata da Xcode o con `swift run`,
        // l'app ha le spiegazioni per microfono e riconoscimento vocale e macOS non la chiude.
        .executableTarget(name: "CoachingVocale", dependencies: ["VoiceCore"],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
                                                         "-Xlinker", projectRoot + "/Support/Info.plist"])]),
        // Test con segnali sintetici: `swift run VoiceCoreSelfTest`.
        .executableTarget(name: "VoiceCoreSelfTest", dependencies: ["VoiceCore"]),
        // Analisi di un file audio registrato: `swift run -c release AnalyzeFile voce.wav`.
        .executableTarget(name: "AnalyzeFile", dependencies: ["VoiceCore"]),
    ]
)
