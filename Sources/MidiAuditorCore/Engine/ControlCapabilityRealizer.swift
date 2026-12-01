import Foundation

public struct MappingSuggestion: Identifiable, Sendable, Equatable {
    public let id: String
    public let badge: String
    public let title: String
    public let explanation: String
    public let proposedRule: TranslationRule
    public let isRecommended: Bool

    public init(
        id: String,
        badge: String,
        title: String,
        explanation: String,
        proposedRule: TranslationRule,
        isRecommended: Bool
    ) {
        self.id = id
        self.badge = badge
        self.title = title
        self.explanation = explanation
        self.proposedRule = proposedRule
        self.isRecommended = isRecommended
    }
}

public struct LearnedCapabilityAnalysis: Sendable, Equatable {
    public let controlKey: String
    public let sourcePortName: String
    public let headline: String
    public let capabilitySummary: String
    public let hardwareSignature: String
    public let detectedCategory: InferredControlHardwareType
    public let eventCount: Int
    public let observedMin: Int
    public let observedMax: Int
    public let distinctValueCount: Int
    public let hasReleaseState: Bool
    public let hasAftertouch: Bool
    public let isUncommonControl: Bool
    public let confidenceNote: String
    public let suggestions: [MappingSuggestion]

    public var recommendedSuggestion: MappingSuggestion? {
        suggestions.first(where: \.isRecommended) ?? suggestions.first
    }
}

public final class ControlCapabilityRealizer {
    private enum LockedTarget {
        case note(sourceID: Int32, channel: UInt8, note: UInt16)
        case cc(sourceID: Int32, channel: UInt8, cc: UInt16)
        case cc14(sourceID: Int32, channel: UInt8, msb: UInt16)
        case nrpn(sourceID: Int32, channel: UInt8, param: UInt16)
        case rpn(sourceID: Int32, channel: UInt8, param: UInt16)
        case pitchBend(sourceID: Int32, channel: UInt8)
        case channelPressure(sourceID: Int32, channel: UInt8)
        case programChange(sourceID: Int32, channel: UInt8)
        case sysExFamily(sourceID: Int32, length: Int, prefixBytes: [UInt8], mfgName: String, mfgLen: Int)
    }

    private var lockedTarget: LockedTarget?
    private var capturedPackets: [MIDIPacketRecord] = []
    private var sysExFrames: [[UInt8]] = []
    public var lockToFirstControl: Bool = false
    public private(set) var lockGeneration: Int = 0

    public init() {}

    public func reset() {
        lockedTarget = nil
        capturedPackets.removeAll()
        sysExFrames.removeAll()
        lockGeneration = 0
    }

    /// Processes an incoming hardware MIDI packet during a Learn session and returns the updated capability analysis & mapping suggestions.
    public func ingest(
        _ packet: MIDIPacketRecord,
        existingRules: [TranslationRule] = [],
        preferredLabel: String? = nil
    ) -> LearnedCapabilityAnalysis? {
        guard packet.direction == .incoming, !packet.kind.isRealtimeNoise else {
            return nil
        }

        // Ignore bare NRPN/RPN address-select CCs (98..101); wait for the decoded .nrpn / .rpn data packet right behind it
        if packet.kind == .controlChange, let cc = packet.number, (98...101).contains(cc) {
            return nil
        }
        // Ignore Universal Identity Reply packets during control learn
        if packet.decodedIdentity != nil {
            return nil
        }

        if let current = lockedTarget {
            if let upgraded = checkUpgrade(current: current, incoming: packet) {
                lockedTarget = upgraded
                capturedPackets.append(packet)
            } else if matchesTarget(current, packet: packet) {
                capturedPackets.append(packet)
                if packet.kind == .sysEx {
                    sysExFrames.append(packet.rawBytes)
                }
            } else if !lockToFirstControl {
                // User intentionally touched a different physical control -> switch focus cleanly
                startNewLock(from: packet)
            } else {
                return nil
            }
        } else {
            startNewLock(from: packet)
        }

        guard let activeTarget = lockedTarget else { return nil }
        return buildAnalysis(target: activeTarget, existingRules: existingRules, preferredLabel: preferredLabel)
    }

    private func startNewLock(from packet: MIDIPacketRecord) {
        lockGeneration += 1
        capturedPackets = [packet]
        sysExFrames = packet.kind == .sysEx ? [packet.rawBytes] : []
        let src = packet.sourceUniqueID
        let ch = packet.channel ?? 1
        let num = packet.number ?? 0

        switch packet.kind {
        case .noteOn, .noteOff, .polyAftertouch:
            lockedTarget = .note(sourceID: src, channel: ch, note: num)
        case .controlChange:
            lockedTarget = .cc(sourceID: src, channel: ch, cc: num)
        case .cc14Bit:
            lockedTarget = .cc14(sourceID: src, channel: ch, msb: num)
        case .nrpn:
            lockedTarget = .nrpn(sourceID: src, channel: ch, param: num)
        case .rpn:
            lockedTarget = .rpn(sourceID: src, channel: ch, param: num)
        case .pitchBend:
            lockedTarget = .pitchBend(sourceID: src, channel: ch)
        case .channelPressure:
            lockedTarget = .channelPressure(sourceID: src, channel: ch)
        case .programChange:
            lockedTarget = .programChange(sourceID: src, channel: ch)
        case .sysEx:
            let payloadSlice: ArraySlice<UInt8> = packet.rawBytes.count >= 2
                ? packet.rawBytes[1..<(packet.rawBytes.last == 0xF7 ? packet.rawBytes.count - 1 : packet.rawBytes.count)]
                : []
            let (mfgName, mfgLen) = MIDINomenclature.manufacturerName(for: payloadSlice)
            // Lock on F0 + manufacturer ID + first command/model byte (leaving trailing value byte(s) free to vary)
            let safePrefixCount = min(max(1 + mfgLen, packet.rawBytes.count - 3), max(1, packet.rawBytes.count - 2))
            let prefix = Array(packet.rawBytes.prefix(safePrefixCount))
            lockedTarget = .sysExFamily(
                sourceID: src,
                length: packet.rawBytes.count,
                prefixBytes: prefix,
                mfgName: mfgName,
                mfgLen: mfgLen
            )
        default:
            lockedTarget = nil
        }
    }

    private func checkUpgrade(current: LockedTarget, incoming: MIDIPacketRecord) -> LockedTarget? {
        switch current {
        case let .cc(sourceID, channel, cc):
            guard incoming.sourceUniqueID == sourceID, (incoming.channel ?? 1) == channel else { return nil }
            // Upgrade CC 6 / CC 38 -> NRPN or RPN
            if (cc == 6 || cc == 38), incoming.kind == .nrpn, let param = incoming.number {
                return .nrpn(sourceID: sourceID, channel: channel, param: param)
            }
            if (cc == 6 || cc == 38), incoming.kind == .rpn, let param = incoming.number {
                return .rpn(sourceID: sourceID, channel: channel, param: param)
            }
            // Upgrade 7-bit CC (MSB or LSB) -> 14-bit High-Res CC pair
            if incoming.kind == .cc14Bit, let msb = incoming.number, (cc == msb || cc == msb + 32) {
                return .cc14(sourceID: sourceID, channel: channel, msb: msb)
            }
            return nil
        default:
            return nil
        }
    }

    private func matchesTarget(_ target: LockedTarget, packet: MIDIPacketRecord) -> Bool {
        let src = packet.sourceUniqueID
        let ch = packet.channel ?? 1
        switch target {
        case let .note(s, c, n):
            if s != src || c != ch { return false }
            if packet.kind == .channelPressure { return true }
            return (packet.kind == .noteOn || packet.kind == .noteOff || packet.kind == .polyAftertouch) && packet.number == n

        case let .cc(s, c, ccNum):
            guard s == src && c == ch && packet.kind == .controlChange, let n = packet.number else { return false }
            if n == ccNum { return true }
            if ccNum < 32 && n == ccNum + 32 { return true }
            return false

        case let .cc14(s, c, msb):
            if s != src || c != ch { return false }
            if packet.kind == .cc14Bit && packet.number == msb { return true }
            if packet.kind == .controlChange, let n = packet.number, (n == msb || n == msb + 32) { return true }
            return false

        case let .nrpn(s, c, param):
            if s != src || c != ch { return false }
            if packet.kind == .nrpn && packet.number == param { return true }
            if packet.kind == .controlChange, let n = packet.number, (n == 6 || n == 38) { return true }
            return false

        case let .rpn(s, c, param):
            if s != src || c != ch { return false }
            if packet.kind == .rpn && packet.number == param { return true }
            if packet.kind == .controlChange, let n = packet.number, (n == 6 || n == 38) { return true }
            return false

        case let .pitchBend(s, c):
            return s == src && c == ch && packet.kind == .pitchBend

        case let .channelPressure(s, c):
            return s == src && c == ch && packet.kind == .channelPressure

        case let .programChange(s, c):
            return s == src && c == ch && packet.kind == .programChange

        case let .sysExFamily(s, length, prefixBytes, _, _):
            guard s == src, packet.kind == .sysEx, packet.rawBytes.count == length else { return false }
            return Array(packet.rawBytes.prefix(prefixBytes.count)) == prefixBytes
        }
    }

