import AppKit
import SwiftUI
import VoiceCore

/// Bozza del nuovo brano (al posto di @State).
@MainActor
final class SongDraft: ObservableObject {
    @Published var open = false
    @Published var title = ""
    @Published var backing: URL?
    @Published var guide: URL?
    func reset() { open = false; title = ""; backing = nil; guide = nil }
}

func timeLabel(_ s: Double) -> String {
    let t = max(0, Int(s.rounded(.down)))
    return String(format: "%d:%02d", t / 60, t % 60)
}

/// Analisi dei brani: libreria, canto sulla base, resoconto.
struct SongsScreen: View {
    @EnvironmentObject var lib: SongLibrary
    @EnvironmentObject var ss: SongSession

    var body: some View {
        Group {
            if ss.running || ss.phase == .analyzing {
                SongRunView()
            } else if ss.phase == .report, let s = ss.song, let a = ss.attempt {
                SongReportView(song: lib.songs.first { $0.id == s.id } ?? s, attempt: a)
            } else {
                SongsHome()
            }
        }
        .padding(28)
        .overlay {
            if ss.showCalibration {
                ZStack {
                    Color.black.opacity(0.45).ignoresSafeArea()
                        .onTapGesture { if case .running = ss.cal { return }; ss.cancelCalibration(); ss.showCalibration = false }
                    LatencyPanel()
                }
            }
        }
    }
}

// MARK: - Libreria

struct SongsHome: View {
    @EnvironmentObject var lib: SongLibrary
    @StateObject private var draft = SongDraft()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .bottom) {
                SectionTitle(title: "Analisi brani", subtitle: "Canta sulla tua base: intonazione e tempo, nota per nota.")
                Spacer()
                if !draft.open {
                    Button { draft.open = true } label: { Label("Nuovo brano", systemImage: "plus") }
                        .buttonStyle(ForgeButtonStyle())
                }
            }
            if let b = lib.busy {
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text(b).foregroundStyle(Theme.text2) }
                    .glass(radius: 14, padding: 12)
            }
            if let e = lib.error {
                HStack {
                    Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warn)
                    Spacer()
                    Button("OK") { lib.error = nil }.buttonStyle(GhostButtonStyle())
                }
                .font(.system(size: 12.5)).glass(radius: 14, padding: 12)
            }
            if draft.open { NewSongCard(draft: draft) }
            if lib.songs.isEmpty {
                if !draft.open { SongsEmpty(draft: draft) }
                Spacer()
            } else {
                HStack(alignment: .top, spacing: 16) {
                    SongList().frame(width: 270)
                    if let s = lib.selected {
                        ScrollView { SongDetail(song: s).padding(.bottom, 8) }
                            .scrollIndicators(.never)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
    }
}

struct SongsEmpty: View {
    @ObservedObject var draft: SongDraft
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Come funziona").font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
            step("1", "square.and.arrow.down", "Carica la tua base e la traccia guida",
                 "La base è un file audio (MP3, WAV, M4A, AIFF). La guida è la melodia: un MIDI o un audio con la sola voce o lo strumento che la suona. Usa file tuoi o che hai il diritto di usare: ForgeVox non contiene brani.")
            step("2", "headphones", "Canta in cuffia",
                 "La base esce in cuffia, così il microfono sente solo te. L'app trova da sola i BPM e fa partire un conteggio a tempo.")
            step("3", "chart.bar.doc.horizontal", "Leggi il resoconto",
                 "Ogni nota è verde, gialla o rossa; vedi dove anticipi o ritardi, la frase più difficile e la puoi ripetere da sola.")
            Button { draft.open = true } label: { Label("Aggiungi il primo brano", systemImage: "plus") }
                .buttonStyle(ForgeButtonStyle()).padding(.top, 4)
        }
        .frame(maxWidth: 640, alignment: .leading)
        .glass()
    }

    private func step(_ n: String, _ icon: String, _ t: String, _ d: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.forge)
                .frame(width: 36, height: 36).background(Circle().fill(Theme.accent.opacity(0.12)))
            VStack(alignment: .leading, spacing: 3) {
                Text(t).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                Text(d).font(.system(size: 12.5)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct NewSongCard: View {
    @EnvironmentObject var lib: SongLibrary
    @ObservedObject var draft: SongDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Nuovo brano").font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                Spacer()
                Button { draft.reset() } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).foregroundStyle(Theme.text2)
            }
            TextField("Titolo (facoltativo)", text: $draft.title)
                .textFieldStyle(.roundedBorder).frame(maxWidth: 420)
            HStack(spacing: 12) {
                slot("Base", "music.quarternote.3", "Audio: MP3, WAV, M4A, AIFF", draft.backing) {
                    draft.backing = lib.choose(SongLibrary.audioTypes, prompt: "Scegli la base (il tuo file audio)")
                }
                slot("Traccia guida", "pianokeys", "MIDI della melodia, o audio della sola voce", draft.guide) {
                    draft.guide = lib.choose(SongLibrary.guideTypes, prompt: "Scegli la guida: MIDI della melodia o audio della voce")
                }
            }
            HStack(spacing: 12) {
                Button {
                    lib.importSong(title: draft.title, backing: draft.backing, guide: draft.guide)
                    draft.reset()
                } label: { Label("Aggiungi e analizza", systemImage: "waveform.badge.magnifyingglass") }
                    .buttonStyle(ForgeButtonStyle())
                    .disabled(draft.guide == nil)
                    .opacity(draft.guide == nil ? 0.5 : 1)
                Text(draft.guide == nil ? "La guida serve per sapere quali note cantare. La base è facoltativa: senza, suona il pianoforte."
                                        : "I file vengono copiati solo sul tuo Mac, nella cartella di ForgeVox.")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.text3)
            }
        }
        .glass()
    }

    private func slot(_ title: String, _ icon: String, _ hint: String, _ url: URL?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: url == nil ? icon : "checkmark.circle.fill").font(.system(size: 20))
                    .foregroundStyle(url == nil ? AnyShapeStyle(Theme.cool) : AnyShapeStyle(Theme.good))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    Text(url?.lastPathComponent ?? hint).font(.system(size: 11.5)).foregroundStyle(Theme.text2).lineLimit(1)
                }
                Spacer()
                Text(url == nil ? "Scegli…" : "Cambia").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.accent)
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: url == nil ? [5, 4] : [])).foregroundStyle(Theme.stroke))
        }
        .buttonStyle(.plain)
    }
}

