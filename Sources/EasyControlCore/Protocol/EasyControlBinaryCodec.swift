import Foundation

public enum EasyControlCodecError: LocalizedError, Equatable, Sendable {
    case insufficientData(expected: Int, actual: Int)
    case invalidSceneCount(expected: Int, actual: Int)
    case invalidNibblePacket([UInt8])
    case invalidHandshakeReply([[UInt8]])

    public var errorDescription: String? {
        switch self {
        case .insufficientData(let expected, let actual):
            return "Expected at least \(expected) bytes of scene data, but received \(actual) bytes."
        case .invalidSceneCount(let expected, let actual):
            return "Expected \(expected) scenes, but received \(actual)."
        case .invalidNibblePacket(let bytes):
            let hex = bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
            return "Invalid WORLDE nibble MIDI packet: [\(hex)]."
        case .invalidHandshakeReply(let packets):
            let desc = packets.map { $0.map { String(format: "%02X", $0) }.joined(separator: " ") }.joined(separator: " | ")
            return "Unexpected WORLDE handshake reply: [\(desc)]."
        }
    }
}

public struct HandshakeResult: Equatable, Sendable {
    public let modelID: UInt8
    public let firmwareVersionText: String?
    public let rawPackets: [[UInt8]]

    public init(modelID: UInt8, firmwareVersionText: String?, rawPackets: [[UInt8]]) {
        self.modelID = modelID
        self.firmwareVersionText = firmwareVersionText
        self.rawPackets = rawPackets
    }
}

/// Byte-exact encoder/decoder for WORLDE EasyControl.9 EEPROM scenes and MIDI nibble packets.
/// Reconstructed from `ControlSceneAction` (`+[GetSceneFromDevice]`, `+[SendSceneToDevice:]`, `+[sceneToBytes:]`)
/// and verified against physical `WORLDE easy control` hardware.
public enum EasyControlBinaryCodec {

    // MARK: - Nibble MIDI Packet Framing

    /// Encodes one 8-bit EEPROM byte into the 3-byte MIDI Note-On Channel 1 message (`90 <hi> <lo>`)
    /// used during `SendSceneToDevice:` page writes (`09 90 hi lo` over USB-MIDI).
    public static func encodeWriteNibblePacket(byte: UInt8) -> [UInt8] {
        [0x90, (byte >> 4) & 0x0F, byte & 0x0F]
    }

    /// Encodes the 16-bit/8-bit page count packet (`9B <hi> <lo>`) sent right after `9B 01 03`.
    public static func encodePageCountPacket(pageCount: Int) -> [UInt8] {
        let clamped = max(1, min(255, pageCount))
        return [0x9B, UInt8((clamped >> 4) & 0x0F), UInt8(clamped & 0x0F)]
    }

    /// Checks whether a 3-byte MIDI message is a valid nibble-encoded data reply from the firmware.
    /// Both `0x90` and `0x9B` Note-On status bytes are accepted, with data bytes strictly in `0x00...0x0F`.
    public static func isValidNibbleReplyPacket(_ packet: [UInt8]) -> Bool {
        guard packet.count == 3 else { return false }
        let status = packet[0]
        guard status == 0x90 || status == 0x9B else { return false }
        return packet[1] <= 0x0F && packet[2] <= 0x0F
    }

    /// Unpacks one 8-bit EEPROM byte from a 3-byte MIDI Note-On reply (`status <hi_nibble> <lo_nibble>`).
    public static func decodeNibbleReplyPacket(_ packet: [UInt8]) throws -> UInt8 {
        guard isValidNibbleReplyPacket(packet) else {
            throw EasyControlCodecError.invalidNibblePacket(packet)
        }
        return ((packet[1] & 0x0F) << 4) | (packet[2] & 0x0F)
    }

    /// Validates the incoming MIDI packets returned in response to Handshake (`9B 01 02` + `9B 7E 7D`).
    /// Expected first two 3-byte MIDI packets: `9B 01 02` (ACK) and `9B 01 32` (EasyControl.9 Model ID).
    public static func validateHandshakePackets(_ packets: [[UInt8]]) throws -> HandshakeResult {
        guard let ackIdx = packets.firstIndex(where: { $0 == [0x9B, 0x01, 0x02] }),
              ackIdx + 1 < packets.count else {
            throw EasyControlCodecError.invalidHandshakeReply(packets)
        }
        let modelPkt = packets[ackIdx + 1]
        guard modelPkt.count == 3, modelPkt[0] == 0x9B, modelPkt[1] == 0x01 else {
            throw EasyControlCodecError.invalidHandshakeReply(packets)
        }
        let modelID = modelPkt[2]
        var fwString: String?
        if ackIdx + 2 < packets.count {
            let fwPkt = packets[ackIdx + 2]
            if fwPkt.count == 3, fwPkt[0] == 0x9B {
                fwString = String(format: "%d.%d", fwPkt[1], fwPkt[2])
            }
        }
        return HandshakeResult(modelID: modelID, firmwareVersionText: fwString, rawPackets: packets)
    }