    // MARK: - Intelligent Capability Realization & Suggestions

    private func buildAnalysis(
        target: LockedTarget,
        existingRules: [TranslationRule],
        preferredLabel: String?
    ) -> LearnedCapabilityAnalysis {
        let portName = capturedPackets.last?.portName ?? "MIDI Input"
        let nextCC = Self.nextAvailableCC(existingRules: existingRules, preferred: 20)
        let nextNote = Self.nextAvailableNote(existingRules: existingRules, preferred: 60)

        switch target {
        case let .sysExFamily(sourceID, _, _, mfgName, mfgLen):
            return analyzeSysExFamily(
                sourceID: sourceID,
                portName: portName,
                mfgName: mfgName,
                mfgLen: mfgLen,
                nextCC: nextCC,
                nextNote: nextNote,
                preferredLabel: preferredLabel
            )

        case let .note(sourceID, channel, noteNum):
            return analyzeNoteControl(
                sourceID: sourceID,
                portName: portName,
                channel: channel,
                noteNum: noteNum,
                nextCC: nextCC,
                nextNote: nextNote,
                preferredLabel: preferredLabel
            )

        case let .cc(sourceID, channel, ccNum):
            return analyzeCCControl(
                sourceID: sourceID,
                portName: portName,
                channel: channel,
                ccNum: ccNum,
                nextCC: nextCC,
                nextNote: nextNote,
                preferredLabel: preferredLabel
            )

        case let .cc14(sourceID, channel, msb):
            return analyzeHighRes14Bit(
                isNRPN: false,
                isRPN: false,
                sourceID: sourceID,
                portName: portName,
                channel: channel,
                address: msb,
                nextCC: nextCC,
                preferredLabel: preferredLabel
            )

        case let .nrpn(sourceID, channel, param):
            return analyzeHighRes14Bit(
                isNRPN: true,
                isRPN: false,
                sourceID: sourceID,
                portName: portName,
                channel: channel,
                address: param,
                nextCC: nextCC,
                preferredLabel: preferredLabel
            )

        case let .rpn(sourceID, channel, param):
            return analyzeHighRes14Bit(
                isNRPN: false,
                isRPN: true,
                sourceID: sourceID,
                portName: portName,
                channel: channel,
                address: param,
                nextCC: nextCC,
                preferredLabel: preferredLabel
            )

        case let .pitchBend(sourceID, channel):
            let vals = capturedPackets.map(\.value)
            let minV = vals.min() ?? -8192
            let maxV = vals.max() ?? 8191
            let modCC = Self.nextAvailableCC(existingRules: existingRules, preferred: 1)
            let label = preferredLabel ?? "Pitch / Jog Wheel"
            let s1 = MappingSuggestion(
                id: "pb_to_cc",
                badge: "RECOMMENDED",
                title: "Convert Wheel → Standard CC #\(modCC) (0–127)",
                explanation: "Translates 14-bit bipolar wheel movement into a universal 7-bit CC (Modulation / Filter) for plugins that don't MIDI-learn Pitch Bend.",
                proposedRule: TranslationRule(
                    name: "\(label) → CC \(modCC)",
                    sourceChannel: channel,
                    triggerKind: .pitchBend,
                    triggerNumber: 0,
                    transformMode: .directScale,
                    inputMin: -8192,
                    inputMax: 8191,
                    outputKind: .controlChange,
                    outputChannel: 1,
                    outputNumber: modCC
                ),
                isRecommended: true
            )
            let s2 = MappingSuggestion(
                id: "pb_upper_half",
                badge: "SPRING WHEEL",
                title: "Center-Up Unipolar Sweep (0 → +8191 → CC #\(nextCC))",
                explanation: "Maps only forward push above center (0…+8191) to 0–127 so spring-loaded return rests cleanly at 0.",
                proposedRule: TranslationRule(
                    name: "\(label) (Upper Throw) → CC \(nextCC)",
                    sourceChannel: channel,
                    triggerKind: .pitchBend,
                    triggerNumber: 0,
                    transformMode: .directScale,
                    inputMin: 0,
                    inputMax: 8191,
                    outputKind: .controlChange,
                    outputChannel: 1,
                    outputNumber: nextCC
                ),
                isRecommended: false
            )
            return LearnedCapabilityAnalysis(
                controlKey: "src:\(sourceID)|ch:\(channel)|pb",
                sourcePortName: portName,
                headline: "14-Bit Bipolar Pitch / Jog Wheel",
                capabilitySummary: "High-resolution bipolar wheel (-8192…+8191, center = 0). Ideal for converting into standard Modulation CC or unipolar filter sweeps.",
                hardwareSignature: "Ch \(channel) • Pitch Bend (0xE\(String(format: "%X", channel - 1)))",
                detectedCategory: .pitchOrJogWheel,
                eventCount: capturedPackets.count,
                observedMin: minV,
                observedMax: maxV,
                distinctValueCount: Set(vals).count,
                hasReleaseState: vals.contains(0),
                hasAftertouch: false,
                isUncommonControl: false,
                confidenceNote: "Move wheel through full throw to verify center return.",
                suggestions: [s1, s2]
            )

        case let .channelPressure(sourceID, channel):
            let vals = capturedPackets.map(\.value)
            let label = preferredLabel ?? "Aftertouch Strip"
            let s1 = MappingSuggestion(
                id: "at_to_cc",
                badge: "RECOMMENDED",
                title: "Map Pressure → Expression / Filter CC #\(nextCC)",
                explanation: "Converts channel pressure sensor data (0–127) into a standard continuous CC any synth parameter can learn.",
                proposedRule: TranslationRule(
                    name: "\(label) → CC \(nextCC)",
                    sourceChannel: channel,
                    triggerKind: .channelPressure,
                    transformMode: .directScale,
                    inputMin: 0,
                    inputMax: 127,
                    outputKind: .controlChange,
                    outputChannel: 1,
                    outputNumber: nextCC
                ),
                isRecommended: true
            )
            return LearnedCapabilityAnalysis(
                controlKey: "src:\(sourceID)|ch:\(channel)|cp",
                sourcePortName: portName,
                headline: "Monophonic Channel Pressure Sensor",
                capabilitySummary: "Continuous pressure sensor (0–127) that many DAWs hide from standard knob MIDI Learn.",
                hardwareSignature: "Ch \(channel) • Channel Pressure (0xD\(String(format: "%X", channel - 1)))",
                detectedCategory: .continuousFaderOrKnob,
                eventCount: capturedPackets.count,
                observedMin: vals.min() ?? 0,
                observedMax: vals.max() ?? 127,
                distinctValueCount: Set(vals).count,
                hasReleaseState: vals.contains(0),
                hasAftertouch: true,
                isUncommonControl: true,
                confidenceNote: "Pressure sensor captured.",
                suggestions: [s1]
            )

        case let .programChange(sourceID, channel):
            return analyzeProgramChangeControl(
                sourceID: sourceID,
                portName: portName,
                channel: channel,
                nextCC: nextCC,
                nextNote: nextNote,
                preferredLabel: preferredLabel
            )
        }
    }

    // MARK: - Program Selector Wheel & Patch Button Realizer

