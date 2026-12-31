import Foundation
import VoiceCore

/// Un testo dell'utente da allenare (inserito da lui: l'app non contiene né scarica testi).
struct LyricText: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var text: String
    var created = Date()
    /// Ultimo tentativo per ogni riga (chiave: il testo della riga).
    var results: [String: LineAttempt] = [:]
    /// Brano (con la traccia voce) da cui ascoltare le parole.
    var songID: UUID?
    /// L'utente ha scelto "nessun brano": non riproporlo da solo.
    var songOff: Bool?

    var lines: [String] { Lyrics.lines(text) }
}

struct LineAttempt: Codable, Hashable {
    var date = Date()
    var report: LineReport
}

/// Archivio dei testi: ~/Library/Application Support/ForgeVox/Pronuncia/testi.json, più il dizionario di pronuncia.
@MainActor
final class PronunciationStore: ObservableObject {
    @Published private(set) var texts: [LyricText] = []
    @Published var selectedID: UUID?
    @Published private(set) var lexicon: Lexicon?
    @Published private(set) var lexiconError: String?
    private var demo = false

    nonisolated static let file: URL = {
        AppPaths.root.appendingPathComponent("Pronuncia/testi.json")
    }()

    init() { load(); loadLexicon() }

    var selected: LyricText? { texts.first { $0.id == selectedID } ?? texts.first }

    static var dictionaryURL: URL? { AppPaths.resource("cmudict", "dict", dev: "Support/cmudict.dict") }

    private func loadLexicon() {
        guard let url = Self.dictionaryURL else { lexiconError = "Dizionario di pronuncia mancante (cmudict.dict)."; return }
        Task.detached(priority: .utility) {
            let lex = (try? String(contentsOf: url, encoding: .utf8)).map { Lexicon(text: $0) }
            await MainActor.run {
                self.lexicon = lex
                if lex == nil { self.lexiconError = "Non riesco a leggere il dizionario di pronuncia." }
            }
        }
    }

    /// Per la modalità demo: dizionario caricato subito.
    func loadLexiconNow() {
        guard lexicon == nil, let url = Self.dictionaryURL, let t = try? String(contentsOf: url, encoding: .utf8) else { return }
        lexicon = Lexicon(text: t)
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.file) else { return }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        texts = (try? dec.decode([LyricText].self, from: data)) ?? []
    }

    private func persist() {
        guard !demo else { return }
        do {
            try FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
            try enc.encode(texts).write(to: Self.file, options: .atomic)
        } catch {}
    }

    func useDemo(_ list: [LyricText]) { demo = true; texts = list; selectedID = list.first?.id }

    func save(_ t: LyricText) {
        if let i = texts.firstIndex(where: { $0.id == t.id }) { texts[i] = t } else { texts.append(t) }
        selectedID = t.id
        persist()
    }

    /// Collega un brano a un testo senza cambiare il testo aperto.
    func link(song: UUID?, to id: UUID) {
        guard let i = texts.firstIndex(where: { $0.id == id }) else { return }
        texts[i].songID = song; texts[i].songOff = song == nil
        persist()
    }

    func delete(_ t: LyricText) {
        texts.removeAll { $0.id == t.id }
        if selectedID == t.id { selectedID = texts.first?.id }
        persist()
    }

    func record(_ r: LineReport, line: String, in id: UUID) {
        guard var t = texts.first(where: { $0.id == id }) else { return }
        t.results[line] = LineAttempt(report: r)
        save(t)
    }

    /// Punti delicati di una parola (cache).
    private var spotCache: [String: [PitfallSpot]] = [:]
    func spots(_ key: String) -> [PitfallSpot] {
        guard !key.isEmpty, let lex = lexicon else { return [] }
        if let s = spotCache[key] { return s }
        let s = lex.lookup(key).first.map { PitfallAnalyzer.analyze(word: key, pron: $0) } ?? []
        spotCache[key] = s
        return s
    }
    /// "Come si legge" di una riga (cache).
    private var readCache: [String: String] = [:]
    func readable(_ line: String) -> String? {
        guard let lex = lexicon else { return nil }
        if let s = readCache[line] { return s }
        let s = ReadableSpelling.line(line, lexicon: lex)
        readCache[line] = s
        return s
    }
    func readableWord(_ key: String) -> String? { lexicon.flatMap { ReadableSpelling.word(key, lexicon: $0) } }
    func ipa(_ key: String) -> String? { lexicon?.lookup(key).first?.ipa }
}