struct SongList: View {
    @EnvironmentObject var lib: SongLibrary
    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                ForEach(lib.songs) { s in
                    let active = lib.selected?.id == s.id
                    Button { lib.selectedID = s.id } label: {
                        HStack(spacing: 12) {
                            Image(systemName: s.guideKind == .midi ? "pianokeys" : "waveform")
                                .font(.system(size: 14, weight: .semibold)).foregroundStyle(active ? AnyShapeStyle(Theme.forge) : AnyShapeStyle(Theme.text2))
                                .frame(width: 34, height: 34).background(Circle().fill(Color.white.opacity(0.06)))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(s.title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                                Text([s.key?.shortName, s.bpm.map { "\(Int($0.rounded())) BPM" }, timeLabel(s.duration)].compactMap { $0 }.joined(separator: " · "))
                                    .font(.system(size: 11)).foregroundStyle(Theme.text3)
                            }
                            Spacer()
                            if let b = s.best {
                                Text("\(b)").font(.system(size: 14, weight: .heavy, design: .rounded).monospacedDigit()).foregroundStyle(scoreColor(b))
                            }
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 14).fill(active ? Color.white.opacity(0.09) : Color.white.opacity(0.03)))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(active ? Theme.accent.opacity(0.35) : Theme.stroke))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .scrollIndicators(.never)
    }
}

// MARK: - Dettaglio del brano

struct SongDetail: View {
    @EnvironmentObject var lib: SongLibrary
    @EnvironmentObject var ss: SongSession
    @EnvironmentObject var store: ProfileStore
    @EnvironmentObject var session: VoiceTestSession
    @EnvironmentObject var metro: MetronomeEngine
    @EnvironmentObject var ui: UIState
    var song: Song

