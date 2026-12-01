import Testing
import Foundation
@testable import EasyControlCore

@Suite("WORLDE EasyControl.9 Core Protocol & Binary Codec Tests")
struct EasyControlCoreTests {

    @Test("All 256 byte values round-trip through 3-byte MIDI Note-On nibble packets")
    func nibblePacketRoundTrip() throws {
        for value in 0...255 {
            let byte = UInt8(value)
            let pkt = EasyControlBinaryCodec.encodeWriteNibblePacket(byte: byte)
            #expect(pkt.count == 3)
            #expect(pkt[0] == 0x90)
            #expect(pkt[1] <= 0x0F)
            #expect(pkt[2] <= 0x0F)
            #expect(EasyControlBinaryCodec.isValidNibbleReplyPacket(pkt))

            let decoded = try EasyControlBinaryCodec.decodeNibbleReplyPacket(pkt)
            #expect(decoded == byte)

            // Also verify 0x9B status reply packets from hardware read loop
            let ch12Reply: [UInt8] = [0x9B, pkt[1], pkt[2]]
            #expect(try EasyControlBinaryCodec.decodeNibbleReplyPacket(ch12Reply) == byte)
        }

        // Normal knob CC or velocity=127 Note-On must be rejected as nibble packets
        #expect(!EasyControlBinaryCodec.isValidNibbleReplyPacket([0xB0, 0x0E, 0x7F]))
        #expect(!EasyControlBinaryCodec.isValidNibbleReplyPacket([0x90, 0x24, 0x7F]))
    }

    @Test("Handshake validation parses ACK, EasyControl.9 model 0x32, and firmware version")
    func handshakeValidation() throws {
        let packets: [[UInt8]] = [
            [0x9B, 0x01, 0x02],
            [0x9B, 0x01, 0x32],
            [0x9B, 0x01, 0x08]
        ]
        let hs = try EasyControlBinaryCodec.validateHandshakePackets(packets)
        #expect(hs.modelID == EasyControlConstants.easyControlModelID)
        #expect(hs.firmwareVersionText == "1.8")
    }

    @Test("222-byte scene binary layout & Button 1-9 Toggle behavior bug fix")
    func singleSceneBinaryOffsetsAndRoundTrip() throws {
        var scene = EasyControlScene.factoryDefault(sceneNumber: 2)
        scene.sceneName = "LIVE SET A"
        scene.globalMIDIChannel = 4 // Ch 5

        // Customize Mod Button 2 to Note Toggle
        scene.modButtons[1] = ModButtonConfig(
            assignType: .note,
            behavior: .toggle,
            ccOrNoteNumber: 60,
            onValue: 120,
            offValue: 10
        )

        // Customize Strip 3 (index 2) including Toggle behavior on Channel Button 3
        scene.strips[2].groupMIDIChannel = 9 // Ch 10
        scene.strips[2].knob = ContinuousControlConfig(isEnabled: false, ccNumber: 74, minValue: 12, maxValue: 110)
        scene.strips[2].slider = ContinuousControlConfig(isEnabled: true, ccNumber: 7, minValue: 20, maxValue: 125)
        scene.strips[2].button = ChannelButtonConfig(
            assignType: .controlChange,
            ccOrNoteNumber: 64,
            behavior: .toggle, // Critical: 2020 app lost Toggle on hardware read due to KeyBehavior/PadBehavior mismatch!
            onValue: 127,
            offValue: 0,
            upperValue: 99,
            lowerValue: 11
        )

        // Customize Transport PLAY to MMC Play
        scene.transportMIDIChannel = 2 // Ch 3
        scene.setTransportConfig(
            TransportButtonConfig(assignType: .mmc, ccNumber: 45, behavior: .toggle, mmcDeviceID: 127, mmcCommand: .play),
            for: .play
        )

        let data = EasyControlBinaryCodec.encodeScene(scene)
        #expect(data.count == 222)

        let raw = Array(data)
        #expect(raw[0x00] == 4)
        #expect(String(bytes: raw[0x01...0x0A], encoding: .ascii) == "LIVE SET A")
        #expect(raw[0x2A + 2] == 9)      // Strip 3 Group Channel
        #expect(raw[0x34 + 2] == 0)      // Knob 3 Disable
        #expect(raw[0x3D + 2] == 74)     // Knob 3 CC
        #expect(raw[0x46 + 2] == 110)    // Knob 3 Max
        #expect(raw[0x4F + 2] == 12)     // Knob 3 Min
        #expect(raw[0x92 + 2] == 1)      // Button 3 Toggle behavior at 0x92 + i
        #expect(raw[0xBF] == 2)          // Transport Common Ch

        let decoded = try EasyControlBinaryCodec.decodeScene(data, sceneNumber: 2)
        #expect(decoded == scene)
        #expect(decoded.strips[2].button.behavior == .toggle)
    }

