import SwiftUI
import EasyControlCore

// MARK: - Right-Side Parameter Inspector

struct ControlInspectorPanelView: View {
    @Bindable var vm: EditorViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Header
                VStack(alignment: .leading, spacing: 4) {
                    Text("PARAMETER INSPECTOR")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(EasyTheme.accentCyan)

                    Text(vm.selectedControl.title)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)

                    Text("Scene \(vm.selectedSceneIndex + 1) of 4 · Click any control on the surface to edit")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Divider()

                switch vm.selectedControl {
                case .sceneCommon:
                    SceneCommonInspectorSection(vm: vm)
                case .groupChannel(let idx):
                    GroupChannelInspectorSection(vm: vm, stripIndex: idx)
                case .knob(let idx):
                    ContinuousControlInspectorSection(vm: vm, stripIndex: idx, isKnob: true)
                case .slider(let idx):
                    ContinuousControlInspectorSection(vm: vm, stripIndex: idx, isKnob: false)
                case .channelButton(let idx):
                    ChannelButtonInspectorSection(vm: vm, stripIndex: idx)
                case .modButton(let idx):
                    ModButtonInspectorSection(vm: vm, modIndex: idx)
                case .transportCommon:
                    TransportCommonInspectorSection(vm: vm)
                case .transportButton(let kind):
                    TransportButtonInspectorSection(vm: vm, kind: kind)
                }

                Divider()

                // Quick Bulk Tools Card
                VStack(alignment: .leading, spacing: 8) {
                    Text("SCENE QUICK-ASSIGN TOOLS")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        Button("Knobs → CC 14–22") {
                            vm.sequentialFillKnobs(startingAt: 14)
                        }
                        .controlSize(.small)

                        Button("Sliders → CC 3–11") {
                            vm.sequentialFillSliders(startingAt: 3)
                        }
                        .controlSize(.small)
                    }

                    HStack(spacing: 6) {
                        Button("Buttons → CC 23–31") {
                            vm.sequentialFillButtons(startingAt: 23)
                        }
                        .controlSize(.small)

                        Button("All Strips → Global Ch") {
                            vm.applyChannelToAllStrips(16)
                        }
                        .controlSize(.small)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(EasyTheme.cardBG, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(EasyTheme.border, lineWidth: 1))
            }
            .padding(14)
        }
        .background(EasyTheme.panelBG)
    }
}

private struct SceneCommonInspectorSection: View {
    @Bindable var vm: EditorViewModel

    var body: some View {
        let sIdx = vm.selectedSceneIndex
        VStack(alignment: .leading, spacing: 12) {
            LabeledContent("Scene Name (12 ASCII):") {
                TextField("SCENE", text: Binding(
                    get: { vm.scenes[sIdx].sceneName },
                    set: { vm.scenes[sIdx].sceneName = String($0.prefix(12)) }
                ))
                .textFieldStyle(.roundedBorder)
                .frame(width: 145)
            }

            LabeledContent("Global MIDI Channel:") {
                Picker("", selection: Binding(
                    get: { vm.scenes[sIdx].globalMIDIChannel },
                    set: { vm.scenes[sIdx].globalMIDIChannel = $0 }
                )) {
                    ForEach(0..<16, id: \.self) { ch in
                        Text("Channel \(ch + 1)").tag(UInt8(ch))
                    }
                }
                .labelsHidden()
                .frame(width: 145)
            }

            InspectorWirePreviewBox(
                text: "Controls set to 'Global' in Scene \(sIdx + 1) transmit on MIDI Channel \(Int(vm.scenes[sIdx].globalMIDIChannel) + 1)."
            )
        }
    }
}

private struct GroupChannelInspectorSection: View {
    @Bindable var vm: EditorViewModel
    let stripIndex: Int

