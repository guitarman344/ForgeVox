import SwiftUI
import VoiceCore

/// Riscaldamento: routine del giorno, libreria di esercizi, esercizio guidato e riepilogo.
struct WarmupScreen: View {
    @EnvironmentObject var warmup: WarmupSession
    @EnvironmentObject var wstore: WarmupStore
    @EnvironmentObject var store: ProfileStore
    @EnvironmentObject var session: VoiceTestSession

    var latestProfile: VoiceProfileResult? { store.profiles.max { $0.date < $1.date } }
    var range: SafeRange { latestProfile.flatMap(SafeRange.init(profile:)) ?? .fallback(session.selfReport) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .bottom) {
                SectionTitle(title: "Riscaldamento", subtitle: subtitle)
                Spacer()
                StreakBadge(streak: wstore.streak, week: wstore.week, doneToday: wstore.doneToday)
            }
            switch warmup.phase {
            case .idle: WarmupHome(range: range, profile: latestProfile)
            case .summary: WarmupSummary()
            default: ExerciseRunView()
            }
        }
        .padding(28)
    }

    private var subtitle: String {
        "Esercizi sulla tua estensione: \(Music.name(range.low))–\(Music.name(range.high)), partendo da \(Music.name(range.comfort))."
    }
}

// MARK: - Serie di giorni

struct StreakBadge: View {
    var streak: Int
    var week: [(Date, Bool)]
    var doneToday: Bool
    private static let letters = ["D", "L", "M", "M", "G", "V", "S"]

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "flame.fill").font(.system(size: 22, weight: .bold))
                    .foregroundStyle(streak > 0 ? AnyShapeStyle(Theme.forge) : AnyShapeStyle(Theme.text3))
                    .shadow(color: streak > 0 ? Theme.accentHot.opacity(0.6) : .clear, radius: 8)
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(streak)").font(.system(size: 22, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                    Text(streak == 1 ? "giorno" : "giorni di fila").font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.text3)
                }
            }
            HStack(spacing: 5) {
                ForEach(Array(week.enumerated()), id: \.offset) { i, d in
                    let wd = Calendar.current.component(.weekday, from: d.0) - 1
                    VStack(spacing: 4) {
                        Circle()
                            .fill(d.1 ? AnyShapeStyle(Theme.forge) : AnyShapeStyle(Color.white.opacity(0.08)))
                            .frame(width: 14, height: 14)
                            .overlay(Circle().strokeBorder(i == 6 ? Color.white.opacity(0.6) : .clear, lineWidth: 1.2))
                        Text(Self.letters[wd]).font(.system(size: 9, weight: .semibold)).foregroundStyle(i == 6 ? .white : Theme.text3)
                    }
                }
            }
        }
        .glass(radius: 16, padding: 12)
        .help(doneToday ? "Oggi hai già fatto il riscaldamento." : "Fai almeno un esercizio oggi per tenere viva la serie.")
    }
}

// MARK: - Home

struct WarmupHome: View {
    @EnvironmentObject var warmup: WarmupSession
    @EnvironmentObject var wstore: WarmupStore
    @EnvironmentObject var ui: UIState
    var range: SafeRange
    var profile: VoiceProfileResult?

