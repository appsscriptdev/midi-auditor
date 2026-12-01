import Foundation
import Darwin

public final class MIDIPacketDecoder {
    private struct PortChannelKey: Hashable {
        let sourceID: Int32
        let channel: UInt8
    }

    private struct CC14Candidate {
        let value: UInt8
        let hostTicks: UInt64
    }

    private struct ParameterState {
        var nrpnMSB: UInt8?
        var nrpnLSB: UInt8?
        var rpnMSB: UInt8?
        var rpnLSB: UInt8?
        var isNRPNActive: Bool = false
        var isRPNActive: Bool = false
        var dataMSB: UInt8 = 0
        var dataLSB: UInt8 = 0
    }

    private var sequenceCounter: UInt64 = 0
    private var lastPacketTicksBySource: [Int32: UInt64] = [:]
    private var sysExAssemblyBySource: [Int32: [UInt8]] = [:]
    private var previousSysExBySignature: [String: [UInt8]] = [:]
    private var recentCCByPortChannel: [PortChannelKey: [UInt8: CC14Candidate]] = [:]
    private var paramStateByPortChannel: [PortChannelKey: ParameterState] = [:]
    private var clockTickTimestamps: [UInt64] = []

    private let machNumer: Double
    private let machDenom: Double

    public private(set) var estimatedClockBPM: Double?

    public init() {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        self.machNumer = Double(max(1, info.numer))
        self.machDenom = Double(max(1, info.denom))
    }

    public func reset() {
        lastPacketTicksBySource.removeAll()
        sysExAssemblyBySource.removeAll()
        previousSysExBySignature.removeAll()
        recentCCByPortChannel.removeAll()
        paramStateByPortChannel.removeAll()
        clockTickTimestamps.removeAll()
        estimatedClockBPM = nil
    }

    public func ticksToMicroseconds(_ deltaTicks: UInt64) -> Double {
        let nanos = Double(deltaTicks) * machNumer / machDenom
        return nanos / 1000.0
    }

    // MARK: - Hex Utility & UMP Encoding

    public static func parseHexBytes(_ text: String) -> [UInt8]? {
        let cleaned = text
            .replacingOccurrences(of: "0x", with: " ")
            .replacingOccurrences(of: "0X", with: " ")
            .replacingOccurrences(of: ",", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleaned.isEmpty else { return [] }
        let tokens = cleaned.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }

        var bytes: [UInt8] = []
        for token in tokens {
            if token.count > 2 && token.count.isMultiple(of: 2) {
                var idx = token.startIndex
                while idx < token.endIndex {
                    let next = token.index(idx, offsetBy: 2)
                    guard let b = UInt8(token[idx..<next], radix: 16) else { return nil }
                    bytes.append(b)
                    idx = next
                }
            } else {
                guard let b = UInt8(token, radix: 16) else { return nil }
                bytes.append(b)
            }
        }
        return bytes
    }

    /// Encodes arbitrary MIDI 1.0 bytes (including multi-packet SysEx F0..F7) into UMP word packets (each inner array is 1 UMP message: 1 word for 32-bit, 2 words for 64-bit SysEx7).
    public static func encodeToUMPPackets(_ rawBytes: [UInt8], group: UInt8 = 0) -> [[UInt32]] {
        guard !rawBytes.isEmpty else { return [] }
        let grp = UInt32(group & 0x0F)
        var packets: [[UInt32]] = []
        var i = 0

        while i < rawBytes.count {
            let b = rawBytes[i]

            if b == 0xF0 {
                // Find matching F7 or end of buffer
                var endIdx = i + 1
                while endIdx < rawBytes.count && rawBytes[endIdx] != 0xF7 {
                    endIdx += 1
                }
                let payloadSlice = Array(rawBytes[(i + 1)..<endIdx])
                packets.append(contentsOf: encodeSysEx7Payload(payloadSlice, group: grp))
                i = (endIdx < rawBytes.count && rawBytes[endIdx] == 0xF7) ? (endIdx + 1) : endIdx
                continue
            }

            if b >= 0xF8 {
                // System Realtime (1 byte) -> Type 0x1
                let word = (0x1 << 28) | (grp << 24) | (UInt32(b) << 16)
                packets.append([word])
                i += 1
                continue
            }

            if b >= 0xF1 && b <= 0xF6 {
                let len: Int
                switch b {
                case 0xF2: len = 3
                case 0xF1, 0xF3: len = 2
                default: len = 1
                }
                let d1: UInt8 = (len >= 2 && i + 1 < rawBytes.count) ? (rawBytes[i + 1] & 0x7F) : 0
                let d2: UInt8 = (len >= 3 && i + 2 < rawBytes.count) ? (rawBytes[i + 2] & 0x7F) : 0
                let word = (0x1 << 28) | (grp << 24) | (UInt32(b) << 16) | (UInt32(d1) << 8) | UInt32(d2)
                packets.append([word])
                i += len
                continue
            }

            if b >= 0x80 && b <= 0xEF {
                let high = b & 0xF0
                let len = (high == 0xC0 || high == 0xD0) ? 2 : 3
                let d1: UInt8 = (i + 1 < rawBytes.count) ? (rawBytes[i + 1] & 0x7F) : 0
                let d2: UInt8 = (len == 3 && i + 2 < rawBytes.count) ? (rawBytes[i + 2] & 0x7F) : 0
                let word = (0x2 << 28) | (grp << 24) | (UInt32(b) << 16) | (UInt32(d1) << 8) | UInt32(d2)
                packets.append([word])
                i += len
                continue
            }

            i += 1
        }

        return packets
    }