    var body: some View {
        let sIdx = vm.selectedSceneIndex
        let chVal = vm.scenes[sIdx].strips[stripIndex].groupMIDIChannel
        let resolved = vm.scenes[sIdx].effectiveMIDIChannelOneBased(for: chVal)

        VStack(alignment: .leading, spacing: 12) {
            LabeledContent("Strip \(stripIndex + 1) MIDI Channel:") {
                ChannelWithGlobalPicker(selection: Binding(
                    get: { vm.scenes[sIdx].strips[stripIndex].groupMIDIChannel },
                    set: { vm.scenes[sIdx].strips[stripIndex].groupMIDIChannel = $0 }
                ))
            }

            Button("Apply '\(MIDINoteFormatter.channelLabel(for: chVal, allowGlobal: true))' to All 9 Strips") {
                vm.applyChannelToAllStrips(chVal)
            }
            .controlSize(.small)

            InspectorWirePreviewBox(
                text: "Knob \(stripIndex + 1), Slider \(stripIndex + 1), and Button \(stripIndex + 1) transmit on MIDI Channel \(resolved)."
            )
        }
    }
}

private struct ContinuousControlInspectorSection: View {
    @Bindable var vm: EditorViewModel
    let stripIndex: Int
    let isKnob: Bool

    var body: some View {
        let sIdx = vm.selectedSceneIndex
        let binding: Binding<ContinuousControlConfig> = Binding(
            get: { isKnob ? vm.scenes[sIdx].strips[stripIndex].knob : vm.scenes[sIdx].strips[stripIndex].slider },
            set: { newVal in
                if isKnob {
                    vm.scenes[sIdx].strips[stripIndex].knob = newVal
                } else {
                    vm.scenes[sIdx].strips[stripIndex].slider = newVal
                }
            }
        )
        let cfg = binding.wrappedValue
        let effectiveCh = vm.scenes[sIdx].effectiveMIDIChannelOneBased(
            for: vm.scenes[sIdx].strips[stripIndex].groupMIDIChannel
        )

        VStack(alignment: .leading, spacing: 12) {
            Toggle("Enable \(isKnob ? "Knob" : "Slider") \(stripIndex + 1)", isOn: binding.isEnabled)
                .font(.system(size: 12.5, weight: .semibold))

            LabeledContent("Strip MIDI Channel:") {
                ChannelWithGlobalPicker(selection: Binding(
                    get: { vm.scenes[sIdx].strips[stripIndex].groupMIDIChannel },
                    set: { vm.scenes[sIdx].strips[stripIndex].groupMIDIChannel = $0 }
                ))
            }

            Group {
                Number0To127ControlRow(title: "CC Number:", value: binding.ccNumber)
                Number0To127ControlRow(title: "Min (Left / Bottom):", value: binding.minValue)
                Number0To127ControlRow(title: "Max (Right / Top):", value: binding.maxValue)
            }
            .disabled(!cfg.isEnabled)

            HStack(spacing: 8) {
                Button("Full 0→127") {
                    binding.wrappedValue.minValue = 0
                    binding.wrappedValue.maxValue = 127
                }
                .controlSize(.small)
                .disabled(!cfg.isEnabled)

                Button("Invert Swap") {
                    let oldMin = binding.wrappedValue.minValue
                    binding.wrappedValue.minValue = binding.wrappedValue.maxValue
                    binding.wrappedValue.maxValue = oldMin
                }
                .controlSize(.small)
                .disabled(!cfg.isEnabled)

                Button("Sequential 1→9 from CC \(cfg.ccNumber)") {
                    if isKnob {
                        vm.sequentialFillKnobs(startingAt: cfg.ccNumber)
                    } else {
                        vm.sequentialFillSliders(startingAt: cfg.ccNumber)
                    }
                }
                .controlSize(.small)
                .disabled(!cfg.isEnabled)
            }

            let statusByte = 0xB0 | UInt8(effectiveCh - 1)
            InspectorWirePreviewBox(
                text: cfg.isEnabled
                    ? String(format: "Wire Output: %02X %02X [%02X..%02X]  (Ch %d, CC %d)", statusByte, cfg.ccNumber, cfg.minValue, cfg.maxValue, effectiveCh, cfg.ccNumber)
                    : "Control disabled — sends no MIDI traffic."
            )
        }
    }
}

