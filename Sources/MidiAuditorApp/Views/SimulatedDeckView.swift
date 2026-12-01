import SwiftUI
import MidiAuditorCore

struct SimulatedDeckView: View {
    @Bindable var vm: AppViewModel

    private let padNotes: [UInt8] = [36, 37, 38, 39, 40, 41, 42, 43]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Simulated Quirky Hardware Deck", systemImage: "pianokeys.inverse")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(StudioTheme.cyan)

                StudioBadge(text: "Interactive Loopback Lab", color: StudioTheme.violet)

                Text("Test hidden SysEx buttons, relative encoders, 14-bit faders & RGB pad LED return — or plug in any USB MIDI controller!")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer()

                Button {
                    vm.simBurstWornPotentiometer()
                } label: {
                    Label("Simulate Dirty Pot (CC 74)", systemImage: "waveform.badge.exclamationmark")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Emits noisy ±1 wiper jitter & incomplete 4..121 travel to demonstrate Hardware Health Doctor & Auto-Calibration")

                Button {
                    withAnimation(.snappy) {
                        vm.showSimulatedDeck = false
                    }
                } label: {
                    Image(systemName: "chevron.down.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Collapse Simulated Hardware Deck")
            }

            HStack(spacing: 16) {
                // 1. 8 RGB Velocity Pads
                VStack(alignment: .leading, spacing: 6) {
                    Text("8 RGB PADS (CH 1 NOTES 36–43 • LED RETURN READY)")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 7) {
                        ForEach(padNotes, id: \.self) { note in
                            SimPadButton(
                                note: note,
                                ledState: vm.simPadLEDStates[note],
                                onPress: { vel in vm.simPressPad(note: note, velocity: vel) },
                                onRelease: { vm.simReleasePad(note: note) }
                            )
                        }
                    }
                }

                Divider().frame(height: 64)

                // 2. Hidden SysEx Shift & Touch Sensors
                VStack(alignment: .leading, spacing: 6) {
                    Text("HIDDEN SYSEX CONTROLS")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(StudioTheme.violet)

                    HStack(spacing: 8) {
                        MomentaryHoldButton(
                            title: "SHIFT (SysEx)",
                            subtitle: "F0 00 20 29…",
                            accent: StudioTheme.violet,
                            onChanged: { pressed in vm.simSetShiftSysEx(pressed: pressed) }
                        )

                        MomentaryHoldButton(
                            title: "CAP TOUCH",
                            subtitle: "Knob Sensor",
                            accent: StudioTheme.indigo,
                            onChanged: { touched in vm.simTouchCapacitiveEncoder(touched: touched) }
                        )

                        Button {
                            vm.simTriggerOneShotSysExScene()
                        } label: {
                            VStack(spacing: 3) {
                                Text("SCENE")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(StudioTheme.coral)
                                Text("1-Shot SysEx")
                                    .font(.system(size: 8.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 9)
                            .frame(height: 50)
                            .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 7))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7)
                                    .strokeBorder(StudioTheme.coral.opacity(0.55), lineWidth: 1.2)
                            )
                        }
                        .buttonStyle(.plain)
                        .help("Sends a stateless 1-shot SysEx command (F0 47…F7) ONLY on press with no release frame")
                    }
                }

                Divider().frame(height: 64)

                // 3. Relative 2's Complement Rotary Encoder + LED Ring
                VStack(alignment: .leading, spacing: 6) {
                    Text("REL ENCODER (CC 16 2's COMP)")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(StudioTheme.indigo)

                    HStack(spacing: 8) {
                        RotaryKnobWidget(
                            normalized: Double(vm.simEncoderRingValue) / 127.0,
                            accent: StudioTheme.indigo,
                            size: 44
                        )

                        VStack(spacing: 4) {
                            HStack(spacing: 4) {
                                Button("⟲ -4") { vm.simStepRelativeEncoder(clockwiseSteps: -4) }
                                Button("⟲ -1") { vm.simStepRelativeEncoder(clockwiseSteps: -1) }
                                Button("+1 ⟳") { vm.simStepRelativeEncoder(clockwiseSteps: 1) }
                                Button("+4 ⟳") { vm.simStepRelativeEncoder(clockwiseSteps: 4) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)

                            Text("LED Ring Return: \(vm.simEncoderRingValue)")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Divider().frame(height: 64)

                // 4. 14-Bit High-Res Fader & NRPN Knob
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("14-BIT CC 19/51")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(StudioTheme.emerald)
                        Spacer()
                        Text("\(Int((vm.simHighResFaderPosition * 16383).rounded()))")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(StudioTheme.emerald)
                    }
                    Slider(
                        value: Binding(
                            get: { vm.simHighResFaderPosition },
                            set: { vm.simMove14BitFader($0) }
                        ),
                        in: 0...1
                    )
                    .tint(StudioTheme.emerald)

                    HStack {
                        Text("NRPN 01:24 CUTOFF")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(StudioTheme.amber)
                        Spacer()
                        Text("\(Int((vm.simNRPNFilterCutoff * 16383).rounded()))")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(StudioTheme.amber)
                    }
                    Slider(
                        value: Binding(
                            get: { vm.simNRPNFilterCutoff },
                            set: { vm.simMoveNRPNKnob($0) }
                        ),
                        in: 0...1
                    )
                    .tint(StudioTheme.amber)
                }
                .frame(minWidth: 185)
            }
        }
        .padding(12)
        .background(StudioTheme.panel)
        .overlay(alignment: .top) {
            Rectangle().fill(StudioTheme.border).frame(height: 1)
        }
    }
}

