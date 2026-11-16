import SwiftUI
import VoiceCore

/// Bozza del nuovo karaoke (al posto di @State).
@MainActor
final class KaraokeDraft: ObservableObject {
    @Published var file: URL?
    @Published var title = ""
    func reset() { file = nil; title = "" }
}

/// Cover e karaoke: da un file dell'utente ricava la base senza voce e la melodia, e crea un brano da cantare.
struct KaraokeScreen: View {
    @EnvironmentObject var lib: SongLibrary
    @EnvironmentObject var sep: SeparationEngine
    @EnvironmentObject var ui: UIState
    @StateObject private var draft = KaraokeDraft()

    var karaoke: [Song] { lib.songs.filter(\.fromSeparation) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SectionTitle(title: "Cover e karaoke", subtitle: "Da un tuo file audio ricavo la base senza voce e la melodia da seguire.")
            HStack(alignment: .top, spacing: 18) {
                VStack(spacing: 14) {
                    newCard
                    notes
                }
                .frame(width: 440)
                listCard
            }
            Spacer(minLength: 0)
        }
        .padding(28)
    }

    private var newCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Nuovo karaoke").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
            if sep.busy {
                progress
            } else {
                Button {
                    if let u = lib.choose(SongLibrary.audioTypes, prompt: "Scegli il brano completo (con la voce)") {
                        draft.file = u
                        if draft.title.isEmpty { draft.title = u.deletingPathExtension().lastPathComponent }
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: draft.file == nil ? "waveform.badge.plus" : "waveform").font(.system(size: 20)).foregroundStyle(Theme.accent).frame(width: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(draft.file?.lastPathComponent ?? "Scegli un file audio").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                            Text(draft.file == nil ? "Il brano completo, con la voce: MP3, WAV, M4A, AIFF" : "Tocca per cambiare file").font(.system(size: 11.5)).foregroundStyle(Theme.text3)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.04)))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.stroke))
                }
                .buttonStyle(.plain)
                if draft.file != nil {
                    TextField("Titolo", text: $draft.title).textFieldStyle(.roundedBorder)
                }
                if let why = sep.unavailable {
                    Label(why, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
                }
                if case .failed(let msg) = sep.state {
                    Label(msg, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    guard let f = draft.file else { return }
                    sep.start(file: f, title: draft.title) { base, voce, title in
                        lib.importSong(title: title, backing: base, guide: voce, origin: "separazione")
                    }
                    draft.reset()
                } label: { Label("Separa voce e base", systemImage: "square.stack.3d.down.right") }
                    .buttonStyle(ForgeButtonStyle())
                    .disabled(draft.file == nil || sep.unavailable != nil)
            }
            if let b = lib.busy {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(b + " (melodia, tempo e tonalità)").font(.system(size: 12)).foregroundStyle(Theme.text2) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(sep.currentTitle).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
            let (label, value): (String, Double?) = {
                switch sep.state {
                case .preparing: return ("Preparo l'audio…", nil)
                case .separating(let p): return ("Separo voce e base: \(Int((p * 100).rounded()))%", p)
                case .saving: return ("Salvo le tracce…", nil)
                default: return ("", nil)
                }
            }()
            if let value {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.08))
                        Capsule().fill(Theme.forge).frame(width: max(8, g.size.width * CGFloat(value)))
                    }
                }
                .frame(height: 8)
            } else {
                ProgressView().progressViewStyle(.linear)
            }
            HStack {
                Text(label).font(.system(size: 12)).foregroundStyle(Theme.text2)
                Spacer()
                Button("Annulla") { sep.cancel() }.buttonStyle(GhostButtonStyle())
            }
            Text("Di solito serve meno della durata del brano. Puoi usare le altre sezioni nel frattempo.").font(.system(size: 11)).foregroundStyle(Theme.text3)
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 9) {
            note("lock.shield", "Usa file tuoi o che hai il diritto di usare. Tutto resta sul Mac: niente viene caricato in rete, e l'app non contiene né scarica brani.")
            note("music.mic", "Ottieni la base senza voce e la voce isolata come guida, con volume regolabile. La melodia da seguire è ricavata dalla voce.")
            note("arrow.up.arrow.down", "In Analisi brani puoi cambiare tonalità: base, guida e melodia si spostano insieme.")
            note("info.circle", "La separazione non è perfetta: nella base possono restare tracce di voce, e cori o doppie voci possono confondere la melodia.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(radius: 16, padding: 14)
    }

    private func note(_ icon: String, _ t: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: icon).font(.system(size: 12)).foregroundStyle(Theme.accent2).frame(width: 18)
            Text(t).font(.system(size: 11.5)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var listCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("I tuoi karaoke").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
            if karaoke.isEmpty {
                Text("Qui compaiono i brani separati. Poi li canti in Analisi brani, con punteggio di intonazione e tempo.")
                    .font(.system(size: 12.5)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(karaoke) { s in
                HStack(spacing: 12) {
                    Image(systemName: "music.mic").font(.system(size: 15)).foregroundStyle(Theme.accent).frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                        Text([s.currentKey?.name, s.bpm.map { "\(Int($0.rounded())) BPM" }, timeLabel(s.duration), "\(s.melody.count) note",
                              s.transpose != 0 ? String(format: "%+d semitoni", s.transpose) : nil].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 11.5)).foregroundStyle(Theme.text3).lineLimit(1)
                    }
                    Spacer()
                    if let b = s.best { Text("\(b)").font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(scoreColor(b)) }
                    Button { lib.selectedID = s.id; ui.section = .songs } label: { Label("Canta", systemImage: "mic.fill") }
                        .buttonStyle(GhostButtonStyle())
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.035)))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.stroke))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
    }
}