    private static func encodeSysEx7Payload(_ payload: [UInt8], group: UInt32) -> [[UInt32]] {
        if payload.count <= 6 {
            return [packSysEx7Chunk(status: 0x0, chunk: payload, group: group)]
        }

        var chunks: [[UInt8]] = []
        var offset = 0
        while offset < payload.count {
            let end = min(offset + 6, payload.count)
            chunks.append(Array(payload[offset..<end]))
            offset = end
        }

        return chunks.enumerated().map { idx, chunk in
            let status: UInt32
            if idx == 0 {
                status = 0x1 // Start
            } else if idx == chunks.count - 1 {
                status = 0x3 // End
            } else {
                status = 0x2 // Continue
            }
            return packSysEx7Chunk(status: status, chunk: chunk, group: group)
        }
    }

    private static func packSysEx7Chunk(status: UInt32, chunk: [UInt8], group: UInt32) -> [UInt32] {
        var padded = [UInt8](repeating: 0, count: 6)
        for (i, b) in chunk.prefix(6).enumerated() {
            padded[i] = b & 0x7F
        }
        let count = UInt32(min(6, chunk.count))
        let w0 = (0x3 << 28)
            | (group << 24)
            | ((status & 0xF) << 20)
            | (count << 16)
            | (UInt32(padded[0]) << 8)
            | UInt32(padded[1])
        let w1 = (UInt32(padded[2]) << 24)
            | (UInt32(padded[3]) << 16)
            | (UInt32(padded[4]) << 8)
            | UInt32(padded[5])
        return [w0, w1]
    }

    // MARK: - UMP Decoding

    public func decodeUMPWords(
        _ words: [UInt32],
        hostTicks: UInt64,
        direction: MIDIPacketDirection,
        sourceUniqueID: Int32,
        portName: String
    ) -> [MIDIPacketRecord] {
        var records: [MIDIPacketRecord] = []
        var idx = 0

        while idx < words.count {
            let w0 = words[idx]
            let mt = UInt8((w0 >> 28) & 0x0F)

            switch mt {
            case 0x0:
                // 32-bit Utility UMP
                idx += 1

            case 0x1:
                // 32-bit System Common / Realtime
                let status = UInt8((w0 >> 16) & 0xFF)
                let d1 = UInt8((w0 >> 8) & 0x7F)
                let d2 = UInt8(w0 & 0x7F)
                let raw: [UInt8]
                switch status {
                case 0xF2: raw = [status, d1, d2]
                case 0xF1, 0xF3: raw = [status, d1]
                default: raw = [status]
                }
                records.append(contentsOf: decodeRawBytes(
                    raw,
                    umpWords: [w0],
                    hostTicks: hostTicks,
                    direction: direction,
                    sourceUniqueID: sourceUniqueID,
                    portName: portName
                ))
                idx += 1

            case 0x2:
                // 32-bit MIDI 1.0 Channel Voice
                let status = UInt8((w0 >> 16) & 0xFF)
                let d1 = UInt8((w0 >> 8) & 0x7F)
                let d2 = UInt8(w0 & 0x7F)
                let high = status & 0xF0
                let raw: [UInt8] = (high == 0xC0 || high == 0xD0) ? [status, d1] : [status, d1, d2]
                records.append(contentsOf: decodeRawBytes(
                    raw,
                    umpWords: [w0],
                    hostTicks: hostTicks,
                    direction: direction,
                    sourceUniqueID: sourceUniqueID,
                    portName: portName
                ))
                idx += 1

            case 0x3:
                // 64-bit SysEx7 Data Message
                guard idx + 1 < words.count else {
                    idx += 1
                    break
                }
                let w1 = words[idx + 1]
                let statusNibble = UInt8((w0 >> 20) & 0x0F)
                let byteCount = Int((w0 >> 16) & 0x0F)
                let sixBytes: [UInt8] = [
                    UInt8((w0 >> 8) & 0x7F),
                    UInt8(w0 & 0x7F),
                    UInt8((w1 >> 24) & 0x7F),
                    UInt8((w1 >> 16) & 0x7F),
                    UInt8((w1 >> 8) & 0x7F),
                    UInt8(w1 & 0x7F)
                ]
                let chunk = Array(sixBytes.prefix(min(6, byteCount)))

                switch statusNibble {
                case 0x0: // Complete SysEx in single 64-bit UMP
                    var full: [UInt8] = [0xF0]
                    full.append(contentsOf: chunk)
                    full.append(0xF7)
                    records.append(buildSysExRecord(
                        rawBytes: full,
                        umpWords: [w0, w1],
                        hostTicks: hostTicks,
                        direction: direction,
                        sourceUniqueID: sourceUniqueID,
                        portName: portName
                    ))
                case 0x1: // Start
                    var buffer: [UInt8] = [0xF0]
                    buffer.append(contentsOf: chunk)
                    sysExAssemblyBySource[sourceUniqueID] = buffer
                case 0x2: // Continue
                    var buffer = sysExAssemblyBySource[sourceUniqueID] ?? [0xF0]
                    buffer.append(contentsOf: chunk)
                    sysExAssemblyBySource[sourceUniqueID] = buffer
                case 0x3: // End
                    var buffer = sysExAssemblyBySource.removeValue(forKey: sourceUniqueID) ?? [0xF0]
                    buffer.append(contentsOf: chunk)
                    buffer.append(0xF7)
                    records.append(buildSysExRecord(
                        rawBytes: buffer,
                        umpWords: [w0, w1],
                        hostTicks: hostTicks,
                        direction: direction,
                        sourceUniqueID: sourceUniqueID,
                        portName: portName
                    ))
                default:
                    break
                }
                idx += 2

            case 0x4:
                // 64-bit MIDI 2.0 Channel Voice
                guard idx + 1 < words.count else {
                    idx += 1
                    break
                }
                let w1 = words[idx + 1]
                records.append(decodeMIDI2Voice(
                    w0: w0,
                    w1: w1,
                    hostTicks: hostTicks,
                    direction: direction,
                    sourceUniqueID: sourceUniqueID,
                    portName: portName
                ))
                idx += 2

            case 0x5:
                // 128-bit Data Message (SysEx8 / Mixed Data)
                idx += 4

            default:
                idx += 1
            }
        }

        return records
    }

