import Foundation
import VoiceCore

// Test con segnali sintetici: rilevamento nota + analisi del profilo.
var failures = 0
func check(_ cond: Bool, _ msg: String) {
    print((cond ? "OK   " : "FAIL ") + msg)
    if !cond { failures += 1 }
}

let sr = 48000.0

/// Segnale "voce" sintetica: armoniche con decadimento, vibrato opzionale, rumore.
func synth(f0: (Double) -> Double, seconds: Double, harmonics: Int = 8, noise: Float = 0.01) -> [Float] {
    let n = Int(seconds * sr)
    var out = [Float](repeating: 0, count: n)
    var phase = 0.0
    var rng = SystemRandomNumberGenerator()
    for i in 0..<n {
        let t = Double(i) / sr
        phase += 2 * .pi * f0(t) / sr
        var v = 0.0
        for h in 1...harmonics { v += sin(Double(h) * phase) / Double(h) * (h == 2 ? 1.3 : 1) }
        out[i] = Float(v * 0.2) + Float.random(in: -noise...noise, using: &rng)
    }
    return out
}

func track(_ x: [Float]) -> [PitchFrame] {
    let tr = PitchTracker(sampleRate: sr)
    var frames: [PitchFrame] = []
    x.withUnsafeBufferPointer { p in
        var i = 0
        while i < x.count {
            let n = min(1024, x.count - i)
            frames += tr.process(p.baseAddress! + i, count: n)
            i += n
        }
    }
    return frames
}

// 1) Note fisse da E2 a C6
for midi in [40, 45, 52, 57, 64, 69, 76, 84] {
    let hz = Music.hz(fromMidi: Double(midi))
    let frames = track(synth(f0: { _ in hz }, seconds: 1.0)).compactMap(\.midi)
    let med = frames.sorted()[frames.count / 2]
    let cents = (med - Double(midi)) * 100
    check(frames.count > 50 && abs(cents) < 5, "Nota fissa \(Music.label(midi)) → \(String(format: "%.1f", cents)) cent, \(frames.count) fotogrammi")
}

// 2) Silenzio → nessuna nota
let silent = track([Float](repeating: 0, count: Int(sr))).compactMap(\.hz)
check(silent.isEmpty, "Silenzio: nessuna nota rilevata")

// 3) Profilo sintetico di un baritono
func samples(_ x: [Float], offset: Double = 0) -> [PitchSample] {
    track(x).compactMap { f in f.midi.map { PitchSample(t: f.time + offset, midi: $0, confidence: f.confidence) } }
}
func hzOf(_ m: Double) -> Double { Music.hz(fromMidi: m) }

// nota comoda F3 (53) con vibrato leggero ±15 cent
let comfortable = samples(synth(f0: { t in hzOf(53 + 0.15 * sin(2 * .pi * 5.5 * t)) }, seconds: 6))
// discesa per gradi: F3 D3 C3 A2 G2 (0.8 s ciascuna)
let descNotes: [Double] = [53, 50, 48, 45, 43]
let descent = samples(synth(f0: { t in hzOf(descNotes[min(descNotes.count - 1, Int(t / 0.8))]) }, seconds: 4))
// salita: F3 A3 C4 E4 G4
let ascNotes: [Double] = [53, 57, 60, 64, 67]
let ascent = samples(synth(f0: { t in hzOf(ascNotes[min(ascNotes.count - 1, Int(t / 0.8))]) }, seconds: 4))
// sirena: scivolato 45→74 in 3 s con salto brusco a E4 (64) → G4 (67), poi ritorno
let siren = samples(synth(f0: { t in
    if t < 3 {
        var m = 45 + (74 - 45) * (t / 3)
        if m > 64 && m < 67 { m = 67 }   // rottura: il glissato salta il tratto 64…67
        return hzOf(m)
    }
    return hzOf(74 - (74 - 45) * ((t - 3) / 3))
}, seconds: 6))

let result = ProfileAnalyzer.analyze(ProfileInput(comfortable: comfortable, descent: descent, ascent: ascent, siren: siren, selfReport: .unspecified))
func fmt(_ m: Double?) -> String { m.map { Music.label($0) + String(format: " [%.2f]", $0) } ?? "—" }
print("  grave \(fmt(result.lowestMidi))  acuto \(fmt(result.highestMidi))  totale \(fmt(result.highestTotalMidi))")
print("  comoda \(fmt(result.comfortMidi))  tessitura \(fmt(result.tessituraLow))–\(fmt(result.tessituraHigh))")
print("  passaggio \(fmt(result.passaggioMidi)) rilevato=\(result.passaggioDetected)  stabilità \(result.stabilityScore ?? -1) (±\(String(format: "%.1f", result.stabilityCents ?? -1)) cent, deriva \(String(format: "%.1f", result.driftCents ?? 0)))")
print("  classifica: " + result.ranking.prefix(3).map { "\($0.type.displayName) \(Int($0.probability * 100))%" }.joined(separator: ", "))
for n in result.notes { print("  nota: \(n)") }