    private func analyzeProgramChangeControl(
        sourceID: Int32,
        portName: String,
        channel: UInt8,
        nextCC: UInt8,
        nextNote: UInt8,
        preferredLabel: String?
    ) -> LearnedCapabilityAnalysis {
        let vals = capturedPackets.map(\.value)
        let distinct = Set(vals)
        let minV = vals.min() ?? 1
        let maxV = vals.max() ?? 127
        let pcNum = UInt16(clamping: vals.last ?? 0)
        let inMin = distinct.contains(0) ? 0 : 1

        // 1. Check if user pressed a single fixed Program # button multiple times (identical Program # repeated, e.g. PC #5, PC #5)
        if vals.count >= 2 && distinct.count == 1 && minV > 1 && maxV < 127 {
            let btnLabel = preferredLabel ?? "Program #\(pcNum) Button"
            let s1 = MappingSuggestion(
                id: "pc_specific_pulse",
                badge: "RECOMMENDED (SINGLE PATCH)",
                title: "Specific Program #\(pcNum) → Note \(MIDINomenclature.noteName(nextNote)) Auto-Off Pulse",
                explanation: "Matches ONLY Program #\(pcNum) and emits Note On + automatic Note Off (90ms).",
                proposedRule: TranslationRule(
                    name: "\(btnLabel) → Note \(MIDINomenclature.noteName(nextNote))",
                    sourceChannel: channel,
                    triggerKind: .programChangeSpecific,
                    triggerNumber: pcNum,
                    transformMode: .oneShotPulse,
                    outputKind: .note,
                    outputChannel: 1,
                    outputNumber: nextNote
                ),
                isRecommended: true
            )
            let s2 = MappingSuggestion(
                id: "pc_specific_toggle",
                badge: "LATCHING TOGGLE",
                title: "Specific Program #\(pcNum) → Toggle CC #\(nextCC) (0 ↔ 127)",
                explanation: "Flips CC #\(nextCC) On/Off each time Program #\(pcNum) is pressed.",
                proposedRule: TranslationRule(
                    name: "\(btnLabel) → Toggle CC \(nextCC)",
                    sourceChannel: channel,
                    triggerKind: .programChangeSpecific,
                    triggerNumber: pcNum,
                    transformMode: .momentaryToToggle,
                    outputKind: .controlChange,
                    outputChannel: 1,
                    outputNumber: nextCC
                ),
                isRecommended: false
            )
            let s3 = MappingSuggestion(
                id: "pc_fallback_wheel",
                badge: "WHEEL STREAM",
                title: "Treat as Program Wheel (\(inMin)–127 → CC #\(nextCC))",
                explanation: "Maps all Program Change values on Ch \(channel) continuously to CC #\(nextCC).",
                proposedRule: TranslationRule(
                    name: "Program Wheel → CC \(nextCC)",
                    sourceChannel: channel,
                    triggerKind: .programChange,
                    transformMode: .directScale,
                    inputMin: inMin,
                    inputMax: 127,
                    outputKind: .controlChange,
                    outputChannel: 1,
                    outputNumber: nextCC
                ),
                isRecommended: false
            )

            return LearnedCapabilityAnalysis(
                controlKey: "src:\(sourceID)|ch:\(channel)|pc",
                sourcePortName: portName,
                headline: "Single Patch Button (Ch \(channel) Program #\(pcNum))",
                capabilitySummary: "Repeatedly emitted identical Program Change #\(pcNum) across \(vals.count) presses.",
                hardwareSignature: "Ch \(channel) • Specific Program #\(pcNum)",
                detectedCategory: .programSelector,
                eventCount: vals.count,
                observedMin: minV,
                observedMax: maxV,
                distinctValueCount: 1,
                hasReleaseState: false,
                hasAftertouch: false,
                isUncommonControl: true,
                confidenceNote: "Confirmed single Program # button.",
                suggestions: [s1, s2, s3]
            )
        }

        // 2. Check if a Program Wheel sends 2's Complement relative ticks (only 1..6 CW and 122..127 CCW with repeated identical deltas)
        let repeatedPairs = zip(vals, vals.dropFirst()).filter { $0 == $1 }.count
        let looksRelativeTwosComp = vals.count >= 4
            && !distinct.contains(0)
            && distinct.allSatisfy { ($0 >= 1 && $0 <= 6) || ($0 >= 122 && $0 <= 127) }
            && distinct.contains(where: { $0 <= 6 })
            && distinct.contains(where: { $0 >= 122 })
            && repeatedPairs >= 2

        let wheelLabel = preferredLabel ?? "Program Wheel"

        if looksRelativeTwosComp {
            let sRel = MappingSuggestion(
                id: "pc_rel_twos",
                badge: "RECOMMENDED (RELATIVE JOG)",
                title: "Relative Program Jog → Virtual Absolute CC #\(nextCC) (0–127)",
                explanation: "Accumulates relative CW (1) and CCW (127) Program ticks into a smooth 0–127 CC.",
                proposedRule: TranslationRule(
                    name: "\(wheelLabel) (Rel → CC \(nextCC))",
                    sourceChannel: channel,
                    triggerKind: .programChange,
                    transformMode: .relativeTwosCompToAbsolute,
                    relativeSensitivity: 1.0,
                    outputKind: .controlChange,
                    outputChannel: 1,
                    outputNumber: nextCC
                ),
                isRecommended: true
            )
            let sScale = MappingSuggestion(
                id: "pc_direct_scale_alt",
                badge: "DIRECT 1–127",
                title: "Direct Scale Program (\(inMin)–127) → CC #\(nextCC) (0–127)",
                explanation: "Directly translates Program value \(inMin)…127 to CC value 0…127.",
                proposedRule: TranslationRule(
                    name: "\(wheelLabel) → CC \(nextCC)",
                    sourceChannel: channel,
                    triggerKind: .programChange,
                    transformMode: .directScale,
                    inputMin: inMin,
                    inputMax: 127,
                    outputKind: .controlChange,
                    outputChannel: 1,
                    outputNumber: nextCC
                ),
                isRecommended: false
            )
            return LearnedCapabilityAnalysis(
                controlKey: "src:\(sourceID)|ch:\(channel)|pc",
                sourcePortName: portName,
                headline: "Relative Program Jog Wheel (Ch \(channel))",
                capabilitySummary: "Emits relative CW/CCW ticks over Program Change instead of standard CCs.",
                hardwareSignature: "Ch \(channel) • Program Change Stream (0xC\(String(format: "%X", channel - 1)))",
                detectedCategory: .programEncoderWheel,
                eventCount: vals.count,
                observedMin: minV,
                observedMax: maxV,
                distinctValueCount: distinct.count,
                hasReleaseState: false,
                hasAftertouch: false,
                isUncommonControl: true,
                confidenceNote: "Relative Program Change encoder detected.",
                suggestions: [sRel, sScale]
            )
        }

        // 3. Program Selector Wheel / Stepped Value Stream (0–127 or 1–127)!
        let s1 = MappingSuggestion(
            id: "pc_wheel_direct_cc",
            badge: "RECOMMENDED (DIRECT CC)",
            title: "Program Wheel (\(inMin)–127) → Standard CC #\(nextCC) (0–127)",
            explanation: "Captures ALL Program Change values on Ch \(channel) (\(inMin)…127) as a single continuous control and translates them directly to CC #\(nextCC) (0–127).",
            proposedRule: TranslationRule(
                name: "\(wheelLabel) → CC \(nextCC)",
                sourceChannel: channel,
                triggerKind: .programChange,
                triggerNumber: 0,
                transformMode: .directScale,
                inputMin: inMin,
                inputMax: 127,
                outputKind: .controlChange,
                outputChannel: 1,
                outputNumber: nextCC
            ),
            isRecommended: true
        )

        let s2 = MappingSuggestion(
            id: "pc_wheel_wrapsafe_jog",
            badge: "ENDLESS / WRAP-SAFE JOG",
            title: "Wrap-Safe Endless Jog → Smooth CC #\(nextCC) (0–127, Adjustable Speed)",
            explanation: "Tracks +1 / -1 wheel rotation steps (even unwrapping 127 ↔ \(inMin) wrap-around!) so your DAW CC never jumps when spinning past 127 or \(inMin).",
            proposedRule: TranslationRule(
                name: "\(wheelLabel) (Jog → CC \(nextCC))",
                sourceChannel: channel,
                triggerKind: .programChange,
                triggerNumber: 0,
                transformMode: .stepCounterJogToAbsolute,
                inputMin: inMin,
                inputMax: 127,
                relativeSensitivity: 1.0,
                outputKind: .controlChange,
                outputChannel: 1,
                outputNumber: nextCC
            ),
            isRecommended: false
        )

        let s3: MappingSuggestion
        if vals.count == 1 {
            s3 = MappingSuggestion(
                id: "pc_single_btn_opt",
                badge: "SINGLE PATCH BUTTON",
                title: "Map Only Program #\(pcNum) as Individual Button → Note \(MIDINomenclature.noteName(nextNote))",
                explanation: "Use this only if #\(pcNum) is a dedicated patch button rather than a spinning Program Selector wheel.",
                proposedRule: TranslationRule(
                    name: "Program #\(pcNum) → Note \(MIDINomenclature.noteName(nextNote))",
                    sourceChannel: channel,
                    triggerKind: .programChangeSpecific,
                    triggerNumber: pcNum,
                    transformMode: .oneShotPulse,
                    outputKind: .note,
                    outputChannel: 1,
                    outputNumber: nextNote
                ),
                isRecommended: false
            )
        } else {
            s3 = MappingSuggestion(
                id: "pc_wheel_pitchbend",
                badge: "PITCH / SCRUB WHEEL",
                title: "Program Wheel (\(inMin)–127) → Smooth 14-Bit Pitch Bend",
                explanation: "Translates the Program Selector wheel across full Pitch Bend range (-8192…+8191).",
                proposedRule: TranslationRule(
                    name: "\(wheelLabel) → Pitch Bend",
                    sourceChannel: channel,
                    triggerKind: .programChange,
                    triggerNumber: 0,
                    transformMode: .directScale,
                    inputMin: inMin,
                    inputMax: 127,
                    outputKind: .pitchBend,
                    outputChannel: 1,
                    outputNumber: 0
                ),
                isRecommended: false
            )
        }

        return LearnedCapabilityAnalysis(
            controlKey: "src:\(sourceID)|ch:\(channel)|pc",
            sourcePortName: portName,
            headline: distinct.count >= 2
                ? "Program Selector Jog Wheel / Dial (Ch \(channel), \(inMin)–127)"
                : "Program Change Control (Ch \(channel), Current #\(pcNum))",
            capabilitySummary: "Spinning a Program Selector wheel sends Program Change numbers (\(inMin)…127) instead of CCs, causing DAWs to treat every notch as a separate patch button. Translating the stream to CC #\(nextCC) turns the whole wheel into one smooth knob!",
            hardwareSignature: "Ch \(channel) • Program Change Stream (0xC\(String(format: "%X", channel - 1)), Observed \(minV)…\(maxV))",
            detectedCategory: distinct.count >= 2 ? .programEncoderWheel : .programSelector,
            eventCount: vals.count,
            observedMin: minV,
            observedMax: maxV,
            distinctValueCount: distinct.count,
            hasReleaseState: false,
            hasAftertouch: false,
            isUncommonControl: true,
            confidenceNote: distinct.count >= 2
                ? "Program Selector Wheel confirmed (\(distinct.count) steps seen, span \(minV)…\(maxV))."
                : "Spin wheel another click to confirm range (1–127 vs 0–127), or apply immediately!",
            suggestions: [s1, s2, s3]
        )
    }

