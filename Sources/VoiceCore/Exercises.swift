import Foundation

// MARK: - Libreria degli esercizi

/// Una nota dello schema, relativa alla tonica della ripetizione.
public struct ExerciseNote: Hashable, Codable {
    public var offset: Int        // semitoni dalla tonica
    public var beats: Double      // durata in movimenti
    public init(_ offset: Int, _ beats: Double) { self.offset = offset; self.beats = beats }
}

public enum ExerciseCategory: String, Codable, CaseIterable {
    case sovt, scale, arpeggio, sustain
    public var displayName: String {
        switch self {
        case .sovt: return "Semi-occluso (SOVT)"
        case .scale: return "Scala"
        case .arpeggio: return "Arpeggio"
        case .sustain: return "Note tenute"
        }
    }
}

public struct Exercise: Identifiable, Hashable {
    public var id: String
    public var name: String
    /// Come si canta (vocale, consonante, trillo…).
    public var technique: String
    public var instructions: String
    public var symbol: String
    public var category: ExerciseCategory
    public var pattern: [ExerciseNote]
    public var bpm: Double
    /// Tolleranza (cent) entro cui la nota conta come intonata.
    public var toleranceCents: Double

    public var minOffset: Int { pattern.map(\.offset).min() ?? 0 }
    public var maxOffset: Int { pattern.map(\.offset).max() ?? 0 }
    public var totalBeats: Double { pattern.reduce(0) { $0 + $1.beats } }
    public func duration(tempo: Double = 1) -> Double { totalBeats * 60 / (bpm * tempo) }

    /// Note con tempi assoluti (s) per una ripetizione con tonica `root`.
    public func targets(root: Int, tempo: Double = 1) -> [TargetNote] {
        var t = 0.0
        let beat = 60 / (bpm * tempo)
        return pattern.map { n in
            defer { t += n.beats * beat }
            return TargetNote(midi: root + n.offset, start: t, end: t + n.beats * beat)
        }
    }
}

public struct TargetNote: Hashable, Codable {
    public var midi: Int
    public var start: Double
    public var end: Double
    public init(midi: Int, start: Double, end: Double) { self.midi = midi; self.start = start; self.end = end }
}

public enum ExerciseLibrary {
    public static let lipTrill = Exercise(
        id: "trillo", name: "Trillo labiale", technique: "brrr con le labbra",
        instructions: "Labbra morbide che vibrano (\"brrr\"), come un motorino. Se le labbra si fermano, appoggia due dita sulle guance. Niente spinta: il flusso d'aria fa tutto.",
        symbol: "wind", category: .sovt,
        pattern: [.init(0, 0.5), .init(2, 0.5), .init(4, 0.5), .init(5, 0.5), .init(7, 0.5), .init(5, 0.5), .init(4, 0.5), .init(2, 0.5), .init(0, 1.5)],
        bpm: 92, toleranceCents: 40)

    public static let hum = Exercise(
        id: "ng", name: "\"Ng\" a bocca chiusa", technique: "ng (come in \"fango\")",
        instructions: "Lingua appoggiata dietro, suono che vibra nel naso e sulle labbra. Volume medio-basso, mascella rilassata.",
        symbol: "nose", category: .sovt,
        pattern: [.init(0, 1), .init(4, 1), .init(7, 1), .init(4, 1), .init(0, 2)],
        bpm: 84, toleranceCents: 35)

    public static let fifthSiren = Exercise(
        id: "sirena5", name: "Sirena di quinta su \"u\"", technique: "u (come in \"luna\")",
        instructions: "Scivola senza interruzioni dalla nota bassa alla quinta e torna giù, come una sirena lenta. Labbra in avanti, suono leggero.",
        symbol: "water.waves", category: .sovt,
        pattern: [.init(0, 1.5), .init(7, 1.5), .init(0, 2)],
        bpm: 76, toleranceCents: 50)

    public static let fiveNote = Exercise(
        id: "scala5", name: "Scala di 5 note", technique: "a (come in \"mamma\")",
        instructions: "Do-Re-Mi-Fa-Sol-Fa-Mi-Re-Do su \"a\", legato. Tieni la stessa apertura di bocca su tutte le note.",
        symbol: "stairs", category: .scale,
        pattern: [.init(0, 0.5), .init(2, 0.5), .init(4, 0.5), .init(5, 0.5), .init(7, 0.5), .init(5, 0.5), .init(4, 0.5), .init(2, 0.5), .init(0, 1.5)],
        bpm: 96, toleranceCents: 30)

