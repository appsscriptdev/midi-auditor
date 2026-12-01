import SwiftUI
import MidiAuditorCore

struct ControllerMapView: View {
    @Bindable var vm: AppViewModel
    @State private var displayAsVisualGrid: Bool = true
    @State private var filterUncommonOnly: Bool = false

    private var displayedControls: [DiscoveredControl] {
        if filterUncommonOnly {
            return vm.controls.filter { $0.effectiveType.isUncommonOrHidden || $0.hasHealthWarning }
        }
        return vm.controls
    }

    var body: some View {
        VStack(spacing: 0) {
            mapToolbar

            HSplitView {
                Group {
                    if displayedControls.isEmpty {
                        emptyMapPlaceholder
                    } else if displayAsVisualGrid {
                        visualBlueprintScroll
                    } else {
                        tabularMapList
                    }
                }
                .frame(minWidth: 460, idealWidth: 620)

                controlDetailInspector
                    .frame(minWidth: 320, idealWidth: 390)
            }
        }
        .background(StudioTheme.background)
    }

    private var mapToolbar: some View {
        HStack(spacing: 10) {
            TextField("Controller Name", text: $vm.profileTitle)
                .textFieldStyle(.roundedBorder)
                .frame(width: 185)
                .controlSize(.small)

            Picker("View", selection: $displayAsVisualGrid) {
                Label("Blueprint", systemImage: "square.grid.3x2.fill").tag(true)
                Label("Table", systemImage: "tablecells").tag(false)
            }
            .pickerStyle(.segmented)
            .frame(width: 175)
            .controlSize(.small)

            Toggle("Auto-Focus Touched", isOn: $vm.surveyAutoFollowTouch)
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5))
                .help("Automatically selects whichever physical knob, fader, or button you just touched so you can label it immediately")

