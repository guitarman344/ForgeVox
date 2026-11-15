import Charts
import SwiftUI
import VoiceCore

/// Progressi: estensione e tessitura nel tempo + elenco dei test.
struct HistoryScreen: View {
    @EnvironmentObject var store: ProfileStore
    @EnvironmentObject var session: VoiceTestSession
    @EnvironmentObject var ui: UIState

    var sorted: [VoiceProfileResult] { store.profiles.sorted { $0.date < $1.date } }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .bottom) {
                SectionTitle(title: "Progressi", subtitle: "Ripeti il test del profilo una volta al mese e guarda la tua voce crescere.")
                Spacer()
                Button { session.restart(); ui.section = .profile } label: { Label("Nuovo test", systemImage: "plus") }
                    .buttonStyle(ForgeButtonStyle())
            }
            if sorted.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "chart.line.uptrend.xyaxis").font(.system(size: 44)).foregroundStyle(Theme.forge)
                    Text("Ancora nessun test").font(.title3.bold()).foregroundStyle(.white)
                    Text("Fai il primo test del profilo vocale: qui vedrai come cambiano estensione, tessitura e stabilità.")
                        .foregroundStyle(Theme.text2).multilineTextAlignment(.center).frame(maxWidth: 380)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                summaryRow
                chart.glass(radius: 22, padding: 18)
                list
            }
        }
        .padding(28)
    }

    private var summaryRow: some View {
        let first = sorted.first!, last = sorted.last!
        let rangeGain = (last.rangeSemitones ?? 0) - (first.rangeSemitones ?? 0)
        let stabGain = (last.stabilityScore ?? 0) - (first.stabilityScore ?? 0)
        return HStack(spacing: 14) {
            tile("Test fatti", "\(sorted.count)", nil)
            tile("Estensione attuale", last.rangeSemitones.map { "\($0) st" } ?? "—", sorted.count > 1 ? delta(rangeGain, unit: " st") : nil)
            tile("Stabilità attuale", last.stabilityScore.map(String.init) ?? "—", sorted.count > 1 ? delta(stabGain, unit: "") : nil)
            tile("Voce probabile", last.top?.type.displayName ?? "—", nil)
        }
    }

    private func delta(_ v: Int, unit: String) -> (String, Color) {
        (v == 0 ? "invariata" : String(format: "%+d%@ dal primo", v, unit), v > 0 ? Theme.good : v < 0 ? Theme.bad : Theme.text3)
    }

    private func tile(_ title: String, _ value: String, _ delta: (String, Color)?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.9).foregroundStyle(Theme.text3)
            Text(value).font(.system(size: 24, weight: .bold, design: .rounded)).foregroundStyle(.white)
            Text(delta?.0 ?? " ").font(.system(size: 11, weight: .medium)).foregroundStyle(delta?.1 ?? .clear)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(radius: 18, padding: 14)
    }

    private var chart: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Estensione nel tempo").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                Spacer()
                HStack(spacing: 12) {
                    legend(Theme.accent.opacity(0.35), "estensione")
                    legend(Theme.accentHot, "tessitura")
                    HStack(spacing: 4) { Circle().fill(Theme.accent2).frame(width: 7, height: 7); Text("acuto in falsetto") }
                }
                .font(.system(size: 10.5)).foregroundStyle(Theme.text3)
            }
            Chart {
                ForEach(sorted) { p in
                    if let l = p.lowestMidi, let h = p.highestMidi {
                        BarMark(x: .value("Data", p.date, unit: .day), yStart: .value("Grave", l), yEnd: .value("Acuto", h), width: 22)
                            .foregroundStyle(Theme.accent.opacity(0.35))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    if let tl = p.tessituraLow, let th = p.tessituraHigh {
                        BarMark(x: .value("Data", p.date, unit: .day), yStart: .value("T bassa", tl), yEnd: .value("T alta", th), width: 8)
                            .foregroundStyle(LinearGradient(colors: [Theme.accentHot, Theme.accent], startPoint: .top, endPoint: .bottom))
                            .clipShape(Capsule())
                    }
                    if let ht = p.highestTotalMidi {
                        PointMark(x: .value("Data", p.date, unit: .day), y: .value("Falsetto", ht))
                            .foregroundStyle(Theme.accent2).symbolSize(50)
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: Array(stride(from: 36.0, through: 96.0, by: 6.0)).filter { yDomain.contains($0) }) { v in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.07))
                    AxisValueLabel { if let m = v.as(Double.self) { Text(Music.name(Int(m))).foregroundStyle(Theme.text3) } }
                }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .month)) { _ in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.05))
                    AxisValueLabel(format: .dateTime.month(.abbreviated).year(.twoDigits)).foregroundStyle(Theme.text3)
                }
            }
            .chartYScale(domain: yDomain)
            .chartXScale(range: .plotDimension(padding: 36))
            .frame(height: 230)
        }
    }

    private var yDomain: ClosedRange<Double> {
        let lows = sorted.compactMap(\.lowestMidi), highs = sorted.compactMap { $0.highestTotalMidi ?? $0.highestMidi }
        return ((lows.min() ?? 40) - 3).rounded(.down)...((highs.max() ?? 76) + 3).rounded(.up)
    }

    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) { RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 10, height: 10); Text(t) }
    }

    private var list: some View {
        ScrollView {
            VStack(spacing: 8) {
                ForEach(sorted.reversed()) { p in
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.date.formatted(.dateTime.day().month(.wide).year())).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                            Text(p.date.formatted(date: .omitted, time: .shortened)).font(.system(size: 11)).foregroundStyle(Theme.text3)
                        }
                        .frame(width: 150, alignment: .leading)
                        if let t = p.top { Pill(text: t.type.displayName, color: Theme.accent) }
                        Text(summary(p)).font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.text2)
                        Spacer()
                        Button("Apri") { session.show(p); ui.section = .profile }.buttonStyle(GhostButtonStyle())
                        Button { withAnimation { store.delete(p.id) } } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).foregroundStyle(Theme.text3)
                            .help("Elimina questo test")
                    }
                    .glass(radius: 14, padding: 12)
                }
            }
        }
        .scrollIndicators(.never)
    }

    private func summary(_ p: VoiceProfileResult) -> String {
        var parts: [String] = []
        if let l = p.lowestMidi, let h = p.highestMidi { parts.append("\(Music.name(Int(l.rounded())))–\(Music.name(Int(h.rounded())))") }
        if let s = p.stabilityScore { parts.append("stabilità \(s)") }
        return parts.joined(separator: "  ·  ")
    }
}

