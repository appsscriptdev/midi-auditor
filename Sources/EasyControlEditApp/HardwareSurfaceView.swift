import SwiftUI
import EasyControlCore

struct TopHardwareToolbarView: View {
    @Bindable var vm: EditorViewModel
    @State private var showPortPopover: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                // Brand & Device Connection Pill
                Button {
                    showPortPopover.toggle()
                } label: {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(vm.isControllerReady ? EasyTheme.accentEmerald : EasyTheme.ledRed)
                            .frame(width: 8.5, height: 8.5)
                            .shadow(color: (vm.isControllerReady ? EasyTheme.accentEmerald : EasyTheme.ledRed).opacity(0.75), radius: 4)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(vm.selectedSource?.name ?? "No MIDI Controller Selected")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.white)
                            HStack(spacing: 6) {
                                if let usb = vm.usbPresence {
                                    Text("USB \(usb.formattedVIDPID)")
                                } else {
                                    Text("Click to select MIDI ports")
                                }
                                if let hs = vm.lastHandshake {
                                    Text(String(format: "· Model 0x%02X", hs.modelID))
                                }
                            }
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                        }

                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(EasyTheme.cardBG, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(EasyTheme.border, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showPortPopover, arrowEdge: .bottom) {
                    PortPickerPopover(vm: vm)
                }

                Divider()
                    .frame(height: 26)

                // Scene 1..4 Selector
                HStack(spacing: 5) {
                    ForEach(0..<EasyControlConstants.sceneCount, id: \.self) { idx in
                        let isSelected = vm.selectedSceneIndex == idx
                        let isDirty = vm.sceneHasUnsyncedChanges(idx)
                        Button {
                            vm.selectedSceneIndex = idx
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(isSelected ? EasyTheme.ledRed : Color.white.opacity(0.18))
                                    .frame(width: 6, height: 6)
                                Text("Scene \(idx + 1)")
                                    .font(.system(size: 11.5, weight: isSelected ? .bold : .medium))
                                if isDirty {
                                    Circle()
                                        .fill(EasyTheme.accentAmber)
                                        .frame(width: 5, height: 5)
                                        .help("Modified since last hardware sync")
                                }
                            }
                            .foregroundStyle(isSelected ? .white : .secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 7)
                                    .fill(isSelected ? EasyTheme.cardBG : Color.white.opacity(0.03))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7)
                                    .strokeBorder(isSelected ? EasyTheme.accentCyan.opacity(0.65) : EasyTheme.border, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    Menu {
                        Button("Copy Current Scene") { vm.copyCurrentScene() }
                        Button("Paste into Current Scene") { vm.pasteToCurrentScene() }
                            .disabled(vm.clipboardScene == nil)
                        Button("Duplicate Current Scene to All 4 Banks") { vm.duplicateCurrentSceneToAllBanks() }
                        Divider()
                        Button("Reset Current Scene to Factory Defaults") { vm.resetCurrentSceneToFactory() }
                        Button("Reset All 4 Scenes to Factory Defaults") { vm.resetAllScenesToFactory() }
                    } label: {
                        Label("Scene Tools", systemImage: "ellipsis.circle")
                            .labelStyle(.iconOnly)
                            .font(.system(size: 14))
                            .padding(6)
                    }
                    .menuStyle(.borderlessButton)
                    .frame(width: 28)
                    .help("Copy, paste, or factory-reset scenes")
                }

                Spacer()

                // Preset Load / Save
                HStack(spacing: 6) {
                    Button {
                        vm.loadPresetFile()
                    } label: {
                        Label("Load", systemImage: "folder")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .disabled(vm.isBusy)
                    .help("Load .json preset, .bin EEPROM dump, or legacy .plist")

                    Button {
                        vm.savePresetJSON()
                    } label: {
                        Label("Save", systemImage: "square.and.arrow.down")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .disabled(vm.isBusy)
                    .help("Save all 4 scenes to a .json preset file")
                }

                Divider()
                    .frame(height: 26)

                // Hardware Read / Write
                HStack(spacing: 8) {
                    Button {
                        Task { await vm.readFromHardware() }
                    } label: {
                        Label("Read from Hardware", systemImage: "arrow.down.doc.fill")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .tint(EasyTheme.accentCyan)
                    .disabled(vm.isBusy || !vm.isControllerReady)
                    .help("Read all 4 scenes from WORLDE EasyControl.9 via CoreMIDI (⌘R)")

                    Button {
                        Task { await vm.writeToHardware() }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "bolt.horizontal.fill")
                            Text("Write to Hardware")
                            if vm.hasUnsyncedHardwareChanges {
                                Circle()
                                    .fill(EasyTheme.accentAmber)
                                    .frame(width: 6, height: 6)
                            }
                        }
                        .font(.system(size: 12, weight: .bold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(EasyTheme.accentEmerald)
                    .disabled(vm.isBusy || !vm.isControllerReady)
                    .help("Flash all 4 scenes to WORLDE EasyControl.9 EEPROM (⇧⌘W)")

                    Button {
                        vm.showProtocolSheet = true
                    } label: {
                        Image(systemName: "cpu")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .help("View Reverse-Engineered WORLDE Hardware Protocol & Apple Silicon Fix")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(EasyTheme.panelBG)

            if vm.isBusy {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: vm.progressFraction, total: 1.0)
                        .tint(EasyTheme.accentCyan)
                    Text(vm.progressLabel)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(EasyTheme.accentCyan)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(EasyTheme.chassisInset)
            }

            Divider()
        }
    }
}

struct PortPickerPopover: View {
    @Bindable var vm: EditorViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("CoreMIDI Hardware Routing")
                    .font(.system(size: 13, weight: .bold))
                Spacer()
                Button("Rescan") {
                    vm.refreshEndpoints()
                }
                .controlSize(.small)
            }

            Picker("MIDI Input (Source):", selection: Binding(
                get: { vm.selectedSourceID },
                set: { vm.selectSource($0) }
            )) {
                Text("None").tag(Int32?.none)
                ForEach(vm.sources) { src in
                    Text(src.isWorldeMatch ? "★ \(src.name)" : src.name)
                        .tag(Int32?.some(src.uniqueID))
                }
            }

            Picker("MIDI Output (Dest):", selection: $vm.selectedDestinationID) {
                Text("None").tag(Int32?.none)
                ForEach(vm.destinations) { dst in
                    Text(dst.isWorldeMatch ? "★ \(dst.name)" : dst.name)
                        .tag(Int32?.some(dst.uniqueID))
                }
            }

            Toggle("Read-back & verify EEPROM after writing", isOn: $vm.verifyAfterWrite)
                .font(.system(size: 11.5))

            HStack {
                if let usb = vm.usbPresence {
                    PillBadge(text: "USB Detected: \(usb.productName) (\(usb.formattedVIDPID))", color: EasyTheme.accentEmerald)
                } else {
                    PillBadge(text: "USB Registry: WORLDE device not detected", color: EasyTheme.accentAmber)
                }
                Spacer()
                Button("Test Handshake") {
                    Task { await vm.verifyConnection() }
                }
                .controlSize(.small)
                .disabled(vm.isBusy || !vm.isControllerReady)
            }
        }
        .padding(14)
        .frame(width: 410)
    }
}

// MARK: - Interactive Physical EasyControl.9 Deck Surface

struct EasyControlDeckSurfaceView: View {
    @Bindable var vm: EditorViewModel

    var body: some View {
        let scene = vm.currentScene

        VStack(alignment: .leading, spacing: 12) {
            // Surface Header Bar: Scene Global Pill + Overlay Mode Switcher
            HStack(spacing: 10) {
                // Scene Global Settings Button
                Button {
                    vm.selectedControl = .sceneCommon
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "globe")
                            .foregroundStyle(EasyTheme.accentCyan)
                        Text("\(scene.sceneName) · Global Ch \(Int(scene.globalMIDIChannel) + 1)")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7)
                            .fill(vm.selectedControl == .sceneCommon ? EasyTheme.accentCyan.opacity(0.18) : EasyTheme.cardBG)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(vm.selectedControl == .sceneCommon ? EasyTheme.accentCyan : EasyTheme.border, lineWidth: 1.2)
                    )
                }
                .buttonStyle(.plain)

                // Transport Common MIDI Channel Button
                Button {
                    vm.selectedControl = .transportCommon
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "play.rectangle.fill")
                            .foregroundStyle(EasyTheme.accentViolet)
                        Text("Transport: \(MIDINoteFormatter.channelLabel(for: scene.transportMIDIChannel, allowGlobal: true))")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7)
                            .fill(vm.selectedControl == .transportCommon ? EasyTheme.accentViolet.opacity(0.20) : EasyTheme.cardBG)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(vm.selectedControl == .transportCommon ? EasyTheme.accentViolet : EasyTheme.border, lineWidth: 1.2)
                    )
                }
                .buttonStyle(.plain)

                Spacer()

                Text("Badge View:")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)

                Picker("Badge View", selection: $vm.overlayMode) {
                    ForEach(DisplayOverlayMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 360)
            }

            // Physical Controller Enclosure
            VStack(spacing: 0) {
                // Upper Dark Chassis: Left Master Column + 9 Channel Strips
                HStack(alignment: .top, spacing: 12) {
                    LeftMasterHardwareColumn(vm: vm)
                        .frame(width: 175)

                    // 9 Channel Strips (Knobs + Sliders + Buttons)
                    HStack(alignment: .top, spacing: 6) {
                        ForEach(scene.strips) { strip in
                            ChannelStripColumnView(vm: vm, scene: scene, strip: strip)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(14)
                .background(
                    LinearGradient(
                        colors: [EasyTheme.chassisDark, EasyTheme.chassisInset],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                // Lower Brushed-Aluminum Strip: BANK + 4 Scene LEDs + Mod 1 & 2 + 6 Transport Buttons
                BottomAluminumHardwareBar(vm: vm, scene: scene)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1.2)
            )
            .shadow(color: .black.opacity(0.5), radius: 14, y: 6)
        }
    }
}

private struct LeftMasterHardwareColumn: View {
    @Bindable var vm: EditorViewModel

    var body: some View {
        VStack(spacing: 14) {
            // Top-left Program Encoder + Fixed Buttons visual representation
            VStack(spacing: 8) {
                Text("FIRMWARE FIXED")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.white.opacity(0.22))
                        .frame(width: 24, height: 14)

                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [Color(white: 0.92), Color(white: 0.68)],
                                center: .topLeading,
                                startRadius: 2,
                                endRadius: 22
                            )
                        )
                        .frame(width: 44, height: 44)
                        .overlay(Circle().strokeBorder(Color.black.opacity(0.45), lineWidth: 2))

                    RoundedRectangle(cornerRadius: 3)
                        .fill(EasyTheme.ledRed.opacity(0.65))
                        .frame(width: 24, height: 14)
                }

                Text("Program Wheel & Bank +/-")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity)
            .background(Color.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white.opacity(0.06), lineWidth: 1))

            Spacer(minLength: 4)

            // Middle-left A-B Crossfader visual representation
            VStack(spacing: 7) {
                HStack {
                    Text("A")
                    Spacer()
                    Text("CROSSFADER")
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("B")
                }
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.75))

                // Tick marks + horizontal slot
                VStack(spacing: 4) {
                    HStack(spacing: 5) {
                        ForEach(0..<13, id: \.self) { idx in
                            Rectangle()
                                .fill(Color.white.opacity(idx == 6 ? 0.55 : 0.22))
                                .frame(width: 1, height: idx == 0 || idx == 6 || idx == 12 ? 10 : 6)
                            if idx < 12 { Spacer(minLength: 0) }
                        }
                    }
                    ZStack {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.black.opacity(0.85))
                            .frame(height: 6)
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color(white: 0.28))
                            .frame(width: 14, height: 20)
                            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.white.opacity(0.3), lineWidth: 0.8))
                    }
                }

                if let fixedMsg = vm.liveCrossfaderOrFixedBanner {
                    Text(fixedMsg)
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(EasyTheme.accentAmber)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                } else {
                    Text("Fixed in controller firmware")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity)
            .background(Color.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white.opacity(0.06), lineWidth: 1))
        }
    }
}

