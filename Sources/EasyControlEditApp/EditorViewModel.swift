import SwiftUI
import AppKit
import UniformTypeIdentifiers
import EasyControlCore

@Observable
@MainActor
final class EditorViewModel {
    let transport = WorldeCoreMIDITransport()

    // MARK: - Scenes & Selection State

    var scenes: [EasyControlScene] = EasyControlPresetDocument.factoryScenes()
    var lastHardwareSyncedScenes: [EasyControlScene]? = nil
    var selectedSceneIndex: Int = 0 // 0..<4
    var selectedControl: SurfaceControlSelection = .knob(0)
    var overlayMode: DisplayOverlayMode = .ccOrNote
    var clipboardScene: EasyControlScene? = nil

    // MARK: - Hardware Connection & Transfer State

    var sources: [MIDIEndpointInfo] = []
    var destinations: [MIDIEndpointInfo] = []
    var selectedSourceID: Int32? = nil
    var selectedDestinationID: Int32? = nil
    var usbPresence: USBControllerPresence? = nil
    var lastHandshake: HandshakeResult? = nil

    var isBusy: Bool = false
    var progressFraction: Double = 0.0
    var progressLabel: String = ""
    var statusMessage: String = "Ready"
    var statusIsError: Bool = false
    var verifyAfterWrite: Bool = true
    var showProtocolSheet: Bool = false

    private var didAttemptInitialAutoRead: Bool = false

    // MARK: - Live Physical Controller Feedback State

    var autoFollowHardwareTouch: Bool = true
    var liveKnobValues: [Int: UInt8] = [:]
    var liveSliderValues: [Int: UInt8] = [:]
    var liveChannelButtonsLit: Set<Int> = []
    var liveModButtonsLit: Set<Int> = []
    var liveTransportLit: Set<TransportButtonKind> = []
    var liveCrossfaderOrFixedBanner: String? = nil
    var recentEvents: [LiveMIDIEvent] = []

    init() {
        setupTransport()
    }

    // MARK: - Computed Helpers

    var currentScene: EasyControlScene {
        get { scenes[selectedSceneIndex] }
        set { scenes[selectedSceneIndex] = newValue }
    }

    var selectedSource: MIDIEndpointInfo? {
        sources.first { $0.uniqueID == selectedSourceID }
    }

    var selectedDestination: MIDIEndpointInfo? {
        destinations.first { $0.uniqueID == selectedDestinationID }
    }

    var isControllerReady: Bool {
        selectedSource != nil && selectedDestination != nil
    }

    var hasUnsyncedHardwareChanges: Bool {
        guard let synced = lastHardwareSyncedScenes else { return true }
        return synced != scenes
    }

    func sceneHasUnsyncedChanges(_ index: Int) -> Bool {
        guard let synced = lastHardwareSyncedScenes, index < synced.count, index < scenes.count else {
            return false
        }
        return synced[index] != scenes[index]
    }

    // MARK: - Initialization & Discovery

    private func setupTransport() {
        transport.onEndpointsChanged = { [weak self] in
            Task { @MainActor in
                self?.refreshEndpoints()
            }
        }
        transport.onLiveMIDIEvent = { [weak self] event in
            Task { @MainActor in
                self?.handleLiveMIDI(event)
            }
        }

        do {
            try transport.start()
            refreshEndpoints()
        } catch {
            setStatus(error.localizedDescription, isError: true)
        }
    }

    func refreshEndpoints() {
        let newSources = transport.availableSources()
        let newDestinations = transport.availableDestinations()
        self.sources = newSources
        self.destinations = newDestinations
        self.usbPresence = transport.scanUSBPresence()

        if selectedSourceID == nil || !newSources.contains(where: { $0.uniqueID == selectedSourceID }) {
            selectedSourceID = newSources.first(where: \.isWorldeMatch)?.uniqueID ?? newSources.first?.uniqueID
        }
        if selectedDestinationID == nil || !newDestinations.contains(where: { $0.uniqueID == selectedDestinationID }) {
            selectedDestinationID = newDestinations.first(where: \.isWorldeMatch)?.uniqueID ?? newDestinations.first?.uniqueID
        }

        transport.connectSource(selectedSource)

        if let src = selectedSource, let dst = selectedDestination, src.isWorldeMatch, dst.isWorldeMatch {
            if !didAttemptInitialAutoRead {
                didAttemptInitialAutoRead = true
                Task {
                    await readFromHardware()
                }
            }
        }
    }

