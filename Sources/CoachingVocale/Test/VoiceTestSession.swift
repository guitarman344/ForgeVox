import Foundation
import VoiceCore

enum TestStep: Int, CaseIterable, Identifiable {
    case welcome, comfortable, descent, ascent, siren, result
    var id: Int { rawValue }

    static var phases: [TestStep] { [.comfortable, .descent, .ascent, .siren] }

    var title: String {
        switch self {
        case .welcome: return "Profilo vocale"
        case .comfortable: return "1 · Nota comoda"
        case .descent: return "2 · Discesa"
        case .ascent: return "3 · Salita"
        case .siren: return "4 · Sirena"
        case .result: return "Il tuo profilo"
        }
    }

    var shortTitle: String {
        switch self {
        case .comfortable: return "Nota comoda"
        case .descent: return "Discesa"
        case .ascent: return "Salita"
        case .siren: return "Sirena"
        default: return title
        }
    }

    var instructions: String {
        switch self {
        case .welcome:
            return "Il test dura circa due minuti ed è diviso in quattro fasi. Canta a volume medio, a circa 20–30 cm dal microfono."
        case .comfortable:
            return "Canta su \"a\" una nota che ti viene naturale, come se parlassi cantando. Tienila ferma, senza vibrato forzato, per circa 6 secondi."
        case .descent:
            return "Parti dalla nota comoda e scendi per gradi, come una scala, su \"a\". Tieni ogni nota almeno mezzo secondo. Fermati alla nota più bassa che riesci a tenere senza forzare: niente voce \"fritta\" o rauca."
        case .ascent:
            return "Dalla nota comoda sali per gradi in voce piena (non in falsetto), tenendo ogni nota mezzo secondo. Fermati appena senti che devi spingere, che la gola si stringe o che la voce si rompe."
        case .siren:
            return "Sirena su \"u\" oppure a bocca chiusa (\"ng\"): scivola senza fermarti dal grave all'acuto e torna giù, passando anche in falsetto o voce di testa. Fallo 2–3 volte, leggero."
        case .result:
            return ""
        }
    }

    /// Durata massima della registrazione (s); la fase si chiude da sola.
    var maxDuration: Double {
        switch self {
        case .comfortable: return 7
        case .descent, .ascent: return 30
        case .siren: return 18
        default: return 0
        }
    }

    var symbol: String {
        switch self {
        case .comfortable: return "dot.radiowaves.left.and.right"
        case .descent: return "arrow.down.right"
        case .ascent: return "arrow.up.right"
        case .siren: return "water.waves"
        case .welcome: return "music.mic"
        case .result: return "person.wave.2"
        }
    }
}

/// Guida le quattro fasi del test e produce il risultato.
@MainActor
final class VoiceTestSession: ObservableObject {
    @Published var step: TestStep = .welcome
    @Published var selfReport: VoiceSelfReport = .unspecified
    @Published private(set) var recording = false
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var voicedSeconds: Double = 0
    @Published private(set) var liveLow: Double?
    @Published private(set) var liveHigh: Double?
    @Published private(set) var result: VoiceProfileResult?
    @Published private(set) var completed: Set<TestStep> = []
    /// La registrazione della fase è stata interrotta (riavvio della scheda audio).
    @Published private(set) var interrupted = false

    private var data: [TestStep: [PitchSample]] = [:]
    private var phaseStart: Double?
    private var lastTime: Double?
    private var window: [Double] = []

    var onResult: ((VoiceProfileResult) -> Void)?

    func begin() {
        step = .comfortable
        result = nil
        data = [:]
        completed = []
        resetPhase()
    }

    /// L'audio è ripartito (tempo azzerato, magari un altro dispositivo): la fase in corso va ripetuta.
    func audioRestarted() {
        guard recording else { return }
        recording = false
        data[step] = []
        resetPhase()
        interrupted = true
    }

    func startRecording() {
        interrupted = false
        resetPhase()
        data[step] = []
        recording = true
    }

    func stopRecording() {
        guard recording else { return }
        recording = false
        completed.insert(step)
    }

    func redo() {
        recording = false
        completed.remove(step)
        data[step] = []
        resetPhase()
    }

    func next() {
        stopRecording()
        guard let idx = TestStep.phases.firstIndex(of: step) else { return }
        if idx + 1 < TestStep.phases.count {
            step = TestStep.phases[idx + 1]
            resetPhase()
        } else {
            finish()
        }
    }

    func previous() {
        recording = false
        guard let idx = TestStep.phases.firstIndex(of: step), idx > 0 else { step = .welcome; return }
        step = TestStep.phases[idx - 1]
        resetPhase()
    }

    func restart() {
        recording = false
        step = .welcome
        result = nil
        data = [:]
        completed = []
        resetPhase()
    }

    /// Mostra un risultato salvato.
    func show(_ r: VoiceProfileResult) {
        recording = false
        result = r
        step = .result
    }

    var phaseHasEnoughVoice: Bool { voicedSeconds >= (step == .comfortable ? 2 : 1.5) }

    private func resetPhase() {
        elapsed = 0
        voicedSeconds = 0
        liveLow = nil
        liveHigh = nil
        phaseStart = nil
        lastTime = nil
        window = []
    }

    func handle(_ f: PitchFrame) {
        guard recording else { return }
        if let last = lastTime, f.time < last { audioRestarted(); return }   // il tempo è ripartito da zero
        if phaseStart == nil { phaseStart = f.time }
        let dt = lastTime.map { max(0, f.time - $0) } ?? 0
        lastTime = f.time
        elapsed = f.time - (phaseStart ?? f.time)
        if let m = f.midi {
            data[step, default: []].append(PitchSample(t: elapsed, midi: m, confidence: f.confidence))
            voicedSeconds += dt
            // estremi "live": mediana mobile su ~0,3 s per evitare picchi
            window.append(m)
            if window.count > 28 { window.removeFirst() }
            if window.count >= 28 {
                let sorted = window.sorted()
                let spread = sorted[sorted.count * 9 / 10] - sorted[sorted.count / 10]
                if spread < 1.0 {
                    let med = sorted[sorted.count / 2]
                    liveLow = min(liveLow ?? med, med)
                    liveHigh = max(liveHigh ?? med, med)
                }
            }
        } else {
            window.removeAll()
        }
        if elapsed >= step.maxDuration { stopRecording() }
    }

    private func finish() {
        let input = ProfileInput(comfortable: data[.comfortable] ?? [],
                                 descent: data[.descent] ?? [],
                                 ascent: data[.ascent] ?? [],
                                 siren: data[.siren] ?? [],
                                 selfReport: selfReport)
        let r = ProfileAnalyzer.analyze(input)
        result = r
        step = .result
        onResult?(r)
    }
}
