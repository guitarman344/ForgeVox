import AppKit
import SwiftUI
import VoiceCore

/// Bozza di un testo (al posto di @State).
@MainActor
final class TextDraft: ObservableObject {
    @Published var open = false
    @Published var editingID: UUID?
    @Published var title = ""
    @Published var text = ""
    func new() { editingID = nil; title = ""; text = ""; open = true }
    func edit(_ t: LyricText) { editingID = t.id; title = t.title; text = t.text; open = true }
}

/// Disposizione a capo automatico (parole del testo).
struct WordFlow: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 600
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW { y += rowH + lineSpacing; x = 0; rowH = 0 }
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX { y += rowH + lineSpacing; x = bounds.minX; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}

func pronColor(_ g: WordResult.Grade?) -> Color {
    switch g {
    case .good: return Theme.good
    case .unclear: return Theme.warn
    case .wrong: return Theme.bad
    case .missed: return Color.white.opacity(0.35)
    case .unknown, .none: return Theme.text2
    }
}

struct PronunciationScreen: View {
    @EnvironmentObject var store: PronunciationStore
    @EnvironmentObject var pron: PronunciationSession
    @StateObject private var draft = TextDraft()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .bottom) {
                SectionTitle(title: "Pronuncia inglese", subtitle: "Gli errori tipici di chi parla italiano, parola per parola, sul testo che porti tu.")
                Spacer()
                Button { draft.new() } label: { Label("Nuovo testo", systemImage: "plus") }.buttonStyle(ForgeButtonStyle())
            }
            if draft.open {
                TextEditorCard(draft: draft)
            } else if store.texts.isEmpty {
                PronEmpty(draft: draft)
            } else {
                HStack(alignment: .top, spacing: 18) {
                    TextList().frame(width: 230)
                    if let t = store.selected { PronDetail(text: t, draft: draft) }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(28)
        .onAppear { pron.prepareEngine() }
    }
}

struct PronEmpty: View {
    @ObservedObject var draft: TextDraft
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Come funziona", systemImage: "character.bubble").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
            step("1", "doc.text", "Incolla il testo", "Il testo di un tuo brano o qualunque frase in inglese. Resta sul tuo Mac: l'app non contiene né scarica testi.")
            step("2", "exclamationmark.bubble", "Vedi i punti delicati", "Ogni parola con un suono difficile per un italiano (TH, H aspirata, vocali brevi e lunghe, finali…) è sottolineata, con IPA, consiglio ed esempio audio.")
            step("3", "mic", "Leggi o canta una riga", "Il riconoscimento vocale del Mac, senza cloud, ascolta cosa arriva all'orecchio di un madrelingua: verde, giallo o rosso parola per parola.")
            Button { draft.new() } label: { Label("Aggiungi il primo testo", systemImage: "plus") }.buttonStyle(ForgeButtonStyle()).padding(.top, 4)
        }
        .frame(maxWidth: 640, alignment: .leading)
        .glass()
    }
    private func step(_ n: String, _ icon: String, _ t: String, _ d: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(n).font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(.white).frame(width: 26, height: 26).background(Circle().fill(Theme.forge))
            VStack(alignment: .leading, spacing: 3) {
                Label(t, systemImage: icon).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.white)
                Text(d).font(.system(size: 12.5)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct TextEditorCard: View {
    @EnvironmentObject var store: PronunciationStore
    @ObservedObject var draft: TextDraft
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(draft.editingID == nil ? "Nuovo testo" : "Modifica testo").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
            TextField("Titolo", text: $draft.title).textFieldStyle(.roundedBorder).frame(maxWidth: 420)
            TextEditor(text: $draft.text)
                .font(.system(size: 14))
                .scrollContentBackground(.hidden)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.25)))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.stroke))
                .frame(minHeight: 260)
            Text("Una riga per verso. Le righe tra parentesi quadre ([Chorus]) vengono saltate. Il testo lo inserisci tu e resta sul tuo Mac.")
                .font(.system(size: 11.5)).foregroundStyle(Theme.text3)
            HStack {
                Button("Annulla") { draft.open = false }.buttonStyle(GhostButtonStyle())
                Button {
                    var t = store.texts.first { $0.id == draft.editingID } ?? LyricText(title: "", text: "")
                    t.title = draft.title.trimmingCharacters(in: .whitespaces).isEmpty ? (Lyrics.lines(draft.text).first ?? "Testo") : draft.title
                    t.text = draft.text
                    t.results = t.results.filter { Lyrics.lines(draft.text).contains($0.key) }
                    store.save(t)
                    draft.open = false
                } label: { Label("Salva", systemImage: "checkmark") }
                    .buttonStyle(ForgeButtonStyle()).disabled(Lyrics.lines(draft.text).isEmpty)
            }
        }
        .glass()
    }
}

