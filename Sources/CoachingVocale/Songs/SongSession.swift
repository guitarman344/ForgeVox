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

    // riascolto del tentativo (voce + base)
    @Published private(set) var reviewing = false
    /// Posizione del riascolto (s del brano), nil = non iniziato.
    @Published private(set) var playhead: Double?
    @Published var reviewVoiceVolume: Double = (UserDefaults.standard.object(forKey: "songRevVoice") as? Double) ?? 1 {
        didSet { UserDefaults.standard.set(reviewVoiceVolume, forKey: "songRevVoice"); player.voiceVolume = Float(reviewVoiceVolume) }
    }
    @Published var reviewBackingVolume: Double = (UserDefaults.standard.object(forKey: "songRevBacking") as? Double) ?? 0.6 {
        didSet {
            UserDefaults.standard.set(reviewBackingVolume, forKey: "songRevBacking")
            player.backingVolume = Float(reviewBackingVolume); player.guideVolume = Float(reviewBackingVolume)
        }
    }
    private var reviewEnd = 0.0

    // taratura della latenza
    enum CalState: Equatable { case idle, running(Int), done(LatencyCalibrator.Result?) }
    @Published private(set) var cal: CalState = .idle
    @Published var showCalibration = false
    /// Ritardo misurato con la taratura (s), nil = si usa la stima.
    @Published private(set) var calibratedLatency: Double? = UserDefaults.standard.object(forKey: "songLatency") as? Double
    private var calClicks: [Double] = []

    var onAttempt: ((SongAttempt, UUID) -> Void)?
    var demo = false
    /// Campioni grezzi del microfono (per salvare la voce e per la taratura).
    var recorder: SampleRecorder?
    private var folder: URL?

    private let player = SongPlayer()
    private var timer: Timer?
    private var zeroWall: CFTimeInterval = 0
    private var countIn: [Double] = []
    private var frameOffset: Double?
    private var lastFrameTime: Double?
    private var lastFrameWall: CFTimeInterval = 0
    /// Frequenza dell'ingresso: serve a stimare il ritardo fisso dell'analisi (metà finestra di YIN).
    var inputSampleRate: Double = 48000
    var inputLatency: Double {
        let sr = max(8000, inputSampleRate)
        return Double(PitchTracker(sampleRate: sr).windowSize) / 2 / sr + 0.004
    }
    /// Ritardo usato per il tempo e per allineare la voce: quello tarato, altrimenti la stima.
    var latency: Double { calibratedLatency ?? inputLatency }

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
        stopReview(); playhead = nil
        self.folder = folder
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
            recorder?.arm(maxSeconds: to - min(from, countIn.first ?? from) + 6)
            player.transpose = s.transpose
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
        recorder?.disarm()
        stopPlayback()
        phase = .idle
        sung = []
    }

    func close() {
        stopReview(); playhead = nil
        stopPlayback()
        phase = .idle
        attempt = nil
    }

    func show(_ a: SongAttempt, of s: Song) {
        stopReview(); playhead = nil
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
        if case .running(let n) = cal {
            let left = calClicks.filter { $0 > clock }.count
            if clock > (calClicks.last ?? 0) + 0.7 { finishCalibration() }
            else if left != n { cal = .running(left) }
            return
        }
        if reviewing {
            playhead = clock
            if clock >= reviewEnd { stopReview(); playhead = nil }
            return
        }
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
        let latency = self.latency
        let take = demo ? nil : recorder?.take()
        let off = frameOffset, zw = zeroWall, dir = folder, fromT = from, toT = to
        let id = UUID()
        Task.detached(priority: .userInitiated) {
            let r = SongScorer.score(reference: ref, samples: samples, window: window, timingLatency: latency)
            // voce registrata, già spostata della latenza così da cadere a tempo sulla base
            var voiceFile: String?, voiceStart: Double?
            if !samples.isEmpty, let tk = take, let off, let dir {
                let sr = tk.sampleRate
                let t0 = Double(tk.firstIndex) / sr + off - zw - latency
                let a = max(0, Int(((fromT - 0.3) - t0) * sr))
                let b = min(tk.samples.count, Int(((toT + 0.5) - t0) * sr))
                if b - a > Int(sr / 2) {
                    let name = "voce-\(id.uuidString.prefix(8)).m4a"
                    if (try? VoiceFileWriter.write(Array(tk.samples[a..<b]), sampleRate: sr, to: dir.appendingPathComponent(name))) != nil {
                        voiceFile = name
                        voiceStart = t0 + Double(a) / sr
                    }
                }
            }
            // traccia ridotta (circa 30 punti al secondo) per il grafico
            var trace: [PitchSample] = []
            var lastT = -1.0
            for x in samples where x.t - lastT >= 0.033 { trace.append(x); lastT = x.t }
            let a = SongAttempt(id: id, report: r, trace: trace, windowStart: window?.lowerBound, windowEnd: window?.upperBound,
                                voiceFile: voiceFile, voiceStart: voiceStart)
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
        lastFrameWall = wall
        let off = wall - f.time
        frameOffset = min(frameOffset ?? off, off)
        guard running else { return }
        currentMidi = f.midi
        guard let m = f.midi else { return }
        let t = f.time + frameOffset! - zeroWall
        if t >= from - 0.3 && t <= to + 0.5 { sung.append(PitchSample(t: t, midi: m, confidence: f.confidence)) }
    }

    // MARK: Riascolto

    var canReview: Bool { attempt?.voiceFile != nil && attempt?.voiceStart != nil }

    /// Tratto da riascoltare: la finestra cantata, o la melodia con un po' di margine.
    var reviewRange: ClosedRange<Double> {
        guard let s = song else { return 0...1 }
        if let w = attempt?.window { return w }
        let a = max(0, (s.reference.first?.start ?? 0) - 1)
        let b = max(a + 1, min(max(s.duration, (s.reference.last?.end ?? 0) + 1), (s.reference.last?.end ?? s.duration) + 2))
        return a...b
    }

    /// Riascolta la voce sulla base, da `t` (o dal punto in cui ci si era fermati).
    func playReview(from t: Double? = nil) {
        guard let s = song, let a = attempt, let vf = a.voiceFile, let vs = a.voiceStart, !running else { return }
        stopReview()
        let range = reviewRange
        var startT = t ?? playhead ?? range.lowerBound
        if startT >= range.upperBound - 0.3 || startT < range.lowerBound - 1 { startT = range.lowerBound }
        if demo { zeroWall = CACurrentMediaTime() - startT; reviewEnd = range.upperBound; reviewing = true; playhead = startT; startTimer(); return }
        let dir = SongLibrary.root.appendingPathComponent(s.id.uuidString)
        let backing = s.backingFile.map { dir.appendingPathComponent($0) }
        player.transpose = s.transpose
        player.load(backing: backing, guideAudio: nil)
        player.backingVolume = Float(reviewBackingVolume)
        player.guideVolume = Float(reviewBackingVolume)
        player.voiceVolume = Float(reviewVoiceVolume)
        // senza base: il pianoforte suona la melodia sotto la voce
        zeroWall = player.startReview(from: startT, to: range.upperBound, voice: dir.appendingPathComponent(vf), voiceStart: vs,
                                      pianoMelody: backing == nil ? s.reference : nil)
        reviewEnd = range.upperBound
        reviewing = true
        playhead = startT
        startTimer()
    }

    func stopReview() {
        guard reviewing else { return }
        reviewing = false
        if !demo { player.stop() }
        timer?.invalidate(); timer = nil
    }

    func toggleReview() { reviewing ? stopReview() : playReview() }

    // MARK: Taratura della latenza

    /// 12 clic a 100 BPM: il microfono li sente dalle casse (o si batte le mani a tempo in cuffia).
    func calibrate() {
        guard !running else { return }
        stopReview(); stopPlayback()
        let p = 0.6
        calClicks = (0..<12).map { 0.6 + Double($0) * p }
        if demo { cal = .done(LatencyCalibrator.Result(latency: 0.0312, spread: 0.0021, matched: 12, total: 12)); return }
        guard CACurrentMediaTime() - lastFrameWall < 0.5, let recorder else { cal = .done(nil); return }
        frameOffset = nil
        player.transpose = 0
        player.load(backing: nil, guideAudio: nil)
        recorder.arm(maxSeconds: 12)
        let last = calClicks.last!
        zeroWall = player.start(from: last + p, to: last + p, countIn: calClicks, pianoMelody: nil, guideOffset: 0)
        cal = .running(calClicks.count)
        startTimer()
    }

    private func finishCalibration() {
        timer?.invalidate(); timer = nil
        player.stop()
        guard let tk = recorder?.take(), let off = frameOffset else { cal = .done(nil); return }
        let t0 = Double(tk.firstIndex) / tk.sampleRate + off - zeroWall
        let clicks = calClicks
        Task.detached(priority: .userInitiated) {
            let on = LatencyCalibrator.onsets(tk.samples, sampleRate: tk.sampleRate).map { $0 + t0 }
            let r = LatencyCalibrator.measure(clicks: clicks, onsets: on).flatMap { $0.latency > -0.05 && $0.latency < 0.45 ? $0 : nil }
            await MainActor.run { self.cal = .done(r) }
        }
    }

    func cancelCalibration() {
        if case .running = cal { timer?.invalidate(); timer = nil; if !demo { player.stop() } }
        recorder?.disarm()
        cal = .idle
    }

    func acceptCalibration(_ r: LatencyCalibrator.Result) {
        calibratedLatency = max(0, r.latency)
        UserDefaults.standard.set(calibratedLatency, forKey: "songLatency")
        cal = .idle
        showCalibration = false
    }

    func resetCalibration() {
        calibratedLatency = nil
        UserDefaults.standard.removeObject(forKey: "songLatency")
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
        attempt = SongAttempt(report: r, trace: trace, voiceFile: "demo.m4a", voiceStart: 0)
        phase = .report
    }
}