    func selectSource(_ id: Int32?) {
        selectedSourceID = id
        transport.connectSource(selectedSource)
    }

    // MARK: - Hardware Operations (CoreMIDI Handshake, Read, Write)

    func verifyConnection() async {
        guard let src = selectedSource, let dst = selectedDestination else {
            setStatus(WorldeTransportError.endpointsUnavailable.localizedDescription, isError: true)
            return
        }
        guard !isBusy else { return }

        isBusy = true
        progressFraction = 0.25
        progressLabel = "Handshaking with WORLDE controller…"
        defer {
            isBusy = false
            progressFraction = 0
            progressLabel = ""
        }

        do {
            let hs = try await transport.performHandshake(source: src, destination: dst)
            self.lastHandshake = hs
            let fw = hs.firmwareVersionText.map { " · FW \($0)" } ?? ""
            setStatus(String(format: "Handshake OK — Model 0x%02X%@", hs.modelID, fw), isError: false)
        } catch {
            setStatus(error.localizedDescription, isError: true)
        }
    }

    func readFromHardware() async {
        guard let src = selectedSource, let dst = selectedDestination else {
            setStatus(WorldeTransportError.endpointsUnavailable.localizedDescription, isError: true)
            return
        }
        guard !isBusy else { return }

        isBusy = true
        progressFraction = 0.02
        progressLabel = "Connecting to \(src.name)…"
        setStatus("Reading all 4 scenes from hardware EEPROM…", isError: false)

        defer {
            isBusy = false
            progressFraction = 0
            progressLabel = ""
        }

        do {
            let result = try await transport.readAllScenes(source: src, destination: dst) { [weak self] phase in
                Task { @MainActor in
                    self?.applyProgressPhase(phase)
                }
            }
            self.scenes = result.scenes
            self.lastHardwareSyncedScenes = result.scenes
            self.lastHandshake = result.handshake
            setStatus("Read 4 scenes (888 bytes) from \(src.name).", isError: false)
        } catch {
            setStatus(error.localizedDescription, isError: true)
        }
    }

    func writeToHardware() async {
        guard let src = selectedSource, let dst = selectedDestination else {
            setStatus(WorldeTransportError.endpointsUnavailable.localizedDescription, isError: true)
            return
        }
        guard !isBusy else { return }

        isBusy = true
        progressFraction = 0.02
        progressLabel = "Preparing 888-byte EEPROM image…"
        setStatus("Writing all 4 scenes to \(dst.name)…", isError: false)

        defer {
            isBusy = false
            progressFraction = 0
            progressLabel = ""
        }

        do {
            let scenesSnapshot = self.scenes
            let shouldVerify = self.verifyAfterWrite
            let hs = try await transport.writeAllScenes(
                scenesSnapshot,
                source: src,
                destination: dst,
                verifyAfterWrite: shouldVerify
            ) { [weak self] phase in
                Task { @MainActor in
                    self?.applyProgressPhase(phase)
                }
            }
            self.lastHandshake = hs
            self.lastHardwareSyncedScenes = scenesSnapshot
            let suffix = shouldVerify ? " & verified byte-for-byte!" : "!"
            setStatus("Flashed all 4 scenes to \(dst.name)\(suffix)", isError: false)
        } catch {
            setStatus(error.localizedDescription, isError: true)
        }
    }

    private func applyProgressPhase(_ phase: TransferProgressPhase) {
        switch phase {
        case .handshaking:
            progressFraction = 0.05
            progressLabel = "Handshaking (9B 01 02 · 9B 7E 7D)…"
        case .reading(let done, let total):
            progressFraction = 0.08 + 0.92 * (Double(done) / Double(max(1, total)))
            progressLabel = "Reading EEPROM \(done) / \(total) bytes…"
        case .writingPage(let page, let totalPages, let byteInPage, let pageSize):
            let overallDone = Double((page - 1) * pageSize + byteInPage)
            let overallTotal = Double(totalPages * pageSize)
            let writeWeight = verifyAfterWrite ? 0.68 : 0.90
            progressFraction = 0.06 + writeWeight * (overallDone / max(1, overallTotal))
            progressLabel = "Writing Page \(page)/\(totalPages) (\(byteInPage)/\(pageSize) bytes)…"
        case .committingPage(let page, let totalPages):
            progressLabel = "Committing EEPROM Page \(page)/\(totalPages) to flash…"
        case .verifying:
            progressFraction = 0.80
            progressLabel = "Verifying EEPROM read-back…"
        }
    }

