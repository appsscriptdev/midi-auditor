import SwiftUI
import MidiAuditorCore

struct MainWindowView: View {
    @Bindable var vm: AppViewModel

    var body: some View {
        NavigationSplitView {
            sidebarContent
                .navigationSplitViewColumnWidth(min: 220, ideal: 242, max: 270)
        } detail: {
            VStack(spacing: 0) {
                topTelemetryStrip

                Group {
                    switch vm.selectedSection {
                    case .rawMonitor:
                        RawStreamView(vm: vm)
                    case .controllerMap:
                        ControllerMapView(vm: vm)
                    case .ledProbe:
                        LEDTesterView(vm: vm)
                    case .virtualRemapper:
                        VirtualRemapperView(vm: vm)
                    case .hardwareBus:
                        HardwareInspectorView(vm: vm)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if vm.showSimulatedDeck {
                    SimulatedDeckView(vm: vm)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .background(StudioTheme.background)
        }
        .preferredColorScheme(.dark)
    }

    private var sidebarContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Brand Header
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9)
                        .fill(
                            LinearGradient(
                                colors: [StudioTheme.cyan, StudioTheme.violet],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 34, height: 34)
                    Image(systemName: "slider.horizontal.below.waveform")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.black)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("MIDI AUDITOR")
                        .font(.system(size: 13.5, weight: .black, design: .rounded))
                        .tracking(0.6)
                    Text("Hardware X-Ray & Remapper")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)

            Divider()

            List(SidebarSection.allCases, selection: $vm.selectedSection) { section in
                HStack(spacing: 10) {
                    Image(systemName: section.icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(vm.selectedSection == section ? StudioTheme.cyan : .secondary)
                        .frame(width: 22)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(section.rawValue)
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(section.subtitle)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if let badge = countBadge(for: section) {
                        Text(badge)
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.1), in: Capsule())
                    }
                }
                .padding(.vertical, 4)
                .tag(section)
            }
            .listStyle(.sidebar)

            Divider()

            // Virtual MIDI Status Footer
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(vm.midiManager.isCoreMIDIOnline ? StudioTheme.emerald : StudioTheme.amber)
                        .frame(width: 8, height: 8)
                    Text(vm.midiManager.isCoreMIDIOnline ? "Virtual MIDI Interface Live" : "Simulated Lab Mode")
                        .font(.system(size: 11, weight: .semibold))
                }

                Text("Out: \(CoreMIDIManager.virtualOutPortName)")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.secondary)

                Button {
                    withAnimation(.snappy) {
                        vm.showSimulatedDeck.toggle()
                    }
                } label: {
                    Label(
                        vm.showSimulatedDeck ? "Hide Simulated Deck" : "Show Simulated Deck",
                        systemImage: "pianokeys.inverse"
                    )
                    .font(.system(size: 11, weight: .medium))
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(12)
            .background(StudioTheme.panel)
        }
    }

    private func countBadge(for section: SidebarSection) -> String? {
        switch section {
        case .rawMonitor:
            return vm.packets.isEmpty ? nil : "\(vm.packets.count)"
        case .controllerMap:
            return vm.controls.isEmpty ? nil : "\(vm.controls.count)"
        case .virtualRemapper:
            let active = vm.translationRules.filter(\.isEnabled).count
            return active == 0 ? nil : "\(active)"
        case .hardwareBus:
            let phys = vm.sources.filter { $0.uniqueID != CoreMIDIManager.simulatedDeckUniqueID }.count
            return "\(phys)"
        case .ledProbe:
            return nil
        }
    }

    private var topTelemetryStrip: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Circle()
                    .fill(vm.isStreamPaused ? StudioTheme.amber : StudioTheme.emerald)
                    .frame(width: 7, height: 7)
                Text(vm.statusBannerText)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if let bpm = vm.estimatedClockBPM {
                StudioBadge(text: String(format: "CLOCK %.1f BPM", bpm), color: StudioTheme.amber)
            }

            if let touchedFP = vm.lastTouchedFingerprint,
               let ctrl = vm.controls.first(where: { $0.fingerprint == touchedFP }) {
                HStack(spacing: 5) {
                    Text("LAST TOUCHED:")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(.secondary)
                    StudioBadge(
                        text: "\(ctrl.customLabel) = \(ctrl.lastValue)",
                        color: StudioTheme.color(for: ctrl.effectiveType)
                    )
                }
            }

            StudioBadge(text: "Events: \(vm.totalPacketsCaptured)", color: StudioTheme.cyan)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(StudioTheme.panel)
        .overlay(alignment: .bottom) {
            Rectangle().fill(StudioTheme.border).frame(height: 1)
        }
    }
}
