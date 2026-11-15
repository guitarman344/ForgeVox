// Genera Support/AppIcon.icns: `swift scripts/make-icon.swift`
import AppKit

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let inset = s * 0.09
    let rect = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let path = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.225, yRadius: rect.width * 0.225)
    // ombra
    let shadow = NSShadow(); shadow.shadowBlurRadius = s * 0.03; shadow.shadowOffset = NSSize(width: 0, height: -s * 0.012)
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35); shadow.set()
    NSGradient(colors: [NSColor(red: 0.07, green: 0.08, blue: 0.13, alpha: 1), NSColor(red: 0.03, green: 0.035, blue: 0.06, alpha: 1)])!
        .draw(in: path, angle: -90)
    NSShadow().set()
    // alone
    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    let glow = NSGradient(colors: [NSColor(red: 1, green: 0.3, blue: 0.45, alpha: 0.55), .clear])!
    glow.draw(fromCenter: NSPoint(x: s * 0.5, y: s * 0.42), radius: 0, toCenter: NSPoint(x: s * 0.5, y: s * 0.42), radius: s * 0.5, options: [])
    NSGraphicsContext.restoreGraphicsState()
    // barre della forma d'onda
    let heights: [CGFloat] = [0.16, 0.30, 0.46, 0.62, 0.46, 0.34, 0.22]
    let bw = rect.width * 0.068, gap = rect.width * 0.045
    let total = CGFloat(heights.count) * bw + CGFloat(heights.count - 1) * gap
    var x = s / 2 - total / 2
    let grad = NSGradient(colors: [NSColor(red: 1, green: 0.48, blue: 0.18, alpha: 1), NSColor(red: 1, green: 0.24, blue: 0.5, alpha: 1)])!
    for h in heights {
        let bh = rect.height * h
        let bar = NSBezierPath(roundedRect: NSRect(x: x, y: s / 2 - bh / 2, width: bw, height: bh), xRadius: bw / 2, yRadius: bw / 2)
        grad.draw(in: bar, angle: 90)
        x += bw + gap
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let set = root.appendingPathComponent("build/AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! render(base).write(to: set.appendingPathComponent("icon_\(base)x\(base).png"))
    try! render(base * 2).write(to: set.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", root.appendingPathComponent("Support/AppIcon.icns").path]
try! p.run(); p.waitUntilExit()
try! render(1024).write(to: root.appendingPathComponent("docs/icon.png"))
print("Support/AppIcon.icns creato")