private struct ChannelButtonInspectorSection: View {
    @Bindable var vm: EditorViewModel
    let stripIndex: Int

    var body: some View {
        let sIdx = vm.selectedSceneIndex
        let binding = Binding<ChannelButtonConfig>(
            get: { vm.scenes[sIdx].strips[stripIndex].button },
            set: { vm.scenes[sIdx].strips[stripIndex].button = $0 }
        )
        let btn = binding.wrappedValue
        let effectiveCh = vm.scenes[sIdx].effectiveMIDIChannelOneBased(
            for: vm.scenes[sIdx].strips[stripIndex].groupMIDIChannel
        )

        VStack(alignment: .leading, spacing: 12) {
            LabeledContent("Assign Mode:") {
                Picker("", selection: binding.assignType) {
                    ForEach(ButtonAssignType.allCases) { t in
                        Text(t.title).tag(t)
                    }
                }
                .labelsHidden()
                .frame(width: 175)
            }

            LabeledContent("Strip MIDI Channel:") {
                ChannelWithGlobalPicker(selection: Binding(
                    get: { vm.scenes[sIdx].strips[stripIndex].groupMIDIChannel },
                    set: { vm.scenes[sIdx].strips[stripIndex].groupMIDIChannel = $0 }
                ))
            }

            if btn.assignType != .noAssign {
                LabeledContent("Switch Behavior:") {
                    Picker("", selection: binding.behavior) {
                        ForEach(ButtonBehavior.allCases) { b in
                            Text(b.title).tag(b)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 175)
                }

                if btn.assignType == .note {
                    NoteNumberPickerRow(title: "MIDI Note:", value: binding.ccOrNoteNumber)
                } else {
                    Number0To127ControlRow(title: "CC Number:", value: binding.ccOrNoteNumber)
                    Number0To127ControlRow(title: "On Value (Press):", value: binding.onValue)
                    Number0To127ControlRow(title: "Off Value (Release):", value: binding.offValue)
                }
            }

            InspectorWirePreviewBox(text: buttonPreviewText(btn: btn, ch: effectiveCh))
        }
    }

    private func buttonPreviewText(btn: ChannelButtonConfig, ch: Int) -> String {
        switch btn.assignType {
        case .noAssign:
            return "Unassigned — button sends no MIDI messages."
        case .controlChange:
            let st = 0xB0 | UInt8(ch - 1)
            return String(format: "Wire Output: %02X %02X %02X (On) / %02X (Off) · Ch %d · %@", st, btn.ccOrNoteNumber, btn.onValue, btn.offValue, ch, btn.behavior.title)
        case .note:
            let st = 0x90 | UInt8(ch - 1)
            return String(format: "Wire Output: %02X %02X 7F/00 (%@) · Ch %d · %@", st, btn.ccOrNoteNumber, MIDINoteFormatter.label(for: btn.ccOrNoteNumber), ch, btn.behavior.title)
        }
    }
}

private struct ModButtonInspectorSection: View {
    @Bindable var vm: EditorViewModel
    let modIndex: Int