    // MARK: - Raw MIDI 1.0 Byte Stream Decoding

    public func decodeRawBytes(
        _ bytes: [UInt8],
        umpWords: [UInt32] = [],
        hostTicks: UInt64 = mach_absolute_time(),
        direction: MIDIPacketDirection,
        sourceUniqueID: Int32,
        portName: String
    ) -> [MIDIPacketRecord] {
        guard !bytes.isEmpty else { return [] }
        var output: [MIDIPacketRecord] = []
        var i = 0
        var runningStatus: UInt8?

        while i < bytes.count {
            let b = bytes[i]

            // System Realtime (0xF8...0xFF) can appear anywhere
            if b >= 0xF8 {
                output.append(buildRealtimeOrCommonRecord(
                    rawBytes: [b],
                    umpWords: umpWords,
                    hostTicks: hostTicks,
                    direction: direction,
                    sourceUniqueID: sourceUniqueID,
                    portName: portName
                ))
                i += 1
                continue
            }

            // SysEx (0xF0 ... 0xF7)
            if b == 0xF0 {
                runningStatus = nil
                var end = i + 1
                while end < bytes.count && bytes[end] != 0xF7 {
                    end += 1
                }
                if end < bytes.count && bytes[end] == 0xF7 {
                    let sysexBytes = Array(bytes[i...end])
                    output.append(buildSysExRecord(
                        rawBytes: sysexBytes,
                        umpWords: umpWords,
                        hostTicks: hostTicks,
                        direction: direction,
                        sourceUniqueID: sourceUniqueID,
                        portName: portName
                    ))
                    i = end + 1
                } else {
                    // Unterminated SysEx chunk
                    let sysexBytes = Array(bytes[i..<bytes.count])
                    output.append(buildSysExRecord(
                        rawBytes: sysexBytes,
                        umpWords: umpWords,
                        hostTicks: hostTicks,
                        direction: direction,
                        sourceUniqueID: sourceUniqueID,
                        portName: portName
                    ))
                    break
                }
                continue
            }

            // System Common (0xF1...0xF6)
            if b >= 0xF1 && b <= 0xF6 {
                runningStatus = nil
                let length: Int
                switch b {
                case 0xF2: length = 3
                case 0xF1, 0xF3: length = 2
                default: length = 1
                }
                let sliceEnd = min(bytes.count, i + length)
                let frame = Array(bytes[i..<sliceEnd])
                output.append(buildRealtimeOrCommonRecord(
                    rawBytes: frame,
                    umpWords: umpWords,
                    hostTicks: hostTicks,
                    direction: direction,
                    sourceUniqueID: sourceUniqueID,
                    portName: portName
                ))
                i = sliceEnd
                continue
            }

            // Channel Voice (with Running Status support)
            let status: UInt8
            if (b & 0x80) != 0 {
                status = b
                runningStatus = b
                i += 1
            } else if let rs = runningStatus {
                status = rs
            } else {
                // Orphan data byte
                output.append(makeRecord(
                    hostTicks: hostTicks,
                    direction: direction,
                    sourceUniqueID: sourceUniqueID,
                    portName: portName,
                    rawBytes: [b],
                    umpWords: umpWords,
                    kind: .unknown,
                    summary: String(format: "Orphan Data Byte 0x%02X (%d)", b, b),
                    detailAnnotation: "Unframed raw byte without active status"
                ))
                i += 1
                continue
            }

            let high = status & 0xF0
            let channel = (status & 0x0F) + 1
            let neededData = (high == 0xC0 || high == 0xD0) ? 1 : 2

            guard i + neededData <= bytes.count else {
                let remaining = [status] + Array(bytes[i..<bytes.count])
                output.append(makeRecord(
                    hostTicks: hostTicks,
                    direction: direction,
                    sourceUniqueID: sourceUniqueID,
                    portName: portName,
                    rawBytes: remaining,
                    umpWords: umpWords,
                    kind: .unknown,
                    channel: channel,
                    summary: "Truncated MIDI Frame",
                    detailAnnotation: "Incomplete channel message"
                ))
                break
            }

            let d1 = bytes[i] & 0x7F
            let d2: UInt8 = neededData == 2 ? (bytes[i + 1] & 0x7F) : 0
            let rawFrame = neededData == 2 ? [status, bytes[i], bytes[i + 1]] : [status, bytes[i]]
            i += neededData

            output.append(contentsOf: buildChannelVoiceRecords(
                statusHigh: high,
                channel: channel,
                d1: d1,
                d2: d2,
                rawFrame: rawFrame,
                umpWords: umpWords,
                hostTicks: hostTicks,
                direction: direction,
                sourceUniqueID: sourceUniqueID,
                portName: portName
            ))
        }

        return output
    }