    // MARK: - Live MIDI Surface Correlation

    private func handleLiveMIDI(_ event: LiveMIDIEvent) {
        recentEvents.insert(event, at: 0)
        if recentEvents.count > 60 {
            recentEvents.removeLast(recentEvents.count - 60)
        }

        let scene = currentScene
        switch event.kind {
        case .controlChange(let ch, let cc, let value):
            var matchedSelection: SurfaceControlSelection?

            // Check Knobs 1..9
            for strip in scene.strips where strip.knob.isEnabled {
                let expectedCh = scene.effectiveMIDIChannelOneBased(for: strip.groupMIDIChannel)
                if Int(ch) == expectedCh && strip.knob.ccNumber == cc {
                    liveKnobValues[strip.index] = value
                    if matchedSelection == nil { matchedSelection = .knob(strip.index) }
                }
            }

            // Check Sliders 1..9
            for strip in scene.strips where strip.slider.isEnabled {
                let expectedCh = scene.effectiveMIDIChannelOneBased(for: strip.groupMIDIChannel)
                if Int(ch) == expectedCh && strip.slider.ccNumber == cc {
                    liveSliderValues[strip.index] = value
                    if matchedSelection == nil { matchedSelection = .slider(strip.index) }
                }
            }

            // Check Channel Buttons 1..9 (CC mode)
            for strip in scene.strips where strip.button.assignType == .controlChange {
                let expectedCh = scene.effectiveMIDIChannelOneBased(for: strip.groupMIDIChannel)
                if Int(ch) == expectedCh && strip.button.ccOrNoteNumber == cc {
                    if value == strip.button.offValue {
                        liveChannelButtonsLit.remove(strip.index)
                    } else {
                        liveChannelButtonsLit.insert(strip.index)
                    }
                    if matchedSelection == nil { matchedSelection = .channelButton(strip.index) }
                }
            }

            // Check Mod Buttons 1..2 (CC mode)
            let globalCh1 = Int(scene.globalMIDIChannel) + 1
            for m in 0..<min(2, scene.modButtons.count) {
                let mod = scene.modButtons[m]
                if mod.assignType == .controlChange && Int(ch) == globalCh1 && mod.ccOrNoteNumber == cc {
                    if value == mod.offValue {
                        liveModButtonsLit.remove(m)
                    } else {
                        liveModButtonsLit.insert(m)
                    }
                    if matchedSelection == nil { matchedSelection = .modButton(m) }
                }
            }

            // Check Transport Buttons (CC mode)
            let transCh1 = scene.effectiveMIDIChannelOneBased(for: scene.transportMIDIChannel)
            for kind in TransportButtonKind.allCases {
                let tc = scene.transportConfig(for: kind)
                if tc.assignType == .controlChange && Int(ch) == transCh1 && tc.ccNumber == cc {
                    if value == 0 {
                        liveTransportLit.remove(kind)
                    } else {
                        liveTransportLit.insert(kind)
                    }
                    if matchedSelection == nil { matchedSelection = .transportButton(kind) }
                }
            }

            if let matched = matchedSelection {
                liveCrossfaderOrFixedBanner = nil
                if autoFollowHardwareTouch {
                    selectedControl = matched
                }
            } else {
                liveCrossfaderOrFixedBanner = "Fixed Hardware Control: Ch \(ch) CC \(cc) = \(value)"
            }

        case .noteOn(let ch, let note, _):
            var matchedSelection: SurfaceControlSelection?
            for strip in scene.strips where strip.button.assignType == .note {
                let expectedCh = scene.effectiveMIDIChannelOneBased(for: strip.groupMIDIChannel)
                if Int(ch) == expectedCh && strip.button.ccOrNoteNumber == note {
                    liveChannelButtonsLit.insert(strip.index)
                    if matchedSelection == nil { matchedSelection = .channelButton(strip.index) }
                }
            }
            let globalCh1 = Int(scene.globalMIDIChannel) + 1
            for m in 0..<min(2, scene.modButtons.count) {
                let mod = scene.modButtons[m]
                if mod.assignType == .note && Int(ch) == globalCh1 && mod.ccOrNoteNumber == note {
                    liveModButtonsLit.insert(m)
                    if matchedSelection == nil { matchedSelection = .modButton(m) }
                }
            }
            if let matched = matchedSelection, autoFollowHardwareTouch {
                selectedControl = matched
            }

        case .noteOff(let ch, let note, _):
            for strip in scene.strips where strip.button.assignType == .note {
                let expectedCh = scene.effectiveMIDIChannelOneBased(for: strip.groupMIDIChannel)
                if Int(ch) == expectedCh && strip.button.ccOrNoteNumber == note {
                    liveChannelButtonsLit.remove(strip.index)
                }
            }
            let globalCh1 = Int(scene.globalMIDIChannel) + 1
            for m in 0..<min(2, scene.modButtons.count) {
                let mod = scene.modButtons[m]
                if mod.assignType == .note && Int(ch) == globalCh1 && mod.ccOrNoteNumber == note {
                    liveModButtonsLit.remove(m)
                }
            }

        case .mmcCommand(_, let subID):
            if subID >= 1, let mmc = MMCCommandType(rawValue: subID - 1) {
                for kind in TransportButtonKind.allCases {
                    let tc = scene.transportConfig(for: kind)
                    if tc.assignType == .mmc && tc.mmcCommand == mmc {
                        liveTransportLit.insert(kind)
                        if autoFollowHardwareTouch {
                            selectedControl = .transportButton(kind)
                        }
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(300))
                            self.liveTransportLit.remove(kind)
                        }
                    }
                }
            }

