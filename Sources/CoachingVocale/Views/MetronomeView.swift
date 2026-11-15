import SwiftUI
import VoiceCore

/// Stato della rilevazione BPM da un file (al posto di @State).
@MainActor
final class TempoProbe: ObservableObject {
    @Published var busy = false
    @Published var fileName: String?
    @Published var result: TempoEstimate?
    @Published var failed = false

    func analyze(_ url: URL) {
        busy = true; failed = false; result = nil
        fileName = url.lastPathComponent
        Task.detached(priority: .userInitiated) {
            let est: TempoEstimate? = (try? AudioFileLoader.mono(url)).flatMap { TempoDetector.estimate($0.samples, sampleRate: $0.sampleRate) }
            await MainActor.run {
                self.busy = false
                self.result = est
                self.failed = est == nil
            }
        }
    }
}

struct MetronomeScreen: View {
    @EnvironmentObject var metro: MetronomeEngine
    @EnvironmentObject var lib: SongLibrary
    @StateObject private var probe = TempoProbe()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SectionTitle(title: "Metronomo", subtitle: "Clic precisi al campione, tap tempo e BPM ricavati dalle tue basi.")
            HStack(alignment: .top, spacing: 18) {
                VStack(spacing: 18) {
                    dial
                    controls
                }
                .frame(maxWidth: .infinity)
                .glass()
                VStack(spacing: 18) {
                    detectCard
                    if lib.songs.contains(where: { $0.bpm != nil }) { songsCard }
                    Spacer(minLength: 0)
                }
                .frame(width: 330)
            }
            Spacer(minLength: 0)
        }
        .padding(28)
    }

    private var tempoName: String {
        let b = metro.settings.bpm
        switch b {
        case ..<60: return "Largo"
        case ..<76: return "Adagio"
        case ..<108: return "Andante"
        case ..<120: return "Moderato"
        case ..<168: return "Allegro"
        default: return "Presto"
        }
    }

    private var dial: some View {
        TimelineView(.animation(minimumInterval: 1 / 60)) { tl in
            let _ = tl.date
            let since = CACurrentMediaTime() - metro.lastClickAt
            let flash = metro.demoFlash ?? (metro.running ? max(0, min(1, 1 - since / 0.18)) : 0)
            let accent = metro.beat == 0 && metro.settings.accent
            VStack(spacing: 18) {
                ZStack {
                    Circle().fill(RadialGradient(colors: [(accent ? Theme.accentHot : Theme.accent).opacity(0.10 + 0.35 * flash), .clear],
                                                 center: .center, startRadius: 20, endRadius: 150))
                    Circle().strokeBorder(Color.white.opacity(0.08), lineWidth: 10)
                    Circle().strokeBorder(Theme.forge, lineWidth: 10).opacity(0.25 + 0.75 * flash)
                        .scaleEffect(1 + 0.03 * flash)
                    VStack(spacing: 0) {
                        Text("\(Int(metro.settings.bpm.rounded()))").font(.system(size: 84, weight: .heavy, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white).contentTransition(.numericText())
                        Text("BPM · \(tempoName)").font(.system(size: 13, weight: .semibold)).tracking(1).foregroundStyle(Theme.text2)
                    }
                }
                .frame(width: 250, height: 250)
                HStack(spacing: 12) {
                    ForEach(0..<metro.settings.beatsPerBar, id: \.self) { i in
                        let on = metro.running && metro.beat == i
                        let strong = i == 0 || (metro.settings.beatsPerBar == 6 && i == 3)
                        Circle().fill(on ? AnyShapeStyle(Theme.forge) : AnyShapeStyle(Color.white.opacity(strong ? 0.22 : 0.12)))
                            .frame(width: strong ? 18 : 13, height: strong ? 18 : 13)
                            .shadow(color: on ? Theme.accentHot.opacity(0.8) : .clear, radius: 8)
                    }
                }
                .frame(height: 20)
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 16) {
            HStack(spacing: 10) {
                step(-5); step(-1)
                Slider(value: Binding(get: { metro.settings.bpm }, set: { metro.settings.bpm = $0.rounded() }), in: 30...260)
                    .frame(maxWidth: 320)
                step(1); step(5)
            }
            HStack(spacing: 12) {
                Button { metro.toggle() } label: {
                    Label(metro.running ? "Ferma" : "Avvia", systemImage: metro.running ? "stop.fill" : "play.fill").frame(width: 92)
                }
                .buttonStyle(ForgeButtonStyle()).keyboardShortcut(.space, modifiers: [])
                Button { metro.tapNow() } label: { Label("Tap", systemImage: "hand.tap.fill") }
                    .buttonStyle(GhostButtonStyle()).keyboardShortcut("t", modifiers: [])
                    .help("Tocca a tempo (anche con il tasto T): bastano 3–4 tocchi")
            }
            HStack(spacing: 22) {
                labeled("Battuta") {
                    Picker("", selection: $metro.settings.beatsPerBar) {
                        Text("2/4").tag(2); Text("3/4").tag(3); Text("4/4").tag(4); Text("6/8").tag(6)
                    }
                    .pickerStyle(.segmented).frame(width: 200)
                }
                labeled("Suddivisione") {
                    Picker("", selection: $metro.settings.subdivision) {
                        Text("♩").tag(1); Text("♫").tag(2); Text("3").tag(3); Text("♬").tag(4)
                    }
                    .pickerStyle(.segmented).frame(width: 170)
                    .help("Movimenti, ottavi, terzine, sedicesimi")
                }
            }
            HStack(spacing: 22) {
                Toggle("Accento sull'1", isOn: $metro.settings.accent).toggleStyle(.switch).controlSize(.small)
                    .font(.system(size: 12)).foregroundStyle(Theme.text2)
                HStack(spacing: 8) {
                    Image(systemName: "speaker.wave.2.fill").foregroundStyle(Theme.text3)
                    Slider(value: $metro.volume, in: 0...1).frame(width: 140).controlSize(.small)
                }
            }
            Text("Spazio avvia e ferma · T per il tap tempo · i BPM si cambiano anche mentre suona.")
                .font(.system(size: 11)).foregroundStyle(Theme.text3)
        }
    }

    private func step(_ d: Double) -> some View {
        Button(d > 0 ? "+\(Int(d))" : "\(Int(d))") { metro.nudge(d) }
            .buttonStyle(GhostButtonStyle()).font(.system(size: 12, weight: .semibold).monospacedDigit())
    }

    private func labeled<C: View>(_ t: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(t.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(1).foregroundStyle(Theme.text3)
            c()
        }
    }

    private var detectCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("BPM da una base").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            Text("Scegli un tuo file audio: trovo il tempo dagli attacchi di batteria e strumenti.")
                .font(.system(size: 12)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
            Button {
                if let u = lib.choose(SongLibrary.audioTypes, prompt: "Scegli una base audio") { probe.analyze(u) }
            } label: { Label("Scegli un file audio…", systemImage: "waveform.badge.magnifyingglass") }
                .buttonStyle(GhostButtonStyle()).disabled(probe.busy)
            if probe.busy { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Ascolto \(probe.fileName ?? "")…").font(.system(size: 12)).foregroundStyle(Theme.text2) } }
            if probe.failed { Text("Non trovo una pulsazione chiara in questo file.").font(.system(size: 12)).foregroundStyle(Theme.warn) }
            if let r = probe.result {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(String(format: r.rounded == r.rounded.rounded() ? "%.0f" : "%.1f", r.rounded))
                        .font(.system(size: 30, weight: .heavy, design: .rounded).monospacedDigit()).foregroundStyle(.white)
                    Text("BPM").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.text3)
                    Spacer()
                    Text(probe.fileName ?? "").font(.system(size: 11)).foregroundStyle(Theme.text3).lineLimit(1)
                }
                HStack(spacing: 6) {
                    Button("Usa") { metro.settings.bpm = r.rounded.rounded() }.buttonStyle(ForgeButtonStyle())
                    Button("½×") { metro.settings.bpm = (r.rounded / 2).rounded() }.buttonStyle(GhostButtonStyle())
                    Button("2×") { metro.settings.bpm = (r.rounded * 2).rounded() }.buttonStyle(GhostButtonStyle())
                }
                if r.confidence < 0.3 {
                    Text("Pulsazione poco netta: controlla a orecchio, anche con il tap tempo.").font(.system(size: 11)).foregroundStyle(Theme.warn)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
    }

    private var songsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Dai tuoi brani").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            ForEach(lib.songs.filter { $0.bpm != nil }.prefix(6)) { s in
                Button { metro.settings.bpm = s.bpm!.rounded(); metro.settings.beatsPerBar = s.beatsPerBar } label: {
                    HStack {
                        Text(s.title).font(.system(size: 12.5)).foregroundStyle(.white).lineLimit(1)
                        Spacer()
                        Text("\(Int(s.bpm!.rounded())) BPM").font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(Theme.accent)
                    }
                    .padding(.vertical, 3).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
    }
}
