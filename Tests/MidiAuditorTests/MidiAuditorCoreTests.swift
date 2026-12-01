import Testing
import Foundation
@testable import MidiAuditorCore

@Suite("MIDI Auditor Core Engine Tests")
struct MidiAuditorCoreTests {

    @Test("Multi-packet SysEx7 UMP round-trip & Universal Identity Reply decoding")
    func sysExUMPRoundTripAndIdentity() {
        let identityReply: [UInt8] = [
            0xF0, 0x7E, 0x00, 0x06, 0x02,
            0x00, 0x20, 0x29, // Focusrite / Novation
            0x42, 0x00,       // Family 0x0042
            0x09, 0x00,       // Model 0x0009
            0x02, 0x04, 0x01, 0x00, // FW 2.4.1.0
            0xF7
        ]

        let umpPackets = MIDIPacketDecoder.encodeToUMPPackets(identityReply)
        // 15 payload bytes (excluding F0/F7) -> 3 SysEx7 chunks (6 + 6 + 3 bytes)
        #expect(umpPackets.count == 3)

        let decoder = MIDIPacketDecoder()
        var allDecoded: [MIDIPacketRecord] = []
        for words in umpPackets {
            let recs = decoder.decodeUMPWords(
                words,
                hostTicks: 1000,
                direction: .incoming,
                sourceUniqueID: 42,
                portName: "Test Port"
            )
            allDecoded.append(contentsOf: recs)
        }

        #expect(allDecoded.count == 1)
        let pkt = allDecoded[0]
        #expect(pkt.kind == .sysEx)
        #expect(pkt.rawBytes == identityReply)
        #expect(pkt.decodedIdentity?.manufacturerName == "Focusrite / Novation")
        #expect(pkt.decodedIdentity?.familyCode == 0x0042)
        #expect(pkt.decodedIdentity?.modelNumber == 0x0009)
        #expect(pkt.decodedIdentity?.firmwareString == "2.4.1.0")
    }

    @Test("SysEx dynamic byte diff detection & hidden control fingerprinting")
    func sysExByteDiffAndDiscovery() {
        let decoder = MIDIPacketDecoder()
        let analyzer = ControlAnalyzer()

        let shiftPress: [UInt8] = [0xF0, 0x00, 0x20, 0x6B, 0x7F, 0x42, 0x7F, 0xF7]
        let shiftRelease: [UInt8] = [0xF0, 0x00, 0x20, 0x6B, 0x7F, 0x42, 0x00, 0xF7]

        let recs1 = decoder.decodeRawBytes(shiftPress, hostTicks: 1000, direction: .incoming, sourceUniqueID: 7, portName: "Arturia DAW")
        let recs2 = decoder.decodeRawBytes(shiftRelease, hostTicks: 2000, direction: .incoming, sourceUniqueID: 7, portName: "Arturia DAW")

        #expect(recs1.count == 1)
        #expect(recs2.count == 1)
        #expect(recs2[0].changedByteIndices == [6])
        #expect(recs2[0].sysExManufacturer == "Arturia")

        let c1 = analyzer.ingest(recs1[0])
        let c2 = analyzer.ingest(recs2[0])
        #expect(c1?.fingerprint == c2?.fingerprint)
        #expect(c2?.effectiveType == .sysExProprietaryControl)
        #expect(c2?.sysExDynamicByteIndex == 6)
        #expect(c2?.observedMin == 0)
        #expect(c2?.observedMax == 127)
    }

    @Test("14-bit CC pair detection merges MSB + LSB into single High-Res control")
    func highRes14BitCCDetection() {
        let decoder = MIDIPacketDecoder()
        let analyzer = ControlAnalyzer()

        // CC 19 MSB = 64, followed immediately by CC 51 LSB = 32 -> (64 << 7) | 32 = 8224
        let msbRecs = decoder.decodeRawBytes([0xB0, 19, 64], hostTicks: 10_000, direction: .incoming, sourceUniqueID: 1, portName: "DJ Deck")
        let lsbRecs = decoder.decodeRawBytes([0xB0, 51, 32], hostTicks: 10_500, direction: .incoming, sourceUniqueID: 1, portName: "DJ Deck")

        for r in msbRecs { analyzer.ingest(r) }
        for r in lsbRecs { analyzer.ingest(r) }

        #expect(lsbRecs.contains { $0.kind == .cc14Bit && $0.value == 8224 })
        #expect(analyzer.orderedControls.count == 1)
        #expect(analyzer.orderedControls.first?.effectiveType == .highRes14BitFader)
        #expect(analyzer.orderedControls.first?.lastValue == 8224)
    }

