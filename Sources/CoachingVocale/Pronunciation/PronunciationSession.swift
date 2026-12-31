import Foundation
import QuartzCore
import VoiceCore

/// Registrazione di una riga, riconoscimento e valutazione della pronuncia.
@MainActor
final class PronunciationSession: ObservableObject {
    enum State: Equatable { case idle, recording(String), analyzing(String) }

    @Published private(set) var state: State = .idle
    @Published var message: String?
    /// Parola selezionata: riga e indice nella riga.
    @Published var selection: (line: String, index: Int)? {
        didSet { selectionKey = selection.map { "\($0.line)#\($0.index)" } }
    }
    @Published private(set) var selectionKey: String?
    @Published var sung: Bool = UserDefaults.standard.bool(forKey: "pronSung") {
        didSet { UserDefaults.standard.set(sung, forKey: "pronSung") }
    }
    /// Secondi di voce nella registrazione in corso.
    @Published private(set) var voicedTime: Double = 0
    @Published private(set) var elapsed: Double = 0

    var recorder: SampleRecorder?
    var onReport: ((LineReport, String, UUID) -> Void)?
    private var textID: UUID?
    var lexicon: () -> Lexicon? = { nil }
    let examples = SpeechExamples()
    /// Le stesse parole dalla voce vera del brano.
    let song = SongVoice()

    init() {
        examples.onPlay = { [weak self] in self?.song.stop() }
        song.onPlay = { [weak self] in self?.examples.stop() }
    }

    /// Giudici suono per suono (aiutante Python); senza, resta il motore base.
    let judge = PronunciationJudge()
    @Published private(set) var engine: PronunciationJudge.Status = .off

    /// Avvia l'aiutante la prima volta che serve.
    func prepareEngine() {
        guard !demo else { return }
        judge.onStatus = { [weak self] s in self?.engine = s }
        judge.start()
    }
    var demo = false

    private var startedAt: CFTimeInterval = 0
    private var lastLoud: CFTimeInterval = 0
    private var timer: Timer?

    var busy: Bool { state != .idle }

    func toggle(line: String, textID: UUID) {
        if case .recording(let l) = state, l == line { stop() } else if state == .idle { self.textID = textID; start(line: line) }
    }

    func start(line: String) {
        guard state == .idle, !demo else { return }
        guard lexicon() != nil else { message = "Sto ancora caricando il dizionario: riprova tra un attimo."; return }
        message = nil
        examples.stop(); song.stop()   // la voce di esempio non deve finire nella registrazione
        recorder?.arm(maxSeconds: 30)
        startedAt = CACurrentMediaTime(); lastLoud = startedAt
        voicedTime = 0; elapsed = 0
        state = .recording(line)
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        guard case .recording = state else { return }
        let now = CACurrentMediaTime()
        elapsed = now - startedAt
        // si ferma da solo dopo 1,6 s di silenzio (se hai già detto qualcosa) o dopo 30 s
        if (voicedTime > 0.6 && now - lastLoud > 1.6) || elapsed > 29 { stop() }
    }

    func handle(_ f: PitchFrame) {
        guard case .recording = state else { return }
        if f.rmsDB > -45 { lastLoud = CACurrentMediaTime(); voicedTime += 512 / 48000 }
    }

    func cancel() {
        timer?.invalidate(); timer = nil
        recorder?.disarm()
        state = .idle
    }

