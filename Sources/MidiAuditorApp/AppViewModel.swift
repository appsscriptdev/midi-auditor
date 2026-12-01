import SwiftUI
import AppKit
import UniformTypeIdentifiers
import MidiAuditorCore

enum SidebarSection: String, CaseIterable, Identifiable {
    case rawMonitor = "Raw Wire Monitor"
    case controllerMap = "Control Map & Audit"
    case ledProbe = "LED & Output Probe"
    case virtualRemapper = "Virtual MIDI Translator"
    case hardwareBus = "Hardware & USB X-Ray"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .rawMonitor: return "waveform.path.ecg.rectangle"
        case .controllerMap: return "slider.horizontal.below.square.filled.and.square"
        case .ledProbe: return "light.panel.fill"
        case .virtualRemapper: return "arrow.triangle.branch"
        case .hardwareBus: return "cable.connector.horizontal"
        }
    }

    var subtitle: String {
        switch self {
        case .rawMonitor: return "Hex, bits, SysEx diff & scope"
        case .controllerMap: return "Auto-discover & blueprint"
        case .ledProbe: return "Test pad colors & feedback"
        case .virtualRemapper: return "Uncommon → Common MIDI"
        case .hardwareBus: return "Ports, USB VID/PID & pings"
        }
    }
}

enum LEDSweepMode: String, CaseIterable, Identifiable {
    case velocityPalette = "Sweep Velocities (0→127 Color Finder)"
    case noteRange = "Sweep Notes (Find All Pads/LEDs)"
    case channelModes = "Sweep Channels 1→16 (Solid/Blink/Pulse)"
    case ccRingValues = "Sweep CC Values (0→127 Encoder Ring)"

    var id: String { rawValue }
}

@Observable
@MainActor
final class AppViewModel {
    let midiManager = CoreMIDIManager()
    let controlAnalyzer = ControlAnalyzer()
    let capabilityRealizer = ControlCapabilityRealizer()

    var selectedSection: SidebarSection = .rawMonitor
    var showSimulatedDeck: Bool = true
    var statusBannerText: String = ""

    // Endpoints & USB Hardware
    var sources: [MIDIEndpointDescriptor] = []
    var destinations: [MIDIEndpointDescriptor] = []
    var usbDevices: [USBHardwareDescriptor] = []
    var listenToAllSources: Bool = true
    var enabledSourceIDs: Set<Int32> = []
    var selectedDestinationID: Int32 = CoreMIDIManager.simulatedDeckUniqueID
    var discoveredIdentities: [SysExIdentityReply] = []

    // Live Stream State
    var packets: [MIDIPacketRecord] = []
    var isStreamPaused: Bool = false
    var hideRealtimeClockNoise: Bool = true
    var showVirtualAndOutgoingInStream: Bool = true
    var streamSearchText: String = ""
    var streamFilterKind: MIDIMessageKind? = nil
    var selectedPacketID: UUID? = nil
    var autoSelectLatestPacket: Bool = true
    var estimatedClockBPM: Double? = nil
    var totalPacketsCaptured: Int = 0

    // Discovered Controller Map State
    var controls: [DiscoveredControl] = []
    var selectedControlFingerprint: String? = nil
    var lastTouchedFingerprint: String? = nil
    var surveyAutoFollowTouch: Bool = true
    var profileTitle: String = "My MIDI Controller"

    // LED & Output Probe State
    var ledChannel: UInt8 = 1
    var ledMessageKind: MIDIMessageKind = .noteOn
    var ledTargetNumber: UInt8 = 36
    var ledVelocityOrValue: UInt8 = 127
    var ledAutoNoteOffOnRelease: Bool = false
    var ledSweepMode: LEDSweepMode = .velocityPalette
    var ledSweepStart: Int = 0
    var ledSweepEnd: Int = 127
    var ledSweepIntervalMs: Int = 140
    var isLEDSweeping: Bool = false
    var currentSweepCursor: Int = 0
    var bookmarkLabelDraft: String = "Red Solid"
    var customHexCommand: String = "F0 7E 7F 06 01 F7"
    private var sweepTask: Task<Void, Never>?

    // Virtual MIDI Translator State
    var virtualTranslatorEnabled: Bool = true
    var passThroughUnmapped: Bool = true
    var bridgeVirtualInToHardware: Bool = true
    var translationRules: [TranslationRule] = []
    var selectedRuleID: UUID? = nil

    // Smart MIDI Learn & Capability Realizer State
    var isLearningTranslatorInput: Bool = false
    var learningTargetRuleID: UUID? = nil
    var learnLockCurrentControl: Bool = false
    var learnRapidAutoMap: Bool = false
    var currentLearnAnalysis: LearnedCapabilityAnalysis? = nil
    private var rapidRuleIDByGeneration: [Int: UUID] = [:]

