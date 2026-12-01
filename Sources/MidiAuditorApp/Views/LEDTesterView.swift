import SwiftUI
import MidiAuditorCore

struct LEDTesterView: View {
    @Bindable var vm: AppViewModel
    @State private var matrixPicksTargetNumber: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            ledHeaderBar

            HSplitView {
                paletteAndMatrixPane
                    .frame(minWidth: 470, idealWidth: 620)

                sweeperAndRawConsolePane
                    .frame(minWidth: 340, idealWidth: 410)
            }
        }
        .background(StudioTheme.background)
    }

    private var ledHeaderBar: some View {
        HStack(spacing: 10) {
            Label("Target Output:", systemImage: "cable.connector")
                .font(.system(size: 11.5, weight: .semibold))

            Picker("Destination", selection: $vm.selectedDestinationID) {
                ForEach(vm.destinations) { dest in
                    Text(dest.displayName).tag(dest.uniqueID)
                }
            }
            .labelsHidden()
            .frame(width: 250)
            .controlSize(.small)

            if let touched = vm.selectedControl {
                Button {
                    vm.ledChannel = touched.channel ?? 1
                    vm.ledTargetNumber = UInt8(clamping: touched.addressNumber ?? 36)
                    vm.ledMessageKind = (touched.primaryKind == .controlChange || touched.primaryKind == .cc14Bit) ? .controlChange : .noteOn
                } label: {
                    Label("Use '\(touched.customLabel)'", systemImage: "scope")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Load Channel & Note/CC number from the last touched or selected hardware control")
            }

            Spacer()

            Button(role: .destructive) {
                vm.sendAllLEDsOffPanic()
            } label: {
                Label("All LEDs Off (Panic)", systemImage: "lightbulb.slash.fill")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(StudioTheme.panel)
        .overlay(alignment: .bottom) {
            Rectangle().fill(StudioTheme.border).frame(height: 1)
        }
    }

    private var paletteAndMatrixPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Target Message Configuration Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        Picker("Signal", selection: $vm.ledMessageKind) {
                            Text("Note On / Off").tag(MIDIMessageKind.noteOn)
                            Text("Control Change (CC)").tag(MIDIMessageKind.controlChange)
                            Text("Poly Aftertouch").tag(MIDIMessageKind.polyAftertouch)
                        }
                        .frame(width: 210)
                        .controlSize(.small)

                        Stepper(
                            "\(vm.ledMessageKind == .controlChange ? "CC" : "Note") #\(vm.ledTargetNumber) (\(MIDINomenclature.noteName(vm.ledTargetNumber)))",
                            value: $vm.ledTargetNumber,
                            in: 0...127
                        )
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))

                        Spacer()

                        Button {
                            vm.sendLEDTestValue()
                        } label: {
                            Label("Send ON (\(vm.ledVelocityOrValue))", systemImage: "bolt.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(StudioTheme.amber)
                        .controlSize(.small)

                        Button {
                            vm.sendLEDTestValue(value: 0, forceNoteOff: vm.ledMessageKind != .controlChange)
                        } label: {
                            Text("Send OFF (0)")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    // 1-16 Channel Strip (Tests Solid vs Blink vs Pulse modes on Akai/Novation/etc.)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("MIDI CHANNEL (TIP: MANY CONTROLLERS USE CH 1=SOLID, CH 2=PULSE, CH 3+=BLINK/BRIGHTNESS)")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.secondary)

                        HStack(spacing: 4) {
                            ForEach(UInt8(1)...UInt8(16), id: \.self) { ch in
                                Button {
                                    vm.ledChannel = ch
                                    vm.sendLEDTestValue(channel: ch)
                                } label: {
                                    Text("\(ch)")
                                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 4)
                                        .background(
                                            vm.ledChannel == ch ? StudioTheme.cyan : StudioTheme.background,
                                            in: RoundedRectangle(cornerRadius: 5)
                                        )
                                        .foregroundStyle(vm.ledChannel == ch ? .black : .primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(12)
                .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(StudioTheme.border, lineWidth: 1))

                // Interactive 128-Cell Grid (Switchable between Velocity Color Palette 0..127 and Note/CC Target 0..127)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Picker("128-Grid Mode", selection: $matrixPicksTargetNumber) {
                            Text("Velocity / Color Palette (0–127)").tag(false)
                            Text("Note / CC Pad Finder (0–127)").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 360)
                        .controlSize(.small)

                        Spacer()

                        Text(matrixPicksTargetNumber
                             ? "Click any cell to fire Note/CC #0–127 at Vel \(vm.ledVelocityOrValue)"
                             : "Click any cell to send Velocity 0–127 to #\(vm.ledTargetNumber)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }

                    let columns = Array(repeating: GridItem(.flexible(minimum: 26), spacing: 4), count: 16)
                    LazyVGrid(columns: columns, spacing: 4) {
                        ForEach(0..<128, id: \.self) { idx in
                            let uIdx = UInt8(idx)
                            let isCurrent = matrixPicksTargetNumber
                                ? (vm.ledTargetNumber == uIdx)
                                : (vm.ledVelocityOrValue == uIdx)

                            Button {
                                if matrixPicksTargetNumber {
                                    vm.ledTargetNumber = uIdx
                                    vm.sendLEDTestValue(number: uIdx)
                                } else {
                                    vm.ledVelocityOrValue = uIdx
                                    vm.sendLEDTestValue(value: uIdx)
                                }
                            } label: {
                                VStack(spacing: 1) {
                                    Text("\(idx)")
                                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    if matrixPicksTargetNumber {
                                        Text(MIDINomenclature.noteName(uIdx))
                                            .font(.system(size: 7.5, design: .monospaced))
                                            .opacity(0.75)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: matrixPicksTargetNumber ? 30 : 25)
                                .background(
                                    cellColor(index: uIdx, isTargetMode: matrixPicksTargetNumber, isSelected: isCurrent),
                                    in: RoundedRectangle(cornerRadius: 4)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4)
                                        .strokeBorder(isCurrent ? Color.white : StudioTheme.border, lineWidth: isCurrent ? 1.6 : 0.6)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(12)
                .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(StudioTheme.border, lineWidth: 1))
            }
            .padding(12)
        }
    }

    private func cellColor(index: UInt8, isTargetMode: Bool, isSelected: Bool) -> Color {
        if isTargetMode {
            return isSelected ? StudioTheme.cyan.opacity(0.65) : StudioTheme.background
        }
        if index == 0 {
            return StudioTheme.background
        }
        let hue = Double(index) / 128.0
        return Color(hue: hue, saturation: 0.72, brightness: isSelected ? 0.95 : 0.55)
    }

    private var sweeperAndRawConsolePane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 1. Automated LED Range Sweeper
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Automated LED Sweeper", systemImage: "play.square.stack.fill")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(StudioTheme.amber)
                        Spacer()
                        if vm.isLEDSweeping {
                            StudioBadge(text: "SWEEPING #\(vm.currentSweepCursor)", color: StudioTheme.amber)
                        }
                    }

                    Picker("Sweep Mode", selection: $vm.ledSweepMode) {
                        ForEach(LEDSweepMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .controlSize(.small)

                    if vm.ledSweepMode != .channelModes {
                        HStack {
                            Stepper("Start: \(vm.ledSweepStart)", value: $vm.ledSweepStart, in: 0...127)
                            Spacer()
                            Stepper("End: \(vm.ledSweepEnd)", value: $vm.ledSweepEnd, in: 0...127)
                        }
                        .font(.system(size: 11, design: .monospaced))
                    }

                    HStack {
                        Text("Step Delay: \(vm.ledSweepIntervalMs) ms")
                            .font(.system(size: 11, design: .monospaced))
                        Slider(
                            value: Binding(
                                get: { Double(vm.ledSweepIntervalMs) },
                                set: { vm.ledSweepIntervalMs = Int($0) }
                            ),
                            in: 40...600,
                            step: 20
                        )
                    }

                    Toggle("Auto Note-Off Previous Note During Note Sweep", isOn: $vm.ledAutoNoteOffOnRelease)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11))

                    HStack(spacing: 8) {
                        Button {
                            vm.stepLEDSweep(delta: -1)
                        } label: {
                            Label("Step -1", systemImage: "backward.frame.fill")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        if vm.isLEDSweeping {
                            Button {
                                vm.stopLEDSweep()
                            } label: {
                                Label("Pause Sweep", systemImage: "pause.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(StudioTheme.coral)
                            .controlSize(.small)
                        } else {
                            Button {
                                vm.startLEDSweep()
                            } label: {
                                Label("Start Sweep", systemImage: "play.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(StudioTheme.amber)
                            .controlSize(.small)
                        }

                        Button {
                            vm.stepLEDSweep(delta: 1)
                        } label: {
                            Label("Step +1", systemImage: "forward.frame.fill")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(12)
                .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(StudioTheme.border, lineWidth: 1))

                // 2. Bookmark Discovered LED Color / State
                VStack(alignment: .leading, spacing: 8) {
                    Label("Tag Discovered LED State to Control Map", systemImage: "bookmark.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(StudioTheme.cyan)

                    Text("Currently active: Ch \(vm.ledChannel) • #\(vm.ledTargetNumber) • Velocity/Val \(vm.ledVelocityOrValue)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        TextField("e.g. Red Solid, Amber Blink…", text: $vm.bookmarkLabelDraft)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)

                        Button("Save Tag") {
                            vm.bookmarkCurrentLEDState()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(StudioTheme.cyan)
                        .controlSize(.small)
                    }
                }
                .padding(12)
                .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(StudioTheme.border, lineWidth: 1))

                // 3. Raw Hex & SysEx Transmitter
                VStack(alignment: .leading, spacing: 8) {
                    Label("Raw Hex / SysEx Transmitter", systemImage: "terminal.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(StudioTheme.violet)

                    Text("Send raw Note, CC, or proprietary RGB SysEx lighting frames directly to hardware.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)

                    TextEditor(text: $vm.customHexCommand)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(height: 68)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .background(StudioTheme.background, in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioTheme.border, lineWidth: 1))

                    HStack(spacing: 8) {
                        Button {
                            vm.appendRolandChecksumToCustomHex()
                        } label: {
                            Text("+ Roland Checksum")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Button {
                            vm.customHexCommand = "F0 7E 7F 06 01 F7"
                        } label: {
                            Text("Identity Ping")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Spacer()

                        Button {
                            vm.sendRawHex(vm.customHexCommand)
                        } label: {
                            Label("Transmit Hex", systemImage: "paperplane.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(StudioTheme.violet)
                        .controlSize(.small)
                    }
                }
                .padding(12)
                .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(StudioTheme.border, lineWidth: 1))
            }
            .padding(12)
        }
        .background(StudioTheme.panel.opacity(0.5))
    }
}
