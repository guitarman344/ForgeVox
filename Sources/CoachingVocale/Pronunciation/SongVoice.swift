import AVFoundation
import Foundation
import VoiceCore

/// Quando il cantante dice ogni parola di un testo, nella traccia voce di un brano dell'utente.
struct SongAlignment: Codable, Equatable {
    /// Parole usate per l'allineamento: se il testo cambia, va rifatto.
    var words: [[String]]
    /// Per riga, per parola (solo quelle valutabili): [inizio, fine] in secondi. nil = non trovata nella voce.
    var lines: [[[Double]?]?]

    static func words(of text: LyricText) -> [[String]] {
        text.lines.map { Lyrics.words($0).map(\.key).filter { !$0.isEmpty } }
    }

    func lineRange(_ i: Int) -> ClosedRange<Double>? {
        guard lines.indices.contains(i), let ws = lines[i]?.compactMap({ $0 }), let a = ws.first?.first, let b = ws.last?.last else { return nil }
        // la fine trovata è l'inizio dell'ultimo suono: si lascia la coda, senza entrare nella riga dopo
        let next = lines.dropFirst(i + 1).lazy.compactMap { $0?.compactMap({ $0 }).first?.first }.first ?? .infinity
        return max(0, a - 0.12)...max(b + 0.1, min(b + 0.6, next + 0.02))
    }

    func wordRange(_ i: Int, _ k: Int) -> ClosedRange<Double>? {
        guard lines.indices.contains(i), let ws = lines[i], ws.indices.contains(k), let w = ws[k] else { return nil }
        let next = ws.dropFirst(k + 1).lazy.compactMap { $0?.first }.first ?? .infinity
        return max(0, w[0] - 0.05)...max(w[1] + 0.05, min(w[1] + 0.35, next + 0.03))
    }
}

/// Ascolto di parole e righe dalla voce vera del brano (file dell'utente, tutto sul Mac).
@MainActor
final class SongVoice: ObservableObject {
    enum State: Equatable { case none, working(Double), ready, failed(String) }
    struct Playing: Equatable { let line: Int; let word: Int?; let slow: Bool }

    @Published private(set) var state: State = .none
    @Published private(set) var alignment: SongAlignment?
    @Published private(set) var playing: Playing?
    /// Ascolto di tutto il testo di seguito: parola che il cantante sta dicendo.
    struct Cursor: Equatable { let line: Int; let word: Int }
    @Published private(set) var reading = false
    @Published private(set) var cursor: Cursor?
    @Published var rate: Double = 1 { didSet { if reading { player.setRate(Float(rate)) } } }
    private var timeline: [(start: Double, at: Cursor)] = []
    private var readStart = 0.0
    private var timer: Timer?
    /// Avvisa quando parte un ascolto (per fermare la voce del Mac).
    var onPlay: (() -> Void)?

    private let player = ClipPlayer()
    private var voice: URL?
    private var process: Process?
    private var job = 0
    private var current: (URL, [[String]])?
    private var demo = false

    func showDemo(_ a: SongAlignment) { demo = true; alignment = a; state = .ready }
    func showDemoReading(_ c: Cursor) { reading = true; cursor = c }

    private static func cacheURL(_ folder: URL) -> URL { folder.appendingPathComponent("parole.json") }

    /// Prepara la voce di `song` per `text`: usa i tempi salvati oppure li calcola (circa un minuto).
    func load(text: LyricText, voice url: URL?, folder: URL?, retry: Bool = false) {
        guard !demo else { return }
        guard let url, let folder else { cancel(); return }
        let words = SongAlignment.words(of: text)
        if !retry, let c = current, c.0 == url, c.1 == words { return }
        cancel()
        current = (url, words); voice = url
        if let d = try? Data(contentsOf: Self.cacheURL(folder)), let a = try? JSONDecoder().decode(SongAlignment.self, from: d), a.words == words {
            alignment = a; state = .ready
            return
        }
        start(url, words, folder)
    }

    func cancel() {
        stop()
        job += 1
        process?.terminate(); process = nil
        alignment = nil; voice = nil; current = nil; state = .none
        timeline = []; cursor = nil
    }

