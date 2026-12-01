import SwiftUI
import EasyControlCore

enum EasyTheme {
    static let windowBG = Color(red: 0.063, green: 0.068, blue: 0.082)
    static let chassisDark = Color(red: 0.110, green: 0.116, blue: 0.132)
    static let chassisInset = Color(red: 0.082, green: 0.088, blue: 0.102)
    static let silverStripTop = Color(red: 0.78, green: 0.80, blue: 0.83)
    static let silverStripBottom = Color(red: 0.63, green: 0.66, blue: 0.70)
    static let panelBG = Color(red: 0.095, green: 0.104, blue: 0.128)
    static let cardBG = Color(red: 0.128, green: 0.140, blue: 0.172)
    static let border = Color.white.opacity(0.10)

    static let ledRed = Color(red: 1.0, green: 0.24, blue: 0.26)
    static let accentCyan = Color(red: 0.16, green: 0.82, blue: 0.95)
    static let accentAmber = Color(red: 0.98, green: 0.67, blue: 0.14)
    static let accentEmerald = Color(red: 0.12, green: 0.82, blue: 0.54)
    static let accentViolet = Color(red: 0.72, green: 0.54, blue: 0.98)
}

struct PillBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.16), in: Capsule())
            .overlay(Capsule().strokeBorder(color.opacity(0.38), lineWidth: 0.8))
    }
}

struct HardwareRotaryKnobView: View {
    let normalizedValue: Double
    let isEnabled: Bool
    let isSelected: Bool
    let badgeText: String
    let subBadgeText: String

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(white: 0.24), Color(white: 0.10)],
                            center: .topLeading,
                            startRadius: 2,
                            endRadius: 26
                        )
                    )
                    .frame(width: 42, height: 42)
                    .shadow(color: .black.opacity(0.55), radius: 3, y: 2)

                // Value arc
                Circle()
                    .trim(from: 0.15, to: 0.85)
                    .stroke(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(90))
                    .frame(width: 48, height: 48)

                if isEnabled {
                    Circle()
                        .trim(from: 0.15, to: 0.15 + 0.70 * min(1.0, max(0.0, normalizedValue)))
                        .stroke(
                            isSelected ? EasyTheme.accentCyan : EasyTheme.accentAmber,
                            style: StrokeStyle(lineWidth: 3, lineCap: .round)
                        )
                        .rotationEffect(.degrees(90))
                        .frame(width: 48, height: 48)
                }

                // Pointer line
                let angle = 144.0 + 252.0 * min(1.0, max(0.0, normalizedValue))
                Capsule()
                    .fill(isEnabled ? Color.white : Color.white.opacity(0.28))
                    .frame(width: 2.2, height: 11)
                    .offset(y: -10)
                    .rotationEffect(.degrees(angle + 90))
            }

            Text(badgeText)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(isEnabled ? (isSelected ? EasyTheme.accentCyan : .white) : .secondary)
                .lineLimit(1)

            Text(subBadgeText)
                .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isSelected ? EasyTheme.accentCyan.opacity(0.14) : Color.white.opacity(0.02))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(isSelected ? EasyTheme.accentCyan : Color.clear, lineWidth: 1.5)
        )
        .opacity(isEnabled ? 1.0 : 0.48)
    }
}

struct HardwareVerticalFaderView: View {
    let normalizedValue: Double
    let isEnabled: Bool
    let isSelected: Bool
    let stripNumber: Int
    let badgeText: String
    let subBadgeText: String