    // Built-In Simulated Quirky Hardware Deck State
    var simPadLEDStates: [UInt8: (velocity: UInt8, channel: UInt8)] = [:]
    var simEncoderRingValue: UInt8 = 64
    var simHighResFaderPosition: Double = 0.5
    var simNRPNFilterCutoff: Double = 0.35
    var simRelativeKnobAngle: Double = 0.0
    var simNoisyPotEnabled: Bool = false
    var simShiftHeld: Bool = false

    init() {
        setupCallbacks()
        midiManager.start()
        refreshHardwareAndPorts()

        // Default to showing the Simulated Hardware Deck if no physical controller is attached right now
        let hasPhysicalMIDI = sources.contains { $0.uniqueID != CoreMIDIManager.simulatedDeckUniqueID }
        showSimulatedDeck = !hasPhysicalMIDI
        if let firstPhysicalDest = destinations.first(where: { $0.uniqueID != CoreMIDIManager.simulatedDeckUniqueID }) {
            selectedDestinationID = firstPhysicalDest.uniqueID
        } else {
            selectedDestinationID = CoreMIDIManager.simulatedDeckUniqueID
        }
        statusBannerText = midiManager.lastStatusMessage
    }

    private func setupCallbacks() {
        midiManager.onPacketsBatch = { [weak self] batch, updatedRules, bpm in
            guard let self else { return }
            self.handleIncomingBatch(batch, updatedRules: updatedRules, bpm: bpm)
        }

        midiManager.onEndpointsChanged = { [weak self] in
            guard let self else { return }
            self.refreshHardwareAndPorts()
        }

        midiManager.onSimulatedDeckFeedbackReceived = { [weak self] rawBytes in
            guard let self else { return }
            self.applyFeedbackToSimulatedDeck(rawBytes)
        }
    }

    func refreshHardwareAndPorts() {
        midiManager.refreshConnections()
        let ep = midiManager.currentEndpoints(includeSimulatedDeck: true)
        sources = ep.sources
        destinations = ep.destinations
        usbDevices = CoreMIDIManager.scanUSBHardwareDevices()
        statusBannerText = midiManager.lastStatusMessage

        if enabledSourceIDs.isEmpty {
            enabledSourceIDs = Set(sources.map(\.uniqueID))
        }

        if !destinations.contains(where: { $0.uniqueID == selectedDestinationID }) {
            if let physical = destinations.first(where: { $0.uniqueID != CoreMIDIManager.simulatedDeckUniqueID }) {
                selectedDestinationID = physical.uniqueID
            } else if let first = destinations.first {
                selectedDestinationID = first.uniqueID
            }
        }
    }

    func toggleSourceEnabled(_ id: Int32) {
        if enabledSourceIDs.contains(id) {
            enabledSourceIDs.remove(id)
        } else {
            enabledSourceIDs.insert(id)
        }
        midiManager.setSourceFilter(listenToAll: listenToAllSources, enabledIDs: enabledSourceIDs)
    }

    func syncSourceFilter() {
        midiManager.setSourceFilter(listenToAll: listenToAllSources, enabledIDs: enabledSourceIDs)
    }

    private func handleIncomingBatch(
        _ batch: [MIDIPacketRecord],
        updatedRules: [TranslationRule]?,
        bpm: Double?
    ) {
        if let bpm {
            estimatedClockBPM = bpm
        }

        if let updatedRules {
            translationRules = updatedRules
        }

        var didDiscoverOrUpdateControl = false

        for pkt in batch {
            if let idReply = pkt.decodedIdentity, !discoveredIdentities.contains(idReply) {
                discoveredIdentities.append(idReply)
            }

            if pkt.direction == .incoming && !pkt.kind.isRealtimeNoise {
                if controlAnalyzer.ingest(pkt) != nil {
                    didDiscoverOrUpdateControl = true
                }
                if isLearningTranslatorInput {
                    processTranslatorLearnPacket(pkt)
                }
            }
        }

        if didDiscoverOrUpdateControl {
            controls = controlAnalyzer.orderedControls
            lastTouchedFingerprint = controlAnalyzer.lastTouchedFingerprint
            if surveyAutoFollowTouch, let touched = lastTouchedFingerprint {
                selectedControlFingerprint = touched
            } else if selectedControlFingerprint == nil {
                selectedControlFingerprint = controls.first?.fingerprint
            }
        }

        guard !isStreamPaused else { return }

        let filteredIncoming = batch.filter { pkt in
            if hideRealtimeClockNoise && pkt.kind.isRealtimeNoise {
                return false
            }
            if !showVirtualAndOutgoingInStream && pkt.direction != .incoming {
                return false
            }
            return true
        }

        guard !filteredIncoming.isEmpty else { return }
        totalPacketsCaptured += filteredIncoming.count
        packets.append(contentsOf: filteredIncoming)
        if packets.count > 1500 {
            packets.removeFirst(packets.count - 1500)
        }

        if autoSelectLatestPacket, let latest = filteredIncoming.last {
            selectedPacketID = latest.id
        } else if selectedPacketID == nil {
            selectedPacketID = packets.last?.id
        }
    }