struct TextList: View {
    @EnvironmentObject var store: PronunciationStore
    var body: some View {
        VStack(spacing: 8) {
            ForEach(store.texts) { t in
                let on = store.selected?.id == t.id
                Button { store.selectedID = t.id } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(t.title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                        Text("\(t.lines.count) righe · \(t.results.count) provate").font(.system(size: 11.5)).foregroundStyle(Theme.text3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(on ? 0.09 : 0.03)))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(on ? Theme.accent.opacity(0.5) : Theme.stroke))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct PronDetail: View {
    @EnvironmentObject var store: PronunciationStore
    @EnvironmentObject var pron: PronunciationSession
    @EnvironmentObject var audio: LiveAudioModel
    var text: LyricText
    @ObservedObject var draft: TextDraft
    @AppStorage("pronReadable") private var showReadable = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
        header
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 14) {
                if let m = pron.message {
                    Label(m, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12.5)).foregroundStyle(Theme.warn)
                        .fixedSize(horizontal: false, vertical: true).glass(radius: 14, padding: 12)
                }
                if store.lexicon == nil {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text(store.lexiconError ?? "Carico il dizionario di pronuncia…").font(.system(size: 12)).foregroundStyle(Theme.text2) }
                }
                if store.lexicon != nil {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Toggle("Come si legge", isOn: $showReadable).toggleStyle(.checkbox)
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text2).fixedSize()
                        if showReadable {
                            Text(ReadableSpelling.legend).font(.system(size: 11)).foregroundStyle(Theme.text3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                SongVoiceBar(voice: pron.song, text: text)
                ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(text.lines.enumerated()), id: \.offset) { i, line in
                            FollowingRow(voice: pron.song, row: i, line: line, attempt: text.results[line], textID: text.id)
                        }
                    }
                    .padding(.trailing, 20)   // spazio per la barra, che a volte si sovrappone al contenuto
                    .background(AlwaysVisibleScroller())
                }
                .scrollIndicators(.visible)
                .modifier(ReadingFollower(voice: pron.song, proxy: proxy))
                }
                Label("Il riconoscimento capisce parole, non singoli suoni: se una parola esce come un'altra parola inglese ti dico quale suono è cambiato; se esce giusta, è comprensibile (non per forza perfetta). Il giudizio è indicativo.", systemImage: "info.circle")
                    .font(.system(size: 11)).foregroundStyle(Theme.text3).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            ScrollView {
                VStack(spacing: 14) {
                    WordPanel(text: text)
                    SummaryCard(text: text)
                }
            }
            .scrollIndicators(.automatic)
            .frame(width: 300)
        }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text(text.title).font(.system(size: 21, weight: .bold, design: .rounded)).foregroundStyle(.white).lineLimit(1)
                HStack(spacing: 6) {
                    let words = text.lines.flatMap(Lyrics.words).filter { !$0.key.isEmpty }
                    Pill(text: "\(text.lines.count) righe", color: Theme.text2)
                    Pill(text: "\(words.count) parole", color: Theme.text2)
                    let hard = Set(words.map(\.key)).filter { store.spots($0).reduce(0) { $0 + $1.kind.weight } >= 3 }.count
                    if store.lexicon != nil { Pill(text: "\(hard) parole delicate", color: Theme.accent) }
                }
                .fixedSize()
            }
            .layoutPriority(1)
            Spacer()
            enginePill
            Picker("", selection: $pron.sung) { Text("Parlato").tag(false); Text("Cantato").tag(true) }
                .pickerStyle(.segmented).frame(width: 170)
                .help("Nel canto le vocali modificate per stile (ship → sheep, I → Ah) pesano meno")
            Button { draft.edit(text) } label: { Image(systemName: "pencil") }.buttonStyle(GhostButtonStyle()).help("Modifica il testo")
            Button {
                let a = NSAlert()
                a.messageText = "Eliminare \"\(text.title)\"?"
                a.informativeText = "Il testo e i risultati vengono cancellati."
                a.addButton(withTitle: "Elimina"); a.addButton(withTitle: "Annulla")
                if a.runModal() == .alertFirstButtonReturn { store.delete(text) }
            } label: { Image(systemName: "trash") }.buttonStyle(GhostButtonStyle()).help("Elimina il testo")
        }
    }
}