    // MARK: - Builders

    private func buildChannelVoiceRecords(
        statusHigh: UInt8,
        channel: UInt8,
        d1: UInt8,
        d2: UInt8,
        rawFrame: [UInt8],
        umpWords: [UInt32],
        hostTicks: UInt64,
        direction: MIDIPacketDirection,
        sourceUniqueID: Int32,
        portName: String
    ) -> [MIDIPacketRecord] {
        var results: [MIDIPacketRecord] = []
        let fpPrefix = "src:\(sourceUniqueID)|ch:\(channel)"

        switch statusHigh {
        case 0x80:
            let noteStr = MIDINomenclature.noteName(d1)
            results.append(makeRecord(
                hostTicks: hostTicks,
                direction: direction,
                sourceUniqueID: sourceUniqueID,
                portName: portName,
                rawBytes: rawFrame,
                umpWords: umpWords,
                kind: .noteOff,
                channel: channel,
                number: UInt16(d1),
                value: 0,
                normalizedValue: 0.0,
                summary: "Note Off \(noteStr) (#\(d1)) RelVel \(d2)",
                detailAnnotation: "Ch \(channel) • Release Velocity \(d2)",
                controlFingerprint: "\(fpPrefix)|note:\(d1)"
            ))

        case 0x90:
            let noteStr = MIDINomenclature.noteName(d1)
            if d2 == 0 {
                // MIDI 1.0 Note On with Velocity 0 acts as Note Off, while preserving raw 0x9n status in hex inspector!
                results.append(makeRecord(
                    hostTicks: hostTicks,
                    direction: direction,
                    sourceUniqueID: sourceUniqueID,
                    portName: portName,
                    rawBytes: rawFrame,
                    umpWords: umpWords,
                    kind: .noteOff,
                    channel: channel,
                    number: UInt16(d1),
                    value: 0,
                    normalizedValue: 0.0,
                    summary: "Note Off* \(noteStr) (#\(d1)) [0x9\(String(format: "%X", channel - 1)) Vel=0]",
                    detailAnnotation: "Note On status with Velocity 0 (Running-status Note Off)",
                    controlFingerprint: "\(fpPrefix)|note:\(d1)"
                ))
            } else {
                results.append(makeRecord(
                    hostTicks: hostTicks,
                    direction: direction,
                    sourceUniqueID: sourceUniqueID,
                    portName: portName,
                    rawBytes: rawFrame,
                    umpWords: umpWords,
                    kind: .noteOn,
                    channel: channel,
                    number: UInt16(d1),
                    value: Int(d2),
                    normalizedValue: Double(d2) / 127.0,
                    summary: "Note On \(noteStr) (#\(d1)) Vel \(d2)",
                    detailAnnotation: "Ch \(channel) • Velocity \(d2) (\(Int((Double(d2) / 127.0 * 100).rounded()))%)",
                    controlFingerprint: "\(fpPrefix)|note:\(d1)"
                ))
            }

        case 0xA0:
            let noteStr = MIDINomenclature.noteName(d1)
            results.append(makeRecord(
                hostTicks: hostTicks,
                direction: direction,
                sourceUniqueID: sourceUniqueID,
                portName: portName,
                rawBytes: rawFrame,
                umpWords: umpWords,
                kind: .polyAftertouch,
                channel: channel,
                number: UInt16(d1),
                value: Int(d2),
                normalizedValue: Double(d2) / 127.0,
                summary: "Poly Aftertouch \(noteStr) (#\(d1)) = \(d2)",
                detailAnnotation: "Per-pad/key pressure sensor on Note \(d1)",
                controlFingerprint: "\(fpPrefix)|note:\(d1)"
            ))

        case 0xB0:
            let ccDesc = MIDINomenclature.ccName(d1)
            let baseFingerprint = "\(fpPrefix)|cc:\(d1)"
            results.append(makeRecord(
                hostTicks: hostTicks,
                direction: direction,
                sourceUniqueID: sourceUniqueID,
                portName: portName,
                rawBytes: rawFrame,
                umpWords: umpWords,
                kind: .controlChange,
                channel: channel,
                number: UInt16(d1),
                value: Int(d2),
                normalizedValue: Double(d2) / 127.0,
                summary: "CC \(d1) = \(d2) (\(ccDesc))",
                detailAnnotation: "Ch \(channel) • \(ccDesc)",
                controlFingerprint: (d1 >= 98 && d1 <= 101) ? nil : baseFingerprint
            ))

            if direction == .incoming {
                if let synthetic = checkCompositeCC(
                    sourceUniqueID: sourceUniqueID,
                    portName: portName,
                    channel: channel,
                    cc: d1,
                    val: d2,
                    rawFrame: rawFrame,
                    umpWords: umpWords,
                    hostTicks: hostTicks
                ) {
                    results.append(synthetic)
                }
            }

        case 0xC0:
            results.append(makeRecord(
                hostTicks: hostTicks,
                direction: direction,
                sourceUniqueID: sourceUniqueID,
                portName: portName,
                rawBytes: rawFrame,
                umpWords: umpWords,
                kind: .programChange,
                channel: channel,
                number: UInt16(d1),
                value: Int(d1),
                normalizedValue: Double(d1) / 127.0,
                summary: "Program Change #\(d1)",
                detailAnnotation: "Ch \(channel) • Patch / Preset Select \(d1)",
                controlFingerprint: "\(fpPrefix)|pc"
            ))

        case 0xD0:
            results.append(makeRecord(
                hostTicks: hostTicks,
                direction: direction,
                sourceUniqueID: sourceUniqueID,
                portName: portName,
                rawBytes: rawFrame,
                umpWords: umpWords,
                kind: .channelPressure,
                channel: channel,
                number: nil,
                value: Int(d1),
                normalizedValue: Double(d1) / 127.0,
                summary: "Channel Pressure = \(d1)",
                detailAnnotation: "Ch \(channel) • Monophonic Aftertouch \(d1)",
                controlFingerprint: "\(fpPrefix)|chpressure"
            ))

        case 0xE0:
            let unsigned14 = (Int(d2) << 7) | Int(d1)
            let signed14 = unsigned14 - 8192
            results.append(makeRecord(
                hostTicks: hostTicks,
                direction: direction,
                sourceUniqueID: sourceUniqueID,
                portName: portName,
                rawBytes: rawFrame,
                umpWords: umpWords,
                kind: .pitchBend,
                channel: channel,
                number: 0,
                value: signed14,
                normalizedValue: Double(unsigned14) / 16383.0,
                summary: String(format: "Pitch Bend %+d (14-bit: %d)", signed14, unsigned14),
                detailAnnotation: "Ch \(channel) • LSB=\(d1) MSB=\(d2)",
                controlFingerprint: "\(fpPrefix)|pitchbend"
            ))

        default:
            break
        }

        return results
    }

