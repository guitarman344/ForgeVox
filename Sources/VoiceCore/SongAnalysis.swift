import Accelerate
import Foundation

// MARK: - File MIDI (Standard MIDI File, formato 0 e 1)

public struct MidiTrack: Hashable {
    public var index: Int
    public var name: String
    public var channel: Int?
    public var notes: [TargetNote]
    public var isDrums: Bool { channel == 9 }
    /// Quota di note che non si sovrappongono ad altre (1 = melodia monofonica).
    public var monophony: Double {
        guard notes.count > 1 else { return 1 }
        var overlapping = 0
        for i in 1..<notes.count where notes[i].start < notes[i - 1].end - 0.02 { overlapping += 1 }
        return 1 - Double(overlapping) / Double(notes.count - 1)
    }
    public var meanMidi: Double { notes.isEmpty ? 0 : Double(notes.map(\.midi).reduce(0, +)) / Double(notes.count) }
}

public struct MidiSong {
    public var tracks: [MidiTrack]
    /// Primo tempo dichiarato nel file.
    public var bpm: Double?
    public var beatsPerBar: Int?

    public var melodyCandidates: [MidiTrack] { tracks.filter { !$0.isDrums && !$0.notes.isEmpty } }

    /// La traccia che sembra la melodia: nome ("melodia", "voce", "lead"…), poche sovrapposizioni, registro cantabile.
    public var suggestedMelody: MidiTrack? {
        let names = ["melod", "lead", "vocal", "voice", "voce", "canto", "vox", "sing"]
        return melodyCandidates.max { score($0) < score($1) }
        func score(_ t: MidiTrack) -> Double {
            var s = Double(t.notes.count) * pow(t.monophony, 3)
            if t.meanMidi < 45 || t.meanMidi > 86 { s *= 0.3 }
            if names.contains(where: { t.name.lowercased().contains($0) }) { s += 100_000 }
            return s
        }
    }
}

public enum MidiError: LocalizedError {
    case notMidi, truncated, noNotes
    public var errorDescription: String? {
        switch self {
        case .notMidi: return "Il file non è un MIDI standard (.mid)."
        case .truncated: return "Il file MIDI è danneggiato o incompleto."
        case .noNotes: return "Il file MIDI non contiene note."
        }
    }
}