    var body: some View {
        VStack(spacing: 5) {
            GeometryReader { geo in
                let trackHeight = geo.size.height
                let capHeight: CGFloat = 18
                let usable = max(1, trackHeight - capHeight)
                let clamped = min(1.0, max(0.0, normalizedValue))
                let yOffset = usable * (1.0 - clamped)

                ZStack(alignment: .top) {
                    // Tick marks on left
                    HStack(spacing: 5) {
                        VStack(spacing: 0) {
                            ForEach(0..<9, id: \.self) { tick in
                                Rectangle()
                                    .fill(Color.white.opacity(tick == 4 ? 0.55 : 0.22))
                                    .frame(width: tick == 4 ? 9 : 6, height: 1)
                                if tick < 8 { Spacer(minLength: 0) }
                            }
                        }
                        .padding(.vertical, 6)

                        // Center fader slot
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 2.5)
                                .fill(Color.black.opacity(0.85))
                                .frame(width: 7)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 2.5)
                                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6)
                                )

                            if isEnabled {
                                RoundedRectangle(cornerRadius: 2)
                                    .fill((isSelected ? EasyTheme.accentCyan : EasyTheme.accentEmerald).opacity(0.65))
                                    .frame(width: 5, height: max(2, trackHeight * clamped))
                            }
                        }

                        // Strip number label at bottom-right like hardware silkscreen
                        VStack {
                            Spacer()
                            Text("\(stripNumber)")
                                .font(.system(size: 9.5, weight: .heavy, design: .rounded))
                                .foregroundStyle(Color.white.opacity(0.55))
                                .padding(.bottom, 2)
                        }
                        .frame(width: 11)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    // Fader cap
                    ZStack {
                        RoundedRectangle(cornerRadius: 3.5)
                            .fill(
                                LinearGradient(
                                    colors: [Color(white: 0.34), Color(white: 0.15), Color(white: 0.26)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(width: 28, height: capHeight)
                            .shadow(color: .black.opacity(0.65), radius: 2, y: 1.5)
                            .overlay(
                                RoundedRectangle(cornerRadius: 3.5)
                                    .strokeBorder(isSelected ? EasyTheme.accentCyan : Color.white.opacity(0.25), lineWidth: 0.9)
                            )

                        Rectangle()
                            .fill(isSelected ? EasyTheme.accentCyan : Color.white.opacity(0.85))
                            .frame(width: 20, height: 1.8)
                    }
                    .offset(y: yOffset)
                }
            }
            .frame(height: 122)

            Text(badgeText)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(isEnabled ? (isSelected ? EasyTheme.accentCyan : .white) : .secondary)
                .lineLimit(1)

            Text(subBadgeText)
                .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isSelected ? EasyTheme.accentCyan.opacity(0.14) : Color.white.opacity(0.02))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(isSelected ? EasyTheme.accentCyan : Color.clear, lineWidth: 1.5)
        )
        .opacity(isEnabled ? 1.0 : 0.48)
    }
}

struct HardwareLitButtonView: View {
    let isLit: Bool
    let isAssigned: Bool
    let isSelected: Bool
    let primaryText: String
    let secondaryText: String

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                RoundedRectangle(cornerRadius: 4)
                    .fill(
                        isLit
                        ? LinearGradient(
                            colors: [Color(red: 1.0, green: 0.48, blue: 0.45), EasyTheme.ledRed],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        : LinearGradient(
                            colors: [Color(red: 0.46, green: 0.50, blue: 0.55), Color(red: 0.34, green: 0.38, blue: 0.43)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(height: 22)
                    .shadow(color: isLit ? EasyTheme.ledRed.opacity(0.7) : .black.opacity(0.45), radius: isLit ? 6 : 2, y: 1)
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .strokeBorder(isSelected ? EasyTheme.accentCyan : Color.black.opacity(0.55), lineWidth: isSelected ? 1.6 : 0.9)
                    )

                if isLit {
                    Circle()
                        .fill(Color.white.opacity(0.65))
                        .frame(width: 6, height: 6)
                        .blur(radius: 1.5)
                }
            }

            Text(primaryText)
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundStyle(isAssigned ? (isSelected ? EasyTheme.accentCyan : .white) : .secondary)
                .lineLimit(1)

            Text(secondaryText)
                .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(4)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(isSelected ? EasyTheme.accentCyan.opacity(0.14) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(isSelected ? EasyTheme.accentCyan : Color.clear, lineWidth: 1.4)
        )
        .opacity(isAssigned ? 1.0 : 0.5)
    }
}