check(abs((result.lowestMidi ?? 0) - 43) < 0.5, "Nota più grave = G2")
check(abs((result.highestMidi ?? 0) - 67) < 0.5, "Nota più acuta voce piena = G4")
check((result.highestTotalMidi ?? 0) > 72, "Acuto con falsetto > C5")
check(abs((result.comfortMidi ?? 0) - 53) < 0.5, "Nota comoda = F3")
check(result.passaggioDetected && abs((result.passaggioMidi ?? 0) - 65.5) < 1.5, "Passaggio rilevato attorno a E4–G4")
check((result.stabilityScore ?? 0) >= 70, "Stabilità buona con vibrato leggero")
check(result.top?.type == .baritono, "Classificazione probabile: baritono")

// 4) Stessa voce dichiarata femminile → solo tipi femminili
let rf = ProfileAnalyzer.analyze(ProfileInput(comfortable: comfortable, descent: descent, ascent: ascent, siren: siren, selfReport: .female))
check(rf.ranking.allSatisfy { !$0.type.isMale }, "Con 'voce femminile' la classifica contiene solo tipi femminili")

// 5) Soprano sintetico
let sComf = samples(synth(f0: { _ in hzOf(67) }, seconds: 5))
let sDesc = samples(synth(f0: { t in hzOf([67, 64, 62, 60, 58][min(4, Int(t / 0.8))]) }, seconds: 4))
let sAsc = samples(synth(f0: { t in hzOf([67, 71, 74, 77, 81][min(4, Int(t / 0.8))]) }, seconds: 4))
let sSir = samples(synth(f0: { t in hzOf(t < 3 ? 58 + 28 * t / 3 : 86 - 28 * (t - 3) / 3) }, seconds: 6))
let rs = ProfileAnalyzer.analyze(ProfileInput(comfortable: sComf, descent: sDesc, ascent: sAsc, siren: sSir, selfReport: .unspecified))
print("  soprano: " + rs.ranking.prefix(3).map { "\($0.type.displayName) \(Int($0.probability * 100))%" }.joined(separator: ", ") + "  passaggio rilevato=\(rs.passaggioDetected)")
check(rs.top?.type == .soprano, "Classificazione probabile: soprano")
check(!rs.passaggioDetected, "Sirena senza salti: passaggio non rilevato (si usa la stima tipica)")

// 6) Robustezza: rumore forte, vocal fry, salto d'ottava isolato
let noisy = track(synth(f0: { _ in hzOf(57) }, seconds: 1.5, noise: 0.08)).compactMap(\.midi)
let noisyMed = noisy.isEmpty ? 0 : noisy.sorted()[noisy.count / 2]
check(noisy.count > 60 && abs(noisyMed - 57) < 0.1, "A3 con rumore forte: \(noisy.count) fotogrammi, mediana \(String(format: "%.2f", noisyMed))")

// vocal fry: impulsi irregolari a ~35–55 Hz → non deve creare note tenute sotto la voce
var fry = [Float](repeating: 0, count: Int(sr * 1.5))
var pos = 0
while pos < fry.count {
    for k in 0..<min(200, fry.count - pos) { fry[pos + k] = Float(exp(-Double(k) / 30) * sin(Double(k) * 0.35)) * 0.4 }
    pos += Int(sr / Double.random(in: 35...55))
}
let fryPS = samples(fry)
let fryResult = ProfileAnalyzer.analyze(ProfileInput(comfortable: comfortable, descent: descent + fryPS.map { PitchSample(t: $0.t + 5, midi: $0.midi, confidence: $0.confidence) },
                                                     ascent: ascent, siren: siren, selfReport: .unspecified))
check(abs((fryResult.lowestMidi ?? 0) - 43) < 0.6, "Vocal fry in coda alla discesa non abbassa la nota più grave (\(fmt(fryResult.lowestMidi)))")

// salto d'ottava isolato (errore del rilevatore) dentro una nota tenuta
var octaveGlitch = comfortable
for i in stride(from: 200, to: 215, by: 1) where i < octaveGlitch.count { octaveGlitch[i].midi += 12 }
let og = ProfileAnalyzer.analyze(ProfileInput(comfortable: octaveGlitch, descent: descent, ascent: ascent, siren: siren, selfReport: .unspecified))
check(abs((og.highestMidi ?? 0) - 67) < 0.5, "Errore d'ottava isolato corretto: acuto resta G4 (\(fmt(og.highestMidi)))")