        case .programChange(let ch, let prog):
            liveCrossfaderOrFixedBanner = "Top-Left Encoder: Ch \(ch) Program Change \(prog)"

        case .other:
            break
        }
    }

    // MARK: - Scene & Bulk Editing Helpers

    func copyCurrentScene() {
        clipboardScene = currentScene
        setStatus("Copied Scene \(selectedSceneIndex + 1) to clipboard.", isError: false)
    }

    func pasteToCurrentScene() {
        guard var copied = clipboardScene else { return }
        copied.sceneNumber = selectedSceneIndex + 1
        if copied.sceneName.hasPrefix("SCENE ") {
            copied.sceneName = "SCENE \(selectedSceneIndex + 1)"
        }
        currentScene = copied
        setStatus("Pasted clipboard into Scene \(selectedSceneIndex + 1).", isError: false)
    }

    func duplicateCurrentSceneToAllBanks() {
        let template = currentScene
        for idx in 0..<EasyControlConstants.sceneCount {
            var clone = template
            clone.sceneNumber = idx + 1
            if template.sceneName.hasPrefix("SCENE ") {
                clone.sceneName = "SCENE \(idx + 1)"
            }
            scenes[idx] = clone
        }
        setStatus("Copied Scene \(selectedSceneIndex + 1) layout across all 4 scenes.", isError: false)
    }

    func resetCurrentSceneToFactory() {
        let num = selectedSceneIndex + 1
        scenes[selectedSceneIndex] = EasyControlScene.factoryDefault(sceneNumber: num)
        setStatus("Reset Scene \(num) to WORLDE factory defaults.", isError: false)
    }

    func resetAllScenesToFactory() {
        scenes = EasyControlPresetDocument.factoryScenes()
        setStatus("Reset all 4 scenes to WORLDE factory defaults.", isError: false)
    }

    func applyChannelToAllStrips(_ channel: UInt8) {
        for i in 0..<9 {
            scenes[selectedSceneIndex].strips[i].groupMIDIChannel = min(16, channel)
        }
        let label = MIDINoteFormatter.channelLabel(for: channel, allowGlobal: true)
        setStatus("Set all 9 strip channels in Scene \(selectedSceneIndex + 1) to \(label).", isError: false)
    }

    func sequentialFillKnobs(startingAt startCC: UInt8) {
        for i in 0..<9 {
            scenes[selectedSceneIndex].strips[i].knob.ccNumber = UInt8(min(127, Int(startCC) + i))
        }
        setStatus("Assigned Knobs 1–9 sequentially starting at CC \(startCC).", isError: false)
    }

    func sequentialFillSliders(startingAt startCC: UInt8) {
        for i in 0..<9 {
            scenes[selectedSceneIndex].strips[i].slider.ccNumber = UInt8(min(127, Int(startCC) + i))
        }
        setStatus("Assigned Sliders 1–9 sequentially starting at CC \(startCC).", isError: false)
    }

    func sequentialFillButtons(startingAt startNum: UInt8) {
        for i in 0..<9 {
            scenes[selectedSceneIndex].strips[i].button.ccOrNoteNumber = UInt8(min(127, Int(startNum) + i))
        }
        setStatus("Assigned Buttons 1–9 sequentially starting at \(startNum).", isError: false)
    }

    // MARK: - File Import / Export (.json, .bin, legacy .plist)

    func savePresetJSON() {
        let panel = NSSavePanel()
        panel.title = "Save EasyControl.9 Preset (.json)"
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "EasyControl9-Preset.json"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let doc = EasyControlPresetDocument(
                firmwareVersion: lastHandshake?.firmwareVersionText,
                scenes: scenes
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(doc)
            try data.write(to: url, options: .atomic)
            setStatus("Saved 4-scene preset to \(url.lastPathComponent).", isError: false)
        } catch {
            setStatus("Save failed: \(error.localizedDescription)", isError: true)
        }
    }

    func exportRawEEPROMBinary() {
        let panel = NSSavePanel()
        panel.title = "Export Raw 888-Byte EEPROM Image (.bin)"
        panel.allowedContentTypes = [.data]
        panel.nameFieldStringValue = "EasyControl9-EEPROM.bin"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let raw = try EasyControlBinaryCodec.encodeAllScenes(scenes)
            try raw.write(to: url, options: .atomic)
            setStatus("Exported raw 888-byte EEPROM image to \(url.lastPathComponent).", isError: false)
        } catch {
            setStatus("Export failed: \(error.localizedDescription)", isError: true)
        }
    }

    func loadPresetFile() {
        let panel = NSOpenPanel()
        panel.title = "Load Preset (.json, .bin EEPROM, or legacy .plist)"
        panel.allowedContentTypes = [.json, .propertyList, .data]
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let ext = url.pathExtension.lowercased()

            if ext == "json", let doc = try? JSONDecoder().decode(EasyControlPresetDocument.self, from: data),
               doc.scenes.count == EasyControlConstants.sceneCount {
                self.scenes = doc.scenes
                setStatus("Loaded 4-scene JSON preset from \(url.lastPathComponent).", isError: false)
                return
            }

            if ext == "plist", let legacyScene = try? LegacyPlistSceneImporter.parseLegacyScenePlist(
                data: data,
                sceneNumber: selectedSceneIndex + 1
            ) {
                self.scenes[selectedSceneIndex] = legacyScene
                setStatus("Imported legacy WORLDE plist into Scene \(selectedSceneIndex + 1).", isError: false)
                return
            }

            if data.count >= EasyControlConstants.totalScenesByteLength {
                let decoded = try EasyControlBinaryCodec.decodeAllScenes(from: data)
                self.scenes = decoded
                setStatus("Loaded raw EEPROM binary (\(data.count) bytes) from \(url.lastPathComponent).", isError: false)
                return
            }

            // Fallback attempts if extension differed
            if let doc = try? JSONDecoder().decode(EasyControlPresetDocument.self, from: data),
               doc.scenes.count == EasyControlConstants.sceneCount {
                self.scenes = doc.scenes
                setStatus("Loaded 4-scene JSON preset from \(url.lastPathComponent).", isError: false)
                return
            }

            let legacy = try LegacyPlistSceneImporter.parseLegacyScenePlist(
                data: data,
                sceneNumber: selectedSceneIndex + 1
            )
            self.scenes[selectedSceneIndex] = legacy
            setStatus("Imported legacy WORLDE plist into Scene \(selectedSceneIndex + 1).", isError: false)
        } catch {
            setStatus("Could not load \(url.lastPathComponent): \(error.localizedDescription)", isError: true)
        }
    }

    func setStatus(_ text: String, isError: Bool) {
        self.statusMessage = text
        self.statusIsError = isError
    }
}
