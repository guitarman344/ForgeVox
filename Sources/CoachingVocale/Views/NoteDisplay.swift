import SwiftUI
import VoiceCore

/// "Orb" centrale: nota rilevata, nome italiano, Hz e anello di intonazione in cent.
struct NoteOrb: View {
    @EnvironmentObject var audio: LiveAudioModel

    var body: some View {
        let midi = audio.currentMidi
        let cents = midi.map(Music.cents)
        let color = Theme.tuning(cents)
        GeometryReader { g in
            let d = min(g.size.width, g.size.height)
            ZStack {
                // alone
                Circle().fill(RadialGradient(colors: [color.opacity(midi == nil ? 0 : 0.16), .clear],
                                             center: .center, startRadius: d * 0.05, endRadius: d * 0.5))
                Circle().stroke(color.opacity(midi == nil ? 0 : 0.35), lineWidth: d * 0.03).blur(radius: d * 0.04)
                // anello base + tacche
                Circle().stroke(Color.white.opacity(0.06), lineWidth: d * 0.055)
                ForEach(-5...5, id: \.self) { i in
                    Capsule().fill(Color.white.opacity(i == 0 ? 0.7 : 0.18))
                        .frame(width: i == 0 ? 3 : 1.5, height: i == 0 ? d * 0.07 : d * 0.035)
                        .offset(y: -d / 2 + d * 0.085)
                        .rotationEffect(.degrees(Double(i) * 13.5))
                }
                // arco dello scarto: da 0 (in alto) verso ±cent (±50 cent = ±135°)
                if let c = cents {
                    let span = c / 50 * 0.375   // frazione di cerchio
                    Circle()
                        .trim(from: 0, to: abs(span))
                        .stroke(color, style: StrokeStyle(lineWidth: d * 0.055, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .scaleEffect(x: span < 0 ? -1 : 1, y: 1)
                        .shadow(color: color.opacity(0.8), radius: 8)
                    // indicatore
                    Circle().fill(.white).frame(width: d * 0.045, height: d * 0.045)
                        .shadow(color: color, radius: 6)
                        .offset(y: -d / 2)
                        .rotationEffect(.degrees(c / 50 * 135))
                }
                // testo
                VStack(spacing: 2) {
                    if let m = midi {
                        let n = Int(m.rounded())
                        Text(Music.name(n))
                            .font(.system(size: d * 0.25, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)
                            .minimumScaleFactor(0.6).lineLimit(1)
                        Text(Music.italian(n)).font(.system(size: d * 0.075, weight: .semibold)).foregroundStyle(Theme.text2)
                        HStack(spacing: 6) {
                            Text(String(format: "%.1f Hz", audio.currentHz ?? 0))
                            Text("·").foregroundStyle(Theme.text3)
                            Text(String(format: "%+.0f¢", cents ?? 0)).foregroundStyle(color)
                        }
                        .font(.system(size: d * 0.05, weight: .medium).monospacedDigit())
                        .foregroundStyle(Theme.text2)
                        .padding(.top, 4)
                    } else {
                        Image(systemName: "waveform").font(.system(size: d * 0.16, weight: .medium))
                            .foregroundStyle(Theme.text3)
                            .symbolEffect(.variableColor.iterative, options: .repeating)
                        Text("Canta una nota").font(.system(size: d * 0.06, weight: .medium)).foregroundStyle(Theme.text3)
                            .padding(.top, 6)
                    }
                }
            }
            .frame(width: d, height: d)
            .position(x: g.size.width / 2, y: g.size.height / 2)
            .animation(.spring(response: 0.18, dampingFraction: 0.8), value: cents ?? 0)
            .animation(.easeOut(duration: 0.25), value: midi == nil)
        }
    }
}
