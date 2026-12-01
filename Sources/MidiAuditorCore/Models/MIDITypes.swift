import Foundation

public enum MIDIPacketDirection: String, Codable, Sendable, CaseIterable {
    case incoming = "IN"
    case outgoingTest = "LED/OUT"
    case virtualOut = "VIRT OUT"
    case virtualIn = "VIRT IN"
}

public enum MIDIMessageKind: String, Codable, Sendable, CaseIterable {
    case noteOn = "Note On"
    case noteOff = "Note Off"
    case polyAftertouch = "Poly Aftertouch"
    case controlChange = "Control Change"
    case cc14Bit = "14-Bit CC"
    case nrpn = "NRPN"
    case rpn = "RPN"
    case programChange = "Program Change"
    case channelPressure = "Channel Pressure"
    case pitchBend = "Pitch Bend"
    case sysEx = "SysEx"
    case mtcQuarterFrame = "MTC Quarter Frame"
    case songPosition = "Song Position"
    case songSelect = "Song Select"
    case tuneRequest = "Tune Request"
    case timingClock = "Timing Clock"
    case start = "Start"
    case continuePlay = "Continue"
    case stop = "Stop"
    case activeSensing = "Active Sensing"
    case systemReset = "System Reset"
    case midi2ChannelVoice = "MIDI 2.0 Voice"
    case unknown = "Raw / Unknown"

    public var isRealtimeNoise: Bool {
        switch self {
        case .timingClock, .activeSensing:
            return true
        default:
            return false
        }
    }
}

public struct ByteInspection: Identifiable, Sendable, Equatable {
    public let id: Int
    public let index: Int
    public let byte: UInt8
    public let hex: String
    public let binary: String
    public let decimal: Int
    public let ascii: String
    public let role: String
    public let bitBreakdown: String
    public let isChangedFromPrevious: Bool

    public init(
        index: Int,
        byte: UInt8,
        role: String,
        bitBreakdown: String,
        isChangedFromPrevious: Bool = false
    ) {
        self.id = index
        self.index = index
        self.byte = byte
        self.hex = String(format: "%02X", byte)
        let rawBin = String(byte, radix: 2)
        let padded = String(repeating: "0", count: max(0, 8 - rawBin.count)) + rawBin
        self.binary = "\(padded.prefix(4)) \(padded.suffix(4))"
        self.decimal = Int(byte)
        if byte >= 0x20 && byte <= 0x7E, let scalar = UnicodeScalar(Int(byte)) {
            self.ascii = String(Character(scalar))
        } else {
            self.ascii = "·"
        }
        self.role = role
        self.bitBreakdown = bitBreakdown
        self.isChangedFromPrevious = isChangedFromPrevious
    }
}

public struct SysExIdentityReply: Codable, Sendable, Equatable {
    public let deviceID: UInt8
    public let manufacturerBytes: [UInt8]
    public let manufacturerName: String
    public let familyCode: UInt16
    public let modelNumber: UInt16
    public let firmwareBytes: [UInt8]
    public let firmwareString: String

    public init(
        deviceID: UInt8,
        manufacturerBytes: [UInt8],
        manufacturerName: String,
        familyCode: UInt16,
        modelNumber: UInt16,
        firmwareBytes: [UInt8]
    ) {
        self.deviceID = deviceID
        self.manufacturerBytes = manufacturerBytes
        self.manufacturerName = manufacturerName
        self.familyCode = familyCode
        self.modelNumber = modelNumber
        self.firmwareBytes = firmwareBytes

        let printable = firmwareBytes.allSatisfy { $0 >= 0x20 && $0 <= 0x7E }
        if printable && !firmwareBytes.isEmpty {
            let chars = firmwareBytes.compactMap { UnicodeScalar(Int($0)).map(Character.init) }
            self.firmwareString = String(chars).trimmingCharacters(in: .whitespaces)
        } else {
            self.firmwareString = firmwareBytes.map { String(format: "%d", $0) }.joined(separator: ".")
        }
    }
}