    public static let arpeggio = Exercise(
        id: "arpeggio", name: "Arpeggio 1-3-5-8", technique: "i oppure a",
        instructions: "Do-Mi-Sol-Do acuto e ritorno. Sul salto d'ottava non spingere: pensa la nota alta \"in avanti\", non in alto.",
        symbol: "pianokeys", category: .arpeggio,
        pattern: [.init(0, 0.75), .init(4, 0.75), .init(7, 0.75), .init(12, 1.25), .init(7, 0.75), .init(4, 0.75), .init(0, 1.5)],
        bpm: 88, toleranceCents: 30)

    public static let octaveScale = Exercise(
        id: "ottava", name: "Scala d'ottava", technique: "a oppure o",
        instructions: "Scala maggiore completa, su e giù. È l'esercizio più lungo: respira prima di partire e usa il fiato con calma.",
        symbol: "chart.bar.fill", category: .scale,
        pattern: [0, 2, 4, 5, 7, 9, 11, 12, 11, 9, 7, 5, 4, 2].map { .init($0, 0.5) } + [.init(0, 1.5)],
        bpm: 104, toleranceCents: 30)

    public static let sustained = Exercise(
        id: "tenute", name: "Note tenute", technique: "a oppure o",
        instructions: "Una nota ferma per due battute, poi un semitono sopra. Ascolta l'attacco: deve partire già sulla nota, senza scivolarci dentro.",
        symbol: "minus", category: .sustain,
        pattern: [.init(0, 3), .init(1, 3)],
        bpm: 80, toleranceCents: 25)

    public static let all: [Exercise] = [lipTrill, hum, fifthSiren, fiveNote, arpeggio, octaveScale, sustained]

    public static func byID(_ id: String) -> Exercise? { all.first { $0.id == id } }
}

// MARK: - Adattamento all'estensione

/// Estensione sicura dell'utente: gli esercizi non escono mai da qui.
public struct SafeRange: Hashable, Codable {
    public var low: Int
    public var high: Int
    public var comfort: Int
    public init(low: Int, high: Int, comfort: Int) { self.low = low; self.high = high; self.comfort = comfort }

    /// Dal profilo: 1 semitono sopra il grave misurato e 2 sotto l'acuto in voce piena.
    public init?(profile: VoiceProfileResult) {
        guard let l = profile.lowestMidi, let h = profile.highestMidi else { return nil }
        let lo = Int(l.rounded()) + 1, hi = Int(h.rounded()) - 2
        guard hi - lo >= 7 else { return nil }
        let c = profile.comfortMidi.map { Int($0.rounded()) } ?? (lo + hi) / 2
        self.init(low: lo, high: hi, comfort: min(max(c, lo), hi))
    }

    /// Valori prudenti quando non c'è ancora un profilo.
    public static func fallback(_ s: VoiceSelfReport) -> SafeRange {
        switch s {
        case .female: return SafeRange(low: 55, high: 72, comfort: 62)   // G3–C5
        case .male, .unspecified: return SafeRange(low: 45, high: 62, comfort: 52)   // A2–D4
        }
    }
}

public enum ExercisePlanner {
    /// Toniche delle ripetizioni: si parte poco sotto la nota comoda, si sale a semitoni
    /// finché l'esercizio resta nell'estensione sicura, poi si ridiscende.
    public static func roots(for ex: Exercise, range: SafeRange, maxUp: Int = 7, descend: Bool = true) -> [Int] {
        let lowestRoot = range.low - ex.minOffset
        let highestRoot = range.high - ex.maxOffset
        guard highestRoot >= lowestRoot else { return [max(lowestRoot, min(range.comfort, highestRoot))] }
        let start = min(max(range.comfort - 3, lowestRoot), highestRoot)
        var up: [Int] = []
        var r = start
        while r <= highestRoot && up.count < maxUp { up.append(r); r += 1 }
        guard descend, up.count > 2 else { return up }
        let down = stride(from: up[up.count - 2], through: start, by: -2).map { $0 }
        return up + down
    }