public enum MidiFile {
    public static func parse(_ data: Data) throws -> MidiSong {
        let b = [UInt8](data)
        var p = 0
        func u32() throws -> Int {
            guard p + 4 <= b.count else { throw MidiError.truncated }
            defer { p += 4 }
            return Int(b[p]) << 24 | Int(b[p + 1]) << 16 | Int(b[p + 2]) << 8 | Int(b[p + 3])
        }
        func u16() throws -> Int {
            guard p + 2 <= b.count else { throw MidiError.truncated }
            defer { p += 2 }
            return Int(b[p]) << 8 | Int(b[p + 1])
        }
        guard b.count >= 14, b[0] == 0x4D, b[1] == 0x54, b[2] == 0x68, b[3] == 0x64 else { throw MidiError.notMidi }
        p = 4
        let hlen = try u32()
        _ = try u16()                       // formato
        let ntrks = try u16()
        let division = try u16()
        p = 8 + hlen
        // tick → secondi: con la divisione SMPTE i tick sono a velocità fissa
        let smpte = division & 0x8000 != 0
        let ticksPerQuarter = smpte ? 0 : max(1, division)
        let smpteTicksPerSecond: Double = {
            guard smpte else { return 0 }
            let fps = 256 - (division >> 8)
            return Double(fps * (division & 0xFF))
        }()

        struct RawNote { var key: Int; var ch: Int; var on: Int; var off: Int }
        var tempos: [(tick: Int, usPerQuarter: Int)] = []
        var beatsPerBar: Int?
        var rawTracks: [(name: String, notes: [RawNote])] = []

        for _ in 0..<ntrks {
            guard p + 8 <= b.count else { break }
            let isTrack = b[p] == 0x4D && b[p + 1] == 0x54 && b[p + 2] == 0x72 && b[p + 3] == 0x6B
            p += 4
            let len = try u32()
            let end = min(b.count, p + len)
            if !isTrack { p = end; continue }
            var tick = 0
            var status: UInt8 = 0
            var name = ""
            var notes: [RawNote] = []
            var open: [Int: [Int]] = [:]           // (canale<<8 | nota) → tick di inizio
            func vlq() throws -> Int {
                var v = 0
                for _ in 0..<4 {
                    guard p < end else { throw MidiError.truncated }
                    let c = b[p]; p += 1
                    v = v << 7 | Int(c & 0x7F)
                    if c & 0x80 == 0 { return v }
                }
                return v
            }
            while p < end {
                tick += try vlq()
                guard p < end else { break }
                var s = b[p]
                if s & 0x80 != 0 { p += 1 } else { s = status }       // running status
                if s == 0xFF {
                    guard p < end else { break }
                    let type = b[p]; p += 1
                    let l = try vlq()
                    let d = Array(b[p..<min(end, p + l)])
                    p += l
                    if type == 0x2F { break }
                    if type == 0x51, d.count == 3 { tempos.append((tick, Int(d[0]) << 16 | Int(d[1]) << 8 | Int(d[2]))) }
                    if type == 0x58, d.count >= 1, beatsPerBar == nil { beatsPerBar = Int(d[0]) }
                    if type == 0x03 || (type == 0x04 && name.isEmpty) {
                        name = String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    continue
                }
                if s == 0xF0 || s == 0xF7 { p += try vlq(); continue }
                guard s >= 0x80 else { throw MidiError.truncated }
                status = s
                let kind = s & 0xF0, ch = Int(s & 0x0F)
                let n = (kind == 0xC0 || kind == 0xD0) ? 1 : 2
                guard p + n <= end else { break }
                let d1 = Int(b[p]), d2 = n > 1 ? Int(b[p + 1]) : 0
                p += n
                let k = ch << 8 | d1
                if kind == 0x90 && d2 > 0 {
                    open[k, default: []].append(tick)
                } else if kind == 0x80 || (kind == 0x90 && d2 == 0) {
                    if var starts = open[k], !starts.isEmpty {
                        let on = starts.removeFirst()
                        open[k] = starts
                        if tick > on { notes.append(RawNote(key: d1, ch: ch, on: on, off: tick)) }
                    }
                }
            }
            p = end
            rawTracks.append((name, notes))
        }

        tempos.sort { $0.tick < $1.tick }
        if tempos.first?.tick != 0 { tempos.insert((0, 500_000), at: 0) }
        // mappa dei tempi: per ogni cambio, tick e secondi di inizio
        var map: [(tick: Int, sec: Double, us: Int)] = []
        for (i, t) in tempos.enumerated() {
            if i == 0 { map.append((t.tick, 0, t.usPerQuarter)); continue }
            let prev = map[map.count - 1]
            let sec = prev.sec + Double(t.tick - prev.tick) * Double(prev.us) / 1e6 / Double(ticksPerQuarter)
            map.append((t.tick, sec, t.usPerQuarter))
        }
        func seconds(_ tick: Int) -> Double {
            if smpte { return Double(tick) / smpteTicksPerSecond }
            var seg = map[0]
            for m in map where m.tick <= tick { seg = m }
            return seg.sec + Double(tick - seg.tick) * Double(seg.us) / 1e6 / Double(ticksPerQuarter)
        }

        // le tracce formato 0 contengono tutti i canali: si separano per canale
        var tracks: [MidiTrack] = []
        for (name, notes) in rawTracks where !notes.isEmpty {
            let channels = Dictionary(grouping: notes, by: \.ch)
            for (ch, ns) in channels.sorted(by: { $0.key < $1.key }) {
                let tn = ns.map { TargetNote(midi: $0.key, start: seconds($0.on), end: seconds($0.off)) }
                    .sorted { ($0.start, -$0.midi) < ($1.start, -$1.midi) }
                let label = name.isEmpty ? "Traccia \(tracks.count + 1)" : name
                tracks.append(MidiTrack(index: tracks.count, name: channels.count > 1 ? "\(label) · canale \(ch + 1)" : label,
                                        channel: ch, notes: tn))
            }
        }
        guard !tracks.isEmpty else { throw MidiError.noNotes }
        let bpm = smpte ? nil : tempos.first.map { 60_000_000 / Double($0.usPerQuarter) }
        return MidiSong(tracks: tracks, bpm: bpm, beatsPerBar: beatsPerBar)
    }

    /// Riduce una traccia a una linea monofonica: negli accordi tiene la nota più alta,
    /// una nota che inizia mentre la precedente suona la tronca.
    public static func monophonic(_ notes: [TargetNote]) -> [TargetNote] {
        let sorted = notes.sorted { ($0.start, -$0.midi) < ($1.start, -$1.midi) }
        var out: [TargetNote] = []
        for n in sorted {
            if var last = out.last, n.start < last.end - 0.01 {
                if n.start - last.start < 0.03 { continue }        // stesso attacco: resta la nota più alta
                last.end = n.start
                out[out.count - 1] = last
            }
            out.append(n)
        }
        return out.filter { $0.end - $0.start >= 0.04 }
    }
}

// MARK: - Melodia da una traccia audio (guida cantata o strumento solista)

public enum MelodyExtractor {
    /// Note stabili trovate in una sequenza di pitch: si apre una nota nuova quando la voce
    /// si sposta di oltre `jump` semitoni per almeno 3 fotogrammi (il vibrato non spezza la nota).
    public static func segments(_ samples: [PitchSample], minDuration: Double = 0.08, jump: Double = 0.7,
                                maxGap: Double = 0.06) -> [TargetNote] {
        let s = samples.sorted { $0.t < $1.t }
        var out: [TargetNote] = []
        var cur: [PitchSample] = []
        var pending: [PitchSample] = []
        func median(_ v: [Double]) -> Double { let x = v.sorted(); return x[x.count / 2] }
        func close() {
            guard let a = cur.first, let z = cur.last, z.t - a.t + 0.0107 >= minDuration else { cur = []; return }
            let m = Int(median(cur.map(\.midi)).rounded())
            if var last = out.last, last.midi == m, a.t - last.end < 0.05 {
                last.end = z.t + 0.0107; out[out.count - 1] = last
            } else {
                out.append(TargetNote(midi: m, start: a.t, end: z.t + 0.0107))
            }
            cur = []
        }
        var med = 0.0
        for x in s {
            if let last = (pending.last ?? cur.last), x.t - last.t > maxGap {
                cur += pending; pending = []; close()
            }
            if cur.isEmpty { cur = [x]; med = x.midi; continue }
            if abs(x.midi - med) > jump {
                pending.append(x)
                if pending.count >= 3 {
                    close()
                    cur = pending; pending = []
                    med = median(cur.map(\.midi))
                }
            } else {
                cur += pending; pending = []
                cur.append(x)
                if cur.count % 4 == 0 { med = median(cur.suffix(60).map(\.midi)) }
            }
        }
        cur += pending
        close()
        return out
    }

