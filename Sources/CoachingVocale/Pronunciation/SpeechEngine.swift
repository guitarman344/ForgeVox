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
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("forgevox-pronuncia-\(UUID().uuidString).wav")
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

/// Raccoglie l'audio sintetizzato (i pezzi arrivano da un altro thread).
final class SpeechTake: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var sampleRate = 22050.0

    func append(_ p: AVAudioPCMBuffer) {
        let n = Int(p.frameLength)
        lock.lock(); defer { lock.unlock() }
        sampleRate = p.format.sampleRate
        if let f = p.floatChannelData { samples.append(contentsOf: UnsafeBufferPointer(start: f[0], count: n)) }
        else if let i = p.int16ChannelData { samples.append(contentsOf: UnsafeBufferPointer(start: i[0], count: n).map { Float($0) / 32768 }) }
    }

    func buffer() -> AVAudioPCMBuffer? {
        lock.lock(); defer { lock.unlock() }
        guard !samples.isEmpty, let fmt = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(samples.count)) else { return nil }
        b.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        return b
    }
}

/// Esempi audio: voce inglese di sistema (offline).
@MainActor
final class SpeechExamples: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    /// Cosa sta leggendo la voce (nil = silenzio).
    struct Playing: Equatable { let text: String; let slow: Bool }
    @Published private(set) var playing: Playing?
    private var current: AVSpeechUtterance?
    private let player = ClipPlayer()
    /// Avvisa quando parte una lettura (per fermare la voce del brano).
    var onPlay: (() -> Void)?
    private lazy var synth: AVSpeechSynthesizer = {
        let s = AVSpeechSynthesizer()
        s.delegate = self
        return s
    }()
    private lazy var voice: AVSpeechSynthesisVoice? = {
        let en = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "en-US" }
        // la migliore qualità installata; a parità, Samantha
        return en.sorted { ($0.quality.rawValue, $0.name == "Samantha" ? 1 : 0) > ($1.quality.rawValue, $1.name == "Samantha" ? 1 : 0) }.first
            ?? AVSpeechSynthesisVoice(language: "en-US")
    }()

    func say(_ text: String, slow: Bool = false) {
        stop()
        let u = AVSpeechUtterance(string: text)
        u.voice = voice
        u.rate = AVSpeechUtteranceDefaultSpeechRate * 0.78
        current = u
        playing = Playing(text: text, slow: slow)
        onPlay?()
        if slow { stretched(u) } else { synth.speak(u) }
    }

    /// La velocità della voce di sistema quasi non cambia sulle parole singole: per il "Lento" si sintetizza e poi si allunga l'audio.
    private func stretched(_ u: AVSpeechUtterance) {
        let id = ObjectIdentifier(u)
        let take = SpeechTake()
        synth.write(u) { [weak self] b in
            guard let p = b as? AVAudioPCMBuffer else { return }
            if p.frameLength > 0 { take.append(p); return }
            Task { @MainActor in
                guard let self, let c = self.current, ObjectIdentifier(c) == id else { return }
                guard let buf = take.buffer(), (try? self.player.play(buf, rate: 0.55, done: { [weak self] in
                    self?.current = nil; self?.playing = nil
                })) != nil else { self.current = nil; self.playing = nil; return }
            }
        }
    }

    /// Avvia la lettura, oppure la ferma se è già in corso la stessa.
    func toggle(_ text: String, slow: Bool = false) {
        if playing == Playing(text: text, slow: slow) { stop() } else { say(text, slow: slow) }
    }

    func stop() {
        current = nil
        if playing != nil { playing = nil }
        player.stop()
        synth.stopSpeaking(at: .immediate)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            // una lettura vecchia che finisce non deve spegnere quella nuova
            guard self.playing?.slow != true, let c = self.current, ObjectIdentifier(c) == id else { return }
            self.current = nil
            self.playing = nil
        }
    }
}