    // MARK: - SysEx Capability Realizer

    private func analyzeSysExFamily(
        sourceID: Int32,
        portName: String,
        mfgName: String,
        mfgLen: Int,
        nextCC: UInt8,
        nextNote: UInt8,
        preferredLabel: String?
    ) -> LearnedCapabilityAnalysis {
        let template = sysExFrames.last ?? []
        let count = template.count

        // Find all byte positions that changed across captured frames in this Learn session
        var varyingIndices: [Int] = []
        var spanByIndex: [Int: (min: Int, max: Int, distinct: Set<Int>)] = [:]

        if sysExFrames.count >= 2 {
            for idx in 1..<max(1, count - 1) {
                var vals = Set<Int>()
                var minB = 255
                var maxB = 0
                for frame in sysExFrames where idx < frame.count {
                    let v = Int(frame[idx])
                    vals.insert(v)
                    minB = min(minB, v)
                    maxB = max(maxB, v)
                }
                if vals.count > 1 {
                    varyingIndices.append(idx)
                    spanByIndex[idx] = (minB, maxB, vals)
                }
            }
        }

        // Case 1: Multiple frames captured & NO byte changed -> Confirmed One-Shot Stateless SysEx Button!
        if sysExFrames.count >= 2 && varyingIndices.isEmpty {
            let exactPattern = template.map { String(format: "%02X", $0) }.joined(separator: " ")
            let label = preferredLabel ?? "\(mfgName) SysEx Trigger"

            let s1 = MappingSuggestion(
                id: "sysex_oneshot_pulse",
                badge: "RECOMMENDED",
                title: "One-Shot Note Pulse → \(MIDINomenclature.noteName(nextNote)) (#\(nextNote), Auto-Off)",
                explanation: "This SysEx button sends the exact same bytes on every press and nothing on release. One-Shot Pulse emits Note On + automatic Note Off (90ms) so DAW pads & MIDI Learn work cleanly.",
                proposedRule: TranslationRule(
                    name: "\(label) → Note \(MIDINomenclature.noteName(nextNote)) Pulse",
                    sourceChannel: nil,
                    triggerKind: .sysExPattern,
                    sysExPattern: exactPattern,
                    sysExValueByteIndex: nil,
                    transformMode: .oneShotPulse,
                    outputKind: .note,
                    outputChannel: 1,
                    outputNumber: nextNote
                ),
                isRecommended: true
            )
            let s2 = MappingSuggestion(
                id: "sysex_oneshot_toggle",
                badge: "LATCHING SWITCH",
                title: "Latching Toggle Switch → CC #\(nextCC) (0 ↔ 127)",
                explanation: "Flips CC #\(nextCC) between 127 (On) and 0 (Off) each time this SysEx command arrives.",
                proposedRule: TranslationRule(
                    name: "\(label) → Toggle CC \(nextCC)",
                    sourceChannel: nil,
                    triggerKind: .sysExPattern,
                    sysExPattern: exactPattern,
                    sysExValueByteIndex: nil,
                    transformMode: .momentaryToToggle,
                    outputKind: .controlChange,
                    outputChannel: 1,
                    outputNumber: nextCC
                ),
                isRecommended: false
            )

            return LearnedCapabilityAnalysis(
                controlKey: "src:\(sourceID)|sysex:\(exactPattern)",
                sourcePortName: portName,
                headline: "Stateless One-Shot SysEx Button (\(mfgName))",
                capabilitySummary: "Confirmed stateless \(count)-byte SysEx command — sends identical bytes on press with no release packet. Invisible to standard DAWs unless translated via Pulse or Toggle.",
                hardwareSignature: exactPattern,
                detectedCategory: .sysExProprietaryControl,
                eventCount: sysExFrames.count,
                observedMin: 127,
                observedMax: 127,
                distinctValueCount: 1,
                hasReleaseState: false,
                hasAftertouch: false,
                isUncommonControl: true,
                confidenceNote: "Confirmed stateless SysEx trigger across \(sysExFrames.count) presses.",
                suggestions: [s1, s2]
            )
        }

        // Case 2: Only 1 SysEx frame seen so far (user may still be holding the button down, OR it's a 1-shot button!)
        if varyingIndices.isEmpty {
            let candidateIdx = count - 2
            let hasPlausibleStateByte = (candidateIdx > mfgLen && candidateIdx > 0 && (template[candidateIdx] == 0x7F || template[candidateIdx] == 0x00 || template[candidateIdx] == 0x01))
            let wildcardPattern = template.enumerated().map { idx, b in
                (hasPlausibleStateByte && idx == candidateIdx) ? "XX" : String(format: "%02X", b)
            }.joined(separator: " ")
            let exactPattern = template.map { String(format: "%02X", $0) }.joined(separator: " ")
            let label = preferredLabel ?? "\(mfgName) Hidden SysEx"

            var suggestions: [MappingSuggestion] = []
            if hasPlausibleStateByte {
                suggestions.append(MappingSuggestion(
                    id: "sysex_tentative_gate",
                    badge: "RECOMMENDED (IF PRESS/RELEASE)",
                    title: "Momentary Note \(MIDINomenclature.noteName(nextNote)) (#\(nextNote)) via Wildcard Byte [\(candidateIdx)]",
                    explanation: "Byte [\(candidateIdx)] is 0x\(String(format: "%02X", template[candidateIdx])). Release the button now to confirm 0x00 release state, or map immediately!",
                    proposedRule: TranslationRule(
                        name: "\(label) → Note \(MIDINomenclature.noteName(nextNote))",
                        sourceChannel: nil,
                        triggerKind: .sysExPattern,
                        sysExPattern: wildcardPattern,
                        sysExValueByteIndex: candidateIdx,
                        transformMode: .fixedButtonGate,
                        outputKind: .note,
                        outputChannel: 1,
                        outputNumber: nextNote
                    ),
                    isRecommended: true
                ))
            }

            suggestions.append(MappingSuggestion(
                id: "sysex_single_pulse",
                badge: hasPlausibleStateByte ? "IF NO RELEASE FRAME" : "RECOMMENDED",
                title: "One-Shot Note Pulse → \(MIDINomenclature.noteName(nextNote)) (Auto-Off 90ms)",
                explanation: "Matches exact SysEx frame and emits Note On + automatic Note Off so it never sticks even if hardware sends nothing on release.",
                proposedRule: TranslationRule(
                    name: "\(label) → Pulse Note \(MIDINomenclature.noteName(nextNote))",
                    sourceChannel: nil,
                    triggerKind: .sysExPattern,
                    sysExPattern: exactPattern,
                    sysExValueByteIndex: nil,
                    transformMode: .oneShotPulse,
                    outputKind: .note,
                    outputChannel: 1,
                    outputNumber: nextNote
                ),
                isRecommended: !hasPlausibleStateByte
            ))

            suggestions.append(MappingSuggestion(
                id: "sysex_single_toggle",
                badge: "LATCHING TOGGLE",
                title: "Toggle Switch → CC #\(nextCC) (0 ↔ 127)",
                explanation: "Toggles CC #\(nextCC) On/Off each press.",
                proposedRule: TranslationRule(
                    name: "\(label) → Toggle CC \(nextCC)",
                    sourceChannel: nil,
                    triggerKind: .sysExPattern,
                    sysExPattern: hasPlausibleStateByte ? wildcardPattern : exactPattern,
                    sysExValueByteIndex: hasPlausibleStateByte ? candidateIdx : nil,
                    transformMode: .momentaryToToggle,
                    outputKind: .controlChange,
                    outputChannel: 1,
                    outputNumber: nextCC
                ),
                isRecommended: false
            ))

            let val = hasPlausibleStateByte ? Int(template[candidateIdx]) : 127
            return LearnedCapabilityAnalysis(
                controlKey: "src:\(sourceID)|sysex:\(wildcardPattern)",
                sourcePortName: portName,
                headline: "Proprietary SysEx Function (\(mfgName), \(count) Bytes)",
                capabilitySummary: "Captured raw System Exclusive frame invisible to normal DAW MIDI Learn.",
                hardwareSignature: hasPlausibleStateByte ? wildcardPattern : exactPattern,
                detectedCategory: .sysExProprietaryControl,
                eventCount: 1,
                observedMin: val,
                observedMax: val,
                distinctValueCount: 1,
                hasReleaseState: false,
                hasAftertouch: false,
                isUncommonControl: true,
                confidenceNote: "Release button (or move slider / press again) to auto-detect dynamic release or continuous value bytes!",
                suggestions: suggestions
            )
        }

        // Case 3: Dynamic byte(s) detected across SysEx frames!
        // Choose the dynamic index with the widest numeric span as the primary value byte
        let primaryIdx = varyingIndices.max { lhs, rhs in
            let spanL = (spanByIndex[lhs]?.max ?? 0) - (spanByIndex[lhs]?.min ?? 0)
            let spanR = (spanByIndex[rhs]?.max ?? 0) - (spanByIndex[rhs]?.min ?? 0)
            return spanL < spanR
        } ?? varyingIndices[0]

        let stats = spanByIndex[primaryIdx] ?? (min: 0, max: 127, distinct: [0, 127])
        let varyingSet = Set(varyingIndices)
        let wildcardPattern = template.enumerated().map { idx, b in
            varyingSet.contains(idx) ? "XX" : String(format: "%02X", b)
        }.joined(separator: " ")

        let isContinuousStrip = stats.distinct.count >= 3
        let label = preferredLabel ?? "\(mfgName) SysEx [Byte \(primaryIdx)]"

        if isContinuousStrip {
            let s1 = MappingSuggestion(
                id: "sysex_cont_cc",
                badge: "RECOMMENDED",
                title: "Continuous Standard CC #\(nextCC) (0–127)",
                explanation: "Extracts dynamic SysEx byte [\(primaryIdx)] (\(stats.min)…\(stats.max)) and scales smoothly to standard CC #\(nextCC).",
                proposedRule: TranslationRule(
                    name: "\(label) → CC \(nextCC)",
                    sourceChannel: nil,
                    triggerKind: .sysExPattern,
                    sysExPattern: wildcardPattern,
                    sysExValueByteIndex: primaryIdx,
                    transformMode: .directScale,
                    inputMin: min(stats.min, 0),
                    inputMax: max(stats.max, 127),
                    outputKind: .controlChange,
                    outputChannel: 1,
                    outputNumber: nextCC
                ),
                isRecommended: true
            )
            let s2 = MappingSuggestion(
                id: "sysex_cont_pb",
                badge: "PITCH / STRIP",
                title: "Smooth Pitch Bend (-8192…+8191)",
                explanation: "Turns this proprietary SysEx touch strip/slider into standard Pitch Bend.",
                proposedRule: TranslationRule(
                    name: "\(label) → Pitch Bend",
                    sourceChannel: nil,
                    triggerKind: .sysExPattern,
                    sysExPattern: wildcardPattern,
                    sysExValueByteIndex: primaryIdx,
                    transformMode: .directScale,
                    inputMin: min(stats.min, 0),
                    inputMax: max(stats.max, 127),
                    outputKind: .pitchBend,
                    outputChannel: 1,
                    outputNumber: 0
                ),
                isRecommended: false
            )

            return LearnedCapabilityAnalysis(
                controlKey: "src:\(sourceID)|sysex:\(wildcardPattern)",
                sourcePortName: portName,
                headline: "Continuous Proprietary SysEx Strip / Fader (\(mfgName))",
                capabilitySummary: "Byte [\(primaryIdx)] varies continuously (\(stats.distinct.count) distinct positions seen, \(stats.min)…\(stats.max)) inside a \(count)-byte SysEx frame.",
                hardwareSignature: "\(wildcardPattern)  •  Value @ Byte [\(primaryIdx)]",
                detectedCategory: .sysExProprietaryControl,
                eventCount: sysExFrames.count,
                observedMin: stats.min,
                observedMax: stats.max,
                distinctValueCount: stats.distinct.count,
                hasReleaseState: stats.distinct.contains(0),
                hasAftertouch: false,
                isUncommonControl: true,
                confidenceNote: "Continuous SysEx control confirmed! Sweep end-to-end to verify full min/max range.",
                suggestions: [s1, s2]
            )
        } else {
            // Confirmed 2-state press/release SysEx switch!
            let s1 = MappingSuggestion(
                id: "sysex_2state_note",
                badge: "RECOMMENDED",
                title: "Standard Momentary Note \(MIDINomenclature.noteName(nextNote)) (#\(nextNote))",
                explanation: "Converts SysEx byte [\(primaryIdx)] (\(stats.max) press / \(stats.min) release) into clean Note On & Note Off for universal DAW compatibility.",
                proposedRule: TranslationRule(
                    name: "\(label) → Note \(MIDINomenclature.noteName(nextNote))",
                    sourceChannel: nil,
                    triggerKind: .sysExPattern,
                    sysExPattern: wildcardPattern,
                    sysExValueByteIndex: primaryIdx,
                    transformMode: .fixedButtonGate,
                    inputMin: stats.min,
                    inputMax: stats.max,
                    outputKind: .note,
                    outputChannel: 1,
                    outputNumber: nextNote
                ),
                isRecommended: true
            )
            let s2 = MappingSuggestion(
                id: "sysex_2state_cc_gate",
                badge: "MODIFIER / SUSTAIN",
                title: "Momentary CC Gate → CC #\(nextCC) (127 Held / 0 Released)",
                explanation: "Ideal for mapping hidden Shift/Mode buttons into a DAW modifier or Sustain CC.",
                proposedRule: TranslationRule(
                    name: "\(label) → Gate CC \(nextCC)",
                    sourceChannel: nil,
                    triggerKind: .sysExPattern,
                    sysExPattern: wildcardPattern,
                    sysExValueByteIndex: primaryIdx,
                    transformMode: .fixedButtonGate,
                    inputMin: stats.min,
                    inputMax: stats.max,
                    outputKind: .controlChange,
                    outputChannel: 1,
                    outputNumber: nextCC
                ),
                isRecommended: false
            )
            let s3 = MappingSuggestion(
                id: "sysex_2state_toggle",
                badge: "LATCHING TOGGLE",
                title: "Convert Momentary → Latching Toggle CC #\(nextCC) (0 ↔ 127)",
                explanation: "Flips between On (127) and Off (0) on each press while ignoring button release.",
                proposedRule: TranslationRule(
                    name: "\(label) → Toggle CC \(nextCC)",
                    sourceChannel: nil,
                    triggerKind: .sysExPattern,
                    sysExPattern: wildcardPattern,
                    sysExValueByteIndex: primaryIdx,
                    transformMode: .momentaryToToggle,
                    inputMin: stats.min,
                    inputMax: stats.max,
                    outputKind: .controlChange,
                    outputChannel: 1,
                    outputNumber: nextCC
                ),
                isRecommended: false
            )

            return LearnedCapabilityAnalysis(
                controlKey: "src:\(sourceID)|sysex:\(wildcardPattern)",
                sourcePortName: portName,
                headline: "2-State Hidden SysEx Momentary Switch (\(mfgName))",
                capabilitySummary: "Confirmed press & release SysEx switch! Byte [\(primaryIdx)] switches cleanly between \(stats.max) (Pressed) and \(stats.min) (Released).",
                hardwareSignature: "\(wildcardPattern)  •  State @ Byte [\(primaryIdx)]",
                detectedCategory: .sysExProprietaryControl,
                eventCount: sysExFrames.count,
                observedMin: stats.min,
                observedMax: stats.max,
                distinctValueCount: stats.distinct.count,
                hasReleaseState: true,
                hasAftertouch: false,
                isUncommonControl: true,
                confidenceNote: "High confidence — both press and release SysEx states verified.",
                suggestions: [s1, s2, s3]
            )
        }
    }

