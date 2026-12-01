import Foundation
import CoreMIDI
import IOKit
import IOKit.usb
import os

public final class CoreMIDIManager: @unchecked Sendable {
    public static let simulatedDeckUniqueID: Int32 = -999_001
    public static let simulatedDeckName = "Simulated Quirky Controller (Built-In Lab)"
    public static let virtualOutPortName = "MIDI Auditor Virtual Out"
    public static let virtualInPortName = "MIDI Auditor Virtual In"

    private struct RealtimeState {
        var decoder = MIDIPacketDecoder()
        var translator = TranslationEngine()
        var slotToSource: [Int: (uniqueID: Int32, name: String)] = [:]
        var nextSlotIndex: Int = 1
        var enabledSourceIDs: Set<Int32> = []
        var listenToAllSources: Bool = true
        var pendingRecords: [MIDIPacketRecord] = []
        var flushScheduled: Bool = false
        var updatedRulesSnapshot: [TranslationRule]?
        var latestClockBPM: Double?
        var forwardVirtualInDestinationID: Int32?
    }

    private let lock = OSAllocatedUnfairLock(uncheckedState: RealtimeState())

    private var clientRef: MIDIClientRef = 0
    private var inputPortRef: MIDIPortRef = 0
    private var outputPortRef: MIDIPortRef = 0
    private var virtualSourceRef: MIDIEndpointRef = 0
    private var virtualDestRef: MIDIEndpointRef = 0

    private var connectedSourceRefs: [Int32: MIDIEndpointRef] = [:]
    private var destinationRefByUniqueID: [Int32: MIDIEndpointRef] = [:]
    private var ownVirtualUniqueIDs: Set<Int32> = []

    public private(set) var isCoreMIDIOnline: Bool = false
    public private(set) var lastStatusMessage: String = "Initializing CoreMIDI…"

    public var onPacketsBatch: (@MainActor @Sendable ([MIDIPacketRecord], [TranslationRule]?, Double?) -> Void)?
    public var onEndpointsChanged: (@MainActor @Sendable () -> Void)?
    public var onSimulatedDeckFeedbackReceived: (@MainActor @Sendable ([UInt8]) -> Void)?

    public init() {}

    deinit {
        teardown()
    }

    public func start() {
        guard clientRef == 0 else { return }

        let statusClient = MIDIClientCreateWithBlock("MIDI Auditor Client" as CFString, &clientRef) { [weak self] notificationPtr in
            guard let self else { return }
            let msgID = notificationPtr.pointee.messageID
            if msgID == .msgSetupChanged || msgID == .msgObjectAdded || msgID == .msgObjectRemoved || msgID == .msgPropertyChanged {
                Task { @MainActor in
                    self.refreshConnections()
                    self.onEndpointsChanged?()
                }
            }
        }

        guard statusClient == noErr else {
            isCoreMIDIOnline = false
            lastStatusMessage = "CoreMIDI Server Unavailable (OSStatus \(statusClient)) — Simulated Lab Active"
            return
        }

        let statusIn = MIDIInputPortCreateWithProtocol(
            clientRef,
            "MIDI Auditor Hardware Input" as CFString,
            ._1_0,
            &inputPortRef
        ) { [weak self] eventListPtr, srcConnRefCon in
            self?.handleIncomingEventList(eventListPtr, connRefCon: srcConnRefCon)
        }

        let statusOut = MIDIOutputPortCreate(
            clientRef,
            "MIDI Auditor Output Probe" as CFString,
            &outputPortRef
        )

        let statusVirtOut = MIDISourceCreateWithProtocol(
            clientRef,
            Self.virtualOutPortName as CFString,
            ._1_0,
            &virtualSourceRef
        )

        let statusVirtIn = MIDIDestinationCreateWithProtocol(
            clientRef,
            Self.virtualInPortName as CFString,
            ._1_0,
            &virtualDestRef
        ) { [weak self] eventListPtr, _ in
            self?.handleVirtualInEventList(eventListPtr)
        }

        ownVirtualUniqueIDs.removeAll()
        if statusVirtOut == noErr, let uid = Self.int32Property(of: virtualSourceRef, key: kMIDIPropertyUniqueID) {
            ownVirtualUniqueIDs.insert(uid)
        }
        if statusVirtIn == noErr, let uid = Self.int32Property(of: virtualDestRef, key: kMIDIPropertyUniqueID) {
            ownVirtualUniqueIDs.insert(uid)
        }

        isCoreMIDIOnline = (statusIn == noErr && statusOut == noErr)
        if isCoreMIDIOnline {
            lastStatusMessage = "CoreMIDI Active • Virtual Port '\(Self.virtualOutPortName)' Ready"
        } else {
            lastStatusMessage = "CoreMIDI Port Warning (in:\(statusIn) out:\(statusOut))"
        }

        refreshConnections()
    }

