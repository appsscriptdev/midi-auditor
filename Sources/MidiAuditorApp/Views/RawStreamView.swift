import SwiftUI
import AppKit
import MidiAuditorCore

struct RawStreamView: View {
    @Bindable var vm: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            streamToolbar

            HSplitView {
                packetListPane
                    .frame(minWidth: 440, idealWidth: 580)

                packetInspectorPane
                    .frame(minWidth: 340, idealWidth: 420)
            }
        }
        .background(StudioTheme.background)
    }

    private var streamToolbar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Filter hex (F0 00…), CC, note, or port…", text: $vm.streamSearchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !vm.streamSearchText.isEmpty {
                    Button {
                        vm.streamSearchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 6))
            .frame(maxWidth: 260)

            Picker("Type", selection: $vm.streamFilterKind) {
                Text("All MIDI Types").tag(Optional<MIDIMessageKind>.none)
                Divider()
                ForEach([
                    MIDIMessageKind.noteOn, .noteOff, .controlChange, .cc14Bit,
                    .nrpn, .sysEx, .pitchBend, .polyAftertouch, .channelPressure, .programChange
                ], id: \.self) { kind in
                    Text(kind.rawValue).tag(Optional(kind))
                }
            }
            .frame(width: 165)
            .controlSize(.small)

            Toggle("Auto-Select Latest", isOn: $vm.autoSelectLatestPacket)
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5))

            Toggle("Filter Clock/FE", isOn: $vm.hideRealtimeClockNoise)
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5))

            Toggle("Show Out/Virt", isOn: $vm.showVirtualAndOutgoingInStream)
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5))

            Spacer()

            Button {
                vm.isStreamPaused.toggle()
            } label: {
                Label(vm.isStreamPaused ? "Resume" : "Freeze", systemImage: vm.isStreamPaused ? "play.fill" : "pause.fill")
            }
            .buttonStyle(.bordered)
            .tint(vm.isStreamPaused ? StudioTheme.amber : nil)
            .controlSize(.small)

            Button(role: .destructive) {
                vm.clearStream()
            } label: {
                Label("Clear", systemImage: "trash")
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

    private var packetListPane: some View {
        let items = vm.filteredPackets

        return VStack(spacing: 0) {
            HStack {
                Text("DIR")
                    .frame(width: 62, alignment: .leading)
                Text("Δ TIME")
                    .frame(width: 72, alignment: .trailing)
                Text("RAW WIRE HEX")
                    .frame(width: 175, alignment: .leading)
                Text("DECODED HARDWARE EVENT")
                Spacer()
                Text("PORT")
                    .frame(width: 110, alignment: .trailing)
            }
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(StudioTheme.panel.opacity(0.75))

            if items.isEmpty {
                ContentUnavailableView {
                    Label("Waiting for Hardware MIDI Traffic", systemImage: "wave.3.right")
                } description: {
                    Text("Move any knob, fader, or button on a connected MIDI controller — or tap the Simulated Hardware Deck below to inspect live bytes and bitfields.")
                } actions: {
                    if !vm.showSimulatedDeck {
                        Button("Open Simulated Hardware Deck") {
                            withAnimation(.snappy) { vm.showSimulatedDeck = true }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    List(selection: Binding(
                        get: { vm.selectedPacketID },
                        set: { newID in
                            vm.selectedPacketID = newID
                            if newID != items.last?.id {
                                vm.autoSelectLatestPacket = false
                            }
                        }
                    )) {
                        ForEach(items) { pkt in
                            PacketRowView(packet: pkt)
                                .tag(pkt.id)
                                .listRowInsets(EdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 8))
                                .listRowBackground(
                                    vm.selectedPacketID == pkt.id
                                        ? StudioTheme.cyan.opacity(0.16)
                                        : Color.clear
                                )
                                .contextMenu {
                                    Button {
                                        vm.echoPacketBackToHardware(pkt)
                                    } label: {
                                        Label("Echo Bytes Back to Hardware (Test LED)", systemImage: "lightbulb.fill")
                                    }
                                    Button {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(pkt.hexString, forType: .string)
                                        vm.statusBannerText = "Copied raw hex '\(pkt.hexString)'"
                                    } label: {
                                        Label("Copy Raw Hex (\(pkt.hexString))", systemImage: "doc.on.doc")
                                    }
                                    if let fp = pkt.controlFingerprint,
                                       let ctrl = vm.controls.first(where: { $0.fingerprint == fp }) {
                                        Divider()
                                        Button {
                                            vm.createSuggestedRule(from: ctrl)
                                        } label: {
                                            Label("Map '\(ctrl.customLabel)' → Common MIDI", systemImage: "arrow.triangle.branch")
                                        }
                                    }
                                }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .onChange(of: items.last?.id) { _, latestID in
                        if vm.autoSelectLatestPacket, let latestID {
                            proxy.scrollTo(latestID, anchor: .bottom)
                        }
                    }
                }
            }
        }
    }

    private var packetInspectorPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 1. Live Hardware Signal Oscilloscope
                if let activeControl = activeControlForInspector {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label("Live Hardware Signal Scope", systemImage: "waveform.path.ecg")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(StudioTheme.color(for: activeControl.effectiveType))
                            Spacer()
                            StudioBadge(text: activeControl.effectiveType.rawValue, color: StudioTheme.color(for: activeControl.effectiveType))
                        }

                        SignalOscilloscopeView(
                            samples: activeControl.recentSamples,
                            accent: StudioTheme.color(for: activeControl.effectiveType),
                            height: 88
                        )

                        HStack(spacing: 8) {
                            Text(activeControl.customLabel)
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                            Spacer()
                            Text("Val: \(activeControl.lastValue)  (Min \(activeControl.observedMin) … Max \(activeControl.observedMax))")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }

                        HStack(spacing: 8) {
                            Button {
                                vm.jumpToLEDProbe(for: activeControl)
                            } label: {
                                Label("Test LED Feedback", systemImage: "lightbulb.fill")
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button {
                                vm.createSuggestedRule(from: activeControl)
                            } label: {
                                Label("Map → Common MIDI", systemImage: "arrow.triangle.branch")
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(StudioTheme.emerald)
                            .controlSize(.small)
                        }
                    }
                    .padding(12)
                    .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(StudioTheme.border, lineWidth: 1))
                }

                // 2. Selected Packet Deep Bit/Byte Breakdown
                if let pkt = vm.selectedPacket {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("Packet Bitfield X-Ray (#\(pkt.sequenceNumber))", systemImage: "cpu")
                                .font(.system(size: 12, weight: .bold))
                            Spacer()
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(pkt.hexString, forType: .string)
                                vm.statusBannerText = "Copied raw hex '\(pkt.hexString)'"
                            } label: {
                                Label("Copy Hex", systemImage: "doc.on.doc")
                                    .font(.system(size: 10.5))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }

                        Text(pkt.summary)
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(StudioTheme.color(for: pkt.kind))

                        if !pkt.detailAnnotation.isEmpty {
                            Text(pkt.detailAnnotation)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }

                        if !pkt.changedByteIndices.isEmpty {
                            HStack(spacing: 6) {
                                Image(systemName: "sparkles")
                                    .foregroundStyle(StudioTheme.violet)
                                Text("SysEx Dynamic Diff: Byte index \(pkt.changedByteIndices.map(String.init).joined(separator: ", ")) changed vs previous frame!")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(StudioTheme.violet)
                            }
                            .padding(8)
                            .background(StudioTheme.violet.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
                        }

                        // Byte-by-Byte Cards
                        VStack(spacing: 6) {
                            ForEach(pkt.byteInspections()) { info in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 8) {
                                        Text("[\(info.index)]")
                                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 28, alignment: .leading)

                                        Text("0x\(info.hex)")
                                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                                            .foregroundStyle(info.isChangedFromPrevious ? StudioTheme.violet : StudioTheme.cyan)

                                        Text(info.binary)
                                            .font(.system(size: 11.5, design: .monospaced))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(StudioTheme.background, in: RoundedRectangle(cornerRadius: 4))

                                        Text("dec \(info.decimal)")
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(.secondary)

                                        Spacer()

                                        if info.ascii != "·" {
                                            Text("'\(info.ascii)'")
                                                .font(.system(size: 10.5, design: .monospaced))
                                                .foregroundStyle(StudioTheme.amber)
                                        }
                                    }

                                    Text(info.role)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(info.isChangedFromPrevious ? StudioTheme.violet : .primary)

                                    Text(info.bitBreakdown)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(8)
                                .background(
                                    info.isChangedFromPrevious
                                        ? StudioTheme.violet.opacity(0.16)
                                        : StudioTheme.background.opacity(0.85),
                                    in: RoundedRectangle(cornerRadius: 7)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7)
                                        .strokeBorder(
                                            info.isChangedFromPrevious ? StudioTheme.violet.opacity(0.65) : StudioTheme.border,
                                            lineWidth: 1
                                        )
                                )
                            }
                        }

                        if !pkt.umpWords.isEmpty {
                            Divider()
                            VStack(alignment: .leading, spacing: 3) {
                                Text("COREMIDI UMP 32-BIT PACKET WORDS")
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Text(pkt.umpHexString)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    .padding(12)
                    .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(StudioTheme.border, lineWidth: 1))
                }
            }
            .padding(12)
        }
        .background(StudioTheme.panel.opacity(0.5))
    }

    private var activeControlForInspector: DiscoveredControl? {
        if let pkt = vm.selectedPacket,
           let fp = pkt.controlFingerprint,
           let found = vm.controls.first(where: { $0.fingerprint == fp }) {
            return found
        }
        return vm.selectedControl
    }
}

