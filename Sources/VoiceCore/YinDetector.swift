import Accelerate
import Foundation

public struct PitchEstimate {
    public let hz: Double
    /// 0…1 (1 = periodicità perfetta)
    public let confidence: Double
}

/// Rilevatore di frequenza fondamentale YIN (de Cheveigné & Kawahara, 2002),
/// con differenza calcolata tramite vDSP.
public final class YinDetector {
    public let sampleRate: Double
    public let windowSize: Int
    public var threshold: Float = 0.12

    private let tauMin: Int
    private let tauMax: Int
    private let integration: Int
    private var diff: [Float]
    private var cmnd: [Float]

    public init(sampleRate: Double, minHz: Double = 60, maxHz: Double = 2100) {
        self.sampleRate = sampleRate
        var size = 256
        while Double(size) < sampleRate / minHz * 2.4 { size *= 2 }
        windowSize = size
        tauMax = min(Int(sampleRate / minHz), size / 2)
        tauMin = max(2, Int(sampleRate / maxHz))
        integration = size - tauMax
        diff = [Float](repeating: 0, count: tauMax + 2)
        cmnd = [Float](repeating: 1, count: tauMax + 2)
    }

    /// `x` deve contenere almeno `windowSize` campioni.
    public func detect(_ x: UnsafePointer<Float>) -> PitchEstimate? {
        let w = vDSP_Length(integration)
        diff.withUnsafeMutableBufferPointer { d in
            d[0] = 0
            for tau in 1...tauMax {
                vDSP_distancesq(x, 1, x + tau, 1, d.baseAddress! + tau, w)
            }
        }
        // Differenza media normalizzata cumulativa
        cmnd[0] = 1
        var running: Float = 0
        for tau in 1...tauMax {
            running += diff[tau]
            cmnd[tau] = running > 0 ? diff[tau] * Float(tau) / running : 1
        }
        // Soglia assoluta: prima regione sotto soglia, e dentro di essa il minimo
        // (non il primo "gradino" verso il basso, che col rumore si ferma su un'increspatura).
        func minimumOfRegion(from start: Int, below limit: Float) -> Int {
            var best = start
            var t = start
            while t + 1 <= tauMax && cmnd[t + 1] <= limit {
                t += 1
                if cmnd[t] < cmnd[best] { best = t }
            }
            return best
        }
        var tauEst = -1
        var tau = tauMin
        while tau <= tauMax {
            if cmnd[tau] < threshold { tauEst = minimumOfRegion(from: tau, below: threshold); break }
            tau += 1
        }
        if tauEst < 0 {
            // Nessun minimo sotto soglia (voce soffiata/rumorosa): il minimo globale cade spesso
            // su 2T, 3T… (subarmoniche). Si prende la PRIMA regione vicina al minimo globale.
            var best: Float = .greatestFiniteMagnitude
            for t in tauMin...tauMax where cmnd[t] < best { best = cmnd[t] }
            if best > 0.35 { return nil }
            let limit = best + 0.05
            var t = tauMin
            while t <= tauMax {
                if cmnd[t] <= limit { tauEst = minimumOfRegion(from: t, below: limit); break }
                t += 1
            }
            if tauEst < 0 { return nil }
        }
        // Interpolazione parabolica
        var refined = Double(tauEst)
        if tauEst > 1 && tauEst < tauMax {
            let s0 = cmnd[tauEst - 1], s1 = cmnd[tauEst], s2 = cmnd[tauEst + 1]
            let denom = s0 + s2 - 2 * s1
            if abs(denom) > 1e-9 { refined += Double((s0 - s2) / (2 * denom)) }
        }
        guard refined > 0 else { return nil }
        return PitchEstimate(hz: sampleRate / refined, confidence: Double(max(0, 1 - cmnd[tauEst])))
    }
}

/// Un fotogramma di analisi (uno ogni `hop` campioni).
public struct PitchFrame {
    public var time: Double
    public var hz: Double?
    public var confidence: Double
    public var rmsDB: Float
    public var midi: Double? { hz.map(Music.midi(fromHz:)) }
    public init(time: Double, hz: Double?, confidence: Double, rmsDB: Float) {
        self.time = time; self.hz = hz; self.confidence = confidence; self.rmsDB = rmsDB
    }
}

/// Accumula l'audio in arrivo e produce fotogrammi di pitch a cadenza fissa.
public final class PitchTracker {
    public let sampleRate: Double
    public let hop: Int
    /// Sotto questa soglia RMS (dBFS) il fotogramma è considerato silenzio.
    public var gateDB: Float = -50
    /// Confidenza minima per considerare il fotogramma "intonato".
    public var minConfidence: Double = 0.75

    private let yin: YinDetector
    private var pending: [Float] = []
    private var hopsDone = 0

    public init(sampleRate: Double, hop: Int = 512) {
        self.sampleRate = sampleRate
        self.hop = hop
        yin = YinDetector(sampleRate: sampleRate)
        pending.reserveCapacity(yin.windowSize * 4)
    }

    public var windowSize: Int { yin.windowSize }

    public func process(_ samples: UnsafePointer<Float>, count: Int) -> [PitchFrame] {
        pending.append(contentsOf: UnsafeBufferPointer(start: samples, count: count))
        var out: [PitchFrame] = []
        let n = yin.windowSize
        while pending.count >= n {
            let frame: PitchFrame = pending.withUnsafeBufferPointer { buf in
                let p = buf.baseAddress!
                var rms: Float = 0
                vDSP_rmsqv(p, 1, &rms, vDSP_Length(n))
                let db = 20 * log10(max(rms, 1e-9))
                let t = (Double(hopsDone * hop) + Double(n) / 2) / sampleRate
                guard db >= gateDB, let est = yin.detect(p), est.confidence >= minConfidence else {
                    return PitchFrame(time: t, hz: nil, confidence: 0, rmsDB: db)
                }
                return PitchFrame(time: t, hz: est.hz, confidence: est.confidence, rmsDB: db)
            }
            out.append(frame)
            pending.removeFirst(hop)
            hopsDone += 1
        }
        return out
    }
}
