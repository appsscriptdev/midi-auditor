import Foundation

public enum RuleTriggerKind: String, Codable, Sendable, CaseIterable {
    case note = "Note On/Off"
    case controlChange = "Control Change (7-bit)"
    case cc14Bit = "14-Bit High-Res CC"
    case nrpn = "NRPN (14-bit Param)"
    case rpn = "RPN (14-bit Param)"
    case pitchBend = "Pitch Bend"
    case channelPressure = "Channel Pressure"
    case polyAftertouch = "Polyphonic Aftertouch"
    case programChange = "Program Change Wheel / Stream (0–127)"
    case programChangeSpecific = "Specific Program # (Single Patch Button)"
    case sysExPattern = "SysEx Pattern (Hex / Wildcard XX)"

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        if raw == "Program Change" {
            self = .programChange
        } else if let found = RuleTriggerKind(rawValue: raw) {
            self = found
        } else {
            self = .controlChange
        }
    }
}

public enum RuleTransformMode: String, Codable, Sendable, CaseIterable {
    case directScale = "Direct Scale / Calibrate"
    case stepCounterJogToAbsolute = "Stepped / Wrap-Around Jog → Absolute 0–127"
    case relativeTwosCompToAbsolute = "Relative (2's Comp) → Absolute 0–127"
    case relativeBinaryOffsetToAbsolute = "Relative (Offset 64) → Absolute 0–127"
    case relativeSignMagToAbsolute = "Relative (Sign-Mag) → Absolute 0–127"
    case momentaryToToggle = "Momentary → Latching Toggle"
    case fixedButtonGate = "Button Gate (Press/Release)"
    case oneShotPulse = "One-Shot Pulse (Auto-Off 90ms)"
}

public enum ResponseCurve: String, Codable, Sendable, CaseIterable {
    case linear = "Linear"
    case exponential = "Exponential (Fine Low)"
    case logarithmic = "Logarithmic (Fast Rise)"
    case sCurve = "S-Curve"

    public func apply(_ t: Double) -> Double {
        let x = min(1.0, max(0.0, t))
        switch self {
        case .linear:
            return x
        case .exponential:
            return x * x
        case .logarithmic:
            return sqrt(x)
        case .sCurve:
            return x * x * (3.0 - 2.0 * x)
        }
    }
}

public enum RuleOutputKind: String, Codable, Sendable, CaseIterable {
    case controlChange = "Standard CC"
    case note = "MIDI Note"
    case pitchBend = "Pitch Bend"
    case programChange = "Program Change"
}