    var range: SafeRange {
        store.profiles.max { $0.date < $1.date }.flatMap(SafeRange.init(profile:)) ?? .fallback(session.selfReport)
    }
    var lastFull: SongAttempt? { song.attempts.last { $0.window == nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if song.melody.isEmpty {
                Label("Nella guida non ho trovato una melodia. Con un MIDI scegli un'altra traccia; con un audio serve la voce (o lo strumento) da sola, senza accompagnamento.", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12.5)).foregroundStyle(Theme.warn).glass(radius: 14, padding: 12)
            } else {
                singCard
                HStack(alignment: .top, spacing: 14) {
                    rangeCard
                    tempoCard.frame(width: 250)
                }
                guideCard
                if !song.attempts.isEmpty { attemptsCard }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(song.title).font(.system(size: 22, weight: .bold, design: .rounded)).foregroundStyle(.white)
                HStack(spacing: 6) {
                    if let k = song.currentKey { Pill(text: k.name, color: Theme.violet) }
                    if song.transpose != 0 { Pill(text: String(format: "%+d semitoni", song.transpose), color: Theme.accent) }
                    if song.fromSeparation { Pill(text: "karaoke", color: Theme.accent2) }
                    if let b = song.bpm { Pill(text: "\(Int(b.rounded())) BPM", color: Theme.accent2) }
                    Pill(text: timeLabel(song.duration), color: Theme.text2)
                    Pill(text: "\(song.melody.count) note", color: Theme.text2)
                    if song.backingFile == nil { Pill(text: "senza base", color: Theme.warn) }
                }
            }
            Spacer()
            Button {
                let a = NSAlert()
                a.messageText = "Eliminare \"\(song.title)\"?"
                a.informativeText = "La cartella del brano (copie dei file e tentativi) va nel Cestino."
                a.addButton(withTitle: "Sposta nel Cestino"); a.addButton(withTitle: "Annulla")
                if a.runModal() == .alertFirstButtonReturn { lib.delete(song) }
            } label: { Image(systemName: "trash") }
                .buttonStyle(GhostButtonStyle()).help("Elimina il brano")
        }
    }

    // canto: brano intero o una frase
    private var singCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Button { ss.start(song, folder: lib.folder(song)) } label: {
                    Label("Canta il brano", systemImage: "mic.fill")
                }
                .buttonStyle(ForgeButtonStyle())
                VStack(alignment: .leading, spacing: 2) {
                    Label("Usa le cuffie", systemImage: "headphones").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                    Text("Dalle casse la base finirebbe nel microfono e falserebbe la misura.")
                        .font(.system(size: 11.5)).foregroundStyle(Theme.text3)
                    HStack(spacing: 6) {
                        Text(ss.calibratedLatency != nil ? "Ritardo audio tarato: \(Int((ss.latency * 1000).rounded())) ms" : "Ritardo audio stimato: \(Int((ss.latency * 1000).rounded())) ms")
                            .font(.system(size: 11.5)).foregroundStyle(ss.calibratedLatency != nil ? Theme.text3 : Theme.warn.opacity(0.9))
                        Button(ss.calibratedLatency != nil ? "Ripeti la taratura" : "Taralo") { ss.cancelCalibration(); ss.showCalibration = true }
                            .buttonStyle(.link).font(.system(size: 11.5))
                    }
                    .padding(.top, 2)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    HStack(spacing: 8) {
                        Toggle("Guida", isOn: $ss.guideOn).toggleStyle(.switch).controlSize(.mini)
                            .font(.system(size: 11.5)).foregroundStyle(Theme.text2)
                        Slider(value: $ss.guideVolume, in: 0...1).frame(width: 90).controlSize(.mini).disabled(!ss.guideOn)
                    }
                    HStack(spacing: 8) {
                        Text("Base").font(.system(size: 11.5)).foregroundStyle(Theme.text2)
                        Slider(value: $ss.backingVolume, in: 0...1).frame(width: 90).controlSize(.mini)
                    }
                    .opacity(song.backingFile == nil ? 0.4 : 1)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("OPPURE UNA FRASE ALLA VOLTA").font(.system(size: 10, weight: .semibold)).tracking(1).foregroundStyle(Theme.text3)
                MelodyStrip(song: song, report: lastFull?.report) { p in ss.start(song, phrase: p, folder: lib.folder(song)) }
                    .frame(height: 74)
            }
        }
        .glass()
    }

    private var rangeCard: some View {
        let fit = RangeAdvisor.fit(song.reference, range: range)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Il brano e la tua voce").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                Spacer()
                Text("Tonalità").font(.system(size: 11.5)).foregroundStyle(Theme.text3)
                Button("−") { setTranspose(song.transpose - 1) }.buttonStyle(GhostButtonStyle()).disabled(song.transpose <= -12)
                Text(song.transpose == 0 ? "originale" : String(format: "%+d", song.transpose))
                    .font(.system(size: 12.5, weight: .semibold).monospacedDigit()).foregroundStyle(song.transpose == 0 ? Theme.text2 : Theme.accent)
                    .frame(minWidth: 58)
                Button("+") { setTranspose(song.transpose + 1) }.buttonStyle(GhostButtonStyle()).disabled(song.transpose >= 12)
            }
            if let fit {
                RangeBar(fit: fit, range: range).frame(height: 46)
                Text(rangeText(fit)).font(.system(size: 12.5)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
                if fit.suggestedShift != 0 {
                    Button { setTranspose(max(-12, min(12, song.transpose + fit.suggestedShift))) } label: {
                        Label("Applica: \(shiftText(fit.suggestedShift))", systemImage: "arrow.up.arrow.down")
                    }
                    .buttonStyle(GhostButtonStyle())
                }
                if song.transpose != 0 && song.backingFile != nil && abs(song.transpose) > 4 {
                    Text("Oltre 4 semitoni la base trasportata può suonare innaturale.").font(.system(size: 11)).foregroundStyle(Theme.text3)
                }
                if store.profiles.isEmpty {
                    Text("Estensione stimata: fai il test del profilo per un consiglio preciso.").font(.system(size: 11)).foregroundStyle(Theme.text3)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
    }

    private func setTranspose(_ t: Int) {
        var s = song
        s.transposeSemis = t == 0 ? nil : t
        lib.update(s)
    }

    private func rangeText(_ f: RangeFit) -> String {
        let span = "La melodia va da \(Music.label(f.low)) a \(Music.label(f.high))."
        let out = f.below + f.above
        if f.suggestedShift == 0 {
            return out < 0.02 ? "\(span) Sta tutta nella tua estensione sicura: puoi cantarla così."
                              : "\(span) Il \(Int((out * 100).rounded()))% esce dalla tua estensione sicura, ma nessun trasporto migliora: canta piano le note estreme."
        }
        var where_ = ""
        if f.above > f.below { where_ = "Il \(Int((f.above * 100).rounded()))% è sopra la tua estensione sicura." }
        else if f.below > 0 { where_ = "Il \(Int((f.below * 100).rounded()))% è sotto la tua estensione sicura." }
        else { where_ = "Sta nella tua estensione, ma più in basso della zona comoda." }
        return "\(span) \(where_) Ti starebbe meglio \(shiftText(f.suggestedShift))\(song.currentKey.map { " (in \(transposed($0, f.suggestedShift)))" } ?? "")."
    }

    private func shiftText(_ s: Int) -> String {
        if abs(s) >= 10 {
            let rest = s > 0 ? s - 12 : s + 12
            let oct = s > 0 ? "un'ottava sopra" : "un'ottava sotto"
            return rest == 0 ? oct : "\(oct) e \(abs(rest)) semitoni più \(rest > 0 ? "su" : "giù")"
        }
        return "\(abs(s)) semitoni più \(s > 0 ? "in alto" : "in basso")"
    }

    private func transposed(_ k: MusicalKey, _ s: Int) -> String {
        MusicalKey(tonic: ((k.tonic + s) % 12 + 12) % 12, minor: k.minor, confidence: k.confidence).name
    }

    private var tempoCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Tempo").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(song.bpm.map { "\(Int($0.rounded()))" } ?? "–").font(.system(size: 34, weight: .heavy, design: .rounded).monospacedDigit()).foregroundStyle(.white)
                Text("BPM").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text3)
                Spacer()
            }
            Text(song.tempo != nil ? "Rilevati dalla base\(song.tempo!.confidence < 0.3 ? " (pulsazione poco netta)" : "")." : song.midiBPM != nil ? "Dal file MIDI." : "Senza base non li posso misurare.")
                .font(.system(size: 11)).foregroundStyle(Theme.text3)
            HStack(spacing: 6) {
                if song.tempo != nil {
                    Button("½×") { var s = song; s.bpmFactor = s.bpmFactor == 2 ? 1 : 0.5; lib.update(s) }
                        .buttonStyle(GhostButtonStyle()).help("Il tempo vero è la metà")
                    Button("2×") { var s = song; s.bpmFactor = s.bpmFactor == 0.5 ? 1 : 2; lib.update(s) }
                        .buttonStyle(GhostButtonStyle()).help("Il tempo vero è il doppio")
                }
                if let b = song.bpm {
                    Button { metro.settings.bpm = b.rounded(); metro.settings.beatsPerBar = song.beatsPerBar; ui.section = .metronome } label: {
                        Image(systemName: "metronome")
                    }
                    .buttonStyle(GhostButtonStyle()).help("Apri nel metronomo")
                }
            }
        }
        .glass()
    }

    private var guideCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Traccia guida").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                Spacer()
                Text(song.guideKind == .midi ? "MIDI" : "Audio, melodia ricavata dalla voce").font(.system(size: 11)).foregroundStyle(Theme.text3)
            }
            HStack(spacing: 18) {
                if song.guideKind == .midi, song.midiTracks.count > 1 {
                    HStack(spacing: 8) {
                        Text("Melodia:").font(.system(size: 12)).foregroundStyle(Theme.text2)
                        Picker("", selection: Binding(get: { song.midiTrack ?? "" }, set: { lib.setMidiTrack($0, for: song) })) {
                            ForEach(song.midiTracks, id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden().frame(maxWidth: 220).controlSize(.small)
                    }
                }
                HStack(spacing: 6) {
                    Text("Allineamento con la base:").font(.system(size: 12)).foregroundStyle(Theme.text2)
                    nudge(-0.1, "−100"); nudge(-0.01, "−10")
                    Text(String(format: "%+.0f ms", song.guideOffset * 1000)).font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white).frame(width: 64)
                    nudge(0.01, "+10"); nudge(0.1, "+100")
                }
                .help("Se la melodia non coincide con la base (es. file esportati con un'introduzione diversa), spostala qui.")
            }
        }
        .glass()
    }

    private func nudge(_ d: Double, _ t: String) -> some View {
        Button(t) { var s = song; s.guideOffset = ((s.guideOffset + d) * 1000).rounded() / 1000; lib.update(s) }
            .buttonStyle(.borderless).font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(Theme.accent)
    }

    private var attemptsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Tentativi").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            ForEach(song.attempts.suffix(6).reversed()) { a in
                Button { ss.show(a, of: song) } label: {
                    HStack(spacing: 14) {
                        Text("\(a.report.score)").font(.system(size: 16, weight: .heavy, design: .rounded).monospacedDigit())
                            .foregroundStyle(scoreColor(a.report.score)).frame(width: 34, alignment: .leading)
                        Text(a.date.formatted(date: .abbreviated, time: .shortened)).font(.system(size: 12)).foregroundStyle(Theme.text2)
                        Text(a.window == nil ? "brano intero" : "frase \(timeLabel(a.windowStart ?? 0))–\(timeLabel(a.windowEnd ?? 0))")
                            .font(.system(size: 11.5)).foregroundStyle(Theme.text3)
                        Spacer()
                        Text("intonazione \(a.report.pitchScore)%").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(Theme.text2)
                        Text(a.report.onTimePercent.map { "in tempo \($0)%" } ?? "").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(Theme.text2)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.text3)
                    }
                    .padding(.vertical, 4).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .glass()
    }
}