    /// Per le note tenute mirate: tonica al centro della zona da curare (sempre nell'estensione sicura).
    public static func focusRoots(zone: Int, range: SafeRange) -> [Int] {
        let lo = max(range.low, zone - 2), hi = min(range.high - 1, zone + 1)
        guard hi >= lo else { return [min(max(zone, range.low), range.high - 1)] }
        return Array(lo...hi)
    }
}

// MARK: - Valutazione nota per nota

public struct NoteScore: Hashable, Codable {
    public var midi: Int
    /// Quota di fotogrammi intonati (entro la tolleranza) sulla parte centrale della nota.
    public var inTune: Double
    /// Scarto mediano in cent (negativo = calante).
    public var cents: Double?
    /// Quota della nota in cui si sente voce.
    public var voiced: Double
    public init(midi: Int, inTune: Double, cents: Double?, voiced: Double) {
        self.midi = midi; self.inTune = inTune; self.cents = cents; self.voiced = voiced
    }
}

public struct RepScore: Hashable, Codable {
    public var root: Int
    public var notes: [NoteScore]
    /// Ritardo stimato della voce rispetto alla guida (s).
    public var lag: Double
    public var score: Int { notes.isEmpty ? 0 : Int((notes.map { $0.inTune }.reduce(0, +) / Double(notes.count) * 100).rounded()) }
    public init(root: Int, notes: [NoteScore], lag: Double) { self.root = root; self.notes = notes; self.lag = lag }
}

public enum ExerciseScorer {
    /// Scarto in cent ripiegato sull'ottava più vicina (gli errori d'ottava del rilevatore non contano).
    public static func foldedCents(_ midi: Double, target: Int) -> Double {
        var d = midi - Double(target)
        d -= 12 * (d / 12).rounded()
        return d * 100
    }

    /// `samples.t` è nello stesso riferimento di `targets` (0 = inizio della ripetizione).
    /// Cerca il ritardo della voce tra -0,15 e +0,45 s che massimizza l'intonazione.
    public static func score(targets: [TargetNote], samples: [PitchSample], tolerance: Double, root: Int) -> RepScore {
        // criterio: più tempo intonato; a parità (es. voce tutta calante) lo scarto medio più piccolo
        func key(_ notes: [NoteScore]) -> Double {
            let inTune = notes.map(\.inTune).reduce(0, +)
            let dev = notes.compactMap(\.cents).map { abs($0) }
            let meanDev = dev.isEmpty ? 1200 : dev.reduce(0, +) / Double(dev.count)
            return inTune * 1000 - meanDev
        }
        var best: (Double, [NoteScore], Double)?
        var lag = -0.15
        while lag <= 0.45 + 1e-9 {
            let notes = targets.map { scoreNote($0, samples: samples, lag: lag, tolerance: tolerance) }
            let k = key(notes)
            if best == nil || k > best!.2 + 1e-9 { best = (lag, notes, k) }
            lag += 0.03
        }
        return RepScore(root: root, notes: best!.1, lag: best!.0)
    }

    static func scoreNote(_ n: TargetNote, samples: [PitchSample], lag: Double, tolerance: Double) -> NoteScore {
        let len = n.end - n.start
        // si ignorano attacco (20%) e coda (10%): lì la voce sta ancora arrivando o se ne sta andando
        let a = n.start + lag + len * 0.2, b = n.end + lag - len * 0.1
        let inside = samples.filter { $0.t >= a && $0.t < b }
        let expected = max(1, (b - a) / 0.0107)
        let devs = inside.map { foldedCents($0.midi, target: n.midi) }
        let good = devs.filter { abs($0) <= tolerance }.count
        let sorted = devs.sorted()
        return NoteScore(midi: n.midi,
                         inTune: min(1, Double(good) / expected),
                         cents: sorted.isEmpty ? nil : sorted[sorted.count / 2],
                         voiced: min(1, Double(inside.count) / expected))
    }
}

// MARK: - Analisi degli errori ricorrenti

public struct NoteStat: Hashable, Codable {
    public var midi: Int
    public var cents: Double
    public var inTune: Double
    public init(midi: Int, cents: Double, inTune: Double) { self.midi = midi; self.cents = cents; self.inTune = inTune }
}