    private func checkCompositeCC(
        sourceUniqueID: Int32,
        portName: String,
        channel: UInt8,
        cc: UInt8,
        val: UInt8,
        rawFrame: [UInt8],
        umpWords: [UInt32],
        hostTicks: UInt64
    ) -> MIDIPacketRecord? {
        let key = PortChannelKey(sourceID: sourceUniqueID, channel: channel)
        let fpPrefix = "src:\(sourceUniqueID)|ch:\(channel)"

        // 1. Check NRPN / RPN state machine
        var pState = paramStateByPortChannel[key] ?? ParameterState()
        switch cc {
        case 99:
            pState.nrpnMSB = val
            pState.isNRPNActive = true
            pState.isRPNActive = false
            paramStateByPortChannel[key] = pState
            return nil
        case 98:
            pState.nrpnLSB = val
            pState.isNRPNActive = true
            pState.isRPNActive = false
            paramStateByPortChannel[key] = pState
            return nil
        case 101:
            pState.rpnMSB = val
            pState.isRPNActive = true
            pState.isNRPNActive = false
            paramStateByPortChannel[key] = pState
            return nil
        case 100:
            pState.rpnLSB = val
            if pState.rpnMSB == 0x7F && val == 0x7F {
                pState.isRPNActive = false
                pState.isNRPNActive = false
            } else {
                pState.isRPNActive = true
                pState.isNRPNActive = false
            }
            paramStateByPortChannel[key] = pState
            return nil
        case 6, 38:
            if pState.isNRPNActive, let msb = pState.nrpnMSB, let lsb = pState.nrpnLSB {
                if cc == 6 { pState.dataMSB = val } else { pState.dataLSB = val }
                paramStateByPortChannel[key] = pState
                let param = (UInt16(msb) << 7) | UInt16(lsb)
                let full14 = (Int(pState.dataMSB) << 7) | Int(pState.dataLSB)
                return makeRecord(
                    hostTicks: hostTicks,
                    direction: .incoming,
                    sourceUniqueID: sourceUniqueID,
                    portName: portName,
                    rawBytes: rawFrame,
                    umpWords: umpWords,
                    kind: .nrpn,
                    channel: channel,
                    number: param,
                    value: full14,
                    normalizedValue: Double(full14) / 16383.0,
                    summary: "NRPN \(msb):\(lsb) (#\(param)) = \(full14)",
                    detailAnnotation: "14-bit Non-Registered Parameter (\(msb):\(lsb)) • Coarse \(pState.dataMSB), Fine \(pState.dataLSB)",
                    controlFingerprint: "\(fpPrefix)|nrpn:\(param)"
                )
            } else if pState.isRPNActive, let msb = pState.rpnMSB, let lsb = pState.rpnLSB {
                if cc == 6 { pState.dataMSB = val } else { pState.dataLSB = val }
                paramStateByPortChannel[key] = pState
                let param = (UInt16(msb) << 7) | UInt16(lsb)
                let full14 = (Int(pState.dataMSB) << 7) | Int(pState.dataLSB)
                return makeRecord(
                    hostTicks: hostTicks,
                    direction: .incoming,
                    sourceUniqueID: sourceUniqueID,
                    portName: portName,
                    rawBytes: rawFrame,
                    umpWords: umpWords,
                    kind: .rpn,
                    channel: channel,
                    number: param,
                    value: full14,
                    normalizedValue: Double(full14) / 16383.0,
                    summary: "RPN \(msb):\(lsb) (#\(param)) = \(full14)",
                    detailAnnotation: "14-bit Registered Parameter",
                    controlFingerprint: "\(fpPrefix)|rpn:\(param)"
                )
            }
        default:
            break
        }

        // 2. Check 14-bit High-Resolution CC pairs (CC 0..31 MSB + CC 32..63 LSB within 20ms)
        if cc < 64 && cc != 6 && cc != 38 {
            var map = recentCCByPortChannel[key] ?? [:]
            map[cc] = CC14Candidate(value: val, hostTicks: hostTicks)
            recentCCByPortChannel[key] = map

            if cc >= 32 && cc < 64 {
                let msbCC = cc - 32
                if let msbCand = map[msbCC],
                   hostTicks >= msbCand.hostTicks,
                   ticksToMicroseconds(hostTicks - msbCand.hostTicks) <= 20_000 {
                    let full14 = (Int(msbCand.value) << 7) | Int(val)
                    return makeRecord(
                        hostTicks: hostTicks,
                        direction: .incoming,
                        sourceUniqueID: sourceUniqueID,
                        portName: portName,
                        rawBytes: rawFrame,
                        umpWords: umpWords,
                        kind: .cc14Bit,
                        channel: channel,
                        number: UInt16(msbCC),
                        value: full14,
                        normalizedValue: Double(full14) / 16383.0,
                        summary: "14-Bit CC \(msbCC)/\(cc) = \(full14)",
                        detailAnnotation: "High-Res Pair: CC \(msbCC) (MSB=\(msbCand.value)) + CC \(cc) (LSB=\(val))",
                        controlFingerprint: "\(fpPrefix)|cc14:\(msbCC)"
                    )
                }
            }
        }

        return nil
    }

