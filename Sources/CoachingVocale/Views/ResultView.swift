import SwiftUI
import VoiceCore

/// Dashboard dei risultati del profilo.
struct ResultDashboard: View {
    let result: VoiceProfileResult
    @EnvironmentObject var session: VoiceTestSession
    @EnvironmentObject var ui: UIState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 16) {
                    voiceTypeHero.frame(maxWidth: .infinity)
                    stabilityCard.frame(width: 300)
                }
                .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("La tua voce sulla tastiera").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                        Spacer()
                        KeyboardLegend()
                    }
                    KeyboardRangeView(result: result).frame(height: 104)
                }
                .glass(radius: 20)

                HStack(spacing: 14) {
                    metric("Estensione", value: rangeText,
                           detail: result.rangeSemitones.map { "\($0) semitoni · " + String(format: "%.1f ottave", Double($0) / 12) } ?? "voce piena",
                           icon: "arrow.up.and.down", tint: Theme.accent)
                    metric("Con falsetto", value: result.highestTotalMidi.map { "→ \(Music.name(Int($0.rounded())))" } ?? "—",
                           detail: "acuto raggiunto nella sirena", icon: "arrow.up.to.line", tint: Theme.accent2)
                    metric("Tessitura", value: tessituraText,
                           detail: result.comfortMidi.map { "nota comoda \(Music.label($0))" } ?? "stima", icon: "rectangle.center.inset.filled", tint: Theme.accentHot)
                    metric("Passaggio", value: result.passaggioMidi.map { "≈ \(Music.name(Int($0.rounded())))" } ?? "—",
                           detail: result.passaggioDetected ? "rilevato nella sirena" : "valore tipico (non rilevato)", icon: "arrow.left.arrow.right", tint: Theme.warn)
                }

                if !result.notes.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(result.notes, id: \.self) { n in
                            Label(n, systemImage: "info.circle.fill").font(.system(size: 12)).foregroundStyle(Theme.warn)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .glass(radius: 16, padding: 14)
                }

                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Classificazione indicativa", systemImage: "questionmark.circle").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                        Text("Si basa solo su estensione e zona comoda di oggi. Il tipo di voce dipende anche da timbro, peso e agilità, e l'estensione cresce con l'allenamento: ripeti il test ogni mese.")
                            .font(.system(size: 11.5)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glass(radius: 14, padding: 12)
                    HealthNote(compact: true).frame(maxWidth: .infinity)
                }

                HStack(spacing: 10) {
                    Button { withAnimation { session.restart() } } label: { Label("Nuovo test", systemImage: "arrow.counterclockwise") }
                        .buttonStyle(ForgeButtonStyle())
                    Button { ui.section = .history } label: { Label("Progressi", systemImage: "chart.line.uptrend.xyaxis") }
                        .buttonStyle(GhostButtonStyle())
                    Spacer()
                }
                .padding(.top, 4)
            }
            .padding(.bottom, 8)
        }
        .scrollIndicators(.never)
    }

    private var rangeText: String {
        guard let l = result.lowestMidi, let h = result.highestMidi else { return "—" }
        return "\(Music.name(Int(l.rounded())))–\(Music.name(Int(h.rounded())))"
    }
    private var tessituraText: String {
        guard let l = result.tessituraLow, let h = result.tessituraHigh else { return "—" }
        return "\(Music.name(Int(l)))–\(Music.name(Int(h)))"
    }

    private var voiceTypeHero: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("TIPO DI VOCE PROBABILE").font(.system(size: 10.5, weight: .semibold)).tracking(1.2).foregroundStyle(Theme.text3)
                Spacer()
                if let top = result.top { Pill(text: confidenceText(top.probability), color: top.probability >= 0.7 ? Theme.good : Theme.warn) }
            }
            if let top = result.top {
                Text(top.type.displayName)
                    .font(.system(size: 46, weight: .heavy, design: .rounded))
                    .foregroundStyle(Theme.forge)
                    .shadow(color: Theme.accentHot.opacity(0.35), radius: 18)
                VStack(spacing: 7) {
                    ForEach(Array(result.ranking.prefix(3).enumerated()), id: \.element.id) { i, s in
                        HStack(spacing: 10) {
                            Text(s.type.displayName).font(.system(size: 12.5, weight: i == 0 ? .semibold : .regular))
                                .foregroundStyle(i == 0 ? .white : Theme.text2).frame(width: 104, alignment: .leading)
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.white.opacity(0.07))
                                    Capsule().fill(i == 0 ? AnyShapeStyle(Theme.forge) : AnyShapeStyle(Color.white.opacity(0.25)))
                                        .frame(width: max(6, g.size.width * s.probability))
                                }
                            }
                            .frame(height: 7)
                            Text("\(Int((s.probability * 100).rounded()))%").font(.system(size: 12, weight: .semibold).monospacedDigit())
                                .foregroundStyle(i == 0 ? .white : Theme.text2).frame(width: 38, alignment: .trailing)
                        }
                    }
                }
                Text(top.type.describe).font(.system(size: 12)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Dati insufficienti").font(.system(size: 30, weight: .bold, design: .rounded)).foregroundStyle(.white)
                Text("Ripeti il test cantando un po' più forte o più vicino al microfono.").foregroundStyle(Theme.text2)
            }
        }
        .glass(radius: 22, padding: 20)
    }

    private func confidenceText(_ p: Double) -> String { p >= 0.7 ? "abbastanza chiara" : p >= 0.45 ? "probabile" : "incerta" }

    private var stabilityCard: some View {
        let score = result.stabilityScore ?? 0
        let color = score >= 75 ? Theme.good : score >= 50 ? Theme.warn : Theme.bad
        return VStack(spacing: 12) {
            Text("STABILITÀ").font(.system(size: 10.5, weight: .semibold)).tracking(1.2).foregroundStyle(Theme.text3)
                .frame(maxWidth: .infinity, alignment: .leading)
            ZStack {
                Circle().stroke(Color.white.opacity(0.07), lineWidth: 12)
                Circle().trim(from: 0, to: Double(score) / 100)
                    .stroke(AngularGradient(colors: [color.opacity(0.6), color], center: .center), style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: color.opacity(0.6), radius: 8)
                VStack(spacing: 0) {
                    Text(result.stabilityScore.map(String.init) ?? "—").font(.system(size: 38, weight: .heavy, design: .rounded).monospacedDigit()).foregroundStyle(.white)
                    Text("su 100").font(.system(size: 11)).foregroundStyle(Theme.text3)
                }
            }
            .frame(width: 128, height: 128)
            VStack(spacing: 4) {
                if let sd = result.stabilityCents {
                    Text(String(format: "Oscillazione ±%.0f cent", sd)).font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                }
                if let v = result.vibratoCents {
                    Text(v < 12 ? "Vibrato: quasi assente" : String(format: "Vibrato: ±%.0f cent%@", v, v > 70 ? " (molto ampio)" : ""))
                        .font(.system(size: 11.5)).foregroundStyle(Theme.text2)
                }
                if let d = result.driftCents {
                    Text(abs(d) < 10 ? "Nessuna deriva" : String(format: "Deriva %+.0f cent · %@", d, d > 0 ? "tendi a crescere" : "tendi a calare"))
                        .font(.system(size: 11.5)).foregroundStyle(Theme.text2)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .glass(radius: 22, padding: 20)
    }

    private func metric(_ title: String, value: String, detail: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 11, weight: .bold)).foregroundStyle(tint)
                    .frame(width: 24, height: 24).background(Circle().fill(tint.opacity(0.14)))
                Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.9).foregroundStyle(Theme.text3)
            }
            Text(value).font(.system(size: 22, weight: .bold, design: .rounded)).foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(detail).font(.system(size: 11)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(radius: 18, padding: 14)
    }
}

