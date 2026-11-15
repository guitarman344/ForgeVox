import AVFoundation
import VoiceCore

/// Pianoforte guida e clic del conteggio, con il banco General MIDI incluso in macOS
/// (nessun suono di terze parti da distribuire).
final class GuidePlayer {
    private let engine = AVAudioEngine()
    private let piano = AVAudioUnitSampler()
    private let perc = AVAudioUnitSampler()
    private let queue = DispatchQueue(label: "voxforge.guide", qos: .userInteractive)
    private var token = 0
    private var sounding: Set<UInt8> = []
    private static let bank = URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")

    init() {
        engine.attach(piano)
        engine.attach(perc)
        engine.connect(piano, to: engine.mainMixerNode, format: nil)
        engine.connect(perc, to: engine.mainMixerNode, format: nil)
        if FileManager.default.fileExists(atPath: Self.bank.path) {
            try? piano.loadSoundBankInstrument(at: Self.bank, program: 0,
                                               bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB), bankLSB: UInt8(kAUSampler_DefaultBankLSB))
            try? perc.loadSoundBankInstrument(at: Self.bank, program: 0,
                                              bankMSB: UInt8(kAUSampler_DefaultPercussionBankMSB), bankLSB: UInt8(kAUSampler_DefaultBankLSB))
        }
    }

    var volume: Float {
        get { engine.mainMixerNode.outputVolume }
        set { engine.mainMixerNode.outputVolume = newValue }
    }

    private func ensureRunning() {
        if !engine.isRunning { engine.prepare(); try? engine.start() }
    }

    /// Ferma tutto ciò che è programmato o sta suonando.
    func cancel() {
        queue.sync {
            token += 1
            for n in sounding { piano.stopNote(n, onChannel: 0) }
            sounding.removeAll()
        }
    }

    /// Suona le note (tempi relativi) a partire da `delay` secondi da adesso.
    func play(_ notes: [TargetNote], delay: Double, velocity: UInt8 = 92) {
        ensureRunning()
        let start = DispatchTime.now() + delay
        queue.sync {
            let tk = token
            for n in notes {
                let key = UInt8(clamping: n.midi)
                queue.asyncAfter(deadline: start + n.start) { [weak self] in
                    guard let self, tk == self.token else { return }
                    self.piano.startNote(key, withVelocity: velocity, onChannel: 0)
                    self.sounding.insert(key)
                }
                queue.asyncAfter(deadline: start + max(n.start + 0.05, n.end - 0.03)) { [weak self] in
                    guard let self, tk == self.token else { return }
                    self.piano.stopNote(key, onChannel: 0)
                    self.sounding.remove(key)
                }
            }
        }
    }

    /// Clic del conteggio (wood block GM: 76 acuto, 77 grave).
    func click(accent: Bool, delay: Double) {
        ensureRunning()
        queue.sync {
            let tk = token
            queue.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, tk == self.token else { return }
                let key: UInt8 = accent ? 76 : 77
                self.perc.startNote(key, withVelocity: accent ? 110 : 80, onChannel: 9)
                self.queue.asyncAfter(deadline: .now() + 0.12) { self.perc.stopNote(key, onChannel: 9) }
            }
        }
    }
}