/// Estensione della melodia sovrapposta all'estensione sicura della voce.
struct RangeBar: View {
    var fit: RangeFit
    var range: SafeRange
    var body: some View {
        Canvas { ctx, size in
            let lo = min(fit.low, range.low) - 2, hi = max(fit.high, range.high) + 2
            func x(_ m: Double) -> CGFloat { size.width * CGFloat((m - Double(lo)) / Double(hi - lo)) }
            let barY = size.height * 0.30, barH: CGFloat = 12
            ctx.fill(Path(roundedRect: CGRect(x: 0, y: barY, width: size.width, height: barH), cornerRadius: 6), with: .color(.white.opacity(0.05)))
            ctx.fill(Path(roundedRect: CGRect(x: x(Double(range.low)), y: barY, width: x(Double(range.high)) - x(Double(range.low)), height: barH), cornerRadius: 6),
                     with: .color(Theme.good.opacity(0.28)))
            let mel = CGRect(x: x(Double(fit.low) - 0.4), y: barY + 3, width: x(Double(fit.high) + 0.4) - x(Double(fit.low) - 0.4), height: barH - 6)
            ctx.fill(Path(roundedRect: mel, cornerRadius: 3), with: .linearGradient(Gradient(colors: [Theme.accent, Theme.accentHot]),
                                                                                       startPoint: CGPoint(x: mel.minX, y: 0), endPoint: CGPoint(x: mel.maxX, y: 0)))
            for (m, label, up) in [(range.low, "tu \(Music.name(range.low))", false), (range.high, Music.name(range.high), false),
                                   (fit.low, Music.name(fit.low), true), (fit.high, Music.name(fit.high), true)] {
                let p = CGPoint(x: x(Double(m)), y: up ? barY - 9 : barY + barH + 10)
                ctx.draw(Text(label).font(.system(size: 10, weight: .semibold)).foregroundColor(up ? Theme.accent : Theme.good), at: p)
            }
        }
    }
}

/// Melodia intera in miniatura, divisa in frasi; un clic su una frase la fa cantare da sola.
struct MelodyStrip: View {
    var song: Song
    var report: SongReport?
    var onPick: (SongPhrase) -> Void

    var body: some View {
        let ref = song.reference
        let groups = song.phrases
        GeometryReader { g in
            let total = max(song.duration, (ref.last?.end ?? 1) + 0.5)
            let lo = (ref.map(\.midi).min() ?? 60) - 1, hi = (ref.map(\.midi).max() ?? 72) + 1
            ZStack(alignment: .topLeading) {
                ForEach(Array(groups.enumerated()), id: \.offset) { i, gr in
                    let a = ref[gr.first].start, b = ref[gr.first + gr.count - 1].end
                    let score = report?.phrases.first { $0.index == i }?.score
                    let phrase = SongPhrase(index: i, first: gr.first, count: gr.count, start: a, end: b, score: score ?? 0)
                    Button { onPick(phrase) } label: {
                        ZStack(alignment: .topLeading) {
                            RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.05))
                            RoundedRectangle(cornerRadius: 8).strokeBorder(score.map(scoreColor)?.opacity(0.6) ?? Theme.stroke)
                            Canvas { ctx, size in
                                for n in ref[gr.first..<(gr.first + gr.count)] {
                                    let x0 = size.width * CGFloat((n.start - a) / max(0.1, b - a))
                                    let w = max(2, size.width * CGFloat((n.end - n.start) / max(0.1, b - a)) - 1)
                                    let y = (size.height - 24) * CGFloat(1 - Double(n.midi - lo) / Double(max(1, hi - lo))) + 16
                                    let grade = report?.notes.indices.contains(ref.firstIndex(of: n) ?? -1) == true ? report!.notes[ref.firstIndex(of: n)!].grade : nil
                                    ctx.fill(Path(roundedRect: CGRect(x: x0, y: y - 2, width: w, height: 4), cornerRadius: 2),
                                             with: .color(gradeColor(grade).opacity(grade == nil ? 0.5 : 0.95)))
                                }
                            }
                            .padding(.horizontal, 6).padding(.bottom, 4)
                            Text(score.map { "\(i + 1) · \($0)%" } ?? "\(i + 1)").font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(score.map(scoreColor) ?? Theme.text3).padding(.leading, 6).padding(.top, 4)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Canta solo la frase \(i + 1) (\(timeLabel(a))–\(timeLabel(b)))")
                    .frame(width: max(18, g.size.width * CGFloat((b - a) / total) - 3), height: g.size.height)
                    .offset(x: g.size.width * CGFloat(a / total))
                }
            }
        }
    }
}

