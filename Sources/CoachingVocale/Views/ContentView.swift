import SwiftUI
import VoiceCore

enum AppSection: String, CaseIterable, Identifiable {
    case profile, history, warmup, songs, pronunciation, karaoke, metronome
    var id: String { rawValue }
    var title: String {
        switch self {
        case .profile: return "Profilo vocale"
        case .history: return "Progressi"
        case .warmup: return "Riscaldamento"
        case .songs: return "Analisi brani"
        case .pronunciation: return "Pronuncia inglese"
        case .karaoke: return "Cover e karaoke"
        case .metronome: return "Metronomo"
        }
    }
    var icon: String {
        switch self {
        case .profile: return "waveform.and.person.filled"
        case .history: return "chart.line.uptrend.xyaxis"
        case .warmup: return "flame"
        case .songs: return "music.note.list"
        case .pronunciation: return "character.bubble"
        case .karaoke: return "music.mic"
        case .metronome: return "metronome"
        }
    }
    var available: Bool { true }
}

/// Stato dell'interfaccia (al posto di @State, che con i soli Command Line Tools non compila).
@MainActor
final class UIState: ObservableObject {
    @Published var section: AppSection = .profile
}

struct ContentView: View {
    @EnvironmentObject var audio: LiveAudioModel
    @EnvironmentObject var session: VoiceTestSession
    @EnvironmentObject var store: ProfileStore
    @EnvironmentObject var warmup: WarmupSession
    @EnvironmentObject var wstore: WarmupStore
    @EnvironmentObject var songs: SongLibrary
    @EnvironmentObject var singer: SongSession
    @EnvironmentObject var metro: MetronomeEngine
    @EnvironmentObject var pstore: PronunciationStore
    @EnvironmentObject var pron: PronunciationSession
    @EnvironmentObject var sep: SeparationEngine
    @StateObject private var ui = UIState()