    // MARK: - Filtered Stream & Selections

    var filteredPackets: [MIDIPacketRecord] {
        packets.filter { pkt in
            if hideRealtimeClockNoise && pkt.kind.isRealtimeNoise { return false }
            if !showVirtualAndOutgoingInStream && pkt.direction != .incoming { return false }
            if let kind = streamFilterKind, pkt.kind != kind { return false }
            if !streamSearchText.isEmpty {
                let q = streamSearchText.lowercased()
                let matches = pkt.summary.lowercased().contains(q)
                    || pkt.hexString.lowercased().contains(q)
                    || pkt.portName.lowercased().contains(q)
                    || pkt.detailAnnotation.lowercased().contains(q)
                if !matches { return false }
            }
            return true
        }
    }

    var selectedPacket: MIDIPacketRecord? {
        guard let id = selectedPacketID else { return filteredPackets.last }
        return packets.first(where: { $0.id == id }) ?? filteredPackets.last
    }

    var selectedControl: DiscoveredControl? {
        if let fp = selectedControlFingerprint, let found = controls.first(where: { $0.fingerprint == fp }) {
            return found
        }
        if let touched = lastTouchedFingerprint, let found = controls.first(where: { $0.fingerprint == touched }) {
            return found
        }
        return controls.first
    }

    func clearStream() {
        packets.removeAll()
        selectedPacketID = nil
        totalPacketsCaptured = 0
    }

    func resetControlMap() {
        controlAnalyzer.reset()
        controls.removeAll()
        selectedControlFingerprint = nil
        lastTouchedFingerprint = nil
    }

    // MARK: - Control Map Editing & Quick Actions

    func updateControlLabel(fingerprint: String, label: String, notes: String? = nil) {
        controlAnalyzer.renameControl(fingerprint: fingerprint, newLabel: label, notes: notes)
        controls = controlAnalyzer.orderedControls
    }

    func updateControlTypeOverride(fingerprint: String, overrideType: InferredControlHardwareType?) {
        controlAnalyzer.setTypeOverride(fingerprint: fingerprint, overrideType: overrideType)
        controls = controlAnalyzer.orderedControls
    }

    func jumpToLEDProbe(for control: DiscoveredControl) {
        // Match destination port to control's source port if possible
        if control.sourceUniqueID == CoreMIDIManager.simulatedDeckUniqueID {
            selectedDestinationID = CoreMIDIManager.simulatedDeckUniqueID
        } else if let matchingDest = destinations.first(where: {
            $0.displayName.localizedCaseInsensitiveContains(control.portName)
            || control.portName.localizedCaseInsensitiveContains($0.displayName)
        }) {
            selectedDestinationID = matchingDest.uniqueID
        }

        ledChannel = control.channel ?? 1
        if control.primaryKind == .controlChange || control.primaryKind == .cc14Bit {
            ledMessageKind = .controlChange
            ledTargetNumber = UInt8(clamping: control.addressNumber ?? 0)
        } else {
            ledMessageKind = .noteOn
            ledTargetNumber = UInt8(clamping: control.addressNumber ?? 36)
        }
        selectedControlFingerprint = control.fingerprint
        selectedSection = .ledProbe
    }

    func quickPulseLED(for control: DiscoveredControl, on: Bool, velocity: UInt8 = 127) {
        let destID = matchingDestinationID(for: control.portName, sourceID: control.sourceUniqueID)
        let destName = destinations.first(where: { $0.uniqueID == destID })?.displayName ?? control.portName
        let chNibble = UInt8(((control.channel ?? 1) - 1) & 0x0F)
        let num = UInt8(clamping: control.addressNumber ?? 60)

        let bytes: [UInt8]
        if control.primaryKind == .controlChange || control.primaryKind == .cc14Bit {
            bytes = [0xB0 | chNibble, num, on ? velocity : 0]
        } else {
            bytes = on ? [0x90 | chNibble, num, velocity] : [0x80 | chNibble, num, 0]
        }
        midiManager.sendBytes(bytes, toDestinationUniqueID: destID, destinationName: destName)
    }

    private func matchingDestinationID(for portName: String, sourceID: Int32) -> Int32 {
        if sourceID == CoreMIDIManager.simulatedDeckUniqueID {
            return CoreMIDIManager.simulatedDeckUniqueID
        }
        if let exact = destinations.first(where: { $0.displayName == portName || $0.name == portName }) {
            return exact.uniqueID
        }
        if let partial = destinations.first(where: {
            $0.uniqueID != CoreMIDIManager.simulatedDeckUniqueID &&
            ($0.displayName.localizedCaseInsensitiveContains(portName) || portName.localizedCaseInsensitiveContains($0.displayName))
        }) {
            return partial.uniqueID
        }
        return selectedDestinationID
    }