func gradeColor(_ g: SongNoteResult.Grade?) -> Color {
    switch g {
    case .good: return Theme.good
    case .ok: return Theme.warn
    case .bad: return Theme.bad
    case .missed: return .white.opacity(0.25)
    case nil: return .white
    }
}

// MARK: - Canto in corso

struct SongRunView: View {
    @EnvironmentObject var ss: SongSession

    var body: some View {
        VStack(spacing: 14) {
            header
            ZStack {
                SongLane(reference: ss.reference, sung: ss.sung, clock: ss.clock, singing: ss.phase == .singing)
                if ss.phase == .analyzing {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("Valuto la tua esecuzione…").foregroundStyle(Theme.text2)
                    }
                    .padding(24).background(RoundedRectangle(cornerRadius: 16).fill(Color.black.opacity(0.5)))
                }
            }
            .frame(maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.black.opacity(0.22)))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.stroke))
            SongProgress(song: ss.song, from: ss.from, to: ss.to, clock: ss.clock).frame(height: 34)
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            switch ss.phase {
            case .countIn(let n):
                Text("\(n)").font(.system(size: 44, weight: .heavy, design: .rounded)).foregroundStyle(Theme.forge)
                    .contentTransition(.numericText()).frame(width: 60)
                banner("Pronti…", "Conteggio a tempo: si parte dopo l'ultimo clic.")
            default:
                Image(systemName: "mic.fill").font(.system(size: 30)).foregroundStyle(Theme.forge).frame(width: 60)
                    .symbolEffect(.pulse, options: .repeating)
                banner(ss.song?.title ?? "", ss.section.map { "Frase \($0.index + 1) · \(timeLabel(ss.from))–\(timeLabel(ss.to))" } ?? "Brano intero · \(timeLabel(max(0, ss.clock))) di \(timeLabel(ss.to))")
            }
            Spacer()
            LiveNoteBadge(midi: ss.currentMidi, active: ss.phase == .singing)
            Button { ss.finishNow() } label: { Label("Ferma e valuta", systemImage: "checkmark") }
                .buttonStyle(ForgeButtonStyle()).keyboardShortcut(.return, modifiers: [])
                .disabled(ss.phase == .analyzing)
            Button { ss.cancel() } label: { Image(systemName: "xmark") }
                .buttonStyle(GhostButtonStyle()).help("Annulla senza salvare")
                .keyboardShortcut(.escape, modifiers: [])
        }
        .glass(radius: 18, padding: 14)
        .animation(.spring(response: 0.3), value: ss.phase)
    }

    private func banner(_ t: String, _ s: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(t).font(.system(size: 22, weight: .bold, design: .rounded)).foregroundStyle(.white).lineLimit(1)
            Text(s).font(.system(size: 12.5).monospacedDigit()).foregroundStyle(Theme.text2)
        }
    }
}

/// Melodia che scorre verso la barra fissa; la voce si colora per intonazione.
struct SongLane: View {
    var reference: [TargetNote]
    var sung: [PitchSample]
    var clock: Double
    var singing: Bool
    var back = 3.0
    var ahead = 6.0