public struct TranslationRule: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var name: String
    public var isEnabled: Bool
    public var sourceUniqueID: Int32?      // nil = match any input port
    public var sourceChannel: UInt8?       // nil = match any channel (1...16)
    public var triggerKind: RuleTriggerKind
    public var triggerNumber: UInt16       // Note/CC/NRPN address
    public var sysExPattern: String        // e.g. "F0 00 20 29 02 10 XX F7"
    public var sysExValueByteIndex: Int?   // index of dynamic byte in SysEx

    public var transformMode: RuleTransformMode
    public var inputMin: Int
    public var inputMax: Int
    public var invertInput: Bool
    public var curve: ResponseCurve
    public var relativeSensitivity: Double // e.g. 1.0, 2.0

    public var outputKind: RuleOutputKind
    public var outputChannel: UInt8        // 1...16
    public var outputNumber: UInt8         // Note or CC 0...127
    public var outputMin: UInt8
    public var outputMax: UInt8
    public var consumeOriginalInPassThrough: Bool

    public var hitCount: Int
    public var lastOutputPreview: String

    public init(
        id: UUID = UUID(),
        name: String,
        isEnabled: Bool = true,
        sourceUniqueID: Int32? = nil,
        sourceChannel: UInt8? = 1,
        triggerKind: RuleTriggerKind = .controlChange,
        triggerNumber: UInt16 = 1,
        sysExPattern: String = "F0 7D 01 XX F7",
        sysExValueByteIndex: Int? = 3,
        transformMode: RuleTransformMode = .directScale,
        inputMin: Int = 0,
        inputMax: Int = 127,
        invertInput: Bool = false,
        curve: ResponseCurve = .linear,
        relativeSensitivity: Double = 1.0,
        outputKind: RuleOutputKind = .controlChange,
        outputChannel: UInt8 = 1,
        outputNumber: UInt8 = 20,
        outputMin: UInt8 = 0,
        outputMax: UInt8 = 127,
        consumeOriginalInPassThrough: Bool = true,
        hitCount: Int = 0,
        lastOutputPreview: String = "—"
    ) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.sourceUniqueID = sourceUniqueID
        self.sourceChannel = sourceChannel
        self.triggerKind = triggerKind
        self.triggerNumber = triggerNumber
        self.sysExPattern = sysExPattern
        self.sysExValueByteIndex = sysExValueByteIndex
        self.transformMode = transformMode
        self.inputMin = inputMin
        self.inputMax = inputMax
        self.invertInput = invertInput
        self.curve = curve
        self.relativeSensitivity = relativeSensitivity
        self.outputKind = outputKind
        self.outputChannel = min(16, max(1, outputChannel))
        self.outputNumber = min(127, outputNumber)
        self.outputMin = min(127, outputMin)
        self.outputMax = min(127, outputMax)
        self.consumeOriginalInPassThrough = consumeOriginalInPassThrough
        self.hitCount = hitCount
        self.lastOutputPreview = lastOutputPreview
    }

    public static func suggestedRule(from control: DiscoveredControl, suggestedOutputCC: UInt8 = 20) -> TranslationRule {
        let ch = control.channel ?? 1
        switch control.effectiveType {
        case .sysExProprietaryControl:
            let tokens = control.sysExTemplateBytes.enumerated().map { idx, byte in
                idx == control.sysExDynamicByteIndex ? "XX" : String(format: "%02X", byte)
            }
            let pattern = tokens.isEmpty ? "F0 7D 01 XX F7" : tokens.joined(separator: " ")
            let looksBinary = control.distinctValuesSeen.count <= 2
            return TranslationRule(
                name: "\(control.customLabel) → Common \(looksBinary ? "Note" : "CC")",
                sourceUniqueID: nil,
                sourceChannel: nil,
                triggerKind: .sysExPattern,
                triggerNumber: 0,
                sysExPattern: pattern,
                sysExValueByteIndex: control.sysExDynamicByteIndex,
                transformMode: looksBinary ? .fixedButtonGate : .directScale,
                inputMin: min(control.observedMin, 0),
                inputMax: max(control.observedMax, 127),
                outputKind: looksBinary ? .note : .controlChange,
                outputChannel: 1,
                outputNumber: looksBinary ? 60 : suggestedOutputCC
            )

        case .relativeEncoderTwosComplement:
            return TranslationRule(
                name: "\(control.customLabel) (Rel 2's → Abs CC)",
                sourceChannel: ch,
                triggerKind: .controlChange,
                triggerNumber: control.addressNumber ?? 16,
                transformMode: .relativeTwosCompToAbsolute,
                relativeSensitivity: 1.0,
                outputKind: .controlChange,
                outputChannel: 1,
                outputNumber: UInt8(clamping: control.addressNumber ?? UInt16(suggestedOutputCC))
            )

        case .relativeEncoderBinaryOffset:
            return TranslationRule(
                name: "\(control.customLabel) (Rel Offset → Abs CC)",
                sourceChannel: ch,
                triggerKind: .controlChange,
                triggerNumber: control.addressNumber ?? 16,
                transformMode: .relativeBinaryOffsetToAbsolute,
                relativeSensitivity: 1.0,
                outputKind: .controlChange,
                outputChannel: 1,
                outputNumber: UInt8(clamping: control.addressNumber ?? UInt16(suggestedOutputCC))
            )

        case .relativeEncoderSignMagnitude:
            return TranslationRule(
                name: "\(control.customLabel) (Rel Sign → Abs CC)",
                sourceChannel: ch,
                triggerKind: .controlChange,
                triggerNumber: control.addressNumber ?? 16,
                transformMode: .relativeSignMagToAbsolute,
                relativeSensitivity: 1.0,
                outputKind: .controlChange,
                outputChannel: 1,
                outputNumber: UInt8(clamping: control.addressNumber ?? UInt16(suggestedOutputCC))
            )

        case .nrpnControl:
            return TranslationRule(
                name: "\(control.customLabel) (NRPN → CC \(suggestedOutputCC))",
                sourceChannel: ch,
                triggerKind: .nrpn,
                triggerNumber: control.addressNumber ?? 0,
                transformMode: .directScale,
                inputMin: 0,
                inputMax: 16383,
                outputKind: .controlChange,
                outputChannel: 1,
                outputNumber: suggestedOutputCC
            )

        case .highRes14BitFader:
            return TranslationRule(
                name: "\(control.customLabel) (14-bit → 7-bit CC)",
                sourceChannel: ch,
                triggerKind: .cc14Bit,
                triggerNumber: control.addressNumber ?? 0,
                transformMode: .directScale,
                inputMin: 0,
                inputMax: 16383,
                outputKind: .controlChange,
                outputChannel: 1,
                outputNumber: UInt8(clamping: control.addressNumber ?? UInt16(suggestedOutputCC))
            )

        case .continuousFaderOrKnob where control.hasIncompleteTravelWarning:
            let cc = UInt8(clamping: control.addressNumber ?? UInt16(suggestedOutputCC))
            return TranslationRule(
                name: "Calibrate \(control.customLabel) (\(control.observedMin)–\(control.observedMax) → 0–127)",
                sourceChannel: ch,
                triggerKind: .controlChange,
                triggerNumber: UInt16(cc),
                transformMode: .directScale,
                inputMin: control.observedMin,
                inputMax: control.observedMax,
                outputKind: .controlChange,
                outputChannel: ch,
                outputNumber: cc
            )

        case .programEncoderWheel:
            let inMin = (control.observedMin == 0 && control.distinctValuesSeen.contains(0)) ? 0 : 1
            return TranslationRule(
                name: "\(control.customLabel) (Program \(inMin)–127 → CC \(suggestedOutputCC))",
                sourceChannel: ch,
                triggerKind: .programChange,
                triggerNumber: 0,
                transformMode: .directScale,
                inputMin: inMin,
                inputMax: 127,
                outputKind: .controlChange,
                outputChannel: 1,
                outputNumber: suggestedOutputCC
            )

        case .programSelector:
            if control.distinctValuesSeen.count >= 2 {
                let inMin = (control.observedMin == 0 && control.distinctValuesSeen.contains(0)) ? 0 : 1
                return TranslationRule(
                    name: "\(control.customLabel) (Program \(inMin)–127 → CC \(suggestedOutputCC))",
                    sourceChannel: ch,
                    triggerKind: .programChange,
                    triggerNumber: 0,
                    transformMode: .directScale,
                    inputMin: inMin,
                    inputMax: 127,
                    outputKind: .controlChange,
                    outputChannel: 1,
                    outputNumber: suggestedOutputCC
                )
            }
            let patchNum = control.addressNumber ?? 0
            return TranslationRule(
                name: "\(control.customLabel) (#\(patchNum) → Pulse Note)",
                sourceChannel: ch,
                triggerKind: .programChangeSpecific,
                triggerNumber: patchNum,
                transformMode: .oneShotPulse,
                outputKind: .note,
                outputChannel: 1,
                outputNumber: 60
            )

        case .momentaryButton:
            let num = control.addressNumber ?? 60
            let isNote = (control.primaryKind == .noteOn || control.primaryKind == .noteOff)
            return TranslationRule(
                name: "\(control.customLabel) (Momentary → Toggle)",
                sourceChannel: ch,
                triggerKind: isNote ? .note : .controlChange,
                triggerNumber: num,
                transformMode: .momentaryToToggle,
                outputKind: .controlChange,
                outputChannel: 1,
                outputNumber: suggestedOutputCC
            )

        default:
            let num = control.addressNumber ?? 60
            let isNote = (control.primaryKind == .noteOn || control.primaryKind == .noteOff)
            return TranslationRule(
                name: "Remap \(control.customLabel)",
                sourceChannel: ch,
                triggerKind: isNote ? .note : .controlChange,
                triggerNumber: num,
                transformMode: .directScale,
                inputMin: control.expectedMinRange,
                inputMax: control.expectedMaxRange,
                outputKind: isNote ? .note : .controlChange,
                outputChannel: 1,
                outputNumber: UInt8(clamping: num)
            )
        }
    }
}
