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

// ===== v0.3 Analisi dei brani e metronomo =====
/// Scrive un MIDI formato 1: traccia 0 tempo, traccia 1 accordi (pad), traccia 2 melodia.
func makeMidi(bpm: Double, melody: [(Int, Double, Double)], chords: Bool = true) -> Data {
    func vlq(_ v: Int) -> [UInt8] {
        var v = v, out: [UInt8] = [UInt8(v & 0x7F)]
        v >>= 7
        while v > 0 { out.insert(UInt8(v & 0x7F) | 0x80, at: 0); v >>= 7 }
        return out
    }
    func chunk(_ id: String, _ body: [UInt8]) -> [UInt8] {
        Array(id.utf8) + [UInt8(body.count >> 24 & 0xFF), UInt8(body.count >> 16 & 0xFF), UInt8(body.count >> 8 & 0xFF), UInt8(body.count & 0xFF)] + body
    }
    let tpq = 480
    func track(name: String, ch: UInt8, notes: [(Int, Double, Double)]) -> [UInt8] {
        var ev: [(Int, [UInt8])] = []
        for (k, on, dur) in notes {
            ev.append((Int(on * Double(tpq)), [0x90 | ch, UInt8(k), 90]))
            ev.append((Int((on + dur) * Double(tpq)), [0x80 | ch, UInt8(k), 0]))
        }
        ev.sort { $0.0 < $1.0 || ($0.0 == $1.0 && $0.1[0] & 0xF0 == 0x80) }
        var body: [UInt8] = [0x00, 0xFF, 0x03, UInt8(name.utf8.count)] + Array(name.utf8)
        var last = 0
        for (t, e) in ev { body += vlq(t - last) + e; last = t }
        return body + [0x00, 0xFF, 0x2F, 0x00]
    }
    let us = Int(60_000_000 / bpm)
    let t0: [UInt8] = [0x00, 0xFF, 0x51, 0x03, UInt8(us >> 16 & 0xFF), UInt8(us >> 8 & 0xFF), UInt8(us & 0xFF),
                       0x00, 0xFF, 0x58, 0x04, 4, 2, 24, 8, 0x00, 0xFF, 0x2F, 0x00]
    var pad: [(Int, Double, Double)] = []
    for bar in 0..<4 { for k in [48, 52, 55] { pad.append((k, Double(bar * 4), 4)) } }
    var file = chunk("MThd", [0, 1, 0, chords ? 3 : 2, UInt8(tpq >> 8), UInt8(tpq & 0xFF)]) + chunk("MTrk", t0)
    if chords { file += chunk("MTrk", track(name: "Pad", ch: 1, notes: pad)) }
    file += chunk("MTrk", track(name: "Melodia", ch: 0, notes: melody))
    return Data(file)
}
// melodia originale di prova (in movimenti): Do maggiore, due frasi
let tune: [(Int, Double, Double)] = [(60, 0, 1), (62, 1, 1), (64, 2, 1), (65, 3, 0.5), (67, 3.5, 1.5), (65, 5, 1), (64, 6, 2),
                                     (67, 9, 1), (69, 10, 1), (67, 11, 1), (64, 12, 1), (62, 13, 1), (60, 14, 2)]
do {
    let song = try MidiFile.parse(makeMidi(bpm: 120, melody: tune))
    let mel = song.suggestedMelody
    check(song.tracks.count == 2 && mel?.name == "Melodia", "MIDI: 2 tracce di note, melodia riconosciuta (\(mel?.name ?? "—"))")
    check(abs((song.bpm ?? 0) - 120) < 0.01 && song.beatsPerBar == 4, "MIDI: tempo 120 e 4/4 letti")
    let n4 = mel?.notes[4]
    check(n4?.midi == 67 && abs((n4?.start ?? 0) - 1.75) < 0.002 && abs((n4?.end ?? 0) - 2.5) < 0.002,
          "MIDI: tick convertiti in secondi (G4 a 1,75–2,50 s)")
    let key = KeyDetector.detect(mel?.notes ?? [])
    check(key?.tonic == 0 && key?.minor == false, "Tonalità della melodia: \(key?.name ?? "—")")
    let pad = song.tracks.first { $0.name == "Pad" }!
    check(pad.monophony < 0.5 && MidiFile.monophonic(pad.notes).count == 4, "Accordi ridotti a una linea (nota più alta)")
} catch {
    check(false, "MIDI letto senza errori (\(error))")
}
check((try? MidiFile.parse(Data("ciao".utf8))) == nil, "File non MIDI rifiutato")