    var insights: [WarmupInsight] { wstore.insights(range: range) }
    var routine: [RoutineItem] { Routine.today(insights: insights, range: range) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                routineCard
                if profile == nil { noProfileBanner }
                if !insights.isEmpty { insightCard }
                Text("LIBRERIA").font(.system(size: 11, weight: .semibold)).tracking(1.2).foregroundStyle(Theme.text3).padding(.top, 4)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                    ForEach(ExerciseLibrary.all) { ex in ExerciseCard(exercise: ex, range: range) }
                }
                HealthLine()
            }
            .padding(.bottom, 8)
        }
        .scrollIndicators(.never)
    }

    private var totalMinutes: Int {
        Int((routine.map { Routine.duration($0, range: range, headphones: warmup.headphones, tempo: warmup.tempo) }.reduce(0, +) / 60).rounded())
    }

    private var routineCard: some View {
        HStack(alignment: .center, spacing: 22) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Pill(text: wstore.doneToday ? "fatta oggi ✓" : "di oggi", color: wstore.doneToday ? Theme.good : Theme.accent)
                    Text("≈ \(totalMinutes) min").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text2)
                }
                Text("Routine di riscaldamento").font(.system(size: 24, weight: .bold, design: .rounded)).foregroundStyle(.white)
                FlowChips(items: routine.map { ($0.exercise.symbol, $0.focus ?? $0.exercise.name, $0.focus != nil) })
                HStack(spacing: 16) {
                    Toggle(isOn: $warmup.headphones) {
                        Label("Ho le cuffie", systemImage: "headphones").font(.system(size: 12.5, weight: .medium))
                    }
                    .toggleStyle(.switch).controlSize(.small)
                    .help("Con le cuffie la guida suona mentre canti. Senza, prima ascolti e poi ripeti: così il microfono non sente il pianoforte.")
                    Picker("", selection: $warmup.tempo) {
                        Text("Lento").tag(0.8)
                        Text("Normale").tag(1.0)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 160).controlSize(.small)
                    HStack(spacing: 6) {
                        Image(systemName: "speaker.wave.2.fill").font(.system(size: 11)).foregroundStyle(Theme.text3)
                        Slider(value: $warmup.guideVolume, in: 0...1).frame(width: 90).controlSize(.mini)
                    }
                    .help("Volume del pianoforte guida")
                }
            }
            Spacer(minLength: 10)
            VStack(spacing: 10) {
                Button { warmup.startRoutine(routine, range: range) } label: {
                    Label("Inizia la routine", systemImage: "play.fill")
                }
                .buttonStyle(ForgeButtonStyle())
                .keyboardShortcut(.return, modifiers: [])
                Text(warmup.headphones ? "La guida suona insieme a te" : "Ascolti la guida, poi ripeti")
                    .font(.system(size: 11)).foregroundStyle(Theme.text3)
            }
        }
        .padding(22)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(LinearGradient(colors: [Theme.accent.opacity(0.16), Theme.accentHot.opacity(0.10), Theme.violet.opacity(0.08)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.white.opacity(0.10)))
    }

    private var noProfileBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "person.wave.2").foregroundStyle(Theme.accent2)
            Text("Non hai ancora un profilo vocale: uso un'estensione prudente. Con il test (2 minuti) gli esercizi si adattano alla tua voce.")
                .font(.system(size: 12.5)).foregroundStyle(Theme.text2)
            Spacer()
            Button("Fai il test") { ui.section = .profile }.buttonStyle(GhostButtonStyle())
        }
        .glass(radius: 16, padding: 14)
    }

    private var insightCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Cosa dicono i tuoi ultimi esercizi", systemImage: "scope")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
            ForEach(insights, id: \.self) { i in
                HStack(alignment: .top, spacing: 10) {
                    Circle().fill(Theme.warn).frame(width: 6, height: 6).padding(.top, 6)
                    Text(i.message).font(.system(size: 12.5)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(radius: 16, padding: 16)
    }
}

/// Chip in riga che vanno a capo.
struct FlowChips: View {
    var items: [(String, String, Bool)]
    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, it in
                HStack(spacing: 5) {
                    Text("\(i + 1)").font(.system(size: 10, weight: .bold).monospacedDigit()).foregroundStyle(Theme.text3)
                    Image(systemName: it.0).font(.system(size: 10.5, weight: .semibold))
                    Text(it.1).font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(it.2 ? Theme.warn : .white.opacity(0.85))
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(Capsule().fill(it.2 ? Theme.warn.opacity(0.12) : Color.white.opacity(0.07)))
            }
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 600
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, width: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing; rowH = max(rowH, sz.height); width = max(width, x - spacing)
        }
        return CGSize(width: width, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
    }
}