    private func buildSysExRecord(
        rawBytes: [UInt8],
        umpWords: [UInt32],
        hostTicks: UInt64,
        direction: MIDIPacketDirection,
        sourceUniqueID: Int32,
        portName: String
    ) -> MIDIPacketRecord {
        let payloadWithoutF0: ArraySlice<UInt8>
        if rawBytes.count >= 2 {
            let endIdx = rawBytes.last == 0xF7 ? (rawBytes.count - 1) : rawBytes.count
            payloadWithoutF0 = rawBytes[1..<endIdx]
        } else {
            payloadWithoutF0 = []
        }

        let (mfgName, mfgLen) = MIDINomenclature.manufacturerName(for: payloadWithoutF0)
        let identity = Self.parseUniversalIdentityReply(rawBytes)

        // Compare with previous SysEx of matching length & vendor header to highlight dynamic bytes!
        let headerPrefixLen = min(rawBytes.count, 1 + mfgLen + 1)
        let sigKey = "\(sourceUniqueID)|len:\(rawBytes.count)|hdr:" + rawBytes.prefix(headerPrefixLen).map { String(format: "%02X", $0) }.joined()
        var changedIndices: [Int] = []
        if let prev = previousSysExBySignature[sigKey], prev.count == rawBytes.count {
            for idx in 0..<rawBytes.count where prev[idx] != rawBytes[idx] {
                changedIndices.append(idx)
            }
        }
        previousSysExBySignature[sigKey] = rawBytes

        // Determine fingerprint & value for hidden SysEx controls!
        var fingerprint: String?
        var extractedVal = 0
        var normVal = 0.0

        if identity == nil && direction == .incoming && rawBytes.count >= 4 && rawBytes.count <= 32 {
            if changedIndices.count == 1, let dynIdx = changedIndices.first {
                extractedVal = Int(rawBytes[dynIdx])
                normVal = Double(min(127, extractedVal)) / 127.0
                let masked = rawBytes.enumerated().map { idx, b in
                    idx == dynIdx ? "XX" : String(format: "%02X", b)
                }.joined(separator: "_")
                fingerprint = "src:\(sourceUniqueID)|sysex:\(masked)"
            } else if changedIndices.isEmpty {
                // Single fixed SysEx button or first time seeing this SysEx frame: check penultimate byte as candidate value if 0x00 or 0x7F
                let candidateIdx = max(1 + mfgLen, rawBytes.count - 2)
                if candidateIdx < rawBytes.count - 1 {
                    let candByte = rawBytes[candidateIdx]
                    extractedVal = Int(candByte)
                    normVal = Double(min(127, extractedVal)) / 127.0
                    if candByte == 0x00 || candByte == 0x7F || candByte == 0x01 {
                        let masked = rawBytes.enumerated().map { idx, b in
                            idx == candidateIdx ? "XX" : String(format: "%02X", b)
                        }.joined(separator: "_")
                        fingerprint = "src:\(sourceUniqueID)|sysex:\(masked)"
                    } else {
                        let exact = rawBytes.map { String(format: "%02X", $0) }.joined(separator: "_")
                        fingerprint = "src:\(sourceUniqueID)|sysex:\(exact)"
                    }
                }
            }
        }

        let summary: String
        let detail: String
        if let idReply = identity {
            summary = "Identity Reply: \(idReply.manufacturerName) (FW \(idReply.firmwareString))"
            detail = String(
                format: "Family 0x%04X • Model 0x%04X • Firmware %@",
                idReply.familyCode,
                idReply.modelNumber,
                idReply.firmwareString
            )
        } else {
            let diffTag = changedIndices.isEmpty
                ? ""
                : " • Δ byte\(changedIndices.count > 1 ? "s" : "") \(changedIndices.map { "[\($0)]" }.joined(separator: ","))"
            summary = "SysEx (\(mfgName), \(rawBytes.count) bytes)\(diffTag)"
            detail = "Raw System Exclusive frame • \(rawBytes.prefix(12).map { String(format: "%02X", $0) }.joined(separator: " "))\(rawBytes.count > 12 ? " …" : "")"
        }

        return makeRecord(
            hostTicks: hostTicks,
            direction: direction,
            sourceUniqueID: sourceUniqueID,
            portName: portName,
            rawBytes: rawBytes,
            umpWords: umpWords,
            kind: .sysEx,
            channel: nil,
            number: changedIndices.first.map { UInt16($0) },
            value: extractedVal,
            normalizedValue: normVal,
            summary: summary,
            detailAnnotation: detail,
            changedByteIndices: changedIndices,
            sysExManufacturer: mfgName,
            decodedIdentity: identity,
            controlFingerprint: fingerprint
        )
    }