    // MARK: - LED & Output Probe Actions

    var selectedDestinationName: String {
        destinations.first(where: { $0.uniqueID == selectedDestinationID })?.displayName ?? "Selected Output"
    }

    func sendLEDTestValue(number: UInt8? = nil, value: UInt8? = nil, channel: UInt8? = nil, forceNoteOff: Bool = false) {
        let ch = min(16, max(1, channel ?? ledChannel))
        let chNibble = UInt8((ch - 1) & 0x0F)
        let num = (number ?? ledTargetNumber) & 0x7F
        let val = (value ?? ledVelocityOrValue) & 0x7F

        let bytes: [UInt8]
        if forceNoteOff {
            bytes = [0x80 | chNibble, num, 0]
        } else {
            switch ledMessageKind {
            case .controlChange:
                bytes = [0xB0 | chNibble, num, val]
            case .polyAftertouch:
                bytes = [0xA0 | chNibble, num, val]
            case .noteOff:
                bytes = [0x80 | chNibble, num, val]
            default:
                bytes = val == 0 ? [0x80 | chNibble, num, 0] : [0x90 | chNibble, num, val]
            }
        }
        midiManager.sendBytes(bytes, toDestinationUniqueID: selectedDestinationID, destinationName: selectedDestinationName)
    }

    func sendRawHex(_ hexString: String) {
        guard let bytes = MIDIPacketDecoder.parseHexBytes(hexString), !bytes.isEmpty else {
            statusBannerText = "Invalid Hex Format — Use hex bytes like '90 3C 7F' or 'F0 7E 7F 06 01 F7'"
            return
        }
        let ok = midiManager.sendBytes(bytes, toDestinationUniqueID: selectedDestinationID, destinationName: selectedDestinationName)
        statusBannerText = ok
            ? "Sent \(bytes.count) bytes to \(selectedDestinationName)"
            : "Queued \(bytes.count) bytes (Check destination port connection)"
    }