    /// Melodia di riferimento da un file audio già analizzato in fotogrammi di pitch.
    public static func melody(from samples: [PitchSample]) -> [TargetNote] {
        segments(ProfileAnalyzer.clean(samples, minConfidence: 0.75, minRun: 0.07), minDuration: 0.1)
    }
}

// MARK: - Tonalità (profili di Krumhansl–Kessler sulla melodia)

public struct MusicalKey: Hashable, Codable {
    public var tonic: Int          // classe di altezza 0…11 (0 = Do)
    public var minor: Bool
    public var confidence: Double
    public var name: String { "\(Music.namesIT[tonic]) \(minor ? "minore" : "maggiore")" }
    public var shortName: String { "\(Music.namesEN[tonic])\(minor ? "m" : "")" }
    public init(tonic: Int, minor: Bool, confidence: Double) { self.tonic = tonic; self.minor = minor; self.confidence = confidence }
}

public enum KeyDetector {
    static let major: [Double] = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
    static let minorP: [Double] = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]

    public static func detect(_ notes: [TargetNote]) -> MusicalKey? {
        var hist = [Double](repeating: 0, count: 12)
        for n in notes { hist[Music.pitchClass(n.midi)] += min(2, n.end - n.start) }
        guard hist.reduce(0, +) > 0, notes.count >= 8 else { return nil }
        func corr(_ a: [Double], _ b: [Double]) -> Double {
            let ma = a.reduce(0, +) / 12, mb = b.reduce(0, +) / 12
            var num = 0.0, da = 0.0, db = 0.0
            for i in 0..<12 { num += (a[i] - ma) * (b[i] - mb); da += pow(a[i] - ma, 2); db += pow(b[i] - mb, 2) }
            return da > 0 && db > 0 ? num / sqrt(da * db) : 0
        }
        var results: [(Int, Bool, Double)] = []
        for t in 0..<12 {
            let rot = (0..<12).map { hist[($0 + t) % 12] }
            results.append((t, false, corr(rot, major)))
            results.append((t, true, corr(rot, minorP)))
        }
        results.sort { $0.2 > $1.2 }
        let best = results[0], second = results[1]
        return MusicalKey(tonic: best.0, minor: best.1, confidence: max(0, min(1, best.2 - second.2 + best.2 * 0.5)))
    }
}

// MARK: - Tempo (BPM) da una base audio