    public static func parseUniversalIdentityReply(_ bytes: [UInt8]) -> SysExIdentityReply? {
        // Universal Non-Realtime Identity Reply:
        // F0 7E <deviceID> 06 02 <mfg 1 or 3 bytes> <family LSB> <family MSB> <model LSB> <model MSB> <ver 4 bytes> F7
        guard bytes.count >= 15,
              bytes[0] == 0xF0,
              bytes[1] == 0x7E,
              bytes[3] == 0x06,
              bytes[4] == 0x02,
              bytes.last == 0xF7 else {
            return nil
        }

        let devID = bytes[2]
        let mfgStart = 5
        let mfgSlice = bytes[mfgStart..<(bytes.count - 1)]
        let (mfgName, mfgLen) = MIDINomenclature.manufacturerName(for: mfgSlice)
        let idx = mfgStart + mfgLen
        guard idx + 8 <= bytes.count - 1 else { return nil }

        let mfgBytes = Array(bytes[mfgStart..<(mfgStart + mfgLen)])
        let family = UInt16(bytes[idx]) | (UInt16(bytes[idx + 1]) << 7)
        let model = UInt16(bytes[idx + 2]) | (UInt16(bytes[idx + 3]) << 7)
        let fwBytes = Array(bytes[(idx + 4)..<(idx + 8)])

        return SysExIdentityReply(
            deviceID: devID,
            manufacturerBytes: mfgBytes,
            manufacturerName: mfgName,
            familyCode: family,
            modelNumber: model,
            firmwareBytes: fwBytes
        )
    }

    private func buildRealtimeOrCommonRecord(
        rawBytes: [UInt8],
        umpWords: [UInt32],
        hostTicks: UInt64,
        direction: MIDIPacketDirection,
        sourceUniqueID: Int32,
        portName: String
    ) -> MIDIPacketRecord {
        let status = rawBytes[0]
        let kind: MIDIMessageKind
        let summary: String

        switch status {
        case 0xF1:
            kind = .mtcQuarterFrame
            summary = "MTC Quarter Frame (0x\(String(format: "%02X", rawBytes.count > 1 ? rawBytes[1] : 0)))"
        case 0xF2:
            kind = .songPosition
            let pos = rawBytes.count >= 3 ? ((Int(rawBytes[2]) << 7) | Int(rawBytes[1])) : 0
            summary = "Song Position Pointer = \(pos)"
        case 0xF3:
            kind = .songSelect
            summary = "Song Select #\(rawBytes.count > 1 ? rawBytes[1] : 0)"
        case 0xF6:
            kind = .tuneRequest
            summary = "Analog Tune Request"
        case 0xF8:
            kind = .timingClock
            updateClockBPM(hostTicks: hostTicks)
            let bpmStr = estimatedClockBPM.map { String(format: " (%.1f BPM)", $0) } ?? ""
            summary = "Timing Clock 24-PPQN\(bpmStr)"
        case 0xFA:
            kind = .start
            summary = "Transport Start (0xFA)"
        case 0xFB:
            kind = .continuePlay
            summary = "Transport Continue (0xFB)"
        case 0xFC:
            kind = .stop
            summary = "Transport Stop (0xFC)"
        case 0xFE:
            kind = .activeSensing
            summary = "Active Sensing Heartbeat (0xFE)"
        case 0xFF:
            kind = .systemReset
            summary = "System Reset (0xFF)"
        default:
            kind = .unknown
            summary = String(format: "System Byte 0x%02X", status)
        }

        return makeRecord(
            hostTicks: hostTicks,
            direction: direction,
            sourceUniqueID: sourceUniqueID,
            portName: portName,
            rawBytes: rawBytes,
            umpWords: umpWords,
            kind: kind,
            summary: summary,
            detailAnnotation: "System Common / Realtime"
        )
    }