extension PronDetail {
    /// Stato del motore: giudici suono per suono oppure solo il riconoscimento di base.
    @ViewBuilder var enginePill: some View {
        switch pron.engine {
        case .ready(let phone, let whisper):
            Label(phone && whisper ? "Suono per suono" : "Suono per suono (parziale)", systemImage: "waveform.badge.magnifyingglass")
                .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.good).lineLimit(1).fixedSize()
                .help(phone && whisper ? "Attivi il giudice a fonemi (TH, H, R, vocali) e Whisper (parole scambiate)." : (phone ? "Attivo solo il giudice a fonemi." : "Attivo solo Whisper: manca il modello a fonemi (disco esterno scollegato?)."))
        case .loading:
            HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Carico i modelli…").font(.system(size: 11.5)).foregroundStyle(Theme.text3).lineLimit(1) }
        case .unavailable(let why):
            Label("Motore base", systemImage: "exclamationmark.circle").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.warn).lineLimit(1).fixedSize().help(why)
        case .off:
            EmptyView()
        }
    }
}

struct LineRow: View {
    @EnvironmentObject var store: PronunciationStore
    @EnvironmentObject var pron: PronunciationSession
    @EnvironmentObject var audio: LiveAudioModel
    var row: Int
    var line: String
    var attempt: LineAttempt?
    var textID: UUID
    /// Parola (tra quelle valutabili) che il cantante sta dicendo nell'ascolto continuo.
    var singing: Int?
    @AppStorage("pronReadable") private var showReadable = true

    var recording: Bool { pron.state == .recording(line) }
    var analyzing: Bool { pron.state == .analyzing(line) }