extension VoiceType {
    var describe: String {
        switch self {
        case .basso: return "La voce maschile più grave: colore scuro, a suo agio sotto il Do centrale."
        case .baritono: return "La voce maschile più diffusa: centro caldo tra il La2 e il Mi4."
        case .tenore: return "Voce maschile acuta: brilla sopra il Do centrale, fino al Sol4–La4 in voce piena."
        case .controtenore: return "Voce maschile che canta nel registro di contralto, soprattutto in falsetto / voce di testa."
        case .contralto: return "La voce femminile più grave: centro scuro e pieno attorno al Do4."
        case .mezzosoprano: return "Voce femminile intermedia: centro tra il La3 e il La4."
        case .soprano: return "La voce femminile più acuta: a suo agio sopra il La4."
        }
    }
}

struct KeyboardLegend: View {
    var body: some View {
        HStack(spacing: 12) {
            item(AnyShapeStyle(Theme.forge), "tessitura")
            item(AnyShapeStyle(Theme.accent.opacity(0.35)), "estensione")
            item(AnyShapeStyle(Theme.accent2.opacity(0.55)), "falsetto")
            HStack(spacing: 4) { Circle().fill(.white).frame(width: 7, height: 7); Text("nota comoda") }
            HStack(spacing: 4) { Image(systemName: "arrowtriangle.down.fill").font(.system(size: 8)).foregroundStyle(Theme.warn); Text("passaggio") }
        }
        .font(.system(size: 10.5)).foregroundStyle(Theme.text3)
    }
    private func item(_ s: AnyShapeStyle, _ t: String) -> some View {
        HStack(spacing: 4) { RoundedRectangle(cornerRadius: 2).fill(s).frame(width: 10, height: 10); Text(t) }
    }
}

