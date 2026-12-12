import AVFoundation
import Foundation
import QuartzCore
import VoiceCore

/// Legge un file audio in mono (media dei canali).
enum AudioFileLoader {
    static func mono(_ url: URL) throws -> (samples: [Float], sampleRate: Double) {
        let file = try AVAudioFile(forReading: url)
        let fmt = file.processingFormat
        let total = Int(file.length)
        var out = [Float](repeating: 0, count: total)
        let chunk: AVAudioFrameCount = 65536
        let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: chunk)!
        var pos = 0
        let chans = Int(fmt.channelCount)
        while file.framePosition < file.length {
            try file.read(into: buf)
            let n = Int(buf.frameLength)
            guard n > 0, let d = buf.floatChannelData else { break }
            for i in 0..<n where pos + i < total {
                var v: Float = 0
                for c in 0..<chans { v += d[c][i] }
                out[pos + i] = v / Float(chans)
            }
            pos += n
        }
        return (out, fmt.sampleRate)
    }

    static func duration(_ url: URL) -> Double? {
        guard let f = try? AVAudioFile(forReading: url) else { return nil }
        return Double(f.length) / f.processingFormat.sampleRate
    }
}

/// Riproduzione per il canto sui brani: base, guida (audio o pianoforte dalla melodia) e conteggio,
/// tutti sulla stessa linea temporale del motore audio.
final class SongPlayer {
    private let engine = AVAudioEngine()
    private let backingNode = AVAudioPlayerNode()
    private let guideNode = AVAudioPlayerNode()
    private let clickNode = AVAudioPlayerNode()
    private let voiceNode = AVAudioPlayerNode()
    // cambio di tonalità di base e guida audio (inserito solo se serve)
    private let backingPitch = AVAudioUnitTimePitch()
    private let guidePitch = AVAudioUnitTimePitch()
    /// Semitoni di trasporto: va impostato prima di `load`.
    var transpose: Int = 0
    /// Ritardo introdotto dal cambio di tonalità (s): clic, pianoforte e voce registrata vanno spostati di altrettanto.
    var pitchDelay: Double { transpose != 0 ? backingPitch.latency : 0 }
    private var voice: AVAudioFile?
    private let piano = AVAudioUnitSampler()
    private var backing: AVAudioFile?
    private var guide: AVAudioFile?
    private var clickFormat: AVAudioFormat
    private var clickBuffers: [MetronomeClick.Level: AVAudioPCMBuffer] = [:]
    private let queue = DispatchQueue(label: "forgevox.songguide", qos: .userInteractive)
    private var token = 0
    private var sounding: Set<UInt8> = []
    private static let bank = URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")