public struct MIDIPacketRecord: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let sequenceNumber: UInt64
    public let timestampHostTicks: UInt64
    public let timestampDate: Date
    public let deltaMicroseconds: Double?
    public let direction: MIDIPacketDirection
    public let sourceUniqueID: Int32
    public let portName: String
    public let rawBytes: [UInt8]
    public let umpWords: [UInt32]
    public let kind: MIDIMessageKind
    public let channel: UInt8?          // 1...16
    public let number: UInt16?          // Note/CC (0..127) or 14-bit NRPN/RPN address
    public let value: Int               // Velocity, CC value, 14-bit value, or signed pitch bend
    public let normalizedValue: Double  // 0.0...1.0
    public let summary: String
    public let detailAnnotation: String
    public let changedByteIndices: [Int]
    public let sysExManufacturer: String?
    public let decodedIdentity: SysExIdentityReply?
    public let controlFingerprint: String?

    public init(
        id: UUID = UUID(),
        sequenceNumber: UInt64,
        timestampHostTicks: UInt64,
        timestampDate: Date = Date(),
        deltaMicroseconds: Double? = nil,
        direction: MIDIPacketDirection,
        sourceUniqueID: Int32,
        portName: String,
        rawBytes: [UInt8],
        umpWords: [UInt32] = [],
        kind: MIDIMessageKind,
        channel: UInt8? = nil,
        number: UInt16? = nil,
        value: Int = 0,
        normalizedValue: Double = 0,
        summary: String,
        detailAnnotation: String = "",
        changedByteIndices: [Int] = [],
        sysExManufacturer: String? = nil,
        decodedIdentity: SysExIdentityReply? = nil,
        controlFingerprint: String? = nil
    ) {
        self.id = id
        self.sequenceNumber = sequenceNumber
        self.timestampHostTicks = timestampHostTicks
        self.timestampDate = timestampDate
        self.deltaMicroseconds = deltaMicroseconds
        self.direction = direction
        self.sourceUniqueID = sourceUniqueID
        self.portName = portName
        self.rawBytes = rawBytes
        self.umpWords = umpWords
        self.kind = kind
        self.channel = channel
        self.number = number
        self.value = value
        self.normalizedValue = min(1.0, max(0.0, normalizedValue))
        self.summary = summary
        self.detailAnnotation = detailAnnotation
        self.changedByteIndices = changedByteIndices
        self.sysExManufacturer = sysExManufacturer
        self.decodedIdentity = decodedIdentity
        self.controlFingerprint = controlFingerprint
    }

    public var hexString: String {
        rawBytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    public var umpHexString: String {
        umpWords.map { String(format: "0x%08X", $0) }.joined(separator: " ")
    }

    public var binaryString: String {
        rawBytes.map { byte in
            let s = String(byte, radix: 2)
            return String(repeating: "0", count: max(0, 8 - s.count)) + s
        }.joined(separator: " ")
    }

    public var formattedDelta: String {
        guard let us = deltaMicroseconds else { return "—" }
        if us < 1000 {
            return String(format: "+%.0f µs", us)
        } else if us < 1_000_000 {
            return String(format: "+%.2f ms", us / 1000.0)
        } else {
            return String(format: "+%.2f s", us / 1_000_000.0)
        }
    }

    public func byteInspections() -> [ByteInspection] {
        let changedSet = Set(changedByteIndices)
        guard !rawBytes.isEmpty else { return [] }

        if rawBytes.first == 0xF0 {
            return inspectSysExBytes(changedSet: changedSet)
        }

        return rawBytes.enumerated().map { idx, b in
            if idx == 0 && (b & 0x80) != 0 {
                let highNibble = (b & 0xF0) >> 4
                let lowNibble = b & 0x0F
                if b < 0xF0 {
                    let typeBin = String(highNibble, radix: 2).leftPadded(to: 4, with: "0")
                    let chBin = String(lowNibble, radix: 2).leftPadded(to: 4, with: "0")
                    return ByteInspection(
                        index: idx,
                        byte: b,
                        role: "Status Byte (\(kind.rawValue))",
                        bitBreakdown: "MSB=1 (Status) | Type=\(typeBin) (0x\(String(format: "%X", highNibble))0) | Ch=\(chBin) (Ch \(lowNibble + 1))",
                        isChangedFromPrevious: changedSet.contains(idx)
                    )
                } else {
                    return ByteInspection(
                        index: idx,
                        byte: b,
                        role: "System Status (\(kind.rawValue))",
                        bitBreakdown: "System Message 0x\(String(format: "%02X", b))",
                        isChangedFromPrevious: changedSet.contains(idx)
                    )
                }
            } else {
                let role: String
                switch (kind, idx) {
                case (.noteOn, 1), (.noteOff, 1), (.polyAftertouch, 1):
                    role = "Data 1: Note \(b) (\(MIDINomenclature.noteName(UInt8(b))))"
                case (.noteOn, 2), (.noteOff, 2):
                    role = "Data 2: Velocity (\(b) / \(Int((Double(b) / 127.0 * 100.0).rounded()))%)"
                case (.polyAftertouch, 2):
                    role = "Data 2: Pressure (\(b))"
                case (.controlChange, 1), (.cc14Bit, 1), (.nrpn, 1), (.rpn, 1):
                    role = "Data 1: CC #\(b) (\(MIDINomenclature.ccName(b)))"
                case (.controlChange, 2):
                    role = "Data 2: Value (\(b))"
                case (.programChange, 1):
                    role = "Data 1: Program #\(b)"
                case (.channelPressure, 1):
                    role = "Data 1: Channel Pressure (\(b))"
                case (.pitchBend, 1):
                    role = "Data 1: Pitch LSB (7-bit fine: \(b & 0x7F))"
                case (.pitchBend, 2):
                    role = "Data 2: Pitch MSB (7-bit coarse: \(b & 0x7F))"
                default:
                    role = "Data Byte \(idx)"
                }
                return ByteInspection(
                    index: idx,
                    byte: b,
                    role: role,
                    bitBreakdown: "MSB=\((b & 0x80) != 0 ? "1!" : "0 (Data)") | 7-bit payload = \(b & 0x7F)",
                    isChangedFromPrevious: changedSet.contains(idx)
                )
            }
        }
    }

    private func inspectSysExBytes(changedSet: Set<Int>) -> [ByteInspection] {
        let mfgLen: Int
        if rawBytes.count >= 4 && rawBytes[1] == 0x00 {
            mfgLen = 3
        } else if rawBytes.count >= 2 {
            mfgLen = 1
        } else {
            mfgLen = 0
        }

        return rawBytes.enumerated().map { idx, b in
            let role: String
            let breakdown: String
            if idx == 0 {
                role = "SysEx Start (SOX)"
                breakdown = "0xF0 — Begins System Exclusive frame"
            } else if idx == rawBytes.count - 1 && b == 0xF7 {
                role = "SysEx End (EOX)"
                breakdown = "0xF7 — Terminates System Exclusive frame"
            } else if idx >= 1 && idx <= mfgLen {
                let mfg = sysExManufacturer ?? "Manufacturer ID"
                role = "Manufacturer ID [\(idx)/\(mfgLen)] (\(mfg))"
                breakdown = "7-bit Vendor ID byte = 0x\(String(format: "%02X", b))"
            } else {
                let changeNote = changedSet.contains(idx) ? " [DYNAMIC BYTE — changed vs previous SysEx!]" : ""
                role = "SysEx Payload [+\(idx - mfgLen)]\(changeNote)"
                breakdown = "7-bit data = \(b) (0x\(String(format: "%02X", b)))\(changeNote)"
            }
            return ByteInspection(
                index: idx,
                byte: b,
                role: role,
                bitBreakdown: breakdown,
                isChangedFromPrevious: changedSet.contains(idx)
            )
        }
    }
}

