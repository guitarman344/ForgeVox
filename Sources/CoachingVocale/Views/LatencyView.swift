import SwiftUI
import VoiceCore

/// Taratura del ritardo audio: clic in uscita, attacchi misurati al microfono.
struct LatencyPanel: View {
    @EnvironmentObject var ss: SongSession

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("Taratura del ritardo audio", systemImage: "timer").font(.system(size: 17, weight: .bold, design: .rounded)).foregroundStyle(.white)
                Spacer()
                Button { close() } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).foregroundStyle(Theme.text2)
                    .keyboardShortcut(.escape, modifiers: [])
            }
            Text("Fra il clic che senti e la voce che arriva al microfono passa qualche millisecondo (scheda audio, buffer, analisi). Misurarlo rende preciso il giudizio sugli attacchi e allinea la voce registrata alla base.")
                .font(.system(size: 12.5)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 12) {
                way("hifispeaker.fill", "Con le casse", "Più precisa. Togli le cuffie, alza un po' le casse e lascia il microfono acceso: sente i clic da solo. Stai in silenzio.")
                way("hands.clap.fill", "In cuffia", "Batti le mani (o di' «ta» secco) esattamente su ogni clic. Il risultato include anche il tuo tempo di reazione.")
            }
            content.frame(maxWidth: .infinity, minHeight: 120)
            Divider().overlay(Theme.stroke)
            HStack(spacing: 8) {
                Text(currentText).font(.system(size: 11.5)).foregroundStyle(Theme.text3)
                Spacer()
                if ss.calibratedLatency != nil {
                    Button("Torna alla stima") { ss.resetCalibration() }.buttonStyle(.link).font(.system(size: 11.5))
                }
            }
            Text("Rifalla se cambi scheda audio, frequenza di campionamento o dimensione del buffer.")
                .font(.system(size: 11)).foregroundStyle(Theme.text3)
        }
        .frame(width: 520)
        .glass(radius: 22, padding: 22)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.bg1.opacity(0.96)))
        .shadow(color: .black.opacity(0.5), radius: 30, y: 10)
    }

    private var currentText: String {
        let ms = Int((ss.latency * 1000).rounded())
        return ss.calibratedLatency != nil ? "In uso: \(ms) ms (tarato)" : "In uso: \(ms) ms (stima, non tarato)"
    }

    private func close() { ss.cancelCalibration(); ss.showCalibration = false }

    @ViewBuilder private var content: some View {
        switch ss.cal {
        case .idle:
            VStack(spacing: 10) {
                Button { ss.calibrate() } label: { Label("Avvia: 12 clic", systemImage: "play.fill") }
                    .buttonStyle(ForgeButtonStyle()).keyboardShortcut(.return, modifiers: [])
                Text("Dura 8 secondi.").font(.system(size: 11.5)).foregroundStyle(Theme.text3)
            }
        case .running(let left):
            VStack(spacing: 12) {
                Text("\(left)").font(.system(size: 54, weight: .heavy, design: .rounded).monospacedDigit()).foregroundStyle(.white)
                    .contentTransition(.numericText())
                HStack(spacing: 6) {
                    ForEach(0..<12, id: \.self) { i in
                        Circle().fill(i < 12 - left ? AnyShapeStyle(Theme.forge) : AnyShapeStyle(Color.white.opacity(0.12))).frame(width: 9, height: 9)
                    }
                }
                Text("clic rimanenti · ascolto…").font(.system(size: 11.5)).foregroundStyle(Theme.text3)
            }
        case .done(nil):
            VStack(spacing: 10) {
                Label("Non ho sentito abbastanza attacchi chiari.", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.warn)
                Text("Controlla che il microfono sia attivo, alza le casse o batti le mani più forte.")
                    .font(.system(size: 12)).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
                Button { ss.calibrate() } label: { Label("Riprova", systemImage: "arrow.counterclockwise") }.buttonStyle(GhostButtonStyle())
            }
        case .done(let r?):
            VStack(spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(Int((r.latency * 1000).rounded()))").font(.system(size: 54, weight: .heavy, design: .rounded).monospacedDigit()).foregroundStyle(.white)
                    Text("ms").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text3)
                }
                Text("\(r.matched) attacchi su \(r.total) · regolarità ±\(Int((r.spread * 1000).rounded())) ms")
                    .font(.system(size: 12)).foregroundStyle(Theme.text2)
                if !r.reliable {
                    Text("Misura poco regolare: conviene ripeterla, meglio con le casse.").font(.system(size: 12)).foregroundStyle(Theme.warn)
                }
                HStack(spacing: 8) {
                    Button { ss.acceptCalibration(r) } label: { Label("Usa questo valore", systemImage: "checkmark") }
                        .buttonStyle(ForgeButtonStyle()).keyboardShortcut(.return, modifiers: [])
                    Button { ss.calibrate() } label: { Label("Ripeti", systemImage: "arrow.counterclockwise") }.buttonStyle(GhostButtonStyle())
                }
            }
        }
    }

    private func way(_ icon: String, _ t: String, _ d: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(t, systemImage: icon).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
            Text(d).font(.system(size: 11.5)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.04)))
    }
}

/// Barra di riascolto nel resoconto: voce registrata sopra la base.
struct ReviewBar: View {
    @EnvironmentObject var ss: SongSession
    var attempt: SongAttempt

    var body: some View {
        HStack(spacing: 14) {
            if ss.canReview {
                Button { ss.toggleReview() } label: {
                    Label(ss.reviewing ? "Pausa" : "Riascoltati", systemImage: ss.reviewing ? "pause.fill" : "play.fill").frame(width: 112)
                }
                .buttonStyle(ForgeButtonStyle()).keyboardShortcut(.space, modifiers: [])
                let r = ss.reviewRange
                Text("\(timeLabel(ss.playhead ?? r.lowerBound)) / \(timeLabel(r.upperBound))")
                    .font(.system(size: 12.5, weight: .semibold).monospacedDigit()).foregroundStyle(Theme.text2)
                Text("Tocca il grafico per partire da un punto.").font(.system(size: 11.5)).foregroundStyle(Theme.text3)
                Spacer()
                mixer("mic.fill", "Voce", $ss.reviewVoiceVolume)
                mixer("music.note", "Base", $ss.reviewBackingVolume)
            } else {
                Label("La voce di questo tentativo non è registrata: si salva dai tentativi nuovi (gli ultimi 15 per brano).", systemImage: "waveform.slash")
                    .font(.system(size: 12)).foregroundStyle(Theme.text3)
                Spacer()
            }
        }
        .glass(radius: 16, padding: 12)
    }

    private func mixer(_ icon: String, _ t: String, _ v: Binding<Double>) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 11)).foregroundStyle(Theme.text3)
            Text(t).font(.system(size: 11.5)).foregroundStyle(Theme.text2)
            Slider(value: v, in: 0...1).frame(width: 90).controlSize(.mini)
        }
    }
}
