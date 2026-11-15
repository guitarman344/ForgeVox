import SwiftUI

enum Theme {
    static let bg0 = Color(red: 0.043, green: 0.051, blue: 0.078)     // #0B0D14
    static let bg1 = Color(red: 0.071, green: 0.086, blue: 0.141)     // #121624
    static let accent = Color(red: 1.00, green: 0.48, blue: 0.18)      // arancio "forgia"
    static let accentHot = Color(red: 1.00, green: 0.24, blue: 0.50)   // magenta
    static let accent2 = Color(red: 0.30, green: 0.55, blue: 1.00)     // blu falsetto
    static let violet = Color(red: 0.62, green: 0.42, blue: 1.00)
    static let good = Color(red: 0.20, green: 0.83, blue: 0.60)
    static let warn = Color(red: 0.98, green: 0.75, blue: 0.14)
    static let bad = Color(red: 0.97, green: 0.44, blue: 0.44)
    static let text2 = Color.white.opacity(0.62)
    static let text3 = Color.white.opacity(0.38)
    static let stroke = Color.white.opacity(0.08)
    static let card = Color.white.opacity(0.045)

    static let forge = LinearGradient(colors: [accent, accentHot], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let cool = LinearGradient(colors: [accent2, violet], startPoint: .topLeading, endPoint: .bottomTrailing)

    static func tuning(_ cents: Double?) -> Color {
        guard let c = cents.map(abs) else { return .white.opacity(0.3) }
        return c <= 10 ? good : c <= 25 ? warn : bad
    }
}

struct GlassCard: ViewModifier {
    var radius: CGFloat = 20
    var padding: CGFloat = 18
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Theme.card)
                    .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(LinearGradient(colors: [.white.opacity(0.05), .clear], startPoint: .top, endPoint: .center)))
            )
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
    }
}

extension View {
    func glass(radius: CGFloat = 20, padding: CGFloat = 18) -> some View { modifier(GlassCard(radius: radius, padding: padding)) }
}

/// Bottone principale con gradiente.
struct ForgeButtonStyle: ButtonStyle {
    var gradient: LinearGradient = Theme.forge
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 20).padding(.vertical, 11)
            .background(Capsule().fill(gradient))
            .shadow(color: Theme.accentHot.opacity(configuration.isPressed ? 0.2 : 0.45), radius: configuration.isPressed ? 4 : 14, y: 4)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

struct GhostButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 16).padding(.vertical, 9)
            .background(Capsule().fill(.white.opacity(configuration.isPressed ? 0.12 : 0.06)))
            .overlay(Capsule().strokeBorder(Theme.stroke))
    }
}

/// Sfondo con aloni di colore che si muovono lentamente.
struct AuroraBackground: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                ctx.fill(Path(CGRect(origin: .zero, size: size)),
                         with: .linearGradient(Gradient(colors: [Theme.bg1, Theme.bg0]),
                                               startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                let blobs: [(Color, Double, Double, Double)] = [
                    (Theme.accent, 0.18, 0.12, 0.00),
                    (Theme.accentHot, 0.85, 0.20, 2.10),
                    (Theme.accent2, 0.70, 0.95, 4.20),
                ]
                ctx.addFilter(.blur(radius: 90))
                for (c, x, y, ph) in blobs {
                    let cx = size.width * (x + 0.05 * sin(t * 0.07 + ph))
                    let cy = size.height * (y + 0.06 * cos(t * 0.05 + ph))
                    let r = min(size.width, size.height) * 0.38
                    ctx.fill(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)),
                             with: .color(c.opacity(0.13)))
                }
            }
        }
        .ignoresSafeArea()
    }
}

struct SectionTitle: View {
    var title: String
    var subtitle: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 28, weight: .bold, design: .rounded)).foregroundStyle(.white)
            if let subtitle { Text(subtitle).font(.system(size: 14)).foregroundStyle(Theme.text2) }
        }
    }
}

struct Pill: View {
    var text: String
    var color: Color = Theme.accent
    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .bold)).textCase(.uppercase).tracking(0.6)
            .foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.15)))
    }
}