public enum MIDINomenclature {
    private static let pitchNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    public static func noteName(_ note: UInt8) -> String {
        let pitch = pitchNames[Int(note) % 12]
        let octave = (Int(note) / 12) - 1
        return "\(pitch)\(octave)"
    }

    public static func ccName(_ cc: UInt8) -> String {
        switch cc {
        case 0: return "Bank Select MSB"
        case 1: return "Modulation Wheel"
        case 2: return "Breath Controller"
        case 3: return "Undefined CC 3 (Custom Hardware Slot)"
        case 4: return "Foot Controller"
        case 5: return "Portamento Time"
        case 6: return "Data Entry MSB (NRPN/RPN)"
        case 7: return "Channel Volume"
        case 8: return "Balance"
        case 9: return "Undefined CC 9 (Custom Hardware Slot)"
        case 10: return "Pan"
        case 11: return "Expression"
        case 12: return "Effect Control 1"
        case 13: return "Effect Control 2"
        case 14, 15: return "Undefined CC \(cc) (Custom Hardware Slot)"
        case 16...19: return "General Purpose \(cc - 15)"
        case 20...31: return "Undefined CC \(cc) (Custom Hardware Slot)"
        case 32...63: return "LSB for CC \(cc - 32) (14-bit Fine)"
        case 64: return "Sustain Pedal"
        case 65: return "Portamento On/Off"
        case 66: return "Sostenuto"
        case 67: return "Soft Pedal"
        case 68: return "Legato Footswitch"
        case 69: return "Hold 2"
        case 70: return "Sound Variation"
        case 71: return "Filter Resonance / Timbre"
        case 72: return "Release Time"
        case 73: return "Attack Time"
        case 74: return "Filter Cutoff / Brightness"
        case 75...79: return "Sound Controller \(cc - 69)"
        case 80...83: return "General Purpose Button \(cc - 79)"
        case 84: return "Portamento Control"
        case 85...90: return "Undefined CC \(cc) (Custom Hardware Slot)"
        case 91: return "Reverb Send"
        case 92: return "Tremolo Depth"
        case 93: return "Chorus Send"
        case 94: return "Detune / Celeste"
        case 95: return "Phaser Depth"
        case 96: return "Data Increment (+1)"
        case 97: return "Data Decrement (-1)"
        case 98: return "NRPN Parameter LSB"
        case 99: return "NRPN Parameter MSB"
        case 100: return "RPN Parameter LSB"
        case 101: return "RPN Parameter MSB"
        case 102...119: return "Undefined CC \(cc) (Custom Hardware Slot)"
        case 120: return "All Sound Off"
        case 121: return "Reset All Controllers"
        case 122: return "Local Control On/Off"
        case 123: return "All Notes Off"
        case 124: return "Omni Mode Off"
        case 125: return "Omni Mode On"
        case 126: return "Mono Mode On"
        case 127: return "Poly Mode On"
        default: return "CC \(cc)"
        }
    }

