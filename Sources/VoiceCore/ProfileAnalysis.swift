import Foundation

// MARK: - Tipi

public enum VoiceSelfReport: String, Codable, CaseIterable, Identifiable {
    case male, female, unspecified
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .male: return "Voce maschile"
        case .female: return "Voce femminile"
        case .unspecified: return "Non so / preferisco non dirlo"
        }
    }
}

public enum VoiceType: String, Codable, CaseIterable, Identifiable {
    case basso, baritono, tenore, controtenore, contralto, mezzosoprano, soprano
    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .basso: return "Basso"
        case .baritono: return "Baritono"
        case .tenore: return "Tenore"
        case .controtenore: return "Controtenore"
        case .contralto: return "Contralto"
        case .mezzosoprano: return "Mezzosoprano"
        case .soprano: return "Soprano"
        }
    }

    public var isMale: Bool { [.basso, .baritono, .tenore, .controtenore].contains(self) }

    /// Riferimenti indicativi (MIDI): nota bassa, zona comoda, nota acuta tipiche
    /// di un cantante non professionista di quel tipo.
    public var refLow: Double {
        switch self {
        case .basso: return 40; case .baritono: return 43; case .tenore: return 48
        case .controtenore: return 55; case .contralto: return 53; case .mezzosoprano: return 57; case .soprano: return 60
        }
    }
    public var refComfort: Double {
        switch self {
        case .basso: return 48; case .baritono: return 51; case .tenore: return 55
        case .controtenore: return 62; case .contralto: return 60; case .mezzosoprano: return 64; case .soprano: return 67
        }
    }
    public var refHigh: Double {
        switch self {
        case .basso: return 62; case .baritono: return 65; case .tenore: return 69
        case .controtenore: return 74; case .contralto: return 74; case .mezzosoprano: return 77; case .soprano: return 81
        }
    }
    /// Secondo passaggio tipico (indicativo).
    public var typicalPassaggio: Double {
        switch self {
        case .basso: return 62; case .baritono: return 64; case .tenore: return 67
        case .controtenore: return 67; case .contralto: return 74; case .mezzosoprano: return 76; case .soprano: return 78
        }
    }
}

public struct VoiceTypeScore: Codable, Identifiable, Hashable {
    public var type: VoiceType
    public var probability: Double
    public var id: VoiceType { type }
}

public struct PitchSample: Codable, Hashable {
    public var t: Double
    public var midi: Double
    public var confidence: Double
    public init(t: Double, midi: Double, confidence: Double = 1) {
        self.t = t; self.midi = midi; self.confidence = confidence
    }
}

public struct ProfileInput {
    public var comfortable: [PitchSample]
    public var descent: [PitchSample]
    public var ascent: [PitchSample]
    public var siren: [PitchSample]
    public var selfReport: VoiceSelfReport
    public init(comfortable: [PitchSample], descent: [PitchSample], ascent: [PitchSample], siren: [PitchSample], selfReport: VoiceSelfReport) {
        self.comfortable = comfortable; self.descent = descent; self.ascent = ascent; self.siren = siren; self.selfReport = selfReport
    }
}

public struct VoiceProfileResult: Codable, Identifiable {
    public var id = UUID()
    public var date = Date()
    public var selfReport: VoiceSelfReport
    /// Estensione in voce piena (fasi nota comoda, discesa, salita)
    public var lowestMidi: Double?
    public var highestMidi: Double?
    /// Nota più acuta raggiunta anche in falsetto / voce di testa (sirena)
    public var highestTotalMidi: Double?
    public var comfortMidi: Double?
    public var tessituraLow: Double?
    public var tessituraHigh: Double?
    public var passaggioMidi: Double?
    public var passaggioDetected: Bool = false
    /// Oscillazione lenta della nota tenuta, vibrato escluso (deviazione standard, cent)
    public var stabilityCents: Double?
    /// Ampiezza del vibrato sulla nota tenuta (± cent); non conta come instabilità
    public var vibratoCents: Double?
    /// Deriva della nota tenuta dall'inizio alla fine (cent, + = cresce)
    public var driftCents: Double?
    public var stabilityScore: Int?
    public var ranking: [VoiceTypeScore] = []
    public var notes: [String] = []

    public var rangeSemitones: Int? {
        guard let l = lowestMidi, let h = highestMidi else { return nil }
        return Int((h - l).rounded())
    }
    public var top: VoiceTypeScore? { ranking.first }
}

// MARK: - Analisi

public enum ProfileAnalyzer {
    /// Segmento di nota tenuta.
    public struct Segment {
        public var start: Double
        public var end: Double
        public var midi: Double
        public var duration: Double { end - start }
    }

