import SwiftUI

// Visual language: near-black surfaces, hairline borders, monospaced caps labels,
// one signal colour. Nothing OS dot-matrix + Teenage Engineering tick scales.
enum Theme {
    static let bg = Color(red: 0.039, green: 0.039, blue: 0.043)
    static let card = Color(red: 0.075, green: 0.075, blue: 0.082)
    static let line = Color.white.opacity(0.08)
    static let text = Color(red: 0.93, green: 0.93, blue: 0.92)
    static let dim = Color.white.opacity(0.45)
    static let faint = Color.white.opacity(0.18)
    static let signal = Color(red: 1.0, green: 0.27, blue: 0.16) // signal orange-red
    static let ok = Color(red: 0.45, green: 0.95, blue: 0.62)

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

/// Small uppercase label.
struct Caps: View {
    let text: String
    var color: Color = Theme.dim
    init(_ text: String, color: Color = Theme.dim) { self.text = text; self.color = color }
    var body: some View {
        Text(text.uppercased()).font(Theme.mono(9.5, .medium)).tracking(1.4).foregroundStyle(color)
    }
}

/// Card surface.
struct Panel<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line))
    }
}

/// 5×7 dot-matrix word mark.
struct DotMatrix: View {
    let text: String
    var dot: CGFloat = 3
    var gap: CGFloat = 1.6
    var color: Color = Theme.text

    private static let glyphs: [Character: [String]] = [
        "D": ["1110", "1001", "1001", "1001", "1001", "1001", "1110"],
        "U": ["1001", "1001", "1001", "1001", "1001", "1001", "0110"],
        "C": ["0111", "1000", "1000", "1000", "1000", "1000", "0111"],
        "K": ["1001", "1010", "1100", "1100", "1010", "1001", "1001"],
    ]

    var body: some View {
        HStack(alignment: .top, spacing: dot + gap * 2) {
            ForEach(Array(text.enumerated()), id: \.offset) { _, ch in
                let rows = Self.glyphs[ch] ?? Array(repeating: "0000", count: 7)
                VStack(spacing: gap) {
                    ForEach(0..<rows.count, id: \.self) { r in
                        HStack(spacing: gap) {
                            ForEach(Array(rows[r].enumerated()), id: \.offset) { _, bit in
                                Circle().fill(bit == "1" ? color : color.opacity(0.07)).frame(width: dot, height: dot)
                            }
                        }
                    }
                }
            }
        }
    }
}

/// A 6 pt status dot that blinks while active. A stepped 0.8 s blink redraws only this dot
/// ~1×/s; a `repeatForever` animation here re-rendered the whole window every frame
/// (~25 % CPU on an M1 during calls).
struct BlinkDot: View {
    let color: Color
    let blinking: Bool

    var body: some View {
        if blinking {
            TimelineView(.periodic(from: .now, by: 0.8)) { ctx in
                let on = Int(ctx.date.timeIntervalSinceReferenceDate / 0.8) % 2 == 0
                Circle().fill(color).frame(width: 6, height: 6).opacity(on ? 1 : 0.35)
            }
        } else {
            Circle().fill(color).frame(width: 6, height: 6)
        }
    }
}

/// Status pill with a blinking dot.
struct StatusPill: View {
    let phase: DuckPhase
    let detail: String

    var color: Color {
        switch phase {
        case .idle: Theme.dim
        case .listening: Theme.ok
        case .ducking, .manual: Theme.signal
        }
    }

    var body: some View {
        HStack(spacing: 7) {
            BlinkDot(color: color, blinking: phase != .idle)
            Text(phase.label).font(Theme.mono(10, .semibold)).tracking(1.2).foregroundStyle(Theme.text)
            if !detail.isEmpty {
                Text(detail).font(Theme.mono(10)).foregroundStyle(Theme.dim).lineLimit(1)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Capsule().fill(Color.white.opacity(0.05)))
        .overlay(Capsule().strokeBorder(Theme.line))
    }
}

/// Segmented level bar (0…1), Teenage-Engineering style.
struct SegmentBar: View {
    var value: Double
    var segments = 32
    var color: Color = Theme.text
    var marker: Double? = nil
    var height: CGFloat = 14

