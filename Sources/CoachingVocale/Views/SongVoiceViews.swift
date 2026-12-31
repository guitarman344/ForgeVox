import SwiftUI
import VoiceCore

/// Scelta del brano da cui ascoltare le parole, con lo stato della ricerca.
struct SongVoiceBar: View {
    @EnvironmentObject var store: PronunciationStore
    @EnvironmentObject var songs: SongLibrary
    @EnvironmentObject var pron: PronunciationSession
    @EnvironmentObject var sep: SeparationEngine
    @ObservedObject var voice: SongVoice
    var text: LyricText

    /// Brani con una traccia voce (non MIDI).
    private var candidates: [Song] { songs.songs.filter { $0.guideKind == .audio && $0.guideFile != nil } }
    private var chosen: Song? { candidates.first { $0.id == text.songID } }

    var body: some View {
        // con la finestra stretta i comandi vanno a capo
        ViewThatFits(in: .horizontal) {
            bar(stacked: false)
            VStack(alignment: .leading, spacing: 8) {
                bar(stacked: true)
                if voice.state == .ready { HStack(spacing: 10) { controls } }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { propose(); load() }
        .onChange(of: text) { _, _ in propose(); load() }
        .onChange(of: songs.songs.count) { _, _ in propose(); load() }
        .onDisappear { voice.stop() }
    }

    @ViewBuilder private var controls: some View {
        Button { voice.toggleReading() } label: {
            Label(voice.reading ? "Ferma" : (voice.cursor == nil ? "Ascolta tutto" : "Riprendi"), systemImage: voice.reading ? "stop.fill" : "play.fill")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 6).background(Capsule().fill(Theme.forge)).contentShape(Capsule())
        }
        .buttonStyle(.plain).disabled(pron.busy).fixedSize()
        .help("Il cantante dice tutto il testo, a tempo come nella canzone. Mentre va, clicca una parola per saltare lì.")
        if voice.cursor != nil {
            Button { voice.restartReading() } label: { Image(systemName: "backward.end.fill").foregroundStyle(Theme.text2) }
                .buttonStyle(.plain).disabled(pron.busy).help("Da capo")
        }
        Picker("", selection: $voice.rate) { Text("1×").tag(1.0); Text("0,75×").tag(0.75); Text("0,5×").tag(0.5) }
            .labelsHidden().pickerStyle(.segmented).fixedSize().help("Velocità dell'ascolto di tutto il testo")
    }

    private func bar(stacked: Bool) -> some View {
        HStack(spacing: 10) {
            Label("Canzone", systemImage: "music.mic").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text2).fixedSize()
            Menu(chosen.map { $0.title.count > 18 ? $0.title.prefix(17) + "…" : $0.title } ?? "Scegli il brano") {
                ForEach(candidates) { s in Button(s.title) { store.link(song: s.id, to: text.id) } }
                if !candidates.isEmpty { Divider() }
                Button("Sfoglia…") { browse() }.disabled(sep.busy || songs.busy != nil)
                if chosen != nil { Button("Nessun brano") { store.link(song: nil, to: text.id) } }
            }
            .fixedSize()
            if sep.busy {
                if case .separating(let p) = sep.state { ProgressView(value: p).frame(width: 90) } else { ProgressView().controlSize(.small) }
                Text("Separo la voce dalla base…").font(.system(size: 11.5)).foregroundStyle(Theme.text3).lineLimit(1)
                Button("Annulla") { sep.cancel() }.controlSize(.small)
            } else if songs.busy != nil {
                ProgressView().controlSize(.small)
                Text("Preparo il brano…").font(.system(size: 11.5)).foregroundStyle(Theme.text3).lineLimit(1)
            } else if case .failed(let why) = sep.state {
                Text(why).font(.system(size: 11.5)).foregroundStyle(Theme.warn).lineLimit(2)
                Button("Chiudi") { sep.clearError() }.controlSize(.small)
            } else if let why = songs.error {
                Text(why).font(.system(size: 11.5)).foregroundStyle(Theme.warn).lineLimit(2)
                Button("Chiudi") { songs.error = nil }.controlSize(.small)
            } else {
                switch voice.state {
                case .none:
                    if chosen == nil {
                        Text("Scegli o sfoglia una canzone per sentire le parole dal cantante.").font(.system(size: 11.5)).foregroundStyle(Theme.text3).lineLimit(2)
                    }
                case .working(let p):
                    ProgressView(value: p).frame(width: 90)
                    Text("Cerco le parole nella voce… (circa un minuto, solo la prima volta)").font(.system(size: 11.5)).foregroundStyle(Theme.text3)
                case .ready:
                    if !stacked { controls }
                case .failed(let why):
                    Text(why).font(.system(size: 11.5)).foregroundStyle(Theme.warn).lineLimit(2)
                    Button("Riprova") { load(retry: true) }.controlSize(.small)
                }
            }
        }
    }

    /// Sceglie un file audio dal Mac e lo collega a questo testo.
    private func browse() {
        guard let file = songs.choose(SongLibrary.audioTypes, prompt: "Scegli il file della canzone") else { return }
        let a = NSAlert()
        a.messageText = "Cosa contiene \"\(file.lastPathComponent)\"?"
        a.informativeText = "Da una canzone completa ForgeVox separa prima la voce dalla base, sul tuo Mac. Il file originale non viene modificato."
        a.addButton(withTitle: "Canzone completa"); a.addButton(withTitle: "Solo la voce"); a.addButton(withTitle: "Annulla")
        let r = a.runModal()
        guard r != .alertThirdButtonReturn else { return }
        let id = text.id
        songs.addVoice(file: file, full: r == .alertFirstButtonReturn, sep: sep) { [weak store] song in store?.link(song: song, to: id) }
    }