    func stop() {
        guard case .recording(let line) = state else { return }
        timer?.invalidate(); timer = nil
        guard let take = recorder?.take(), take.samples.count > Int(take.sampleRate * 0.4), let lex = lexicon() else {
            state = .idle; message = "Registrazione troppo corta."; return
        }
        state = .analyzing(line)
        let sung = self.sung
        let tid = textID
        Task {
            do {
                let heard = try await SpeechEngine.recognize(take.samples, sampleRate: take.sampleRate)
                var r = await Task.detached { PronunciationScorer.score(expected: Lyrics.words(line), heard: heard, lexicon: lex, sung: sung) }.value
                if self.judge.isReady {
                    let wav = FileManager.default.temporaryDirectory.appendingPathComponent("forgevox-giudice-\(UUID().uuidString).wav")
                    if (try? SpeechEngine.writeWav(take.samples, sampleRate: take.sampleRate, to: wav)) != nil {
                        let v = await self.judge.judge(wav: wav, report: r)
                        r = PronunciationScorer.merge(r, findings: v.findings, verify: v.verify)
                        try? FileManager.default.removeItem(at: wav)
                    }
                }
                if let tid { self.onReport?(r, line, tid) }
                PronunciationArchive.save(take, line: line, sung: sung, report: r)
                if let first = r.words.firstIndex(where: { $0.grade == .wrong || $0.grade == .missed }) {
                    self.selection = (line, self.displayIndex(of: first, in: line))
                }
            } catch {
                self.message = error.localizedDescription
            }
            self.state = .idle
        }
    }

    /// Indice tra le parole visualizzate della riga, dato l'indice tra quelle valutate (che saltano i "non parola").
    func displayIndex(of scoredIndex: Int, in line: String) -> Int {
        var k = -1
        for (i, w) in Lyrics.words(line).enumerated() where !w.key.isEmpty {
            k += 1
            if k == scoredIndex { return i }
        }
        return 0
    }

    // MARK: Demo

    static let demoText = """
    Through the thin and silver haze
    I hear the rhythm of your heart
    We walked along the empty bay
    And I'm still dreaming of the start
    """

    /// Risultati simulati, calcolati con il vero confronto su trascrizioni plausibili.
    static func demoResults(_ lex: Lexicon) -> [String: LineAttempt] {
        let heard: [(String, String)] = [
            ("Through the thin and silver haze", "true the tin and silver haze"),
            ("I hear the rhythm of your heart", "i hear the rhythm of your art"),
            ("We walked along the empty bay", "we walk along the empty bay"),
        ]
        var out: [String: LineAttempt] = [:]
        for (line, h) in heard {
            let r = PronunciationScorer.score(expected: Lyrics.words(line), heard: h.split(separator: " ").map { HeardWord(text: String($0)) }, lexicon: lex, sung: false)
            out[line] = LineAttempt(date: Date().addingTimeInterval(-600), report: r)
        }
        return out
    }

    func showDemoRecording(_ line: String) {
        demo = true
        state = .recording(line)
        elapsed = 2.4; voicedTime = 1.9
    }
}

/// Archivio locale delle prove di pronuncia (audio + cosa era atteso e cosa è stato capito):
/// ~/Library/Application Support/ForgeVox/Pronuncia/registrazioni. Serve a tarare il motore sulla voce vera.
/// Resta sul Mac; si tengono le ultime 300 prove.
enum PronunciationArchive {
    static let dir: URL = PronunciationStore.file.deletingLastPathComponent().appendingPathComponent("registrazioni", isDirectory: true)

    struct Entry: Codable { let file: String; let date: Date; let expected: String; let sung: Bool; let heard: String; let score: Int; let report: LineReport }

    static func save(_ take: SampleRecorder.Take, line: String, sung: Bool, report: LineReport) {
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"
            let stem = f.string(from: Date()) + (sung ? "-cantato" : "-parlato")
            guard (try? SpeechEngine.writeWav(take.samples, sampleRate: take.sampleRate, to: dir.appendingPathComponent(stem + ".wav"))) != nil else { return }
            let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted]
            let e = Entry(file: stem + ".wav", date: Date(), expected: line, sung: sung, heard: report.heardText, score: report.score, report: report)
            try? enc.encode(e).write(to: dir.appendingPathComponent(stem + ".json"))
            // tiene le ultime 300 prove
            let wavs = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".wav") }.sorted()
            for old in wavs.dropLast(300) {
                try? fm.removeItem(at: dir.appendingPathComponent(old))
                try? fm.removeItem(at: dir.appendingPathComponent(old.replacingOccurrences(of: ".wav", with: ".json")))
            }
        }
    }
}