    init() {
        let sr = engine.outputNode.outputFormat(forBus: 0).sampleRate
        clickFormat = AVAudioFormat(standardFormatWithSampleRate: sr > 0 ? sr : 48000, channels: 1)!
        for n in [backingNode, guideNode, clickNode, voiceNode] { engine.attach(n) }
        engine.attach(piano)
        engine.attach(backingPitch); engine.attach(guidePitch)
        engine.connect(clickNode, to: engine.mainMixerNode, format: clickFormat)
        engine.connect(piano, to: engine.mainMixerNode, format: nil)
        for l in [MetronomeClick.Level.accent, .beat, .sub] { clickBuffers[l] = ClickSynth.buffer(l, format: clickFormat, gain: 0.8) }
        if FileManager.default.fileExists(atPath: Self.bank.path) {
            try? piano.loadSoundBankInstrument(at: Self.bank, program: 0,
                                               bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB), bankLSB: UInt8(kAUSampler_DefaultBankLSB))
        }
    }

    var backingVolume: Float { get { backingNode.volume } set { backingNode.volume = newValue } }
    var voiceVolume: Float { get { voiceNode.volume } set { voiceNode.volume = newValue } }
    var guideVolume: Float {
        get { guideNode.volume }
        set { guideNode.volume = newValue; piano.volume = newValue }
    }

    func load(backing b: URL?, guideAudio g: URL?) {
        stop()
        backing = b.flatMap { try? AVAudioFile(forReading: $0) }
        guide = g.flatMap { try? AVAudioFile(forReading: $0) }
        engine.disconnectNodeOutput(backingNode)
        engine.disconnectNodeOutput(guideNode)
        engine.disconnectNodeOutput(backingPitch)
        engine.disconnectNodeOutput(guidePitch)
        backingPitch.pitch = Float(transpose * 100); guidePitch.pitch = Float(transpose * 100)
        if let f = backing {
            if transpose != 0 {
                engine.connect(backingNode, to: backingPitch, format: f.processingFormat)
                engine.connect(backingPitch, to: engine.mainMixerNode, format: f.processingFormat)
            } else { engine.connect(backingNode, to: engine.mainMixerNode, format: f.processingFormat) }
        }
        if let f = guide {
            if transpose != 0 {
                engine.connect(guideNode, to: guidePitch, format: f.processingFormat)
                engine.connect(guidePitch, to: engine.mainMixerNode, format: f.processingFormat)
            } else { engine.connect(guideNode, to: engine.mainMixerNode, format: f.processingFormat) }
        }
    }

    /// Avvia la riproduzione. I clic del conteggio cadono sui movimenti del brano (`beats`, istanti in s)
    /// che precedono `from`; poi parte il brano da `from` fino a `to`.
    /// Restituisce l'istante (CACurrentMediaTime) che corrisponde a t = 0 del brano, latenza d'uscita compresa.
    func start(from: Double, to: Double, countIn: [Double], pianoMelody: [TargetNote]?, guideOffset: Double) -> CFTimeInterval {
        stop()
        if !engine.isRunning { engine.prepare(); try? engine.start() }
        let origin = min(from, countIn.first ?? from)          // t del brano a cui parte la linea del nodo
        let lead = 0.2
        let startHost = mach_absolute_time() + AVAudioTime.hostTime(forSeconds: lead)
        let at = AVAudioTime(hostTime: startHost)

        let csr = clickFormat.sampleRate
        let pd = pitchDelay                                   // i clic aspettano la base, che esce in ritardo dal cambio di tonalità
        for (i, t) in countIn.enumerated() {
            if let b = clickBuffers[i == 0 ? .accent : .beat] {
                clickNode.scheduleBuffer(b, at: AVAudioTime(sampleTime: AVAudioFramePosition((t - origin + pd) * csr), atRate: csr))
            }
        }
        if let f = backing {
            let sr = f.processingFormat.sampleRate
            let first = AVAudioFramePosition(max(0, from) * sr)
            let count = AVAudioFrameCount(max(0, min(Double(f.length), to * sr) - Double(first)))
            if count > 0 {
                backingNode.scheduleSegment(f, startingFrame: first, frameCount: count,
                                            at: AVAudioTime(sampleTime: AVAudioFramePosition((from - origin) * sr), atRate: sr))
            }
        }
        if let f = guide {
            // la guida audio è spostata di guideOffset rispetto alla base
            let sr = f.processingFormat.sampleRate
            let gFrom = from - guideOffset
            let first = AVAudioFramePosition(max(0, gFrom) * sr)
            let count = AVAudioFrameCount(max(0, min(Double(f.length), (to - guideOffset) * sr) - Double(first)))
            let delay = from - origin + max(0, -gFrom)
            if count > 0 {
                guideNode.scheduleSegment(f, startingFrame: first, frameCount: count,
                                          at: AVAudioTime(sampleTime: AVAudioFramePosition(delay * sr), atRate: sr))
            }
        }
        for n in [backingNode, guideNode, clickNode] where engine.outputConnectionPoints(for: n, outputBus: 0).count > 0 {
            n.play(at: at)
        }
        let latency = engine.outputNode.presentationLatency
        let zeroWall = AVAudioTime.seconds(forHostTime: startHost) - origin + latency + pd

        if let mel = pianoMelody { schedulePiano(mel, from: from, to: to, zeroWall: zeroWall, latency: latency) }
        return zeroWall
    }

    private func schedulePiano(_ mel: [TargetNote], from: Double, to: Double, zeroWall: CFTimeInterval, latency: Double) {
        let tk = queue.sync { token }
        let now = CACurrentMediaTime()
        for n in mel where n.end > from && n.start < to {
            let key = UInt8(clamping: n.midi)
            let on = zeroWall - latency + max(n.start, from) - now
            let off = zeroWall - latency + min(n.end, to) - 0.02 - now
            queue.asyncAfter(deadline: .now() + max(0, on)) { [weak self] in
                guard let self, tk == self.token else { return }
                self.piano.startNote(key, withVelocity: 80, onChannel: 0)
                self.sounding.insert(key)
            }
            queue.asyncAfter(deadline: .now() + max(0.02, off)) { [weak self] in
                guard let self, tk == self.token else { return }
                self.piano.stopNote(key, onChannel: 0)
                self.sounding.remove(key)
            }
        }
    }

    /// Riascolto di un tentativo: base (già caricata con `load`) più la voce registrata,
    /// che inizia all'istante `voiceStart` del brano. Restituisce l'istante di t = 0 come `start`.
    func startReview(from: Double, to: Double, voice url: URL, voiceStart: Double, pianoMelody: [TargetNote]?) -> CFTimeInterval {
        stop()
        voice = try? AVAudioFile(forReading: url)
        engine.disconnectNodeOutput(voiceNode)
        if let f = voice { engine.connect(voiceNode, to: engine.mainMixerNode, format: f.processingFormat) }
        if !engine.isRunning { engine.prepare(); try? engine.start() }
        let lead = 0.15
        let startHost = mach_absolute_time() + AVAudioTime.hostTime(forSeconds: lead)
        let at = AVAudioTime(hostTime: startHost)
        if let f = backing {
            let sr = f.processingFormat.sampleRate
            let first = AVAudioFramePosition(max(0, from) * sr)
            let count = AVAudioFrameCount(max(0, min(Double(f.length), to * sr) - Double(first)))
            if count > 0 { backingNode.scheduleSegment(f, startingFrame: first, frameCount: count, at: AVAudioTime(sampleTime: 0, atRate: sr)) }
        }
        if let f = voice {
            let sr = f.processingFormat.sampleRate
            let vFrom = from - voiceStart                       // posizione nel file della voce
            let first = AVAudioFramePosition(max(0, vFrom) * sr)
            let count = AVAudioFrameCount(max(0, min(Double(f.length), (to - voiceStart) * sr) - Double(first)))
            if count > 0 {
                voiceNode.scheduleSegment(f, startingFrame: first, frameCount: count,
                                          at: AVAudioTime(sampleTime: AVAudioFramePosition((max(0, -vFrom) + pitchDelay) * sr), atRate: sr))
            }
        }
        for n in [backingNode, voiceNode] where engine.outputConnectionPoints(for: n, outputBus: 0).count > 0 { n.play(at: at) }
        let latency = engine.outputNode.presentationLatency
        let zeroWall = AVAudioTime.seconds(forHostTime: startHost) - from + latency + pitchDelay
        if let mel = pianoMelody { schedulePiano(mel, from: from, to: to, zeroWall: zeroWall, latency: latency) }
        return zeroWall
    }

    func stop() {
        for n in [backingNode, guideNode, clickNode, voiceNode] { n.stop() }
        queue.sync {
            token += 1
            for k in sounding { piano.stopNote(k, onChannel: 0) }
            sounding.removeAll()
        }
    }
}