    // MARK: - Note / Pad Capability Realizer

    private func analyzeNoteControl(
        sourceID: Int32,
        portName: String,
        channel: UInt8,
        noteNum: UInt16,
        nextCC: UInt8,
        nextNote: UInt8,
        preferredLabel: String?
    ) -> LearnedCapabilityAnalysis {
        let noteByte = UInt8(clamping: noteNum)
        let noteName = MIDINomenclature.noteName(noteByte)
        let nonZeroVelocities = capturedPackets.filter { $0.kind == .noteOn && $0.value > 0 }.map(\.value)
        let hasRelease = capturedPackets.contains { $0.kind == .noteOff || ($0.kind == .noteOn && $0.value == 0) }
        let hasPolyAT = capturedPackets.contains { $0.kind == .polyAftertouch }
        let hasChAT = capturedPackets.contains { $0.kind == .channelPressure }
        let hasAT = hasPolyAT || hasChAT

        let isVelocitySensitive = hasAT
            || Set(nonZeroVelocities).count >= 2
            || (nonZeroVelocities.first.map { $0 > 1 && $0 < 127 } ?? false)

        let minV = capturedPackets.map(\.value).min() ?? 0
        let maxV = capturedPackets.map(\.value).max() ?? 127
        let label = preferredLabel ?? "Pad \(noteName)"
        let outNote = channel == 1 ? nextNote : noteByte

        if isVelocitySensitive {
            var suggestions: [MappingSuggestion] = [
                MappingSuggestion(
                    id: "pad_vel_note",
                    badge: "RECOMMENDED",
                    title: "Expressive Velocity Note → Ch 1 \(MIDINomenclature.noteName(outNote)) (#\(outNote))",
                    explanation: "Preserves full dynamic hit velocity (observed \(nonZeroVelocities.min() ?? 1)…\(nonZeroVelocities.max() ?? 127)) with punchy logarithmic response option.",
                    proposedRule: TranslationRule(
                        name: "\(label) → Ch 1 \(MIDINomenclature.noteName(outNote))",
                        sourceChannel: channel,
                        triggerKind: .note,
                        triggerNumber: noteNum,
                        transformMode: .directScale,
                        inputMin: 0,
                        inputMax: 127,
                        curve: .linear,
                        outputKind: .note,
                        outputChannel: 1,
                        outputNumber: outNote
                    ),
                    isRecommended: true
                ),
                MappingSuggestion(
                    id: "pad_fixed_127",
                    badge: "FULL LEVEL 127",
                    title: "Fixed Full-Velocity Trigger (Locks Hit Velocity to 127)",
                    explanation: "Converts soft and hard hits alike into consistent full-level 127 triggers for clip launching or keyswitches.",
                    proposedRule: TranslationRule(
                        name: "\(label) (Full Level 127)",
                        sourceChannel: channel,
                        triggerKind: .note,
                        triggerNumber: noteNum,
                        transformMode: .fixedButtonGate,
                        outputKind: .note,
                        outputChannel: 1,
                        outputNumber: outNote
                    ),
                    isRecommended: false
                ),
                MappingSuggestion(
                    id: "pad_toggle_cc",
                    badge: "LATCHING TOGGLE",
                    title: "Turn Pad into Latching Toggle → CC #\(nextCC) (0 ↔ 127)",
                    explanation: "Each hit toggles CC #\(nextCC) On/Off (great for Effect Bypass or Mute buttons).",
                    proposedRule: TranslationRule(
                        name: "\(label) → Toggle CC \(nextCC)",
                        sourceChannel: channel,
                        triggerKind: .note,
                        triggerNumber: noteNum,
                        transformMode: .momentaryToToggle,
                        outputKind: .controlChange,
                        outputChannel: 1,
                        outputNumber: nextCC
                    ),
                    isRecommended: false
                )
            ]

            if hasPolyAT {
                suggestions.insert(
                    MappingSuggestion(
                        id: "pad_polyat_cc",
                        badge: "AFTERTOUCH EXPRESSIVE",
                        title: "Map Per-Pad Pressure (Poly Aftertouch) → CC #\(nextCC)",
                        explanation: "Detected per-pad pressure sensor! Routes pad press pressure continuously to CC #\(nextCC) so synths without Poly AT can modulate filter/timbre.",
                        proposedRule: TranslationRule(
                            name: "\(label) Pressure → CC \(nextCC)",
                            sourceChannel: channel,
                            triggerKind: .polyAftertouch,
                            triggerNumber: noteNum,
                            transformMode: .directScale,
                            inputMin: 0,
                            inputMax: 127,
                            outputKind: .controlChange,
                            outputChannel: 1,
                            outputNumber: nextCC
                        ),
                        isRecommended: false
                    ),
                    at: 1
                )
            }

            return LearnedCapabilityAnalysis(
                controlKey: "src:\(sourceID)|ch:\(channel)|note:\(noteNum)",
                sourcePortName: portName,
                headline: hasAT ? "Velocity + Aftertouch Expressive Pad (\(noteName))" : "Velocity-Sensitive Pad / Key (\(noteName))",
                capabilitySummary: "Hardware measures strike velocity\(hasAT ? " AND continuous finger pressure (Aftertouch)" : "") on Ch \(channel) Note #\(noteNum).",
                hardwareSignature: "Ch \(channel) • Note \(noteNum) (\(noteName))\(hasPolyAT ? " + Poly AT" : "")",
                detectedCategory: .velocityPad,
                eventCount: capturedPackets.count,
                observedMin: minV,
                observedMax: maxV,
                distinctValueCount: Set(capturedPackets.map(\.value)).count,
                hasReleaseState: hasRelease,
                hasAftertouch: hasAT,
                isUncommonControl: channel != 1 || hasPolyAT,
                confidenceNote: hasRelease ? "Dynamic velocity & release verified." : "Tap softly and firmly to test full velocity curve.",
                suggestions: suggestions
            )
        } else {
            // Binary Note Button (Fixed 127 / 0)
            let s1 = MappingSuggestion(
                id: "btn_note_to_toggle",
                badge: "RECOMMENDED",
                title: "Convert Momentary Button → Latching Toggle CC #\(nextCC)",
                explanation: "Turns this binary momentary switch (127/0) into a latching On/Off toggle CC.",
                proposedRule: TranslationRule(
                    name: "\(label) → Toggle CC \(nextCC)",
                    sourceChannel: channel,
                    triggerKind: .note,
                    triggerNumber: noteNum,
                    transformMode: .momentaryToToggle,
                    outputKind: .controlChange,
                    outputChannel: 1,
                    outputNumber: nextCC
                ),
                isRecommended: true
            )
            let s2 = MappingSuggestion(
                id: "btn_note_to_cc_gate",
                badge: "MOMENTARY CC",
                title: "Momentary CC Gate → Ch 1 CC #\(nextCC) (127 Held / 0 Released)",
                explanation: "Converts Note button into a clean momentary CC gate (e.g. Sustain, Stutter, Talkback).",
                proposedRule: TranslationRule(
                    name: "\(label) → Momentary CC \(nextCC)",
                    sourceChannel: channel,
                    triggerKind: .note,
                    triggerNumber: noteNum,
                    transformMode: .fixedButtonGate,
                    outputKind: .controlChange,
                    outputChannel: 1,
                    outputNumber: nextCC
                ),
                isRecommended: false
            )
            let s3 = MappingSuggestion(
                id: "btn_note_remap",
                badge: "NOTE REMAP",
                title: "Remap to Ch 1 Note \(MIDINomenclature.noteName(outNote)) (#\(outNote))",
                explanation: "Consolidates Ch \(channel) Note #\(noteNum) onto clean Channel 1 Note #\(outNote).",
                proposedRule: TranslationRule(
                    name: "\(label) → Ch 1 \(MIDINomenclature.noteName(outNote))",
                    sourceChannel: channel,
                    triggerKind: .note,
                    triggerNumber: noteNum,
                    transformMode: .fixedButtonGate,
                    outputKind: .note,
                    outputChannel: 1,
                    outputNumber: outNote
                ),
                isRecommended: false
            )

            return LearnedCapabilityAnalysis(
                controlKey: "src:\(sourceID)|ch:\(channel)|note:\(noteNum)",
                sourcePortName: portName,
                headline: "Binary Momentary Switch (Note \(noteName))",
                capabilitySummary: "Fixed-velocity hardware switch (sends 127 on press\(hasRelease ? ", 0 on release" : "")). Great for toggling effects, transport, or momentary gates.",
                hardwareSignature: "Ch \(channel) • Note \(noteNum) (\(noteName))",
                detectedCategory: .momentaryButton,
                eventCount: capturedPackets.count,
                observedMin: minV,
                observedMax: maxV,
                distinctValueCount: Set(capturedPackets.map(\.value)).count,
                hasReleaseState: hasRelease,
                hasAftertouch: false,
                isUncommonControl: channel > 1,
                confidenceNote: hasRelease ? "Binary switch press & release verified." : "Release button to confirm momentary vs latching behavior.",
                suggestions: [s1, s2, s3]
            )
        }
    }