public struct TempoEstimate: Hashable, Codable {
    public var bpm: Double
    /// Istante (s) del primo movimento.
    public var firstBeat: Double
    /// 0…1: quanto è netta la pulsazione.
    public var confidence: Double
    public init(bpm: Double, firstBeat: Double, confidence: Double) { self.bpm = bpm; self.firstBeat = firstBeat; self.confidence = confidence }
    public var rounded: Double { abs(bpm - bpm.rounded()) < 0.2 ? bpm.rounded() : (bpm * 10).rounded() / 10 }
}

public enum TempoDetector {
    /// Inviluppo degli attacchi (flusso spettrale logaritmico), circa 100 valori al secondo.
    public static func onsetEnvelope(_ x: [Float], sampleRate: Double) -> (env: [Float], frameRate: Double) {
        let n = 1024, half = 512
        let log2n = vDSP_Length(10)
        let hop = max(64, Int((sampleRate / 100).rounded()))
        guard x.count > n, let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return ([], 0) }
        defer { vDSP_destroy_fftsetup(setup) }
        var window = [Float](repeating: 0, count: n)
        vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
        var frame = [Float](repeating: 0, count: n)
        var real = [Float](repeating: 0, count: half), imag = [Float](repeating: 0, count: half)
        var mags = [Float](repeating: 0, count: half)
        var prev = [Float](repeating: 0, count: half)
        var env: [Float] = []
        env.reserveCapacity(x.count / hop + 1)
        var pos = 0
        while pos + n <= x.count {
            x.withUnsafeBufferPointer { xp in
                vDSP_vmul(xp.baseAddress! + pos, 1, window, 1, &frame, 1, vDSP_Length(n))
            }
            real.withUnsafeMutableBufferPointer { rp in
                imag.withUnsafeMutableBufferPointer { ip in
                    var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                    frame.withUnsafeBytes { fb in
                        vDSP_ctoz(fb.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half))
                    }
                    vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                    vDSP_zvabs(&split, 1, &mags, 1, vDSP_Length(half))
                }
            }
            var flux: Float = 0
            for k in 1..<half {
                let v = log1pf(20 * mags[k])
                let d = v - prev[k]
                if d > 0 { flux += d }
                prev[k] = v
            }
            env.append(pos == 0 ? 0 : flux)
            pos += hop
        }
        // toglie l'andamento lento (media mobile su ~0,5 s) e tiene solo gli aumenti
        let fr = sampleRate / Double(hop)
        let w = max(3, Int(fr * 0.5))
        var out = [Float](repeating: 0, count: env.count)
        var acc: Float = 0
        for i in 0..<env.count {
            acc += env[i]
            if i >= w { acc -= env[i - w] }
            let mean = acc / Float(min(i + 1, w))
            out[i] = max(0, env[i] - mean)
        }
        // centra il tempo del fotogramma a metà finestra
        return (out, fr)
    }

    public static func estimate(_ x: [Float], sampleRate: Double, minBPM: Double = 60, maxBPM: Double = 200) -> TempoEstimate? {
        let (env, fr) = onsetEnvelope(x, sampleRate: sampleRate)
        guard var est = estimate(envelope: env, frameRate: fr, minBPM: minBPM, maxBPM: maxBPM) else { return nil }
        est.firstBeat += 512 / sampleRate      // metà finestra FFT
        return est
    }

    public static func estimate(envelope env: [Float], frameRate fr: Double, minBPM: Double = 60, maxBPM: Double = 200) -> TempoEstimate? {
        guard env.count > Int(fr * 4) else { return nil }
        let e = env.map(Double.init)
        let N = e.count
        func ac(_ lag: Double) -> Double {
            let l0 = Int(lag), f = lag - Double(l0)
            guard l0 + 1 < N else { return 0 }
            var s0 = 0.0, s1 = 0.0
            for i in 0..<(N - l0 - 1) { s0 += e[i] * e[i + l0]; s1 += e[i] * e[i + l0 + 1] }
            return ((1 - f) * s0 + f * s1) / Double(N - l0)
        }
        var cache: [Int: Double] = [:]
        func acq(_ lag: Double) -> Double {            // a passi di 0,25 fotogrammi, con memoria
            let k = Int((lag * 4).rounded())
            if let v = cache[k] { return v }
            let v = ac(Double(k) / 4); cache[k] = v; return v
        }
        // punteggio: autocorrelazione al periodo e al doppio periodo, pesata verso i tempi più comuni
        var best: (bpm: Double, s: Double)?
        var scores: [Double] = []
        var b = minBPM
        while b <= maxBPM {
            let L = 60 * fr / b
            let prior = exp(-0.5 * pow(log2(b / 115), 2) / 0.9)
            let s = (acq(L) + 0.5 * acq(2 * L)) * prior
            scores.append(s)
            if best == nil || s > best!.s { best = (b, s) }
            b += 1
        }
        guard let coarse = best, coarse.s > 0 else { return nil }

        // affinamento: il periodo (e la fase) che allinea meglio gli attacchi su tutto il brano
        func sample(_ t: Double) -> Double {
            let i = Int(t), f = t - Double(i)
            guard i >= 0, i + 1 < N else { return 0 }
            return e[i] * (1 - f) + e[i + 1] * f
        }
        var bestP = 60 * fr / coarse.bpm, bestPhase = 0.0, bestSum = -1.0
        var bpm = coarse.bpm - 1.5
        while bpm <= coarse.bpm + 1.5 {
            let P = 60 * fr / bpm
            var phase = 0.0
            while phase < P {
                var sum = 0.0
                var t = phase
                var k = 0
                while t < Double(N - 1) { sum += max(sample(t - 0.5), sample(t), sample(t + 0.5)); t += P; k += 1 }
                sum /= Double(max(1, k))
                if sum > bestSum { bestSum = sum; bestP = P; bestPhase = phase }
                phase += 1
            }
            bpm += 0.05
        }
        let sorted = scores.sorted()
        let med = sorted[sorted.count / 2]
        let conf = max(0, min(1, (coarse.s - med) / max(coarse.s, 1e-9)))
        return TempoEstimate(bpm: 60 * fr / bestP, firstBeat: bestPhase / fr, confidence: conf)
    }
}