struct ExerciseCard: View {
    @EnvironmentObject var warmup: WarmupSession
    var exercise: Exercise
    var range: SafeRange

    var body: some View {
        let reps = ExercisePlanner.roots(for: exercise, range: range).count
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: exercise.symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.forge)
                    .frame(width: 34, height: 34).background(Circle().fill(Theme.accent.opacity(0.12)))
                Spacer()
                Pill(text: exercise.category.displayName, color: exercise.category == .sovt ? Theme.accent2 : Theme.violet)
            }
            Text(exercise.name).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(.white)
            Text(exercise.technique).font(.system(size: 11.5)).foregroundStyle(Theme.text2).lineLimit(1)
            MiniPattern(pattern: exercise.pattern).frame(height: 26)
            HStack {
                Text("\(reps) ripetizioni · \(exercise.pattern.count) note").font(.system(size: 11)).foregroundStyle(Theme.text3)
                Spacer()
                Button { warmup.startSingle(exercise, range: range) } label: {
                    Image(systemName: "play.fill").font(.system(size: 11, weight: .bold))
                        .frame(width: 28, height: 28).background(Circle().fill(Theme.forge)).foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .help("Inizia \(exercise.name)")
            }
        }
        .glass(radius: 18, padding: 14)
    }
}

/// Disegno dello schema dell'esercizio (altezza = intervallo, larghezza = durata).
struct MiniPattern: View {
    var pattern: [ExerciseNote]
    var body: some View {
        Canvas { ctx, size in
            let total = pattern.reduce(0) { $0 + $1.beats }
            let lo = pattern.map(\.offset).min() ?? 0, hi = max(lo + 1, pattern.map(\.offset).max() ?? 1)
            var x: CGFloat = 0
            for n in pattern {
                let w = size.width * CGFloat(n.beats / total)
                let y = size.height * CGFloat(1 - Double(n.offset - lo) / Double(hi - lo)) * 0.8
                let r = CGRect(x: x + 1, y: y, width: max(2, w - 2), height: size.height * 0.2)
                ctx.fill(Path(roundedRect: r, cornerRadius: 2), with: .linearGradient(Gradient(colors: [Theme.accent, Theme.accentHot]), startPoint: r.origin, endPoint: CGPoint(x: r.maxX, y: r.maxY)))
                x += w
            }
        }
        .opacity(0.85)
    }
}

struct HealthLine: View {
    var body: some View {
        Label("Scalda la voce a volume medio-basso. Se senti fastidio, raucedine o dolore fermati e bevi un po' d'acqua: ForgeVox non sostituisce un insegnante.", systemImage: "heart.text.square")
            .font(.system(size: 11.5)).foregroundStyle(Theme.text3)
    }
}

// MARK: - Esercizio in corso

struct ExerciseRunView: View {
    @EnvironmentObject var warmup: WarmupSession

