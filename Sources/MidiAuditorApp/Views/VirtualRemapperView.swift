import SwiftUI
import MidiAuditorCore

struct VirtualRemapperView: View {
    @Bindable var vm: AppViewModel

    private var selectedRuleIndex: Int? {
        guard let id = vm.selectedRuleID else {
            return vm.translationRules.indices.first
        }
        return vm.translationRules.firstIndex(where: { $0.id == id })
    }

    var body: some View {
        VStack(spacing: 0) {
            virtualPortHeader

            if vm.isLearningTranslatorInput {
                SmartLearnCapabilityBanner(vm: vm)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            HSplitView {
                rulesListPane
                    .frame(minWidth: 380, idealWidth: 460)

                ruleEditorPane
                    .frame(minWidth: 380, idealWidth: 500)
            }
        }
        .background(StudioTheme.background)
        .animation(.snappy(duration: 0.22), value: vm.isLearningTranslatorInput)
    }

    private var virtualPortHeader: some View {
        HStack(spacing: 12) {
            HStack(spacing: 7) {
                Circle()
                    .fill(vm.virtualTranslatorEnabled ? StudioTheme.emerald : Color.gray)
                    .frame(width: 9, height: 9)
                VStack(alignment: .leading, spacing: 1) {
                    Text(CoreMIDIManager.virtualOutPortName)
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(StudioTheme.emerald)
                    Text("Select this virtual input in your DAW (Ableton, Logic, MainStage, Rekordbox, etc.)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }

            Divider().frame(height: 26)

            Toggle(
                "Enable Translator",
                isOn: Binding(
                    get: { vm.virtualTranslatorEnabled },
                    set: {
                        vm.virtualTranslatorEnabled = $0
                        vm.syncTranslationEngine()
                    }
                )
            )
            .toggleStyle(.switch)
            .controlSize(.small)

            Toggle(
                "Pass-Through Unmapped",
                isOn: Binding(
                    get: { vm.passThroughUnmapped },
                    set: {
                        vm.passThroughUnmapped = $0
                        vm.syncTranslationEngine()
                    }
                )
            )
            .toggleStyle(.checkbox)
            .font(.system(size: 11.5))

            Toggle(
                "Bridge Virtual In → LEDs",
                isOn: Binding(
                    get: { vm.bridgeVirtualInToHardware },
                    set: {
                        vm.bridgeVirtualInToHardware = $0
                        vm.syncTranslationEngine()
                    }
                )
            )
            .toggleStyle(.checkbox)
            .font(.system(size: 11.5))
            .help("Forwards MIDI feedback sent by your DAW into '\(CoreMIDIManager.virtualInPortName)' back out to the selected hardware controller")

            Spacer()

            // Primary Smart MIDI Learn Button
            Button {
                if vm.isLearningTranslatorInput && vm.learningTargetRuleID == nil {
                    vm.stopTranslatorLearn()
                } else {
                    vm.startTranslatorLearn(forRuleID: nil)
                }
            } label: {
                Label(
                    vm.isLearningTranslatorInput && vm.learningTargetRuleID == nil ? "Stop Learn" : "MIDI Learn + Smart Map",
                    systemImage: vm.isLearningTranslatorInput && vm.learningTargetRuleID == nil ? "stop.circle.fill" : "dot.radiowaves.left.and.right"
                )
                .font(.system(size: 11.5, weight: .bold))
            }
            .buttonStyle(.borderedProminent)
            .tint(vm.isLearningTranslatorInput && vm.learningTargetRuleID == nil ? StudioTheme.coral : StudioTheme.violet)
            .controlSize(.small)
            .help("Hit any button, pad, knob, fader, or hidden SysEx key on your controller to realize its capability and map it (⌘L)")

            if !vm.controls.isEmpty {
                Menu {
                    ForEach(vm.controls) { ctrl in
                        Button("\(ctrl.customLabel) (\(ctrl.effectiveType.rawValue))") {
                            vm.createSuggestedRule(from: ctrl, switchSection: false)
                        }
                    }
                } label: {
                    Label("From Map", systemImage: "wand.and.stars")
                }
                .controlSize(.small)
            }

            Button {
                vm.addBlankRule()
            } label: {
                Label("Blank Rule", systemImage: "plus")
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

    private var rulesListPane: some View {
        Group {
            if vm.translationRules.isEmpty {
                ContentUnavailableView {
                    Label("Smart MIDI Learn & Virtual Translator", systemImage: "dot.radiowaves.left.and.right")
                } description: {
                    Text("Click 'Start Smart MIDI Learn' and press ANY button, pad, endless encoder, 14-bit fader, NRPN, or proprietary SysEx function on your controller. MIDI Auditor realizes what the control is capable of and suggests the best standard MIDI mapping.")
                } actions: {
                    HStack(spacing: 10) {
                        Button {
                            vm.startTranslatorLearn(forRuleID: nil)
                        } label: {
                            Label("Start Smart MIDI Learn (⌘L)", systemImage: "dot.radiowaves.left.and.right")
                                .font(.system(size: 12.5, weight: .bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(StudioTheme.violet)

                        Button("New Blank Rule") {
                            vm.addBlankRule()
                        }
                        .buttonStyle(.bordered)
                    }
                }
            } else {
                List(selection: $vm.selectedRuleID) {
                    ForEach(Array(vm.translationRules.enumerated()), id: \.element.id) { idx, rule in
                        HStack(spacing: 10) {
                            Toggle(
                                "",
                                isOn: Binding(
                                    get: { vm.translationRules[idx].isEnabled },
                                    set: {
                                        vm.translationRules[idx].isEnabled = $0
                                        vm.syncTranslationEngine()
                                    }
                                )
                            )
                            .labelsHidden()
                            .controlSize(.small)

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(rule.name)
                                        .font(.system(size: 12.5, weight: .bold))
                                    if vm.learningTargetRuleID == rule.id {
                                        StudioBadge(text: "LEARNING…", color: StudioTheme.violet)
                                    }
                                }
                                HStack(spacing: 6) {
                                    Text(rule.triggerKind.rawValue)
                                        .foregroundStyle(StudioTheme.violet)
                                    Image(systemName: "arrow.right")
                                        .foregroundStyle(.secondary)
                                    Text("Ch \(rule.outputChannel) \(rule.outputKind.rawValue) #\(rule.outputNumber)")
                                        .foregroundStyle(StudioTheme.emerald)
                                }
                                .font(.system(size: 10.5, design: .monospaced))
                            }

                            Spacer()

                            VStack(alignment: .trailing, spacing: 2) {
                                StudioBadge(text: "\(rule.hitCount) hits", color: rule.hitCount > 0 ? StudioTheme.emerald : .secondary)
                                Text(rule.lastOutputPreview)
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tag(rule.id)
                        .padding(.vertical, 4)
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
    }

    private var ruleEditorPane: some View {
        ScrollView {
            if let idx = selectedRuleIndex, vm.translationRules.indices.contains(idx) {
                let ruleBinding = Binding<TranslationRule>(
                    get: { vm.translationRules[idx] },
                    set: {
                        vm.translationRules[idx] = $0
                        vm.syncTranslationEngine()
                    }
                )
                let currentRule = ruleBinding.wrappedValue
                let isLearningThisRule = vm.isLearningTranslatorInput && vm.learningTargetRuleID == currentRule.id

                VStack(alignment: .leading, spacing: 14) {
                    // Rule Name & Delete
                    HStack {
                        TextField("Rule Name", text: ruleBinding.name)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 13, weight: .bold))

                        Button(role: .destructive) {
                            vm.deleteRule(id: currentRule.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    // 1. Incoming Uncommon Trigger (with Per-Rule Learn Trigger button!)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("1. Incoming Hardware Trigger", systemImage: "arrow.down.right.circle.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(StudioTheme.violet)

                            Spacer()

                            Button {
                                if isLearningThisRule {
                                    vm.stopTranslatorLearn()
                                } else {
                                    vm.startTranslatorLearn(forRuleID: currentRule.id)
                                }
                            } label: {
                                Label(
                                    isLearningThisRule ? "Listening… (Click to Stop)" : "Learn Trigger",
                                    systemImage: isLearningThisRule ? "stop.circle.fill" : "dot.radiowaves.left.and.right"
                                )
                                .font(.system(size: 11, weight: .semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(isLearningThisRule ? StudioTheme.coral : StudioTheme.violet)
                            .controlSize(.mini)
                        }

                        Picker("Trigger Format", selection: ruleBinding.triggerKind) {
                            ForEach(RuleTriggerKind.allCases, id: \.self) { k in
                                Text(k.rawValue).tag(k)
                            }
                        }
                        .controlSize(.small)

                        if currentRule.triggerKind == .sysExPattern {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("SYSEX HEX PATTERN (USE 'XX' AS WILDCARD FOR VALUE BYTE)")
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                TextField("F0 00 20 29 02 10 XX F7", text: ruleBinding.sysExPattern)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12, design: .monospaced))
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Picker(
                                        "Source Channel",
                                        selection: Binding(
                                            get: { ruleBinding.wrappedValue.sourceChannel ?? 0 },
                                            set: { ruleBinding.wrappedValue.sourceChannel = $0 == 0 ? nil : $0 }
                                        )
                                    ) {
                                        Text("Any Channel").tag(UInt8(0))
                                        ForEach(UInt8(1)...UInt8(16), id: \.self) { ch in
                                            Text("Channel \(ch)").tag(ch)
                                        }
                                    }
                                    .controlSize(.small)

                                    if currentRule.triggerKind != .pitchBend
                                        && currentRule.triggerKind != .channelPressure
                                        && currentRule.triggerKind != .programChange {
                                        Stepper(
                                            "\(currentRule.triggerKind == .programChangeSpecific ? "Program #" : "Number"): \(currentRule.triggerNumber)",
                                            value: ruleBinding.triggerNumber,
                                            in: 0...16383
                                        )
                                        .font(.system(size: 11.5, design: .monospaced))
                                    }
                                }

                                if currentRule.triggerKind == .programChange {
                                    Text("Captures ALL Program Change values (0–127 / 1–127) on this channel as one continuous wheel.")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(StudioTheme.cyan)
                                }
                            }
                        }
                    }
                    .padding(12)
                    .background(
                        isLearningThisRule ? StudioTheme.violet.opacity(0.12) : StudioTheme.card,
                        in: RoundedRectangle(cornerRadius: 10)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(isLearningThisRule ? StudioTheme.violet : StudioTheme.border, lineWidth: isLearningThisRule ? 1.6 : 1)
                    )

                    // 2. Signal Transform & Curve
                    VStack(alignment: .leading, spacing: 10) {
                        Label("2. Signal Processing & Calibration", systemImage: "function")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(StudioTheme.amber)

                        Picker("Mode", selection: ruleBinding.transformMode) {
                            ForEach(RuleTransformMode.allCases, id: \.self) { m in
                                Text(m.rawValue).tag(m)
                            }
                        }
                        .controlSize(.small)

                        if currentRule.transformMode == .directScale || currentRule.transformMode == .stepCounterJogToAbsolute {
                            HStack {
                                Stepper("In Min: \(currentRule.inputMin)", value: ruleBinding.inputMin, in: -8192...16383)
                                Spacer()
                                Stepper("In Max: \(currentRule.inputMax)", value: ruleBinding.inputMax, in: -8192...16383)
                            }
                            .font(.system(size: 11, design: .monospaced))
                        }

                        if currentRule.transformMode == .stepCounterJogToAbsolute
                            || currentRule.transformMode == .relativeTwosCompToAbsolute
                            || currentRule.transformMode == .relativeBinaryOffsetToAbsolute
                            || currentRule.transformMode == .relativeSignMagToAbsolute {
                            HStack {
                                Text(String(format: "Step Sensitivity: %.2fx", currentRule.relativeSensitivity))
                                    .font(.system(size: 11, design: .monospaced))
                                Slider(value: ruleBinding.relativeSensitivity, in: 0.25...4.0, step: 0.25)
                            }
                        }

                        HStack {
                            Picker("Response Curve", selection: ruleBinding.curve) {
                                ForEach(ResponseCurve.allCases, id: \.self) { c in
                                    Text(c.rawValue).tag(c)
                                }
                            }
                            .controlSize(.small)

                            Toggle("Invert Direction", isOn: ruleBinding.invertInput)
                                .toggleStyle(.checkbox)
                                .font(.system(size: 11.5))
                        }

                        ResponseCurvePreview(curve: currentRule.curve, invert: currentRule.invertInput)
                    }
                    .padding(12)
                    .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(StudioTheme.border, lineWidth: 1))

                    // 3. Common MIDI Output Target
                    VStack(alignment: .leading, spacing: 10) {
                        Label("3. Standard Output on '\(CoreMIDIManager.virtualOutPortName)'", systemImage: "arrow.up.right.circle.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(StudioTheme.emerald)

                        HStack {
                            Picker("Output Type", selection: ruleBinding.outputKind) {
                                ForEach(RuleOutputKind.allCases, id: \.self) { k in
                                    Text(k.rawValue).tag(k)
                                }
                            }
                            .controlSize(.small)

                            Stepper("Channel: \(currentRule.outputChannel)", value: ruleBinding.outputChannel, in: 1...16)
                                .font(.system(size: 11.5, design: .monospaced))
                        }

                        HStack {
                            if currentRule.outputKind != .pitchBend && currentRule.outputKind != .programChange {
                                Stepper(
                                    "\(currentRule.outputKind == .note ? "Note" : "CC") #\(currentRule.outputNumber)",
                                    value: ruleBinding.outputNumber,
                                    in: 0...127
                                )
                            }
                            Spacer()
                            Stepper("Out Min: \(currentRule.outputMin)", value: ruleBinding.outputMin, in: 0...127)
                            Stepper("Out Max: \(currentRule.outputMax)", value: ruleBinding.outputMax, in: 0...127)
                        }
                        .font(.system(size: 11, design: .monospaced))

                        Toggle("Suppress Original Raw Message When Pass-Through Is Active", isOn: ruleBinding.consumeOriginalInPassThrough)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 11))
                    }
                    .padding(12)
                    .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(StudioTheme.border, lineWidth: 1))
                }
                .padding(12)
            } else {
                ContentUnavailableView(
                    "Select a Translation Rule",
                    systemImage: "slider.vertical.3",
                    description: Text("Choose a rule on the left, or click 'MIDI Learn + Smart Map' to press any hardware control and generate one automatically.")
                )
            }
        }
        .background(StudioTheme.panel.opacity(0.5))
    }
}

// MARK: - Smart MIDI Learn & Hardware Capability Advisor Banner

private struct SmartLearnCapabilityBanner: View {
    @Bindable var vm: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Learn Control Bar
            HStack(spacing: 12) {
                HStack(spacing: 7) {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(StudioTheme.violet)
                        .symbolEffect(.pulse)

                    if let targetID = vm.learningTargetRuleID,
                       let rule = vm.translationRules.first(where: { $0.id == targetID }) {
                        Text("RE-LEARNING TRIGGER FOR '\(rule.name.uppercased())'")
                            .font(.system(size: 11, weight: .black, design: .monospaced))
                            .foregroundStyle(StudioTheme.violet)
                    } else {
                        Text("SMART MIDI LEARN & CAPABILITY REALIZER")
                            .font(.system(size: 11, weight: .black, design: .monospaced))
                            .foregroundStyle(StudioTheme.violet)
                    }
                }

                Spacer()

                if vm.learningTargetRuleID == nil {
                    Toggle("Rapid Hands-Free Auto-Map", isOn: $vm.learnRapidAutoMap)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11, weight: .medium))
                        .help("Automatically creates & refines the #1 recommended rule for every distinct control you touch — zero clicks needed!")
                }

                Toggle(
                    "Lock Current Control",
                    isOn: Binding(
                        get: { vm.learnLockCurrentControl },
                        set: {
                            vm.learnLockCurrentControl = $0
                            vm.capabilityRealizer.lockToFirstControl = $0
                        }
                    )
                )
                .toggleStyle(.checkbox)
                .font(.system(size: 11))
                .help("Keeps focus locked to the current control even if another noisy pot moves")

                if vm.currentLearnAnalysis != nil {
                    Button {
                        vm.resetTranslatorLearnFocus()
                    } label: {
                        Label("Clear / Next Control", systemImage: "arrow.counterclockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                Button {
                    vm.stopTranslatorLearn()
                } label: {
                    Label("Done", systemImage: "xmark")
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            if let analysis = vm.currentLearnAnalysis {
                HStack(alignment: .top, spacing: 14) {
                    // Left: Realized Hardware Capability Card
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 6) {
                            StudioBadge(
                                text: analysis.detectedCategory.rawValue,
                                color: StudioTheme.color(for: analysis.detectedCategory)
                            )
                            if analysis.isUncommonControl {
                                StudioBadge(text: "Uncommon / DAW-Hidden", color: StudioTheme.violet)
                            }
                            Spacer()
                            Text(analysis.sourcePortName)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Text(analysis.headline)
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(.white)

                        Text(analysis.hardwareSignature)
                            .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(StudioTheme.cyan)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(StudioTheme.background, in: RoundedRectangle(cornerRadius: 6))
                            .textSelection(.enabled)

                        Text(analysis.capabilitySummary)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.primary.opacity(0.9))
                            .fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: 10) {
                            Text("Events: \(analysis.eventCount)")
                            Text("•")
                            Text("Span: \(analysis.observedMin)…\(analysis.observedMax)")
                            Text("•")
                            Text("States: \(analysis.distinctValueCount)")
                            Text("•")
                            Text("Release: \(analysis.hasReleaseState ? "Yes" : "None")")
                        }
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)

                        HStack(spacing: 5) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 10))
                                .foregroundStyle(StudioTheme.amber)
                            Text(analysis.confidenceNote)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(StudioTheme.amber)
                        }
                    }
                    .padding(11)
                    .frame(minWidth: 340, maxWidth: 440, alignment: .leading)
                    .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9)
                            .strokeBorder(StudioTheme.violet.opacity(0.45), lineWidth: 1.2)
                    )

                    // Right: Ranked Intelligent Mapping Suggestions
                    VStack(alignment: .leading, spacing: 7) {
                        Text(vm.learnRapidAutoMap
                             ? "AUTO-MAPPED (#1 APPLIED LIVE — CLICK AN ALTERNATIVE BELOW TO SWITCH)"
                             : "INTELLIGENT MAPPING SUGGESTIONS (CLICK TO APPLY)")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.secondary)

                        ForEach(analysis.suggestions) { suggestion in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        StudioBadge(
                                            text: suggestion.badge,
                                            color: suggestion.isRecommended ? StudioTheme.emerald : StudioTheme.cyan
                                        )
                                        Text(suggestion.title)
                                            .font(.system(size: 12, weight: .bold))
                                            .foregroundStyle(.white)
                                    }
                                    Text(suggestion.explanation)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }

                                Spacer(minLength: 6)

                                HStack(spacing: 6) {
                                    if vm.learningTargetRuleID == nil && !vm.learnRapidAutoMap {
                                        Button("Map + Next") {
                                            vm.applyLearnedSuggestion(suggestion, closeLearnAfterApply: false)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                        .help("Create this rule and stay in Learn mode for your next hardware button/knob")
                                    }

                                    Button(vm.learningTargetRuleID != nil ? "Apply Mode" : "Apply") {
                                        vm.applyLearnedSuggestion(suggestion, closeLearnAfterApply: true)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(suggestion.isRecommended ? StudioTheme.emerald : StudioTheme.cyan)
                                    .controlSize(.small)
                                }
                            }
                            .padding(9)
                            .background(
                                suggestion.isRecommended
                                    ? StudioTheme.emerald.opacity(0.11)
                                    : StudioTheme.card,
                                in: RoundedRectangle(cornerRadius: 8)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(
                                        suggestion.isRecommended ? StudioTheme.emerald.opacity(0.55) : StudioTheme.border,
                                        lineWidth: suggestion.isRecommended ? 1.3 : 1.0
                                    )
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                HStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Waiting for hardware input… Touch ANY button, knob, fader, pad, or hidden SysEx key on your controller!")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("Works with standard Notes & CCs, 14-bit faders, NRPNs, endless relative encoders, Program Changes, Aftertouch, and proprietary SysEx frames.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !vm.showSimulatedDeck {
                        Button("Open Simulated Deck") {
                            vm.showSimulatedDeck = true
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(10)
                .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(12)
        .background(
            LinearGradient(
                colors: [StudioTheme.violet.opacity(0.16), StudioTheme.panel],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .overlay(alignment: .bottom) {
            Rectangle().fill(StudioTheme.violet.opacity(0.45)).frame(height: 1.2)
        }
    }
}

private struct ResponseCurvePreview: View {
    let curve: ResponseCurve
    let invert: Bool

    var body: some View {
        Canvas { context, size in
            var path = Path()
            let steps = 40
            for i in 0...steps {
                let xFrac = Double(i) / Double(steps)
                let inT = invert ? (1.0 - xFrac) : xFrac
                let yFrac = curve.apply(inT)
                let pt = CGPoint(
                    x: CGFloat(xFrac) * size.width,
                    y: size.height - CGFloat(yFrac) * (size.height - 8) - 4
                )
                if i == 0 {
                    path.move(to: pt)
                } else {
                    path.addLine(to: pt)
                }
            }
            context.stroke(path, with: .color(StudioTheme.amber), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
        .frame(height: 52)
        .background(StudioTheme.background, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioTheme.border, lineWidth: 1))
    }
}