            Toggle("Uncommon / Issues Only", isOn: $filterUncommonOnly)
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5))

            Spacer()

            Menu {
                Button {
                    vm.copyMarkdownToClipboard()
                } label: {
                    Label("Copy Markdown Map to Clipboard", systemImage: "doc.on.clipboard")
                }
                Button {
                    vm.exportMarkdownAudit()
                } label: {
                    Label("Export Markdown Audit (.md)…", systemImage: "doc.richtext")
                }
                Button {
                    vm.exportCSVMap()
                } label: {
                    Label("Export Spreadsheet (.csv)…", systemImage: "tablecells.badge.ellipsis")
                }
                Divider()
                Button {
                    vm.saveJSONProfile()
                } label: {
                    Label("Save Full Profile & Rules (.json)…", systemImage: "square.and.arrow.down")
                }
                Button {
                    vm.loadJSONProfile()
                } label: {
                    Label("Load Profile (.json)…", systemImage: "square.and.arrow.up")
                }
            } label: {
                Label("Export / Save Map", systemImage: "square.and.arrow.up")
            }
            .controlSize(.small)

            Button(role: .destructive) {
                vm.resetControlMap()
            } label: {
                Label("Reset", systemImage: "arrow.counterclockwise")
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

    private var emptyMapPlaceholder: some View {
        ContentUnavailableView {
            Label("Touch Every Control to Build Your Map", systemImage: "hand.tap.fill")
        } description: {
            Text("Sweep every fader, twist every knob, press pads, and hit hidden Shift/Mode buttons. MIDI Auditor automatically fingerprints each control, classifies relative encoders, 14-bit CCs, NRPNs & hidden SysEx, and checks potentiometer health.")
        } actions: {
            HStack(spacing: 10) {
                if !vm.showSimulatedDeck {
                    Button("Open Simulated Hardware Deck") {
                        withAnimation(.snappy) { vm.showSimulatedDeck = true }
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button("Load Saved JSON Profile…") {
                    vm.loadJSONProfile()
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var visualBlueprintScroll: some View {
        let categories = ["Hidden / SysEx", "Endless Encoders", "Knobs & Faders", "Buttons & Pads", "Wheels & Strips"]

        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Summary KPI cards
                HStack(spacing: 10) {
                    SummaryStatTile(
                        title: "Total Controls",
                        value: "\(vm.controls.count)",
                        accent: StudioTheme.cyan
                    )
                    SummaryStatTile(
                        title: "Hidden / High-Res",
                        value: "\(vm.controls.filter { $0.effectiveType.isUncommonOrHidden }.count)",
                        accent: StudioTheme.violet
                    )
                    SummaryStatTile(
                        title: "LED States Tagged",
                        value: "\(vm.controls.reduce(0) { $0 + $1.ledBookmarks.count })",
                        accent: StudioTheme.amber
                    )
                    SummaryStatTile(
                        title: "Health Alerts",
                        value: "\(vm.controls.filter(\.hasHealthWarning).count)",
                        accent: vm.controls.contains(where: \.hasHealthWarning) ? StudioTheme.coral : StudioTheme.emerald
                    )
                }

                ForEach(categories, id: \.self) { cat in
                    let items = displayedControls.filter { $0.effectiveType.categoryName == cat }
                    if !items.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(cat.uppercased())
                                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                StudioBadge(text: "\(items.count)", color: StudioTheme.color(for: items[0].effectiveType))
                                Spacer()
                            }

                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 155, maximum: 195), spacing: 10)], spacing: 10) {
                                ForEach(items) { ctrl in
                                    BlueprintControlCard(
                                        control: ctrl,
                                        isSelected: vm.selectedControl?.fingerprint == ctrl.fingerprint,
                                        isLastTouched: vm.lastTouchedFingerprint == ctrl.fingerprint,
                                        onSelect: { vm.selectedControlFingerprint = ctrl.fingerprint },
                                        onPulseLED: { on in vm.quickPulseLED(for: ctrl, on: on) }
                                    )
                                }
                            }
                        }
                    }
                }
            }
            .padding(14)
        }
    }

    private var tabularMapList: some View {
        List(selection: $vm.selectedControlFingerprint) {
            ForEach(displayedControls) { ctrl in
                HStack(spacing: 10) {
                    Circle()
                        .fill(StudioTheme.color(for: ctrl.effectiveType))
                        .frame(width: 8, height: 8)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(ctrl.customLabel)
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("\(ctrl.portName) • \(ctrl.addressBadge)")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    StudioBadge(text: ctrl.effectiveType.rawValue, color: StudioTheme.color(for: ctrl.effectiveType))

                    Text("\(ctrl.observedMin)…\(ctrl.observedMax)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 75, alignment: .trailing)

                    if ctrl.hasHealthWarning {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(StudioTheme.coral)
                            .help(ctrl.healthStatusText)
                    }
                }
                .tag(ctrl.fingerprint)
                .padding(.vertical, 3)
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
    }

    private var controlDetailInspector: some View {
        ScrollView {
            if let ctrl = vm.selectedControl {
                VStack(alignment: .leading, spacing: 14) {
                    // Header & Label Editor
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            StudioBadge(text: ctrl.effectiveType.rawValue, color: StudioTheme.color(for: ctrl.effectiveType))
                            Spacer()
                            Text("\(ctrl.eventCount) events")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }

                        Text("PHYSICAL CONTROL LABEL")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.secondary)

                        TextField(
                            "e.g. Shift, Filter Cutoff, Pad 1…",
                            text: Binding(
                                get: { ctrl.customLabel },
                                set: { vm.updateControlLabel(fingerprint: ctrl.fingerprint, label: $0) }
                            )
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13, weight: .semibold))

                        Text(ctrl.addressBadge)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(StudioTheme.cyan)

                        Picker(
                            "Hardware Classification",
                            selection: Binding(
                                get: { ctrl.effectiveType },
                                set: { newType in
                                    vm.updateControlTypeOverride(fingerprint: ctrl.fingerprint, overrideType: newType)
                                }
                            )
                        ) {
                            ForEach(InferredControlHardwareType.allCases, id: \.self) { t in
                                Text(t.rawValue).tag(t)
                            }
                        }
                        .controlSize(.small)
                    }
                    .padding(12)
                    .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(StudioTheme.border, lineWidth: 1))

                    // Live Sparkline & Telemetry
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("TELEMETRY & SIGNAL TRACE")
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("Now: \(ctrl.lastValue)  |  Span: \(ctrl.observedMin)…\(ctrl.observedMax)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }

                        SignalOscilloscopeView(
                            samples: ctrl.recentSamples,
                            accent: StudioTheme.color(for: ctrl.effectiveType),
                            height: 80
                        )

                        if ctrl.primaryKind == .sysEx && !ctrl.sysExTemplateBytes.isEmpty {
                            let hexTemplate = ctrl.sysExTemplateBytes.enumerated().map { idx, b in
                                idx == ctrl.sysExDynamicByteIndex ? "XX" : String(format: "%02X", b)
                            }.joined(separator: " ")
                            VStack(alignment: .leading, spacing: 3) {
                                Text("CAPTURED SYSEX SIGNATURE (XX = VALUE BYTE)")
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(StudioTheme.violet)
                                Text(hexTemplate)
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(StudioTheme.violet)
                                    .textSelection(.enabled)
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(StudioTheme.violet.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                        }
                    }
                    .padding(12)
                    .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(StudioTheme.border, lineWidth: 1))

                    // Hardware Health Doctor Card
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Image(systemName: ctrl.hasHealthWarning ? "stethoscope.circle.fill" : "checkmark.shield.fill")
                                .foregroundStyle(ctrl.hasHealthWarning ? StudioTheme.coral : StudioTheme.emerald)
                            Text("Hardware Health Doctor")
                                .font(.system(size: 12, weight: .bold))
                            Spacer()
                        }

                        Text(ctrl.healthStatusText)
                            .font(.system(size: 11.5))
                            .foregroundStyle(ctrl.hasHealthWarning ? StudioTheme.coral : StudioTheme.emerald)

                        if ctrl.hasIncompleteTravelWarning {
                            Button {
                                vm.createSuggestedRule(from: ctrl)
                            } label: {
                                Label("Auto-Calibrate \(ctrl.observedMin)–\(ctrl.observedMax) → 0–127 on Virtual Port", systemImage: "wand.and.stars")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(StudioTheme.coral)
                            .controlSize(.small)
                        }
                    }
                    .padding(12)
                    .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(StudioTheme.border, lineWidth: 1))

                    // LED Feedback Quick Test & Saved LED Bookmarks
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label("LED & Feedback Quick Probe", systemImage: "light.panel.fill")
                                .font(.system(size: 12, weight: .bold))
                            Spacer()
                            Button("Open LED Lab →") {
                                vm.jumpToLEDProbe(for: ctrl)
                            }
                            .buttonStyle(.link)
                            .font(.system(size: 11, weight: .semibold))
                        }

                        HStack(spacing: 8) {
                            Button {
                                vm.quickPulseLED(for: ctrl, on: true, velocity: 127)
                            } label: {
                                Label("Light ON (127)", systemImage: "sun.max.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(StudioTheme.amber)
                            .controlSize(.small)

                            Button {
                                vm.quickPulseLED(for: ctrl, on: false, velocity: 0)
                            } label: {
                                Label("Light OFF (0)", systemImage: "moon.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        if !ctrl.ledBookmarks.isEmpty {
                            Divider()
                            Text("DISCOVERED LED STATES")
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(.secondary)
                            ForEach(ctrl.ledBookmarks) { bm in
                                HStack {
                                    Button {
                                        vm.fireBookmark(bm, on: ctrl)
                                    } label: {
                                        Label("\(bm.label) (Ch\(bm.channel) • Val \(bm.value))", systemImage: "bolt.fill")
                                            .font(.system(size: 11))
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                    Spacer()
                                }
                            }
                        }
                    }
                    .padding(12)
                    .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(StudioTheme.border, lineWidth: 1))

                    // Virtual MIDI Remapping CTA
                    Button {
                        vm.createSuggestedRule(from: ctrl)
                    } label: {
                        Label("Map '\(ctrl.customLabel)' to Common MIDI →", systemImage: "arrow.triangle.branch")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(StudioTheme.emerald)
                }
                .padding(12)
            } else {
                ContentUnavailableView(
                    "No Control Selected",
                    systemImage: "slider.horizontal.3",
                    description: Text("Select or physically move any control to inspect its hardware profile, calibrate range, or test LEDs.")
                )
            }
        }
        .background(StudioTheme.panel.opacity(0.5))
    }
}