    var body: some View {
        VStack(spacing: 14) {
            header
            statusBanner
            ExerciseLane(targets: warmup.targets, sung: warmup.sung, clock: warmup.clock, phase: warmup.phase,
                         tolerance: warmup.exercise?.toleranceCents ?? 30)
                .frame(maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.black.opacity(0.22)))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.stroke))
            repChips
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            if let ex = warmup.exercise {
                Image(systemName: ex.symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.forge)
                    .frame(width: 44, height: 44).background(Circle().fill(Theme.accent.opacity(0.14)))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(ex.name).font(.system(size: 18, weight: .bold)).foregroundStyle(.white)
                        if let f = warmup.item?.focus { Pill(text: f, color: Theme.warn) }
                    }
                    Text(ex.instructions).font(.system(size: 12)).foregroundStyle(Theme.text2).lineLimit(2)
                }
            }
            Spacer(minLength: 16)
            VStack(alignment: .trailing, spacing: 6) {
                if warmup.inRoutine {
                    HStack(spacing: 4) {
                        ForEach(0..<warmup.routine.count, id: \.self) { i in
                            Capsule().fill(i < warmup.routineIndex ? AnyShapeStyle(Theme.good) : i == warmup.routineIndex ? AnyShapeStyle(Theme.forge) : AnyShapeStyle(Color.white.opacity(0.12)))
                                .frame(width: i == warmup.routineIndex ? 22 : 10, height: 6)
                        }
                    }
                }
                Text("Ripetizione \(min(warmup.repIndex + 1, warmup.roots.count)) di \(warmup.roots.count)")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(Theme.text2)
            }
            Button { warmup.skipRep() } label: { Image(systemName: "forward.fill") }
                .buttonStyle(GhostButtonStyle()).help("Salta questa ripetizione")
            Button { warmup.stop() } label: { Image(systemName: "stop.fill") }
                .buttonStyle(GhostButtonStyle()).help("Ferma l'esercizio")
                .keyboardShortcut(.escape, modifiers: [])
        }
        .glass(radius: 18, padding: 14)
    }

    private var statusBanner: some View {
        let root = warmup.roots.indices.contains(warmup.repIndex) ? warmup.roots[warmup.repIndex] : nil
        return HStack(spacing: 16) {
            switch warmup.phase {
            case .countIn(let n):
                Text("\(n)").font(.system(size: 44, weight: .heavy, design: .rounded)).foregroundStyle(Theme.forge)
                    .contentTransition(.numericText()).frame(width: 60)
                bannerText("Preparati…", "Respira con calma, spalle giù.")
            case .listen:
                Image(systemName: "ear.fill").font(.system(size: 30)).foregroundStyle(Theme.cool).frame(width: 60)
                bannerText("Ascolta", "Il pianoforte suona lo schema: poi tocca a te.")
            case .sing:
                Image(systemName: "mic.fill").font(.system(size: 30)).foregroundStyle(Theme.forge).frame(width: 60)
                    .symbolEffect(.pulse, options: .repeating)
                bannerText("Tocca a te: canta!", warmup.headphones ? "Segui la guida in cuffia." : "Ripeti lo schema che hai sentito.")
            default: EmptyView()
            }
            Spacer()
            if let root {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("TONICA").font(.system(size: 9.5, weight: .semibold)).tracking(1).foregroundStyle(Theme.text3)
                    Text(Music.label(root)).font(.system(size: 17, weight: .bold, design: .rounded)).foregroundStyle(.white)
                }
            }
            LiveNoteBadge(midi: warmup.currentMidi, active: warmup.phase == .sing)
        }
        .padding(.horizontal, 6)
        .animation(.spring(response: 0.3), value: warmup.phase)
    }

    private func bannerText(_ t: String, _ s: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(t).font(.system(size: 24, weight: .bold, design: .rounded)).foregroundStyle(.white)
            Text(s).font(.system(size: 12.5)).foregroundStyle(Theme.text2)
        }
    }

    private var repChips: some View {
        HStack(spacing: 8) {
            Text("RIPETIZIONI").font(.system(size: 10, weight: .semibold)).tracking(1).foregroundStyle(Theme.text3)
            ForEach(Array(warmup.roots.enumerated()), id: \.offset) { i, r in
                let s = i < warmup.repScores.count ? warmup.repScores[i].score : nil
                VStack(spacing: 2) {
                    Text(Music.name(r)).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(i == warmup.repIndex ? .white : Theme.text2)
                    Text(s.map { "\($0)%" } ?? "·").font(.system(size: 11, weight: .bold).monospacedDigit())
                        .foregroundStyle(s.map(scoreColor) ?? Theme.text3)
                }
                .frame(minWidth: 40).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 9).fill(i == warmup.repIndex ? Color.white.opacity(0.10) : Color.white.opacity(0.04)))
            }
            Spacer()
        }
    }
}