/// Sezioni non ancora disponibili: mostra cosa arriverà (è anche la roadmap in-app).
struct ComingSoonScreen: View {
    let section: AppSection

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .bottom) {
                SectionTitle(title: section.title, subtitle: tagline)
                Spacer()
                Pill(text: "in arrivo", color: Theme.accent2)
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(features, id: \.0) { f in
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: f.0).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.forge)
                            .frame(width: 38, height: 38).background(Circle().fill(Theme.accent.opacity(0.12)))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(f.1).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                            Text(f.2).font(.system(size: 12.5)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                    }
                    .glass(radius: 16, padding: 14)
                }
            }
            Spacer()
        }
        .padding(28)
    }

    private var tagline: String {
        switch section {
        case .warmup: return "Esercizi su misura della tua estensione, ogni giorno."
        case .songs: return "Intonazione, tempo e pronuncia inglese, parola per parola."
        case .karaoke: return "Canta i tuoi brani preferiti con la voce guida o senza."
        case .metronome: return "Il tempo giusto, rilevato e contato per te."
        default: return ""
        }
    }

    private var features: [(String, String, String)] {
        switch section {
        case .warmup: return [
            ("wind", "Trilli, sirene e SOVT", "Esercizi a tratto vocale semi-occluso (cannuccia, labbra, \"ng\") guidati con il grafico dell'intonazione."),
            ("pianokeys", "Scale e arpeggi adattati", "Generati sulla tua estensione e tessitura misurate nel profilo, senza mai portarti a forzare."),
            ("flame.fill", "Routine giornaliera e serie di giorni", "10 minuti al giorno con la serie di giorni consecutivi."),
            ("scope", "Esercizi mirati agli errori", "Se tendi a calare sugli acuti o a crescere sulle note tenute, la routine si adatta."),
        ]
        case .songs: return [
            ("waveform.path.ecg", "Intonazione e timing", "Confronto con la melodia di riferimento: note crescenti o calanti, attacchi anticipati o in ritardo."),
            ("character.bubble", "Pronuncia inglese per italiani", "Report colorato sul testo, parola per parola: vocali brevi e lunghe, TH, H aspirata, R, finali di parola."),
            ("doc.richtext", "Report sul testo", "Verde = ok, giallo = migliorabile, rosso = da ripassare, con il suggerimento per ogni parola."),
        ]
        case .karaoke: return [
            ("square.stack.3d.down.right", "Separazione delle tracce", "Da un tuo file audio estrae voce e base (Demucs) e ricava la melodia di riferimento."),
            ("music.note.list", "Inediti", "Tonalità, testo, accordi e traccia guida o MIDI opzionale per i tuoi pezzi."),
            ("tuningfork", "Tonalità consigliata", "Trasporto automatico nella tonalità più adatta alla tua estensione, con la correzione che si adatta."),
            ("square.and.arrow.up", "Clip da condividere", "Clip brevi per i social con la tua voce e la base."),
        ]
        case .metronome: return [
            ("metronome.fill", "BPM rilevati in automatico", "Dal brano caricato, con conteggio iniziale."),
            ("hand.tap", "Tap tempo", "Batti il tempo per impostarlo al volo."),
        ]
        default: return []
        }
    }
}