    @Test("NRPN 14-bit parameter & value assembly")
    func nrpnDecoding() {
        let decoder = MIDIPacketDecoder()
        let analyzer = ControlAnalyzer()

        // NRPN Parameter 1:24 (152), Data Entry MSB = 100, LSB = 5 -> (100 << 7) | 5 = 12805
        let stream: [UInt8] = [
            0xB0, 99, 1,
            0xB0, 98, 24,
            0xB0, 6, 100,
            0xB0, 38, 5
        ]
        let recs = decoder.decodeRawBytes(stream, hostTicks: 50_000, direction: .incoming, sourceUniqueID: 2, portName: "Synth")
        for r in recs { analyzer.ingest(r) }

        let nrpnControls = analyzer.orderedControls.filter { $0.effectiveType == .nrpnControl }
        #expect(nrpnControls.count == 1)
        #expect(nrpnControls[0].addressNumber == 152)
        #expect(nrpnControls[0].lastValue == 12805)
    }

    @Test("Relative encoder classification & Hardware Health jitter/bounce detection")
    func relativeEncoderAndHealthDoctor() {
        let decoder = MIDIPacketDecoder()
        let analyzer = ControlAnalyzer()

        // Feed 2's complement relative encoder ticks on CC 16: +1, +1, +1, -1 (127), -1 (127)
        let encoderValues: [UInt8] = [1, 1, 1, 127, 127]
        for (idx, val) in encoderValues.enumerated() {
            let recs = decoder.decodeRawBytes([0xB0, 16, val], hostTicks: UInt64(idx * 50_000), direction: .incoming, sourceUniqueID: 3, portName: "Encoder Surface")
            for r in recs { analyzer.ingest(r) }
        }

        let enc = analyzer.controlsByFingerprint["src:3|ch:1|cc:16"]
        #expect(enc?.effectiveType == .relativeEncoderTwosComplement)

        // Feed noisy pot jitter on CC 74: 64, 65, 64, 65, 64, 65
        let jitterValues: [UInt8] = [64, 65, 64, 65, 64, 65]
        for (idx, val) in jitterValues.enumerated() {
            let recs = decoder.decodeRawBytes([0xB0, 74, val], hostTicks: UInt64(500_000 + idx * 50_000), direction: .incoming, sourceUniqueID: 3, portName: "Encoder Surface")
            for r in recs { analyzer.ingest(r) }
        }

        let noisyPot = analyzer.controlsByFingerprint["src:3|ch:1|cc:74"]
        #expect((noisyPot?.health.jitterOscillationCount ?? 0) >= 2)
    }

    @Test("TranslationEngine maps SysEx wildcard, Relative Encoder, and Momentary-to-Toggle")
    func translationEngineRules() {
        let decoder = MIDIPacketDecoder()
        let engine = TranslationEngine()
        engine.passThroughUnmapped = false

        // 1. SysEx Shift button -> Ch 1 CC 80
        let sysexRule = TranslationRule(
            name: "SysEx Shift → CC 80",
            sourceChannel: nil,
            triggerKind: .sysExPattern,
            sysExPattern: "F0 00 20 29 02 10 XX F7",
            sysExValueByteIndex: 6,
            transformMode: .directScale,
            outputKind: .controlChange,
            outputChannel: 1,
            outputNumber: 80
        )

        // 2. Relative 2's Comp CC 16 -> Virtual Absolute CC 21
        let relRule = TranslationRule(
            name: "Rel Encoder → Abs CC 21",
            sourceChannel: 1,
            triggerKind: .controlChange,
            triggerNumber: 16,
            transformMode: .relativeTwosCompToAbsolute,
            relativeSensitivity: 2.0,
            outputKind: .controlChange,
            outputChannel: 1,
            outputNumber: 21
        )

        // 3. Momentary Note 36 -> Latching Toggle CC 64
        let toggleRule = TranslationRule(
            name: "Pad C1 → Sustain Toggle",
            sourceChannel: 1,
            triggerKind: .note,
            triggerNumber: 36,
            transformMode: .momentaryToToggle,
            outputKind: .controlChange,
            outputChannel: 1,
            outputNumber: 64
        )

        engine.rules = [sysexRule, relRule, toggleRule]

        // Test SysEx trigger
        let sysexPkt = decoder.decodeRawBytes([0xF0, 0x00, 0x20, 0x29, 0x02, 0x10, 0x7F, 0xF7], direction: .incoming, sourceUniqueID: 1, portName: "Test")[0]
        let res1 = engine.process(sysexPkt)
        #expect(res1.emittedFrames == [[0xB0, 80, 127]])

        // Test Relative Encoder (+2 * sensitivity 2.0 from center 64 -> 68)
        let relPkt = decoder.decodeRawBytes([0xB0, 16, 2], direction: .incoming, sourceUniqueID: 1, portName: "Test")[0]
        let res2 = engine.process(relPkt)
        #expect(res2.emittedFrames == [[0xB0, 21, 68]])

        // Test Momentary -> Toggle (press 1 = 127, release 1 = ignored, press 2 = 0)
        let press1 = decoder.decodeRawBytes([0x90, 36, 100], direction: .incoming, sourceUniqueID: 1, portName: "Test")[0]
        let release1 = decoder.decodeRawBytes([0x80, 36, 0], direction: .incoming, sourceUniqueID: 1, portName: "Test")[0]
        let press2 = decoder.decodeRawBytes([0x90, 36, 95], direction: .incoming, sourceUniqueID: 1, portName: "Test")[0]

        #expect(engine.process(press1).emittedFrames == [[0xB0, 64, 127]])
        #expect(engine.process(release1).emittedFrames.isEmpty)
        #expect(engine.process(press2).emittedFrames == [[0xB0, 64, 0]])
    }