// MARK: - Tap tempo e metronomo

public struct TapTempo {
    public private(set) var taps: [Double] = []
    public init() {}
    /// Registra un tocco (secondi); restituisce i BPM quando ci sono almeno due tocchi ravvicinati.
    public mutating func tap(at t: Double) -> Double? {
        if let last = taps.last, t - last > 2 || t <= last { taps = [] }
        taps.append(t)
        if taps.count > 8 { taps.removeFirst() }
        guard taps.count >= 2 else { return nil }
        let iv = zip(taps.dropFirst(), taps).map { $0 - $1 }.sorted()
        return 60 / iv[iv.count / 2]
    }
    public mutating func reset() { taps = [] }
}

public struct MetronomeSettings: Hashable, Codable {
    public var bpm: Double
    public var beatsPerBar: Int
    /// Clic per movimento: 1 = solo i movimenti, 2 = ottavi, 3 = terzine, 4 = sedicesimi.
    public var subdivision: Int
    public var accent: Bool
    public init(bpm: Double = 90, beatsPerBar: Int = 4, subdivision: Int = 1, accent: Bool = true) {
        self.bpm = bpm; self.beatsPerBar = beatsPerBar; self.subdivision = subdivision; self.accent = accent
    }
}

public struct MetronomeClick: Hashable {
    public enum Level: Int { case accent, beat, sub }
    public var time: Double
    public var level: Level
    public var beat: Int        // 0-based nella battuta
    public var bar: Int
}

public enum Metronome {
    /// Clic da t = 0 fino a `to` (s). In 6/8 gli accenti sono sull'1 e (più leggero) sul 4.
    public static func clicks(_ s: MetronomeSettings, from: Double = 0, to: Double) -> [MetronomeClick] {
        let beat = 60 / max(20, s.bpm)
        let sub = max(1, s.subdivision)
        let step = beat / Double(sub)
        var out: [MetronomeClick] = []
        var i = max(0, Int((from / step).rounded(.up)))
        while Double(i) * step < to {
            let beatIndex = i / sub
            let inBar = beatIndex % max(1, s.beatsPerBar)
            let level: MetronomeClick.Level
            if i % sub != 0 { level = .sub }
            else if s.accent && inBar == 0 { level = .accent }
            else if s.beatsPerBar == 6 && inBar != 3 { level = .sub }
            else { level = .beat }
            out.append(MetronomeClick(time: Double(i) * step, level: level, beat: inBar, bar: beatIndex / max(1, s.beatsPerBar)))
            i += 1
        }
        return out
    }
}

// MARK: - Valutazione di un brano cantato

public struct SongNoteResult: Hashable, Codable {
    public var midi: Int
    public var start: Double
    public var end: Double
    /// Quota del tempo della nota cantata intonata (0…1).
    public var inTune: Double
    /// Scarto mediano (cent, ripiegato sull'ottava).
    public var cents: Double?
    /// Quota della nota in cui c'è voce.
    public var voiced: Double
    /// Attacco rispetto alla base (s): + ritardo, − anticipo. nil = attacco non riconoscibile.
    public var onset: Double?

