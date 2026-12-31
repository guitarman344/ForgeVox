import AppKit
import Foundation
import UniformTypeIdentifiers
import VoiceCore

/// Un brano dell'utente: la SUA base e la SUA traccia guida (MIDI o audio della melodia).
/// L'app non contiene né scarica brani: i file vengono copiati solo nella cartella locale dell'app.
struct Song: Codable, Identifiable, Hashable {
    enum GuideKind: String, Codable { case midi, audio }

    var id = UUID()
    var title: String
    var created = Date()
    var backingFile: String?
    var guideFile: String?
    var guideKind: GuideKind?
    var midiTrack: String?
    var midiTracks: [String] = []
    /// Melodia di riferimento, nel tempo del file guida.
    var melody: [TargetNote] = []
    /// Spostamento della guida rispetto alla base (s): + = la melodia arriva più tardi.
    var guideOffset: Double = 0
    var tempo: TempoEstimate?
    var midiBPM: Double?
    var beatsPerBar: Int = 4
    var bpmFactor: Double = 1
    var key: MusicalKey?
    var duration: Double = 0
    var attempts: [SongAttempt] = []
    /// Trasporto in semitoni applicato a base, guida e melodia (nil = tonalità originale).
    var transposeSemis: Int?
    /// "separazione" = base e guida ricavate da un file dell'utente (Cover e karaoke).
    var origin: String?

    var transpose: Int { transposeSemis ?? 0 }
    var fromSeparation: Bool { origin == "separazione" }
    /// Tonalità attuale, trasporto compreso.
    var currentKey: MusicalKey? {
        key.map { MusicalKey(tonic: (($0.tonic + transpose) % 12 + 12) % 12, minor: $0.minor, confidence: $0.confidence) }
    }

    /// Melodia nel tempo della base e nella tonalità scelta.
    var reference: [TargetNote] { melody.map { TargetNote(midi: $0.midi + transpose, start: $0.start + guideOffset, end: $0.end + guideOffset) } }
    var phrases: [(first: Int, count: Int)] { SongScorer.phrases(reference) }

    /// BPM da usare: quello rilevato dalla base (con il raddoppio/dimezzamento scelto), altrimenti quello del MIDI.
    var bpm: Double? {
        if let t = tempo { return t.rounded * bpmFactor }
        return midiBPM
    }

    /// Movimenti del brano (per il conteggio iniziale).
    func beatTimes(upTo end: Double) -> [Double] {
        guard let b = bpm, b > 0 else { return [] }
        let p = 60 / b
        var t = tempo?.firstBeat ?? 0
        while t - p > -p * 8 { t -= p }                          // estende all'indietro per i conteggi prima dell'inizio
        var out: [Double] = []
        while t < end { out.append(t); t += p }
        return out
    }

    var best: Int? { attempts.filter { $0.window == nil }.map(\.report.score).max() }
    var last: SongAttempt? { attempts.last }
}

struct SongAttempt: Codable, Identifiable, Hashable {
    var id = UUID()
    var date = Date()
    var report: SongReport
    /// Voce registrata (ridotta), per il grafico del resoconto.
    var trace: [PitchSample]
    /// Solo una parte del brano (s), o nil = brano intero.
    var windowStart: Double?
    var windowEnd: Double?
    /// Voce registrata (m4a nella cartella del brano) e istante del brano in cui inizia.
    var voiceFile: String?
    var voiceStart: Double?
    var window: ClosedRange<Double>? {
        guard let a = windowStart, let b = windowEnd else { return nil }
        return a...b
    }
}

/// Archivio dei brani: ~/Library/Application Support/ForgeVox/Brani/<id>/brano.json (+ i file copiati).
@MainActor
final class SongLibrary: ObservableObject {
    @Published private(set) var songs: [Song] = []
    @Published var selectedID: UUID?
    @Published private(set) var busy: String?
    @Published var error: String?
    @Published private(set) var midiCache: [UUID: MidiSong] = [:]
    private var demo = false

    static let root: URL = {
        AppPaths.root.appendingPathComponent("Brani", isDirectory: true)
    }()