    public func teardown() {
        if inputPortRef != 0 {
            for (_, srcRef) in connectedSourceRefs {
                MIDIPortDisconnectSource(inputPortRef, srcRef)
            }
            MIDIPortDispose(inputPortRef)
            inputPortRef = 0
        }
        if outputPortRef != 0 {
            MIDIPortDispose(outputPortRef)
            outputPortRef = 0
        }
        if virtualSourceRef != 0 {
            MIDIEndpointDispose(virtualSourceRef)
            virtualSourceRef = 0
        }
        if virtualDestRef != 0 {
            MIDIEndpointDispose(virtualDestRef)
            virtualDestRef = 0
        }
        if clientRef != 0 {
            MIDIClientDispose(clientRef)
            clientRef = 0
        }
        connectedSourceRefs.removeAll()
        destinationRefByUniqueID.removeAll()
        isCoreMIDIOnline = false
    }

    // MARK: - Endpoint Discovery & Connection

    public func currentEndpoints(includeSimulatedDeck: Bool = true) -> (sources: [MIDIEndpointDescriptor], destinations: [MIDIEndpointDescriptor]) {
        var sources: [MIDIEndpointDescriptor] = []
        var destinations: [MIDIEndpointDescriptor] = []

        if clientRef != 0 {
            let srcCount = MIDIGetNumberOfSources()
            for i in 0..<srcCount {
                let ref = MIDIGetSource(i)
                guard ref != 0 else { continue }
                let desc = Self.describeEndpoint(ref, isSource: true, isDestination: false)
                guard !ownVirtualUniqueIDs.contains(desc.uniqueID) else { continue }
                sources.append(desc)
            }

            let dstCount = MIDIGetNumberOfDestinations()
            for i in 0..<dstCount {
                let ref = MIDIGetDestination(i)
                guard ref != 0 else { continue }
                let desc = Self.describeEndpoint(ref, isSource: false, isDestination: true)
                guard !ownVirtualUniqueIDs.contains(desc.uniqueID) else { continue }
                destinations.append(desc)
            }
        }

        if includeSimulatedDeck {
            let simSrc = MIDIEndpointDescriptor(
                uniqueID: Self.simulatedDeckUniqueID,
                endpointRef: 0,
                name: Self.simulatedDeckName,
                displayName: Self.simulatedDeckName,
                manufacturer: "MIDI Auditor Lab",
                model: "Virtual Hardware Testbed",
                driverOwner: "Built-In Simulator",
                isSource: true,
                isDestination: true,
                isVirtual: true,
                isOffline: false,
                protocolName: "MIDI 1.0 + SysEx",
                maxSysExSpeed: 31250
            )
            sources.append(simSrc)
            destinations.append(simSrc)
        }

        return (sources, destinations)
    }

    public func refreshConnections() {
        guard isCoreMIDIOnline, inputPortRef != 0 else { return }

        // Disconnect previous sources cleanly
        for (_, ref) in connectedSourceRefs {
            MIDIPortDisconnectSource(inputPortRef, ref)
        }
        connectedSourceRefs.removeAll()
        destinationRefByUniqueID.removeAll()

        lock.withLock { state in
            state.slotToSource.removeAll()
            state.nextSlotIndex = 1
        }

        let srcCount = MIDIGetNumberOfSources()
        for i in 0..<srcCount {
            let ref = MIDIGetSource(i)
            guard ref != 0 else { continue }
            let desc = Self.describeEndpoint(ref, isSource: true, isDestination: false)
            guard !ownVirtualUniqueIDs.contains(desc.uniqueID) else { continue }

            let slot: Int = lock.withLock { state in
                let s = state.nextSlotIndex
                state.nextSlotIndex += 1
                state.slotToSource[s] = (desc.uniqueID, desc.displayName)
                return s
            }

            let refCon = UnsafeMutableRawPointer(bitPattern: slot)
            let status = MIDIPortConnectSource(inputPortRef, ref, refCon)
            if status == noErr {
                connectedSourceRefs[desc.uniqueID] = ref
            }
        }

        let dstCount = MIDIGetNumberOfDestinations()
        for i in 0..<dstCount {
            let ref = MIDIGetDestination(i)
            guard ref != 0 else { continue }
            let desc = Self.describeEndpoint(ref, isSource: false, isDestination: true)
            guard !ownVirtualUniqueIDs.contains(desc.uniqueID) else { continue }
            destinationRefByUniqueID[desc.uniqueID] = ref
        }
    }