    @Test("Live physical WORLDE easy control Scene 1 EEPROM capture round-trips losslessly")
    func realHardwareEEPROMDumpRoundTrip() throws {
        // Exact 222 bytes captured live via CoreMIDI from physical WORLDE easy control Scene 1
        let liveScene1Hex = """
        00 53 43 45 4E 45 20 31 00 00 00 00 00 01 00 01 \
        7F 00 01 00 02 7F 00 73 1D 04 00 00 00 00 00 00 \
        00 00 00 00 00 00 00 1D 04 00 00 00 00 00 00 00 \
        00 00 00 00 01 01 01 01 01 01 01 01 01 0E 0F 10 \
        11 12 13 14 15 16 7F 7F 7F 7F 7F 7F 7F 7F 7F 00 \
        00 00 00 00 00 00 00 00 01 01 01 01 01 01 01 01 \
        01 04 03 04 05 06 07 08 09 0A 0B FF 7F 7F 7F 7F \
        7F 7F 7F 7F 7F 00 00 00 00 00 00 00 00 00 00 00 \
        01 01 01 01 01 01 01 01 01 17 18 19 1A 1B 1C 1D \
        1E 1F 00 00 00 00 00 00 00 00 00 7F 7F 7F 7F 7F \
        7F 7F 7F 7F 00 00 00 00 00 00 00 00 00 00 00 00 \
        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 \
        01 2F 00 7F 04 01 2D 00 7F 02 01 30 00 7F 03 01 \
        31 00 7F 01 01 2E 00 7F 00 01 2C 00 7F 05
        """
        let bytes = liveScene1Hex
            .split(whereSeparator: \.isWhitespace)
            .compactMap { UInt8($0, radix: 16) }
        #expect(bytes.count == 222)

        let decoded = try EasyControlBinaryCodec.decodeScene(Data(bytes), sceneNumber: 1)
        #expect(decoded.sceneName == "SCENE 1")
        #expect(decoded.globalMIDIChannel == 0)
        #expect(decoded.strips.map(\.knob.ccNumber) == [14, 15, 16, 17, 18, 19, 20, 21, 22])
        #expect(decoded.strips.map(\.slider.ccNumber) == [3, 4, 5, 6, 7, 8, 9, 10, 11])
        #expect(decoded.strips.map(\.button.ccOrNoteNumber) == [23, 24, 25, 26, 27, 28, 29, 30, 31])
        #expect(decoded.transportConfig(for: .rew).ccNumber == 47)
        #expect(decoded.transportConfig(for: .rec).ccNumber == 44)
        #expect(decoded.transportConfig(for: .rec).mmcCommand == .recordStrobe)

        let reencoded = EasyControlBinaryCodec.encodeScene(decoded)
        #expect(Array(reencoded) == bytes)
    }

    @Test("4-scene bank builds 2 x 512-byte EEPROM pages padded with 0xFF")
    func multiScenePagingAndWriteFraming() throws {
        let scenes = EasyControlPresetDocument.factoryScenes()
        let payload = try EasyControlBinaryCodec.encodeAllScenes(scenes)
        #expect(payload.count == 888)

        let pages = EasyControlBinaryCodec.buildWritePages(for: payload)
        #expect(pages.count == 2)
        #expect(pages[0].count == 512)
        #expect(pages[1].count == 512)
        #expect(EasyControlBinaryCodec.encodePageCountPacket(pageCount: pages.count) == [0x9B, 0x00, 0x02])

        // Bytes 888..<1024 (indices 376..<512 of page 2) must be 0xFF
        for idx in 376..<512 {
            #expect(pages[1][idx] == 0xFF)
        }

        let combined = Data(pages[0] + pages[1])
        let decodedBack = try EasyControlBinaryCodec.decodeAllScenes(from: combined)
        #expect(decodedBack == scenes)
    }

    @Test("Live MIDI decoder parses CC, Note On/Off, and Universal SysEx MMC")
    func liveMIDIDecoding() {
        let ccEvt = LiveMIDIEvent.decode(bytes: [0xB0, 14, 99])
        #expect(ccEvt.kind == .controlChange(channel: 1, cc: 14, value: 99))

        let noteOffZeroVel = LiveMIDIEvent.decode(bytes: [0x92, 60, 0])
        #expect(noteOffZeroVel.kind == .noteOff(channel: 3, note: 60, velocity: 0))

        let mmcPlay = LiveMIDIEvent.decode(bytes: [0xF0, 0x7F, 0x7F, 0x06, 0x02, 0xF7])
        #expect(mmcPlay.kind == .mmcCommand(deviceID: 127, subID: 2))
        #expect(mmcPlay.summary.contains("Play"))
    }
}