func scoreColor(_ s: Int) -> Color { s >= 75 ? Theme.good : s >= 50 ? Theme.warn : Theme.bad }

struct LiveNoteBadge: View {
    var midi: Double?
    var active: Bool
    var body: some View {
        VStack(spacing: 1) {
            Text(midi.map { Music.name(Int($0.rounded())) } ?? "–").font(.system(size: 20, weight: .heavy, design: .rounded))
            Text(midi.map { String(format: "%+d ¢", Int(Music.cents($0).rounded())) } ?? " ").font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(Theme.tuning(midi.map(Music.cents)))
        }
        .foregroundStyle(.white)
        .frame(width: 74, height: 56)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(active ? 0.10 : 0.05)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(active ? Theme.accent.opacity(0.5) : Theme.stroke))
    }
}

/// Corsie delle note dell'esercizio: barre bersaglio, barra che scorre e voce colorata per intonazione.
struct ExerciseLane: View {
    var targets: [TargetNote]
    var sung: [PitchSample]
    var clock: Double
    var phase: WarmupSession.Phase
    var tolerance: Double

    var body: some View {
        Canvas { ctx, size in
            guard let first = targets.first else { return }
            let lo = (targets.map(\.midi).min() ?? first.midi) - 3
            let hi = (targets.map(\.midi).max() ?? first.midi) + 3
            let span = Double(hi - lo)
            let dur = (targets.last?.end ?? 1) + 0.5
            let keyW: CGFloat = 58
            let plotW = size.width - keyW - 16
            let rowH = size.height / CGFloat(span + 1)
            func y(_ m: Double) -> CGFloat { size.height * CGFloat(1 - (m - Double(lo) + 0.5) / (span + 1)) }
            func x(_ t: Double) -> CGFloat { keyW + plotW * CGFloat(t / dur) }
            let used = Set(targets.map(\.midi))

            for m in lo...hi {
                let r = CGRect(x: keyW, y: y(Double(m)) - rowH / 2, width: plotW + 16, height: rowH)
                if Music.isBlackKey(m) { ctx.fill(Path(r), with: .color(.black.opacity(0.18))) }
                if used.contains(m) {
                    ctx.draw(Text(Music.name(m)).font(.system(size: min(12, rowH * 0.7), weight: .bold)).foregroundColor(.white.opacity(0.75)),
                             at: CGPoint(x: keyW - 12, y: y(Double(m))), anchor: .trailing)
                } else if rowH > 14 {
                    ctx.draw(Text(Music.name(m)).font(.system(size: 9.5)).foregroundColor(.white.opacity(0.22)),
                             at: CGPoint(x: keyW - 12, y: y(Double(m))), anchor: .trailing)
                }
            }

            let playing = phase == .listen || phase == .sing
            // barre bersaglio
            for n in targets {
                let r = CGRect(x: x(n.start) + 1.5, y: y(Double(n.midi)) - rowH * 0.38, width: max(4, x(n.end) - x(n.start) - 3), height: rowH * 0.76)
                let path = Path(roundedRect: r, cornerRadius: min(8, rowH * 0.3))
                let now = playing && clock >= n.start && clock < n.end
                if phase == .listen {
                    ctx.fill(path, with: .color(now ? Theme.accent2.opacity(0.75) : Color.white.opacity(clock >= n.end ? 0.16 : 0.09)))
                } else {
                    ctx.fill(path, with: .color(now ? Theme.accent.opacity(0.30) : Color.white.opacity(0.10)))
                }
                ctx.stroke(path, with: .color(now ? .white.opacity(0.7) : .white.opacity(0.18)), lineWidth: 1)
            }

            // voce cantata, colorata per intonazione rispetto alla nota attesa (con il ritardo tipico della voce)
            if phase == .sing {
                var prev: PitchSample?
                for s in sung {
                    defer { prev = s }
                    guard let p = prev, s.t - p.t < 0.06 else { continue }
                    let tgt = targets.first { s.t - 0.15 >= $0.start && s.t - 0.15 < $0.end } ?? targets.min { abs($0.start - s.t) < abs($1.start - s.t) }!
                    let dev = abs(ExerciseScorer.foldedCents(s.midi, target: tgt.midi))
                    let c = dev <= tolerance ? Theme.good : dev <= tolerance * 2 ? Theme.warn : Theme.bad
                    var seg = Path(); seg.move(to: CGPoint(x: x(p.t), y: y(p.midi))); seg.addLine(to: CGPoint(x: x(s.t), y: y(s.midi)))
                    var glow = ctx; glow.addFilter(.blur(radius: 4)); glow.opacity = 0.6
                    glow.stroke(seg, with: .color(c), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    ctx.stroke(seg, with: .color(c), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                }
                if let last = sung.last, clock - last.t < 0.15 {
                    let c = CGPoint(x: x(last.t), y: y(last.midi))
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)), with: .color(.white))
                }
            }

            // barra che scorre
            if playing {
                let px = x(min(clock, dur))
                var l = Path(); l.move(to: CGPoint(x: px, y: 8)); l.addLine(to: CGPoint(x: px, y: size.height - 8))
                ctx.stroke(l, with: .color((phase == .listen ? Theme.accent2 : Theme.accent).opacity(0.85)), lineWidth: 2)
            }
        }
        .padding(.vertical, 8)
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 10) {
                legend(Theme.good, "intonato")
                legend(Theme.warn, "quasi")
                legend(Theme.bad, "fuori")
            }
            .font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.text3).padding(12)
        }
    }

    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) { Capsule().fill(c).frame(width: 12, height: 4); Text(t) }
    }
}