// nessuna voce in alcune fasi → risultato con note di avviso, senza crash
let empty = ProfileAnalyzer.analyze(ProfileInput(comfortable: [], descent: [], ascent: [], siren: [], selfReport: .unspecified))
check(empty.ranking.isEmpty && !empty.notes.isEmpty, "Test vuoto: nessuna classificazione, avvisi presenti")

// 7) Regressioni dalla revisione
// voce soffiata: niente subarmoniche
for hz in [220.0, 440.0] {
    let fr = track(synth(f0: { _ in hz }, seconds: 2, noise: 0.15)).filter { $0.confidence >= 0.8 }.compactMap(\.midi)
    let target = Music.midi(fromHz: hz)
    let ok = fr.filter { abs($0 - target) < 0.5 }.count
    check(!fr.isEmpty && Double(ok) / Double(fr.count) > 0.9, "Voce soffiata \(Int(hz)) Hz: \(ok)/\(fr.count) fotogrammi nell'ottava giusta")
}
// vibrato ampio ±60 cent: la nota tenuta viene trovata
let wideVib = samples(synth(f0: { t in hzOf(55 + 0.6 * sin(2 * .pi * 5.5 * t)) }, seconds: 4))
let wv = ProfileAnalyzer.analyze(ProfileInput(comfortable: wideVib, descent: descent, ascent: ascent, siren: siren, selfReport: .male))
check(wv.stabilityScore != nil && abs((wv.comfortMidi ?? 0) - 55) < 0.3, "Vibrato ±60 cent: nota tenuta trovata (comoda \(fmt(wv.comfortMidi)), stabilità \(wv.stabilityScore ?? -1))")
check(abs((wv.vibratoCents ?? 0) - 60) < 15, "Vibrato misurato ≈ ±60 cent (\(Int(wv.vibratoCents ?? -1)))")
// ondeggiamento lento ±35 cent a 0,7 Hz: è instabilità vera
let wobble = samples(synth(f0: { t in hzOf(55 + 0.35 * sin(2 * .pi * 0.7 * t)) }, seconds: 5))
let wb = ProfileAnalyzer.analyze(ProfileInput(comfortable: wobble, descent: descent, ascent: ascent, siren: siren, selfReport: .male))
check((wb.stabilityScore ?? 100) < 60, "Ondeggiamento lento ±35 cent abbassa la stabilità (\(wb.stabilityScore ?? -1))")
// raddoppio di periodo (creak) in fondo alla discesa: letto un'ottava sotto → scartato
let creak = (0..<90).map { PitchSample(t: 4.2 + Double($0) * 0.0107, midi: 43 - 12 + 0.05 * sin(Double($0)), confidence: 0.95) }
let cr = ProfileAnalyzer.analyze(ProfileInput(comfortable: comfortable, descent: descent + creak, ascent: ascent, siren: siren, selfReport: .male))
check(abs((cr.lowestMidi ?? 0) - 43) < 0.6, "Creak un'ottava sotto scartato: grave resta G2 (\(fmt(cr.lowestMidi)))")
// baritono non allenato tipico: G2 grave, D3 comoda, E4 acuta
let ub = ProfileAnalyzer.classify(low: 43, comfort: 50, high: 64, highTotal: 70, report: .male)
check(ub.first?.type == .baritono, "Baritono non allenato (G2/D3/E4) → \(ub.first?.type.displayName ?? "—") \(Int((ub.first?.probability ?? 0) * 100))%")
// acuto molto alto (fischio) non piegato all'ottava sotto
let whistle = track(synth(f0: { _ in 1760 }, seconds: 0.6, harmonics: 3)).compactMap(\.midi)
check(!whistle.isEmpty && abs(whistle.sorted()[whistle.count / 2] - 93) < 0.3, "1760 Hz letto come A6")
// respiro tra due sirene che riprendono 5 semitoni più su: non è un passaggio
var breathSiren: [PitchSample] = []
var tb = 0.0
while tb < 1.5 { breathSiren.append(PitchSample(t: tb, midi: 50 + 4 * tb, confidence: 0.95)); tb += 0.0107 }
tb += 0.25
while tb < 3.5 { breathSiren.append(PitchSample(t: tb, midi: 61 + 4 * (tb - 1.75), confidence: 0.95)); tb += 0.0107 }
check(ProfileAnalyzer.detectPassaggio(siren: breathSiren, low: 45, high: 72) == nil, "Respiro tra due sirene non scambiato per passaggio")