// melodia ricavata da una guida audio sintetica (con vibrato)
let beatS = 0.5
let refNotes = tune.map { TargetNote(midi: $0.0, start: $0.1 * beatS, end: ($0.1 + $0.2) * beatS) }
let guideAudio = synth(f0: { t in
    guard let n = refNotes.first(where: { t >= $0.start && t < $0.end - 0.04 }) else { return 0 }
    return hzOf(Double(n.midi) + 0.3 * sin(2 * .pi * 5.5 * t))
}, seconds: 8)
let extracted = MelodyExtractor.melody(from: samples(guideAudio))
let matchedNotes = refNotes.filter { r in extracted.contains { $0.midi == r.midi && abs($0.start - r.start) < 0.08 } }.count
check(matchedNotes >= refNotes.count - 1 && extracted.count <= refNotes.count + 2,
      "Melodia dall'audio: \(matchedNotes)/\(refNotes.count) note ritrovate (\(extracted.count) estratte), il vibrato non le spezza")

// BPM da basi sintetiche
func clickTrack(bpm: Double, seconds: Double, offset: Double, drums: Bool) -> [Float] {
    let n = Int(seconds * sr)
    var x = [Float](repeating: 0, count: n)
    var rng = SystemRandomNumberGenerator()
    func hit(_ t: Double, freq: Double, noise: Float, decay: Double, amp: Float) {
        let i0 = Int(t * sr)
        for i in 0..<Int(0.12 * sr) where i0 + i < n {
            let tt = Double(i) / sr
            let env = Float(exp(-tt / decay))
            x[i0 + i] += amp * env * (Float(sin(2 * .pi * freq * tt)) + noise * Float.random(in: -1...1, using: &rng))
        }
    }
    let beat = 60 / bpm
    var k = 0
    while offset + Double(k) * beat / 2 < seconds - 0.2 {
        let t = offset + Double(k) * beat / 2
        if drums {
            hit(t, freq: 7000, noise: 1, decay: 0.01, amp: 0.08)                  // charleston in ottavi
            if k % 2 == 0 { k % 4 == 0 ? hit(t, freq: 60, noise: 0, decay: 0.08, amp: 0.6) : hit(t, freq: 200, noise: 1, decay: 0.04, amp: 0.4) }
        } else if k % 2 == 0 {
            hit(t, freq: 1500, noise: 0.3, decay: 0.015, amp: 0.5)
        }
        k += 1
    }
    for i in 0..<n { x[i] += Float.random(in: -0.01...0.01, using: &rng) }
    return x
}
if let t100 = TempoDetector.estimate(clickTrack(bpm: 100, seconds: 20, offset: 0.25, drums: false), sampleRate: sr) {
    let phaseErr = abs((t100.firstBeat - 0.25 + 0.3).truncatingRemainder(dividingBy: 0.6) - 0.3)
    check(abs(t100.bpm - 100) < 0.5 && phaseErr < 0.03, String(format: "Clic a 100 BPM → %.2f BPM, primo movimento %.3f s", t100.bpm, t100.firstBeat))
} else { check(false, "Clic a 100 BPM: tempo non trovato") }
let t128 = TempoDetector.estimate(clickTrack(bpm: 128, seconds: 20, offset: 0.1, drums: true), sampleRate: sr)
check(abs((t128?.bpm ?? 0) - 128) < 0.6, String(format: "Batteria (cassa, rullante, charleston) a 128 BPM → %.2f BPM", t128?.bpm ?? 0))
let t84 = TempoDetector.estimate(clickTrack(bpm: 84, seconds: 25, offset: 0.4, drums: true), sampleRate: sr)
check(abs((t84?.bpm ?? 0) - 84) < 0.6, String(format: "Ballad a 84 BPM con charleston in ottavi (non raddoppiata) → %.2f BPM", t84?.bpm ?? 0))
check(TempoDetector.estimate([Float](repeating: 0, count: Int(sr)), sampleRate: sr) == nil, "Silenzio: nessun tempo inventato")

