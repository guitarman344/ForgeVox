import SwiftUI
import VoiceCore

/// Schermata "Profilo vocale": orb + scheda della fase + grafico; a fine test la dashboard dei risultati.
struct ProfileScreen: View {
    @EnvironmentObject var session: VoiceTestSession
    @EnvironmentObject var audio: LiveAudioModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .bottom) {
                SectionTitle(title: session.step == .result ? "Il tuo profilo vocale" : "Profilo vocale",
                             subtitle: subtitle)
                Spacer()
                if session.step != .welcome && session.step != .result {
                    PhaseStepper().frame(width: 380)
                }
            }

            if session.step == .result, let r = session.result {
                ResultDashboard(result: r)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .move(edge: .bottom)), removal: .opacity))
            } else {
                HStack(alignment: .top, spacing: 18) {
                    NoteOrb()
                        .frame(width: 270, height: 270)
                        .glass(radius: 24, padding: 14)
                    Group {
                        if session.step == .welcome { WelcomeCard() } else { PhaseCard() }
                    }
                    .frame(maxWidth: .infinity, minHeight: 254, alignment: .topLeading)
                    .glass(radius: 24, padding: 22)
                    .transition(.opacity)
                }
                .fixedSize(horizontal: false, vertical: true)
                PitchGraph(history: audio.history, now: audio.now, window: audio.historySeconds,
                           highlight: session.result, currentMidi: audio.currentMidi)
                    .frame(maxHeight: .infinity)
                    .frame(minHeight: 180)
                    .glass(radius: 20, padding: 0)
            }
        }
        .padding(28)
        .animation(.spring(response: 0.45, dampingFraction: 0.88), value: session.step)
    }

    private var subtitle: String {
        switch session.step {
        case .welcome: return "Scopri estensione, tessitura, passaggio e stabilità della tua voce in circa due minuti."
        case .result: return "Risultato del " + (session.result?.date.formatted(date: .long, time: .shortened) ?? "")
        default: return "Fase \(TestStep.phases.firstIndex(of: session.step).map { $0 + 1 } ?? 1) di 4"
        }
    }
}

struct PhaseStepper: View {
    @EnvironmentObject var session: VoiceTestSession
    var body: some View {
        HStack(spacing: 8) {
            ForEach(TestStep.phases) { s in
                let active = s == session.step
                let done = session.completed.contains(s)
                VStack(alignment: .leading, spacing: 6) {
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.08))
                        if active || done {
                            Capsule().fill(done && !active ? AnyShapeStyle(Theme.good.opacity(0.8)) : AnyShapeStyle(Theme.forge))
                        }
                    }
                    .frame(height: 5)
                    HStack(spacing: 4) {
                        if done { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.good) }
                        Text(s.shortTitle).font(.system(size: 11, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? .white : Theme.text3)
                    }
                }
            }
        }
    }
}

struct HealthNote: View {
    var compact = false
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "heart.text.square.fill").font(.system(size: 15)).foregroundStyle(Theme.cool)
            Text(compact
                 ? "Canta senza forzare: se senti dolore o raucedine fermati. ForgeVox non fa diagnosi e non sostituisce un insegnante o un foniatra."
                 : "Canta senza forzare. Se senti dolore, bruciore o raucedine fermati e riposa la voce. ForgeVox è uno strumento di allenamento: non fa diagnosi e non sostituisce un insegnante di canto, un foniatra o un logopedista.")
                .font(.system(size: 11.5)).foregroundStyle(Theme.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.accent2.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.accent2.opacity(0.15)))
    }
}

struct WelcomeCard: View {
    @EnvironmentObject var session: VoiceTestSession
    @EnvironmentObject var store: ProfileStore
    @EnvironmentObject var audio: LiveAudioModel
    @EnvironmentObject var ui: UIState

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                ForEach(TestStep.phases) { s in
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: s.symbol).font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.forge)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Theme.accent.opacity(0.12)))
                        Text(s.shortTitle).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                        Text(s.blurb).font(.system(size: 11)).foregroundStyle(Theme.text3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.035)))
                }
            }

            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Che voce hai?").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                        + Text("  facoltativo").font(.system(size: 11)).foregroundStyle(Theme.text3)
                    HStack(spacing: 6) {
                        ForEach(VoiceSelfReport.allCases) { o in
                            let on = session.selfReport == o
                            Button { withAnimation(.spring(response: 0.3)) { session.selfReport = o } } label: {
                                Text(o.shortLabel).font(.system(size: 12, weight: on ? .semibold : .regular))
                                    .foregroundStyle(on ? .white : Theme.text2)
                                    .padding(.horizontal, 12).padding(.vertical, 7)
                                    .background(Capsule().fill(on ? AnyShapeStyle(Theme.forge) : AnyShapeStyle(Color.white.opacity(0.06))))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Text("Aiuta solo a distinguere classificazioni con estensioni simili.")
                        .font(.system(size: 11)).foregroundStyle(Theme.text3)
                }
                Spacer()
            }

            HealthNote(compact: true)

            HStack(spacing: 12) {
                Button { withAnimation { session.begin() } } label: {
                    Label("Inizia il test", systemImage: "play.fill")
                }
                .buttonStyle(ForgeButtonStyle())
                .disabled(!audio.running)
                .keyboardShortcut(.return, modifiers: [])
                if !store.profiles.isEmpty {
                    Button("Vedi i progressi") { ui.section = .history }.buttonStyle(GhostButtonStyle())
                }
                Spacer()
                if let d = store.daysToNextTest {
                    Label(d == 0 ? "È ora del test mensile" : "Prossimo test tra \(d) giorni", systemImage: "calendar")
                        .font(.system(size: 11.5)).foregroundStyle(d == 0 ? Theme.warn : Theme.text3)
                }
            }
        }
    }
}