    @Test("MapExporter serializes JSON profile, Markdown report, and CSV cleanly")
    func mapExporterFormats() throws {
        let control = DiscoveredControl(
            fingerprint: "src:1|ch:1|note:36",
            sourceUniqueID: 1,
            portName: "APC Mini",
            channel: 1,
            primaryKind: .noteOn,
            addressNumber: 36,
            customLabel: "Clip Launch 1",
            inferredType: .velocityPad,
            lastValue: 127,
            normalizedValue: 1.0,
            observedMin: 0,
            observedMax: 127,
            ledBookmarks: [LEDBookmark(label: "Green Solid", channel: 1, number: 36, value: 21)]
        )
        let bundle = ControllerProfileBundle(profileName: "APC Mini Audit", controls: [control], translationRules: [])
        let data = try MapExporter.encodeJSONProfile(bundle)
        let decoded = try MapExporter.decodeJSONProfile(data)
        #expect(decoded.profileName == "APC Mini Audit")
        #expect(decoded.controls.count == 1)

        let md = MapExporter.generateMarkdownReport(controllerName: "APC Mini", controls: [control], rules: [])
        #expect(md.contains("Clip Launch 1"))
        #expect(md.contains("Green Solid"))

        let csv = MapExporter.generateCSV(controls: [control])
        #expect(csv.contains("\"Clip Launch 1\""))
    }