    var body: some View {
        HStack(spacing: 0) {
            Sidebar()
                .frame(width: 236)
            Rectangle().fill(Theme.stroke).frame(width: 1)
            Group {
                if audio.permissionDenied {
                    PermissionView()
                } else {
                    switch ui.section {
                    case .profile: ProfileScreen()
                    case .history: HistoryScreen()
                    case .warmup: WarmupScreen()
                    case .songs: SongsScreen()
                    case .metronome: MetronomeScreen()
                    case .pronunciation: PronunciationScreen()
                    case .karaoke: KaraokeScreen()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(AuroraBackground())
        .environmentObject(ui)
        .preferredColorScheme(.dark)
        .tint(Theme.accent)
        .task { await setup() }
        .onChange(of: ui.section) { _, new in
            if new != .warmup, warmup.running { warmup.stop() }
            if new != .songs, singer.running { singer.cancel() }
            if new != .songs { singer.stopReview() }
            if new != .pronunciation { pron.cancel() }
        }
        // un solo suono alla volta: il metronomo si ferma quando parte un esercizio o un brano
        .onChange(of: singer.running) { _, on in if on { metro.stop() } }
        .onChange(of: singer.reviewing) { _, on in if on { metro.stop() } }
        .onChange(of: singer.cal) { _, c in if case .running = c { metro.stop() } }
        .onChange(of: warmup.running) { _, on in if on { metro.stop() } }
        .onChange(of: audio.sampleRate) { _, sr in singer.inputSampleRate = sr }
    }

    private func setup() async {
        session.onResult = { store.add($0) }
        warmup.onRecord = { [weak wstore] in wstore?.add($0) }
        singer.onAttempt = { [weak songs] a, id in songs?.addAttempt(a, to: id) }
        singer.recorder = audio.recorder
        pron.recorder = audio.recorder
        pron.lexicon = { [weak pstore] in pstore?.lexicon }
        pron.onReport = { [weak pstore] r, line, id in pstore?.record(r, line: line, in: id) }
        audio.frameListener = { [weak session, weak warmup, weak singer, weak pron] f in
            pron?.handle(f)
            session?.handle(f)
            warmup?.handle(f)
            singer?.handle(f)
        }
        audio.onRestart = { [weak session, weak warmup, weak singer] in
            session?.audioRestarted()
            warmup?.audioRestarted()
            singer?.audioRestarted()
        }
        if let dir = ProcessInfo.processInfo.environment["FORGEVOX_PRONBENCH"] {
            pstore.loadLexiconNow()
            if let lex = pstore.lexicon { await PronBench.run(dir: dir, lexicon: lex) }
            NSApp.terminate(nil)
            return
        }
        if let file = ProcessInfo.processInfo.environment["FORGEVOX_KARAOKETEST"], let out = ProcessInfo.processInfo.environment["FORGEVOX_KARAOKETEST_OUT"] {
            await KaraokeTest.run(file: file, out: out, sep: sep, lib: songs)
            NSApp.terminate(nil)
            return
        }
        if let path = ProcessInfo.processInfo.environment["FORGEVOX_SONGVOICETEST"] {
            await SongVoiceTest.run(to: path, store: pstore, songs: songs, pron: pron, sep: sep)
            NSApp.terminate(nil)
            return
        }
        if let path = ProcessInfo.processInfo.environment["FORGEVOX_PRONTEST"] {
            pstore.loadLexiconNow()
            if let lex = pstore.lexicon { await PronTest.run(to: path, lexicon: lex) }
            NSApp.terminate(nil)
            return
        }
        if let scenario = DemoMode.scenario {
            audio.startDemo()
            switch scenario {
            case "phase":
                session.begin(); session.step = .ascent; session.startRecording()
            case "comfortable":
                session.begin(); session.startRecording()
            case "result":
                session.show(DemoMode.sampleResult())
            case "history":
                store.useDemo(DemoMode.sampleHistory()); ui.section = .history
            case "karaoke", "karaokerun":
                var list = DemoMode.sampleSongs()
                list[0].title = "La mia cover (demo)"; list[0].origin = "separazione"; list[0].guideKind = .audio; list[0].transposeSemis = -3
                list[1].origin = "separazione"
                songs.useDemo(list)
                if scenario == "karaokerun" { sep.showDemo(progress: 0.62, title: "Nuova cover.m4a") } else { sep.demo = true }
                ui.section = .karaoke
            case "songsempty":
                songs.useDemo([]); ui.section = .songs
            case "songs", "songrun", "songreport", "latency":
                store.useDemo(DemoMode.sampleHistory())
                singer.demo = true
                var list = DemoMode.sampleSongs()
                singer.showDemoReport(list[0])
                if var a = singer.attempt {
                    var older = a
                    older.id = UUID(); older.date = Date().addingTimeInterval(-86400 * 2)
                    older.report.score = max(0, a.report.score - 9); older.report.pitchScore = max(0, a.report.pitchScore - 11)
                    a.date = Date().addingTimeInterval(-1800)
                    list[0].attempts = [older, a]
                }
                songs.useDemo(list)
                ui.section = .songs
                if scenario == "songs" || scenario == "latency" { singer.close() }
                if scenario == "latency" { singer.calibrate(); singer.showCalibration = true }
                if scenario == "songrun" { singer.startDemoRun(list[0], at: 17.2) }
                if scenario == "songreport", let a = list[0].attempts.last { singer.show(a, of: list[0]); singer.playReview(from: 6.0) }
            case "pronunciaempty":
                pstore.useDemo([]); ui.section = .pronunciation
            case "pronuncia", "pronunciarec":
                pstore.loadLexiconNow()
                var t = LyricText(title: "Silver Haze (mio inedito)", text: PronunciationSession.demoText)
                if let lex = pstore.lexicon { t.results = PronunciationSession.demoResults(lex) }
                var cover = DemoMode.sampleSongs()[0]
                cover.title = "Silver Haze"; cover.guideKind = .audio; cover.guideFile = "voce.m4a"
                songs.useDemo([cover]); t.songID = cover.id
                let keys = SongAlignment.words(of: t)
                pron.song.showDemo(SongAlignment(words: keys, lines: keys.enumerated().map { i, l in l.indices.map { [Double(i * 4) + Double($0) * 0.4, Double(i * 4) + Double($0) * 0.4 + 0.3] } }))
                pstore.useDemo([t, LyricText(title: "Frasi di riscaldamento", text: "Think of three things\nHold your breath and let it go")])
                ui.section = .pronunciation
                if ProcessInfo.processInfo.environment["FORGEVOX_DEMO_READING"] != nil { pron.song.showDemoReading(.init(line: 1, word: 3)) }
                if scenario == "pronuncia" { pron.selection = ("Through the thin and silver haze", 2) }
                else { pron.selection = ("I hear the rhythm of your heart", 3); pron.showDemoRecording("And I'm still dreaming of the start") }
            case "metronome":
                songs.useDemo(DemoMode.sampleSongs())
                metro.showDemo(bpm: 96)
                ui.section = .metronome
            case "warmup", "warmuprun", "warmupdone":
                store.useDemo(DemoMode.sampleHistory())
                wstore.useDemo(DemoMode.sampleWarmups())
                ui.section = .warmup
                let r = store.profiles.last.flatMap(SafeRange.init(profile:)) ?? .fallback(.male)
                if scenario == "warmuprun" { warmup.startDemoRun(range: r) }
                if scenario == "warmupdone" { warmup.showDemoSummary(range: r) }
            default: break
            }
            if let path = DemoMode.snapshotPath {
                if let w = ProcessInfo.processInfo.environment["FORGEVOX_SNAPSHOT_WIDTH"].flatMap(Double.init), let win = NSApp.windows.first(where: { $0.isVisible }) {
                    win.setContentSize(NSSize(width: w, height: 760))
                }
                try? await Task.sleep(for: .seconds(3.5))
                DemoMode.snapshot(to: path)
                NSApp.terminate(nil)
            }
        } else {
            await audio.bootstrap()
        }
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @EnvironmentObject var ui: UIState
    @EnvironmentObject var store: ProfileStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Logo().padding(.horizontal, 18).padding(.top, 34).padding(.bottom, 26)

            sectionLabel("Allenamento")
            ForEach([AppSection.profile, .warmup, .history]) { item($0) }
            sectionLabel("Brani").padding(.top, 14)
            ForEach([AppSection.songs, .karaoke, .pronunciation, .metronome]) { item($0) }

            Spacer(minLength: 12)
            InputCard().padding(12)
        }
        .background(Color.black.opacity(0.25))
    }

    private func sectionLabel(_ t: String) -> some View {
        Text(t.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(1.2)
            .foregroundStyle(Theme.text3).padding(.horizontal, 22).padding(.bottom, 6)
    }

    private func item(_ s: AppSection) -> some View {
        let active = ui.section == s
        return Button {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { ui.section = s }
        } label: {
            HStack(spacing: 11) {
                Image(systemName: s.icon).font(.system(size: 14, weight: .semibold))
                    .frame(width: 20)
                    .foregroundStyle(active ? AnyShapeStyle(Theme.forge) : AnyShapeStyle(Theme.text2))
                Text(s.title).font(.system(size: 13.5, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? .white : (s.available ? Theme.text2 : Theme.text3))
                Spacer()
                if s == .history, !store.profiles.isEmpty {
                    Text("\(store.profiles.count)").font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Theme.text2)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Capsule().fill(.white.opacity(0.08)))
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(active ? Color.white.opacity(0.08) : .clear)
            )
            .overlay(alignment: .leading) {
                if active {
                    Capsule().fill(Theme.forge).frame(width: 3, height: 18).offset(x: -1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
    }
}

struct Logo: View {
    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.forge)
                    .frame(width: 34, height: 34)
                    .shadow(color: Theme.accentHot.opacity(0.5), radius: 10, y: 3)
                Image(systemName: "waveform").font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text("ForgeVox").font(.system(size: 18, weight: .bold, design: .rounded)).foregroundStyle(.white)
                Text("vocal coach").font(.system(size: 10.5, weight: .medium)).tracking(1.5).foregroundStyle(Theme.text3)
            }
        }
    }
}

/// Riquadro ingresso audio: dispositivo, canale, livello, soglia, stato.
struct InputCard: View {
    @EnvironmentObject var audio: LiveAudioModel
    @EnvironmentObject var session: VoiceTestSession

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "mic.fill").foregroundStyle(Theme.accent)
                Text("Ingresso").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                Spacer()
                statusDot
            }
            Picker("", selection: Binding(get: { audio.selectedUID ?? "" }, set: { audio.select(uid: $0) })) {
                ForEach(audio.devices) { d in Text(d.name).tag(d.uid) }
            }
            .labelsHidden().controlSize(.small)
            .disabled(session.recording)

            HStack(spacing: 6) {
                Picker("", selection: Binding(get: { audio.channel }, set: { audio.select(channel: $0) })) {
                    ForEach(0..<max(1, audio.channelCount), id: \.self) { c in Text(audio.channelName(c)).tag(c) }
                }
                .labelsHidden().controlSize(.small)
                .disabled(session.recording)
                Button { audio.refreshDevices(); audio.restart() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).foregroundStyle(Theme.text2)
                    .help("Aggiorna i dispositivi e riavvia l'ascolto")
                    .disabled(session.recording)
            }

            LevelMeter(db: audio.levelDB, gate: audio.gateDB).frame(height: 8)

            HStack(spacing: 6) {
                Text("Soglia").font(.system(size: 10.5)).foregroundStyle(Theme.text3)
                Slider(value: Binding(get: { Double(audio.gateDB) }, set: { audio.gateDB = Float($0) }), in: -75...(-25))
                    .controlSize(.mini)
                Text("\(Int(audio.gateDB))").font(.system(size: 10.5).monospacedDigit()).foregroundStyle(Theme.text3)
                    .frame(width: 24, alignment: .trailing)
            }
            .help("Sotto questa soglia (dBFS) il suono viene ignorato. Alzala se l'app rileva rumore di fondo.")

            if let c = audio.suggestedChannel, !session.recording {
                Button { audio.select(channel: c) } label: {
                    Label("Sento voce sul canale \(c + 1): usa quello", systemImage: "arrow.triangle.swap")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .buttonStyle(.plain).foregroundStyle(Theme.accent)
            } else if let note = audio.fallbackNote {
                Text(note).font(.system(size: 10.5)).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
            } else if let hint = statusHint {
                Text(hint).font(.system(size: 10.5)).foregroundStyle(Theme.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .glass(radius: 14, padding: 12)
    }

    private var statusHint: String? {
        if let e = audio.errorMessage { return e }
        if audio.running && audio.silentFor > 3 {
            return audio.selectedDevice?.isFocusrite == true
                ? "Nessun segnale. L'Aston Origin vuole il +48V acceso sulla Scarlett: controlla anche gain e canale."
                : "Nessun segnale dal microfono."
        }
        return nil
    }

    private var statusDot: some View {
        let color: Color = audio.errorMessage != nil ? Theme.bad : (audio.running ? (audio.silentFor > 3 ? Theme.warn : Theme.good) : Theme.text3)
        return HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7).shadow(color: color, radius: 4)
            Text(audio.running ? "\(Int(audio.sampleRate / 1000)) kHz" : "spento")
                .font(.system(size: 10.5).monospacedDigit()).foregroundStyle(Theme.text3)
        }
    }
}

struct LevelMeter: View {
    var db: Float
    var gate: Float
    var body: some View {
        GeometryReader { g in
            let norm = { (v: Float) -> CGFloat in CGFloat(max(0, min(1, (v + 70) / 70))) }
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.07))
                Capsule()
                    .fill(LinearGradient(colors: [Theme.good, Theme.good, Theme.warn, Theme.bad], startPoint: .leading, endPoint: .trailing))
                    .mask(alignment: .leading) { Capsule().frame(width: g.size.width * norm(db)) }
                Capsule().fill(Color.white.opacity(0.85)).frame(width: 2, height: g.size.height + 4)
                    .offset(x: g.size.width * norm(gate) - 1)
            }
        }
        .animation(.linear(duration: 0.06), value: db)
    }
}

struct PermissionView: View {
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "mic.slash.circle.fill").font(.system(size: 56)).foregroundStyle(Theme.bad)
            Text("Accesso al microfono negato").font(.title2.bold()).foregroundStyle(.white)
            Text("Apri Impostazioni di Sistema → Privacy e sicurezza → Microfono, attiva ForgeVox e riapri l'app.")
                .multilineTextAlignment(.center).foregroundStyle(Theme.text2).frame(maxWidth: 420)
            Button("Apri le impostazioni del microfono") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(ForgeButtonStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