struct PhaseCard: View {
    @EnvironmentObject var session: VoiceTestSession
    @EnvironmentObject var audio: LiveAudioModel

    var body: some View {
        let step = session.step
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: step.symbol).font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Theme.forge))
                    .shadow(color: Theme.accentHot.opacity(0.4), radius: 10)
                Text(step.shortTitle).font(.system(size: 22, weight: .bold, design: .rounded)).foregroundStyle(.white)
                Spacer()
                statusBadge
            }
            Text(step.instructions).font(.system(size: 14)).foregroundStyle(.white.opacity(0.85))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)

            // avanzamento
            VStack(spacing: 8) {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.07))
                        Capsule().fill(Theme.forge)
                            .frame(width: g.size.width * CGFloat(min(1, session.elapsed / step.maxDuration)))
                            .animation(.linear(duration: 0.1), value: session.elapsed)
                    }
                }
                .frame(height: 6)
                HStack(spacing: 22) {
                    stat("Tempo", String(format: "%.0f / %.0f s", session.elapsed, step.maxDuration))
                    stat("Voce sentita", String(format: "%.1f s", session.voicedSeconds))
                    if step != .ascent { stat("Più grave", session.liveLow.map { Music.label($0) } ?? "—") }
                    if step != .descent { stat("Più acuta", session.liveHigh.map { Music.label($0) } ?? "—") }
                    Spacer()
                }
            }

            if session.interrupted {
                Label("Registrazione interrotta: la scheda audio si è riavviata. Premi Registra per ripetere la fase.", systemImage: "bolt.horizontal.circle.fill")
                    .font(.system(size: 12)).foregroundStyle(Theme.warn)
            }
            if session.completed.contains(step) && !session.phaseHasEnoughVoice {
                Label("Ho sentito poca voce: controlla il livello e ripeti, oppure vai avanti comunque.", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12)).foregroundStyle(Theme.warn)
            }

            Spacer(minLength: 0)
            HStack(spacing: 10) {
                Button { withAnimation { session.previous() } } label: { Label("Indietro", systemImage: "chevron.left") }
                    .buttonStyle(GhostButtonStyle())
                    .disabled(session.recording)
                Spacer()
                if session.recording {
                    Button { session.stopRecording() } label: { Label(step == .comfortable ? "Stop" : "Ho finito", systemImage: "stop.fill") }
                        .buttonStyle(ForgeButtonStyle(gradient: LinearGradient(colors: [Theme.bad, Theme.accentHot], startPoint: .leading, endPoint: .trailing)))
                        .keyboardShortcut(.space, modifiers: [])
                } else if session.completed.contains(step) {
                    Button { session.redo() } label: { Label("Ripeti", systemImage: "arrow.counterclockwise") }
                        .buttonStyle(GhostButtonStyle())
                    Button { withAnimation { session.next() } } label: {
                        Label(step == .siren ? "Vedi il risultato" : "Avanti", systemImage: step == .siren ? "sparkles" : "chevron.right")
                    }
                    .buttonStyle(ForgeButtonStyle())
                    .keyboardShortcut(.return, modifiers: [])
                } else {
                    Button { session.startRecording() } label: { Label("Registra", systemImage: "record.circle") }
                        .buttonStyle(ForgeButtonStyle())
                        .keyboardShortcut(.space, modifiers: [])
                        .disabled(!audio.running)
                }
            }
        }
    }

    @ViewBuilder private var statusBadge: some View {
        if session.recording {
            HStack(spacing: 6) {
                Circle().fill(Theme.bad).frame(width: 8, height: 8)
                    .phaseAnimator([1.0, 0.35]) { v, p in v.opacity(p) } animation: { _ in .easeInOut(duration: 0.6) }
                Text("REC").font(.system(size: 11, weight: .bold)).tracking(1).foregroundStyle(Theme.bad)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(Theme.bad.opacity(0.14)))
        } else if session.completed.contains(session.step) {
            Pill(text: "registrata", color: Theme.good)
        } else {
            Text("Spazio = registra").font(.system(size: 11)).foregroundStyle(Theme.text3)
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased()).font(.system(size: 9.5, weight: .semibold)).tracking(0.8).foregroundStyle(Theme.text3)
            Text(value).font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit()).foregroundStyle(.white)
                .contentTransition(.numericText())
        }
    }
}

extension TestStep {
    var blurb: String {
        switch self {
        case .comfortable: return "Una nota naturale, tenuta 6 s"
        case .descent: return "Scendi per gradi fino al grave"
        case .ascent: return "Sali in voce piena, senza spingere"
        case .siren: return "Scivola grave → acuto → grave"
        default: return ""
        }
    }
}

extension VoiceSelfReport {
    var shortLabel: String {
        switch self {
        case .male: return "Maschile"
        case .female: return "Femminile"
        case .unspecified: return "Non so"
        }
    }
}
