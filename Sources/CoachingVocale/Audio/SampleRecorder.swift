import AVFoundation
import Foundation

/// Raccoglie i campioni grezzi del canale scelto mentre si canta (per riascoltarsi e per la taratura).
/// Gli indici sono quelli del rilevatore di nota: il campione i cade all'istante i / sampleRate dei PitchFrame.
final class SampleRecorder: @unchecked Sendable {
    struct Take { let samples: [Float]; let firstIndex: Int; let sampleRate: Double }

    private let lock = NSLock()
    private var armed = false
    private var buf: [Float] = []
    private var first: Int?
    private var limit = 0
    private var rate: Double = 48000

    /// Inizia a registrare (al massimo `maxSeconds`).
    func arm(maxSeconds: Double) {
        lock.lock(); defer { lock.unlock() }
        armed = true; buf = []; first = nil
        limit = Int(max(1, maxSeconds) * rate)
        buf.reserveCapacity(min(limit, Int(rate * 120)))
    }

    func disarm() { lock.lock(); armed = false; buf = []; first = nil; lock.unlock() }

    /// Chiamata dalla coda audio con un blocco di campioni che inizia all'indice `start`.
    func feed(_ x: [Float], start: Int, sampleRate: Double) {
        lock.lock(); defer { lock.unlock() }
        if sampleRate != rate { rate = sampleRate }
        guard armed else { return }
        if let f = first {
            let expected = f + buf.count
            if start < expected { buf = []; first = start }              // il motore è ripartito: si ricomincia
            else if start > expected { buf.append(contentsOf: repeatElement(0, count: min(start - expected, limit))) }
        } else { first = start }
        let room = limit - buf.count
        if room > 0 { buf.append(contentsOf: x.prefix(room)) }
    }

    /// Ferma e restituisce quanto registrato.
    func take() -> Take? {
        lock.lock(); defer { lock.unlock() }
        armed = false
        guard let f = first, !buf.isEmpty else { return nil }
        let t = Take(samples: buf, firstIndex: f, sampleRate: rate)
        buf = []; first = nil
        return t
    }
}

/// Scrive la voce in AAC (m4a), portando il picco a -1 dBFS (guadagno massimo 16×).
enum VoiceFileWriter {
    static func write(_ x: [Float], sampleRate: Double, to url: URL) throws {
        var peak: Float = 0
        for v in x { peak = max(peak, abs(v)) }
        let gain = peak > 0 ? min(16, 0.89 / peak) : 1
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate,
                                       AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96000]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let fmt = file.processingFormat
        let chunk = 32768
        var i = 0
        while i < x.count {
            let n = min(chunk, x.count - i)
            guard let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(n)) else { break }
            b.frameLength = AVAudioFrameCount(n)
            let d = b.floatChannelData![0]
            for k in 0..<n { d[k] = x[i + k] * gain }
            try file.write(from: b)
            i += n
        }
    }
}