    var body: some View {
        Canvas { ctx, size in
            guard !reference.isEmpty else { return }
            let lo = reference.map(\.midi).min()! - 2, hi = reference.map(\.midi).max()! + 2
            let span = Double(hi - lo)
            let keyW: CGFloat = 54
            let plotW = size.width - keyW - 10
            let rowH = size.height / CGFloat(span + 1)
            func y(_ m: Double) -> CGFloat { size.height * CGFloat(1 - (m - Double(lo) + 0.5) / (span + 1)) }
            func x(_ t: Double) -> CGFloat { keyW + plotW * CGFloat((t - (clock - back)) / (back + ahead)) }
            let used = Set(reference.map(\.midi))
            for m in lo...hi {
                let r = CGRect(x: keyW, y: y(Double(m)) - rowH / 2, width: plotW + 10, height: rowH)
                if Music.isBlackKey(m) { ctx.fill(Path(r), with: .color(.black.opacity(0.18))) }
                if used.contains(m) || rowH > 13 {
                    ctx.draw(Text(Music.name(m)).font(.system(size: min(11, rowH * 0.7), weight: used.contains(m) ? .bold : .regular))
                        .foregroundColor(.white.opacity(used.contains(m) ? 0.7 : 0.22)),
                             at: CGPoint(x: keyW - 10, y: y(Double(m))), anchor: .trailing)
                }
            }
            var plot = ctx
            plot.clip(to: Path(CGRect(x: keyW, y: 0, width: plotW + 10, height: size.height)))
            for n in reference where n.end > clock - back - 0.5 && n.start < clock + ahead + 0.5 {
                let r = CGRect(x: x(n.start) + 1, y: y(Double(n.midi)) - rowH * 0.36, width: max(3, x(n.end) - x(n.start) - 2), height: rowH * 0.72)
                let now = clock >= n.start && clock < n.end
                let path = Path(roundedRect: r, cornerRadius: min(7, rowH * 0.3))
                plot.fill(path, with: .color(now ? Theme.accent.opacity(0.35) : Color.white.opacity(n.end < clock ? 0.06 : 0.11)))
                plot.stroke(path, with: .color(now ? .white.opacity(0.75) : .white.opacity(0.16)), lineWidth: 1)
            }
            var prev: PitchSample?
            for s in sung where s.t > clock - back - 0.2 {
                defer { prev = s }
                guard let p = prev, s.t - p.t < 0.06 else { continue }
                let tgt = reference.first { s.t - 0.08 >= $0.start && s.t - 0.08 < $0.end }
                let c: Color
                if let tgt {
                    let dev = abs(ExerciseScorer.foldedCents(s.midi, target: tgt.midi))
                    c = dev <= 35 ? Theme.good : dev <= 70 ? Theme.warn : Theme.bad
                } else { c = .white.opacity(0.5) }
                var seg = Path(); seg.move(to: CGPoint(x: x(p.t), y: y(p.midi))); seg.addLine(to: CGPoint(x: x(s.t), y: y(s.midi)))
                var glow = plot; glow.addFilter(.blur(radius: 4)); glow.opacity = 0.55
                glow.stroke(seg, with: .color(c), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                plot.stroke(seg, with: .color(c), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            let px = x(clock)
            var l = Path(); l.move(to: CGPoint(x: px, y: 6)); l.addLine(to: CGPoint(x: px, y: size.height - 6))
            plot.stroke(l, with: .color(Theme.accent.opacity(singing ? 0.9 : 0.4)), lineWidth: 2)
            if let last = sung.last, clock - last.t < 0.15 {
                let c = CGPoint(x: x(last.t), y: y(last.midi))
                plot.fill(Path(ellipseIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)), with: .color(.white))
            }
        }
        .padding(.vertical, 8)
    }
}

/// Avanzamento nel brano, con le frasi.
struct SongProgress: View {
    var song: Song?
    var from: Double
    var to: Double
    var clock: Double
    var body: some View {
        Canvas { ctx, size in
            guard let s = song else { return }
            let total = max(1, s.duration)
            func x(_ t: Double) -> CGFloat { size.width * CGFloat(max(0, min(1, t / total))) }
            let barY = size.height - 9
            ctx.fill(Path(roundedRect: CGRect(x: 0, y: barY, width: size.width, height: 6), cornerRadius: 3), with: .color(.white.opacity(0.07)))
            let ref = s.reference
            for g in s.phrases {
                let a = ref[g.first].start, b = ref[g.first + g.count - 1].end
                ctx.fill(Path(roundedRect: CGRect(x: x(a), y: barY, width: max(2, x(b) - x(a)), height: 6), cornerRadius: 3), with: .color(.white.opacity(0.14)))
            }
            ctx.fill(Path(roundedRect: CGRect(x: x(from), y: barY, width: max(0, x(min(clock, to)) - x(from)), height: 6), cornerRadius: 3),
                     with: .linearGradient(Gradient(colors: [Theme.accent, Theme.accentHot]), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)))
            ctx.draw(Text(timeLabel(clock)).font(.system(size: 10.5, weight: .semibold).monospacedDigit()).foregroundColor(Theme.text2),
                     at: CGPoint(x: min(size.width - 20, max(20, x(clock))), y: barY - 10))
        }
    }
}

// MARK: - Resoconto

struct SongReportView: View {
    @EnvironmentObject var ss: SongSession
    @EnvironmentObject var lib: SongLibrary
    var song: Song
    var attempt: SongAttempt
    var r: SongReport { attempt.report }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 8) {
                        ScoreRing(score: r.score, label: "punteggio").frame(width: 130, height: 130)
                        Text(verdict).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white).multilineTextAlignment(.center)
                    }
                    .frame(width: 170).glass()
                    VStack(spacing: 14) {
                        HStack(spacing: 14) {
                            stat("Intonazione", "\(r.pitchScore)%", r.meanAbsCents.map { "scarto medio \(Int($0.rounded())) cent" + (r.meanCents.map { abs($0) >= 8 ? ($0 < 0 ? ", calante" : ", crescente") : "" } ?? "") } ?? "", scoreColor(r.pitchScore))
                            stat("Tempo", r.onTimePercent.map { "\($0)%" } ?? "–", timingText, r.onTimePercent.map(scoreColor) ?? Theme.text3)
                            stat("Note cantate", "\(r.notes.count - r.missed)/\(r.notes.count)", r.missed > 0 ? "\(r.missed) saltate" : "nessuna saltata", r.missed == 0 ? Theme.good : Theme.warn)
                        }
                        TimingBar(early: r.early, onTime: (r.notes.compactMap(\.onset).count - r.early - r.late), late: r.late).frame(height: 44)
                    }
                }
                ReviewBar(attempt: attempt)
                SongTimeline(report: r, trace: attempt.trace, from: attempt.windowStart ?? 0, to: attempt.windowEnd ?? song.duration,
                             playhead: ss.playhead, onSeek: ss.canReview ? { ss.playReview(from: $0) } : nil)
                    .frame(height: 300)
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.black.opacity(0.22)))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.stroke))
                HStack(alignment: .top, spacing: 14) {
                    phrasesCard
                    tipsCard
                }
                Label("Il tempo è indicativo: dipende dalla latenza della scheda audio. Canta a volume comodo e fermati se senti fastidio.", systemImage: "info.circle")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.text3)
            }
        }
        .scrollIndicators(.never)
    }

    private var verdict: String {
        r.score >= 85 ? "Esecuzione molto precisa" : r.score >= 70 ? "Buona, qualche punto da curare" : r.score >= 50 ? "Ci sei: lavora sulle frasi rosse" : "Parti dalle frasi, una alla volta"
    }

    private var timingText: String {
        guard let ms = r.meanOnsetMs else { return "attacchi non misurabili" }
        if abs(ms) < 25 { return "attacchi centrati" }
        return "in media \(Int(abs(ms).rounded())) ms \(ms > 0 ? "in ritardo" : "in anticipo")"
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button { ss.close() } label: { Label(song.title, systemImage: "chevron.left") }
                .buttonStyle(GhostButtonStyle())
            if let w = attempt.window { Pill(text: "frase \(timeLabel(w.lowerBound))–\(timeLabel(w.upperBound))", color: Theme.accent2) }
            Text(attempt.date.formatted(date: .abbreviated, time: .shortened)).font(.system(size: 12)).foregroundStyle(Theme.text3)
            Spacer()
            if attempt.window != nil {
                Button { ss.start(song, folder: lib.folder(song)) } label: { Label("Brano intero", systemImage: "music.note.list") }
                    .buttonStyle(GhostButtonStyle())
            }
            Button { retry() } label: { Label("Riprova", systemImage: "arrow.counterclockwise") }
                .buttonStyle(ForgeButtonStyle()).keyboardShortcut(.return, modifiers: [])
        }
    }

    private func retry() {
        if let w = attempt.window, let p = song.reportPhrase(in: w) { ss.start(song, phrase: p, folder: lib.folder(song)) }
        else { ss.start(song, folder: lib.folder(song)) }
    }

    private func stat(_ t: String, _ v: String, _ s: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(t.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(1).foregroundStyle(Theme.text3)
            Text(v).font(.system(size: 28, weight: .heavy, design: .rounded).monospacedDigit()).foregroundStyle(c)
            Text(s).font(.system(size: 11.5)).foregroundStyle(Theme.text2).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(radius: 16, padding: 14)
    }

    private var phrasesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Frasi").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            let worst = r.phrases.filter { $0.count >= 3 }.min { $0.score < $1.score }?.index
            ForEach(r.phrases) { p in
                HStack(spacing: 10) {
                    Text("\(p.index + 1)").font(.system(size: 11, weight: .bold).monospacedDigit()).foregroundStyle(Theme.text3).frame(width: 18)
                    Text("\(timeLabel(p.start))–\(timeLabel(p.end))").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(Theme.text2).frame(width: 74, alignment: .leading)
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.06))
                            Capsule().fill(scoreColor(p.score)).frame(width: max(4, g.size.width * CGFloat(p.score) / 100))
                        }
                    }
                    .frame(height: 6)
                    Text("\(p.score)%").font(.system(size: 12, weight: .bold).monospacedDigit()).foregroundStyle(scoreColor(p.score)).frame(width: 40, alignment: .trailing)
                    if worst == p.index { Pill(text: "da curare", color: Theme.bad) }
                    Button { ss.start(song, phrase: p, folder: lib.folder(song)) } label: { Image(systemName: "mic.fill") }
                        .buttonStyle(.borderless).foregroundStyle(Theme.accent).help("Canta solo questa frase")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
    }

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Consigli").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            ForEach(r.tips, id: \.self) { t in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "lightbulb.fill").font(.system(size: 11)).foregroundStyle(Theme.warn).padding(.top, 2)
                    Text(t).font(.system(size: 12.5)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
                }
            }
            if r.tips.isEmpty { Text("Nessun errore ricorrente evidente.").font(.system(size: 12.5)).foregroundStyle(Theme.text3) }
        }
        .frame(width: 380, alignment: .leading)
        .glass()
    }
}