    var body: some View {
        let words = Lyrics.words(line)
        let sungIndex = singing.flatMap { k in words.indices.filter { !words[$0].key.isEmpty }.dropFirst(k).first }
        // risultato per indice visualizzato
        var results: [Int: WordResult] = [:]
        if let r = attempt?.report {
            var k = 0
            for (i, w) in words.enumerated() where !w.key.isEmpty {
                if k < r.words.count { results[i] = r.words[k] }
                k += 1
            }
        }
        return HStack(alignment: .center, spacing: 12) {
            Button { pron.toggle(line: line, textID: textID) } label: {
                ZStack {
                    Circle().fill(recording ? AnyShapeStyle(Theme.forge) : AnyShapeStyle(Color.white.opacity(0.07)))
                    if analyzing { ProgressView().controlSize(.small) }
                    else { Image(systemName: recording ? "stop.fill" : "mic.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white) }
                }
                .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .disabled(pron.busy && !recording)
            .help(recording ? "Ferma (si ferma anche da solo quando smetti)" : "Leggi o canta questa riga")
            LineListenButtons(examples: pron.examples, voice: pron.song, line: line, row: row).disabled(pron.busy)
            VStack(alignment: .leading, spacing: 5) {
                WordFlow(spacing: 5, lineSpacing: 4) {
                    ForEach(Array(words.enumerated()), id: \.offset) { i, w in
                        WordChip(word: w, result: results[i], spots: store.spots(w.key), tried: attempt != nil,
                                 selected: pron.selectionKey == "\(line)#\(i)", singing: i == sungIndex) {
                            pron.selection = (line, i)
                            // durante l'ascolto continuo il clic salta a quella parola
                            if pron.song.reading { pron.song.read(from: .init(line: row, word: words.prefix(i).filter { !$0.key.isEmpty }.count)) }
                        }
                    }
                }
                if showReadable, let r = store.readable(line) {
                    Text(r).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Theme.accent2)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(.leading, 5)
                }
                if recording {
                    HStack(spacing: 8) {
                        Circle().fill(Theme.bad).frame(width: 7, height: 7)
                        Text(pron.sung ? "Canta la riga…" : "Leggi la riga ad alta voce…").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.text2)
                        LevelBar(db: audio.levelDB).frame(width: 90, height: 5)
                        Text(String(format: "%.1f s", pron.elapsed)).font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.text3)
                    }
                } else if analyzing {
                    Text("Ascolto e confronto…").font(.system(size: 11.5)).foregroundStyle(Theme.text3)
                } else if let r = attempt?.report, !r.heardText.isEmpty {
                    Text("Capito: \"\(r.heardText)\"").font(.system(size: 11.5)).foregroundStyle(Theme.text3).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let r = attempt?.report {
                Text("\(r.score)%").font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(scoreColor(r.score))
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(recording || singing != nil ? 0.08 : 0.035)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(recording || singing != nil ? Theme.accent.opacity(0.6) : Theme.stroke))
    }
}

/// Barra di scorrimento sempre visibile e trascinabile, anche se il Mac la nasconde quando non si scorre.
struct AlwaysVisibleScroller: NSViewRepresentable {
    final class Probe: NSView {
        private var observer: NSObjectProtocol?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let o = observer { NotificationCenter.default.removeObserver(o); observer = nil }
            guard window != nil else { return }
            // macOS ripristina lo stile di sistema quando cambia il mouse o l'impostazione
            observer = NotificationCenter.default.addObserver(forName: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.async { self?.apply() }
            }
            DispatchQueue.main.async { [weak self] in self?.apply() }
        }
        func apply() {
            guard let s = enclosingScrollView else { return }
            if !s.hasVerticalScroller { s.hasVerticalScroller = true }
            if s.autohidesScrollers { s.autohidesScrollers = false }
            if s.scrollerStyle != .legacy { s.scrollerStyle = .legacy }
        }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ v: Probe, context: Context) { DispatchQueue.main.async { v.apply() } }
}

struct LevelBar: View {
    var db: Float
    var body: some View {
        GeometryReader { g in
            let f = CGFloat(max(0, min(1, (db + 60) / 50)))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.1))
                Capsule().fill(Theme.forge).frame(width: g.size.width * f)
            }
        }
    }
}

struct WordChip: View {
    var word: LyricWord
    var result: WordResult?
    var spots: [PitfallSpot]
    var tried: Bool
    var selected: Bool
    var singing = false
    var action: () -> Void

    var body: some View {
        let risk = spots.reduce(0) { $0 + $1.kind.weight }
        let color: Color = tried ? pronColor(result?.grade) : .white
        Button(action: action) {
            Text(word.display)
                .font(.system(size: 15.5, weight: tried && result?.grade != .good ? .semibold : .regular))
                .foregroundStyle(singing ? .white : color)
                .strikethrough(result?.grade == .missed, color: .white.opacity(0.5))
                .padding(.horizontal, 5).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6).fill(singing ? Theme.accent.opacity(0.85) : selected ? Color.white.opacity(0.14) : (tried && result != nil && result?.grade != .good ? color.opacity(0.12) : .clear)))
                .overlay(alignment: .bottom) {
                    if !tried && risk >= 3 {
                        Rectangle().fill(Theme.accent.opacity(risk >= 5 ? 0.95 : 0.6)).frame(height: 2).padding(.horizontal, 5).offset(y: -1)
                    }
                }
        }
        .buttonStyle(.plain)
        .disabled(word.key.isEmpty)
    }
}

