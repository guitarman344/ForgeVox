import AVFoundation
import VoiceCore

// Analizza un file audio (wav/aiff/m4a/mp3): `swift run -c release AnalyzeFile voce.wav [canale]`
// Stampa le note tenute trovate, estensione e statistiche: utile per tarare l'analisi su registrazioni vere.
let args = CommandLine.arguments
guard args.count >= 2 else { print("Uso: AnalyzeFile <file audio> [canale 1-based]"); exit(1) }
let url = URL(fileURLWithPath: args[1])
let channel = args.count >= 3 ? max(0, (Int(args[2]) ?? 1) - 1) : 0
do {
    let file = try AVAudioFile(forReading: url)
    let fmt = file.processingFormat
    let ch = min(channel, Int(fmt.channelCount) - 1)
    let tracker = PitchTracker(sampleRate: fmt.sampleRate)
    var samples: [PitchSample] = []
    let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 8192)!
    while file.framePosition < file.length {
        try file.read(into: buf)
        guard let data = buf.floatChannelData, buf.frameLength > 0 else { break }
        for f in tracker.process(data[ch], count: Int(buf.frameLength)) {
            if let m = f.midi { samples.append(PitchSample(t: f.time, midi: m, confidence: f.confidence)) }
        }
    }
    let dur = Double(file.length) / fmt.sampleRate
    if let (x, sr) = try? AudioMono.read(url), let t = TempoDetector.estimate(x, sampleRate: sr) {
        print(String(format: "Tempo: %.1f BPM (primo movimento %.2f s, pulsazione %.0f%%)", t.bpm, t.firstBeat, t.confidence * 100))
    }
    let mel = MelodyExtractor.melody(from: samples)
    if let k = KeyDetector.detect(mel) { print("Melodia: \(mel.count) note, tonalità probabile \(k.name)") }
    print(String(format: "File: %@ · %.1f s · %.0f Hz · canale %d", url.lastPathComponent, dur, fmt.sampleRate, ch + 1))
    let cleaned = ProfileAnalyzer.clean(samples)
    print(String(format: "Fotogrammi intonati: %d (%.1f s di voce)", samples.count, Double(samples.count) * Double(tracker.hop) / fmt.sampleRate))
    let segs = ProfileAnalyzer.sustainedSegments(cleaned)
    print("Note tenute (≥ 0,3 s):")
    for s in segs { print(String(format: "  %6.2f–%6.2f s  %@  %+.0f cent", s.start, s.end, Music.label(s.midi), Music.cents(s.midi))) }
    if let lo = segs.map(\.midi).min(), let hi = segs.map(\.midi).max() {
        print("Estensione note tenute: \(Music.label(lo)) – \(Music.label(hi)) (\(Int((hi - lo).rounded())) semitoni)")
    }
} catch {
    print("Errore: \(error.localizedDescription)"); exit(1)
}

enum AudioMono {
    static func read(_ url: URL) throws -> ([Float], Double) {
        let f = try AVAudioFile(forReading: url)
        let fmt = f.processingFormat
        let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(f.length))!
        try f.read(into: buf)
        let n = Int(buf.frameLength), ch = Int(fmt.channelCount)
        var out = [Float](repeating: 0, count: n)
        for c in 0..<ch { for i in 0..<n { out[i] += buf.floatChannelData![c][i] / Float(ch) } }
        return (out, fmt.sampleRate)
    }
}