    public func setSourceFilter(listenToAll: Bool, enabledIDs: Set<Int32>) {
        lock.withLock { state in
            state.listenToAllSources = listenToAll
            state.enabledSourceIDs = enabledIDs
        }
    }

    public func updateTranslationConfiguration(
        isEnabled: Bool,
        passThroughUnmapped: Bool,
        forwardVirtualInDestinationID: Int32? = nil,
        rules: [TranslationRule]
    ) {
        lock.withLock { state in
            state.translator.isEnabled = isEnabled
            state.translator.passThroughUnmapped = passThroughUnmapped
            state.forwardVirtualInDestinationID = forwardVirtualInDestinationID
            state.translator.rules = rules
        }
    }

    public func resetDecoderAndTranslatorState() {
        lock.withLock { state in
            state.decoder.reset()
            state.translator.resetState()
        }
    }

    // MARK: - Simulated Hardware Injection & Outgoing Probe Transmission

    public func injectSimulatedHardwareBytes(_ rawBytes: [UInt8], portName: String = CoreMIDIManager.simulatedDeckName) {
        let ticks = mach_absolute_time()
        let outPayload: (immediate: [[UInt8]], delayed: [DelayedMIDIFrame]) = lock.withLock { state in
            if !state.listenToAllSources && !state.enabledSourceIDs.contains(Self.simulatedDeckUniqueID) {
                return ([], [])
            }
            let decoded = state.decoder.decodeRawBytes(
                rawBytes,
                umpWords: MIDIPacketDecoder.encodeToUMPPackets(rawBytes).flatMap { $0 },
                hostTicks: ticks,
                direction: .incoming,
                sourceUniqueID: Self.simulatedDeckUniqueID,
                portName: portName
            )
            state.latestClockBPM = state.decoder.estimatedClockBPM
            var frames: [[UInt8]] = []
            var delayed: [DelayedMIDIFrame] = []
            processDecodedRecordsInLock(&state, decoded: decoded, virtualFramesOut: &frames, delayedFramesOut: &delayed)
            return (frames, delayed)
        }

        dispatchVirtualEmission(immediate: outPayload.immediate, delayed: outPayload.delayed)
    }

    @discardableResult
    public func sendBytes(
        _ rawBytes: [UInt8],
        toDestinationUniqueID destinationID: Int32,
        destinationName: String
    ) -> Bool {
        guard !rawBytes.isEmpty else { return false }
        let ticks = mach_absolute_time()
        let umpPackets = MIDIPacketDecoder.encodeToUMPPackets(rawBytes)

        lock.withLock { state in
            let outRecords = state.decoder.decodeRawBytes(
                rawBytes,
                umpWords: umpPackets.flatMap { $0 },
                hostTicks: ticks,
                direction: .outgoingTest,
                sourceUniqueID: destinationID,
                portName: destinationName
            )
            state.pendingRecords.append(contentsOf: outRecords)
            scheduleFlushIfNeeded(&state)
        }

        // Route to built-in Simulated Hardware Deck if targeted
        if destinationID == Self.simulatedDeckUniqueID {
            handleSimulatedDeckDestinationReceive(rawBytes)
            return true
        }

        guard isCoreMIDIOnline,
              outputPortRef != 0,
              let destRef = destinationRefByUniqueID[destinationID] else {
            return false
        }

        return sendUMPPackets(umpPackets, viaPort: outputPortRef, toEndpoint: destRef)
    }

    public func emitToVirtualOut(_ rawBytes: [UInt8]) {
        guard isCoreMIDIOnline, virtualSourceRef != 0, !rawBytes.isEmpty else { return }
        let umpPackets = MIDIPacketDecoder.encodeToUMPPackets(rawBytes)
        for words in umpPackets {
            var eventList = MIDIEventList()
            var pkt = MIDIEventListInit(&eventList, ._1_0)
            pkt = MIDIEventListAdd(&eventList, MemoryLayout<MIDIEventList>.size, pkt, mach_absolute_time(), words.count, words)
            MIDIReceivedEventList(virtualSourceRef, &eventList)
        }
    }