    var body: some View {
        let sIdx = vm.selectedSceneIndex
        let binding = Binding<ModButtonConfig>(
            get: { vm.scenes[sIdx].modButtons[modIndex] },
            set: { vm.scenes[sIdx].modButtons[modIndex] = $0 }
        )
        let mod = binding.wrappedValue
        let globalCh1 = Int(vm.scenes[sIdx].globalMIDIChannel) + 1

        VStack(alignment: .leading, spacing: 12) {
            LabeledContent("Assign Mode:") {
                Picker("", selection: binding.assignType) {
                    ForEach(ButtonAssignType.allCases) { t in
                        Text(t.title).tag(t)
                    }
                }
                .labelsHidden()
                .frame(width: 175)
            }

            if mod.assignType != .noAssign {
                LabeledContent("Switch Behavior:") {
                    Picker("", selection: binding.behavior) {
                        ForEach(ButtonBehavior.allCases) { b in
                            Text(b.title).tag(b)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 175)
                }

                if mod.assignType == .note {
                    NoteNumberPickerRow(title: "MIDI Note:", value: binding.ccOrNoteNumber)
                } else {
                    Number0To127ControlRow(title: "CC Number:", value: binding.ccOrNoteNumber)
                    Number0To127ControlRow(title: "On Value:", value: binding.onValue)
                    Number0To127ControlRow(title: "Off Value:", value: binding.offValue)
                }
            }

            InspectorWirePreviewBox(
                text: "Mod Buttons follow the Scene Global Channel (currently Ch \(globalCh1))."
            )
        }
    }
}

private struct TransportCommonInspectorSection: View {
    @Bindable var vm: EditorViewModel

    var body: some View {
        let sIdx = vm.selectedSceneIndex
        let resolved = vm.scenes[sIdx].effectiveMIDIChannelOneBased(for: vm.scenes[sIdx].transportMIDIChannel)

        VStack(alignment: .leading, spacing: 12) {
            LabeledContent("Transport MIDI Channel:") {
                ChannelWithGlobalPicker(selection: Binding(
                    get: { vm.scenes[sIdx].transportMIDIChannel },
                    set: { vm.scenes[sIdx].transportMIDIChannel = $0 }
                ))
            }

            InspectorWirePreviewBox(
                text: "All 6 transport buttons (LOOP, REW, FF, STOP, PLAY, REC) transmit on Ch \(resolved) when configured in Control Change mode."
            )
        }
    }
}

private struct TransportButtonInspectorSection: View {
    @Bindable var vm: EditorViewModel
    let kind: TransportButtonKind

    var body: some View {
        let sIdx = vm.selectedSceneIndex
        let binding = Binding<TransportButtonConfig>(
            get: { vm.scenes[sIdx].transportConfig(for: kind) },
            set: { vm.scenes[sIdx].setTransportConfig($0, for: kind) }
        )
        let cfg = binding.wrappedValue
        let effectiveCh = vm.scenes[sIdx].effectiveMIDIChannelOneBased(for: vm.scenes[sIdx].transportMIDIChannel)

        VStack(alignment: .leading, spacing: 12) {
            LabeledContent("Transport Mode:") {
                Picker("", selection: binding.assignType) {
                    ForEach(TransportAssignType.allCases) { t in
                        Text(t.title).tag(t)
                    }
                }
                .labelsHidden()
                .frame(width: 195)
            }

            LabeledContent("Transport Channel:") {
                ChannelWithGlobalPicker(selection: Binding(
                    get: { vm.scenes[sIdx].transportMIDIChannel },
                    set: { vm.scenes[sIdx].transportMIDIChannel = $0 }
                ))
            }

            if cfg.assignType == .controlChange {
                Number0To127ControlRow(title: "CC Number:", value: binding.ccNumber)

                LabeledContent("Switch Behavior:") {
                    Picker("", selection: binding.behavior) {
                        ForEach(ButtonBehavior.allCases) { b in
                            Text(b.title).tag(b)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 175)
                }
            } else if cfg.assignType == .mmc {
                LabeledContent("MMC Command:") {
                    Picker("", selection: binding.mmcCommand) {
                        ForEach(MMCCommandType.allCases) { cmd in
                            Text("\(cmd.title) (0x0\(String(format: "%X", cmd.wireSubID)))").tag(cmd)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 195)
                }

                Number0To127ControlRow(title: "MMC Device ID (127=All):", value: binding.mmcDeviceID)
            }

            InspectorWirePreviewBox(text: transportPreview(cfg: cfg, ch: effectiveCh))
        }
    }

    private func transportPreview(cfg: TransportButtonConfig, ch: Int) -> String {
        switch cfg.assignType {
        case .noAssign:
            return "Unassigned — transport button sends no MIDI messages."
        case .controlChange:
            let st = 0xB0 | UInt8(ch - 1)
            return String(format: "Wire Output: %02X %02X 7F/00 · Ch %d · %@", st, cfg.ccNumber, ch, cfg.behavior.title)
        case .mmc:
            return String(format: "SysEx MMC Frame: F0 7F %02X 06 %02X F7  (%@)", cfg.mmcDeviceID, cfg.mmcCommand.wireSubID, cfg.mmcCommand.title)
        }
    }
}

// MARK: - Reusable Form Widgets

private struct ChannelWithGlobalPicker: View {
    @Binding var selection: UInt8

    var body: some View {
        Picker("", selection: $selection) {
            Text("Global (Scene Ch)").tag(UInt8(16))
            Divider()
            ForEach(0..<16, id: \.self) { ch in
                Text("Channel \(ch + 1)").tag(UInt8(ch))
            }
        }
        .labelsHidden()
        .frame(width: 155)
    }
}

private struct Number0To127ControlRow: View {
    let title: String
    @Binding var value: UInt8

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 12))
                Spacer()
                Stepper(value: Binding(
                    get: { Int(value) },
                    set: { value = UInt8(max(0, min(127, $0))) }
                ), in: 0...127) {
                    Text("\(value)")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .frame(width: 36, alignment: .trailing)
                }
            }
            Slider(
                value: Binding(
                    get: { Double(value) },
                    set: { value = UInt8(max(0, min(127, Int($0.rounded())))) }
                ),
                in: 0...127,
                step: 1
            )
            .controlSize(.small)
        }
    }
}

