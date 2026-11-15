import Foundation
import QuartzCore
import VoiceCore

/// Guida un esercizio (o la routine): conteggio, guida al pianoforte, canto, valutazione per ripetizione.
///
/// Senza cuffie si fa "domanda e risposta": prima suona la guida (e il microfono viene ignorato,
/// perché sentirebbe il pianoforte), poi canti tu. Con le cuffie la guida suona insieme alla voce.
@MainActor
final class WarmupSession: ObservableObject {
    enum Phase: Equatable { case idle, countIn(Int), listen, sing, summary }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var item: RoutineItem?
    @Published private(set) var routine: [RoutineItem] = []
    @Published private(set) var routineIndex = 0
    @Published private(set) var roots: [Int] = []
    @Published private(set) var repIndex = 0
    @Published private(set) var targets: [TargetNote] = []
    @Published private(set) var repScores: [RepScore] = []
    /// Campioni della ripetizione in corso (t = secondi dall'inizio del canto).
    @Published private(set) var sung: [PitchSample] = []
    /// Tempo dall'inizio della fase in corso (per la barra che scorre).
    @Published private(set) var clock: Double = 0
    @Published private(set) var currentMidi: Double?
    @Published private(set) var lastRecord: WarmupRecord?
    @Published private(set) var range = SafeRange.fallback(.unspecified)

    @Published var headphones: Bool = UserDefaults.standard.bool(forKey: "warmupHeadphones") {
        didSet { UserDefaults.standard.set(headphones, forKey: "warmupHeadphones") }
    }
    @Published var tempo: Double = (UserDefaults.standard.object(forKey: "warmupTempo") as? Double) ?? 1.0 {
        didSet { UserDefaults.standard.set(tempo, forKey: "warmupTempo") }
    }
    @Published var guideVolume: Double = (UserDefaults.standard.object(forKey: "warmupVolume") as? Double) ?? 0.8 {
        didSet { player.volume = Float(guideVolume); UserDefaults.standard.set(guideVolume, forKey: "warmupVolume") }
    }

    var onRecord: ((WarmupRecord) -> Void)?
    var demo = false

    private let player = GuidePlayer()
    private var timer: Timer?
    private var phaseStart: CFTimeInterval = 0
    private var singStart: CFTimeInterval = 0
    private var frameOffset: Double?
    private var lastFrameTime: Double?

    var exercise: Exercise? { item?.exercise }
    var running: Bool { phase != .idle && phase != .summary }
    var repDuration: Double { targets.last?.end ?? 0 }
    var inRoutine: Bool { routine.count > 1 }
    var hasNext: Bool { routineIndex + 1 < routine.count }

    init() { player.volume = Float(guideVolume) }

    // MARK: Comandi

    func startRoutine(_ items: [RoutineItem], range: SafeRange) {
        routine = items
        routineIndex = 0
        start(items[0], range: range)
    }

    func startSingle(_ ex: Exercise, range: SafeRange) {
        routine = [RoutineItem(exercise: ex)]
        routineIndex = 0
        start(routine[0], range: range)
    }

    func next() {
        guard hasNext else { stop(); return }
        routineIndex += 1
        start(routine[routineIndex], range: range)
    }

    func repeatExercise() {
        guard let item else { return }
        start(item, range: range)
    }

    func stop() {
        player.cancel()
        timer?.invalidate(); timer = nil
        phase = .idle
        item = nil
        sung = []
    }

    /// Interrompe la ripetizione e passa alla prossima (o al riepilogo).
    func skipRep() {
        guard running else { return }
        player.cancel()
        advance(scored: false)
    }