extension Song {
    /// La frase che corrisponde a una finestra di prova.
    func reportPhrase(in w: ClosedRange<Double>) -> SongPhrase? {
        let ref = reference
        for (i, g) in phrases.enumerated() {
            let a = ref[g.first].start, b = ref[g.first + g.count - 1].end
            if a >= w.lowerBound - 0.01 && b <= w.upperBound + 0.01 { return SongPhrase(index: i, first: g.first, count: g.count, start: a, end: b, score: 0) }
        }
        return nil
    }
}

/// Anticipi, attacchi in tempo e ritardi.
struct TimingBar: View {
    var early: Int
    var onTime: Int
    var late: Int
    var body: some View {
        let total = max(1, early + onTime + late)
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { g in
                HStack(spacing: 2) {
                    seg(Theme.accent2, early, total, g.size.width)
                    seg(Theme.good, onTime, total, g.size.width)
                    seg(Theme.accentHot, late, total, g.size.width)
                }
            }
            .frame(height: 10)
            HStack(spacing: 14) {
                legend(Theme.accent2, "in anticipo", early)
                legend(Theme.good, "in tempo (±90 ms)", onTime)
                legend(Theme.accentHot, "in ritardo", late)
            }
        }
        .padding(.horizontal, 4)
    }
    private func seg(_ c: Color, _ n: Int, _ total: Int, _ w: CGFloat) -> some View {
        Capsule().fill(c).frame(width: n == 0 ? 0 : max(6, (w - 4) * CGFloat(n) / CGFloat(total)))
    }
    private func legend(_ c: Color, _ t: String, _ n: Int) -> some View {
        HStack(spacing: 5) {
            Circle().fill(c).frame(width: 7, height: 7)
            Text("\(t): \(n)").font(.system(size: 11)).foregroundStyle(Theme.text2)
        }
    }
}

/// Grafico del resoconto: melodia (note colorate per esito) con la voce sovrapposta e gli attacchi fuori tempo.
struct SongTimeline: View {
    var report: SongReport
    var trace: [PitchSample]
    var from: Double
    var to: Double
    var playhead: Double? = nil
    var onSeek: ((Double) -> Void)? = nil
    let pxPerSec: CGFloat = 70