    init() { load() }

    var selected: Song? { songs.first { $0.id == selectedID } ?? songs.first }

    func folder(_ s: Song) -> URL { Self.root.appendingPathComponent(s.id.uuidString, isDirectory: true) }
    func url(_ s: Song, _ name: String?) -> URL? { name.map { folder(s).appendingPathComponent($0) } }

    private func load() {
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: Self.root, includingPropertiesForKeys: nil) else { return }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        songs = dirs.compactMap { d in
            guard let data = try? Data(contentsOf: d.appendingPathComponent("brano.json")) else { return nil }
            return try? dec.decode(Song.self, from: data)
        }.sorted { $0.created < $1.created }
    }

    func useDemo(_ list: [Song]) { demo = true; songs = list; selectedID = list.first?.id }

    func save(_ s: Song) {
        if let i = songs.firstIndex(where: { $0.id == s.id }) { songs[i] = s } else { songs.append(s) }
        guard !demo else { return }
        do {
            try FileManager.default.createDirectory(at: folder(s), withIntermediateDirectories: true)
            let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
            try enc.encode(s).write(to: folder(s).appendingPathComponent("brano.json"), options: .atomic)
        } catch {
            self.error = "Salvataggio non riuscito: \(error.localizedDescription)"
        }
    }

    func delete(_ s: Song) {
        songs.removeAll { $0.id == s.id }
        if selectedID == s.id { selectedID = songs.first?.id }
        guard !demo else { return }
        try? FileManager.default.trashItem(at: folder(s), resultingItemURL: nil)
    }

    func addAttempt(_ a: SongAttempt, to id: UUID) {
        guard var s = songs.first(where: { $0.id == id }) else { return }
        s.attempts.append(a)
        if s.attempts.count > 40 {
            for old in s.attempts.prefix(s.attempts.count - 40) { removeVoice(old, of: s) }
            s.attempts.removeFirst(s.attempts.count - 40)
        }
        // la voce si tiene per gli ultimi 15 tentativi (circa 1 MB al minuto ciascuno)
        let keep = 15
        if s.attempts.count > keep {
            for i in 0..<(s.attempts.count - keep) where s.attempts[i].voiceFile != nil {
                removeVoice(s.attempts[i], of: s)
                s.attempts[i].voiceFile = nil
                s.attempts[i].voiceStart = nil
            }
        }
        save(s)
    }

    private func removeVoice(_ a: SongAttempt, of s: Song) {
        guard !demo, let f = a.voiceFile else { return }
        try? FileManager.default.removeItem(at: folder(s).appendingPathComponent(f))
    }

    // MARK: Importazione

    static let audioTypes: [UTType] = [.audio, .mp3, .wav, .aiff, .mpeg4Audio]
    static let guideTypes: [UTType] = audioTypes + [UTType(filenameExtension: "mid") ?? .data, UTType(filenameExtension: "midi") ?? .data, .midi]

    func choose(_ types: [UTType], prompt: String) -> URL? {
        let p = NSOpenPanel()
        p.allowedContentTypes = types
        p.allowsMultipleSelection = false
        p.message = prompt
        p.prompt = "Scegli"
        return p.runModal() == .OK ? p.url : nil
    }

    /// Crea un brano copiando i file nella cartella dell'app e analizzandoli.
    @discardableResult
    func importSong(title: String, backing: URL?, guide: URL?, origin: String? = nil) -> UUID? {
        guard backing != nil || guide != nil else { return nil }
        var s = Song(title: title.isEmpty ? (backing ?? guide)!.deletingPathExtension().lastPathComponent : title)
        s.origin = origin
        do {
            try FileManager.default.createDirectory(at: folder(s), withIntermediateDirectories: true)
            if let b = backing {
                let name = "base." + b.pathExtension.lowercased()
                try FileManager.default.copyItem(at: b, to: folder(s).appendingPathComponent(name))
                s.backingFile = name
            }
            if let g = guide {
                let ext = g.pathExtension.lowercased()
                let name = "guida." + ext
                try FileManager.default.copyItem(at: g, to: folder(s).appendingPathComponent(name))
                s.guideFile = name
                s.guideKind = (ext == "mid" || ext == "midi") ? .midi : .audio
            }
        } catch {
            self.error = "Non riesco a copiare i file: \(error.localizedDescription)"
            return nil
        }
        analyze(s)
        return s.id
    }

    /// Aggiunge un file scelto dall'utente per ascoltarne la voce: una canzone completa viene prima separata,
    /// una traccia di sola voce si usa così com'è. `done` riceve il brano creato (ancora in analisi).
    func addVoice(file: URL, full: Bool, sep: SeparationEngine, done: @escaping (UUID) -> Void) {
        let title = file.deletingPathExtension().lastPathComponent
        if full {
            sep.start(file: file, title: title) { base, voce, title in
                if let id = self.importSong(title: title, backing: base, guide: voce, origin: "separazione") { done(id) }
            }
        } else if let id = importSong(title: title, backing: nil, guide: file) { done(id) }
    }

    /// Analisi in sottofondo: BPM della base, melodia dalla guida, tonalità.
    func analyze(_ song: Song) {
        busy = "Analizzo \"\(song.title)\"…"
        let backingURL = url(song, song.backingFile)
        let guideURL = url(song, song.guideFile)
        let kind = song.guideKind
        Task.detached(priority: .userInitiated) {
            var s = song
            var midi: MidiSong?
            var problem: String?
            if let b = backingURL {
                do {
                    let (x, sr) = try AudioFileLoader.mono(b)
                    s.duration = Double(x.count) / sr
                    s.tempo = TempoDetector.estimate(x, sampleRate: sr)
                } catch { problem = "Non riesco a leggere la base: \(error.localizedDescription)" }
            }
            if let g = guideURL {
                do {
                    if kind == .midi {
                        let m = try MidiFile.parse(Data(contentsOf: g))
                        midi = m
                        s.midiTracks = m.melodyCandidates.map(\.name)
                        let track = m.melodyCandidates.first { $0.name == s.midiTrack } ?? m.suggestedMelody
                        s.midiTrack = track?.name
                        s.melody = MidiFile.monophonic(track?.notes ?? [])
                        s.midiBPM = m.bpm
                        s.beatsPerBar = m.beatsPerBar ?? 4
                    } else {
                        let (x, sr) = try AudioFileLoader.mono(g)
                        let tracker = PitchTracker(sampleRate: sr)
                        var samples: [PitchSample] = []
                        x.withUnsafeBufferPointer { p in
                            var i = 0
                            while i < x.count {
                                let n = min(8192, x.count - i)
                                for f in tracker.process(p.baseAddress! + i, count: n) {
                                    if let m = f.midi { samples.append(PitchSample(t: f.time, midi: m, confidence: f.confidence)) }
                                }
                                i += n
                            }
                        }
                        s.melody = MelodyExtractor.melody(from: samples)
                        if s.duration == 0 { s.duration = Double(x.count) / sr }
                    }
                } catch { problem = "Non riesco a leggere la guida: \(error.localizedDescription)" }
            }
            s.key = KeyDetector.detect(s.melody)
            if s.duration == 0 { s.duration = (s.melody.last?.end ?? 0) + 2 }
            let result = s, m = midi, p = problem
            await MainActor.run {
                self.busy = nil
                if let p { self.error = p }
                if let m { self.midiCache[result.id] = m }
                self.save(result)
                self.selectedID = result.id
            }
        }
    }

    /// Cambia la traccia MIDI usata come melodia.
    func setMidiTrack(_ name: String, for song: Song) {
        var s = song
        let m: MidiSong? = midiCache[s.id] ?? url(s, s.guideFile).flatMap { try? MidiFile.parse(Data(contentsOf: $0)) }
        guard let m, let t = m.melodyCandidates.first(where: { $0.name == name }) else { return }
        midiCache[s.id] = m
        s.midiTrack = name
        s.melody = MidiFile.monophonic(t.notes)
        s.key = KeyDetector.detect(s.melody)
        save(s)
    }

    func update(_ s: Song) { save(s) }
}