    public static func manufacturerName(for sysExPayloadWithoutF0: ArraySlice<UInt8>) -> (name: String, byteLength: Int) {
        guard let first = sysExPayloadWithoutF0.first else {
            return ("Unknown", 0)
        }
        if first == 0x00 {
            let bytes = Array(sysExPayloadWithoutF0.prefix(3))
            guard bytes.count == 3 else {
                return ("Extended ID (Incomplete)", bytes.count)
            }
            let key = (UInt32(bytes[0]) << 16) | (UInt32(bytes[1]) << 8) | UInt32(bytes[2])
            if let known = extendedManufacturers[key] {
                return (known, 3)
            }
            return (String(format: "Extended Vendor 00 %02X %02X", bytes[1], bytes[2]), 3)
        } else {
            if let known = singleByteManufacturers[first] {
                return (known, 1)
            }
            return (String(format: "Vendor 0x%02X", first), 1)
        }
    }

    private static let singleByteManufacturers: [UInt8: String] = [
        0x01: "Sequential / Dave Smith",
        0x04: "Moog Music",
        0x06: "Lexicon",
        0x07: "Kurzweil",
        0x0E: " Alesis",
        0x10: "Oberheim",
        0x18: "E-mu Systems",
        0x40: "Kawai",
        0x41: "Roland",
        0x42: "Korg",
        0x43: "Yamaha",
        0x44: "Casio",
        0x47: "Akai Professional",
        0x4C: "Sony",
        0x52: "Zoom",
        0x7D: "Educational / Research / Test Use",
        0x7E: "Universal Non-Realtime",
        0x7F: "Universal Realtime"
    ]

    private static let extendedManufacturers: [UInt32: String] = [
        0x00000E: "Alesis",
        0x00001A: "Allen & Heath",
        0x000066: "Mackie / LOUD Technologies",
        0x000105: "M-Audio / Avid",
        0x000106: "PreSonus",
        0x00013F: "Numark / inMusic",
        0x00015F: "Keith McMillen Instruments",
        0x000177: "Nektar Technology",
        0x000179: "DJ TechTools (Midi Fighter)",
        0x00020B: "Denon DJ",
        0x00021A: "Icon Pro Audio",
        0x00201F: "TC Electronic",
        0x002029: "Focusrite / Novation",
        0x002032: "Behringer",
        0x002033: "Access Music (Virus)",
        0x00203C: "Elektron",
        0x00206B: "Arturia",
        0x002076: "Teenage Engineering",
        0x002109: "Native Instruments",
        0x002110: "ROLI",
        0x00211D: "Ableton",
        0x002127: "Expressive E",
        0x004005: "Pioneer DJ / AlphaTheta"
    ]
}

extension String {
    func leftPadded(to length: Int, with pad: Character) -> String {
        if count >= length { return self }
        return String(repeating: String(pad), count: length - count) + self
    }
}
