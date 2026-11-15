import AVFoundation
import Foundation
import Speech
import VoiceCore

/// Riconoscimento del parlato in inglese, solo sul Mac (nessun invio di audio a server).
enum SpeechEngine {
    enum Problem: LocalizedError {
        case denied, noOnDevice, unavailable, nothingHeard, failed(String)
        var errorDescription: String? {
            switch self {
            case .denied: return "Il riconoscimento vocale non è autorizzato. Abilitalo in Impostazioni di Sistema › Privacy e sicurezza › Riconoscimento vocale, poi riprova."
            case .noOnDevice: return "Il riconoscimento inglese sul Mac non è disponibile. In Impostazioni di Sistema › Tastiera › Dettatura aggiungi l'inglese (Stati Uniti): macOS scarica il modello locale."
            case .unavailable: return "Il riconoscimento vocale inglese non è disponibile in questo momento."
            case .nothingHeard: return "Non ho capito parole: avvicinati al microfono e parla (o canta) un po' più forte."
            case .failed(let s): return "Riconoscimento non riuscito: \(s)"
            }
        }
    }

    static func authorize() async -> Bool {
        let st = SFSpeechRecognizer.authorizationStatus()
        if st == .authorized { return true }
        if st != .notDetermined { return false }
        return await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
    }

    /// Scrive i campioni in un WAV temporaneo e lo fa riconoscere (solo sul dispositivo).
    static func recognize(_ samples: [Float], sampleRate: Double) async throws -> [HeardWord] {
        guard await authorize() else { throw Problem.denied }
        guard let rec = SFSpeechRecognizer(locale: Locale(identifier: "en-US")) else { throw Problem.unavailable }
        guard rec.supportsOnDeviceRecognition else { throw Problem.noOnDevice }
        guard rec.isAvailable else { throw Problem.unavailable }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("voxforge-pronuncia-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try writeWav(samples, sampleRate: sampleRate, to: url)
        let req = SFSpeechURLRecognitionRequest(url: url)
        req.requiresOnDeviceRecognition = true
        req.shouldReportPartialResults = false
        req.addsPunctuation = false
        req.taskHint = .dictation
        let result: SFSpeechRecognitionResult = try await withCheckedThrowingContinuation { c in
            var done = false
            let task = rec.recognitionTask(with: req) { r, e in
                guard !done else { return }
                if let r, r.isFinal { done = true; c.resume(returning: r) }
                else if let e { done = true; c.resume(throwing: Problem.failed(e.localizedDescription)) }
            }
            _ = task
        }
        let segs = result.bestTranscription.segments
        let anyConf = segs.contains { $0.confidence > 0 }
        var out: [HeardWord] = []
        for s in segs {
            for w in s.substring.split(separator: " ") {
                out.append(HeardWord(text: String(w), start: s.timestamp, duration: s.duration,
                                     confidence: anyConf ? Double(s.confidence) : 1, alternatives: s.alternativeSubstrings))
            }
        }
        if out.isEmpty { throw Problem.nothingHeard }
        return out
    }

    static func writeWav(_ x: [Float], sampleRate: Double, to url: URL) throws {
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1,
                                       AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        let f = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(x.count)) else { return }
        b.frameLength = AVAudioFrameCount(x.count)
        var peak: Float = 0
        for v in x { peak = max(peak, abs(v)) }
        let g = peak > 0 ? min(20, 0.7 / peak) : 1                     // livello comodo per il riconoscitore
        let d = b.floatChannelData![0]
        for i in 0..<x.count { d[i] = x[i] * g }
        try f.write(from: b)
    }
}

/// Esempi audio: voce inglese di sistema (offline).
@MainActor
final class SpeechExamples {
    private let synth = AVSpeechSynthesizer()
    private lazy var voice: AVSpeechSynthesisVoice? = {
        let en = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "en-US" }
        // la migliore qualità installata; a parità, Samantha
        return en.sorted { ($0.quality.rawValue, $0.name == "Samantha" ? 1 : 0) > ($1.quality.rawValue, $1.name == "Samantha" ? 1 : 0) }.first
            ?? AVSpeechSynthesisVoice(language: "en-US")
    }()

    func say(_ text: String, slow: Bool = false) {
        synth.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: text)
        u.voice = voice
        u.rate = slow ? AVSpeechUtteranceDefaultSpeechRate * 0.6 : AVSpeechUtteranceDefaultSpeechRate * 0.95
        synth.speak(u)
    }
}