private struct NoteNumberPickerRow: View {
    let title: String
    @Binding var value: UInt8

    var body: some View {
        LabeledContent(title) {
            Picker("", selection: $value) {
                ForEach(0..<128, id: \.self) { n in
                    Text(MIDINoteFormatter.label(for: UInt8(n))).tag(UInt8(n))
                }
            }
            .labelsHidden()
            .frame(width: 155)
        }
    }
}

private struct InspectorWirePreviewBox: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "waveform.path.ecg")
                .foregroundStyle(EasyTheme.accentEmerald)
                .font(.system(size: 12))
            Text(text)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.88))
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(EasyTheme.accentEmerald.opacity(0.32), lineWidth: 1))
    }
}

// MARK: - Bottom Live MIDI Monitor & Status Bar

struct BottomLiveMonitorBarView: View {
    @Bindable var vm: EditorViewModel

    var body: some View {
        HStack(spacing: 12) {
            // Status indicator
            HStack(spacing: 6) {
                Image(systemName: vm.statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(vm.statusIsError ? EasyTheme.ledRed : EasyTheme.accentEmerald)
                    .font(.system(size: 12))
                Text(vm.statusMessage)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(vm.statusIsError ? EasyTheme.ledRed : .white.opacity(0.9))
                    .lineLimit(1)
            }

            Spacer()

            // Latest Live Incoming MIDI Packet
            if let latest = vm.recentEvents.first {
                HStack(spacing: 7) {
                    PillBadge(text: latest.hexString, color: EasyTheme.accentAmber)
                    Text(latest.summary)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Move any knob, slider, or button on hardware to test live")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Divider()
                .frame(height: 16)

            Toggle("Auto-Select Moved Control", isOn: $vm.autoFollowHardwareTouch)
                .toggleStyle(.checkbox)
                .font(.system(size: 11, weight: .medium))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(EasyTheme.panelBG)
    }
}

// MARK: - Reverse-Engineered Protocol Reference Sheet

struct ProtocolReferenceSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("WORLDE EasyControl.9 — Deconstructed Protocol & Apple Silicon Fix")
                        .font(.system(size: 16, weight: .bold))
                    Text("Reverse-engineered from EASY CONTROL EDIT.app (2020 x86_64 binary)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    GroupBox("Why the 2020 App Failed on Apple Silicon & Modern macOS") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("1. **Exclusive Raw USB Claim Conflict**: The 2020 x86_64 app did not link CoreMIDI. Instead, `InterfaceAction` searched IOKit for USB interface #1 (standard USB-MIDI Streaming) and called `IOUSBInterfaceInterface::USBInterfaceOpen` for raw bulk pipe I/O. Because macOS's built-in `MIDIServer` automatically claims exclusive ownership of class-compliant USB-MIDI interfaces, `USBInterfaceOpen` fails with `kIOReturnExclusiveAccess` ('Could not connect to midi device').")
                            Text("2. **Hidden MIDI Framing Discovery**: Every 4-byte USB bulk packet sent by the 2020 app begins with `0x09` (USB-MIDI Cable 0, CIN `0x9` Note-On). On the wire, the entire proprietary WORLDE EEPROM protocol is standard 3-byte MIDI Note-On messages (`9B xx yy` and `90 hi lo`), allowing native Apple Silicon (`arm64`) communication cleanly through `CoreMIDI` without driver conflicts!")
                            Text("3. **2020 App Bug Fixed**: In the 2020 binary, `GetSceneFromDevice` wrote Channel Button 1–9 Toggle/Momentary bytes (`0x92..0x9A`) into `KeyBehavior` while `sceneToBytes:` and the UI read `PadBehavior`, wiping button Toggle modes on every hardware read. This app fixes that mapping.")
                        }
                        .font(.system(size: 12))
                        .padding(6)
                    }

                    GroupBox("Hardware Wire Protocol (CoreMIDI Note-On Framing)") {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("• **Handshake**: Send `9B 01 02`, `9B 7E 7D` → Controller replies `9B 01 02` (ACK), `9B 01 32` (EasyControl.9 Model ID).")
                            Text("• **Read 4 Scenes**: Send `9B 01 04` (Start Read, drain 2-packet ACK burst) → Loop 1,012× (`4 × 253` bytes): send `9B 01 06`, unpack byte `((pkt[1] & 0x0F) << 4) | (pkt[2] & 0x0F)` → Send `9B 01 05` (End Read). Parse 4 scenes × `222` (`0xDE`) bytes = `888` bytes.")
                            Text("• **Write 4 Scenes**: Send `9B 01 03` (Start Write), `9B 00 02` (2 pages × 512B, `0xFF`-padded = 1,024B), wait ACK → For each 512-byte page: stream `90 <(byte >> 4) & 0x0F> <byte & 0x0F>` at 4ms intervals, wait 1.0s + EEPROM page-commit ACK + 1.0s.")
                        }
                        .font(.system(size: 11.5, design: .monospaced))
                        .padding(6)
                    }

                    GroupBox("222-Byte (0xDE) Per-Scene EEPROM Memory Map") {
                        Text("""
                        0x00       Global MIDI Channel (0..15 = Ch 1..16)
                        0x01..0x0C Scene Name (12-byte ASCII, NUL-padded)
                        0x0D..0x16 Mod Buttons 1..2 (2 × 5B: AssignType, Behavior, CC/Note, On, Off)
                        0x17..0x29 Reserved struct padding (19B)
                        0x2A..0x32 Strip 1..9 Group MIDI Channel (0..15 = Ch 1..16, 16 = Global)
                        0x34..0x57 Knobs 1..9 SoA (9B Enable, 9B CC, 9B Max, 9B Min)
                        0x58..0x7F Sliders 1..9 + Slot 10 SoA (10B Enable, 10B CC, 10B Max, 10B Min)
                        0x80..0xBE Buttons 1..9 SoA (9B Assign, 9B CC/Note, 9B Behavior, 9B On, 9B Off, 18B Range)
                        0xBF       Transport MIDI Channel (0..15 = Ch 1..16, 16 = Global)
                        0xC0..0xDD Transport [REW, PLAY, FF, LOOP, STOP, REC] (6 × 5B: Mode, CC, Behavior, DevID, MMC)
                        """)
                        .font(.system(size: 11, design: .monospaced))
                        .padding(6)
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 680, height: 520)
    }
}