    // MARK: - Single 222-Byte (0xDE) Scene Serialization

    /// Encodes a single `EasyControlScene` into its exact 222-byte (`0xDE`) EEPROM binary representation.
    public static func encodeScene(_ scene: EasyControlScene) -> Data {
        var bytes = [UInt8](repeating: 0x00, count: EasyControlConstants.sceneByteLength)

        // 0x00: Global MIDI Channel (0..15)
        bytes[0x00] = min(15, scene.globalMIDIChannel)

        // 0x01..0x0C (12 bytes): ASCII Scene Name, zero-padded
        let asciiBytes = Array(scene.sceneName.utf8.prefix(12))
        for i in 0..<asciiBytes.count {
            bytes[0x01 + i] = asciiBytes[i]
        }

        // 0x0D..0x16 (2 * 5 = 10 bytes): Mod Button 1 & 2
        // Layout: [AssignType, PadBehavior, CCOrNoteNumber, OnValue, OffValue]
        for m in 0..<2 {
            let mod = m < scene.modButtons.count ? scene.modButtons[m] : ModButtonConfig(ccOrNoteNumber: UInt8(m + 1))
            let base = 0x0D + (m * 5)
            bytes[base + 0] = mod.assignType.rawValue
            bytes[base + 1] = mod.behavior.rawValue
            bytes[base + 2] = min(127, mod.ccOrNoteNumber)
            bytes[base + 3] = min(127, mod.onValue)
            bytes[base + 4] = min(127, mod.offValue)
        }

        // 0x17..0x25 (15 bytes): Reserved extra buttons
        for i in 0..<15 {
            bytes[0x17 + i] = i < scene.reserved.extraButtonsBytes.count ? scene.reserved.extraButtonsBytes[i] : 0
        }

        // 0x26..0x29 (4 bytes): Reserved extra slider
        for i in 0..<4 {
            bytes[0x26 + i] = i < scene.reserved.extraSliderBytes.count ? scene.reserved.extraSliderBytes[i] : 0
        }

        // 0x2A..0x32 (9 bytes): Group Common 1..9 MIDI Channel (0..15 = Ch 1..16, 16 = Global)
        for i in 0..<9 {
            let strip = i < scene.strips.count ? scene.strips[i] : EasyControlScene.factoryDefault(sceneNumber: scene.sceneNumber).strips[i]
            bytes[0x2A + i] = min(16, strip.groupMIDIChannel)
        }
        // 0x33 (1 byte): Reserved 10th group channel
        bytes[0x33] = scene.reserved.extraGroupChannel

        // 0x34..0x57 (4 * 9 = 36 bytes, Structure-of-Arrays): Knobs 1..9
        for i in 0..<9 {
            let knob = i < scene.strips.count ? scene.strips[i].knob : ContinuousControlConfig(ccNumber: UInt8(14 + i))
            bytes[0x34 + i] = knob.isEnabled ? 1 : 0
            bytes[0x3D + i] = min(127, knob.ccNumber)
            bytes[0x46 + i] = min(127, knob.maxValue) // UpperOrRightValue
            bytes[0x4F + i] = min(127, knob.minValue) // LowerOrLeftValue
        }

        // 0x58..0x7F (4 * 10 = 40 bytes, Structure-of-Arrays): Sliders 1..9 + Reserved Slider 10
        for i in 0..<9 {
            let slider = i < scene.strips.count ? scene.strips[i].slider : ContinuousControlConfig(ccNumber: UInt8(3 + i))
            bytes[0x58 + i] = slider.isEnabled ? 1 : 0
            bytes[0x62 + i] = min(127, slider.ccNumber)
            bytes[0x6C + i] = min(127, slider.maxValue) // UpperOrRightValue
            bytes[0x76 + i] = min(127, slider.minValue) // LowerOrLeftValue
        }
        bytes[0x61] = scene.reserved.slider10Enable
        bytes[0x6B] = scene.reserved.slider10CC
        bytes[0x75] = scene.reserved.slider10Upper
        bytes[0x7F] = scene.reserved.slider10Lower

        // 0x80..0xBE (7 * 9 = 63 bytes, Structure-of-Arrays): Channel Buttons 1..9
        // NOTE: Fixes the 2020 app bug where GetSceneFromDevice wrote KeyBehavior instead of PadBehavior at 0x92..0x9A.
        for i in 0..<9 {
            let btn = i < scene.strips.count ? scene.strips[i].button : ChannelButtonConfig(ccOrNoteNumber: UInt8(23 + i))
            bytes[0x80 + i] = btn.assignType.rawValue
            bytes[0x89 + i] = min(127, btn.ccOrNoteNumber)
            bytes[0x92 + i] = btn.behavior.rawValue
            bytes[0x9B + i] = min(127, btn.onValue)
            bytes[0xA4 + i] = min(127, btn.offValue)
            bytes[0xAD + i] = min(127, btn.upperValue)
            bytes[0xB6 + i] = min(127, btn.lowerValue)
        }

        // 0xBF (1 byte): Transport Common MIDI Channel (0..15 = Ch 1..16, 16 = Global)
        bytes[0xBF] = min(16, scene.transportMIDIChannel)

        // 0xC0..0xDD (6 * 5 = 30 bytes): Transport Buttons [REW, PLAY, FF, LOOP, STOP, REC]
        // Layout: [AssignType, CCOrNoteNumber, PadBehavior, MCCDeviceID, MCCCommand]
        for (idx, kind) in TransportButtonKind.eepromOrder.enumerated() {
            let tc = scene.transportConfig(for: kind)
            let base = 0xC0 + (idx * 5)
            bytes[base + 0] = tc.assignType.rawValue
            bytes[base + 1] = min(127, tc.ccNumber)
            bytes[base + 2] = tc.behavior.rawValue
            bytes[base + 3] = min(127, tc.mmcDeviceID)
            bytes[base + 4] = tc.mmcCommand.rawValue
        }

        return Data(bytes)
    }

