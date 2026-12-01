import SwiftUI
import MidiAuditorCore

struct HardwareInspectorView: View {
    @Bindable var vm: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            hardwareToolbar

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !vm.discoveredIdentities.isEmpty {
                        identityRepliesSection
                    }

                    HStack(alignment: .top, spacing: 14) {
                        coreMIDIPortsCard
                        handshakeProbesCard
                    }

                    usbBusDevicesCard
                }
                .padding(14)
            }
        }
        .background(StudioTheme.background)
    }

    private var hardwareToolbar: some View {
        HStack(spacing: 12) {
            Toggle(
                "Listen to ALL MIDI Input Ports Simultaneously (Captures Hidden Secondary / DAW Ports)",
                isOn: Binding(
                    get: { vm.listenToAllSources },
                    set: {
                        vm.listenToAllSources = $0
                        vm.syncSourceFilter()
                    }
                )
            )
            .toggleStyle(.checkbox)
            .font(.system(size: 11.5, weight: .medium))

            Spacer()

            Button {
                vm.sendRawHex("F0 7E 7F 06 01 F7")
            } label: {
                Label("Ping Universal SysEx Identity", systemImage: "antenna.radiowaves.left.and.right")
            }
            .buttonStyle(.borderedProminent)
            .tint(StudioTheme.violet)
            .controlSize(.small)

            Button {
                vm.refreshHardwareAndPorts()
            } label: {
                Label("Rescan USB & MIDI Bus", systemImage: "arrow.clockwise")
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

    private var identityRepliesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Decoded Hardware SysEx Identity Replies", systemImage: "checkmark.seal.fill")
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(StudioTheme.emerald)

            ForEach(Array(vm.discoveredIdentities.enumerated()), id: \.offset) { _, reply in
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(reply.manufacturerName)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(StudioTheme.emerald)
                        Text("Manufacturer ID: " + reply.manufacturerBytes.map { String(format: "%02X", $0) }.joined(separator: " "))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    StudioBadge(text: String(format: "Family 0x%04X", reply.familyCode), color: StudioTheme.cyan)
                    StudioBadge(text: String(format: "Model 0x%04X", reply.modelNumber), color: StudioTheme.amber)
                    StudioBadge(text: "Firmware \(reply.firmwareString)", color: StudioTheme.violet)
                }
                .padding(12)
                .background(StudioTheme.emerald.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(StudioTheme.emerald.opacity(0.4), lineWidth: 1))
            }
        }
    }

    private var coreMIDIPortsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("CoreMIDI Endpoints (Sources & Destinations)", systemImage: "pianokeys")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(StudioTheme.cyan)
                Spacer()
                StudioBadge(text: "\(vm.sources.count) In / \(vm.destinations.count) Out", color: StudioTheme.cyan)
            }

            ForEach(vm.sources) { src in
                HStack(spacing: 10) {
                    if !vm.listenToAllSources {
                        Toggle(
                            "",
                            isOn: Binding(
                                get: { vm.enabledSourceIDs.contains(src.uniqueID) },
                                set: { _ in vm.toggleSourceEnabled(src.uniqueID) }
                            )
                        )
                        .labelsHidden()
                        .controlSize(.small)
                    } else {
                        Image(systemName: "dot.radiowaves.right")
                            .foregroundStyle(StudioTheme.emerald)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(src.displayName)
                                .font(.system(size: 12, weight: .semibold))
                            if src.isVirtual {
                                StudioBadge(text: "Virtual", color: StudioTheme.violet)
                            }
                        }
                        Text("UID: \(src.uniqueID) • \(src.manufacturer.isEmpty ? "Generic MIDI" : src.manufacturer) \(src.model) • \(src.protocolName)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(8)
                .background(StudioTheme.background, in: RoundedRectangle(cornerRadius: 7))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(StudioTheme.border, lineWidth: 1))
    }

    private var handshakeProbesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Hardware Handshake & Mode Unlock Probes", systemImage: "key.radiowaves.forward.fill")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(StudioTheme.violet)
                Spacer()
            }

            HStack {
                Text("Target Port:")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Picker("Target Port", selection: $vm.selectedDestinationID) {
                    ForEach(vm.destinations) { dst in
                        Text(dst.displayName).tag(dst.uniqueID)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
            }

            ForEach(HardwareProbePreset.builtInProbes) { probe in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(probe.title)
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(probe.subtitle)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                        Text(probe.hexPayload)
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(StudioTheme.violet)
                    }
                    Spacer()
                    Button("Send") {
                        vm.sendRawHex(probe.hexPayload)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(StudioTheme.violet)
                    .controlSize(.mini)
                }
                .padding(8)
                .background(StudioTheme.background, in: RoundedRectangle(cornerRadius: 7))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(StudioTheme.border, lineWidth: 1))
    }

    private var usbBusDevicesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Physical IOKit USB Bus Registry (Audio/MIDI & Composite HID)", systemImage: "memorychip.fill")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(StudioTheme.amber)
                Spacer()
                StudioBadge(text: "\(vm.usbDevices.count) USB Peripherals", color: StudioTheme.amber)
            }

            if vm.usbDevices.isEmpty {
                Text("No external USB peripherals currently enumerated in IOKit IOUSBHostDevice registry.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                ForEach(vm.usbDevices) { usb in
                    HStack(spacing: 12) {
                        Image(systemName: usb.hasAudioMIDIInterface ? "pianokeys.inverse" : "cable.connector.horizontal")
                            .font(.system(size: 16))
                            .foregroundStyle(usb.hasAudioMIDIInterface ? StudioTheme.emerald : StudioTheme.amber)
                            .frame(width: 28)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                Text(usb.productName)
                                    .font(.system(size: 12.5, weight: .bold))
                                StudioBadge(text: "VID:PID \(usb.vidPidHex)", color: StudioTheme.cyan)
                                if usb.hasAudioMIDIInterface {
                                    StudioBadge(text: "USB Audio/MIDI", color: StudioTheme.emerald)
                                }
                                if usb.hasHIDInterface {
                                    StudioBadge(text: "USB HID Layer", color: StudioTheme.violet)
                                }
                            }

                            Text("\(usb.vendorName) • \(usb.deviceClassDescription) • \(usb.usbSpeedDescription) • Bus Power \(usb.busPowerMilliamps) mA\(usb.serialNumber.isEmpty ? "" : " • SN: \(usb.serialNumber)")")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(9)
                    .background(StudioTheme.background, in: RoundedRectangle(cornerRadius: 7))
                }
            }
        }
        .padding(12)
        .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(StudioTheme.border, lineWidth: 1))
    }
}