    /// Se un solo brano ha un titolo compatibile lo collega da sé ("end" ↔ "In The End"); il controllo vero lo fa l'allineamento.
    private func propose() {
        guard text.songID == nil, text.songOff != true else { return }
        func set(_ s: String) -> Set<String> { Set(s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)) }
        let mine = set(text.title)
        let match = candidates.filter { let o = set($0.title); return !o.isEmpty && !mine.isEmpty && (o.isSubset(of: mine) || mine.isSubset(of: o)) }
        if match.count == 1 { store.link(song: match[0].id, to: text.id) }
    }

    private func load(retry: Bool = false) {
        voice.load(text: text, voice: chosen.flatMap { songs.url($0, $0.guideFile) }, folder: chosen.map(songs.folder), retry: retry)
    }
}

/// Ascolto della riga intera: a sinistra la voce inglese del Mac, a destra il cantante del brano. Normale o lento.
struct LineListenButtons: View {
    @ObservedObject var examples: SpeechExamples
    @ObservedObject var voice: SongVoice
    var line: String
    var row: Int

    var body: some View {
        HStack(spacing: 5) {
            VStack(spacing: 4) {
                button(on: examples.playing == .init(text: line, slow: false), icon: "speaker.wave.2.fill", tint: Theme.text2, help: "Ascolta la riga (voce del Mac)") { examples.toggle(line) }
                button(on: examples.playing == .init(text: line, slow: true), icon: "tortoise.fill", tint: Theme.text2, help: "Ascolta la riga lenta (voce del Mac)") { examples.toggle(line, slow: true) }
            }
            if voice.alignment != nil {
                let ok = voice.has(line: row)
                VStack(spacing: 4) {
                    button(on: voice.playing == .init(line: row, word: nil, slow: false), icon: "music.mic", tint: Theme.accent, help: "Ascolta la riga nella canzone") { voice.toggle(line: row) }
                    button(on: voice.playing == .init(line: row, word: nil, slow: true), icon: "tortoise.fill", tint: Theme.accent, help: "Ascolta la riga nella canzone, rallentata") { voice.toggle(line: row, slow: true) }
                }
                .disabled(!ok).opacity(ok ? 1 : 0.25)
                .help(ok ? "" : "Riga non trovata nella voce del brano")
            }
        }
    }

    private func button(on: Bool, icon: String, tint: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: on ? "stop.fill" : icon)
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(on ? Color.white : tint)
                .frame(width: 30, height: 22)
                .background(Capsule().fill(on ? AnyShapeStyle(Theme.forge) : AnyShapeStyle(Color.white.opacity(0.07))))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(on ? "Ferma" : help)
        .accessibilityLabel(on ? "Ferma" : help)
    }
}

/// Ascolto di una parola: voce del Mac e, se c'è, il cantante del brano.
struct WordListenButtons: View {
    @ObservedObject var examples: SpeechExamples
    @ObservedObject var voice: SongVoice
    var key: String
    /// Righe del testo uguali a quella scelta e posizione della parola tra quelle valutabili.
    var rows: [Int]
    var word: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            caption("VOCE DEL MAC")
            HStack(spacing: 6) {
                button("Ascolta", "speaker.wave.2.fill", examples.playing == .init(text: key, slow: false)) { examples.toggle(key) }
                button("Lento", "tortoise.fill", examples.playing == .init(text: key, slow: true)) { examples.toggle(key, slow: true) }
            }
            if voice.alignment != nil {
                caption("NELLA CANZONE").padding(.top, 4)
                if let row = rows.first(where: { voice.has(line: $0, word: word) }) {
                    HStack(spacing: 6) {
                        button("Ascolta", "music.mic", voice.playing == .init(line: row, word: word, slow: false)) { voice.toggle(line: row, word: word) }
                        button("Lento", "tortoise.fill", voice.playing == .init(line: row, word: word, slow: true)) { voice.toggle(line: row, word: word, slow: true) }
                    }
                } else {
                    Text("Parola non trovata nella voce del brano.").font(.system(size: 11.5)).foregroundStyle(Theme.text3)
                }
            }
        }
    }

    private func caption(_ s: String) -> some View {
        Text(s).font(.system(size: 10, weight: .semibold)).tracking(1).foregroundStyle(Theme.text3)
    }
    private func button(_ t: String, _ icon: String, _ on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(on ? "Ferma" : t, systemImage: on ? "stop.fill" : icon) }.buttonStyle(GhostButtonStyle())
    }
}

/// Tiene in vista la riga che il cantante sta dicendo.
struct ReadingFollower: ViewModifier {
    @ObservedObject var voice: SongVoice
    var proxy: ScrollViewProxy
    func body(content: Content) -> some View {
        content.onChange(of: voice.cursor?.line) { _, l in
            guard voice.reading, let l else { return }
            withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(l, anchor: .center) }
        }
    }
}

/// Riga del testo che segue l'ascolto continuo.
struct FollowingRow: View {
    @ObservedObject var voice: SongVoice
    var row: Int
    var line: String
    var attempt: LineAttempt?
    var textID: UUID
    var body: some View {
        LineRow(row: row, line: line, attempt: attempt, textID: textID,
                singing: voice.reading && voice.cursor?.line == row ? voice.cursor?.word : nil)
    }
}
