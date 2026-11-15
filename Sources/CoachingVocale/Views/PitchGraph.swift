import SwiftUI
import VoiceCore

/// Grafico scorrevole dell'intonazione con tastiera verticale come asse.
/// Se c'è un profilo evidenzia tessitura e passaggio.
struct PitchGraph: View {
    var history: [PitchSample]
    var now: Double
    var window: Double
    var highlight: VoiceProfileResult?
    var currentMidi: Double?

    private var range: ClosedRange<Double> {
        var lo = 43.0, hi = 69.0
        if let r = highlight, let l = r.lowestMidi, let h = r.highestTotalMidi ?? r.highestMidi {
            lo = min(lo, l - 2); hi = max(hi, h + 2)
        }
        let mids = history.map(\.midi)
        if let mn = mids.min(), let mx = mids.max() {
            lo = min(lo, mn - 3); hi = max(hi, mx + 3)
        }
        return lo.rounded(.down)...hi.rounded(.up)
    }

    var body: some View {
        Canvas { ctx, size in
            let r = range
            let keyW: CGFloat = 46
            let plotW = size.width - keyW
            let span = r.upperBound - r.lowerBound
            let rowH = size.height / CGFloat(span + 1)
            func y(_ m: Double) -> CGFloat { size.height * CGFloat(1 - (m - r.lowerBound + 0.5) / (span + 1)) }
            func x(_ t: Double) -> CGFloat { keyW + plotW * CGFloat(1 - (now - t) / window) }
            let active = currentMidi.map { Int($0.rounded()) }

            // corsie delle note
            for m in Int(r.lowerBound)...Int(r.upperBound) {
                let rect = CGRect(x: keyW, y: y(Double(m)) - rowH / 2, width: plotW, height: rowH)
                if Music.isBlackKey(m) { ctx.fill(Path(rect), with: .color(.black.opacity(0.18))) }
                if m == active { ctx.fill(Path(rect), with: .color(Theme.accent.opacity(0.10))) }
                if Music.pitchClassIsC(m) {
                    var l = Path(); l.move(to: CGPoint(x: keyW, y: rect.maxY)); l.addLine(to: CGPoint(x: size.width, y: rect.maxY))
                    ctx.stroke(l, with: .color(.white.opacity(0.10)), lineWidth: 1)
                }
            }

            // tessitura + passaggio
            if let p = highlight {
                if let tl = p.tessituraLow, let th = p.tessituraHigh {
                    let rect = CGRect(x: keyW, y: y(th) - rowH / 2, width: plotW, height: y(tl) - y(th) + rowH)
                    ctx.fill(Path(rect), with: .linearGradient(Gradient(colors: [Theme.accent.opacity(0.10), Theme.accentHot.opacity(0.06)]),
                                                                startPoint: rect.origin, endPoint: CGPoint(x: rect.maxX, y: rect.maxY)))
                }
                if let pm = p.passaggioMidi {
                    var l = Path(); l.move(to: CGPoint(x: keyW, y: y(pm))); l.addLine(to: CGPoint(x: size.width, y: y(pm)))
                    ctx.stroke(l, with: .color(Theme.warn.opacity(0.65)), style: StrokeStyle(lineWidth: 1.2, dash: [6, 5]))
                }
            }

            // tastiera verticale: fondo chiaro + tasti neri, separatori tra i bianchi
            let keyRect = CGRect(x: 0, y: 0, width: keyW - 6, height: size.height)
            ctx.fill(Path(keyRect), with: .color(Color(white: 0.90)))
            for m in Int(r.lowerBound)...Int(r.upperBound) {
                let cy = y(Double(m))
                if !Music.isBlackKey(m) && [4, 11].contains(((m % 12) + 12) % 12) || Music.pitchClassIsC(m) {
                    // separatore sotto Do e sopra Mi/Si (dove non c'è un nero in mezzo)
                    let edge = Music.pitchClassIsC(m) ? cy + rowH / 2 : cy - rowH / 2
                    var l = Path(); l.move(to: CGPoint(x: 0, y: edge)); l.addLine(to: CGPoint(x: keyW - 6, y: edge))
                    ctx.stroke(l, with: .color(.black.opacity(0.25)), lineWidth: 0.8)
                }
                if Music.isBlackKey(m) {
                    // separatore bianco a metà del nero
                    var l = Path(); l.move(to: CGPoint(x: 0, y: cy)); l.addLine(to: CGPoint(x: keyW - 6, y: cy))
                    ctx.stroke(l, with: .color(.black.opacity(0.25)), lineWidth: 0.8)
                    let br = CGRect(x: 0, y: cy - rowH * 0.42, width: (keyW - 6) * 0.6, height: rowH * 0.84)
                    ctx.fill(Path(roundedRect: br, cornerRadius: 2), with: .color(m == active ? Theme.accent : Color(white: 0.08)))
                } else if m == active {
                    let ar = CGRect(x: 0, y: cy - rowH / 2, width: keyW - 6, height: rowH)
                    ctx.fill(Path(ar), with: .color(Theme.accent))
                }
                if Music.pitchClassIsC(m) && rowH >= 7 {
                    ctx.draw(Text(Music.name(m)).font(.system(size: min(10, rowH * 0.9), weight: .bold)).foregroundColor(m == active ? .white : .black.opacity(0.55)),
                             at: CGPoint(x: keyW - 10, y: cy), anchor: .trailing)
                }
            }
            ctx.fill(Path(CGRect(x: keyW - 6, y: 0, width: 6, height: size.height)), with: .color(.black.opacity(0.35)))

            // curva di intonazione (spezzata nelle pause), con alone
            var path = Path()
            var prev: PitchSample?
            for s in history {
                let pt = CGPoint(x: x(s.t), y: y(s.midi))
                if let p = prev, s.t - p.t < 0.06 { path.addLine(to: pt) } else { path.move(to: pt) }
                prev = s
            }
            let grad = GraphicsContext.Shading.linearGradient(Gradient(colors: [Theme.accent2, Theme.accent, Theme.accentHot]),
                                                              startPoint: CGPoint(x: keyW, y: 0), endPoint: CGPoint(x: size.width, y: 0))
            var glow = ctx
            glow.addFilter(.blur(radius: 6))
            glow.opacity = 0.7
            glow.stroke(path, with: grad, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            ctx.stroke(path, with: grad, style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))

            if let last = history.last, now - last.t < 0.15 {
                let c = CGPoint(x: x(last.t), y: y(last.midi))
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 9, y: c.y - 9, width: 18, height: 18)), with: .color(Theme.accentHot.opacity(0.3)))
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 4.5, y: c.y - 4.5, width: 9, height: 9)), with: .color(.white))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 12) {
                if highlight != nil {
                    legend(Theme.accent.opacity(0.5), "tessitura")
                    HStack(spacing: 4) {
                        Rectangle().fill(Theme.warn).frame(width: 12, height: 1.5)
                        Text("passaggio")
                    }
                }
                Text("ultimi \(Int(window)) s")
            }
            .font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.text3)
            .padding(10)
        }
    }

    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) { RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 10, height: 10); Text(t) }
    }
}

extension Music {
    static func pitchClassIsC(_ midi: Int) -> Bool { ((midi % 12) + 12) % 12 == 0 }
}