    @Test("ControlCapabilityRealizer learns 2-State SysEx, 1-Shot Stateless SysEx, and Continuous SysEx Strip")
    func capabilityRealizerSysExModes() {
        let decoder = MIDIPacketDecoder()
        let realizer = ControlCapabilityRealizer()

        // 1. 2-State Hidden SysEx Button (Press 0x7F -> Release 0x00)
        let press = decoder.decodeRawBytes([0xF0, 0x00, 0x20, 0x29, 0x02, 0x10, 0x7F, 0xF7], direction: .incoming, sourceUniqueID: 10, portName: "Novation DAW")[0]
        let release = decoder.decodeRawBytes([0xF0, 0x00, 0x20, 0x29, 0x02, 0x10, 0x00, 0xF7], direction: .incoming, sourceUniqueID: 10, portName: "Novation DAW")[0]

        let a1 = realizer.ingest(press)
        let a2 = realizer.ingest(release)
        #expect(realizer.lockGeneration == 1)
        #expect(a1 != nil)
        #expect(a2?.hasReleaseState == true)
        #expect(a2?.detectedCategory == .sysExProprietaryControl)
        #expect(a2?.recommendedSuggestion?.proposedRule.sysExPattern == "F0 00 20 29 02 10 XX F7")
        #expect(a2?.recommendedSuggestion?.proposedRule.sysExValueByteIndex == 6)
        #expect(a2?.recommendedSuggestion?.proposedRule.outputKind == .note)

        // 2. Switch to Stateless 1-Shot SysEx Button (identical bytes on 2 presses, no release)
        let shot1 = decoder.decodeRawBytes([0xF0, 0x47, 0x7F, 0x29, 0x62, 0x00, 0x01, 0x04, 0xF7], direction: .incoming, sourceUniqueID: 10, portName: "Akai Port")[0]
        let shot2 = decoder.decodeRawBytes([0xF0, 0x47, 0x7F, 0x29, 0x62, 0x00, 0x01, 0x04, 0xF7], direction: .incoming, sourceUniqueID: 10, portName: "Akai Port")[0]
        _ = realizer.ingest(shot1)
        let shotAnalysis = realizer.ingest(shot2)
        #expect(realizer.lockGeneration == 2)
        #expect(shotAnalysis?.hasReleaseState == false)
        #expect(shotAnalysis?.recommendedSuggestion?.proposedRule.transformMode == .oneShotPulse)

        // Verify One-Shot Pulse rule emits Note On immediately + Auto Note Off delayed frame!
        if let pulseRule = shotAnalysis?.recommendedSuggestion?.proposedRule {
            let engine = TranslationEngine()
            engine.passThroughUnmapped = false
            engine.rules = [pulseRule]
            let pulseOut = engine.process(shot1)
            #expect(pulseOut.emittedFrames == [[0x90, 60, 127]])
            #expect(pulseOut.delayedFrames.count == 1)
            #expect(pulseOut.delayedFrames[0].frame == [0x80, 60, 0])
        }

        // 3. Continuous Proprietary SysEx Ribbon Strip
        realizer.reset()
        for pos: UInt8 in [12, 48, 91, 124] {
            let pkt = decoder.decodeRawBytes([0xF0, 0x00, 0x20, 0x6B, 0x7F, 0x42, 0x05, pos, 0xF7], direction: .incoming, sourceUniqueID: 11, portName: "Arturia")[0]
            _ = realizer.ingest(pkt)
        }
        let stripPkt = decoder.decodeRawBytes([0xF0, 0x00, 0x20, 0x6B, 0x7F, 0x42, 0x05, 127, 0xF7], direction: .incoming, sourceUniqueID: 11, portName: "Arturia")[0]
        let stripAnalysis = realizer.ingest(stripPkt)
        #expect(realizer.lockGeneration == 1)
        #expect(stripAnalysis?.distinctValueCount == 5)
        #expect(stripAnalysis?.recommendedSuggestion?.proposedRule.transformMode == .directScale)
        #expect(stripAnalysis?.recommendedSuggestion?.proposedRule.outputKind == .controlChange)
    }

    @Test("ControlCapabilityRealizer upgrades multi-packet NRPN, 14-Bit CC, and Relative Encoders seamlessly")
    func capabilityRealizerCompositeAndRelative() {
        let decoder = MIDIPacketDecoder()
        let realizer = ControlCapabilityRealizer()

        // 1. Multi-packet NRPN burst stays in lockGeneration == 1 and upgrades to .nrpn
        let nrpnStream: [UInt8] = [0xB0, 99, 1, 0xB0, 98, 24, 0xB0, 6, 80, 0xB0, 38, 12]
        var nrpnAnalysis: LearnedCapabilityAnalysis?
        for rec in decoder.decodeRawBytes(nrpnStream, hostTicks: 1000, direction: .incoming, sourceUniqueID: 5, portName: "Synth") {
            if let a = realizer.ingest(rec) { nrpnAnalysis = a }
        }
        #expect(realizer.lockGeneration == 1)
        #expect(nrpnAnalysis?.detectedCategory == .nrpnControl)
        #expect(nrpnAnalysis?.recommendedSuggestion?.proposedRule.triggerKind == .nrpn)
        #expect(nrpnAnalysis?.recommendedSuggestion?.proposedRule.triggerNumber == 152)

        // 2. 14-bit CC MSB+LSB pair stays in single generation and upgrades to .cc14Bit
        realizer.reset()
        var cc14Analysis: LearnedCapabilityAnalysis?
        for rec in decoder.decodeRawBytes([0xB0, 19, 64, 0xB0, 51, 10], hostTicks: 2000, direction: .incoming, sourceUniqueID: 5, portName: "DJ Deck") {
            if let a = realizer.ingest(rec) { cc14Analysis = a }
        }
        #expect(realizer.lockGeneration == 1)
        #expect(cc14Analysis?.detectedCategory == .highRes14BitFader)
        #expect(cc14Analysis?.recommendedSuggestion?.proposedRule.triggerKind == .cc14Bit)

        // 3. Relative Encoder recognized in 2 ticks and avoids already-used CCs
        realizer.reset()
        let existing = [TranslationRule(name: "Existing CC 20", outputKind: .controlChange, outputChannel: 1, outputNumber: 20)]
        let tick1 = decoder.decodeRawBytes([0xB0, 16, 1], hostTicks: 3000, direction: .incoming, sourceUniqueID: 5, portName: "Encoder")[0]
        let tick2 = decoder.decodeRawBytes([0xB0, 16, 1], hostTicks: 4000, direction: .incoming, sourceUniqueID: 5, portName: "Encoder")[0]
        _ = realizer.ingest(tick1, existingRules: existing)
        let relAnalysis = realizer.ingest(tick2, existingRules: existing)
        #expect(relAnalysis?.detectedCategory == .relativeEncoderTwosComplement)
        #expect(relAnalysis?.recommendedSuggestion?.proposedRule.transformMode == .relativeTwosCompToAbsolute)
        #expect(relAnalysis?.recommendedSuggestion?.proposedRule.outputNumber == 21)
    }