// tap tempo e metronomo
var tap = TapTempo()
var tapBPM: Double?
for (i, j) in [0.0, 0.01, -0.012, 0.004, 0.0].enumerated() { tapBPM = tap.tap(at: 10 + Double(i) * 0.6 + j) }
check(abs((tapBPM ?? 0) - 100) < 2, String(format: "Tap tempo con tocchi imprecisi → %.1f BPM", tapBPM ?? 0))
check(tap.tap(at: 20) == nil, "Tap tempo: dopo una pausa ricomincia")
let clicks = Metronome.clicks(MetronomeSettings(bpm: 120, beatsPerBar: 3, subdivision: 2), to: 3)
check(clicks.count == 12 && clicks[0].level == .accent && clicks[1].level == .sub && clicks[2].level == .beat && clicks[6].level == .accent,
      "Metronomo 3/4 in ottavi: 12 clic in 3 s, accento a inizio battuta")
let six = Metronome.clicks(MetronomeSettings(bpm: 120, beatsPerBar: 6), to: 3)
check(six[0].level == .accent && six[3].level == .beat && six[1].level == .sub, "Metronomo 6/8: accenti sull'1 e sul 4")

// valutazione di un brano cantato
func singSong(_ ref: [TargetNote], lag: Double, cents: Double = 0, late: Set<Int> = [], lateBy: Double = 0.2,
              skip: Set<Int> = [], flatHigh: Double = 0) -> [PitchSample] {
    var out: [PitchSample] = []
    var t = -0.2
    let top = ref.map(\.midi).max()!
    while t < ref.last!.end + 0.6 {
        for (i, n) in ref.enumerated() where !skip.contains(i) {
            let st = n.start + lag + (late.contains(i) ? lateBy : 0), en = n.end + lag - 0.04
            if t >= st && t < en {
                let c = cents + (n.midi >= top - 2 ? flatHigh : 0)
                out.append(PitchSample(t: t, midi: Double(n.midi) + c / 100 + 0.12 * sin(2 * .pi * 5 * t), confidence: 0.95))
                break
            }
        }
        t += 0.0107
    }
    return out
}
let good = SongScorer.score(reference: refNotes, samples: singSong(refNotes, lag: 0.12))
check(good.pitchScore >= 85 && abs(good.lag - 0.12) < 0.03 && (good.onTimePercent ?? 0) >= 90,
      "Brano cantato bene con 120 ms di latenza → intonazione \(good.pitchScore)%, in tempo \(good.onTimePercent ?? -1)%")
check(good.phrases.count == 2 && good.phrases[1].first == 7, "Brano diviso in 2 frasi alla pausa")
let lateR = SongScorer.score(reference: refNotes, samples: singSong(refNotes, lag: 0.08, late: [2, 5, 8, 11]), timingLatency: 0.08)
let lateIdx = lateR.notes.enumerated().filter { ($0.element.onset ?? 0) > SongScorer.onTimeWindow }.map(\.offset)
check(Set(lateIdx) == [2, 5, 8, 11], "Attacchi in ritardo di 200 ms riconosciuti sulle note giuste (\(lateIdx))")
let skipR = SongScorer.score(reference: refNotes, samples: singSong(refNotes, lag: 0.1, skip: [9, 10]))
check(skipR.notes[9].grade == .missed && skipR.notes[10].grade == .missed && skipR.missed == 2 && skipR.notes[11].grade == .good,
      "Note saltate segnate come mancanti, le altre restano giuste")