public struct WarmupInsight: Hashable {
    public enum Kind: Hashable { case flatHigh, sharpHigh, flatLow, sharpLow, weakZone }
    public var kind: Kind
    public var zone: Int          // nota centrale della zona
    public var cents: Double
    public var message: String
}

public enum WarmupAnalyzer {
    /// Cerca tendenze (calante/crescente) nella parte alta e bassa dell'estensione e la zona meno intonata.
    /// Servono almeno `minNotes` note per zona, altrimenti non si dice nulla.
    public static func insights(_ stats: [NoteStat], range: SafeRange, minNotes: Int = 8) -> [WarmupInsight] {
        guard !stats.isEmpty else { return [] }
        let third = max(2, (range.high - range.low) / 3)
        let highZone = stats.filter { $0.midi > range.high - third }
        let lowZone = stats.filter { $0.midi < range.low + third }
        func median(_ v: [Double]) -> Double { let s = v.sorted(); return s[s.count / 2] }
        var out: [WarmupInsight] = []
        if highZone.count >= minNotes {
            let c = median(highZone.map(\.cents))
            let z = Int(median(highZone.map { Double($0.midi) }))
            if c < -12 { out.append(.init(kind: .flatHigh, zone: z, cents: c, message: "Sulle note alte tendi a calare (\(Int(c)) cent di media): più fiato e meno spinta, pensa la nota un po' più in alto.")) }
            if c > 12 { out.append(.init(kind: .sharpHigh, zone: z, cents: c, message: "Sulle note alte tendi a crescere (+\(Int(c)) cent): stai probabilmente spingendo. Abbassa il volume e lascia uscire il suono.")) }
        }
        if lowZone.count >= minNotes {
            let c = median(lowZone.map(\.cents))
            let z = Int(median(lowZone.map { Double($0.midi) }))
            if c < -12 { out.append(.init(kind: .flatLow, zone: z, cents: c, message: "Sulle note basse tendi a calare (\(Int(c)) cent): tieni il suono vivo, non lasciarlo \"cadere\" in gola.")) }
            if c > 12 { out.append(.init(kind: .sharpLow, zone: z, cents: c, message: "Sulle note basse tendi a crescere (+\(Int(c)) cent): rilassa la laringe e lascia scendere il suono.")) }
        }
        // zona meno intonata (finestre di 3 semitoni con abbastanza dati)
        var worst: (Int, Double)?
        for center in (range.low + 1)...max(range.low + 1, range.high - 1) {
            let w = stats.filter { abs($0.midi - center) <= 1 }
            guard w.count >= minNotes else { continue }
            let acc = w.map(\.inTune).reduce(0, +) / Double(w.count)
            if worst == nil || acc < worst!.1 { worst = (center, acc) }
        }
        if let (z, acc) = worst, acc < 0.6, !out.contains(where: { abs($0.zone - z) <= 2 }) {
            out.append(.init(kind: .weakZone, zone: z, cents: 0, message: "La zona intorno a \(Music.label(z)) è la meno precisa (\(Int(acc * 100))% intonato): la routine aggiunge note tenute lì."))
        }
        return out
    }
}

// MARK: - Serie di giorni consecutivi

public enum Streak {
    /// Giorni consecutivi con almeno un esercizio, contando oggi (o ieri, se oggi non si è ancora fatto nulla).
    public static func current(_ dates: [Date], now: Date = Date(), calendar: Calendar = .current) -> Int {
        let days = Set(dates.map { calendar.startOfDay(for: $0) })
        var day = calendar.startOfDay(for: now)
        if !days.contains(day) { day = calendar.date(byAdding: .day, value: -1, to: day)! }
        var n = 0
        while days.contains(day) { n += 1; day = calendar.date(byAdding: .day, value: -1, to: day)! }
        return n
    }

    public static func best(_ dates: [Date], calendar: Calendar = .current) -> Int {
        let days = Set(dates.map { calendar.startOfDay(for: $0) }).sorted()
        var best = 0, run = 0
        var prev: Date?
        for d in days {
            if let p = prev, calendar.date(byAdding: .day, value: 1, to: p) == d { run += 1 } else { run = 1 }
            best = max(best, run); prev = d
        }
        return best
    }
}