/// Tastiera C2–C6 (estesa se serve) con estensione, tessitura, nota comoda e passaggio.
struct KeyboardRangeView: View {
    let result: VoiceProfileResult

    var body: some View {
        Canvas { ctx, size in
            let lo = min(36, Int((result.lowestMidi ?? 36).rounded()) - 2)
            let hi = max(84, Int((result.highestTotalMidi ?? 84).rounded()) + 2)
            let whites = (lo...hi).filter { !Music.isBlackKey($0) }
            let kw = size.width / CGFloat(whites.count)
            let top: CGFloat = 12
            let kh = size.height - top - 16
            var whiteX: [Int: CGFloat] = [:]
            for (i, m) in whites.enumerated() { whiteX[m] = CGFloat(i) * kw }

            enum Zone { case tess, range, falsetto }
            func zone(_ m: Int) -> Zone? {
                let d = Double(m)
                if let tl = result.tessituraLow, let th = result.tessituraHigh, d >= tl, d <= th { return .tess }
                if let l = result.lowestMidi, let h = result.highestMidi, d >= l.rounded(), d <= h.rounded() { return .range }
                if let h = result.highestMidi, let ht = result.highestTotalMidi, d > h.rounded(), d <= ht.rounded() { return .falsetto }
                return nil
            }
            func shading(_ z: Zone, rect: CGRect) -> GraphicsContext.Shading {
                switch z {
                case .tess: return .linearGradient(Gradient(colors: [Theme.accent, Theme.accentHot]), startPoint: CGPoint(x: rect.minX, y: rect.minY), endPoint: CGPoint(x: rect.minX, y: rect.maxY))
                case .range: return .color(Theme.accent.opacity(0.38))
                case .falsetto: return .color(Theme.accent2.opacity(0.55))
                }
            }

            for m in whites {
                let r = CGRect(x: whiteX[m]! + 0.75, y: top, width: kw - 1.5, height: kh)
                let p = Path(roundedRect: r, cornerRadius: 3)
                ctx.fill(p, with: .color(Color(white: 0.88)))
                if let z = zone(m) { ctx.fill(p, with: shading(z, rect: r)) }
                if Music.pitchClassIsC(m) {
                    ctx.draw(Text(Music.name(m)).font(.system(size: 9.5, weight: .semibold)).foregroundColor(Theme.text3),
                             at: CGPoint(x: whiteX[m]! + kw / 2, y: top + kh + 9))
                }
            }
            for m in lo...hi where Music.isBlackKey(m) {
                guard let left = whiteX[m - 1] else { continue }
                let r = CGRect(x: left + kw * 0.66, y: top, width: kw * 0.68, height: kh * 0.6)
                let p = Path(roundedRect: r, cornerRadius: 2)
                ctx.fill(p, with: .color(Color(white: 0.09)))
                if let z = zone(m) {
                    var c = ctx; c.opacity = 0.75
                    c.fill(Path(roundedRect: r.insetBy(dx: 1.2, dy: 1.2), cornerRadius: 2), with: shading(z, rect: r))
                }
            }
            func xCenter(_ midi: Double) -> CGFloat? {
                let m = Int(midi.rounded())
                if let x = whiteX[m] { return x + kw / 2 }
                if let x = whiteX[m - 1] { return x + kw }
                return nil
            }
            if let c = result.comfortMidi, let x = xCenter(c) {
                let r = CGRect(x: x - 5.5, y: top + kh - 17, width: 11, height: 11)
                ctx.fill(Path(ellipseIn: r.insetBy(dx: -2, dy: -2)), with: .color(.black.opacity(0.35)))
                ctx.fill(Path(ellipseIn: r), with: .color(.white))
            }
            if let p = result.passaggioMidi, let x = xCenter(p) {
                var tri = Path()
                tri.move(to: CGPoint(x: x, y: top - 1)); tri.addLine(to: CGPoint(x: x - 6, y: 1)); tri.addLine(to: CGPoint(x: x + 6, y: 1)); tri.closeSubpath()
                ctx.fill(tri, with: .color(Theme.warn))
            }
        }
    }
}