    /// Decodes a single 222-byte (`0xDE`) binary slice into an `EasyControlScene`.
    public static func decodeScene(_ data: Data, sceneNumber: Int) throws -> EasyControlScene {
        let bytes = Array(data)
        guard bytes.count >= EasyControlConstants.sceneByteLength else {
            throw EasyControlCodecError.insufficientData(
                expected: EasyControlConstants.sceneByteLength,
                actual: bytes.count
            )
        }

        let globalCh = min(15, bytes[0x00] & 0x7F)

        let rawNameSlice = bytes[0x01...0x0C]
        let trimmedNameBytes = rawNameSlice.prefix { $0 != 0x00 && $0 != 0xFF }
        let decodedName = String(bytes: trimmedNameBytes, encoding: .ascii)?
            .trimmingCharacters(in: .controlCharacters) ?? ""
        let sceneName = decodedName.isEmpty ? "SCENE \(sceneNumber)" : decodedName

        var modButtons: [ModButtonConfig] = []
        for m in 0..<2 {
            let base = 0x0D + (m * 5)
            let assign = ButtonAssignType(rawValue: bytes[base + 0]) ?? .noAssign
            let behavior = ButtonBehavior(rawValue: bytes[base + 1]) ?? .momentary
            let ccOrNote = min(127, bytes[base + 2])
            let onVal = min(127, bytes[base + 3])
            let offVal = min(127, bytes[base + 4])
            modButtons.append(
                ModButtonConfig(
                    assignType: assign,
                    behavior: behavior,
                    ccOrNoteNumber: ccOrNote,
                    onValue: onVal,
                    offValue: offVal
                )
            )
        }

        let reserved = EasyControlReservedSlots(
            extraButtonsBytes: Array(bytes[0x17...0x25]),
            extraSliderBytes: Array(bytes[0x26...0x29]),
            extraGroupChannel: bytes[0x33],
            slider10Enable: bytes[0x61],
            slider10CC: bytes[0x6B],
            slider10Upper: bytes[0x75],
            slider10Lower: bytes[0x7F]
        )

        var strips: [ChannelStripConfig] = []
        strips.reserveCapacity(9)
        for i in 0..<9 {
            let groupCh = min(16, bytes[0x2A + i])
            let knob = ContinuousControlConfig(
                isEnabled: bytes[0x34 + i] != 0,
                ccNumber: min(127, bytes[0x3D + i]),
                minValue: min(127, bytes[0x4F + i]),
                maxValue: min(127, bytes[0x46 + i])
            )
            let slider = ContinuousControlConfig(
                isEnabled: bytes[0x58 + i] != 0,
                ccNumber: min(127, bytes[0x62 + i]),
                minValue: min(127, bytes[0x76 + i]),
                maxValue: min(127, bytes[0x6C + i])
            )
            let button = ChannelButtonConfig(
                assignType: ButtonAssignType(rawValue: bytes[0x80 + i]) ?? .noAssign,
                ccOrNoteNumber: min(127, bytes[0x89 + i]),
                behavior: ButtonBehavior(rawValue: bytes[0x92 + i]) ?? .momentary,
                onValue: min(127, bytes[0x9B + i]),
                offValue: min(127, bytes[0xA4 + i]),
                upperValue: min(127, bytes[0xAD + i]),
                lowerValue: min(127, bytes[0xB6 + i])
            )
            strips.append(
                ChannelStripConfig(
                    index: i,
                    groupMIDIChannel: groupCh,
                    knob: knob,
                    slider: slider,
                    button: button
                )
            )
        }

        let transportCh = min(16, bytes[0xBF])

        var transportButtons: [TransportButtonKind: TransportButtonConfig] = [:]
        for (idx, kind) in TransportButtonKind.eepromOrder.enumerated() {
            let base = 0xC0 + (idx * 5)
            let assign = TransportAssignType(rawValue: bytes[base + 0]) ?? .noAssign
            let ccNum = min(127, bytes[base + 1])
            let behavior = ButtonBehavior(rawValue: bytes[base + 2]) ?? .momentary
            let devID = min(127, bytes[base + 3])
            let cmd = MMCCommandType(rawValue: bytes[base + 4]) ?? kind.factoryDefault.mmcCommand
            transportButtons[kind] = TransportButtonConfig(
                assignType: assign,
                ccNumber: ccNum,
                behavior: behavior,
                mmcDeviceID: devID,
                mmcCommand: cmd
            )
        }

        return EasyControlScene(
            sceneNumber: sceneNumber,
            sceneName: sceneName,
            globalMIDIChannel: globalCh,
            modButtons: modButtons,
            strips: strips,
            transportMIDIChannel: transportCh,
            transportButtons: transportButtons,
            reserved: reserved
        )
    }