    private func sendUMPPackets(_ packets: [[UInt32]], viaPort port: MIDIPortRef, toEndpoint endpoint: MIDIEndpointRef) -> Bool {
        var allSucceeded = true
        for words in packets {
            var eventList = MIDIEventList()
            var pkt = MIDIEventListInit(&eventList, ._1_0)
            pkt = MIDIEventListAdd(&eventList, MemoryLayout<MIDIEventList>.size, pkt, 0, words.count, words)
            let status = MIDISendEventList(port, endpoint, &eventList)
            if status != noErr {
                allSucceeded = false
            }
        }
        return allSucceeded
    }

    private func handleSimulatedDeckDestinationReceive(_ rawBytes: [UInt8]) {
        let feedbackCopy = rawBytes
        Task { @MainActor [weak self] in
            self?.onSimulatedDeckFeedbackReceived?(feedbackCopy)
        }

        // If Universal Device Identity Inquiry (F0 7E <dev> 06 01 F7), reply with Simulated Lab Identity!
        if rawBytes.count >= 6,
           rawBytes[0] == 0xF0,
           rawBytes[1] == 0x7E,
           rawBytes[3] == 0x06,
           rawBytes[4] == 0x01,
           rawBytes.last == 0xF7 {
            // Focusrite/Novation style extended ID 00 20 29, Family 0x0042, Model 0x0009, FW 2.4.1.0
            let reply: [UInt8] = [
                0xF0, 0x7E, 0x00, 0x06, 0x02,
                0x00, 0x20, 0x29,
                0x42, 0x00,
                0x09, 0x00,
                0x02, 0x04, 0x01, 0x00,
                0xF7
            ]
            DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + 0.015) { [weak self] in
                self?.injectSimulatedHardwareBytes(reply)
            }
        }
    }

    // MARK: - Realtime CoreMIDI Callbacks

    private func handleIncomingEventList(_ eventListPtr: UnsafePointer<MIDIEventList>, connRefCon: UnsafeMutableRawPointer?) {
        let slot = connRefCon.map { Int(bitPattern: $0) } ?? 0

        var collected: [(timeStamp: MIDITimeStamp, words: [UInt32])] = []
        for pkt in eventListPtr.unsafeSequence() {
            let ts = pkt.pointee.timeStamp != 0 ? pkt.pointee.timeStamp : mach_absolute_time()
            collected.append((ts, Array(pkt.words())))
        }
        let extractedPackets = collected

        let outPayload: (immediate: [[UInt8]], delayed: [DelayedMIDIFrame]) = lock.withLock { state in
            let sourceInfo = state.slotToSource[slot] ?? (uniqueID: Int32(slot), name: "Hardware MIDI Port")
            if !state.listenToAllSources && !state.enabledSourceIDs.contains(sourceInfo.uniqueID) {
                return ([], [])
            }

            var decodedBatch: [MIDIPacketRecord] = []
            for item in extractedPackets {
                let recs = state.decoder.decodeUMPWords(
                    item.words,
                    hostTicks: item.timeStamp,
                    direction: .incoming,
                    sourceUniqueID: sourceInfo.uniqueID,
                    portName: sourceInfo.name
                )
                decodedBatch.append(contentsOf: recs)
            }
            state.latestClockBPM = state.decoder.estimatedClockBPM
            var frames: [[UInt8]] = []
            var delayed: [DelayedMIDIFrame] = []
            processDecodedRecordsInLock(&state, decoded: decodedBatch, virtualFramesOut: &frames, delayedFramesOut: &delayed)
            return (frames, delayed)
        }

        dispatchVirtualEmission(immediate: outPayload.immediate, delayed: outPayload.delayed)
    }

    private func dispatchVirtualEmission(immediate: [[UInt8]], delayed: [DelayedMIDIFrame]) {
        for frame in immediate {
            emitToVirtualOut(frame)
        }
        for d in delayed {
            let ms = max(10, d.delayMilliseconds)
            DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + .milliseconds(ms)) { [weak self] in
                guard let self else { return }
                self.emitToVirtualOut(d.frame)
                self.lock.withLock { state in
                    let rec = MIDIPacketRecord(
                        sequenceNumber: 0,
                        timestampHostTicks: mach_absolute_time(),
                        timestampDate: Date(),
                        deltaMicroseconds: Double(ms * 1000),
                        direction: .virtualOut,
                        sourceUniqueID: -888_000,
                        portName: Self.virtualOutPortName,
                        rawBytes: d.frame,
                        umpWords: MIDIPacketDecoder.encodeToUMPPackets(d.frame).flatMap { $0 },
                        kind: d.frame.first.map { ($0 & 0xF0) == 0x80 ? .noteOff : .controlChange } ?? .controlChange,
                        channel: d.frame.first.map { ($0 & 0x0F) + 1 },
                        number: d.frame.count > 1 ? UInt16(d.frame[1] & 0x7F) : nil,
                        value: d.frame.count > 2 ? Int(d.frame[2] & 0x7F) : 0,
                        normalizedValue: 0,
                        summary: "Virtual Out → \(d.description)",
                        detailAnnotation: "Auto-Off Pulse Completion"
                    )
                    state.pendingRecords.append(rec)
                    self.scheduleFlushIfNeeded(&state)
                }
            }
        }
    }

    private func handleVirtualInEventList(_ eventListPtr: UnsafePointer<MIDIEventList>) {
        var collected: [(timeStamp: MIDITimeStamp, words: [UInt32])] = []
        for pkt in eventListPtr.unsafeSequence() {
            let ts = pkt.pointee.timeStamp != 0 ? pkt.pointee.timeStamp : mach_absolute_time()
            collected.append((ts, Array(pkt.words())))
        }
        let extractedPackets = collected

        let forwardInfo: (destID: Int32, bytes: [[UInt8]])? = lock.withLock { state in
            var rawFrames: [[UInt8]] = []
            for item in extractedPackets {
                let recs = state.decoder.decodeUMPWords(
                    item.words,
                    hostTicks: item.timeStamp,
                    direction: .virtualIn,
                    sourceUniqueID: -888_001,
                    portName: Self.virtualInPortName
                )
                state.pendingRecords.append(contentsOf: recs)
                for r in recs where !r.rawBytes.isEmpty {
                    rawFrames.append(r.rawBytes)
                }
            }
            scheduleFlushIfNeeded(&state)
            if let destID = state.forwardVirtualInDestinationID, !rawFrames.isEmpty {
                return (destID, rawFrames)
            }
            return nil
        }

        if let forward = forwardInfo {
            for frame in forward.bytes {
                if forward.destID == Self.simulatedDeckUniqueID {
                    handleSimulatedDeckDestinationReceive(frame)
                } else if isCoreMIDIOnline, outputPortRef != 0, let destRef = destinationRefByUniqueID[forward.destID] {
                    _ = sendUMPPackets(MIDIPacketDecoder.encodeToUMPPackets(frame), viaPort: outputPortRef, toEndpoint: destRef)
                }
            }
        }
    }

    private func processDecodedRecordsInLock(
        _ state: inout RealtimeState,
        decoded: [MIDIPacketRecord],
        virtualFramesOut: inout [[UInt8]],
        delayedFramesOut: inout [DelayedMIDIFrame]
    ) {
        var rulesMutated = false

        for record in decoded {
            state.pendingRecords.append(record)
            let translation = state.translator.process(record)
            if !translation.matchedRuleIDs.isEmpty {
                rulesMutated = true
            }
            delayedFramesOut.append(contentsOf: translation.delayedFrames)
            for (idx, frame) in translation.emittedFrames.enumerated() {
                virtualFramesOut.append(frame)
                if !translation.passedThroughOriginal {
                    let desc = idx < translation.outputDescriptions.count ? translation.outputDescriptions[idx] : "Virtual Remap Out"
                    let virtRec = MIDIPacketRecord(
                        sequenceNumber: record.sequenceNumber,
                        timestampHostTicks: record.timestampHostTicks,
                        timestampDate: record.timestampDate,
                        deltaMicroseconds: 0,
                        direction: .virtualOut,
                        sourceUniqueID: -888_000,
                        portName: Self.virtualOutPortName,
                        rawBytes: frame,
                        umpWords: MIDIPacketDecoder.encodeToUMPPackets(frame).flatMap { $0 },
                        kind: frame.first.map { ($0 & 0xF0) == 0x90 ? .noteOn : (($0 & 0xF0) == 0x80 ? .noteOff : .controlChange) } ?? .controlChange,
                        channel: frame.first.map { ($0 & 0x0F) + 1 },
                        number: frame.count > 1 ? UInt16(frame[1] & 0x7F) : nil,
                        value: frame.count > 2 ? Int(frame[2] & 0x7F) : (frame.count > 1 ? Int(frame[1] & 0x7F) : 0),
                        normalizedValue: frame.count > 2 ? Double(frame[2] & 0x7F) / 127.0 : 0,
                        summary: "Virtual Out → \(desc)",
                        detailAnnotation: "Translated from \(record.summary)"
                    )
                    state.pendingRecords.append(virtRec)
                }
            }
        }

        if rulesMutated {
            state.updatedRulesSnapshot = state.translator.rules
        }
        scheduleFlushIfNeeded(&state)
    }

    private func scheduleFlushIfNeeded(_ state: inout RealtimeState) {
        guard !state.flushScheduled, !state.pendingRecords.isEmpty else { return }
        state.flushScheduled = true

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.012) { [weak self] in
            self?.flushPendingToMainActor()
        }
    }

    @MainActor
    private func flushPendingToMainActor() {
        let payload: ([MIDIPacketRecord], [TranslationRule]?, Double?) = lock.withLock { state in
            let records = state.pendingRecords
            let rules = state.updatedRulesSnapshot
            let bpm = state.latestClockBPM
            state.pendingRecords.removeAll(keepingCapacity: true)
            state.updatedRulesSnapshot = nil
            state.flushScheduled = false
            return (records, rules, bpm)
        }

        if !payload.0.isEmpty {
            onPacketsBatch?(payload.0, payload.1, payload.2)
        }
    }

    // MARK: - CoreMIDI Property Readers

    private static func describeEndpoint(_ ref: MIDIEndpointRef, isSource: Bool, isDestination: Bool) -> MIDIEndpointDescriptor {
        let uid = int32Property(of: ref, key: kMIDIPropertyUniqueID) ?? Int32(ref)
        let name = stringProperty(of: ref, key: kMIDIPropertyName) ?? "MIDI Port \(uid)"
        let display = stringProperty(of: ref, key: kMIDIPropertyDisplayName) ?? name
        let mfg = stringProperty(of: ref, key: kMIDIPropertyManufacturer) ?? ""
        let model = stringProperty(of: ref, key: kMIDIPropertyModel) ?? ""
        let driver = stringProperty(of: ref, key: kMIDIPropertyDriverOwner) ?? ""
        let offline = (int32Property(of: ref, key: kMIDIPropertyOffline) ?? 0) != 0
        let maxSysex = int32Property(of: ref, key: kMIDIPropertyMaxSysExSpeed) ?? 3125
        let protoID = int32Property(of: ref, key: kMIDIPropertyProtocolID) ?? 1
        let protoStr = protoID == 2 ? "MIDI 2.0 (UMP)" : "MIDI 1.0"

        var entityRef: MIDIEntityRef = 0
        let statusEntity = MIDIEndpointGetEntity(ref, &entityRef)
        let isVirtual = (statusEntity != noErr || entityRef == 0)

        return MIDIEndpointDescriptor(
            uniqueID: uid,
            endpointRef: ref,
            name: name,
            displayName: display,
            manufacturer: mfg,
            model: model,
            driverOwner: driver,
            isSource: isSource,
            isDestination: isDestination,
            isVirtual: isVirtual,
            isOffline: offline,
            protocolName: protoStr,
            maxSysExSpeed: maxSysex
        )
    }

    private static func stringProperty(of obj: MIDIObjectRef, key: CFString) -> String? {
        var unmanagedStr: Unmanaged<CFString>?
        let err = MIDIObjectGetStringProperty(obj, key, &unmanagedStr)
        guard err == noErr, let cfStr = unmanagedStr?.takeRetainedValue() else {
            return nil
        }
        return cfStr as String
    }

    private static func int32Property(of obj: MIDIObjectRef, key: CFString) -> Int32? {
        var val: Int32 = 0
        let err = MIDIObjectGetIntegerProperty(obj, key, &val)
        return err == noErr ? val : nil
    }

    // MARK: - IOKit Physical USB Bus Scanner

    public static func scanUSBHardwareDevices() -> [USBHardwareDescriptor] {
        var results: [USBHardwareDescriptor] = []
        var iterator: io_iterator_t = 0
        let kr = IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator)
        guard kr == KERN_SUCCESS, iterator != 0 else { return results }
        defer { IOObjectRelease(iterator) }

        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }

            var cfProps: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &cfProps, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dict = cfProps?.takeRetainedValue() as? [String: Any] else {
                continue
            }

            let vid = (dict["idVendor"] as? Int) ?? 0
            let pid = (dict["idProduct"] as? Int) ?? 0
            guard vid != 0 else { continue }

            // Skip internal Apple root hubs (0x05AC hubs) unless Audio/MIDI/HID external peripheral
            let product = (dict["USB Product Name"] as? String)
                ?? (dict["kUSBProductString"] as? String)
                ?? "USB Device"
            let vendor = (dict["USB Vendor Name"] as? String)
                ?? (dict["kUSBVendorString"] as? String)
                ?? String(format: "Vendor 0x%04X", vid)
            let serial = (dict["USB Serial Number"] as? String)
                ?? (dict["kUSBSerialNumberString"] as? String)
                ?? ""
            let location = (dict["locationID"] as? UInt32) ?? 0
            let speedCode = (dict["Device Speed"] as? Int) ?? 2
            let maxPowerRaw = (dict["bMaxPower"] as? Int) ?? 0
            let deviceClass = (dict["bDeviceClass"] as? Int) ?? 0

            // Inspect child USB interfaces for Audio/MIDI (0x01) or HID (0x03)
            var hasAudio = (deviceClass == 0x01)
            var hasHID = (deviceClass == 0x03)

            var childIter: io_iterator_t = 0
            if IORegistryEntryGetChildIterator(service, kIOServicePlane, &childIter) == KERN_SUCCESS, childIter != 0 {
                var child = IOIteratorNext(childIter)
                while child != 0 {
                    defer {
                        IOObjectRelease(child)
                        child = IOIteratorNext(childIter)
                    }
                    var childProps: Unmanaged<CFMutableDictionary>?
                    if IORegistryEntryCreateCFProperties(child, &childProps, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                       let cDict = childProps?.takeRetainedValue() as? [String: Any],
                       let ifClass = cDict["bInterfaceClass"] as? Int {
                        if ifClass == 0x01 { hasAudio = true }
                        if ifClass == 0x03 { hasHID = true }
                    }
                }
                IOObjectRelease(childIter)
            }

            // Skip generic USB hubs (class 0x09)
            if deviceClass == 0x09 { continue }

            let speedText: String
            switch speedCode {
            case 0: speedText = "Low Speed (1.5 Mbps)"
            case 1: speedText = "Full Speed (12 Mbps)"
            case 2: speedText = "High Speed (480 Mbps)"
            case 3: speedText = "SuperSpeed (5 Gbps)"
            case 4: speedText = "SuperSpeed+ (10 Gbps)"
            default: speedText = "USB Speed \(speedCode)"
            }

            let classDesc: String
            if hasAudio && hasHID {
                classDesc = "Composite USB Audio/MIDI + HID Controller"
            } else if hasAudio {
                classDesc = "USB Audio / Class-Compliant MIDI"
            } else if hasHID {
                classDesc = "USB HID Interface (Check Vendor Mode)"
            } else if deviceClass == 0xFF {
                classDesc = "Vendor-Specific USB Protocol (0xFF)"
            } else {
                classDesc = String(format: "USB Class 0x%02X", deviceClass)
            }

            results.append(USBHardwareDescriptor(
                id: "\(vid)-\(pid)-\(location)",
                productName: product,
                vendorName: vendor,
                vendorID: vid,
                productID: pid,
                serialNumber: serial,
                locationID: location,
                usbSpeedDescription: speedText,
                busPowerMilliamps: maxPowerRaw * 2,
                deviceClassDescription: classDesc,
                hasHIDInterface: hasHID,
                hasAudioMIDIInterface: hasAudio
            ))
        }

        return results.sorted { lhs, rhs in
            if lhs.hasAudioMIDIInterface != rhs.hasAudioMIDIInterface {
                return lhs.hasAudioMIDIInterface && !rhs.hasAudioMIDIInterface
            }
            return lhs.productName < rhs.productName
        }
    }
}