    private func decodeMIDI2Voice(
        w0: UInt32,
        w1: UInt32,
        hostTicks: UInt64,
        direction: MIDIPacketDirection,
        sourceUniqueID: Int32,
        portName: String
    ) -> MIDIPacketRecord {
        let statusNibble = UInt8((w0 >> 20) & 0x0F)
        let ch = UInt8((w0 >> 16) & 0x0F) + 1
        let indexByte = UInt8((w0 >> 8) & 0x7F)
        let rawWordsBytes: [UInt8] = [
            UInt8((w0 >> 24) & 0xFF), UInt8((w0 >> 16) & 0xFF), UInt8((w0 >> 8) & 0xFF), UInt8(w0 & 0xFF),
            UInt8((w1 >> 24) & 0xFF), UInt8((w1 >> 16) & 0xFF), UInt8((w1 >> 8) & 0xFF), UInt8(w1 & 0xFF)
        ]

        let norm = Double(w1) / Double(UInt32.max)
        let summary: String
        switch statusNibble {
        case 0x9:
            let vel16 = UInt16((w1 >> 16) & 0xFFFF)
            summary = "MIDI 2.0 Note On #\(indexByte) Vel16=\(vel16)"
        case 0x8:
            summary = "MIDI 2.0 Note Off #\(indexByte)"
        case 0xB:
            summary = "MIDI 2.0 32-bit CC #\(indexByte) = \(w1)"
        default:
            summary = String(format: "MIDI 2.0 Voice (0x%X) Ch %d", statusNibble, ch)
        }

        return makeRecord(
            hostTicks: hostTicks,
            direction: direction,
            sourceUniqueID: sourceUniqueID,
            portName: portName,
            rawBytes: rawWordsBytes,
            umpWords: [w0, w1],
            kind: .midi2ChannelVoice,
            channel: ch,
            number: UInt16(indexByte),
            value: Int(w1 >> 18),
            normalizedValue: norm,
            summary: summary,
            detailAnnotation: "64-bit Universal MIDI Packet (MIDI 2.0 Protocol)"
        )
    }

    private func updateClockBPM(hostTicks: UInt64) {
        clockTickTimestamps.append(hostTicks)
        if clockTickTimestamps.count > 49 {
            clockTickTimestamps.removeFirst(clockTickTimestamps.count - 49)
        }
        guard clockTickTimestamps.count >= 25,
              let first = clockTickTimestamps.first,
              let last = clockTickTimestamps.last,
              last > first else {
            return
        }
        let intervals = Double(clockTickTimestamps.count - 1)
        let totalMicros = ticksToMicroseconds(last - first)
        let microsPerClock = totalMicros / intervals
        // 24 MIDI clocks per quarter note
        let microsPerBeat = microsPerClock * 24.0
        guard microsPerBeat > 0 else { return }
        let bpm = 60_000_000.0 / microsPerBeat
        if bpm >= 20.0 && bpm <= 320.0 {
            estimatedClockBPM = bpm
        }
    }

    private func makeRecord(
        hostTicks: UInt64,
        direction: MIDIPacketDirection,
        sourceUniqueID: Int32,
        portName: String,
        rawBytes: [UInt8],
        umpWords: [UInt32],
        kind: MIDIMessageKind,
        channel: UInt8? = nil,
        number: UInt16? = nil,
        value: Int = 0,
        normalizedValue: Double = 0,
        summary: String,
        detailAnnotation: String,
        changedByteIndices: [Int] = [],
        sysExManufacturer: String? = nil,
        decodedIdentity: SysExIdentityReply? = nil,
        controlFingerprint: String? = nil
    ) -> MIDIPacketRecord {
        sequenceCounter += 1
        var deltaMicros: Double?
        if !kind.isRealtimeNoise {
            if let prevTicks = lastPacketTicksBySource[sourceUniqueID], hostTicks >= prevTicks {
                deltaMicros = ticksToMicroseconds(hostTicks - prevTicks)
            }
            lastPacketTicksBySource[sourceUniqueID] = hostTicks
        }

        return MIDIPacketRecord(
            sequenceNumber: sequenceCounter,
            timestampHostTicks: hostTicks,
            timestampDate: Date(),
            deltaMicroseconds: deltaMicros,
            direction: direction,
            sourceUniqueID: sourceUniqueID,
            portName: portName,
            rawBytes: rawBytes,
            umpWords: umpWords,
            kind: kind,
            channel: channel,
            number: number,
            value: value,
            normalizedValue: normalizedValue,
            summary: summary,
            detailAnnotation: detailAnnotation,
            changedByteIndices: changedByteIndices,
            sysExManufacturer: sysExManufacturer,
            decodedIdentity: decodedIdentity,
            controlFingerprint: controlFingerprint
        )
    }
}