    // MARK: - 7-Bit CC (Relative Encoder vs Button vs Continuous Pot) Realizer

    private func analyzeCCControl(
        sourceID: Int32,
        portName: String,
        channel: UInt8,
        ccNum: UInt16,
        nextCC: UInt8,
        nextNote: UInt8,
        preferredLabel: String?
    ) -> LearnedCapabilityAnalysis {
        let ccByte = UInt8(clamping: ccNum)
        let vals = capturedPackets.map(\.value)
        let distinct = Set(vals)
        let minV = vals.min() ?? 0
        let maxV = vals.max() ?? 127
        let hasRepeatedSameNonZero = zip(vals, vals.dropFirst()).contains { $0 == $1 && $0 != 0 && $0 != 127 }
            || (vals.count >= 2 && vals.allSatisfy { $0 == 1 } )
            || (vals.count >= 2 && vals.allSatisfy { $0 == 127 } && !distinct.contains(0))

        let label = preferredLabel ?? "CC \(ccByte)"
        let targetCC = (channel == 1 && !(ccByte >= 98 && ccByte <= 101)) ? ccByte : nextCC

        // 1. Detect Relative Rotary Encoders (2's Comp, Binary Offset, Sign-Mag)
        if !distinct.contains(0) && vals.count >= 2 {
            let allTwosComp = distinct.allSatisfy { ($0 >= 1 && $0 <= 12) || ($0 >= 116 && $0 <= 127) }
            let allBinOffset = distinct.allSatisfy { $0 >= 52 && $0 <= 76 } && (distinct.contains(63) || distinct.contains(65) || distinct.contains(62) || distinct.contains(66))
            let allSignMag = distinct.allSatisfy { ($0 >= 1 && $0 <= 12) || ($0 >= 65 && $0 <= 76) } && distinct.contains(where: { $0 >= 65 }) && distinct.contains(where: { $0 <= 12 })

            if allSignMag && hasRepeatedSameNonZero {
                return buildRelativeEncoderAnalysis(
                    formatName: "Sign-Magnitude (1…12 CW / 65…76 CCW)",
                    category: .relativeEncoderSignMagnitude,
                    mode: .relativeSignMagToAbsolute,
                    sourceID: sourceID,
                    portName: portName,
                    channel: channel,
                    ccByte: ccByte,
                    vals: vals,
                    outCC: nextCC,
                    label: label
                )
            }
            if allBinOffset && (hasRepeatedSameNonZero || vals.count >= 3) {
                return buildRelativeEncoderAnalysis(
                    formatName: "Binary Offset 64 (65+ CW / 63- CCW)",
                    category: .relativeEncoderBinaryOffset,
                    mode: .relativeBinaryOffsetToAbsolute,
                    sourceID: sourceID,
                    portName: portName,
                    channel: channel,
                    ccByte: ccByte,
                    vals: vals,
                    outCC: nextCC,
                    label: label
                )
            }
            if allTwosComp && hasRepeatedSameNonZero {
                return buildRelativeEncoderAnalysis(
                    formatName: "2's Complement (1…8 CW / 127…120 CCW)",
                    category: .relativeEncoderTwosComplement,
                    mode: .relativeTwosCompToAbsolute,
                    sourceID: sourceID,
                    portName: portName,
                    channel: channel,
                    ccByte: ccByte,
                    vals: vals,
                    outCC: nextCC,
                    label: label
                )
            }
        }

        // 2. Binary CC Button (only 0 / 127 or single 127/0 so far)
        if distinct.isSubset(of: [0, 1, 127]) && vals.count <= 8 {
            let s1 = MappingSuggestion(
                id: "cc_btn_note",
                badge: "RECOMMENDED",
                title: "Convert CC Button → Standard MIDI Note \(MIDINomenclature.noteName(nextNote)) (#\(nextNote))",
                explanation: "Many transport/function buttons send CC 127/0 instead of Notes. Converting to Note On/Off lets drum racks, clip launchers & keyswitches use it.",
                proposedRule: TranslationRule(
                    name: "\(label) → Note \(MIDINomenclature.noteName(nextNote))",
                    sourceChannel: channel,
                    triggerKind: .controlChange,
                    triggerNumber: ccNum,
                    transformMode: .fixedButtonGate,
                    outputKind: .note,
                    outputChannel: 1,
                    outputNumber: nextNote
                ),
                isRecommended: true
            )
            let s2 = MappingSuggestion(
                id: "cc_btn_toggle",
                badge: "LATCHING TOGGLE",
                title: "Convert Momentary → Latching Toggle CC #\(nextCC) (0 ↔ 127)",
                explanation: "Flips between 127 and 0 on each press, ignoring button release.",
                proposedRule: TranslationRule(
                    name: "\(label) → Toggle CC \(nextCC)",
                    sourceChannel: channel,
                    triggerKind: .controlChange,
                    triggerNumber: ccNum,
                    transformMode: .momentaryToToggle,
                    outputKind: .controlChange,
                    outputChannel: 1,
                    outputNumber: nextCC
                ),
                isRecommended: false
            )

            return LearnedCapabilityAnalysis(
                controlKey: "src:\(sourceID)|ch:\(channel)|cc:\(ccNum)",
                sourcePortName: portName,
                headline: "Binary CC Switch (Ch \(channel) CC #\(ccByte))",
                capabilitySummary: "Emits discrete switch values (\(distinct.sorted().map(String.init).joined(separator: " / "))) on \(MIDINomenclature.ccName(ccByte)).",
                hardwareSignature: "Ch \(channel) • CC \(ccByte) (\(MIDINomenclature.ccName(ccByte)))",
                detectedCategory: .momentaryButton,
                eventCount: vals.count,
                observedMin: minV,
                observedMax: maxV,
                distinctValueCount: distinct.count,
                hasReleaseState: distinct.contains(0),
                hasAftertouch: false,
                isUncommonControl: [3, 9, 14, 15].contains(ccByte) || (20...31).contains(ccByte) || (85...90).contains(ccByte) || (102...119).contains(ccByte),
                confidenceNote: vals.count == 1 ? "Release button or twist further if this is a knob/encoder." : "Binary CC switch confirmed.",
                suggestions: [s1, s2]
            )
        }

        // 3. Continuous 7-bit Potentiometer / Fader
        let clampedDetected = vals.count >= 12 && (maxV - minV) >= 50 && (minV > 2 || maxV < 125)
        let s1 = MappingSuggestion(
            id: "cc_cont_standard",
            badge: "RECOMMENDED",
            title: clampedDetected
                ? "Auto-Calibrate Travel (\(minV)–\(maxV) → Full 0–127) on CC #\(targetCC)"
                : "Continuous Standard CC #\(targetCC) (0–127)",
            explanation: clampedDetected
                ? "Detected incomplete hardware travel (\(minV)…\(maxV))! Rescales cleanly so your DAW reaches full 0 and 127."
                : "Maps continuous 7-bit hardware movement cleanly to Channel 1 CC #\(targetCC).",
            proposedRule: TranslationRule(
                name: clampedDetected ? "Calibrated \(label)" : "\(label) → Ch 1 CC \(targetCC)",
                sourceChannel: channel,
                triggerKind: .controlChange,
                triggerNumber: ccNum,
                transformMode: .directScale,
                inputMin: clampedDetected ? minV : 0,
                inputMax: clampedDetected ? maxV : 127,
                outputKind: .controlChange,
                outputChannel: 1,
                outputNumber: targetCC
            ),
            isRecommended: true
        )
        let s2 = MappingSuggestion(
            id: "cc_cont_exp",
            badge: "FILTER / FINE CURVE",
            title: "Exponential Fine-Low Response → CC #\(nextCC)",
            explanation: "Gives extra precision in the lower half of knob travel — great for filter cutoff or send levels.",
            proposedRule: TranslationRule(
                name: "\(label) (Exp Curve) → CC \(nextCC)",
                sourceChannel: channel,
                triggerKind: .controlChange,
                triggerNumber: ccNum,
                transformMode: .directScale,
                inputMin: clampedDetected ? minV : 0,
                inputMax: clampedDetected ? maxV : 127,
                curve: .exponential,
                outputKind: .controlChange,
                outputChannel: 1,
                outputNumber: nextCC
            ),
            isRecommended: false
        )
        let s3 = MappingSuggestion(
            id: "cc_cont_invert",
            badge: "INVERTED",
            title: "Inverted Fader / Knob (127 → 0) → CC #\(nextCC)",
            explanation: "Reverses hardware polarity.",
            proposedRule: TranslationRule(
                name: "\(label) Inverted → CC \(nextCC)",
                sourceChannel: channel,
                triggerKind: .controlChange,
                triggerNumber: ccNum,
                transformMode: .directScale,
                inputMin: 0,
                inputMax: 127,
                invertInput: true,
                outputKind: .controlChange,
                outputChannel: 1,
                outputNumber: nextCC
            ),
            isRecommended: false
        )

        return LearnedCapabilityAnalysis(
            controlKey: "src:\(sourceID)|ch:\(channel)|cc:\(ccNum)",
            sourcePortName: portName,
            headline: clampedDetected ? "Continuous 7-Bit Pot / Fader (Clamped Travel Detected)" : "Continuous 7-Bit Potentiometer / Fader",
            capabilitySummary: "Smooth 7-bit continuous controller on \(MIDINomenclature.ccName(ccByte)). Observed span: \(minV)…\(maxV).",
            hardwareSignature: "Ch \(channel) • CC \(ccByte) (\(MIDINomenclature.ccName(ccByte)))",
            detectedCategory: .continuousFaderOrKnob,
            eventCount: vals.count,
            observedMin: minV,
            observedMax: maxV,
            distinctValueCount: distinct.count,
            hasReleaseState: false,
            hasAftertouch: false,
            isUncommonControl: clampedDetected || channel > 1,
            confidenceNote: "Sweep knob/fader end-to-end to verify full 0–127 hardware reach.",
            suggestions: [s1, s2, s3]
        )
    }