    // Drawn as one Canvas (a single layer) with no implicit animation: the voice meter
    // updates ~20×/s, and 32 animated views re-rendered the window continuously.
    var body: some View {
        Canvas { ctx, size in
            let n = max(segments, 1)
            let w = max((size.width - CGFloat(n - 1) * 2) / CGFloat(n), 1)
            let lit = value * Double(n) - 0.01
            let off = Theme.faint.opacity(0.5)
            for i in 0..<n {
                let r = CGRect(x: CGFloat(i) * (w + 2), y: 0, width: w, height: size.height)
                ctx.fill(Path(roundedRect: r, cornerRadius: 1), with: .color(Double(i) < lit ? color : off))
            }
        }
        .frame(height: height)
        .overlay(alignment: .leading) {
            if let m = marker {
                GeometryReader { geo in
                    Rectangle().fill(Theme.signal).frame(width: 1.5, height: height + 6)
                        .offset(x: geo.size.width * m - 0.75, y: -3)
                }
                .frame(height: height)
            }
        }
    }
}

/// Tick-scale slider. Drag anywhere on the scale.
struct TickSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var step: Double = 0
    var ticks = 41

    private var t: Double { (value - range.lowerBound) / (range.upperBound - range.lowerBound) }

    var body: some View {
        GeometryReader { geo in
            let W = geo.size.width
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    ForEach(0..<ticks, id: \.self) { i in
                        let pos = Double(i) / Double(ticks - 1)
                        let major = i % 5 == 0
                        Rectangle()
                            .fill(pos <= t + 0.0001 ? Theme.text : Theme.faint)
                            .frame(width: 1, height: major ? 14 : 8)
                        if i < ticks - 1 { Spacer(minLength: 0) }
                    }
                }
                .frame(height: 18, alignment: .bottom)
                Capsule().fill(Theme.signal).frame(width: 3, height: 20)
                    // A flat halo rather than .shadow: a blurred shadow is re-rasterised every time
                    // the window's layer redraws (20×/s while the voice meter is live).
                    .background(Capsule().fill(Theme.signal.opacity(0.22)).frame(width: 9, height: 24))
                    .offset(x: max(0, min(W - 3, W * t - 1.5)))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                let nt = min(max(Double(g.location.x / W), 0), 1)
                var v = range.lowerBound + nt * (range.upperBound - range.lowerBound)
                if step > 0 { v = (v / step).rounded() * step }
                value = min(max(v, range.lowerBound), range.upperBound)
            })
        }
        .frame(height: 22)
    }
}

/// Labeled slider row with a value readout.
struct SliderRow: View {
    let title: String
    let hint: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 0
    let format: (Double) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Caps(title, color: Theme.text.opacity(0.8))
                Spacer()
                Text(format(value)).font(Theme.mono(12, .medium)).foregroundStyle(Theme.text).monospacedDigit()
            }
            TickSlider(value: $value, range: range, step: step)
            if !hint.isEmpty { Text(hint).font(.system(size: 11)).foregroundStyle(Theme.dim) }
        }
    }
}

/// Minimal switch.
struct Switch: View {
    @Binding var isOn: Bool
    var body: some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule().fill(isOn ? Theme.signal : Color.white.opacity(0.1)).frame(width: 34, height: 20)
            Circle().fill(isOn ? Color.white : Theme.dim).frame(width: 14, height: 14).padding(3)
        }
        .animation(.spring(response: 0.25, dampingFraction: 0.8), value: isOn)
        .onTapGesture { isOn.toggle() }
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

struct ToggleRow: View {
    let title: String
    let hint: String
    @Binding var isOn: Bool
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                if !hint.isEmpty { Text(hint).font(.system(size: 11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer()
            Switch(isOn: $isOn)
        }
    }
}

/// Flat button.
struct KeyButton: View {
    let title: String
    var accent = false
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Text(title.uppercased())
                .font(Theme.mono(10.5, .semibold)).tracking(1.2)
                .foregroundStyle(accent ? Color.black : Theme.text)
                .frame(maxWidth: .infinity).padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(accent ? Theme.signal : Color.white.opacity(hover ? 0.09 : 0.05)))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(accent ? .clear : Theme.line))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Segmented choice.
struct Segmented: View {
    let options: [String]
    @Binding var selection: Int
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { i in
                Text(options[i].uppercased())
                    .font(Theme.mono(10, .semibold)).tracking(1.1)
                    .foregroundStyle(selection == i ? Color.black : Theme.dim)
                    .frame(maxWidth: .infinity).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(selection == i ? Theme.text : .clear))
                    .contentShape(Rectangle())
                    .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { selection = i } }
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.line))
    }
}

func pct(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
func ms(_ v: Double) -> String { v >= 1000 ? String(format: "%.1fs", v / 1000) : "\(Int(v.rounded()))ms" }
