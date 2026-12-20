// Draws DUCK's app icon (dot-matrix word mark on a dark squircle) and writes app/AppIcon.icns.
// Usage: swift tools/make-icon.swift <output-dir>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let glyphs: [[String]] = [
    ["1110", "1001", "1001", "1001", "1001", "1001", "1110"], // D
    ["1001", "1001", "1001", "1001", "1001", "1001", "0110"], // U
    ["0111", "1000", "1000", "1000", "1000", "1000", "0111"], // C
    ["1001", "1010", "1100", "1100", "1010", "1001", "1001"], // K
]

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    // macOS icon grid: 824/1024 body with ~185/1024 corner radius.
    let inset = s * 100 / 1024, body = s - inset * 2
    let rect = CGRect(x: inset, y: inset, width: body, height: body)
    let path = CGPath(roundedRect: rect, cornerWidth: body * 0.225, cornerHeight: body * 0.225, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: NSColor.black.withAlphaComponent(0.45).cgColor)
    ctx.addPath(path); ctx.setFillColor(NSColor(calibratedWhite: 0.06, alpha: 1).cgColor); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState(); ctx.addPath(path); ctx.clip()
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                          colors: [NSColor(calibratedWhite: 0.13, alpha: 1).cgColor, NSColor(calibratedWhite: 0.035, alpha: 1).cgColor] as CFArray,
                          locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: rect.maxY), end: CGPoint(x: 0, y: rect.minY), options: [])
    ctx.restoreGState()
    ctx.addPath(path); ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.08).cgColor); ctx.setLineWidth(max(1, s / 512)); ctx.strokePath()

    // Dot-matrix "DUCK": 4 glyphs × 4 columns, 7 rows; one column gap between letters.
    let cols = 4 * 4 + 3, rows = 7
    let pitch = body * 0.78 / CGFloat(cols)
    let dot = pitch * 0.72
    let gridW = pitch * CGFloat(cols), gridH = pitch * CGFloat(rows)
    let x0 = rect.midX - gridW / 2, y0 = rect.midY - gridH / 2 - body * 0.03
    for (g, glyph) in glyphs.enumerated() {
        for (r, row) in glyph.enumerated() {
            for (c, bit) in row.enumerated() {
                let col = g * 5 + c
                let x = x0 + CGFloat(col) * pitch + (pitch - dot) / 2
                let y = y0 + CGFloat(rows - 1 - r) * pitch + (pitch - dot) / 2
                ctx.setFillColor(bit == "1" ? NSColor(calibratedWhite: 0.94, alpha: 1).cgColor : NSColor.white.withAlphaComponent(0.06).cgColor)
                ctx.fillEllipse(in: CGRect(x: x, y: y, width: dot, height: dot))
            }
        }
    }
    // Signal dot (the "ducked" indicator) above the K.
    let sd = dot * 1.25
    ctx.setFillColor(NSColor(calibratedRed: 1, green: 0.27, blue: 0.16, alpha: 1).cgColor)
    ctx.fillEllipse(in: CGRect(x: x0 + gridW - sd - (pitch - dot) / 2, y: y0 + gridH + pitch * 1.4, width: sd, height: sd))

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let iconset = out.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! render(base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try! render(base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try! render(1024).write(to: out.appendingPathComponent("AppIcon-1024.png"))
print(iconset.path)
