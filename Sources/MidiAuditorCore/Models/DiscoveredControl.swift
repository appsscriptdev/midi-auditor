import Foundation

public enum InferredControlHardwareType: String, Codable, Sendable, CaseIterable {
    case momentaryButton = "Momentary Button"
    case toggleButton = "Latching Toggle"
    case velocityPad = "Velocity Pad"
    case continuousFaderOrKnob = "Pot / Fader (7-bit)"
    case highRes14BitFader = "High-Res Fader (14-bit)"
    case relativeEncoderTwosComplement = "Relative Encoder (2's Comp)"
    case relativeEncoderBinaryOffset = "Relative Encoder (Bin Offset)"
    case relativeEncoderSignMagnitude = "Relative Encoder (Sign-Mag)"
    case nrpnControl = "NRPN Control (14-bit)"
    case pitchOrJogWheel = "Pitch / Jog Wheel"
    case sysExProprietaryControl = "Hidden SysEx Control"
    case programSelector = "Program / Bank Switch"
    case programEncoderWheel = "Program Selector Wheel"

    public var isUncommonOrHidden: Bool {
        switch self {
        case .highRes14BitFader,
             .relativeEncoderTwosComplement,
             .relativeEncoderBinaryOffset,
             .relativeEncoderSignMagnitude,
             .nrpnControl,
             .sysExProprietaryControl,
             .programEncoderWheel:
            return true
        default:
            return false
        }
    }

    public var categoryName: String {
        switch self {
        case .momentaryButton, .toggleButton, .velocityPad, .programSelector:
            return "Buttons & Pads"
        case .continuousFaderOrKnob, .highRes14BitFader, .nrpnControl:
            return "Knobs & Faders"
        case .relativeEncoderTwosComplement, .relativeEncoderBinaryOffset, .relativeEncoderSignMagnitude, .programEncoderWheel:
            return "Endless Encoders"
        case .pitchOrJogWheel:
            return "Wheels & Strips"
        case .sysExProprietaryControl:
            return "Hidden / SysEx"
        }
    }
}

public struct ControlSamplePoint: Codable, Sendable, Equatable {
    public let timestamp: TimeInterval
    public let value: Int
    public let normalized: Double

    public init(timestamp: TimeInterval, value: Int, normalized: Double) {
        self.timestamp = timestamp
        self.value = value
        self.normalized = normalized
    }
}

public struct LEDBookmark: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var label: String
    public var channel: UInt8
    public var messageKind: MIDIMessageKind
    public var number: UInt8
    public var value: UInt8
    public var rawHexOverride: String?

    public init(
        id: UUID = UUID(),
        label: String,
        channel: UInt8,
        messageKind: MIDIMessageKind = .noteOn,
        number: UInt8,
        value: UInt8,
        rawHexOverride: String? = nil
    ) {
        self.id = id
        self.label = label
        self.channel = channel
        self.messageKind = messageKind
        self.number = number
        self.value = value
        self.rawHexOverride = rawHexOverride
    }
}

public struct ControlHealthMetrics: Codable, Sendable, Equatable {
    public var contactBounceCount: Int = 0
    public var jitterOscillationCount: Int = 0
    public var maxJumpStep: Int = 0

    public init(
        contactBounceCount: Int = 0,
        jitterOscillationCount: Int = 0,
        maxJumpStep: Int = 0
    ) {
        self.contactBounceCount = contactBounceCount
        self.jitterOscillationCount = jitterOscillationCount
        self.maxJumpStep = maxJumpStep
    }
}

public struct DiscoveredControl: Identifiable, Codable, Sendable, Equatable {
    public var id: String { fingerprint }
    public let fingerprint: String
    public var sourceUniqueID: Int32
    public var portName: String
    public var channel: UInt8?
    public var primaryKind: MIDIMessageKind
    public var addressNumber: UInt16?
    public var lsbNumber: UInt8?
    public var customLabel: String
    public var notes: String
    public var inferredType: InferredControlHardwareType
    public var typeOverride: InferredControlHardwareType?

    public var lastValue: Int
    public var normalizedValue: Double
    public var observedMin: Int
    public var observedMax: Int
    public var distinctValuesSeen: Set<Int>
    public var eventCount: Int
    public var hasAftertouch: Bool
    public var firstSeenAt: Date
    public var lastSeenAt: Date

    public var sysExTemplateBytes: [UInt8]
    public var sysExDynamicByteIndex: Int?

    public var recentSamples: [ControlSamplePoint]
    public var health: ControlHealthMetrics
    public var ledBookmarks: [LEDBookmark]

    public var effectiveType: InferredControlHardwareType {
        typeOverride ?? inferredType
    }

    public var expectedMaxRange: Int {
        switch effectiveType {
        case .highRes14BitFader, .nrpnControl:
            return 16383
        case .pitchOrJogWheel:
            return 8191
        default:
            return 127
        }
    }