    // Separazione in tratti continui (pausa > maxGap = nuovo tratto)
    static func runs(_ s: [PitchSample], maxGap: Double = 0.06) -> [[PitchSample]] {
        var out: [[PitchSample]] = []
        var cur: [PitchSample] = []
        for x in s.sorted(by: { $0.t < $1.t }) {
            if let last = cur.last, x.t - last.t > maxGap { out.append(cur); cur = [] }
            cur.append(x)
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    static func median(_ v: [Double]) -> Double {
        let s = v.sorted()
        guard !s.isEmpty else { return .nan }
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    static func percentile(_ v: [Double], _ p: Double) -> Double {
        let s = v.sorted()
        guard !s.isEmpty else { return .nan }
        let idx = min(s.count - 1, max(0, Int((Double(s.count - 1) * p).rounded())))
        return s[idx]
    }

    /// Correzione degli errori d'ottava (salti di ~12 semitoni isolati) + mediana mobile su 5,
    /// eliminando i tratti più corti di `minRun` secondi.
    public static func clean(_ s: [PitchSample], minConfidence: Double = 0.8, minRun: Double = 0.12) -> [PitchSample] {
        let good = s.filter { $0.confidence >= minConfidence && $0.midi.isFinite }
        var out: [PitchSample] = []
        for run in runs(good) {
            guard let first = run.first, let last = run.last, last.t - first.t >= minRun else { continue }
            var m = run.map(\.midi)
            // errori d'ottava/subarmoniche (±12, ±19, ±24 semitoni) rispetto alla mediana locale ampia (±25 campioni ≈ 0,5 s)
            let original = m
            for i in m.indices {
                let lo = max(0, i - 25), hi = min(original.count - 1, i + 25)
                let local = median(Array(original[lo...hi]))
                let d = original[i] - local
                for k in [12.0, 19.0, 24.0] where abs(abs(d) - k) < 1.0 {
                    m[i] = original[i] - k * (d > 0 ? 1 : -1)
                    break
                }
            }
            for i in run.indices {
                let lo = max(0, i - 2), hi = min(m.count - 1, i + 2)
                out.append(PitchSample(t: run[i].t, midi: median(Array(m[lo...hi])), confidence: run[i].confidence))
            }
        }
        return out
    }

    /// Note tenute: tratti in cui l'intonazione (media mobile su ~200 ms, che toglie il vibrato) resta entro
    /// ±tolerance semitoni per almeno minDuration s. Il valore del segmento è la mediana dei campioni originali.
    public static func sustainedSegments(_ cleaned: [PitchSample], minDuration: Double = 0.3, tolerance: Double = 0.5) -> [Segment] {
        var segs: [Segment] = []
        for run in runs(cleaned) {
            let raw = run.map(\.midi)
            let half = 9
            var smooth = [Double](repeating: 0, count: raw.count)
            for i in raw.indices {
                let lo = max(0, i - half), hi = min(raw.count - 1, i + half)
                smooth[i] = raw[lo...hi].reduce(0, +) / Double(hi - lo + 1)
            }
            var i = 0
            while i < run.count {
                var sum = smooth[i], n = 1.0
                var j = i + 1
                while j < run.count, abs(smooth[j] - sum / n) <= tolerance {
                    sum += smooth[j]; n += 1; j += 1
                }
                let seg = Segment(start: run[i].t, end: run[j - 1].t, midi: median(Array(raw[i..<j])))
                if seg.duration >= minDuration { segs.append(seg) }
                i = j
            }
        }
        return segs
    }

    /// Nota estrema (più grave o più acuta) robusta: scarta un segmento isolato che dista più di 5 semitoni dal
    /// successivo verso il centro, o che ha la forma di un errore d'ottava (12 ± 1,5), a meno che non sia confermato
    /// (≥ 0,6 s di segmenti entro ±1 semitono) e non abbia distanza d'ottava.
    public static func robustExtreme(_ segs: [Segment], lowest: Bool) -> Double? {
        let sorted = segs.sorted { lowest ? $0.midi < $1.midi : $0.midi > $1.midi }
        guard !sorted.isEmpty else { return nil }
        for (k, cand) in sorted.enumerated() {
            guard k + 1 < sorted.count else { return cand.midi }
            let gap = abs(sorted[k + 1].midi - cand.midi)
            let octaveLike = abs(gap - 12) <= 1.5 || abs(gap - 19) <= 1.5 || abs(gap - 24) <= 1.5
            let support = sorted.filter { abs($0.midi - cand.midi) <= 1 }.map(\.duration).reduce(0, +)
            if gap <= 5 && !octaveLike { return cand.midi }
            if !octaveLike && support >= 0.6 && gap <= 8 { return cand.midi }
        }
        return sorted.last?.midi
    }

    /// Passaggio dalla sirena: salto brusco (≥ 1,2 semitoni in ≤ 0,12 s) con intonazione stabile da entrambi i lati.
    /// Se ci sono più salti (più sirene), vince la zona in cui il salto si ripete.
    public static func detectPassaggio(siren cleaned: [PitchSample], low: Double?, high: Double?) -> Double? {
        let s = cleaned.sorted { $0.t < $1.t }
        guard s.count > 20 else { return nil }
        let mids = s.map(\.midi)
        let lo = low ?? mids.min()!
        let hiAll = high ?? mids.max()!
        let zoneLow = lo + (hiAll - lo) * 0.2
        var candidates: [(size: Double, midi: Double)] = []
        let w = 5
        var i = w
        while i < s.count - w {
            let dt = s[i].t - s[i - 1].t
            let d = s[i].midi - s[i - 1].midi
            if dt <= 0.12, abs(d) >= 1.2, abs(d) <= 9 {
                let before = mids[(i - w)..<i], after = mids[i..<(i + w)]
                let mb = median(Array(before)), ma = median(Array(after))
                let stableBefore = (before.max()! - before.min()!) <= 1.0
                let stableAfter = (after.max()! - after.min()!) <= 1.0
                let mid = (mb + ma) / 2
                if stableBefore && stableAfter && abs(ma - mb) >= 1.2 && mid >= zoneLow && mid <= hiAll - 1.5 {
                    candidates.append((abs(ma - mb), mid))
                    i += w          // non contare due volte lo stesso salto
                    continue
                }
            }
            i += 1
        }
        guard !candidates.isEmpty else { return nil }
        // raggruppa entro ±2 semitoni: preferisci la zona confermata da più salti, poi il salto più ampio
        let scored = candidates.map { c -> (count: Int, size: Double, midi: Double) in
            let near = candidates.filter { abs($0.midi - c.midi) <= 2 }
            return (near.count, c.size, near.map(\.midi).reduce(0, +) / Double(near.count))
        }
        let best = scored.max { a, b in a.count != b.count ? a.count < b.count : a.size < b.size }!
        return best.midi
    }

    public static func classify(low: Double, comfort: Double, high: Double, highTotal: Double, report: VoiceSelfReport) -> [VoiceTypeScore] {
        var costs: [(VoiceType, Double)] = []
        for t in VoiceType.allCases {
            if report == .male && !t.isMale { continue }
            if report == .female && t.isMale { continue }
            // La nota comoda pesa poco: molti la scelgono vicino all'altezza del parlato, a prescindere dal tipo di voce.
            var c = 1.0 * abs(low - t.refLow) + 0.5 * abs(comfort - t.refComfort)
            if t == .controtenore {
                c += 1.0 * abs(highTotal - t.refHigh)
                if highTotal < 74 { c += 20 }
                if report == .unspecified { c += 6 }
            } else {
                c += 1.0 * abs(high - t.refHigh)
            }
            costs.append((t, c))
        }
        let temperature = 4.5
        let minCost = costs.map(\.1).min() ?? 0
        let weights = costs.map { ($0.0, exp(-($0.1 - minCost) / temperature)) }
        let total = weights.map(\.1).reduce(0, +)
        return weights.map { VoiceTypeScore(type: $0.0, probability: $0.1 / total) }
            .sorted { $0.probability > $1.probability }
    }

    public static func analyze(_ input: ProfileInput) -> VoiceProfileResult {
        var r = VoiceProfileResult(selfReport: input.selfReport)

        let comfortable = clean(input.comfortable)
        let descent = clean(input.descent)
        let ascent = clean(input.ascent)
        let siren = clean(input.siren)

        // Nota comoda + stabilità
        if let t0 = comfortable.first?.t {
            let steady = comfortable.filter { $0.t >= t0 + 0.4 }
            let segs = sustainedSegments(steady, minDuration: 0.5, tolerance: 0.7)
            // usa il segmento tenuto più lungo
            if let main = segs.max(by: { $0.duration < $1.duration }) {
                let pts = steady.filter { $0.t >= main.start && $0.t <= main.end }
                r.comfortMidi = median(pts.map(\.midi))
                // regressione lineare: deriva + oscillazione attorno alla retta
                let n = Double(pts.count)
                let mt = pts.map(\.t).reduce(0, +) / n
                let mm = pts.map(\.midi).reduce(0, +) / n
                var sxy = 0.0, sxx = 0.0
                for p in pts { sxy += (p.t - mt) * (p.midi - mm); sxx += (p.t - mt) * (p.t - mt) }
                let slope = sxx > 0 ? sxy / sxx : 0
                let resid = pts.map { ($0.midi - (mm + slope * ($0.t - mt))) * 100 }
                // separa il vibrato (oscillazione veloce, ~4–7 Hz) dall'instabilità (ondeggiamento lento):
                // media mobile su ~190 ms = circa un ciclo di vibrato
                var slow = [Double](repeating: 0, count: resid.count)
                for i in resid.indices {
                    let lo = max(0, i - 9), hi = min(resid.count - 1, i + 9)
                    slow[i] = resid[lo...hi].reduce(0, +) / Double(hi - lo + 1)
                }
                let sd = sqrt(slow.map { $0 * $0 }.reduce(0, +) / n)
                let fast = zip(resid, slow).map { $0 - $1 }
                let vibratoRMS = sqrt(fast.map { $0 * $0 }.reduce(0, +) / n)
                r.vibratoCents = vibratoRMS * 2.squareRoot()   // ampiezza (±) di un'oscillazione sinusoidale
                r.stabilityCents = sd
                r.driftCents = slope * main.duration * 100
                var score = 100 - (sd - 5) * 2.5
                if let d = r.driftCents, abs(d) > 20 { score -= (abs(d) - 20) * 0.5 }
                if main.duration < 2 { r.notes.append("La nota comoda è stata tenuta meno di 2 secondi: la stabilità è poco affidabile.") }
                r.stabilityScore = Int(min(100, max(0, score)).rounded())
            } else {
                r.notes.append("Nella fase \"nota comoda\" non ho trovato una nota tenuta abbastanza a lungo.")
            }
        } else {
            r.notes.append("Nella fase \"nota comoda\" non ho sentito voce.")
        }

        // Estensione in voce piena
        let fullSegs = sustainedSegments(comfortable) + sustainedSegments(descent) + sustainedSegments(ascent)
        if let low = robustExtreme(fullSegs, lowest: true) {
            r.lowestMidi = low
        } else {
            let all = (descent + comfortable).map(\.midi)
            if !all.isEmpty { r.lowestMidi = percentile(all, 0.05); r.notes.append("Nota grave stimata senza una nota tenuta: ripeti la discesa tenendo le note un attimo.") }
        }
        if let high = robustExtreme(fullSegs, lowest: false) {
            r.highestMidi = high
        } else {
            let all = (ascent + comfortable).map(\.midi)
            if !all.isEmpty { r.highestMidi = percentile(all, 0.95); r.notes.append("Nota acuta stimata senza una nota tenuta: ripeti la salita tenendo le note un attimo.") }
        }
        if descent.isEmpty { r.notes.append("Nella fase \"discesa\" non ho sentito voce.") }
        if ascent.isEmpty { r.notes.append("Nella fase \"salita\" non ho sentito voce.") }

        // Estensione totale con falsetto (sirena): 97° percentile per evitare picchi isolati
        let sirenTop = siren.isEmpty ? nil : percentile(siren.map(\.midi), 0.97)
        r.highestTotalMidi = [r.highestMidi, sirenTop].compactMap { $0 }.max()
        if siren.isEmpty { r.notes.append("Nella fase \"sirena\" non ho sentito voce: il passaggio è stimato.") }

        if r.comfortMidi == nil, let l = r.lowestMidi, let h = r.highestMidi { r.comfortMidi = l + (h - l) * 0.4 }

        // Tessitura stimata
        if let l = r.lowestMidi, let h = r.highestMidi, let c = r.comfortMidi {
            let tl = min(c, max(l + 3, c - 5))
            let th = max(c, min(h - 3, c + 7))
            r.tessituraLow = tl.rounded()
            r.tessituraHigh = th.rounded()
            if h - l < 10 { r.notes.append("Estensione misurata stretta (meno di 10 semitoni): prova a ripetere il test dopo un riscaldamento.") }
        }

        // Classificazione
        if let l = r.lowestMidi, let h = r.highestMidi, let c = r.comfortMidi {
            r.ranking = classify(low: l, comfort: c, high: h, highTotal: r.highestTotalMidi ?? h, report: input.selfReport)
        }

        // Passaggio
        if let p = detectPassaggio(siren: siren, low: r.lowestMidi, high: r.highestTotalMidi) {
            r.passaggioMidi = p
            r.passaggioDetected = true
        } else if let top = r.ranking.first {
            r.passaggioMidi = top.type.typicalPassaggio
            r.passaggioDetected = false
        }
        return r
    }
}