    private func buildRelativeEncoderAnalysis(
        formatName: String,
        category: InferredControlHardwareType,
        mode: RuleTransformMode,
        sourceID: Int32,
        portName: String,
        channel: UInt8,
        ccByte: UInt8,
        vals: [Int],
        outCC: UInt8,
        label: String
    ) -> LearnedCapabilityAnalysis {
        let s1 = MappingSuggestion(
            id: "rel_to_abs_1x",
            badge: "RECOMMENDED",
            title: "Virtual Absolute Knob → Ch 1 CC #\(outCC) (0–127, 1.0× Speed)",
            explanation: "Accumulates endless +/- encoder ticks into a smooth 0–127 absolute CC so any synth or DAW without relative-encoder support works natively!",
            proposedRule: TranslationRule(
                name: "\(label) (Rel → Abs CC \(outCC))",
                sourceChannel: channel,
                triggerKind: .controlChange,
                triggerNumber: UInt16(ccByte),
                transformMode: mode,
                relativeSensitivity: 1.0,
                outputKind: .controlChange,
                outputChannel: 1,
                outputNumber: outCC
            ),
            isRecommended: true
        )
        let s2 = MappingSuggestion(
            id: "rel_to_abs_fine",
            badge: "FINE PRECISION",
            title: "Fine-Tune Virtual Knob → CC #\(outCC) (0.5× Precision)",
            explanation: "Halves step size for surgical EQ/tuning adjustments.",
            proposedRule: TranslationRule(
                name: "\(label) (Fine 0.5x → CC \(outCC))",
                sourceChannel: channel,
                triggerKind: .controlChange,
                triggerNumber: UInt16(ccByte),
                transformMode: mode,
                relativeSensitivity: 0.5,
                outputKind: .controlChange,
                outputChannel: 1,
                outputNumber: outCC
            ),
            isRecommended: false
        )
        let s3 = MappingSuggestion(
            id: "rel_to_abs_fast",
            badge: "FAST MACRO",
            title: "Fast Sweep Virtual Knob → CC #\(outCC) (2.5× Turbo)",
            explanation: "Sweeps full 0–127 in a single quick twist.",
            proposedRule: TranslationRule(
                name: "\(label) (Fast 2.5x → CC \(outCC))",
                sourceChannel: channel,
                triggerKind: .controlChange,
                triggerNumber: UInt16(ccByte),
                transformMode: mode,
                relativeSensitivity: 2.5,
                outputKind: .controlChange,
                outputChannel: 1,
                outputNumber: outCC
            ),
            isRecommended: false
        )

        return LearnedCapabilityAnalysis(
            controlKey: "src:\(sourceID)|ch:\(channel)|cc:\(ccByte)",
            sourcePortName: portName,
            headline: "Endless Relative Rotary Encoder (\(formatName))",
            capabilitySummary: "Instead of 0–127 positions, this endless encoder sends +/- increment deltas (\(Set(vals).sorted().map(String.init).joined(separator: ", "))). Apps expecting standard CCs jump wildly unless translated to Virtual Absolute!",
            hardwareSignature: "Ch \(channel) • CC \(ccByte) • \(formatName)",
            detectedCategory: category,
            eventCount: vals.count,
            observedMin: vals.min() ?? 1,
            observedMax: vals.max() ?? 127,
            distinctValueCount: Set(vals).count,
            hasReleaseState: false,
            hasAftertouch: false,
            isUncommonControl: true,
            confidenceNote: "Endless relative encoding verified across \(vals.count) ticks.",
            suggestions: [s1, s2, s3]
        )
    }