    public enum Grade: String { case good, ok, bad, missed }
    public var grade: Grade {
        if voiced < 0.3 { return .missed }
        return inTune >= 0.7 ? .good : inTune >= 0.4 ? .ok : .bad
    }
}

public struct SongPhrase: Hashable, Codable, Identifiable {
    public var index: Int
    public var first: Int
    public var count: Int
    public var start: Double
    public var end: Double
    public var score: Int
    public var id: Int { index }
    public init(index: Int, first: Int, count: Int, start: Double, end: Double, score: Int) {
        self.index = index; self.first = first; self.count = count; self.start = start; self.end = end; self.score = score
    }
}

public struct SongReport: Hashable, Codable {
    public var notes: [SongNoteResult]
    public var phrases: [SongPhrase]
    /// Ritardo della voce compensato per l'intonazione (s).
    public var lag: Double
    public var score: Int
    public var pitchScore: Int
    public var timingScore: Int?
    public var meanCents: Double?
    public var meanAbsCents: Double?
    /// Scarto medio degli attacchi (ms): + in ritardo, − in anticipo.
    public var meanOnsetMs: Double?
    public var onTimePercent: Int?
    public var early: Int
    public var late: Int
    public var missed: Int
    public var tips: [String]
}

public enum SongScorer {
    /// Una nota conta "in tempo" entro ±90 ms.
    public static let onTimeWindow = 0.09

    /// Frasi: si va a capo dopo una pausa di almeno 0,45 s, o dopo 14 note alla prima pausa breve.
    public static func phrases(_ notes: [TargetNote]) -> [(first: Int, count: Int)] {
        guard !notes.isEmpty else { return [] }
        var out: [(Int, Int)] = []
        var first = 0
        for i in 1..<notes.count {
            let gap = notes[i].start - notes[i - 1].end
            let n = i - first
            if gap >= 0.45 || (n >= 14 && gap >= 0.12) || n >= 24 {
                out.append((first, n)); first = i
            }
        }
        out.append((first, notes.count - first))
        return out
    }