    // MARK: - Multi-Scene Bank Encoding & Paged Flash Framing

    /// Encodes all 4 scenes into the 888-byte contiguous payload.
    public static func encodeAllScenes(_ scenes: [EasyControlScene]) throws -> Data {
        guard scenes.count == EasyControlConstants.sceneCount else {
            throw EasyControlCodecError.invalidSceneCount(
                expected: EasyControlConstants.sceneCount,
                actual: scenes.count
            )
        }
        var out = Data(capacity: EasyControlConstants.totalScenesByteLength)
        for scene in scenes {
            out.append(encodeScene(scene))
        }
        return out
    }

    /// Splits the 888-byte scene payload into 512-byte (`0x200`) EEPROM pages padded with `0xFF`,
    /// matching `SendSceneToDevice:` (`pages = (length / 512) + 1` -> 2 pages = 1024 bytes).
    public static func buildWritePages(for scenesPayload: Data) -> [[UInt8]] {
        let raw = Array(scenesPayload)
        let pageSize = EasyControlConstants.writePageByteLength
        let pageCount = (raw.count / pageSize) + 1
        return (0..<pageCount).map { pageIdx in
            let start = pageIdx * pageSize
            return (0..<pageSize).map { offset in
                let idx = start + offset
                return idx < raw.count ? raw[idx] : 0xFF
            }
        }
    }

    /// Decodes all 4 scenes from either an 888-byte image or a 1012-byte (`4 * 253`) hardware read buffer.
    public static func decodeAllScenes(from data: Data) throws -> [EasyControlScene] {
        guard data.count >= EasyControlConstants.totalScenesByteLength else {
            throw EasyControlCodecError.insufficientData(
                expected: EasyControlConstants.totalScenesByteLength,
                actual: data.count
            )
        }
        let raw = Array(data)
        return try (0..<EasyControlConstants.sceneCount).map { idx in
            let start = idx * EasyControlConstants.sceneByteLength
            let slice = Data(raw[start..<(start + EasyControlConstants.sceneByteLength)])
            return try decodeScene(slice, sceneNumber: idx + 1)
        }
    }
}