let flatR = SongScorer.score(reference: refNotes, samples: singSong(refNotes, lag: 0.1, flatHigh: -45))
check(flatR.tips.contains { $0.contains("note più alte") }, "Consiglio: cali sugli acuti (\(flatR.tips.first ?? "—"))")
let secR = SongScorer.score(reference: refNotes, samples: singSong(refNotes, lag: 0.1), window: 4.5...8)
check(secR.notes.count == 6, "Prova di una sola frase: valutate solo le sue note (\(secR.notes.count))")
check(SongScorer.score(reference: refNotes, samples: []).score == 0, "Brano senza voce → 0%")

// estensione: melodia alta per un baritono → trasporto verso il basso
let highTune = refNotes.map { TargetNote(midi: $0.midi + 7, start: $0.start, end: $0.end) }   // G4–E5
let fit = RangeAdvisor.fit(highTune, range: bariRange)!
check(fit.above > 0.9 && fit.suggestedShift <= -10 && fit.shiftedAbove + fit.shiftedBelow < 0.05,
      "Melodia G4–E5 per un baritono: trasporto consigliato \(fit.suggestedShift) semitoni")
check(RangeAdvisor.fit(refNotes.map { TargetNote(midi: $0.midi - 8, start: $0.start, end: $0.end) }, range: bariRange)!.suggestedShift == 0,
      "Melodia già comoda: nessun trasporto")

// taratura della latenza: clic ricevuti con 37 ms di ritardo (più rumore e un clic perso)
func clickTrain(_ times: [Double], delay: Double, jitter: [Double] = [], seconds: Double, skip: Set<Int> = []) -> [Float] {
    var x = [Float](repeating: 0, count: Int(seconds * sr))
    var g = SystemRandomNumberGenerator()
    for i in x.indices { x[i] = Float.random(in: -0.001...0.001, using: &g) }
    for (k, t) in times.enumerated() where !skip.contains(k) {
        let s0 = Int((t + delay + (jitter.isEmpty ? 0 : jitter[k % jitter.count])) * sr)
        for i in 0..<Int(0.04 * sr) where s0 + i < x.count {
            let tt = Double(i) / sr
            x[s0 + i] += Float(0.5 * exp(-tt / 0.008) * sin(2 * .pi * 1500 * tt))
        }
    }
    return x
}
let calClicks = (0..<12).map { 0.3 + Double($0) * 0.6 }
let calX = clickTrain(calClicks, delay: 0.037, seconds: 8, skip: [5])
let calOn = LatencyCalibrator.onsets(calX, sampleRate: sr)
let latRes = LatencyCalibrator.measure(clicks: calClicks, onsets: calOn)
check(latRes.map { abs($0.latency - 0.037) < 0.003 && $0.matched == 11 && $0.reliable } ?? false,
      "Latenza dai clic: \(latRes.map { String(format: "%.1f ms, %d/%d attacchi", $0.latency * 1000, $0.matched, $0.total) } ?? "nessuna")")
let handX = clickTrain(calClicks, delay: 0.09, jitter: [0.012, -0.008, 0.004, -0.015, 0.009, 0], seconds: 8)
let hand = LatencyCalibrator.measure(clicks: calClicks, onsets: LatencyCalibrator.onsets(handX, sampleRate: sr))
check(hand.map { abs($0.latency - 0.09) < 0.012 && $0.matched == 12 } ?? false,
      "Latenza con battiti a mano un po' irregolari: \(hand.map { String(format: "%.1f ms ± %.1f", $0.latency * 1000, $0.spread * 1000) } ?? "nessuna")")
check(LatencyCalibrator.measure(clicks: calClicks, onsets: LatencyCalibrator.onsets([Float](repeating: 0, count: Int(8 * sr)), sampleRate: sr)) == nil,
      "Taratura senza suono → nessuna misura")