private struct PacketRowView: View {
    let packet: MIDIPacketRecord

    private var directionColor: Color {
        switch packet.direction {
        case .incoming: return StudioTheme.cyan
        case .outgoingTest: return StudioTheme.coral
        case .virtualOut: return StudioTheme.emerald
        case .virtualIn: return StudioTheme.indigo
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(packet.direction.rawValue)
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundStyle(directionColor)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(directionColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                .frame(width: 62, alignment: .leading)

            Text(packet.formattedDelta)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .trailing)

            HighlightedHexPreview(bytes: packet.rawBytes, changedIndices: Set(packet.changedByteIndices))
                .frame(width: 175, alignment: .leading)

            HStack(spacing: 6) {
                Circle()
                    .fill(StudioTheme.color(for: packet.kind))
                    .frame(width: 7, height: 7)
                Text(packet.summary)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Text(packet.portName)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 110, alignment: .trailing)
        }
        .padding(.vertical, 2)
    }
}

private struct HighlightedHexPreview: View {
    let bytes: [UInt8]
    let changedIndices: Set<Int>

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(bytes.prefix(7).enumerated()), id: \.offset) { idx, byte in
                let isChanged = changedIndices.contains(idx)
                Text(String(format: "%02X", byte))
                    .font(.system(size: 11, weight: isChanged ? .heavy : .regular, design: .monospaced))
                    .foregroundStyle(isChanged ? StudioTheme.violet : .primary.opacity(0.9))
                    .padding(.horizontal, isChanged ? 2 : 0)
                    .background(isChanged ? StudioTheme.violet.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 2))
            }
            if bytes.count > 7 {
                Text("…+\(bytes.count - 7)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
    }
}