private struct ChannelStripColumnView: View {
    @Bindable var vm: EditorViewModel
    let scene: EasyControlScene
    let strip: ChannelStripConfig

    var body: some View {
        let idx = strip.index
        let chLabel = MIDINoteFormatter.channelLabel(for: strip.groupMIDIChannel, allowGlobal: true)
        let effectiveCh = "Ch \(scene.effectiveMIDIChannelOneBased(for: strip.groupMIDIChannel))"

        let knobLiveNorm: Double = {
            if let live = vm.liveKnobValues[idx] {
                return Double(live) / 127.0
            }
            return Double(strip.knob.maxValue) / 127.0 * 0.65
        }()

        let sliderLiveNorm: Double = {
            if let live = vm.liveSliderValues[idx] {
                return Double(live) / 127.0
            }
            return 0.50
        }()

        VStack(spacing: 7) {
            // Group Channel Header Pill
            Button {
                vm.selectedControl = .groupChannel(idx)
            } label: {
                Text(chLabel)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(vm.selectedControl == .groupChannel(idx) ? EasyTheme.accentCyan : Color.white.opacity(0.82))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 3.5)
                    .background(
                        RoundedRectangle(cornerRadius: 5)
                            .fill(vm.selectedControl == .groupChannel(idx) ? EasyTheme.accentCyan.opacity(0.20) : Color.white.opacity(0.05))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .strokeBorder(vm.selectedControl == .groupChannel(idx) ? EasyTheme.accentCyan : Color.white.opacity(0.08), lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .help("Strip \(idx + 1) MIDI Channel (\(effectiveCh))")

            // Knob 1..9
            Button {
                vm.selectedControl = .knob(idx)
            } label: {
                HardwareRotaryKnobView(
                    normalizedValue: knobLiveNorm,
                    isEnabled: strip.knob.isEnabled,
                    isSelected: vm.selectedControl == .knob(idx),
                    badgeText: continuousPrimaryBadge(strip.knob, effectiveCh: effectiveCh),
                    subBadgeText: continuousSecondaryBadge(strip.knob, liveVal: vm.liveKnobValues[idx])
                )
            }
            .buttonStyle(.plain)

            // Slider 1..9
            Button {
                vm.selectedControl = .slider(idx)
            } label: {
                HardwareVerticalFaderView(
                    normalizedValue: sliderLiveNorm,
                    isEnabled: strip.slider.isEnabled,
                    isSelected: vm.selectedControl == .slider(idx),
                    stripNumber: idx + 1,
                    badgeText: continuousPrimaryBadge(strip.slider, effectiveCh: effectiveCh),
                    subBadgeText: continuousSecondaryBadge(strip.slider, liveVal: vm.liveSliderValues[idx])
                )
            }
            .buttonStyle(.plain)

            // Channel Button 1..9
            Button {
                vm.selectedControl = .channelButton(idx)
            } label: {
                HardwareLitButtonView(
                    isLit: vm.liveChannelButtonsLit.contains(idx),
                    isAssigned: strip.button.assignType != .noAssign,
                    isSelected: vm.selectedControl == .channelButton(idx),
                    primaryText: channelButtonPrimaryBadge(strip.button, effectiveCh: effectiveCh),
                    secondaryText: channelButtonSecondaryBadge(strip.button)
                )
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
    }

    private func continuousPrimaryBadge(_ cfg: ContinuousControlConfig, effectiveCh: String) -> String {
        guard cfg.isEnabled else { return "DISABLED" }
        switch vm.overlayMode {
        case .ccOrNote:
            return "CC \(cfg.ccNumber)"
        case .midiChannel:
            return effectiveCh
        case .rangeOrValues:
            return "\(cfg.minValue)–\(cfg.maxValue)"
        case .behaviorOrMode:
            return cfg.minValue <= cfg.maxValue ? "NORMAL" : "INVERT"
        }
    }

    private func continuousSecondaryBadge(_ cfg: ContinuousControlConfig, liveVal: UInt8?) -> String {
        if let liveVal {
            return "Live: \(liveVal)"
        }
        return "\(cfg.minValue)…\(cfg.maxValue)"
    }

    private func channelButtonPrimaryBadge(_ btn: ChannelButtonConfig, effectiveCh: String) -> String {
        switch btn.assignType {
        case .noAssign:
            return "NO ASSIGN"
        case .controlChange:
            switch vm.overlayMode {
            case .ccOrNote: return "CC \(btn.ccOrNoteNumber)"
            case .midiChannel: return effectiveCh
            case .rangeOrValues: return "\(btn.offValue)/\(btn.onValue)"
            case .behaviorOrMode: return btn.behavior.shortBadge
            }
        case .note:
            switch vm.overlayMode {
            case .ccOrNote: return MIDINoteFormatter.shortLabel(for: btn.ccOrNoteNumber)
            case .midiChannel: return effectiveCh
            case .rangeOrValues: return "Note \(btn.ccOrNoteNumber)"
            case .behaviorOrMode: return btn.behavior.shortBadge
            }
        }
    }

    private func channelButtonSecondaryBadge(_ btn: ChannelButtonConfig) -> String {
        guard btn.assignType != .noAssign else { return "—" }
        return "\(btn.assignType.shortBadge) · \(btn.behavior.shortBadge)"
    }
}

private struct BottomAluminumHardwareBar: View {
    @Bindable var vm: EditorViewModel
    let scene: EasyControlScene

    var body: some View {
        HStack(spacing: 14) {
            // Physical BANK button (switches active scene 1..4 in editor)
            Button {
                vm.selectedSceneIndex = (vm.selectedSceneIndex + 1) % EasyControlConstants.sceneCount
            } label: {
                Text("BANK")
                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                    .foregroundStyle(EasyTheme.ledRed)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color(white: 0.14), in: RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(EasyTheme.ledRed.opacity(0.6), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help("Cycle active Scene 1–4")

            // 4 Red Scene LEDs
            HStack(spacing: 7) {
                ForEach(0..<4, id: \.self) { idx in
                    let active = vm.selectedSceneIndex == idx
                    Circle()
                        .fill(active ? EasyTheme.ledRed : Color(red: 0.35, green: 0.10, blue: 0.10))
                        .frame(width: 9, height: 9)
                        .shadow(color: active ? EasyTheme.ledRed : .clear, radius: 4)
                        .onTapGesture {
                            vm.selectedSceneIndex = idx
                        }
                }
            }

            // Mod Button 1 & Mod Button 2
            HStack(spacing: 8) {
                ForEach(0..<2, id: \.self) { mIdx in
                    let mod = mIdx < scene.modButtons.count ? scene.modButtons[mIdx] : ModButtonConfig(ccOrNoteNumber: UInt8(mIdx + 1))
                    let isSelected = vm.selectedControl == .modButton(mIdx)
                    let isLit = vm.liveModButtonsLit.contains(mIdx)
                    Button {
                        vm.selectedControl = .modButton(mIdx)
                    } label: {
                        VStack(spacing: 2) {
                            RoundedRectangle(cornerRadius: 3.5)
                                .fill(isLit ? EasyTheme.ledRed : Color(red: 0.48, green: 0.52, blue: 0.56))
                                .frame(width: 44, height: 18)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 3.5)
                                        .strokeBorder(isSelected ? EasyTheme.accentCyan : Color.black.opacity(0.55), lineWidth: isSelected ? 1.8 : 0.9)
                                )
                            Text(modBadge(mod, index: mIdx))
                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(Color.black.opacity(0.82))
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(isSelected ? Color.black.opacity(0.16) : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer()

            // 6 Transport Buttons in exact physical order: LOOP, REW, FF, STOP, PLAY, REC
            HStack(spacing: 8) {
                ForEach(TransportButtonKind.hardwareSurfaceOrder) { kind in
                    let cfg = scene.transportConfig(for: kind)
                    let isSelected = vm.selectedControl == .transportButton(kind)
                    let isLit = vm.liveTransportLit.contains(kind)
                    Button {
                        vm.selectedControl = .transportButton(kind)
                    } label: {
                        VStack(spacing: 2) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(isLit ? EasyTheme.ledRed : Color(white: 0.14))
                                    .frame(width: 48, height: 22)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 4)
                                            .strokeBorder(isSelected ? EasyTheme.accentCyan : Color.black.opacity(0.75), lineWidth: isSelected ? 1.8 : 1.0)
                                    )
                                Image(systemName: kind.symbolName)
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.88))
                            }
                            Text(transportBadge(cfg))
                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(Color.black.opacity(0.84))
                        }
                        .padding(.horizontal, 3)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(isSelected ? Color.black.opacity(0.16) : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(
            LinearGradient(
                colors: [EasyTheme.silverStripTop, EasyTheme.silverStripBottom],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private func modBadge(_ mod: ModButtonConfig, index: Int) -> String {
        switch mod.assignType {
        case .noAssign: return "M\(index + 1):OFF"
        case .controlChange: return "M\(index + 1):CC\(mod.ccOrNoteNumber)"
        case .note: return "M\(index + 1):\(MIDINoteFormatter.shortLabel(for: mod.ccOrNoteNumber))"
        }
    }

    private func transportBadge(_ cfg: TransportButtonConfig) -> String {
        switch cfg.assignType {
        case .noAssign: return "OFF"
        case .controlChange: return "CC \(cfg.ccNumber)"
        case .mmc: return "MMC:\(cfg.mmcCommand.wireSubID)"
        }
    }
}