private struct SummaryStatTile: View {
    let title: String
    let value: String
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.uppercased())
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(accent)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(StudioTheme.border, lineWidth: 1))
    }
}

private struct BlueprintControlCard: View {
    let control: DiscoveredControl
    let isSelected: Bool
    let isLastTouched: Bool
    let onSelect: () -> Void
    let onPulseLED: (Bool) -> Void

    private var accent: Color {
        StudioTheme.color(for: control.effectiveType)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(control.customLabel)
                    .font(.system(size: 11.5, weight: .bold))
                    .lineLimit(1)
                Spacer()
                if control.hasHealthWarning {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(StudioTheme.coral)
                }
            }

            HStack(spacing: 10) {
                switch control.effectiveType {
                case .continuousFaderOrKnob, .highRes14BitFader, .nrpnControl, .pitchOrJogWheel, .programEncoderWheel:
                    RotaryKnobWidget(normalized: control.normalizedValue, accent: accent, size: 42)
                case .relativeEncoderTwosComplement, .relativeEncoderBinaryOffset, .relativeEncoderSignMagnitude:
                    ZStack {
                        Circle()
                            .strokeBorder(accent.opacity(0.5), style: StrokeStyle(lineWidth: 3, dash: [4, 3]))
                            .frame(width: 40, height: 40)
                        Image(systemName: "arrow.trianglehead.2.clockwise.rotate.90")
                            .foregroundStyle(accent)
                    }
                default:
                    RoundedRectangle(cornerRadius: 7)
                        .fill(control.lastValue > 0 ? accent : StudioTheme.background)
                        .frame(width: 40, height: 40)
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .strokeBorder(accent.opacity(0.65), lineWidth: 1.5)
                        )
                        .overlay {
                            Text("\(control.lastValue)")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(control.lastValue > 0 ? .black : accent)
                        }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(control.addressBadge)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text("Val \(control.lastValue)")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(accent)
                    Text("[\(control.observedMin)…\(control.observedMax)]")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 4) {
                Text(control.effectiveType.rawValue)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(accent)
                    .lineLimit(1)
                Spacer()
                Button("LED") {
                    onPulseLED(true)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Send quick Note On / 127 test pulse back to this control")
            }
        }
        .padding(10)
        .background(
            isSelected ? accent.opacity(0.14) : StudioTheme.card,
            in: RoundedRectangle(cornerRadius: 10)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(
                    isSelected ? accent : (isLastTouched ? accent.opacity(0.55) : StudioTheme.border),
                    lineWidth: isSelected ? 1.8 : 1.0
                )
        )
        .contentShape(Rectangle())
        .onTapGesture {
            onSelect()
        }
    }
}