    public var expectedMinRange: Int {
        switch effectiveType {
        case .pitchOrJogWheel:
            return -8192
        default:
            return 0
        }
    }

    public var hasIncompleteTravelWarning: Bool {
        guard effectiveType == .continuousFaderOrKnob else { return false }
        guard eventCount >= 25 && distinctValuesSeen.count >= 15 else { return false }
        let span = observedMax - observedMin
        guard span >= 60 else { return false }
        return observedMin > 2 || observedMax < 125
    }

    public var healthStatusText: String {
        var warnings: [String] = []
        if health.contactBounceCount >= 2 {
            warnings.append("Switch bounce (\(health.contactBounceCount)x <8ms)")
        }
        if health.jitterOscillationCount >= 6 {
            warnings.append("Noisy wiper jitter (\(health.jitterOscillationCount)x ±1)")
        }
        if hasIncompleteTravelWarning {
            warnings.append("Clamped range (\(observedMin)–\(observedMax) instead of 0–127)")
        }
        return warnings.isEmpty ? "Healthy" : warnings.joined(separator: " • ")
    }

    public var hasHealthWarning: Bool {
        health.contactBounceCount >= 2 || health.jitterOscillationCount >= 6 || hasIncompleteTravelWarning
    }

    public var addressBadge: String {
        switch primaryKind {
        case .noteOn, .noteOff, .polyAftertouch:
            let n = UInt8(clamping: addressNumber ?? 0)
            return "Ch \(channel ?? 1) • Note \(n) (\(MIDINomenclature.noteName(n)))"
        case .controlChange:
            let cc = UInt8(clamping: addressNumber ?? 0)
            return "Ch \(channel ?? 1) • CC \(cc)"
        case .cc14Bit:
            let msb = UInt8(clamping: addressNumber ?? 0)
            let lsb = lsbNumber ?? (msb + 32)
            return "Ch \(channel ?? 1) • 14-bit CC \(msb)/\(lsb)"
        case .nrpn:
            let param = addressNumber ?? 0
            return "Ch \(channel ?? 1) • NRPN \(param >> 7):\(param & 0x7F) (#\(param))"
        case .rpn:
            let param = addressNumber ?? 0
            return "Ch \(channel ?? 1) • RPN #\(param)"
        case .pitchBend:
            return "Ch \(channel ?? 1) • Pitch Bend"
        case .channelPressure:
            return "Ch \(channel ?? 1) • Ch Pressure"
        case .programChange:
            return "Ch \(channel ?? 1) • Program Change"
        case .sysEx:
            if let dynIdx = sysExDynamicByteIndex {
                return "SysEx (\(sysExTemplateBytes.count)B, val@[\(dynIdx)])"
            }
            return "SysEx (\(sysExTemplateBytes.count)B)"
        default:
            return primaryKind.rawValue
        }
    }

    public init(
        fingerprint: String,
        sourceUniqueID: Int32,
        portName: String,
        channel: UInt8?,
        primaryKind: MIDIMessageKind,
        addressNumber: UInt16?,
        lsbNumber: UInt8? = nil,
        customLabel: String,
        notes: String = "",
        inferredType: InferredControlHardwareType,
        typeOverride: InferredControlHardwareType? = nil,
        lastValue: Int,
        normalizedValue: Double,
        observedMin: Int,
        observedMax: Int,
        distinctValuesSeen: Set<Int> = [],
        eventCount: Int = 1,
        hasAftertouch: Bool = false,
        firstSeenAt: Date = Date(),
        lastSeenAt: Date = Date(),
        sysExTemplateBytes: [UInt8] = [],
        sysExDynamicByteIndex: Int? = nil,
        recentSamples: [ControlSamplePoint] = [],
        health: ControlHealthMetrics = ControlHealthMetrics(),
        ledBookmarks: [LEDBookmark] = []
    ) {
        self.fingerprint = fingerprint
        self.sourceUniqueID = sourceUniqueID
        self.portName = portName
        self.channel = channel
        self.primaryKind = primaryKind
        self.addressNumber = addressNumber
        self.lsbNumber = lsbNumber
        self.customLabel = customLabel
        self.notes = notes
        self.inferredType = inferredType
        self.typeOverride = typeOverride
        self.lastValue = lastValue
        self.normalizedValue = normalizedValue
        self.observedMin = observedMin
        self.observedMax = observedMax
        self.distinctValuesSeen = distinctValuesSeen
        self.eventCount = eventCount
        self.hasAftertouch = hasAftertouch
        self.firstSeenAt = firstSeenAt
        self.lastSeenAt = lastSeenAt
        self.sysExTemplateBytes = sysExTemplateBytes
        self.sysExDynamicByteIndex = sysExDynamicByteIndex
        self.recentSamples = recentSamples
        self.health = health
        self.ledBookmarks = ledBookmarks
    }
}