struct WordPanel: View {
    @EnvironmentObject var store: PronunciationStore
    @EnvironmentObject var pron: PronunciationSession
    var text: LyricText

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let sel = pron.selection, text.lines.contains(sel.line) {
                let words = Lyrics.words(sel.line)
                let w = words[min(sel.index, words.count - 1)]
                let result = resultFor(line: sel.line, index: sel.index)
                HStack(alignment: .firstTextBaseline) {
                    Text(w.key).font(.system(size: 24, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    Spacer()
                    if let g = result?.grade { Circle().fill(pronColor(g)).frame(width: 10, height: 10) }
                }
                if let ipa = store.ipa(w.key) {
                    Text("/\(ipa)/").font(.system(size: 16, weight: .medium, design: .serif)).foregroundStyle(Theme.accent2)
                    if let r = store.readableWord(w.key) {
                        Text("Si legge: \(r)").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text2)
                    }
                } else if store.lexicon != nil {
                    Text("Parola non nel dizionario").font(.system(size: 12)).foregroundStyle(Theme.text3)
                }
                WordListenButtons(examples: pron.examples, voice: pron.song, key: w.key,
                                  rows: text.lines.indices.filter { text.lines[$0] == sel.line },
                                  word: words.prefix(min(sel.index, words.count - 1)).filter { !$0.key.isEmpty }.count)
                if let r = result, !r.issues.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(r.heard.map { "HAI DETTO: \"\($0)\"" } ?? "NON RICONOSCIUTA").font(.system(size: 10, weight: .semibold)).tracking(1).foregroundStyle(pronColor(r.grade))
                        ForEach(Array(r.issues.enumerated()), id: \.offset) { _, i in
                            Text("• " + i.text).font(.system(size: 12)).foregroundStyle(.white.opacity(0.9)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12).fill(pronColor(r.grade).opacity(0.10)))
                }
                let spots = store.spots(w.key)
                if !spots.isEmpty {
                    Text("COSA CURARE").font(.system(size: 10, weight: .semibold)).tracking(1).foregroundStyle(Theme.text3).padding(.top, 2)
                    ForEach(spots, id: \.self) { s in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.kind.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                            Text(s.tip).font(.system(size: 11.5)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } else if store.lexicon != nil && store.ipa(w.key) != nil {
                    Text("Nessun suono particolarmente difficile per un italiano.").font(.system(size: 12)).foregroundStyle(Theme.text2)
                }
            } else {
                Label("Tocca una parola", systemImage: "hand.point.up.left").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                Text("Vedi la trascrizione IPA, l'esempio audio e cosa curare. Per sentire la riga intera usa l'altoparlante accanto al microfono. Le parole sottolineate hanno suoni difficili per chi parla italiano.")
                    .font(.system(size: 12)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
    }

    private func resultFor(line: String, index: Int) -> WordResult? {
        guard let r = text.results[line]?.report else { return nil }
        var k = 0
        for (i, w) in Lyrics.words(line).enumerated() where !w.key.isEmpty {
            if i == index { return k < r.words.count ? r.words[k] : nil }
            k += 1
        }
        return nil
    }
}

struct SummaryCard: View {
    @EnvironmentObject var store: PronunciationStore
    var text: LyricText

    var body: some View {
        let reports = text.results.values.map(\.report)
        let errors = PronunciationScorer.summary(reports)
        let risks: [(Pitfall, Int)] = {
            var c: [Pitfall: Int] = [:]
            for k in Set(text.lines.flatMap(Lyrics.words).map(\.key)) { for s in store.spots(k) where s.kind.weight >= 2 { c[s.kind, default: 0] += 1 } }
            return c.map { ($0.key, $0.value) }.sorted { $0.1 > $1.1 }
        }()
        VStack(alignment: .leading, spacing: 8) {
            if !errors.isEmpty {
                Text("I tuoi errori su questo testo").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                let avg = reports.isEmpty ? 0 : reports.map(\.score).reduce(0, +) / reports.count
                Text("\(reports.count) righe provate · media \(avg)%").font(.system(size: 11.5)).foregroundStyle(Theme.text3)
                ForEach(errors.prefix(4), id: \.kind) { e in row(e.kind.title, "\(e.count) \(e.count == 1 ? "parola" : "parole")", Theme.bad) }
            } else {
                Text("Suoni da curare in questo testo").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                if risks.isEmpty { Text("Nessuno in evidenza.").font(.system(size: 12)).foregroundStyle(Theme.text2) }
                ForEach(risks.prefix(5), id: \.0) { r in row(r.0.title, "\(r.1) \(r.1 == 1 ? "parola" : "parole")", Theme.accent) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
    }

    private func row(_ t: String, _ v: String, _ c: Color) -> some View {
        HStack {
            Circle().fill(c).frame(width: 7, height: 7)
            Text(t).font(.system(size: 12.5)).foregroundStyle(.white)
            Spacer()
            Text(v).font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(Theme.text2)
        }
    }
}