    private func start(_ url: URL, _ words: [[String]], _ folder: URL) {
        let cfg = (try? Data(contentsOf: PronunciationJudge.configURL)).flatMap { try? JSONDecoder().decode(PronunciationJudge.Config.self, from: $0) }
        guard let python = [cfg?.python, AppPaths.python].compactMap({ $0 }).first(where: { FileManager.default.isExecutableFile(atPath: $0) }),
              let script = AppPaths.resource("align_song", "py", dev: "Support/pronuncia/align_song.py"),
              let dict = PronunciationStore.dictionaryURL, let input = try? JSONEncoder().encode(words) else {
            state = .failed("Motore Python non trovato: esegui scripts/crea-ambiente-python.sh."); return
        }
        let id = job
        state = .working(0)
        let dir = FileManager.default.temporaryDirectory
        let wav = dir.appendingPathComponent("forgevox-voce-\(UUID().uuidString).wav")
        let json = wav.deletingPathExtension().appendingPathExtension("json")
        let caches = (cfg?.caches ?? []).joined(separator: "\n")
        Task.detached(priority: .userInitiated) {
            defer { try? FileManager.default.removeItem(at: wav); try? FileManager.default.removeItem(at: json) }
            struct Line: Decodable { let progress: Double?; let error: String?; let lines: [[[Double]?]?]? }
            var result: [[[Double]?]?]?, problem: String?
            do {
                try AudioTranscoder.toWav(url, wav, sampleRate: 16000)
                try input.write(to: json)
                let p = Process()
                p.executableURL = URL(fileURLWithPath: python)
                p.arguments = ["-u", script.path, dict.path, wav.path]
                var env = ProcessInfo.processInfo.environment
                env["FORGEVOX_HF_CACHES"] = caches
                env["HF_HUB_OFFLINE"] = "1"; env["TOKENIZERS_PARALLELISM"] = "false"; env["PYTORCH_ENABLE_MPS_FALLBACK"] = "1"
                p.environment = env
                let out = Pipe()
                p.standardInput = try FileHandle(forReadingFrom: json)
                p.standardOutput = out; p.standardError = FileHandle.nullDevice
                let go = await MainActor.run { () -> Bool in
                    guard self.job == id else { return false }
                    self.process = p
                    return true
                }
                guard go else { return }
                try p.run()
                for try await raw in out.fileHandleForReading.bytes.lines {
                    guard let l = try? JSONDecoder().decode(Line.self, from: Data(raw.utf8)) else { continue }
                    if let v = l.progress { await MainActor.run { if self.job == id { self.state = .working(v) } } }
                    if let e = l.error { problem = e }
                    if let r = l.lines { result = r }
                }
                p.waitUntilExit()
            } catch { problem = error.localizedDescription }
            let r = result, why = problem
            await MainActor.run {
                guard self.job == id else { return }
                self.process = nil
                if let r {
                    let a = SongAlignment(words: words, lines: r)
                    self.alignment = a; self.state = .ready
                    try? JSONEncoder().encode(a).write(to: Self.cacheURL(folder), options: .atomic)
                } else { self.state = .failed(why ?? "Non riesco a trovare le parole nella voce del brano.") }
            }
        }
    }

    func has(line: Int, word: Int? = nil) -> Bool { range(line, word) != nil }

    private func range(_ line: Int, _ word: Int?) -> ClosedRange<Double>? {
        word.map { alignment?.wordRange(line, $0) } ?? alignment?.lineRange(line)
    }

    /// Avvia l'ascolto, oppure lo ferma se è già in corso lo stesso.
    func toggle(line: Int, word: Int? = nil, slow: Bool = false) {
        let p = Playing(line: line, word: word, slow: slow)
        if playing == p { stop(); return }
        stop()
        guard let voice, let r = range(line, word) else { return }
        onPlay?()
        do {
            let clip = try ClipPlayer.clip(voice, from: r.lowerBound, to: r.upperBound)
            try player.play(clip, rate: slow ? 0.55 : 1) { [weak self] in self?.playing = nil }
            playing = p
        } catch { playing = nil }
    }

    // MARK: Tutto il testo di seguito

    /// Avvia (dal punto in cui ci si era fermati, o dall'inizio) oppure ferma.
    func toggleReading() {
        if reading { stop() } else { read(from: cursor) }
    }

    func restartReading() { read(from: nil) }

    /// Legge a partire da una parola; se non è stata trovata nella voce, dalla prima successiva.
    func read(from c: Cursor?) {
        guard let voice, let a = alignment else { return }
        if timeline.isEmpty {
            timeline = a.lines.enumerated().flatMap { i, ws in (ws ?? []).enumerated().compactMap { k, w in w.map { ($0[0], Cursor(line: i, word: k)) } } }
                .sorted { $0.start < $1.start }
        }
        let first = c.flatMap { c in timeline.first { ($0.at.line, $0.at.word) >= (c.line, c.word) } } ?? timeline.first
        guard let first, let last = timeline.last, let end = a.lineRange(last.at.line)?.upperBound else { return }
        stop()
        onPlay?()
        readStart = max(0, first.start - 0.15)
        do {
            try player.play(file: voice, from: readStart, to: end, rate: Float(rate)) { [weak self] in self?.stop(); self?.cursor = nil }
        } catch { return }
        reading = true; cursor = first.at
        let t = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.follow() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func follow() {
        guard reading, let p = player.played else { return }
        let now = readStart + p + 0.03
        if let c = timeline.last(where: { $0.start <= now })?.at, c != cursor, now >= readStart + 0.15 { cursor = c }
    }

    func stop() {
        timer?.invalidate(); timer = nil
        if reading { reading = false }
        player.stop()
        if playing != nil { playing = nil }
    }
}
