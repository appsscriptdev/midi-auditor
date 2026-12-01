import Foundation

public struct DelayedMIDIFrame: Sendable, Equatable {
    public let delayMilliseconds: Int
    public let frame: [UInt8]
    public let description: String

    public init(delayMilliseconds: Int, frame: [UInt8], description: String) {
        self.delayMilliseconds = delayMilliseconds
        self.frame = frame
        self.description = description
    }
}

public struct TranslationResult: Sendable, Equatable {
    public let emittedFrames: [[UInt8]]
    public let delayedFrames: [DelayedMIDIFrame]
    public let matchedRuleIDs: [UUID]
    public let outputDescriptions: [String]
    public let passedThroughOriginal: Bool

    public init(
        emittedFrames: [[UInt8]],
        delayedFrames: [DelayedMIDIFrame] = [],
        matchedRuleIDs: [UUID],
        outputDescriptions: [String],
        passedThroughOriginal: Bool
    ) {
        self.emittedFrames = emittedFrames
        self.delayedFrames = delayedFrames
        self.matchedRuleIDs = matchedRuleIDs
        self.outputDescriptions = outputDescriptions
        self.passedThroughOriginal = passedThroughOriginal
    }
}

public final class TranslationEngine {
    public var rules: [TranslationRule] = []
    public var isEnabled: Bool = true
    public var passThroughUnmapped: Bool = true

    private var virtualAccumulatorByRule: [UUID: Double] = [:]
    private var prevRawInputByRule: [UUID: Int] = [:]
    private var latchStateByRule: [UUID: Bool] = [:]
    private var wasPressedByRule: [UUID: Bool] = [:]

    public init() {}

    public func resetState() {
        virtualAccumulatorByRule.removeAll()
        prevRawInputByRule.removeAll()
        latchStateByRule.removeAll()
        wasPressedByRule.removeAll()
    }

    /// Evaluates incoming packet against active translation rules and returns raw MIDI 1.0 byte frames to emit on Virtual MIDI Out.
    public func process(_ packet: MIDIPacketRecord) -> TranslationResult {
        guard isEnabled, packet.direction == .incoming else {
            return TranslationResult(emittedFrames: [], matchedRuleIDs: [], outputDescriptions: [], passedThroughOriginal: false)
        }

        var emitted: [[UInt8]] = []
        var delayed: [DelayedMIDIFrame] = []
        var matchedIDs: [UUID] = []
        var descriptions: [String] = []
        var consumedOriginal = false

        for idx in rules.indices {
            guard rules[idx].isEnabled else { continue }
            guard let extractedInput = matchRule(rules[idx], packet: packet) else { continue }

            matchedIDs.append(rules[idx].id)
            if rules[idx].consumeOriginalInPassThrough {
                consumedOriginal = true
            }

            if let output = computeOutput(for: &rules[idx], inputValue: extractedInput) {
                emitted.append(output.immediateFrame)
                descriptions.append(output.description)
                if let delayedOff = output.delayedOff {
                    delayed.append(delayedOff)
                }
                rules[idx].hitCount += 1
                rules[idx].lastOutputPreview = output.description
            }
        }

        var didPassThrough = false
        if passThroughUnmapped && !consumedOriginal && matchedIDs.isEmpty {
            if packet.kind != .cc14Bit && packet.kind != .nrpn && packet.kind != .rpn && !packet.rawBytes.isEmpty {
                emitted.append(packet.rawBytes)
                didPassThrough = true
            }
        }

        return TranslationResult(
            emittedFrames: emitted,
            delayedFrames: delayed,
            matchedRuleIDs: matchedIDs,
            outputDescriptions: descriptions,
            passedThroughOriginal: didPassThrough
        )
    }