    func appendRolandChecksumToCustomHex() {
        guard var bytes = MIDIPacketDecoder.parseHexBytes(customHexCommand), bytes.count >= 6 else { return }
        let hasF7 = (bytes.last == 0xF7)
        if hasF7 { bytes.removeLast() }
        // Roland checksum typically covers address + data after 5-byte header (F0 41 dev model cmd ...)
        let startIdx = min(5, bytes.count - 1)
        let sum = bytes[startIdx..<bytes.count].reduce(0) { ($0 + Int($1)) & 0x7F }
        let checksum = UInt8((128 - sum) & 0x7F)
        bytes.append(checksum)
        bytes.append(0xF7)
        customHexCommand = bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    func sendAllLEDsOffPanic() {
        stopLEDSweep()
        let chNibble = UInt8((ledChannel - 1) & 0x0F)
        var bulk: [UInt8] = [
            0xB0 | chNibble, 123, 0, // All Notes Off
            0xB0 | chNibble, 120, 0  // All Sound Off
        ]
        for note: UInt8 in 0...127 {
            bulk.append(contentsOf: [0x80 | chNibble, note, 0])
        }
        midiManager.sendBytes(bulk, toDestinationUniqueID: selectedDestinationID, destinationName: selectedDestinationName)
        simPadLEDStates.removeAll()
        statusBannerText = "Sent All Notes Off + 0-Velocity Reset across 0–127"
    }

    func startLEDSweep() {
        stopLEDSweep()
        isLEDSweeping = true

        let startVal: Int
        let endVal: Int
        switch ledSweepMode {
        case .channelModes:
            startVal = 1
            endVal = 16
        default:
            startVal = max(0, min(127, ledSweepStart))
            endVal = max(startVal, min(127, ledSweepEnd))
        }
        currentSweepCursor = startVal

        sweepTask = Task { [weak self] in
            guard let self else { return }
            var cursor = startVal
            while !Task.isCancelled && cursor <= endVal {
                self.currentSweepCursor = cursor
                self.fireSweepStep(cursor)
                let delayNs = UInt64(max(35, self.ledSweepIntervalMs)) * 1_000_000
                try? await Task.sleep(nanoseconds: delayNs)
                if Task.isCancelled { break }
                cursor += 1
            }
            self.isLEDSweeping = false
        }
    }

    func stopLEDSweep() {
        sweepTask?.cancel()
        sweepTask = nil
        isLEDSweeping = false
    }

    func stepLEDSweep(delta: Int) {
        stopLEDSweep()
        let minBound = ledSweepMode == .channelModes ? 1 : 0
        let maxBound = ledSweepMode == .channelModes ? 16 : 127
        currentSweepCursor = min(maxBound, max(minBound, currentSweepCursor + delta))
        fireSweepStep(currentSweepCursor)
    }

    private func fireSweepStep(_ cursor: Int) {
        switch ledSweepMode {
        case .velocityPalette:
            ledVelocityOrValue = UInt8(clamping: cursor)
            sendLEDTestValue(value: ledVelocityOrValue)
        case .noteRange:
            if cursor > 0 && ledAutoNoteOffOnRelease {
                sendLEDTestValue(number: UInt8(clamping: cursor - 1), forceNoteOff: true)
            }
            ledTargetNumber = UInt8(clamping: cursor)
            sendLEDTestValue(number: ledTargetNumber)
        case .channelModes:
            ledChannel = UInt8(clamping: cursor)
            sendLEDTestValue(channel: ledChannel)
        case .ccRingValues:
            ledMessageKind = .controlChange
            ledVelocityOrValue = UInt8(clamping: cursor)
            sendLEDTestValue(value: ledVelocityOrValue)
        }
    }

    func bookmarkCurrentLEDState() {
        let bookmark = LEDBookmark(
            label: bookmarkLabelDraft.isEmpty ? "Vel \(ledVelocityOrValue)" : bookmarkLabelDraft,
            channel: ledChannel,
            messageKind: ledMessageKind,
            number: ledTargetNumber,
            value: ledVelocityOrValue
        )

        // Attach to matching control if discovered, or currently selected control
        let matchingFP = controls.first(where: {
            $0.addressNumber == UInt16(ledTargetNumber) && ($0.channel == ledChannel || $0.channel == nil)
        })?.fingerprint ?? selectedControlFingerprint

        if let fp = matchingFP {
            controlAnalyzer.addLEDBookmark(to: fp, bookmark: bookmark)
            controls = controlAnalyzer.orderedControls
            statusBannerText = "Saved LED state '\(bookmark.label)' (Ch \(ledChannel), Val \(ledVelocityOrValue)) to Control Map"
        } else {
            statusBannerText = "Touch or select a control in Control Map first to attach LED bookmarks!"
        }
    }

    func fireBookmark(_ bookmark: LEDBookmark, on control: DiscoveredControl) {
        let destID = matchingDestinationID(for: control.portName, sourceID: control.sourceUniqueID)
        let destName = destinations.first(where: { $0.uniqueID == destID })?.displayName ?? control.portName
        if let hex = bookmark.rawHexOverride, let bytes = MIDIPacketDecoder.parseHexBytes(hex) {
            midiManager.sendBytes(bytes, toDestinationUniqueID: destID, destinationName: destName)
            return
        }
        let chNibble = UInt8((bookmark.channel - 1) & 0x0F)
        let status: UInt8 = bookmark.messageKind == .controlChange ? (0xB0 | chNibble) : (0x90 | chNibble)
        midiManager.sendBytes([status, bookmark.number & 0x7F, bookmark.value & 0x7F], toDestinationUniqueID: destID, destinationName: destName)
    }

    func echoPacketBackToHardware(_ packet: MIDIPacketRecord) {
        let destID = matchingDestinationID(for: packet.portName, sourceID: packet.sourceUniqueID)
        let destName = destinations.first(where: { $0.uniqueID == destID })?.displayName ?? packet.portName
        midiManager.sendBytes(packet.rawBytes, toDestinationUniqueID: destID, destinationName: destName)
        statusBannerText = "Echoed [\(packet.hexString)] → \(destName)"
    }

    // MARK: - Virtual MIDI Translator Management

    func syncTranslationEngine() {
        midiManager.updateTranslationConfiguration(
            isEnabled: virtualTranslatorEnabled,
            passThroughUnmapped: passThroughUnmapped,
            forwardVirtualInDestinationID: bridgeVirtualInToHardware ? selectedDestinationID : nil,
            rules: translationRules
        )
    }

    func createSuggestedRule(from control: DiscoveredControl, switchSection: Bool = true) {
        let nextCC = UInt8(clamping: 20 + translationRules.count)
        let rule = TranslationRule.suggestedRule(from: control, suggestedOutputCC: nextCC)
        translationRules.append(rule)
        selectedRuleID = rule.id
        syncTranslationEngine()
        statusBannerText = "Created Virtual MIDI rule: \(rule.name)"
        if switchSection {
            selectedSection = .virtualRemapper
        }
    }

    func addBlankRule() {
        let rule = TranslationRule(name: "Custom Rule #\(translationRules.count + 1)")
        translationRules.append(rule)
        selectedRuleID = rule.id
        syncTranslationEngine()
    }

    func deleteRule(id: UUID) {
        translationRules.removeAll { $0.id == id }
        if selectedRuleID == id {
            selectedRuleID = translationRules.first?.id
        }
        if learningTargetRuleID == id {
            stopTranslatorLearn()
        }
        syncTranslationEngine()
    }

    // MARK: - Smart MIDI Learn & Capability Realizer

    func startTranslatorLearn(forRuleID ruleID: UUID? = nil) {
        selectedSection = .virtualRemapper
        capabilityRealizer.reset()
        capabilityRealizer.lockToFirstControl = learnLockCurrentControl
        currentLearnAnalysis = nil
        learningTargetRuleID = ruleID
        rapidRuleIDByGeneration.removeAll()
        isLearningTranslatorInput = true

        if let ruleID, let targetRule = translationRules.first(where: { $0.id == ruleID }) {
            selectedRuleID = ruleID
            statusBannerText = "MIDI Learn Armed for '\(targetRule.name)' — Touch any button, SysEx control, knob, or fader…"
        } else {
            statusBannerText = "Smart MIDI Learn Armed — Touch any control (including hidden SysEx) to analyze capability & map…"
        }
    }

    func stopTranslatorLearn() {
        isLearningTranslatorInput = false
        learningTargetRuleID = nil
        currentLearnAnalysis = nil
        rapidRuleIDByGeneration.removeAll()
        capabilityRealizer.reset()
        statusBannerText = "MIDI Learn stopped"
    }

    func resetTranslatorLearnFocus() {
        capabilityRealizer.reset()
        capabilityRealizer.lockToFirstControl = learnLockCurrentControl
        currentLearnAnalysis = nil
        statusBannerText = "Ready for next control — Touch any button, encoder, fader, or SysEx function…"
    }

    func applyLearnedSuggestion(_ suggestion: MappingSuggestion, closeLearnAfterApply: Bool = true) {
        if let targetID = learningTargetRuleID,
           let idx = translationRules.firstIndex(where: { $0.id == targetID }) {
            var updated = suggestion.proposedRule
            updated.id = targetID
            updated.hitCount = translationRules[idx].hitCount
            translationRules[idx] = updated
            selectedRuleID = targetID
            syncTranslationEngine()
            statusBannerText = "Updated rule '\(updated.name)' with \(suggestion.title)"
        } else {
            let newRule = suggestion.proposedRule
            translationRules.append(newRule)
            selectedRuleID = newRule.id
            syncTranslationEngine()
            statusBannerText = "Mapped '\(newRule.name)' → \(CoreMIDIManager.virtualOutPortName)"
        }

        if closeLearnAfterApply {
            isLearningTranslatorInput = false
            learningTargetRuleID = nil
            currentLearnAnalysis = nil
            capabilityRealizer.reset()
        } else {
            resetTranslatorLearnFocus()
        }
    }

    private func processTranslatorLearnPacket(_ pkt: MIDIPacketRecord) {
        capabilityRealizer.lockToFirstControl = learnLockCurrentControl

        // Exclude any in-progress rule ID when computing non-colliding CC/Note numbers
        let activeGen = capabilityRealizer.lockGeneration
        let inProgressRuleID = learningTargetRuleID ?? rapidRuleIDByGeneration[activeGen]
        let otherRules = translationRules.filter { $0.id != inProgressRuleID }

        let customName: String?
        if let fp = pkt.controlFingerprint,
           let ctrl = controlAnalyzer.controlsByFingerprint[fp],
           !ctrl.customLabel.hasPrefix("Note "),
           !ctrl.customLabel.hasPrefix("CC ") {
            customName = ctrl.customLabel
        } else {
            customName = nil
        }

        guard let analysis = capabilityRealizer.ingest(pkt, existingRules: otherRules, preferredLabel: customName) else {
            return
        }
        currentLearnAnalysis = analysis

        // 1. If re-learning trigger of a specific existing rule: live-update its trigger & compatible transform mode immediately!
        if let targetID = learningTargetRuleID,
           let idx = translationRules.firstIndex(where: { $0.id == targetID }),
           let rec = analysis.recommendedSuggestion?.proposedRule {
            let wasOneShotNote = (translationRules[idx].transformMode == .oneShotPulse && translationRules[idx].outputKind == .note)
            translationRules[idx].sourceChannel = rec.sourceChannel
            translationRules[idx].triggerKind = rec.triggerKind
            translationRules[idx].triggerNumber = rec.triggerNumber
            translationRules[idx].sysExPattern = rec.sysExPattern
            translationRules[idx].sysExValueByteIndex = rec.sysExValueByteIndex
            translationRules[idx].inputMin = rec.inputMin
            translationRules[idx].inputMax = rec.inputMax
            translationRules[idx].transformMode = rec.transformMode
            if wasOneShotNote && rec.outputKind == .controlChange {
                translationRules[idx].outputKind = .controlChange
                translationRules[idx].outputNumber = rec.outputNumber
            }
            syncTranslationEngine()
            statusBannerText = "Learned Trigger: \(analysis.hardwareSignature) • Ready on '\(CoreMIDIManager.virtualOutPortName)'"
            return
        }

        // 2. If Rapid Hands-Free Auto-Map is enabled: create on first packet of generation, refine in-place on subsequent packets!
        if learnRapidAutoMap, let rec = analysis.recommendedSuggestion?.proposedRule {
            let gen = capabilityRealizer.lockGeneration
            if let existingID = rapidRuleIDByGeneration[gen],
               let idx = translationRules.firstIndex(where: { $0.id == existingID }) {
                var refined = rec
                refined.id = existingID
                refined.hitCount = translationRules[idx].hitCount
                translationRules[idx] = refined
                selectedRuleID = existingID
                syncTranslationEngine()
                statusBannerText = "Auto-Refined '\(refined.name)' (\(analysis.headline))"
            } else {
                let created = rec
                rapidRuleIDByGeneration[gen] = created.id
                translationRules.append(created)
                selectedRuleID = created.id
                syncTranslationEngine()
                statusBannerText = "Auto-Mapped '\(created.name)' — Touch next control to map another!"
            }
        } else {
            statusBannerText = "Detected \(analysis.headline) — Select a suggested mapping below"
        }
    }

    func simTriggerOneShotSysExScene() {
        // Stateless 1-shot Akai-style Scene/Bank SysEx button (sends frame ONLY on press, nothing on release!)
        midiManager.injectSimulatedHardwareBytes([0xF0, 0x47, 0x7F, 0x29, 0x62, 0x00, 0x01, 0x04, 0xF7])
    }

    // MARK: - Simulated Quirky Hardware Deck Actions

    func simPressPad(note: UInt8, velocity: UInt8) {
        midiManager.injectSimulatedHardwareBytes([0x90, note & 0x7F, velocity & 0x7F])
    }

    func simReleasePad(note: UInt8) {
        // Mimic real hardware sending running-status style 0x90 vel 0 on half the pads and 0x80 on the rest!
        if note.isMultiple(of: 2) {
            midiManager.injectSimulatedHardwareBytes([0x90, note & 0x7F, 0])
        } else {
            midiManager.injectSimulatedHardwareBytes([0x80, note & 0x7F, 0])
        }
    }

    func simSetShiftSysEx(pressed: Bool) {
        simShiftHeld = pressed
        // Proprietary Focusrite/Novation-style hidden Shift button SysEx (invisible to normal DAWs!)
        let val: UInt8 = pressed ? 0x7F : 0x00
        midiManager.injectSimulatedHardwareBytes([0xF0, 0x00, 0x20, 0x29, 0x02, 0x10, val, 0xF7])
    }

    func simStepRelativeEncoder(clockwiseSteps: Int) {
        guard clockwiseSteps != 0 else { return }
        simRelativeKnobAngle += Double(clockwiseSteps) * 15.0
        // 2's complement relative CC 16: +1..+8 CW, 127..120 CCW
        let byteVal: UInt8 = clockwiseSteps > 0
            ? UInt8(clamping: min(8, clockwiseSteps))
            : UInt8(clamping: max(120, 128 + clockwiseSteps))
        midiManager.injectSimulatedHardwareBytes([0xB0, 16, byteVal])
    }

    func simTouchCapacitiveEncoder(touched: Bool) {
        // Hidden capacitive knob-touch SysEx sensor (Arturia/NI/Kontrol style)
        let state: UInt8 = touched ? 0x7F : 0x00
        midiManager.injectSimulatedHardwareBytes([0xF0, 0x00, 0x20, 0x6B, 0x7F, 0x42, 0x01, state, 0xF7])
    }

    func simMove14BitFader(_ normalized: Double) {
        simHighResFaderPosition = min(1.0, max(0.0, normalized))
        let full14 = Int((simHighResFaderPosition * 16383.0).rounded())
        let msb = UInt8((full14 >> 7) & 0x7F)
        let lsb = UInt8(full14 & 0x7F)
        // High-res CC 19 (MSB) + CC 51 (LSB)
        midiManager.injectSimulatedHardwareBytes([0xB0, 19, msb, 0xB0, 51, lsb])
    }

    func simMoveNRPNKnob(_ normalized: Double) {
        simNRPNFilterCutoff = min(1.0, max(0.0, normalized))
        let full14 = Int((simNRPNFilterCutoff * 16383.0).rounded())
        let msb = UInt8((full14 >> 7) & 0x7F)
        let lsb = UInt8(full14 & 0x7F)
        // NRPN 01:24 (Filter Cutoff)
        midiManager.injectSimulatedHardwareBytes([
            0xB0, 99, 1,
            0xB0, 98, 24,
            0xB0, 6, msb,
            0xB0, 38, lsb
        ])
    }

    func simBurstWornPotentiometer() {
        // Simulates a dirty/worn fader on CC 74 that stalls at 4..121 and jitters ±1!
        let sequence: [UInt8] = [4, 18, 42, 64, 65, 64, 65, 64, 65, 92, 115, 121, 120, 121, 120, 121]
        Task {
            for v in sequence {
                midiManager.injectSimulatedHardwareBytes([0xB0, 74, v])
                try? await Task.sleep(nanoseconds: 25_000_000)
            }
        }
    }

    private func applyFeedbackToSimulatedDeck(_ rawBytes: [UInt8]) {
        var i = 0
        while i < rawBytes.count {
            let b = rawBytes[i]
            let high = b & 0xF0
            let ch = (b & 0x0F) + 1
            if (high == 0x90 || high == 0x80), i + 2 < rawBytes.count {
                let note = rawBytes[i + 1] & 0x7F
                let vel = high == 0x80 ? 0 : (rawBytes[i + 2] & 0x7F)
                if vel == 0 {
                    simPadLEDStates.removeValue(forKey: note)
                } else {
                    simPadLEDStates[note] = (vel, ch)
                }
                i += 3
            } else if high == 0xB0, i + 2 < rawBytes.count {
                let cc = rawBytes[i + 1] & 0x7F
                let val = rawBytes[i + 2] & 0x7F
                if cc == 16 || cc == 20 || cc == 1 {
                    simEncoderRingValue = val
                } else if cc == 123 || cc == 120 {
                    simPadLEDStates.removeAll()
                }
                i += 3
            } else {
                i += 1
            }
        }
    }

    // MARK: - Profile Save / Load / Export

    func exportMarkdownAudit() {
        let panel = NSSavePanel()
        panel.title = "Export Hardware Audit & Function Map (Markdown)"
        panel.nameFieldStringValue = "\(profileTitle.replacingOccurrences(of: " ", with: "_"))_MIDI_Map.md"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let md = MapExporter.generateMarkdownReport(
            controllerName: profileTitle,
            controls: controls,
            rules: translationRules,
            identities: discoveredIdentities
        )
        do {
            try md.write(to: url, atomically: true, encoding: .utf8)
            statusBannerText = "Exported Markdown Map → \(url.lastPathComponent)"
        } catch {
            statusBannerText = "Export failed: \(error.localizedDescription)"
        }
    }

    func exportCSVMap() {
        let panel = NSSavePanel()
        panel.title = "Export Controller Map (CSV)"
        panel.nameFieldStringValue = "\(profileTitle.replacingOccurrences(of: " ", with: "_"))_MIDI_Map.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let csv = MapExporter.generateCSV(controls: controls)
        do {
            try csv.write(to: url, atomically: true, encoding: .utf8)
            statusBannerText = "Exported CSV Map → \(url.lastPathComponent)"
        } catch {
            statusBannerText = "CSV export failed: \(error.localizedDescription)"
        }
    }

    func saveJSONProfile() {
        let panel = NSSavePanel()
        panel.title = "Save Controller Profile & Virtual Rules (JSON)"
        panel.nameFieldStringValue = "\(profileTitle.replacingOccurrences(of: " ", with: "_")).midiaudit.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let bundle = ControllerProfileBundle(
            profileName: profileTitle,
            controls: controls,
            translationRules: translationRules
        )
        do {
            let data = try MapExporter.encodeJSONProfile(bundle)
            try data.write(to: url, options: .atomic)
            statusBannerText = "Saved Controller Profile → \(url.lastPathComponent)"
        } catch {
            statusBannerText = "Save failed: \(error.localizedDescription)"
        }
    }

    func loadJSONProfile() {
        let panel = NSOpenPanel()
        panel.title = "Load Controller Profile (JSON)"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let data = try Data(contentsOf: url)
            let bundle = try MapExporter.decodeJSONProfile(data)
            profileTitle = bundle.profileName
            controlAnalyzer.loadControls(bundle.controls)
            controls = controlAnalyzer.orderedControls
            translationRules = bundle.translationRules
            syncTranslationEngine()
            statusBannerText = "Loaded '\(bundle.profileName)' (\(controls.count) controls, \(translationRules.count) rules)"
        } catch {
            statusBannerText = "Load failed: \(error.localizedDescription)"
        }
    }

    func copyMarkdownToClipboard() {
        let md = MapExporter.generateMarkdownReport(
            controllerName: profileTitle,
            controls: controls,
            rules: translationRules,
            identities: discoveredIdentities
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(md, forType: .string)
        statusBannerText = "Copied full Markdown Controller Map to Clipboard!"
    }
}
