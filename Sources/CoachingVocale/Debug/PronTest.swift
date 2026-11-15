import AVFoundation
import Foundation
import VoiceCore

/// Prototipo di misura (VOXFORGE_PRONTEST=/percorso/report.txt): la voce inglese di sistema e una voce italiana
/// leggono le stesse frasi inglesi; il riconoscitore le ascolta e si confrontano punteggi ed errori trovati.
@MainActor
enum PronTest {
    static let lines = [
        "I think of you through the night",
        "My heart is beating in the dark",
        "Hold me tight and never let go",
        "We walked along the empty bay",
        "She sails across the shining sea",
        "I'm singing for the lonely ones",
        "Three thousand thoughts are in my head",
        "The fool is full of love tonight",
        "I hear the rhythm of the rain",
        "You know the light will find a way",
    ]

    static func synth(_ text: String, voice: AVSpeechSynthesisVoice) async -> (samples: [Float], sampleRate: Double) {
        let s = AVSpeechSynthesizer()
        let u = AVSpeechUtterance(string: text)
        u.voice = voice
        u.rate = AVSpeechUtteranceDefaultSpeechRate * 0.9
        return await withCheckedContinuation { c in
            var out: [Float] = []
            var sr = 22050.0
            var done = false
            s.write(u) { buf in
                guard let pcm = buf as? AVAudioPCMBuffer else { return }
                if pcm.frameLength == 0 {
                    if !done { done = true; c.resume(returning: (out, sr)) }
                    return
                }
                sr = pcm.format.sampleRate
                let n = Int(pcm.frameLength)
                if let f = pcm.floatChannelData { out.append(contentsOf: UnsafeBufferPointer(start: f[0], count: n)) }
                else if let i = pcm.int16ChannelData { for k in 0..<n { out.append(Float(i[0][k]) / 32768) } }
            }
            _ = s
        }
    }

    static func run(to path: String, lexicon: Lexicon) async {
        var report = "Prototipo pronuncia VoxForge — \(Date())\n"
        let voices: [(String, AVSpeechSynthesisVoice?)] = [
            ("Inglese (Samantha, en-US)", AVSpeechSynthesisVoice.speechVoices().first { $0.language == "en-US" && $0.name == "Samantha" } ?? AVSpeechSynthesisVoice(language: "en-US")),
            ("Italiana (Alice, it-IT) che legge inglese", AVSpeechSynthesisVoice.speechVoices().first { $0.language == "it-IT" && $0.name == "Alice" } ?? AVSpeechSynthesisVoice(language: "it-IT")),
        ]
        for (name, v) in voices {
            guard let v else { report += "\n\(name): voce non disponibile\n"; continue }
            report += "\n== \(name) ==\n"
            var scores: [Int] = []
            var reports: [LineReport] = []
            for line in lines {
                let a = await synth(line, voice: v)
                // porta a 48 kHz circa non serve: il riconoscitore accetta la frequenza del file
                do {
                    let heard = try await SpeechEngine.recognize(a.samples, sampleRate: a.sampleRate)
                    let r = PronunciationScorer.score(expected: Lyrics.words(line), heard: heard, lexicon: lexicon, sung: false)
                    scores.append(r.score); reports.append(r)
                    let bad = r.words.filter { $0.grade != .good }.map { "\($0.word.key)→\($0.heard ?? "∅")[\($0.issues.compactMap { $0.kind?.title }.joined(separator: ","))]" }
                    report += String(format: "%3d%%  %@\n      capito: %@\n", r.score, line, r.heardText)
                    if !bad.isEmpty { report += "      " + bad.joined(separator: "  ") + "\n" }
                } catch {
                    report += "  ERRORE \(line): \(error.localizedDescription)\n"
                }
            }
            let avg = scores.isEmpty ? 0 : scores.reduce(0, +) / scores.count
            report += "Media: \(avg)% su \(scores.count) frasi. Errori più frequenti: "
                + PronunciationScorer.summary(reports).prefix(5).map { "\($0.kind.title) ×\($0.count)" }.joined(separator: ", ") + "\n"
        }
        try? report.write(toFile: path, atomically: true, encoding: .utf8)
    }
}
