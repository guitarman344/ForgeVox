import AppKit
import Foundation
import VoiceCore

/// Modalità demo / istantanee per sviluppo, attivata da variabili d'ambiente:
///   FORGEVOX_DEMO=live|welcome|phase|result|history   (voce sintetica, nessun microfono)
///   FORGEVOX_SNAPSHOT=/percorso/file.png               (salva la finestra e chiude l'app)
enum DemoMode {
    static let env = ProcessInfo.processInfo.environment
    static var scenario: String? { env["FORGEVOX_DEMO"] }
    static var snapshotPath: String? { env["FORGEVOX_SNAPSHOT"] }
    static var isActive: Bool { scenario != nil }

    /// Risultato d'esempio (baritono) calcolato dall'analizzatore vero su dati sintetici.
    static func sampleResult() -> VoiceProfileResult {
        func glide(_ notes: [Double], step: Double) -> [PitchSample] {
            var out: [PitchSample] = []
            var t = 0.0
            for n in notes {
                for _ in 0..<Int(step / 0.0107) {
                    out.append(PitchSample(t: t, midi: n + 0.08 * sin(t * 34), confidence: 0.95)); t += 0.0107
                }
            }
            return out
        }
        var siren: [PitchSample] = []
        var t = 0.0
        while t < 6 {
            var m = t < 3 ? 45 + 29 * t / 3 : 74 - 29 * (t - 3) / 3
            if t < 3, m > 64, m < 67 { m = 67 }
            siren.append(PitchSample(t: t, midi: m, confidence: 0.95)); t += 0.0107
        }
        var r = ProfileAnalyzer.analyze(ProfileInput(
            comfortable: glide([53], step: 6),
            descent: glide([53, 50, 48, 45, 43], step: 0.8),
            ascent: glide([53, 57, 60, 64, 67], step: 0.8),
            siren: siren, selfReport: .male))
        r.date = Date().addingTimeInterval(-3600)
        return r
    }

    static func sampleHistory() -> [VoiceProfileResult] {
        let base = sampleResult()
        return (0..<4).map { i in
            var r = base
            r.id = UUID()
            r.date = Calendar.current.date(byAdding: .month, value: -(3 - i), to: Date())!
            r.lowestMidi = (base.lowestMidi ?? 43) + Double(3 - i) * 0.7
            r.highestMidi = (base.highestMidi ?? 67) - Double(3 - i) * 1.0
            r.highestTotalMidi = (base.highestTotalMidi ?? 73) - Double(3 - i) * 1.2
            r.stabilityScore = 70 + i * 7
            return r
        }
    }

    /// Riscaldamenti d'esempio degli ultimi giorni (acuti un po' calanti, per mostrare i consigli).
    static func sampleWarmups() -> [WarmupRecord] {
        let r = SafeRange(profile: sampleResult()) ?? .fallback(.male)
        let cal = Calendar.current
        return [0, 1, 2, 3, 5].flatMap { day -> [WarmupRecord] in
            [ExerciseLibrary.fiveNote, ExerciseLibrary.arpeggio].map { ex in
                let reps = ExercisePlanner.roots(for: ex, range: r).map { root in
                    RepScore(root: root, notes: ex.targets(root: root).map { t in
                        let high = t.midi > r.high - 4
                        return NoteScore(midi: t.midi, inTune: high ? 0.45 : 0.9, cents: high ? -24 : 4, voiced: 1)
                    }, lag: 0.16)
                }
                let avg = reps.map(\.score).reduce(0, +) / max(1, reps.count)
                return WarmupRecord(date: cal.date(byAdding: .day, value: -day, to: Date())!.addingTimeInterval(-600),
                                    exerciseID: ex.id, exerciseName: ex.name, score: avg, reps: reps)
            }
        }
    }

    /// Brani d'esempio con una melodia originale (nessun brano esistente): sei frasi in Sol maggiore a 96 BPM.
    static func sampleSongs() -> [Song] {
        let beat = 60.0 / 96
        let phrases: [[Int]] = [[0, 2, 4, 4, 2, 0, 2], [4, 5, 7, 7, 9, 7, 4], [7, 9, 11, 12, 11, 9, 7],
                                [4, 5, 7, 4, 2, 0, 0], [12, 11, 9, 7, 9, 11, 12], [7, 4, 5, 2, 4, 2, 0]]
        let durs: [Double] = [1, 1, 1, 1, 1, 1, 2]
        var melody: [TargetNote] = []
        var t = 2 * beat
        for p in phrases {
            for (k, d) in zip(p, durs) {
                melody.append(TargetNote(midi: 55 + k, start: t, end: t + d * beat - 0.04)); t += d * beat
            }
            t += 2 * beat
        }
        var a = Song(title: "Il mio inedito (demo)")
        a.created = Date().addingTimeInterval(-86400 * 5)
        a.backingFile = "base.m4a"; a.guideFile = "guida.mid"; a.guideKind = .midi
        a.midiTracks = ["Melodia", "Pianoforte · canale 2"]; a.midiTrack = "Melodia"
        a.melody = melody
        a.tempo = TempoEstimate(bpm: 96, firstBeat: 0, confidence: 0.8)
        a.key = KeyDetector.detect(melody)
        a.duration = t + 1
        var b = Song(title: "Esercizio di fraseggio")
        b.guideFile = "guida.wav"; b.guideKind = .audio; b.backingFile = "base.wav"
        b.melody = melody.map { TargetNote(midi: $0.midi + 2, start: $0.start * 1.2, end: $0.end * 1.2) }
        b.tempo = TempoEstimate(bpm: 80, firstBeat: 0, confidence: 0.6)
        b.key = KeyDetector.detect(b.melody)
        b.duration = a.duration * 1.2
        return [a, b]
    }

    /// Melodia sintetica per animare l'interfaccia senza microfono.
    static func demoMidi(at t: Double) -> Double? {
        let phrase = t.truncatingRemainder(dividingBy: 8)
        if phrase > 7.2 { return nil }                       // respiro
        let notes: [Double] = [53, 55, 57, 58, 60, 58, 57, 55, 53]
        let idx = min(notes.count - 1, Int(phrase / 0.8))
        let vibrato = 0.18 * sin(2 * .pi * 5.4 * t) * min(1, (phrase.truncatingRemainder(dividingBy: 0.8)) * 3)
        return notes[idx] + vibrato + 0.12   // leggermente crescente
    }

    /// Salva il contenuto della finestra principale in PNG (senza permessi di registrazione schermo).
    @MainActor
    static func snapshot(to path: String) {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
              let view = window.contentView?.superview ?? window.contentView else { return }
        let bounds = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        view.cacheDisplay(in: bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: path))
        }
    }
}