    /// `samples.t` e `reference` sono nello stesso riferimento (0 = inizio del brano).
    /// `timingLatency`: ritardo fisso noto della catena audio; se manca si usa quello stimato dall'intonazione
    /// (che però assorbe anche un ritardo costante di chi canta).
    public static func score(reference: [TargetNote], samples: [PitchSample], tolerance: Double = 35,
                             window: ClosedRange<Double>? = nil, timingLatency: Double? = nil) -> SongReport {
        let ref = reference.filter { n in window.map { n.start >= $0.lowerBound - 0.01 && n.end <= $0.upperBound + 0.3 } ?? true }
        let s = samples.sorted { $0.t < $1.t }
        let ts = s.map(\.t)
        func lowerBound(_ t: Double) -> Int {
            var lo = 0, hi = ts.count
            while lo < hi { let m = (lo + hi) / 2; if ts[m] < t { lo = m + 1 } else { hi = m } }
            return lo
        }
        func core(_ n: TargetNote, _ lag: Double) -> (Double, Double) {
            let len = n.end - n.start
            return (n.start + lag + min(len * 0.2, 0.08), n.end + lag - min(len * 0.1, 0.05))
        }
        func goodFrames(_ lag: Double) -> Int {
            var g = 0
            for n in ref {
                let (a, b) = core(n, lag)
                var i = lowerBound(a)
                while i < s.count && s[i].t < b {
                    if abs(ExerciseScorer.foldedCents(s[i].midi, target: n.midi)) <= tolerance { g += 1 }
                    i += 1
                }
            }
            return g
        }
        var lag = 0.0, bestG = -1
        var l = -0.1
        while l <= 0.4 + 1e-9 {
            let g = goodFrames(l)
            if g > bestG { bestG = g; lag = l }
            l += 0.01
        }

        var results: [SongNoteResult] = ref.map { n in
            let (a, b) = core(n, lag)
            let expected = max(1, (b - a) / 0.0107)
            var devs: [Double] = []
            var i = lowerBound(a)
            while i < s.count && s[i].t < b { devs.append(ExerciseScorer.foldedCents(s[i].midi, target: n.midi)); i += 1 }
            let good = devs.filter { abs($0) <= tolerance }.count
            devs.sort()
            return SongNoteResult(midi: n.midi, start: n.start, end: n.end,
                                  inTune: min(1, Double(good) / expected),
                                  cents: devs.isEmpty ? nil : devs[devs.count / 2],
                                  voiced: min(1, Double(devs.count) / expected), onset: nil)
        }

        // attacchi: le note cantate vengono allineate a quelle del brano (programmazione dinamica,
        // con note saltate o in più), poi si misura lo scarto d'inizio
        let latency = timingLatency ?? lag
        let sung = MelodyExtractor.segments(ProfileAnalyzer.clean(s, minConfidence: 0.7, minRun: 0.06), minDuration: 0.07)
        let n = ref.count, m = sung.count
        if n > 0 && m > 0 {
            let skipRef = 1.0, skipSung = 0.6
            var dp = [[Double]](repeating: [Double](repeating: .infinity, count: m + 1), count: n + 1)
            var move = [[UInt8]](repeating: [UInt8](repeating: 0, count: m + 1), count: n + 1)
            dp[0][0] = 0
            for i in 0...n {
                for j in 0...m {
                    if i == 0 && j == 0 { continue }
                    var bestC = Double.infinity, mv: UInt8 = 0
                    if i > 0 && j > 0 {
                        let r = ref[i - 1], q = sung[j - 1]
                        let pc = min(1, abs(ExerciseScorer.foldedCents(Double(q.midi), target: r.midi)) / 150)
                        let tc = min(1.5, abs(q.start - (r.start + latency)) / 0.25)
                        let c = dp[i - 1][j - 1] + pc + tc
                        if c < bestC { bestC = c; mv = 1 }
                    }
                    if i > 0, dp[i - 1][j] + skipRef < bestC { bestC = dp[i - 1][j] + skipRef; mv = 2 }
                    if j > 0, dp[i][j - 1] + skipSung < bestC { bestC = dp[i][j - 1] + skipSung; mv = 3 }
                    dp[i][j] = bestC; move[i][j] = mv
                }
            }
            var i = n, j = m
            while i > 0 || j > 0 {
                switch move[i][j] {
                case 1:
                    let r = ref[i - 1], q = sung[j - 1]
                    let off = q.start - (r.start + latency)
                    if abs(off) < 0.3, abs(ExerciseScorer.foldedCents(Double(q.midi), target: r.midi)) < 150,
                       results[i - 1].voiced >= 0.3 {
                        results[i - 1].onset = off
                    }
                    i -= 1; j -= 1
                case 2: i -= 1
                default: j -= 1
                }
            }
        }

        // riepilogo
        let sungNotes = results.filter { $0.voiced >= 0.3 }
        let pitch = results.isEmpty ? 0 : Int((results.map(\.inTune).reduce(0, +) / Double(results.count) * 100).rounded())
        let cents = sungNotes.compactMap(\.cents)
        let onsets = results.compactMap(\.onset)
        let onTime = onsets.filter { abs($0) <= onTimeWindow }.count
        let timing: Int? = onsets.count >= 3 ? Int((Double(onTime) / Double(onsets.count) * 100).rounded()) : nil
        let total = timing.map { Int((0.75 * Double(pitch) + 0.25 * Double($0)).rounded()) } ?? pitch

        let groups = phrases(ref)
        let phr: [SongPhrase] = groups.enumerated().map { k, g in
            let rs = results[g.first..<(g.first + g.count)]
            return SongPhrase(index: k, first: g.first, count: g.count, start: rs.first!.start, end: rs.last!.end,
                              score: Int((rs.map(\.inTune).reduce(0, +) / Double(rs.count) * 100).rounded()))
        }
        var report = SongReport(
            notes: results, phrases: phr, lag: lag, score: total, pitchScore: pitch, timingScore: timing,
            meanCents: cents.isEmpty ? nil : cents.reduce(0, +) / Double(cents.count),
            meanAbsCents: cents.isEmpty ? nil : cents.map { abs($0) }.reduce(0, +) / Double(cents.count),
            meanOnsetMs: onsets.count >= 3 ? onsets.reduce(0, +) / Double(onsets.count) * 1000 : nil,
            onTimePercent: timing,
            early: onsets.filter { $0 < -onTimeWindow }.count,
            late: onsets.filter { $0 > onTimeWindow }.count,
            missed: results.count - sungNotes.count, tips: [])
        report.tips = tips(report)
        return report
    }