private struct SimPadButton: View {
    let note: UInt8
    let ledState: (velocity: UInt8, channel: UInt8)?
    let onPress: (UInt8) -> Void
    let onRelease: () -> Void

    @State private var isPressed = false

    private var padColor: Color {
        guard let led = ledState, led.velocity > 0 else {
            return isPressed ? StudioTheme.cyan : StudioTheme.card
        }
        return Self.velocityRGBPalette(led.velocity)
    }

    private var modeLabel: String? {
        guard let led = ledState else { return nil }
        if led.channel == 2 { return "PULSE" }
        if led.channel >= 3 { return "CH\(led.channel)" }
        return "V:\(led.velocity)"
    }

    var body: some View {
        VStack(spacing: 2) {
            Text(MIDINomenclature.noteName(note))
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
            Text("#\(note)")
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.white.opacity(0.7))
            if let badge = modeLabel {
                Text(badge)
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 3)
                    .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 3))
            }
        }
        .frame(width: 46, height: 50)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(padColor.opacity(ledState != nil || isPressed ? 0.85 : 1.0))
                .shadow(color: ledState != nil ? padColor.opacity(0.65) : .clear, radius: 7)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(ledState != nil ? Color.white.opacity(0.6) : StudioTheme.border, lineWidth: 1.2)
        )
        .scaleEffect(isPressed ? 0.94 : 1.0)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if !isPressed {
                        isPressed = true
                        // Velocity varies with vertical hit position on the pad!
                        let normY = min(1.0, max(0.25, value.location.y / 50.0))
                        let vel = UInt8(clamping: Int((normY * 127.0).rounded()))
                        onPress(vel)
                    }
                }
                .onEnded { _ in
                    isPressed = false
                    onRelease()
                }
        )
    }

    static func velocityRGBPalette(_ vel: UInt8) -> Color {
        switch vel {
        case 0: return StudioTheme.card
        case 1...4: return Color(white: 0.90)
        case 5...11: return Color(red: 0.96, green: 0.22, blue: 0.28)
        case 12...19: return Color(red: 0.98, green: 0.58, blue: 0.12)
        case 20...27: return Color(red: 0.95, green: 0.85, blue: 0.15)
        case 28...43: return Color(red: 0.12, green: 0.84, blue: 0.45)
        case 44...59: return Color(red: 0.12, green: 0.82, blue: 0.95)
        case 60...79: return Color(red: 0.24, green: 0.46, blue: 0.98)
        case 80...104: return Color(red: 0.68, green: 0.36, blue: 0.98)
        default: return Color(red: 0.96, green: 0.30, blue: 0.72)
        }
    }
}

private struct MomentaryHoldButton: View {
    let title: String
    let subtitle: String
    let accent: Color
    let onChanged: (Bool) -> Void

    @State private var held = false

    var body: some View {
        VStack(spacing: 3) {
            Text(title)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(held ? .black : accent)
            Text(subtitle)
                .font(.system(size: 8.5, design: .monospaced))
                .foregroundStyle(held ? .black.opacity(0.75) : .secondary)
        }
        .padding(.horizontal, 10)
        .frame(height: 50)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(held ? accent : StudioTheme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(accent.opacity(0.55), lineWidth: 1.2)
        )
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !held {
                        held = true
                        onChanged(true)
                    }
                }
                .onEnded { _ in
                    held = false
                    onChanged(false)
                }
        )
    }
}
