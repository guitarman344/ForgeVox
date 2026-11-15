import Foundation
import VoiceCore

/// Un esercizio completato.
struct WarmupRecord: Codable, Identifiable, Hashable {
    var id = UUID()
    var date: Date
    var exerciseID: String
    var exerciseName: String
    var score: Int
    var reps: [RepScore]

    var noteStats: [NoteStat] {
        reps.flatMap { $0.notes }.compactMap { n in
            guard n.voiced > 0.3, let c = n.cents else { return nil }
            return NoteStat(midi: n.midi, cents: c, inTune: n.inTune)
        }
    }
}

/// Archivio del riscaldamento: ~/Library/Application Support/VoxForge/riscaldamento.json
@MainActor
final class WarmupStore: ObservableObject {
    @Published private(set) var records: [WarmupRecord] = []
    private var demo = false

    let fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("VoxForge", isDirectory: true).appendingPathComponent("riscaldamento.json")
    }()

    init() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        records = (try? dec.decode([WarmupRecord].self, from: data)) ?? []
    }

    func useDemo(_ list: [WarmupRecord]) { demo = true; records = list }

    func add(_ r: WarmupRecord) {
        records.append(r)
        guard !demo else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(records).write(to: fileURL, options: .atomic)
        } catch {
            NSLog("VoxForge: salvataggio riscaldamento fallito: \(error)")
        }
    }

    var streak: Int { Streak.current(records.map(\.date)) }
    var bestStreak: Int { Streak.best(records.map(\.date)) }
    var doneToday: Bool { records.contains { Calendar.current.isDateInToday($0.date) } }

    /// Ultimi 7 giorni (da 6 giorni fa a oggi): c'è almeno un esercizio?
    var week: [(Date, Bool)] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let days = Set(records.map { cal.startOfDay(for: $0.date) })
        return (0..<7).reversed().map { i in
            let d = cal.date(byAdding: .day, value: -i, to: today)!
            return (d, days.contains(d))
        }
    }

    /// Statistiche nota per nota degli ultimi 30 giorni.
    var recentStats: [NoteStat] {
        let limit = Date().addingTimeInterval(-30 * 86400)
        return records.filter { $0.date > limit }.flatMap(\.noteStats)
    }

    func insights(range: SafeRange) -> [WarmupInsight] { WarmupAnalyzer.insights(recentStats, range: range) }
}

/// Un passo della routine: esercizio più (facoltative) toniche fissate, per gli esercizi mirati.
struct RoutineItem: Identifiable, Hashable {
    var exercise: Exercise
    var roots: [Int]?
    var focus: String?
    var id: String { exercise.id + (roots.map { "-\($0.first ?? 0)" } ?? "") }
}

enum Routine {
    /// Circa 10 minuti: SOVT per scaldare, poi scale e arpeggi, più un esercizio mirato se serve.
    static func today(insights: [WarmupInsight], range: SafeRange) -> [RoutineItem] {
        var items: [RoutineItem] = [
            .init(exercise: ExerciseLibrary.lipTrill),
            .init(exercise: ExerciseLibrary.hum),
            .init(exercise: ExerciseLibrary.fifthSiren),
            .init(exercise: ExerciseLibrary.fiveNote),
            .init(exercise: ExerciseLibrary.arpeggio),
        ]
        if let i = insights.first(where: { $0.kind == .weakZone || $0.kind == .flatHigh || $0.kind == .sharpHigh }) ?? insights.first {
            items.append(.init(exercise: ExerciseLibrary.sustained,
                               roots: ExercisePlanner.focusRoots(zone: i.zone, range: range),
                               focus: "Mirato: zona \(Music.name(i.zone))"))
        }
        return items
    }

    static func roots(_ item: RoutineItem, range: SafeRange) -> [Int] {
        item.roots ?? ExercisePlanner.roots(for: item.exercise, range: range)
    }

    /// Durata stimata (s): con le cuffie la guida suona insieme alla voce, altrimenti prima si ascolta e poi si canta.
    static func duration(_ item: RoutineItem, range: SafeRange, headphones: Bool, tempo: Double) -> Double {
        let reps = Double(roots(item, range: range).count)
        let d = item.exercise.duration(tempo: tempo)
        return reps * (headphones ? d + 1.2 : 2 * d + 1.8) + 3
    }
}
