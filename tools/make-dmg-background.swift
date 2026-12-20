// Draws the DMG window background (660×420 @2x): light panel, drag arrow, short instruction.
// Light, because Finder draws the icon labels in dark text.
import AppKit
let out = URL(fileURLWithPath: CommandLine.arguments[1])
let W = 660, H = 420, scale = 2
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W * scale, pixelsHigh: H * scale, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: W, height: H)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSColor(calibratedWhite: 0.94, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
// Dot grid texture.
NSColor.black.withAlphaComponent(0.07).setFill()
for x in stride(from: 12, to: W, by: 18) { for y in stride(from: 12, to: H, by: 18) {
    NSBezierPath(ovalIn: NSRect(x: x, y: y, width: 2, height: 2)).fill() } }
// Arrow between the two icon positions (Finder y=200 from top → 220 from bottom).
let signal = NSColor(calibratedRed: 1, green: 0.27, blue: 0.16, alpha: 1)
signal.setFill()
for i in 0..<7 { NSBezierPath(ovalIn: NSRect(x: 262 + i * 18, y: 216, width: 7, height: 7)).fill() }
let head = NSBezierPath(); head.move(to: NSPoint(x: 392, y: 232)); head.line(to: NSPoint(x: 408, y: 219.5)); head.line(to: NSPoint(x: 392, y: 207)); head.close(); head.fill()
func text(_ s: String, _ y: CGFloat, _ size: CGFloat, _ color: NSColor, kern: CGFloat = 0) {
    let style = NSMutableParagraphStyle(); style.alignment = .center
    let a: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: size, weight: .medium),
                                            .foregroundColor: color, .paragraphStyle: style, .kern: kern]
    NSAttributedString(string: s, attributes: a).draw(in: NSRect(x: 0, y: y, width: CGFloat(W), height: size * 1.6))
}
text("DRAG DUCK INTO APPLICATIONS", 70, 12, NSColor.black.withAlphaComponent(0.7), kern: 2)
text("Blocked on first open? System Settings › Privacy & Security › Open Anyway", 44, 10, NSColor.black.withAlphaComponent(0.45))
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: out)
