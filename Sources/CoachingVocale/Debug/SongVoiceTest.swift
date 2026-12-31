import Foundation
import VoiceCore

/// Prova a volume zero di "Dalla canzone vera" sui dati dell'utente, senza modificarli:
/// FORGEVOX_SONGVOICETEST=resoconto.txt (i tempi trovati vanno in una cartella temporanea).
@MainActor
enum SongVoiceTest {
    static func run(to path: String, store: PronunciationStore, songs: SongLibrary, pron: PronunciationSession, sep: SeparationEngine) async {
        ClipPlayer.muted = true
        var out: [String] = []
        func log(_ s: String) { out.append(s); try? out.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8) }
        func wait(_ limit: Double, _ done: () -> Bool) async -> Double {
            let t = Date()
            while !done(), Date().timeIntervalSince(t) < limit { try? await Task.sleep(for: .milliseconds(20)) }
            return Date().timeIntervalSince(t)
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("forgevox-prova-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        guard let song = songs.songs.last(where: { $0.guideKind == .audio }), let url = songs.url(song, song.guideFile) else { log("nessun brano"); return }
        let v = pron.song
        // "Sfoglia…": FORGEVOX_SONGVOICETEST_FILE = canzone completa, …_VOICE = sola voce. I brani di prova vengono cancellati.
        let env = ProcessInfo.processInfo.environment
        for (path, full) in [(env["FORGEVOX_SONGVOICETEST_FILE"], true), (env["FORGEVOX_SONGVOICETEST_VOICE"], false)] {
            guard let path, let text = store.texts.first(where: { $0.title == env["FORGEVOX_SONGVOICETEST_TITLE"] }) else { continue }
            var id: UUID?
            songs.addVoice(file: URL(fileURLWithPath: path), full: full, sep: sep) { id = $0 }
            let t = await wait(150) { (id != nil && songs.songs.contains { $0.id == id }) || { if case .failed = sep.state { return true }; return false }() }
            guard let s = songs.songs.first(where: { $0.id == id }) else { log("Sfoglia (\(full)): ERRORE \(sep.state) \(songs.error ?? "")"); continue }
            v.load(text: text, voice: songs.url(s, s.guideFile), folder: songs.folder(s))
            _ = await wait(120) { v.state == .ready || { if case .failed = v.state { return true }; return false }() }
            log("Sfoglia, \(full ? "canzone completa" : "sola voce"): brano \"\(s.title)\" pronto in \(String(format: "%.0f", t)) s, \(v.state), righe trovate \(text.lines.indices.filter { v.has(line: $0) }.count)")
            v.cancel()
            try? FileManager.default.removeItem(at: songs.folder(s))
        }
        if env["FORGEVOX_SONGVOICETEST_FILE"] != nil { log("fine"); return }
        let only = ProcessInfo.processInfo.environment["FORGEVOX_SONGVOICETEST_TITLE"]
        for text in store.texts where only == nil || text.title == only {
            v.load(text: text, voice: url, folder: dir, retry: true)
            let t = await wait(120) { v.state == .ready || { if case .failed = v.state { return true }; return false }() }
            log("\(text.title) + \(song.title): \(v.state) in \(String(format: "%.1f", t)) s, righe trovate \(text.lines.indices.filter { v.has(line: $0) }.count) di \(text.lines.count)")
            guard v.state == .ready, let row = text.lines.indices.first(where: { v.has(line: $0) }) else { continue }
            for (word, slow) in [(nil, false), (nil, true), (1, false), (1, true)] as [(Int?, Bool)] {
                v.toggle(line: row, word: word, slow: slow)
                log("  \(word == nil ? "riga" : "parola") \(slow ? "lenta" : "normale"): \(String(format: "%.2f", await wait(20) { v.playing == nil })) s")
            }
            // ascolto continuo: ogni parola deve accendersi quando il cantante la dice (tempo reale × velocità)
            for (rate, from) in [(1.0, 0), (0.55, 30)] {
                v.rate = rate
                v.read(from: .init(line: from, word: 0))
                guard let c0 = v.cursor, let t0 = v.alignment?.lines[c0.line]?[c0.word]?[0] else { log("  lettura non partita"); continue }
                let start = Date(); var last = c0, errs: [Double] = []
                while Date().timeIntervalSince(start) < 9 {
                    try? await Task.sleep(for: .milliseconds(10))
                    if let c = v.cursor, c != last, let w = v.alignment?.lines[c.line]?[c.word] {
                        errs.append((t0 - 0.15) + Date().timeIntervalSince(start) * rate - w[0]); last = c
                    }
                }
                let s = errs.sorted()
                log("  tutto il testo ×\(rate): \(errs.count) parole in 9 s, scarto mediano \(String(format: "%.2f", s.isEmpty ? 9 : s[s.count / 2])) s, massimo \(String(format: "%.2f", s.last ?? 9)) s, riga \(c0.line) → \(last.line)")
                if rate == 1 { v.read(from: .init(line: 40, word: 2)); log("  salto alla riga 40: \(String(describing: v.cursor))") }
                v.stop(); log("  fermata: \(!v.reading), riprende da \(v.cursor.map { $0.line } ?? -1)")
            }
            v.toggle(line: row); pron.examples.say("with", slow: true)
            log("  la voce del Mac ferma il brano: \(v.playing == nil)")
            log("  \"with\" lento: \(String(format: "%.2f", await wait(10) { pron.examples.playing == nil })) s")
            pron.examples.say("with", slow: true); pron.examples.stop()
            try? await Task.sleep(for: .milliseconds(600))
            log("  fermata subito, resta ferma: \(pron.examples.playing == nil)")
            v.load(text: text, voice: url, folder: dir, retry: true)
            log("  seconda apertura dai tempi salvati: \(v.state)")
        }
        log("fine")
    }
}