    /// Consigli in base agli errori più evidenti (al massimo quattro).
    public static func tips(_ r: SongReport) -> [String] {
        var out: [String] = []
        let sung = r.notes.filter { $0.voiced >= 0.3 && $0.cents != nil }
        guard !r.notes.isEmpty else { return out }
        if Double(r.missed) / Double(r.notes.count) > 0.2 {
            out.append("Hai lasciato fuori \(r.missed) note su \(r.notes.count): prova la frase più debole da sola, anche a bocca chiusa, prima di cantarla con il testo.")
        }
        if sung.count >= 8 {
            let mids = sung.map(\.midi).sorted()
            let hiCut = mids[Int(Double(mids.count) * 0.75)]
            let high = sung.filter { $0.midi >= hiCut && $0.midi > mids.first! }.compactMap(\.cents)
            let rest = sung.filter { $0.midi < hiCut }.compactMap(\.cents)
            let mh = high.isEmpty ? 0 : high.reduce(0, +) / Double(high.count)
            let mr = rest.isEmpty ? 0 : rest.reduce(0, +) / Double(rest.count)
            if high.count >= 3 && mh < -15 && mh < mr - 8 {
                out.append("Sulle note più alte (da \(Music.name(hiCut)) in su) cali in media di \(Int(-mh)) cent: appoggiale sul fiato e pensale un po' più in alto, senza spingere.")
            } else if let m = r.meanCents, m < -12 {
                out.append("In generale tendi a calare (\(Int(m)) cent di media): ascolta bene la base e tieni il suono \"avanti\".")
            } else if let m = r.meanCents, m > 12 {
                out.append("In generale tendi a crescere (+\(Int(m)) cent di media): spesso succede quando si spinge troppo, prova con meno volume.")
            }
        }
        if let ms = r.meanOnsetMs {
            if ms > 70 { out.append("Entri spesso in ritardo (in media \(Int(ms)) ms): prendi fiato un attimo prima e attacca sul movimento.") }
            else if ms < -70 { out.append("Tendi ad anticipare gli attacchi (in media \(Int(-ms)) ms): ascolta il rullante o il clic e aspetta il movimento.") }
        }
        if let worst = r.phrases.filter({ $0.count >= 3 }).min(by: { $0.score < $1.score }), worst.score < 60, r.phrases.count > 1 {
            out.append("La frase \(worst.index + 1) è la più difficile (\(worst.score)%): ripetila da sola, anche più lenta.")
        }
        if out.isEmpty && r.score >= 80 {
            out.append("Ottima esecuzione: prova a curare dinamica ed espressione, l'intonazione c'è.")
        }
        return Array(out.prefix(4))
    }
}

// MARK: - Il brano sta nella tua voce?

public struct RangeFit: Hashable {
    public var low: Int
    public var high: Int
    /// Quota del tempo cantato fuori dall'estensione sicura (sotto / sopra).
    public var below: Double
    public var above: Double
    /// Trasporto consigliato in semitoni (0 = va bene così).
    public var suggestedShift: Int
    public var shiftedBelow: Double
    public var shiftedAbove: Double
}

public enum RangeAdvisor {
    static func outside(_ notes: [TargetNote], _ shift: Int, _ r: SafeRange) -> (Double, Double) {
        var below = 0.0, above = 0.0, total = 0.0
        for n in notes {
            let d = n.end - n.start, m = n.midi + shift
            total += d
            if m < r.low { below += d } else if m > r.high { above += d }
        }
        return total > 0 ? (below / total, above / total) : (0, 0)
    }

    public static func fit(_ notes: [TargetNote], range: SafeRange) -> RangeFit? {
        guard let lo = notes.map(\.midi).min(), let hi = notes.map(\.midi).max() else { return nil }
        let (b0, a0) = outside(notes, 0, range)
        let total = notes.reduce(0) { $0 + $1.end - $1.start }
        let mean = notes.reduce(0) { $0 + Double($1.midi) * ($1.end - $1.start) } / max(total, 1e-9)
        var best = (shift: 0, cost: Double.infinity, b: b0, a: a0)
        for sh in -14...14 {
            let (b, a) = outside(notes, sh, range)
            // fuori estensione pesa tanto; poi vicinanza della media alla zona comoda (un po' sopra); poi trasporto piccolo
            let cost = (b + a) * 10 + abs(mean + Double(sh) - Double(range.comfort + 2)) * 0.02 + Double(abs(sh)) * 0.015
            if cost < best.cost { best = (sh, cost, b, a) }
        }
        // se così com'è va già bene, non si consiglia nulla
        if b0 + a0 < 0.02 && best.b + best.a >= b0 + a0 - 0.005 { best = (0, 0, b0, a0) }
        return RangeFit(low: lo, high: hi, below: b0, above: a0, suggestedShift: best.shift,
                        shiftedBelow: best.b, shiftedAbove: best.a)
    }
}
