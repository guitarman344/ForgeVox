import Foundation

/// Taratura del ritardo audio: si suonano dei clic e si misura quando arrivano al microfono
/// (dalle casse direttamente, oppure battendo le mani o dicendo "ta" a tempo in cuffia).
public enum LatencyCalibrator {
    public struct Result: Codable, Hashable {
        /// Ritardo mediano (s) fra il clic e l'attacco ricevuto.
        public let latency: Double
        /// Dispersione (deviazione assoluta mediana, s): quanto sono regolari gli attacchi.
        public let spread: Double
        public let matched: Int
        public let total: Int
        public init(latency: Double, spread: Double, matched: Int, total: Int) {
            self.latency = latency; self.spread = spread; self.matched = matched; self.total = total
        }
        /// Misura affidabile: abbastanza attacchi e regolari.
        public var reliable: Bool { matched >= max(5, total / 2) && spread <= 0.025 }
    }

    /// Attacchi (s dall'inizio di `x`): salite brusche di energia dopo un tratto più quieto.
    public static func onsets(_ x: [Float], sampleRate sr: Double, minGap: Double = 0.2) -> [Double] {
        let block = max(16, Int(sr * 0.001))                    // blocchi da 1 ms
        let nb = x.count / block
        guard nb > 50 else { return [] }
        var db = [Double](repeating: -120, count: nb)
        x.withUnsafeBufferPointer { p in
            for b in 0..<nb {
                var e: Float = 0
                for i in (b * block)..<((b + 1) * block) { e += p[i] * p[i] }
                db[b] = 10 * log10(max(Double(e) / Double(block), 1e-12))
            }
        }
        let sorted = db.sorted()
        let floor = sorted[nb / 5]
        let peak = sorted[nb - 1 - nb / 200]
        guard peak - floor > 15 else { return [] }                // nessun suono chiaro
        let thr = max(floor + 15, peak - 30, -60)
        let look = 30                                             // ms di "prima" più quieti
        var out: [Double] = []
        var last = -1e9
        var b = look
        while b < nb {
            if db[b] >= thr {
                var before = 0.0
                for k in (b - look)..<(b - 5) { before += db[k] }
                before /= Double(look - 5)
                let t = Double(b * block) / sr
                if before < thr - 8 && t - last >= minGap {
                    out.append(t)
                    last = t
                    b += max(1, Int(minGap * sr) / block)
                    continue
                }
            }
            b += 1
        }
        return out
    }

    /// Confronta gli istanti dei clic con gli attacchi ricevuti (stessa scala di tempo).
    /// Cerca ogni attacco fra 150 ms prima e 400 ms dopo il clic.
    public static func measure(clicks: [Double], onsets: [Double], search: ClosedRange<Double> = -0.15...0.4) -> Result? {
        guard !clicks.isEmpty else { return nil }
        func median(_ v: [Double]) -> Double { let s = v.sorted(); return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2 }
        // primo passaggio: il primo attacco nella finestra di ciascun clic
        var first: [Double] = []
        for c in clicks {
            if let o = onsets.first(where: { $0 - c >= search.lowerBound && $0 - c <= search.upperBound }) { first.append(o - c) }
        }
        guard first.count >= 3 else { return nil }
        let guess = median(first)
        // secondo passaggio: l'attacco più vicino alla stima, entro 80 ms
        var d: [Double] = []
        for c in clicks {
            let near = onsets.map { $0 - c - guess }.filter { abs($0) <= 0.08 }.min { abs($0) < abs($1) }
            if let n = near { d.append(n + guess) }
        }
        guard d.count >= 3 else { return nil }
        let m = median(d)
        let spread = median(d.map { abs($0 - m) })
        return Result(latency: m, spread: spread, matched: d.count, total: clicks.count)
    }
}