    private func matchRule(_ rule: TranslationRule, packet: MIDIPacketRecord) -> Int? {
        if let requiredSource = rule.sourceUniqueID, requiredSource != packet.sourceUniqueID {
            return nil
        }

        switch rule.triggerKind {
        case .sysExPattern:
            guard packet.kind == .sysEx else { return nil }
            return Self.matchSysExPattern(
                pattern: rule.sysExPattern,
                explicitValueIndex: rule.sysExValueByteIndex,
                bytes: packet.rawBytes
            )

        case .note:
            guard packet.kind == .noteOn || packet.kind == .noteOff else { return nil }
            if let reqCh = rule.sourceChannel, reqCh != packet.channel { return nil }
            guard packet.number == rule.triggerNumber else { return nil }
            return packet.kind == .noteOff ? 0 : packet.value

        case .controlChange:
            guard packet.kind == .controlChange else { return nil }
            if let reqCh = rule.sourceChannel, reqCh != packet.channel { return nil }
            guard packet.number == rule.triggerNumber else { return nil }
            return packet.value

        case .cc14Bit:
            guard packet.kind == .cc14Bit else { return nil }
            if let reqCh = rule.sourceChannel, reqCh != packet.channel { return nil }
            guard packet.number == rule.triggerNumber else { return nil }
            return packet.value

        case .nrpn:
            guard packet.kind == .nrpn else { return nil }
            if let reqCh = rule.sourceChannel, reqCh != packet.channel { return nil }
            guard packet.number == rule.triggerNumber else { return nil }
            return packet.value

        case .rpn:
            guard packet.kind == .rpn else { return nil }
            if let reqCh = rule.sourceChannel, reqCh != packet.channel { return nil }
            guard packet.number == rule.triggerNumber else { return nil }
            return packet.value

        case .pitchBend:
            guard packet.kind == .pitchBend else { return nil }
            if let reqCh = rule.sourceChannel, reqCh != packet.channel { return nil }
            return packet.value

        case .channelPressure:
            guard packet.kind == .channelPressure else { return nil }
            if let reqCh = rule.sourceChannel, reqCh != packet.channel { return nil }
            return packet.value

        case .polyAftertouch:
            guard packet.kind == .polyAftertouch else { return nil }
            if let reqCh = rule.sourceChannel, reqCh != packet.channel { return nil }
            guard packet.number == rule.triggerNumber else { return nil }
            return packet.value

        case .programChange:
            // Matches ANY Program Change on the channel and extracts the Program # (0..127 / 1..127) as a continuous wheel/stream value!
            guard packet.kind == .programChange else { return nil }
            if let reqCh = rule.sourceChannel, reqCh != packet.channel { return nil }
            return packet.value

        case .programChangeSpecific:
            // Matches ONLY a single specific Program # for footpedal/patch buttons
            guard packet.kind == .programChange else { return nil }
            if let reqCh = rule.sourceChannel, reqCh != packet.channel { return nil }
            guard packet.number == rule.triggerNumber else { return nil }
            return 127
        }
    }

    public static func matchSysExPattern(pattern: String, explicitValueIndex: Int?, bytes: [UInt8]) -> Int? {
        let tokens = pattern
            .replacingOccurrences(of: ",", with: " ")
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }

        guard tokens.count == bytes.count else { return nil }
        var firstWildcardIndex: Int?

        for (idx, token) in tokens.enumerated() {
            let upper = token.uppercased()
            if upper == "XX" || upper == "**" || upper == "??" || upper == "*" {
                if firstWildcardIndex == nil {
                    firstWildcardIndex = idx
                }
                continue
            }
            let cleaned = upper.replacingOccurrences(of: "0X", with: "")
            guard let expected = UInt8(cleaned, radix: 16), expected == bytes[idx] else {
                return nil
            }
        }

