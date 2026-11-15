import AVFoundation
import Foundation
import QuartzCore
import VoiceCore

/// Suoni del clic generati al volo (nessun campione da distribuire).
enum ClickSynth {
    static func buffer(_ level: MetronomeClick.Level, format: AVAudioFormat, gain: Float = 1) -> AVAudioPCMBuffer {
        let sr = format.sampleRate
        let (freq, amp, decay): (Double, Float, Double) = {
            switch level {
            case .accent: return (1760, 0.85, 0.028)
            case .beat: return (1320, 0.6, 0.022)
            case .sub: return (990, 0.3, 0.014)
            }
        }()
        let n = AVAudioFrameCount(sr * 0.09)
        let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n)!
        buf.frameLength = n
        for c in 0..<Int(format.channelCount) {
            let d = buf.floatChannelData![c]
            for i in 0..<Int(n) {
                let t = Double(i) / sr
                let env = exp(-t / decay) * min(1, t / 0.0008)
                let v = sin(2 * .pi * freq * t) + 0.35 * sin(2 * .pi * freq * 2.01 * t)
                d[i] = Float(env * v) * amp * gain
            }
        }
        return buf
    }
}

/// Metronomo con clic programmati al campione (non con timer): il tempo resta preciso anche
/// se l'interfaccia è impegnata. I BPM si possono cambiare mentre suona.
@MainActor
final class MetronomeEngine: ObservableObject {
    @Published var settings: MetronomeSettings {
        didSet {
            save()
            if running && (oldValue.beatsPerBar != settings.beatsPerBar || oldValue.subdivision != settings.subdivision) { restart() }
        }
    }
    @Published private(set) var running = false
    /// Movimento corrente (0-based) e istante dell'ultimo clic, per l'animazione.
    @Published private(set) var beat = 0
    @Published private(set) var lastClickAt: CFTimeInterval = 0
    @Published var volume: Double = (UserDefaults.standard.object(forKey: "metroVolume") as? Double) ?? 0.8 {
        didSet { engine.mainMixerNode.outputVolume = Float(volume); UserDefaults.standard.set(volume, forKey: "metroVolume") }
    }
    @Published private(set) var tapBPM: Double?
    var demo = false
    /// Solo per le istantanee: intensità fissa del lampo.
    private(set) var demoFlash: Double?

    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var buffers: [MetronomeClick.Level: AVAudioPCMBuffer] = [:]
    private var sr: Double = 48000
    private var timer: Timer?
    private var nextTime = 0.0          // s sulla linea del nodo
    private var index = 0                // clic (suddivisione) dall'avvio
    private var pending: [(time: Double, onBeat: Bool, beat: Int)] = []
    private var startWall: CFTimeInterval = 0
    private var tap = TapTempo()

    init() {
        if let d = UserDefaults.standard.data(forKey: "metroSettings"), let s = try? JSONDecoder().decode(MetronomeSettings.self, from: d) {
            settings = s
        } else {
            settings = MetronomeSettings()
        }
        let out = engine.outputNode.outputFormat(forBus: 0)
        sr = out.sampleRate > 0 ? out.sampleRate : 48000
        let fmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1)!
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: fmt)
        for l in [MetronomeClick.Level.accent, .beat, .sub] { buffers[l] = ClickSynth.buffer(l, format: fmt) }
        engine.mainMixerNode.outputVolume = Float(volume)
    }

    private func save() {
        if let d = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(d, forKey: "metroSettings") }
    }

    func toggle() { running ? stop() : start() }

    func start() {
        guard !running else { return }
        running = true
        index = 0
        nextTime = 0.08
        pending = []
        beat = 0
        if demo { startWall = CACurrentMediaTime(); startTimer(); return }
        do {
            if !engine.isRunning { engine.prepare(); try engine.start() }
        } catch { running = false; return }
        startWall = CACurrentMediaTime() + engine.outputNode.presentationLatency
        node.play()
        schedule()
        startTimer()
    }

    func stop() {
        running = false
        timer?.invalidate(); timer = nil
        if !demo { node.stop() }
        pending = []
    }

    private func restart() { stop(); start() }

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Posizione (s) sulla linea del nodo.
    private var position: Double {
        if demo { return CACurrentMediaTime() - startWall }
        guard let rt = node.lastRenderTime, let pt = node.playerTime(forNodeTime: rt) else { return 0 }
        return Double(pt.sampleTime) / pt.sampleRate - engine.outputNode.presentationLatency
    }

    private func schedule() {
        let horizon = position + 0.3
        while nextTime < horizon {
            let s = settings
            let sub = max(1, s.subdivision)
            let beatIndex = index / sub
            let inBar = beatIndex % max(1, s.beatsPerBar)
            let level: MetronomeClick.Level
            if index % sub != 0 { level = .sub }
            else if s.accent && inBar == 0 { level = .accent }
            else if s.beatsPerBar == 6 && inBar != 3 { level = .sub }
            else { level = .beat }
            if !demo, let b = buffers[level] {
                node.scheduleBuffer(b, at: AVAudioTime(sampleTime: AVAudioFramePosition(nextTime * sr), atRate: sr))
            }
            pending.append((nextTime, index % sub == 0, inBar))
            index += 1
            nextTime += 60 / max(20, s.bpm) / Double(sub)
        }
    }

    private func tick() {
        guard running else { return }
        schedule()
        let now = position
        while let first = pending.first, first.time <= now {
            pending.removeFirst()
            if first.onBeat { beat = first.beat; lastClickAt = CACurrentMediaTime() }
        }
    }

    // MARK: Tap tempo

    func tapNow() {
        if let b = tap.tap(at: CACurrentMediaTime()) {
            tapBPM = b
            settings.bpm = max(30, min(260, b.rounded()))
        }
    }

    func nudge(_ d: Double) { settings.bpm = max(30, min(260, (settings.bpm + d).rounded())) }

    /// Modalità demo: un movimento fermo da mostrare.
    func showDemo(bpm: Double) {
        demo = true
        settings.bpm = bpm
        beat = 1
        demoFlash = 0.45
        running = true
    }
}