    // MARK: - 14-Bit CC / NRPN / RPN High-Resolution Realizer

    private func analyzeHighRes14Bit(
        isNRPN: Bool,
        isRPN: Bool,
        sourceID: Int32,
        portName: String,
        channel: UInt8,
        address: UInt16,
        nextCC: UInt8,
        preferredLabel: String?
    ) -> LearnedCapabilityAnalysis {
        let kind: RuleTriggerKind = isNRPN ? .nrpn : (isRPN ? .rpn : .cc14Bit)
        let relevant = capturedPackets.filter {
            (isNRPN && $0.kind == .nrpn) || (isRPN && $0.kind == .rpn) || (!isNRPN && !isRPN && $0.kind == .cc14Bit)
        }
        let vals = relevant.map(\.value)
        let minV = vals.min() ?? 0
        let maxV = vals.max() ?? 16383

        let titlePrefix: String
        let signature: String
        if isNRPN {
            titlePrefix = "14-Bit NRPN \(address >> 7):\(address & 0x7F)"
            signature = "Ch \(channel) • NRPN \(address >> 7):\(address & 0x7F) (#\(address)) via CC 99/98 + 6/38"
        } else if isRPN {
            titlePrefix = "14-Bit RPN \(address >> 7):\(address & 0x7F)"
            signature = "Ch \(channel) • RPN \(address >> 7):\(address & 0x7F) (#\(address)) via CC 101/100 + 6/38"
        } else {
            titlePrefix = "14-Bit High-Res CC \(address)/\(address + 32)"
            signature = "Ch \(channel) • MSB CC \(address) + LSB CC \(address + 32)"
        }
        let label = preferredLabel ?? titlePrefix

        let s1 = MappingSuggestion(
            id: "hr_to_7bit_cc",
            badge: "RECOMMENDED (UNIVERSAL)",
            title: "Consolidate 14-Bit Stream → Single Standard CC #\(nextCC) (0–127)",
            explanation: isNRPN || isRPN
                ? "Prevents DAW MIDI Learn from mistakenly grabbing CC 99/98/6! Collapses the 4-message NRPN stream into one clean CC #\(nextCC)."
                : "Prevents DAW MIDI Learn from latching onto the noisy LSB CC #\(address + 32)! Outputs one clean CC #\(nextCC).",
            proposedRule: TranslationRule(
                name: "\(label) → CC \(nextCC)",
                sourceChannel: channel,
                triggerKind: kind,
                triggerNumber: address,
                transformMode: .directScale,
                inputMin: 0,
                inputMax: 16383,
                outputKind: .controlChange,
                outputChannel: 1,
                outputNumber: nextCC
            ),
            isRecommended: true
        )

        let s2 = MappingSuggestion(
            id: "hr_to_pitchbend",
            badge: "LOSSLESS 14-BIT",
            title: "Lossless 14-Bit → Standard Pitch Bend (Ch \(channel), 16,384 Steps)",
            explanation: "Preserves 100% of the hardware's 14-bit precision (0–16,383) using standard Pitch Bend — zero stair-stepping on filter sweeps or tempo faders!",
            proposedRule: TranslationRule(
                name: "\(label) → 14-Bit Pitch Bend",
                sourceChannel: channel,
                triggerKind: kind,
                triggerNumber: address,
                transformMode: .directScale,
                inputMin: 0,
                inputMax: 16383,
                outputKind: .pitchBend,
                outputChannel: channel,
                outputNumber: 0
            ),
            isRecommended: false
        )

        return LearnedCapabilityAnalysis(
            controlKey: "src:\(sourceID)|ch:\(channel)|\(kind.rawValue):\(address)",
            sourcePortName: portName,
            headline: "\(titlePrefix) (16,384-Step High Resolution)",
            capabilitySummary: isNRPN || isRPN
                ? "Multi-packet 14-bit parameter stream (128× finer than normal MIDI). Standard DAW MIDI Learn breaks on NRPNs because 4 CCs fire together — Virtual Translator solves this cleanly!"
                : "Paired MSB+LSB 14-bit fader/knob (0–16,383). Standard DAWs often mis-learn the flickering LSB CC #\((address + 32)).",
            hardwareSignature: signature,
            detectedCategory: isNRPN || isRPN ? .nrpnControl : .highRes14BitFader,
            eventCount: max(1, relevant.count),
            observedMin: minV,
            observedMax: maxV,
            distinctValueCount: Set(vals).count,
            hasReleaseState: false,
            hasAftertouch: false,
            isUncommonControl: true,
            confidenceNote: "14-bit multi-packet pair automatically correlated.",
            suggestions: [s1, s2]
        )
    }

    // MARK: - Smart Non-Colliding Output Pickers

    public static func nextAvailableCC(existingRules: [TranslationRule], preferred: UInt8 = 20) -> UInt8 {
        let used = Set(existingRules.filter { $0.outputKind == .controlChange && $0.outputChannel == 1 }.map(\.outputNumber))
        if !used.contains(preferred) { return preferred }
        let cleanPool: [UInt8] = Array(20...31) + Array(14...19) + Array(70...89) + Array(102...119)
        for cand in cleanPool where !used.contains(cand) {
            return cand
        }
        for cand: UInt8 in 1...119 where !used.contains(cand) {
            return cand
        }
        return preferred
    }

    public static func nextAvailableNote(existingRules: [TranslationRule], preferred: UInt8 = 60) -> UInt8 {
        let used = Set(existingRules.filter { $0.outputKind == .note && $0.outputChannel == 1 }.map(\.outputNumber))
        if !used.contains(preferred) { return preferred }
        for offset: UInt8 in 1...67 {
            let up = preferred &+ offset
            if up <= 127 && !used.contains(up) { return up }
        }
        for cand: UInt8 in 36..<preferred where !used.contains(cand) {
            return cand
        }
        return preferred
    }
}