    var body: some View {
        let notes = report.notes
        let start = max(0, (notes.first?.start ?? from) - 0.8)
        let end = (notes.last?.end ?? to) + 0.8
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text("Melodia e voce").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                Spacer()
                dot(Theme.good, "intonata"); dot(Theme.warn, "quasi"); dot(Theme.bad, "fuori"); dot(.white.opacity(0.25), "saltata")
                Image(systemName: "arrowtriangle.down.fill").font(.system(size: 8)).foregroundStyle(Theme.accentHot)
                Text("attacco fuori tempo")
            }
            .font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.text3)
            .padding(.horizontal, 14).padding(.top, 10)
            HStack(spacing: 0) {
                keys.frame(width: 50)
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        ZStack(alignment: .topLeading) {
                            Canvas { ctx, size in draw(ctx, size, start: start) }
                                .contentShape(Rectangle())
                                .onTapGesture(coordinateSpace: .local) { loc in onSeek?(start + Double(loc.x / pxPerSec)) }
                            // àncora invisibile che segue il riascolto
                            Color.clear.frame(width: 1, height: 1)
                                .padding(.leading, max(0, CGFloat((playhead ?? start) - start) * pxPerSec))
                                .id("head")
                        }
                        .frame(width: max(400, CGFloat(end - start) * pxPerSec))
                    }
                    .scrollIndicators(.visible)
                    .onChange(of: playhead.map { Int($0 / 3) }) { _, v in
                        if v != nil { withAnimation(.easeInOut(duration: 0.4)) { proxy.scrollTo("head", anchor: UnitPoint(x: 0.3, y: 0)) } }
                    }
                    .onAppear {
                        guard playhead != nil else { return }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { proxy.scrollTo("head", anchor: UnitPoint(x: 0.3, y: 0)) }
                    }
                }
            }
            .padding(.bottom, 10)
        }
    }

    private var bounds: (Int, Int) {
        let ms = report.notes.map(\.midi)
        return ((ms.min() ?? 55) - 2, (ms.max() ?? 70) + 2)
    }

    private var keys: some View {
        Canvas { ctx, size in
            let (lo, hi) = bounds
            for m in lo...hi where m % 12 == 0 || m == lo + 2 || m == hi - 2 || report.notes.contains(where: { $0.midi == m }) && (hi - lo) < 20 {
                let y = yPos(Double(m), size.height)
                ctx.draw(Text(Music.name(m)).font(.system(size: 10, weight: .semibold)).foregroundColor(.white.opacity(0.5)),
                         at: CGPoint(x: size.width - 8, y: y), anchor: .trailing)
            }
        }
    }

    private func yPos(_ m: Double, _ h: CGFloat) -> CGFloat {
        let (lo, hi) = bounds
        return h * CGFloat(1 - (m - Double(lo) + 0.5) / Double(hi - lo + 1))
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, start: Double) {
        func x(_ t: Double) -> CGFloat { CGFloat(t - start) * pxPerSec }
        let (lo, hi) = bounds
        let rowH = size.height / CGFloat(hi - lo + 1)
        for m in lo...hi where Music.isBlackKey(m) {
            ctx.fill(Path(CGRect(x: 0, y: yPos(Double(m), size.height) - rowH / 2, width: size.width, height: rowH)), with: .color(.black.opacity(0.16)))
        }
        // griglia dei secondi
        var t = ceil(start)
        while x(t) < size.width {
            if Int(t) % 5 == 0 {
                ctx.fill(Path(CGRect(x: x(t), y: 0, width: 1, height: size.height)), with: .color(.white.opacity(0.05)))
                ctx.draw(Text(timeLabel(t)).font(.system(size: 9.5).monospacedDigit()).foregroundColor(.white.opacity(0.3)), at: CGPoint(x: x(t) + 3, y: size.height - 6), anchor: .leading)
            }
            t += 1
        }
        for p in report.phrases {
            ctx.draw(Text("\(p.index + 1) · \(p.score)%").font(.system(size: 10, weight: .bold).monospacedDigit()).foregroundColor(scoreColor(p.score)),
                     at: CGPoint(x: x(p.start), y: 8), anchor: .leading)
        }
        for n in report.notes {
            let r = CGRect(x: x(n.start) + 1, y: yPos(Double(n.midi), size.height) - rowH * 0.36, width: max(3, x(n.end) - x(n.start) - 2), height: rowH * 0.72)
            let path = Path(roundedRect: r, cornerRadius: min(6, rowH * 0.3))
            let c = gradeColor(n.grade)
            ctx.fill(path, with: .color(c.opacity(n.grade == .missed ? 0.12 : 0.28)))
            ctx.stroke(path, with: .color(c.opacity(0.8)), lineWidth: 1.2)
            if let o = n.onset, abs(o) > SongScorer.onTimeWindow {
                let mx = x(n.start + o)
                var tri = Path()
                tri.move(to: CGPoint(x: mx - 4, y: r.minY - 9)); tri.addLine(to: CGPoint(x: mx + 4, y: r.minY - 9)); tri.addLine(to: CGPoint(x: mx, y: r.minY - 3))
                ctx.fill(tri, with: .color(o > 0 ? Theme.accentHot : Theme.accent2))
            }
        }
        // voce (al netto della latenza stimata)
        var prev: PitchSample?
        var line = Path()
        for s in trace {
            let p = CGPoint(x: x(s.t - report.lag), y: yPos(s.midi, size.height))
            if let q = prev, s.t - q.t < 0.1 { line.addLine(to: p) } else { line.move(to: p) }
            prev = s
        }
        ctx.stroke(line, with: .color(.white.opacity(0.85)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        if let p = playhead {
            ctx.fill(Path(CGRect(x: x(p) - 1, y: 0, width: 2, height: size.height)), with: .color(Theme.accentHot))
            var tri = Path()
            tri.move(to: CGPoint(x: x(p) - 5, y: 0)); tri.addLine(to: CGPoint(x: x(p) + 5, y: 0)); tri.addLine(to: CGPoint(x: x(p), y: 7))
            ctx.fill(tri, with: .color(Theme.accentHot))
        }
    }

    private func dot(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) { RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 10, height: 6); Text(t) }
    }
}