// MARK: - Riepilogo

struct WarmupSummary: View {
    @EnvironmentObject var warmup: WarmupSession
    @EnvironmentObject var wstore: WarmupStore

    var body: some View {
        let rec = warmup.lastRecord
        HStack(alignment: .top, spacing: 18) {
            VStack(spacing: 14) {
                ScoreRing(score: rec?.score ?? 0).frame(width: 150, height: 150)
                Text(rec?.exerciseName ?? "").font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                Text(verdict(rec?.score ?? 0)).font(.system(size: 12.5)).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
                VStack(spacing: 8) {
                    if warmup.hasNext {
                        Button { warmup.next() } label: {
                            Label("Prossimo: \(warmup.routine[warmup.routineIndex + 1].exercise.name)", systemImage: "arrow.right")
                        }
                        .buttonStyle(ForgeButtonStyle()).keyboardShortcut(.return, modifiers: [])
                    }
                    HStack {
                        Button { warmup.repeatExercise() } label: { Label("Ripeti", systemImage: "arrow.counterclockwise") }
                            .buttonStyle(GhostButtonStyle())
                        Button { warmup.stop() } label: { Text(warmup.hasNext ? "Basta così" : "Fine") }
                            .buttonStyle(GhostButtonStyle())
                    }
                }
                .padding(.top, 6)
            }
            .frame(width: 280)
            .glass(radius: 22, padding: 20)

            VStack(alignment: .leading, spacing: 14) {
                Text("Ripetizione per ripetizione").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                RepBars(reps: rec?.reps ?? []).frame(height: 190)
                Divider().overlay(Theme.stroke)
                noteFindings(rec)
                let tips = WarmupAnalyzer.insights(rec?.noteStats ?? [], range: warmup.range, minNotes: 3)
                if !tips.isEmpty {
                    Divider().overlay(Theme.stroke)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("CONSIGLIO").font(.system(size: 10, weight: .semibold)).tracking(1).foregroundStyle(Theme.accent)
                        ForEach(tips, id: \.self) { t in
                            Label(t.message, systemImage: "lightbulb.fill")
                                .font(.system(size: 12.5)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Spacer(minLength: 0)
                HealthLine()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .glass(radius: 22, padding: 20)
        }
    }

    private func verdict(_ s: Int) -> String {
        switch s {
        case 85...: return "Ottimo! Intonazione precisa su quasi tutte le note."
        case 65..<85: return "Bene. Qualche nota da sistemare, guarda a destra quali."
        case 40..<65: return "Si può migliorare: prova la velocità \"Lento\" e ascolta bene la guida."
        default: return "Difficile oggi: abbassa il volume, rallenta e concentrati sulle prime note."
        }
    }

    @ViewBuilder private func noteFindings(_ rec: WarmupRecord?) -> some View {
        let stats = rec?.noteStats ?? []
        let byNote = Dictionary(grouping: stats, by: \.midi).mapValues { v in
            (v.map(\.inTune).reduce(0, +) / Double(v.count), v.map(\.cents).sorted()[v.count / 2])
        }
        let worst = byNote.sorted { $0.value.0 < $1.value.0 }.prefix(3)
        let best = byNote.sorted { $0.value.0 > $1.value.0 }.prefix(3)
        HStack(alignment: .top, spacing: 24) {
            findingColumn("Più precise", Theme.good, best.map { ($0.key, $0.value.0, $0.value.1) })
            findingColumn("Da curare", Theme.warn, worst.filter { $0.value.0 < 0.8 }.map { ($0.key, $0.value.0, $0.value.1) })
        }
    }

    private func findingColumn(_ title: String, _ color: Color, _ rows: [(Int, Double, Double)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(1).foregroundStyle(color)
            if rows.isEmpty {
                Text("Nessuna nota sotto l'80%: ottimo.").font(.system(size: 12)).foregroundStyle(Theme.text3)
            }
            ForEach(rows, id: \.0) { r in
                HStack(spacing: 10) {
                    Text(Music.label(r.0)).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).frame(width: 90, alignment: .leading)
                    Text("\(Int(r.1 * 100))%").font(.system(size: 12, weight: .bold).monospacedDigit()).foregroundStyle(scoreColor(Int(r.1 * 100)))
                    Text(centsText(r.2)).font(.system(size: 11.5)).foregroundStyle(Theme.text3)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func centsText(_ c: Double) -> String {
        abs(c) < 10 ? "centrata" : c < 0 ? "calante \(Int(c))¢" : "crescente +\(Int(c))¢"
    }
}

struct ScoreRing: View {
    var score: Int
    var label = "% intonato"
    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.08), lineWidth: 14)
            Circle().trim(from: 0, to: CGFloat(score) / 100)
                .stroke(AngularGradient(colors: [Theme.accent, Theme.accentHot, Theme.accent], center: .center),
                        style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: Theme.accentHot.opacity(0.5), radius: 10)
            VStack(spacing: 0) {
                Text("\(score)").font(.system(size: 44, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.text3)
            }
        }
    }
}

struct RepBars: View {
    var reps: [RepScore]
    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            ForEach(Array(reps.enumerated()), id: \.offset) { _, r in
                VStack(spacing: 6) {
                    Text("\(r.score)").font(.system(size: 11, weight: .bold).monospacedDigit()).foregroundStyle(scoreColor(r.score))
                    GeometryReader { g in
                        VStack {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(LinearGradient(colors: [scoreColor(r.score), scoreColor(r.score).opacity(0.35)], startPoint: .top, endPoint: .bottom))
                                .frame(height: max(4, g.size.height * CGFloat(r.score) / 100))
                        }
                    }
                    Text(Music.name(r.root)).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.text2)
                }
                .frame(maxWidth: 46)
            }
            if reps.isEmpty {
                Text("Nessuna ripetizione completata.").foregroundStyle(Theme.text3)
            }
        }
    }
}
