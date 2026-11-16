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

/// Banco di prova (VOXFORGE_PRONBENCH=/cartella): legge manifest.json [{id, file, expected, heard?}],
/// riconosce ogni file (o usa `heard` già trascritto da un altro motore), valuta e scrive results.json.
@MainActor
enum PronBench {
    struct Item: Codable { let id: String; let file: String; let expected: String; let heard: String? }
    struct WordOut: Codable { let key: String; let grade: String; let heard: String?; let kinds: [String] }
    struct Out: Codable { let id: String; let heard: String; let score: Int; let words: [WordOut]; let error: String? }

    static func run(dir: String, lexicon: Lexicon) async {
        let base = URL(fileURLWithPath: dir)
        let name = ProcessInfo.processInfo.environment["VOXFORGE_PRONBENCH_MANIFEST"] ?? "manifest.json"
        guard let data = try? Data(contentsOf: base.appendingPathComponent(name)),
              let items = try? JSONDecoder().decode([Item].self, from: data) else { return }
        var outs: [Out] = []
        let judge = PronunciationJudge()
        if ProcessInfo.processInfo.environment["VOXFORGE_PRONBENCH_JUDGE"] != nil {
            judge.start()
            for _ in 0..<600 where judge.status == .loading { try? await Task.sleep(nanoseconds: 100_000_000) }
        }
        for it in items {
            var heard: [HeardWord] = []
            var err: String?
            if let h = it.heard {
                heard = h.split(separator: " ").map { HeardWord(text: String($0)) }
            } else {
                do {
                    let a = try AudioFileLoader.mono(base.appendingPathComponent(it.file))
                    heard = try await SpeechEngine.recognize(a.samples, sampleRate: a.sampleRate)
                } catch { err = error.localizedDescription }
            }
            var r = PronunciationScorer.score(expected: Lyrics.words(it.expected), heard: heard, lexicon: lexicon, sung: false)
            if judge.isReady {
                let v = await judge.judge(wav: base.appendingPathComponent(it.file), report: r)
                r = PronunciationScorer.merge(r, findings: v.findings, verify: v.verify)
            }
            outs.append(Out(id: it.id, heard: r.heardText, score: r.score,
                            words: r.words.map { WordOut(key: $0.word.key, grade: $0.grade.rawValue, heard: $0.heard, kinds: $0.issues.compactMap { $0.kind?.rawValue }) },
                            error: err))
        }
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted]
        let outName = name.replacingOccurrences(of: "manifest", with: judge.isReady ? "results_giudici" : "results")
        judge.stop()
        try? enc.encode(outs).write(to: base.appendingPathComponent(outName))
    }
}

/// Prova del percorso karaoke (VOXFORGE_KARAOKETEST=file, VOXFORGE_KARAOKETEST_OUT=report.txt):
/// separa, crea il brano, controlla il cambio di tonalità a volume zero e cancella il brano di prova.
@MainActor
enum KaraokeTest {
    static func run(file: String, out: String, sep: SeparationEngine, lib: SongLibrary) async {
        var log = "Prova karaoke — \(Date())\n"
        let t0 = Date()
        let before = Set(lib.songs.map(\.id))
        sep.start(file: URL(fileURLWithPath: file), title: "PROVA KARAOKE") { base, voce, title in
            lib.importSong(title: title, backing: base, guide: voce, origin: "separazione")
        }
        for _ in 0..<3000 where sep.busy { try? await Task.sleep(nanoseconds: 100_000_000) }
        log += "separazione: stato \(sep.state), \(String(format: "%.1f", Date().timeIntervalSince(t0))) s\n"
        try? await Task.sleep(nanoseconds: 500_000_000)
        for _ in 0..<1200 where lib.busy != nil { try? await Task.sleep(nanoseconds: 100_000_000) }
        if let s = lib.songs.first(where: { !before.contains($0.id) }) {
            let dir = lib.folder(s)
            let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            log += "brano: \(s.title), durata \(String(format: "%.1f", s.duration)) s, BPM \(s.bpm.map { String(format: "%.1f", $0) } ?? "–"), tonalità \(s.key?.name ?? "–"), note \(s.melody.count), origine \(s.origin ?? "–")\n"
            log += "file: \(files.sorted())\n"
            // cambio di tonalità: -3 semitoni, a volume zero
            let p = SongPlayer()
            p.transpose = -3
            p.load(backing: lib.url(s, s.backingFile), guideAudio: lib.url(s, s.guideFile))
            p.backingVolume = 0; p.guideVolume = 0
            let z = p.start(from: 0, to: 2, countIn: [], pianoMelody: nil, guideOffset: 0)
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            log += "cambio di tonalità: avviato (zero \(z > 0)), ritardo dell'unità \(String(format: "%.1f", p.pitchDelay * 1000)) ms\n"
            p.stop()
            var t = s; t.transposeSemis = -3
            log += "melodia trasportata: prima nota \(s.reference.first?.midi ?? -1) → \(t.reference.first?.midi ?? -1), tonalità \(t.currentKey?.name ?? "–")\n"
            try? FileManager.default.removeItem(at: dir)
            log += "brano di prova cancellato: \(!FileManager.default.fileExists(atPath: dir.path))\n"
        } else {
            log += "ERRORE: nessun brano creato (\(lib.error ?? "nessun messaggio"))\n"
        }
        try? log.write(toFile: out, atomically: true, encoding: .utf8)
    }
}