// pronuncia inglese: dizionario CMUdict, errori tipici, confronto con il riconosciuto
if let dictText = try? String(contentsOfFile: "Support/cmudict.dict", encoding: .utf8) {
    let lex = Lexicon(text: dictText)
    check(lex.count > 120_000, "Dizionario di pronuncia caricato (\(lex.count) parole)")
    let ipaThink = lex.lookup("think").first?.ipa ?? "", ipaAbout = lex.lookup("about").first?.ipa ?? ""
    check(ipaThink == "θɪŋk" && ipaAbout == "əˈbaʊt", "IPA: think = /\(ipaThink)/, about = /\(ipaAbout)/")
    func kinds(_ w: String) -> Set<Pitfall> { Set(PitfallAnalyzer.analyze(word: w, pron: lex.lookup(w)[0]).map(\.kind)) }
    let expect: [(String, Pitfall)] = [("think", .th), ("the", .th), ("heart", .h), ("ship", .shortLong), ("bad", .ae), ("love", .strut),
                                       ("i'm", .addedVowel), ("world", .finalConsonant), ("singing", .ng), ("know", .silent), ("light", .silent),
                                       ("walked", .ed), ("about", .schwa), ("is", .voicing)]
    let missing = expect.filter { !kinds($0.0).contains($0.1) }.map { "\($0.0)→\($0.1)" }
    check(missing.isEmpty, "Punti delicati riconosciuti su 14 parole tipiche\(missing.isEmpty ? "" : " — mancano: \(missing)")")
    check(!kinds("house").contains(.th) && !kinds("sing").contains(.h), "Nessun falso allarme su house/sing")
    func run(_ line: String, _ heard: String, sung: Bool = false) -> LineReport {
        PronunciationScorer.score(expected: Lyrics.words(line), heard: heard.split(separator: " ").map { HeardWord(text: String($0)) }, lexicon: lex, sung: sung)
    }
    let perfect = run("I think of you, my heart!", "i think of you my heart")
    check(perfect.score == 100 && perfect.words.allSatisfy { $0.grade == .good }, "Riga pronunciata bene → 100%")
    let th = run("I think of you", "i sink of you")
    check(th.words[1].grade == .wrong && th.words[1].issues.first?.kind == .th, "\"think\" capito \"sink\" → errore sul TH (\(th.words[1].issues.first?.text ?? "—"))")
    let hh = run("in my heart", "in my art")
    check(hh.words[2].issues.contains { $0.kind == .h }, "\"heart\" capito \"art\" → H aspirata mancante")
    let ae = run("so bad", "so bed")
    check(ae.words[1].issues.contains { $0.kind == .ae } && ae.words[1].grade == .wrong, "\"bad\" capito \"bed\" → vocale /æ/")
    let shipSpoken = run("on a ship", "on a sheep"), shipSung = run("on a ship", "on a sheep", sung: true)
    check(shipSpoken.words[2].grade == .wrong && shipSung.words[2].grade == .unclear, "ship→sheep: errore nel parlato, tollerato nel canto")
    let added = run("I'm gonna stay", "i'm a gonna stay")
    check(added.words[0].issues.contains { $0.kind == .addedVowel } && added.words[1].grade == .good, "\"I'm a gonna\" → vocale aggiunta dopo I'm")
    let far = run("my heart is beating", "my but is beating")
    check(far.words[1].grade == .wrong && far.words[1].issues.count == 1 && far.words[1].issues[0].kind == nil, "Parola capita molto diversa (heart→but): nessuna diagnosi inventata")
    let miss = run("hold me tight tonight", "hold me tonight")
    check(miss.words[2].grade == .missed && miss.words[3].grade == .good && miss.score == 75, "Parola saltata segnata, le altre giuste (\(miss.score)%)")
    let sum = PronunciationScorer.summary([th, hh, ae, run("the end", "de end")])
    check(sum.first?.kind == .th && sum.first?.count == 2, "Riepilogo: l'errore più frequente è il TH")
    // fusione con i giudici suono per suono
    let cleanRep = run("I think of you", "i think of you")
    let mStrong = PronunciationScorer.merge(cleanRep, findings: [JudgeFinding(index: 1, kind: "th", desc: "θ→t", score: 8.6, strong: true, source: "fonemi")])
    check(mStrong.words[1].grade == .wrong && mStrong.words[1].issues.first?.kind == .th && mStrong.score == 75 && mStrong.words[0].grade == .good,
          "Giudice a fonemi: il riconoscitore aveva corretto \"think\", ora è rossa (\(mStrong.words[1].issues.first?.text ?? "—"))")
    let mWeak = PronunciationScorer.merge(cleanRep, findings: [JudgeFinding(index: 1, kind: "th", desc: "sink", score: 1.4, strong: false, source: "whisper", heardAs: "sink")])
    check(mWeak.words[1].grade == .unclear && mWeak.words[1].heard == "think" && mWeak.score == 90, "Errore debole → parola gialla (\(mWeak.score)%)")
    let shipSungRep = run("on a ship", "on a ship", sung: true)
    let mSung = PronunciationScorer.merge(shipSungRep, findings: [JudgeFinding(index: 2, kind: "shortLong", desc: "ɪ→iː", score: 6, strong: true, source: "fonemi")])
    check(mSung.words[2].grade == .unclear, "Vocale allungata nel canto: errore forte ma tollerato → gialla")
    let mKeep = PronunciationScorer.merge(th, findings: [JudgeFinding(index: 1, kind: "th", desc: "θ→s", score: 1.2, strong: false, source: "fonemi")])
    check(mKeep.words[1].grade == .wrong && mKeep.words[1].issues.filter { $0.kind == .th }.count == 1, "Un errore debole non migliora un giudizio già rosso, senza doppioni")
    // verifica delle sostituzioni del riconoscitore (dati veri: "we meet" capito "with me")
    let slip = run("hello my friend we meet again", "hello my friend with me again")
    let vClear = PronunciationScorer.merge(slip, findings: [], verify: [3: -1.6, 4: -3.3])
    check(slip.words[4].grade == .wrong && vClear.score == 100 && vClear.words[4].issues.isEmpty, "Abbaglio del riconoscitore (meet→me) smentito dalla verifica → riga al 100%")
    let vKeep = PronunciationScorer.merge(slip, findings: [], verify: [3: 1.6, 4: 5.0])
    check(vKeep.words[3].grade == .unclear && vKeep.words[4].grade == .wrong, "Sostituzione confermata: gialla se debole, rossa se forte")
    let missV = PronunciationScorer.merge(miss, findings: [], verify: [2: -4.0])
    let missK = PronunciationScorer.merge(miss, findings: [], verify: [2: 6.0])
    check(missV.words[2].grade == .good && missK.words[2].grade == .missed, "Parola \"saltata\": torna buona se l'audio la contiene, resta saltata se manca davvero")
    check(PronunciationScorer.merge(slip, findings: []).words[4].grade == .wrong, "Senza verifica (aiutante assente) resta il giudizio di base")
    for (line, want) in [
        ("I hear the rhythm of your heart", "ai hiir dhə rìdhəm‿əv yor hart"),
        ("Get it, the end of a matter", "ghed‿it, dhi end‿əv‿ə mǽdər"),
        ("We walked to the church", "wii wokt tə dhə ciərc'"),
    ] {
        let got = ReadableSpelling.line(line, lexicon: lex) ?? "nil"
        check(got == want, "come si legge: \(line) → \(got)")
    }
    check(Lyrics.lines("[Chorus]\nHello there\n\n  Goodbye  ") == ["Hello there", "Goodbye"] && Lyrics.normalize("“Dreamin’,") == "dreamin'"
          && lex.lookup("dreamin'").first?.phones.last?.symbol == "NG", "Testo: righe, punteggiatura e forme come dreamin'")
} else {
    check(false, "Support/cmudict.dict non trovato (lancia i test dalla cartella del progetto)")
}

print(failures == 0 ? "\nTutti i test superati." : "\n\(failures) test falliti.")
exit(failures == 0 ? 0 : 1)