// ===== v0.2 Riscaldamento =====
let bariRange = SafeRange(low: 44, high: 63, comfort: 51)
var allInside = true
for ex in ExerciseLibrary.all {
    let rs = ExercisePlanner.roots(for: ex, range: bariRange)
    if rs.isEmpty || rs.contains(where: { $0 + ex.minOffset < bariRange.low || $0 + ex.maxOffset > bariRange.high }) { allInside = false }
}
check(allInside, "Esercizi: tutte le ripetizioni restano nell'estensione sicura")
let narrow = ExercisePlanner.roots(for: ExerciseLibrary.octaveScale, range: SafeRange(low: 50, high: 58, comfort: 54))
check(narrow.count == 1, "Estensione stretta: l'ottava ha comunque una ripetizione (\(narrow))")
let arp = ExercisePlanner.roots(for: ExerciseLibrary.arpeggio, range: bariRange)
check(arp.first == 48 && arp.max()! == 51 && arp.last == 48, "Arpeggio: parte da 3 sotto la comoda, sale finché c'è spazio e ridiscende (\(arp))")

func sung(_ targets: [TargetNote], lag: Double, cents: Double, octave: Int = 0, gap: Bool = false) -> [PitchSample] {
    var out: [PitchSample] = []
    var t = 0.0
    let end = targets.last!.end + 0.6
    while t < end {
        if let n = targets.first(where: { t - lag >= $0.start && t - lag < $0.end }), !(gap && n.midi == targets[2].midi) {
            out.append(PitchSample(t: t, midi: Double(n.midi + 12 * octave) + cents / 100 + 0.05 * sin(t * 30), confidence: 0.95))
        }
        t += 0.0107
    }
    return out
}
let tg = ExerciseLibrary.fiveNote.targets(root: 50)
let perfect = ExerciseScorer.score(targets: tg, samples: sung(tg, lag: 0.21, cents: 0), tolerance: 30, root: 50)
check(perfect.score >= 90 && abs(perfect.lag - 0.21) < 0.05, "Scala cantata giusta con 0,21 s di ritardo → \(perfect.score)% (ritardo stimato \(String(format: "%.2f", perfect.lag)) s)")
let flat = ExerciseScorer.score(targets: tg, samples: sung(tg, lag: 0.1, cents: -45), tolerance: 30, root: 50)
check(flat.score < 15 && abs((flat.notes[4].cents ?? 0) + 45) < 8, "Scala calante di 45 cent → \(flat.score)%, scarto \(Int(flat.notes[4].cents ?? 0)) cent")
let octUp = ExerciseScorer.score(targets: tg, samples: sung(tg, lag: 0.1, cents: 5, octave: 1), tolerance: 30, root: 50)
check(octUp.score >= 90, "Scala un'ottava sopra conta come intonata (\(octUp.score)%)")
let holes = ExerciseScorer.score(targets: tg, samples: sung(tg, lag: 0.1, cents: 0, gap: true), tolerance: 30, root: 50)
check(holes.notes[2].voiced < 0.1 && holes.score < 90, "Nota saltata riconosciuta (voce \(Int(holes.notes[2].voiced * 100))%)")
check(ExerciseScorer.score(targets: tg, samples: [], tolerance: 30, root: 50).score == 0, "Silenzio → 0%")

var stats: [NoteStat] = []
for i in 0..<30 { let m = 44 + i % 20; stats.append(NoteStat(midi: m, cents: m > 57 ? -28 : 2, inTune: m > 57 ? 0.4 : 0.9)) }
let ins = WarmupAnalyzer.insights(stats, range: bariRange, minNotes: 4)
check(ins.contains { $0.kind == .flatHigh }, "Tendenza a calare sugli acuti riconosciuta (\(ins.map { "\($0.kind)" }))")
check(WarmupAnalyzer.insights(stats.map { NoteStat(midi: $0.midi, cents: 1, inTune: 0.95) }, range: bariRange, minNotes: 4).isEmpty, "Voce intonata: nessun consiglio inventato")

let cal = Calendar.current
let today = Date()
let d = { (n: Int) in cal.date(byAdding: .day, value: -n, to: today)! }
check(Streak.current([d(0), d(1), d(2), d(4)]) == 3, "Serie: oggi, ieri, l'altro ieri → 3 giorni")
check(Streak.current([d(1), d(2)]) == 2, "Serie: non ancora fatto oggi → conta da ieri (2)")
check(Streak.current([d(2), d(3)]) == 0, "Serie interrotta → 0")
check(Streak.best([d(0), d(1), d(5), d(6), d(7)]) == 3, "Serie migliore: 3")

print(failures == 0 ? "\nTutti i test superati." : "\n\(failures) test falliti.")
exit(failures == 0 ? 0 : 1)