    @Test("Program Selector Wheel (1–127) learns & translates continuously to CC (Direct & Wrap-Safe Jog)")
    func programSelectorWheelTranslation() {
        let decoder = MIDIPacketDecoder()
        let realizer = ControlCapabilityRealizer()
        let analyzer = ControlAnalyzer()

        // Simulate spinning a 1–127 Program Selector wheel: PC 15 -> PC 16 -> PC 17
        var wheelAnalysis: LearnedCapabilityAnalysis?
        for p: UInt8 in [15, 16, 17] {
            let pkt = decoder.decodeRawBytes([0xC0, p], direction: .incoming, sourceUniqueID: 8, portName: "Keyboard")[0]
            analyzer.ingest(pkt)
            wheelAnalysis = realizer.ingest(pkt)
        }

        #expect(realizer.lockGeneration == 1)
        #expect(wheelAnalysis?.detectedCategory == .programEncoderWheel)
        #expect(analyzer.orderedControls.first?.effectiveType == .programEncoderWheel)

        guard let directRule = wheelAnalysis?.recommendedSuggestion?.proposedRule else {
            Issue.record("Expected recommended Program Wheel rule")
            return
        }
        #expect(directRule.triggerKind == .programChange)
        #expect(directRule.transformMode == .directScale)
        #expect(directRule.inputMin == 1)
        #expect(directRule.inputMax == 127)
        #expect(directRule.outputKind == .controlChange)

        // Verify Direct 1–127 -> CC 0–127 translation across the entire wheel!
        let engine = TranslationEngine()
        engine.passThroughUnmapped = false
        engine.rules = [directRule]

        let pc1 = decoder.decodeRawBytes([0xC0, 1], direction: .incoming, sourceUniqueID: 8, portName: "Keyboard")[0]
        let pc64 = decoder.decodeRawBytes([0xC0, 64], direction: .incoming, sourceUniqueID: 8, portName: "Keyboard")[0]
        let pc127 = decoder.decodeRawBytes([0xC0, 127], direction: .incoming, sourceUniqueID: 8, portName: "Keyboard")[0]

        #expect(engine.process(pc1).emittedFrames == [[0xB0, directRule.outputNumber, 0]])
        #expect(engine.process(pc64).emittedFrames == [[0xB0, directRule.outputNumber, 64]])
        #expect(engine.process(pc127).emittedFrames == [[0xB0, directRule.outputNumber, 127]])

        // Verify Wrap-Safe Endless Jog mode unwraps 127 -> 1 CW without jumping back to 0!
        var jogRule = directRule
        jogRule.transformMode = .stepCounterJogToAbsolute
        jogRule.relativeSensitivity = 2.0
        engine.resetState()
        engine.rules = [jogRule]

        let w64 = decoder.decodeRawBytes([0xC0, 64], direction: .incoming, sourceUniqueID: 8, portName: "Keyboard")[0]
        let w126 = decoder.decodeRawBytes([0xC0, 126], direction: .incoming, sourceUniqueID: 8, portName: "Keyboard")[0]
        let w127 = decoder.decodeRawBytes([0xC0, 127], direction: .incoming, sourceUniqueID: 8, portName: "Keyboard")[0]
        let w1Wrap = decoder.decodeRawBytes([0xC0, 1], direction: .incoming, sourceUniqueID: 8, portName: "Keyboard")[0]

        // Seed at 64 -> CC 64
        #expect(engine.process(w64).emittedFrames == [[0xB0, jogRule.outputNumber, 64]])
        engine.resetState()
        // Start near top (126 -> seed ~126), step +1 to 127 (-> 127), wrap CW 127->1 (+1 -> stays clamped at 127 instead of jumping to 0!)
        _ = engine.process(w126)
        #expect(engine.process(w127).emittedFrames == [[0xB0, jogRule.outputNumber, 127]])
        #expect(engine.process(w1Wrap).emittedFrames == [[0xB0, jogRule.outputNumber, 127]])
    }
}
