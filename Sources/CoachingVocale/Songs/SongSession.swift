import Foundation
import QuartzCore
import VoiceCore

/// Canto sopra la base: conteggio, registrazione dell'intonazione, valutazione e resoconto.
@MainActor
final class SongSession: ObservableObject {
    enum Phase: Equatable { case idle, countIn(Int), singing, analyzing, report }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var song: Song?
    /// Tempo del brano (s, riferimento della base).
    @Published private(set) var clock: Double = 0
    @Published private(set) var sung: [PitchSample] = []
    @Published private(set) var currentMidi: Double?
    @Published private(set) var attempt: SongAttempt?
    @Published private(set) var from: Double = 0
    @Published private(set) var to: Double = 0
    @Published private(set) var section: SongPhrase?

    @Published var guideOn: Bool = (UserDefaults.standard.object(forKey: "songGuideOn") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(guideOn, forKey: "songGuideOn"); applyVolumes() }
    }
    @Published var guideVolume: Double = (UserDefaults.standard.object(forKey: "songGuideVol") as? Double) ?? 0.5 {
        didSet { UserDefaults.standard.set(guideVolume, forKey: "songGuideVol"); applyVolumes() }
    }
    @Published var backingVolume: Double = (UserDefaults.standard.object(forKey: "songBackingVol") as? Double) ?? 0.9 {
        didSet { UserDefaults.standard.set(backingVolume, forKey: "songBackingVol"); applyVolumes() }
    }

    var onAttempt: ((SongAttempt, UUID) -> Void)?
    var demo = false

    private let player = SongPlayer()
    private var timer: Timer?
    private var zeroWall: CFTimeInterval = 0
    private var countIn: [Double] = []
    private var frameOffset: Double?
    private var lastFrameTime: Double?
    /// Frequenza dell'ingresso: serve a stimare il ritardo fisso dell'analisi (metà finestra di YIN).
    var inputSampleRate: Double = 48000
    var inputLatency: Double {
        let sr = max(8000, inputSampleRate)
        return Double(PitchTracker(sampleRate: sr).windowSize) / 2 / sr + 0.004
    }

    var running: Bool { if case .countIn = phase { return true }; return phase == .singing }
    var reference: [TargetNote] { song?.reference ?? [] }

    private func applyVolumes() {
        player.guideVolume = guideOn ? Float(guideVolume) : 0
        player.backingVolume = Float(backingVolume)
    }

    // MARK: Comandi

    /// Canta il brano intero (o solo una frase, con un secondo di respiro prima e dopo).
    func start(_ s: Song, phrase: SongPhrase? = nil, folder: URL) {
        stopPlayback()
        song = s
        section = phrase
        attempt = nil
        sung = []
        frameOffset = nil
        let ref = s.reference
        if let p = phrase {
            from = max(0, p.start - 1.2)
            to = min(max(s.duration, p.end + 1), p.end + 1)
        } else {
            from = 0
            to = max(s.duration, (ref.last?.end ?? 0) + 1)
        }
        // conteggio: 4 movimenti del brano prima dell'inizio (o 4 a 90 BPM se il tempo non si conosce)
        let beats = s.beatTimes(upTo: to + 1)
        if let firstAfter = beats.firstIndex(where: { $0 >= from - 0.02 }), firstAfter >= 4 {
            countIn = Array(beats[(firstAfter - 4)..<firstAfter])
        } else {
            let p = 60 / (s.bpm ?? 90)
            countIn = (1...4).reversed().map { from - Double($0) * p }
        }
        let backing = s.backingFile.map { folder.appendingPathComponent($0) }
        let guideAudio = s.guideKind == .audio ? s.guideFile.map { folder.appendingPathComponent($0) } : nil
        if !demo {
            player.load(backing: backing, guideAudio: guideAudio)
            applyVolumes()
            // con una guida MIDI suona il pianoforte; senza base il pianoforte fa anche da accompagnamento
            let piano = s.guideKind == .midi || (backing == nil) ? s.reference : nil
            zeroWall = player.start(from: from, to: to, countIn: countIn, pianoMelody: piano, guideOffset: s.guideOffset)
        } else {
            zeroWall = CACurrentMediaTime() - from
        }
        phase = .countIn(4)
        startTimer()
    }

    func retry() {
        guard let s = song else { return }
        start(s, phrase: section, folder: SongLibrary.root.appendingPathComponent(s.id.uuidString))
    }

    /// Ferma e valuta quanto cantato finora.
    func finishNow() {
        guard running else { return }
        to = min(to, max(from + 1, clock))
        finish()
    }

    /// Annulla senza salvare.
    func cancel() {
        stopPlayback()
        phase = .idle
        sung = []
    }

    func close() {
        stopPlayback()
        phase = .idle
        attempt = nil
    }

    func show(_ a: SongAttempt, of s: Song) {
        stopPlayback()
        song = s
        attempt = a
        from = a.windowStart ?? 0
        to = a.windowEnd ?? s.duration
        section = nil
        phase = .report
    }

    private func stopPlayback() {
        if !demo { player.stop() }
        timer?.invalidate(); timer = nil
    }

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        clock = CACurrentMediaTime() - zeroWall
        switch phase {
        case .countIn:
            let left = countIn.filter { $0 > clock - 0.02 }.count
            if clock >= from - 0.05 || left == 0 { phase = .singing }
            else if phase != .countIn(left) { phase = .countIn(left) }
        case .singing:
            if demo { synthesize(); return }
            if clock >= to + 0.4 { finish() }
        default: break
        }
    }

    private func finish() {
        stopPlayback()
        guard let s = song else { return }
        phase = .analyzing
        let samples = sung
        let window: ClosedRange<Double>? = section != nil || to < (s.reference.last?.end ?? 0) - 0.5 ? from...to : nil
        let ref = s.reference
        let latency = inputLatency
        Task.detached(priority: .userInitiated) {
            let r = SongScorer.score(reference: ref, samples: samples, window: window, timingLatency: latency)
            // traccia ridotta (circa 30 punti al secondo) per il grafico
            var trace: [PitchSample] = []
            var lastT = -1.0
            for x in samples where x.t - lastT >= 0.033 { trace.append(x); lastT = x.t }
            let a = SongAttempt(report: r, trace: trace, windowStart: window?.lowerBound, windowEnd: window?.upperBound)
            await MainActor.run {
                self.attempt = a
                self.phase = .report
                if !samples.isEmpty { self.onAttempt?(a, s.id) }
            }
        }
    }

    // MARK: Audio

    func audioRestarted() { frameOffset = nil; lastFrameTime = nil }

    func handle(_ f: PitchFrame) {
        guard !demo else { return }
        let wall = CACurrentMediaTime()
        if let lt = lastFrameTime, f.time < lt { frameOffset = nil }
        lastFrameTime = f.time
        let off = wall - f.time
        frameOffset = min(frameOffset ?? off, off)
        guard running else { return }
        currentMidi = f.midi
        guard let m = f.midi else { return }
        let t = f.time + frameOffset! - zeroWall
        if t >= from - 0.3 && t <= to + 0.5 { sung.append(PitchSample(t: t, midi: m, confidence: f.confidence)) }
    }

    // MARK: Demo

    /// Voce sintetica che segue la melodia, con qualche errore realistico.
    private func synthesize() {
        let ref = reference
        let top = ref.map(\.midi).max() ?? 0
        var t = (sung.last?.t ?? from) + 0.0107
        while t <= clock {
            if let hit = ref.enumerated().first(where: { t - 0.03 >= $0.element.start + (($0.offset % 5 == 3) ? 0.16 : 0) && t < $0.element.end - 0.05 }) {
                let i = hit.offset, n = hit.element
                let flat = n.midi >= top - 1 ? -0.3 : 0.03
                let wob = 0.15 * sin(2 * .pi * 5.2 * t)
                let m = Double(n.midi) + flat + wob + (i % 11 == 9 ? 0.45 : 0)
                sung.append(PitchSample(t: t, midi: m, confidence: 0.95))
                currentMidi = m
            }
            t += 0.0107
        }
    }

    func startDemoRun(_ s: Song, at t: Double) {
        demo = true
        song = s
        from = 0; to = s.duration
        zeroWall = CACurrentMediaTime() - t
        clock = t
        phase = .singing
        synthesize()
        startTimer()
    }

    func showDemoReport(_ s: Song) {
        demo = true
        song = s
        from = 0; to = s.duration
        zeroWall = CACurrentMediaTime() - (s.reference.last?.end ?? 0) - 1
        clock = (s.reference.last?.end ?? 0) + 1
        sung = []
        synthesize()
        let r = SongScorer.score(reference: s.reference, samples: sung, timingLatency: 0)
        var trace: [PitchSample] = []
        var lastT = -1.0
        for x in sung where x.t - lastT >= 0.033 { trace.append(x); lastT = x.t }
        attempt = SongAttempt(report: r, trace: trace)
        phase = .report
    }
}
