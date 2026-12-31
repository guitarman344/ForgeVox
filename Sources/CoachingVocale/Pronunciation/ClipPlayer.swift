import AVFoundation
import Foundation

/// Suona un pezzetto di audio, anche rallentato senza cambiare l'intonazione.
@MainActor
final class ClipPlayer {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let stretch = AVAudioUnitTimePitch()
    private var token = 0
    /// Solo per le prove automatiche.
    static var muted = false

    init() {
        engine.attach(node); engine.attach(stretch)
    }

    func play(_ buffer: AVAudioPCMBuffer, rate: Float, done: @escaping @MainActor () -> Void) throws {
        stop()
        let id = token
        engine.connect(node, to: stretch, format: buffer.format)
        engine.connect(stretch, to: engine.mainMixerNode, format: buffer.format)
        stretch.rate = rate
        engine.mainMixerNode.outputVolume = Self.muted ? 0 : 1
        try engine.start()
        node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.token == id else { return }   // fermato o sostituito
                self.stop(); done()
            }
        }
        node.play()
    }

    /// Suona un tratto lungo di un file senza caricarlo tutto in memoria.
    func play(file url: URL, from: Double, to: Double, rate: Float, done: @escaping @MainActor () -> Void) throws {
        stop()
        let id = token
        let f = try AVAudioFile(forReading: url)
        let sr = f.processingFormat.sampleRate
        let a = max(0, min(AVAudioFramePosition(from * sr), f.length)), b = max(a, min(AVAudioFramePosition(to * sr), f.length))
        guard b > a else { throw CocoaError(.fileReadUnknown) }
        engine.connect(node, to: stretch, format: f.processingFormat)
        engine.connect(stretch, to: engine.mainMixerNode, format: f.processingFormat)
        stretch.rate = rate
        engine.mainMixerNode.outputVolume = Self.muted ? 0 : 1
        try engine.start()
        node.scheduleSegment(f, startingFrame: a, frameCount: AVAudioFrameCount(b - a), at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.token == id else { return }
                self.stop(); done()
            }
        }
        node.play()
    }

    func setRate(_ r: Float) { stretch.rate = r }

    /// Secondi di file già suonati (nel tempo del file, qualunque sia la velocità).
    var played: Double? {
        guard node.isPlaying, let r = node.lastRenderTime, r.isSampleTimeValid, let t = node.playerTime(forNodeTime: r) else { return nil }
        return max(0, Double(t.sampleTime) / t.sampleRate)
    }

    func stop() {
        token += 1
        node.stop()
        if engine.isRunning { engine.stop() }
    }

    /// Tratto di un file (s), con dissolvenze brevi per non sentire scatti.
    static func clip(_ url: URL, from: Double, to: Double) throws -> AVAudioPCMBuffer {
        let f = try AVAudioFile(forReading: url)
        let sr = f.processingFormat.sampleRate
        let a = max(0, min(AVAudioFramePosition(from * sr), f.length)), b = max(a, min(AVAudioFramePosition(to * sr), f.length))
        guard b > a, let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(b - a)) else { throw CocoaError(.fileReadUnknown) }
        f.framePosition = a
        try f.read(into: buf, frameCount: AVAudioFrameCount(b - a))
        let n = Int(buf.frameLength), fade = min(n / 2, Int(sr * 0.02))
        if let ch = buf.floatChannelData, fade > 0 {
            for c in 0..<Int(buf.format.channelCount) {
                for i in 0..<fade {
                    let g = Float(i) / Float(fade)
                    ch[c][i] *= g; ch[c][n - 1 - i] *= g
                }
            }
        }
        return buf
    }
}