        if let explicitIdx = explicitValueIndex, explicitIdx >= 0 && explicitIdx < bytes.count {
            return Int(bytes[explicitIdx])
        }
        if let wildIdx = firstWildcardIndex {
            return Int(bytes[wildIdx])
        }
        // Exact constant SysEx button match (no wildcard): treat arrival as full trigger 127
        return 127
    }

    private static func isStatelessOneShotTrigger(_ rule: TranslationRule) -> Bool {
        if rule.triggerKind == .programChangeSpecific {
            return true
        }
        if rule.triggerKind == .sysExPattern {
            let upper = rule.sysExPattern.uppercased()
            let hasWildcard = upper.contains("XX") || upper.contains("*") || upper.contains("?")
            return !hasWildcard && rule.sysExValueByteIndex == nil
        }
        return false
    }

    private struct ComputedOutput {
        let immediateFrame: [UInt8]
        let description: String
        let delayedOff: DelayedMIDIFrame?
    }

    private func computeOutput(for rule: inout TranslationRule, inputValue: Int) -> ComputedOutput? {
        let outMin = Double(rule.outputMin)
        let outMax = Double(rule.outputMax)
        let chNibble = UInt8((rule.outputChannel - 1) & 0x0F)
        let stateless = Self.isStatelessOneShotTrigger(rule)

        if rule.transformMode == .oneShotPulse {
            if !stateless {
                let isPressedNow = inputValue > 0
                let wasPressed = wasPressedByRule[rule.id] ?? false
                wasPressedByRule[rule.id] = isPressedNow
                guard isPressedNow && !wasPressed else { return nil }
            } else if inputValue <= 0 {
                return nil
            }

            let onVal = rule.outputMax & 0x7F
            let offVal = rule.outputMin & 0x7F
            let num = rule.outputNumber & 0x7F

            switch rule.outputKind {
            case .note:
                let onFrame: [UInt8] = [0x90 | chNibble, num, max(1, onVal)]
                let offFrame: [UInt8] = [0x80 | chNibble, num, 0]
                return ComputedOutput(
                    immediateFrame: onFrame,
                    description: "Ch \(rule.outputChannel) Pulse Note \(MIDINomenclature.noteName(num)) (Auto-Off)",
                    delayedOff: DelayedMIDIFrame(
                        delayMilliseconds: 90,
                        frame: offFrame,
                        description: "Ch \(rule.outputChannel) Auto Note Off \(MIDINomenclature.noteName(num))"
                    )
                )
            case .controlChange:
                let onFrame: [UInt8] = [0xB0 | chNibble, num, onVal]
                let offFrame: [UInt8] = [0xB0 | chNibble, num, offVal]
                return ComputedOutput(
                    immediateFrame: onFrame,
                    description: "Ch \(rule.outputChannel) Pulse CC \(num) = \(onVal)→\(offVal)",
                    delayedOff: DelayedMIDIFrame(
                        delayMilliseconds: 90,
                        frame: offFrame,
                        description: "Ch \(rule.outputChannel) Auto CC \(num) = \(offVal)"
                    )
                )
            case .programChange:
                return ComputedOutput(
                    immediateFrame: [0xC0 | chNibble, num],
                    description: "Ch \(rule.outputChannel) Program #\(num)",
                    delayedOff: nil
                )
            case .pitchBend:
                return ComputedOutput(
                    immediateFrame: [0xE0 | chNibble, 0x7F, 0x7F],
                    description: "Ch \(rule.outputChannel) Pitch Pulse",
                    delayedOff: DelayedMIDIFrame(
                        delayMilliseconds: 90,
                        frame: [0xE0 | chNibble, 0x00, 0x40],
                        description: "Ch \(rule.outputChannel) Pitch Center"
                    )
                )
            }
        }

        let normalized0to1: Double

        switch rule.transformMode {
        case .directScale:
            let denom = Double(rule.inputMax - rule.inputMin)
            var t = denom == 0 ? (inputValue > 0 ? 1.0 : 0.0) : (Double(inputValue - rule.inputMin) / denom)
            t = min(1.0, max(0.0, t))
            if rule.invertInput { t = 1.0 - t }
            normalized0to1 = rule.curve.apply(t)

        case .stepCounterJogToAbsolute:
            let minBound = min(rule.inputMin, rule.inputMax)
            let maxBound = max(rule.inputMin, rule.inputMax)
            let modSpan = max(2, maxBound - minBound + 1)
            let halfSpan = modSpan / 2

            let signedDelta: Double
            if let prev = prevRawInputByRule[rule.id] {
                var diff = inputValue - prev
                // Unwrap modular wrap-around (e.g. 127 → 1 CW = +1, 1 → 127 CCW = -1)
                if diff < -halfSpan {
                    diff += modSpan
                } else if diff > halfSpan {
                    diff -= modSpan
                } else if diff == 0 {
                    // Hardware counter pinned at min or max stop while continuing to turn
                    if inputValue >= maxBound { diff = 1 }
                    else if inputValue <= minBound { diff = -1 }
                }
                signedDelta = Double(diff)
            } else {
                signedDelta = 0
            }
            prevRawInputByRule[rule.id] = inputValue

            let initialSeed: Double
            if let existing = virtualAccumulatorByRule[rule.id] {
                initialSeed = existing
            } else {
                let denom = Double(max(1, maxBound - minBound))
                initialSeed = min(127.0, max(0.0, Double(inputValue - minBound) / denom * 127.0))
            }

            let updated = min(127.0, max(0.0, initialSeed + signedDelta * rule.relativeSensitivity * (rule.invertInput ? -1.0 : 1.0)))
            virtualAccumulatorByRule[rule.id] = updated
            normalized0to1 = rule.curve.apply(updated / 127.0)

        case .relativeTwosCompToAbsolute:
            let signedDelta: Double
            if inputValue >= 1 && inputValue <= 63 {
                signedDelta = Double(inputValue)
            } else if inputValue >= 65 && inputValue <= 127 {
                signedDelta = -Double(128 - inputValue)
            } else {
                signedDelta = 0
            }
            let current = virtualAccumulatorByRule[rule.id] ?? 64.0
            let updated = min(127.0, max(0.0, current + signedDelta * rule.relativeSensitivity * (rule.invertInput ? -1.0 : 1.0)))
            virtualAccumulatorByRule[rule.id] = updated
            normalized0to1 = rule.curve.apply(updated / 127.0)

        case .relativeBinaryOffsetToAbsolute:
            let signedDelta = Double(inputValue - 64)
            let current = virtualAccumulatorByRule[rule.id] ?? 64.0
            let updated = min(127.0, max(0.0, current + signedDelta * rule.relativeSensitivity * (rule.invertInput ? -1.0 : 1.0)))
            virtualAccumulatorByRule[rule.id] = updated
            normalized0to1 = rule.curve.apply(updated / 127.0)

        case .relativeSignMagToAbsolute:
            let mag = Double(inputValue & 0x3F)
            let signedDelta = (inputValue & 0x40) != 0 ? -mag : mag
            let current = virtualAccumulatorByRule[rule.id] ?? 64.0
            let updated = min(127.0, max(0.0, current + signedDelta * rule.relativeSensitivity * (rule.invertInput ? -1.0 : 1.0)))
            virtualAccumulatorByRule[rule.id] = updated
            normalized0to1 = rule.curve.apply(updated / 127.0)

        case .momentaryToToggle:
            if !stateless {
                let isPressedNow = inputValue > 0
                let wasPressed = wasPressedByRule[rule.id] ?? false
                wasPressedByRule[rule.id] = isPressedNow
                guard isPressedNow && !wasPressed else {
                    return nil
                }
            } else if inputValue <= 0 {
                return nil
            }
            let toggled = !(latchStateByRule[rule.id] ?? false)
            latchStateByRule[rule.id] = toggled
            normalized0to1 = toggled ? 1.0 : 0.0

        case .fixedButtonGate:
            normalized0to1 = inputValue > 0 ? 1.0 : 0.0

        case .oneShotPulse:
            normalized0to1 = 1.0
        }

        let scaled7Bit = UInt8(clamping: Int((outMin + normalized0to1 * (outMax - outMin)).rounded()))

        switch rule.outputKind {
        case .controlChange:
            let status: UInt8 = 0xB0 | chNibble
            let frame: [UInt8] = [status, rule.outputNumber & 0x7F, scaled7Bit & 0x7F]
            return ComputedOutput(
                immediateFrame: frame,
                description: "Ch \(rule.outputChannel) CC \(rule.outputNumber) = \(scaled7Bit)",
                delayedOff: nil
            )

        case .note:
            let note = rule.outputNumber & 0x7F
            if scaled7Bit > 0 {
                let status: UInt8 = 0x90 | chNibble
                return ComputedOutput(
                    immediateFrame: [status, note, scaled7Bit & 0x7F],
                    description: "Ch \(rule.outputChannel) Note On \(MIDINomenclature.noteName(note)) Vel \(scaled7Bit)",
                    delayedOff: nil
                )
            } else {
                let status: UInt8 = 0x80 | chNibble
                return ComputedOutput(
                    immediateFrame: [status, note, 0],
                    description: "Ch \(rule.outputChannel) Note Off \(MIDINomenclature.noteName(note))",
                    delayedOff: nil
                )
            }

        case .pitchBend:
            let status: UInt8 = 0xE0 | chNibble
            let full14 = min(16383, max(0, Int((normalized0to1 * 16383.0).rounded())))
            let lsb = UInt8(full14 & 0x7F)
            let msb = UInt8((full14 >> 7) & 0x7F)
            return ComputedOutput(
                immediateFrame: [status, lsb, msb],
                description: String(format: "Ch %d Pitch Bend %+d", rule.outputChannel, full14 - 8192),
                delayedOff: nil
            )

        case .programChange:
            let status: UInt8 = 0xC0 | chNibble
            return ComputedOutput(
                immediateFrame: [status, scaled7Bit & 0x7F],
                description: "Ch \(rule.outputChannel) Program #\(scaled7Bit)",
                delayedOff: nil
            )
        }
    }
}