    private func start(_ it: RoutineItem, range r: SafeRange) {
        player.cancel()
        range = r
        item = it
        roots = Routine.roots(it, range: r)
        repIndex = 0
        repScores = []
        lastRecord = nil
        startRep(countIn: true)
        if timer == nil {
            let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    private func startRep(countIn: Bool) {
        guard let ex = exercise, repIndex < roots.count else { return }
        targets = ex.targets(root: roots[repIndex], tempo: tempo)
        sung = []
        let beat = 60 / (ex.bpm * tempo)
        if countIn {
            if !demo { for i in 0..<4 { player.click(accent: i == 0, delay: Double(i) * beat) } }
            setPhase(.countIn(4))
        } else {
            beginMain()
        }
    }

    private func beginMain() {
        if headphones {
            if !demo { player.play(targets, delay: 0) }
            beginSing()
        } else {
            if !demo { player.play(targets, delay: 0) }
            setPhase(.listen)
        }
    }

    private func beginSing() {
        sung = []
        setPhase(.sing)
        singStart = phaseStart
    }

    private func setPhase(_ p: Phase) {
        phase = p
        phaseStart = CACurrentMediaTime()
        clock = 0
    }

    private func tick() {
        guard let ex = exercise else { return }
        clock = CACurrentMediaTime() - phaseStart
        let beat = 60 / (ex.bpm * tempo)
        switch phase {
        case .countIn:
            let left = 4 - Int(clock / beat)
            if left <= 0 { beginMain() } else if phase != .countIn(left) { phase = .countIn(left) }
        case .listen:
            if clock >= repDuration + 0.35 {
                if !demo { player.click(accent: true, delay: 0) }
                beginSing()
            }
        case .sing:
            if demo {
                if clock < repDuration { synthesize() }   // la demo resta ferma sulla ripetizione
            } else if clock >= repDuration + 0.5 {
                advance(scored: true)
            }
        default: break
        }
    }

    private func advance(scored: Bool) {
        guard let ex = exercise else { return }
        if scored, repIndex < roots.count {
            repScores.append(ExerciseScorer.score(targets: targets, samples: sung, tolerance: ex.toleranceCents, root: roots[repIndex]))
        }
        repIndex += 1
        if repIndex < roots.count {
            startRep(countIn: false)
        } else {
            finish()
        }
    }

    private func finish() {
        guard let ex = exercise else { return }
        player.cancel()
        let avg = repScores.isEmpty ? 0 : repScores.map(\.score).reduce(0, +) / repScores.count
        let rec = WarmupRecord(date: Date(), exerciseID: ex.id, exerciseName: ex.name, score: avg, reps: repScores)
        lastRecord = rec
        if !repScores.isEmpty { onRecord?(rec) }
        setPhase(.summary)
    }

    // MARK: Audio

    func audioRestarted() {
        frameOffset = nil
        lastFrameTime = nil
    }

    func handle(_ f: PitchFrame) {
        guard !demo else { return }
        let wall = CACurrentMediaTime()
        if let lt = lastFrameTime, f.time < lt { frameOffset = nil }
        lastFrameTime = f.time
        // offset tra il tempo dei campioni e l'orologio di sistema: il minimo osservato ha la latenza più bassa
        let off = wall - f.time
        frameOffset = min(frameOffset ?? off, off)
        currentMidi = f.midi
        guard phase == .sing, let m = f.midi else { return }
        let t = f.time + frameOffset! - singStart
        if t > -0.3 && t < repDuration + 0.6 {
            sung.append(PitchSample(t: t, midi: m, confidence: f.confidence))
        }
    }

    /// Modalità demo: una voce sintetica che segue la guida con un po' di ritardo
    /// (e cala un po' sulle note più alte, per mostrare i colori).
    private func synthesize() {
        let t = clock
        let lagged = t - 0.16
        guard let n = targets.first(where: { lagged >= $0.start && lagged < $0.end }) else { currentMidi = nil; return }
        let top = targets.map(\.midi).max() ?? n.midi
        let flat = n.midi == top ? -0.32 : 0.04
        let glide = min(1, (lagged - n.start) / 0.08)
        let prev = targets.last(where: { $0.end <= n.start })?.midi ?? n.midi
        let m = Double(prev) + (Double(n.midi) - Double(prev)) * glide + flat + 0.06 * sin(t * 33)
        currentMidi = m
        sung.append(PitchSample(t: t, midi: m, confidence: 0.95))
    }

    // MARK: Demo

    func showDemoSummary(range r: SafeRange) {
        range = r
        demo = true
        let ex = ExerciseLibrary.fiveNote
        item = RoutineItem(exercise: ex)
        routine = Routine.today(insights: [], range: r)
        routineIndex = 3
        roots = ExercisePlanner.roots(for: ex, range: r)
        repScores = roots.enumerated().map { i, root in
            RepScore(root: root, notes: ex.targets(root: root).map { t in
                let high = t.midi == root + ex.maxOffset
                let inTune = high ? max(0.35, 0.8 - Double(i) * 0.09) : 0.92 - Double(i % 3) * 0.04
                return NoteScore(midi: t.midi, inTune: inTune, cents: high ? -18 - Double(i) * 4 : 3, voiced: 1)
            }, lag: 0.17)
        }
        let avg = repScores.map(\.score).reduce(0, +) / repScores.count
        lastRecord = WarmupRecord(date: Date(), exerciseID: ex.id, exerciseName: ex.name, score: avg, reps: repScores)
        phase = .summary
    }

    func startDemoRun(range r: SafeRange) {
        demo = true
        startRoutine(Routine.today(insights: [], range: r), range: r)
        routineIndex = 3
        start(routine[3], range: r)
        repIndex = 1
        startRep(countIn: false)
        phaseStart -= repDuration + 0.4   // salta l'ascolto: si vede subito la fase di canto
        beginSing()
        phaseStart -= repDuration * 0.7
        singStart = phaseStart
        // riempie la parte già "cantata"
        let end = repDuration * 0.7
        var t = 0.0
        while t < end {
            clock = t; synthesize(); t += 0.0107
        }
    }
}
