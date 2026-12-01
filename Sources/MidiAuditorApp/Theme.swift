import SwiftUI
import MidiAuditorCore

enum StudioTheme {
    static let background = Color(red: 0.055, green: 0.065, blue: 0.090)
    static let panel = Color(red: 0.086, green: 0.102, blue: 0.141)
    static let card = Color(red: 0.114, green: 0.135, blue: 0.184)
    static let cardHover = Color(red: 0.145, green: 0.172, blue: 0.235)
    static let border = Color.white.opacity(0.09)

    static let cyan = Color(red: 0.13, green: 0.83, blue: 0.93)
    static let amber = Color(red: 0.96, green: 0.62, blue: 0.04)
    static let violet = Color(red: 0.75, green: 0.52, blue: 0.99)
    static let emerald = Color(red: 0.06, green: 0.73, blue: 0.51)
    static let coral = Color(red: 0.98, green: 0.44, blue: 0.52)
    static let indigo = Color(red: 0.39, green: 0.40, blue: 0.95)

    static func color(for kind: MIDIMessageKind) -> Color {
        switch kind {
        case .noteOn: return cyan
        case .noteOff: return cyan.opacity(0.65)
        case .polyAftertouch, .channelPressure: return indigo
        case .controlChange: return amber
        case .cc14Bit, .nrpn, .rpn: return emerald
        case .pitchBend: return Color.mint
        case .sysEx: return violet
        case .programChange: return Color.orange
        default: return Color.secondary
        }
    }

    static func color(for type: InferredControlHardwareType) -> Color {
        switch type {
        case .velocityPad, .momentaryButton, .toggleButton, .programSelector:
            return cyan
        case .continuousFaderOrKnob:
            return amber
        case .highRes14BitFader, .nrpnControl:
            return emerald
        case .relativeEncoderTwosComplement, .relativeEncoderBinaryOffset, .relativeEncoderSignMagnitude, .programEncoderWheel:
            return indigo
        case .pitchOrJogWheel:
            return Color.mint
        case .sysExProprietaryControl:
            return violet
        }
    }
}

struct StudioBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(color.opacity(0.15), in: Capsule())
            .overlay(Capsule().strokeBorder(color.opacity(0.35), lineWidth: 0.8))
    }
}

struct RotaryKnobWidget: View {
    let normalized: Double
    let accent: Color
    var size: CGFloat = 54

    var body: some View {
        ZStack {
            Circle()
                .fill(StudioTheme.background)
                .frame(width: size, height: size)

            Circle()
                .trim(from: 0.15, to: 0.85)
                .stroke(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                .rotationEffect(.degrees(90))
                .frame(width: size - 6, height: size - 6)

            Circle()
                .trim(from: 0.15, to: 0.15 + 0.70 * min(1.0, max(0.0, normalized)))
                .stroke(accent, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                .rotationEffect(.degrees(90))
                .frame(width: size - 6, height: size - 6)

            // Indicator pointer
            let angleDeg = 144.0 + 252.0 * min(1.0, max(0.0, normalized))
            Capsule()
                .fill(Color.white)
                .frame(width: 2.5, height: size * 0.26)
                .offset(y: -size * 0.18)
                .rotationEffect(.degrees(angleDeg + 90))
        }
    }
}

struct SignalOscilloscopeView: View {
    let samples: [ControlSamplePoint]
    let accent: Color
    var height: CGFloat = 86

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height

            // Subtle horizontal reference lines (0%, 50%, 100%)
            for frac in [0.1, 0.5, 0.9] {
                let y = h * frac
                var grid = Path()
                grid.move(to: CGPoint(x: 0, y: y))
                grid.addLine(to: CGPoint(x: w, y: y))
                context.stroke(grid, with: .color(.white.opacity(0.07)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }

            guard samples.count >= 2 else {
                if let single = samples.first {
                    let y = h - CGFloat(single.normalized) * (h - 12) - 6
                    let dot = Path(ellipseIn: CGRect(x: w / 2 - 4, y: y - 4, width: 8, height: 8))
                    context.fill(dot, with: .color(accent))
                }
                return
            }

            var linePath = Path()
            var fillPath = Path()

            for (idx, pt) in samples.enumerated() {
                let x = CGFloat(idx) / CGFloat(max(1, samples.count - 1)) * w
                let y = h - CGFloat(min(1.0, max(0.0, pt.normalized))) * (h - 14) - 7
                if idx == 0 {
                    linePath.move(to: CGPoint(x: x, y: y))
                    fillPath.move(to: CGPoint(x: x, y: h))
                    fillPath.addLine(to: CGPoint(x: x, y: y))
                } else {
                    linePath.addLine(to: CGPoint(x: x, y: y))
                    fillPath.addLine(to: CGPoint(x: x, y: y))
                }
            }

            fillPath.addLine(to: CGPoint(x: w, y: h))
            fillPath.closeSubpath()

            context.fill(
                fillPath,
                with: .linearGradient(
                    Gradient(colors: [accent.opacity(0.28), accent.opacity(0.01)]),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: 0, y: h)
                )
            )
            context.stroke(linePath, with: .color(accent), style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))

            if let last = samples.last {
                let lastY = h - CGFloat(min(1.0, max(0.0, last.normalized))) * (h - 14) - 7
                let dot = Path(ellipseIn: CGRect(x: w - 4.5, y: lastY - 4.5, width: 9, height: 9))
                context.fill(dot, with: .color(accent))
            }
        }
        .frame(height: height)
        .background(StudioTheme.background, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(StudioTheme.border, lineWidth: 1))
    }
}
