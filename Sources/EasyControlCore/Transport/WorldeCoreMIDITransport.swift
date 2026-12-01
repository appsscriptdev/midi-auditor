import Foundation
import CoreMIDI
import IOKit

// MARK: - Endpoint & Live MIDI Event Types

public struct MIDIEndpointInfo: Identifiable, Equatable, Hashable, Sendable {
    public let uniqueID: Int32
    public let endpointRef: MIDIEndpointRef
    public let name: String
    public let manufacturer: String
    public let isWorldeMatch: Bool

    public var id: Int32 { uniqueID }
}

public struct USBControllerPresence: Equatable, Sendable {
    public let productName: String
    public let vendorID: Int
    public let productID: Int

    public var formattedVIDPID: String {
        String(format: "0x%04X : 0x%04X", vendorID, productID)
    }
}

public enum LiveMIDIKind: Equatable, Sendable {
    case controlChange(channel: UInt8, cc: UInt8, value: UInt8)
    case noteOn(channel: UInt8, note: UInt8, velocity: UInt8)
    case noteOff(channel: UInt8, note: UInt8, velocity: UInt8)
    case programChange(channel: UInt8, program: UInt8)
    case mmcCommand(deviceID: UInt8, subID: UInt8)
    case other
}

public struct LiveMIDIEvent: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let rawBytes: [UInt8]
    public let kind: LiveMIDIKind
    public let summary: String

    public var hexString: String {
        rawBytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    public init(id: UUID = UUID(), timestamp: Date = Date(), rawBytes: [UInt8], kind: LiveMIDIKind, summary: String) {
        self.id = id
        self.timestamp = timestamp
        self.rawBytes = rawBytes
        self.kind = kind
        self.summary = summary
    }

    public static func decode(bytes: [UInt8]) -> LiveMIDIEvent {
        guard let first = bytes.first else {
            return LiveMIDIEvent(rawBytes: bytes, kind: .other, summary: "Empty Packet")
        }

        // Check Universal Real-Time SysEx MMC: F0 7F <devID> 06 <subID> F7
        if first == 0xF0, bytes.count >= 6, bytes[1] == 0x7F, bytes[3] == 0x06 {
            let devID = bytes[2]
            let subID = bytes[4]
            let cmdName: String
            if subID >= 1, let mmc = MMCCommandType(rawValue: subID - 1) {
                cmdName = mmc.title
            } else {
                cmdName = String(format: "SubID 0x%02X", subID)
            }
            return LiveMIDIEvent(
                rawBytes: bytes,
                kind: .mmcCommand(deviceID: devID, subID: subID),
                summary: "MMC \(cmdName) (Dev \(devID))"
            )
        }

        let statusHi = first & 0xF0
        let ch = (first & 0x0F) + 1
        switch statusHi {
        case 0xB0 where bytes.count >= 3:
            let cc = bytes[1] & 0x7F
            let val = bytes[2] & 0x7F
            return LiveMIDIEvent(
                rawBytes: Array(bytes.prefix(3)),
                kind: .controlChange(channel: ch, cc: cc, value: val),
                summary: "Ch \(ch) · CC \(cc) → \(val)"
            )
        case 0x90 where bytes.count >= 3:
            let note = bytes[1] & 0x7F
            let vel = bytes[2] & 0x7F
            if vel == 0 {
                return LiveMIDIEvent(
                    rawBytes: Array(bytes.prefix(3)),
                    kind: .noteOff(channel: ch, note: note, velocity: 0),
                    summary: "Ch \(ch) · Note Off \(MIDINoteFormatter.label(for: note))"
                )
            }
            return LiveMIDIEvent(
                rawBytes: Array(bytes.prefix(3)),
                kind: .noteOn(channel: ch, note: note, velocity: vel),
                summary: "Ch \(ch) · Note On \(MIDINoteFormatter.label(for: note)) vel \(vel)"
            )
        case 0x80 where bytes.count >= 3:
            let note = bytes[1] & 0x7F
            let vel = bytes[2] & 0x7F
            return LiveMIDIEvent(
                rawBytes: Array(bytes.prefix(3)),
                kind: .noteOff(channel: ch, note: note, velocity: vel),
                summary: "Ch \(ch) · Note Off \(MIDINoteFormatter.label(for: note))"
            )
        case 0xC0 where bytes.count >= 2:
            let prog = bytes[1] & 0x7F
            return LiveMIDIEvent(
                rawBytes: Array(bytes.prefix(2)),
                kind: .programChange(channel: ch, program: prog),
                summary: "Ch \(ch) · Program Change \(prog)"
            )
        default:
            let hex = bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
            return LiveMIDIEvent(rawBytes: bytes, kind: .other, summary: "MIDI [\(hex)]")
        }
    }
}

public enum TransferProgressPhase: Equatable, Sendable {
    case handshaking
    case reading(bytesDone: Int, totalBytes: Int)
    case writingPage(page: Int, totalPages: Int, byteInPage: Int, pageSize: Int)
    case committingPage(page: Int, totalPages: Int)
    case verifying
}

public enum WorldeTransportError: LocalizedError, Sendable {
    case coreMIDIInitFailed(OSStatus)
    case endpointsUnavailable
    case handshakeFailed(String)
    case readTimeout(byteIndex: Int)
    case writeAckTimeout(stage: String)
    case verificationMismatch(byteOffset: Int, expected: UInt8, actual: UInt8)
    case transferAlreadyInProgress

    public var errorDescription: String? {
        switch self {
        case .coreMIDIInitFailed(let status):
            return "Failed to initialize macOS CoreMIDI client (OSStatus \(status))."
        case .endpointsUnavailable:
            return "WORLDE EasyControl MIDI ports are not connected. Check USB cable and port selection."
        case .handshakeFailed(let reason):
            return "Controller handshake failed: \(reason)"
        case .readTimeout(let byteIndex):
            return "Controller timed out while reading EEPROM byte \(byteIndex) of \(EasyControlConstants.totalReadStreamLength)."
        case .writeAckTimeout(let stage):
            return "Controller did not acknowledge EEPROM write (\(stage))."
        case .verificationMismatch(let offset, let expected, let actual):
            return String(format: "EEPROM verify mismatch at byte 0x%03X (expected 0x%02X, read 0x%02X).", offset, expected, actual)
        case .transferAlreadyInProgress:
            return "Another hardware read/write operation is currently running."
        }
    }
}

// MARK: - Native CoreMIDI Transport Manager

public final class WorldeCoreMIDITransport: @unchecked Sendable {
    private let stateLock = NSLock()
    private let transferQueue = DispatchQueue(label: "com.worlde.easycontrol.transfer", qos: .userInitiated)

    private var clientRef: MIDIClientRef = 0
    private var inputPortRef: MIDIPortRef = 0
    private var outputPortRef: MIDIPortRef = 0
    private var connectedSourceRef: MIDIEndpointRef = 0

    private var isTransferring: Bool = false
    private var rxPackets: [[UInt8]] = []
    private var rxSemaphore = DispatchSemaphore(value: 0)
    private var sysexContinuationBuffer: [UInt8] = []

    public var onEndpointsChanged: (@Sendable () -> Void)?
    public var onLiveMIDIEvent: (@Sendable (LiveMIDIEvent) -> Void)?

    public init() {}

    public func start() throws {
        stateLock.lock()
        let alreadyStarted = clientRef != 0
        stateLock.unlock()
        if alreadyStarted { return }

        var client = MIDIClientRef()
        let status = MIDIClientCreateWithBlock("EasyControlEditClient" as CFString, &client) { [weak self] notificationPtr in
            let msgID = notificationPtr.pointee.messageID
            switch msgID {
            case .msgSetupChanged, .msgObjectAdded, .msgObjectRemoved:
                self?.onEndpointsChanged?()
            default:
                break
            }
        }
        guard status == noErr else {
            throw WorldeTransportError.coreMIDIInitFailed(status)
        }

        var inPort = MIDIPortRef()
        let inStatus = MIDIInputPortCreateWithBlock(client, "EasyControlIn" as CFString, &inPort) { [weak self] pktListPtr, _ in
            self?.handleIncomingPacketList(pktListPtr)
        }
        guard inStatus == noErr else {
            MIDIClientDispose(client)
            throw WorldeTransportError.coreMIDIInitFailed(inStatus)
        }

        var outPort = MIDIPortRef()
        let outStatus = MIDIOutputPortCreate(client, "EasyControlOut" as CFString, &outPort)
        guard outStatus == noErr else {
            MIDIPortDispose(inPort)
            MIDIClientDispose(client)
            throw WorldeTransportError.coreMIDIInitFailed(outStatus)
        }

        stateLock.lock()
        self.clientRef = client
        self.inputPortRef = inPort
        self.outputPortRef = outPort
        stateLock.unlock()
    }

    deinit {
        if inputPortRef != 0 {
            if connectedSourceRef != 0 {
                MIDIPortDisconnectSource(inputPortRef, connectedSourceRef)
            }
            MIDIPortDispose(inputPortRef)
        }
        if outputPortRef != 0 {
            MIDIPortDispose(outputPortRef)
        }
        if clientRef != 0 {
            MIDIClientDispose(clientRef)
        }
    }

    // MARK: - Endpoint Enumeration & Connection

    public func availableSources() -> [MIDIEndpointInfo] {
        let count = MIDIGetNumberOfSources()
        return (0..<count).compactMap { index in
            let ref = MIDIGetSource(index)
            guard ref != 0 else { return nil }
            return makeEndpointInfo(ref)
        }
    }

    public func availableDestinations() -> [MIDIEndpointInfo] {
        let count = MIDIGetNumberOfDestinations()
        return (0..<count).compactMap { index in
            let ref = MIDIGetDestination(index)
            guard ref != 0 else { return nil }
            return makeEndpointInfo(ref)
        }
    }

    public func connectSource(_ source: MIDIEndpointInfo?) {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard inputPortRef != 0 else { return }
        if connectedSourceRef != 0 {
            MIDIPortDisconnectSource(inputPortRef, connectedSourceRef)
            connectedSourceRef = 0
        }
        if let src = source, src.endpointRef != 0 {
            MIDIPortConnectSource(inputPortRef, src.endpointRef, nil)
            connectedSourceRef = src.endpointRef
        }
    }

    /// Scans the macOS IOKit USB registry for a physically attached WORLDE controller.
    public func scanUSBPresence() -> USBControllerPresence? {
        for className in ["IOUSBHostDevice", "IOUSBDevice"] {
            guard let matching = IOServiceMatching(className) else { continue }
            var iter: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iter) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(iter) }

            var service = IOIteratorNext(iter)
            while service != 0 {
                defer {
                    IOObjectRelease(service)
                    service = IOIteratorNext(iter)
                }
                let vid = ioIntProperty(service, "idVendor") ?? 0
                let pid = ioIntProperty(service, "idProduct") ?? 0
                let name = ioStringProperty(service, "USB Product Name")
                    ?? ioStringProperty(service, "kUSBProductString")
                    ?? ""
                let matchesKnownPair = EasyControlConstants.knownUSBIdentifiers.contains {
                    $0.vid == vid && $0.pid == pid
                }
                let matchesName = name.lowercased().contains("worlde") || name.lowercased().contains("easy control")
                if matchesKnownPair || matchesName {
                    return USBControllerPresence(
                        productName: name.isEmpty ? "WORLDE EasyControl.9" : name,
                        vendorID: vid,
                        productID: pid
                    )
                }
            }
        }
        return nil
    }

    // MARK: - High-Level Async Hardware Operations

    public func performHandshake(
        source: MIDIEndpointInfo,
        destination: MIDIEndpointInfo
    ) async throws -> HandshakeResult {
        try beginTransfer()
        connectSource(source)

        return try await withCheckedThrowingContinuation { continuation in
            transferQueue.async {
                defer { self.endTransfer() }
                do {
                    let result = try self.handshakeSync(destinationRef: destination.endpointRef)
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public func readAllScenes(
        source: MIDIEndpointInfo,
        destination: MIDIEndpointInfo,
        progress: @escaping @Sendable (TransferProgressPhase) -> Void
    ) async throws -> (scenes: [EasyControlScene], rawImage: Data, handshake: HandshakeResult) {
        try beginTransfer()
        connectSource(source)

        return try await withCheckedThrowingContinuation { continuation in
            transferQueue.async {
                defer { self.endTransfer() }
                do {
                    let output = try self.readAllScenesSync(
                        destinationRef: destination.endpointRef,
                        progress: progress
                    )
                    continuation.resume(returning: output)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public func writeAllScenes(
        _ scenes: [EasyControlScene],
        source: MIDIEndpointInfo,
        destination: MIDIEndpointInfo,
        verifyAfterWrite: Bool,
        progress: @escaping @Sendable (TransferProgressPhase) -> Void
    ) async throws -> HandshakeResult {
        let encodedPayload = try EasyControlBinaryCodec.encodeAllScenes(scenes)
        try beginTransfer()
        connectSource(source)

        return try await withCheckedThrowingContinuation { continuation in
            transferQueue.async {
                defer { self.endTransfer() }
                do {
                    let hs = try self.writeAllScenesSync(
                        encodedPayload: encodedPayload,
                        destinationRef: destination.endpointRef,
                        verifyAfterWrite: verifyAfterWrite,
                        progress: progress
                    )
                    continuation.resume(returning: hs)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - Synchronous Protocol Execution on Transfer Queue

    private func handshakeSync(destinationRef: MIDIEndpointRef) throws -> HandshakeResult {
        var lastError: Error?
        for attempt in 1...3 {
            drainRxQueue()
            sendMIDISync([0x9B, 0x01, 0x02], to: destinationRef, paceSeconds: 0.004)
            sendMIDISync([0x9B, 0x7E, 0x7D], to: destinationRef, paceSeconds: 0.004)

            var collected: [[UInt8]] = []
            // First packet wait up to 350ms, subsequent burst packets up to 60ms each
            if let first = popRxPacket(timeoutMs: 350) {
                collected.append(first)
                while let next = popRxPacket(timeoutMs: 60) {
                    collected.append(next)
                }
            }

            do {
                let hs = try EasyControlBinaryCodec.validateHandshakePackets(collected)
                return hs
            } catch {
                lastError = error
                if attempt < 3 {
                    Thread.sleep(forTimeInterval: 0.08)
                }
            }
        }
        throw WorldeTransportError.handshakeFailed(lastError?.localizedDescription ?? "No response from device")
    }

    private func readAllScenesSync(
        destinationRef: MIDIEndpointRef,
        progress: @escaping @Sendable (TransferProgressPhase) -> Void
    ) throws -> (scenes: [EasyControlScene], rawImage: Data, handshake: HandshakeResult) {
        progress(.handshaking)
        let hs = try handshakeSync(destinationRef: destinationRef)

        // Start Read: 9B 01 04
        // Hardware replies with two 3-byte MIDI messages in a single USB bulk packet (9B 01 04 + 9B 00 01).
        // Wait for the initial ACK, allow 45ms settle, and drain all burst packets so byte 0 is never shifted.
        drainRxQueue()
        sendMIDISync([0x9B, 0x01, 0x04], to: destinationRef, paceSeconds: 0.004)
        _ = popRxPacket(timeoutMs: 450)
        Thread.sleep(forTimeInterval: 0.045)
        drainRxQueue()

        let totalBytes = EasyControlConstants.totalReadStreamLength
        var rawStream = [UInt8]()
        rawStream.reserveCapacity(totalBytes)

        for byteIndex in 0..<totalBytes {
            if byteIndex % 16 == 0 || byteIndex == totalBytes - 1 {
                progress(.reading(bytesDone: byteIndex + 1, totalBytes: totalBytes))
            }

            var decodedByte: UInt8?
            for retry in 0..<3 {
                if retry > 0 {
                    drainRxQueue()
                }
                sendMIDISync([0x9B, 0x01, 0x06], to: destinationRef, paceSeconds: 0.004)

                let deadline = Date().addingTimeInterval(0.45)
                while Date() < deadline {
                    guard let pkt = popRxPacket(timeoutMs: 150) else { break }
                    if EasyControlBinaryCodec.isValidNibbleReplyPacket(pkt),
                       let b = try? EasyControlBinaryCodec.decodeNibbleReplyPacket(pkt) {
                        decodedByte = b
                        break
                    }
                }
                if decodedByte != nil { break }
            }

            guard let validByte = decodedByte else {
                // Attempt clean End-Read before throwing
                sendMIDISync([0x9B, 0x01, 0x05], to: destinationRef, paceSeconds: 0.004)
                throw WorldeTransportError.readTimeout(byteIndex: byteIndex)
            }
            rawStream.append(validByte)
        }

        // End Read: 9B 01 05
        sendMIDISync([0x9B, 0x01, 0x05], to: destinationRef, paceSeconds: 0.010)
        Thread.sleep(forTimeInterval: 0.03)
        drainRxQueue()

        let rawData = Data(rawStream.prefix(EasyControlConstants.totalScenesByteLength))
        let scenes = try EasyControlBinaryCodec.decodeAllScenes(from: rawData)
        return (scenes: scenes, rawImage: rawData, handshake: hs)
    }

    private func writeAllScenesSync(
        encodedPayload: Data,
        destinationRef: MIDIEndpointRef,
        verifyAfterWrite: Bool,
        progress: @escaping @Sendable (TransferProgressPhase) -> Void
    ) throws -> HandshakeResult {
        progress(.handshaking)
        let hs = try handshakeSync(destinationRef: destinationRef)

        let pages = EasyControlBinaryCodec.buildWritePages(for: encodedPayload)
        let pageCount = pages.count

        // Start Write: 9B 01 03 followed by Page Count: 9B <hi> <lo>
        drainRxQueue()
        sendMIDISync([0x9B, 0x01, 0x03], to: destinationRef, paceSeconds: 0.004)
        sendMIDISync(EasyControlBinaryCodec.encodePageCountPacket(pageCount: pageCount), to: destinationRef, paceSeconds: 0.004)

        guard popRxPacket(timeoutMs: 1000) != nil else {
            throw WorldeTransportError.writeAckTimeout(stage: "Start Write Page Count")
        }
        Thread.sleep(forTimeInterval: 0.045)
        drainRxQueue()

        for (pageZeroIdx, pageBytes) in pages.enumerated() {
            let pageNum = pageZeroIdx + 1
            for (byteIdx, byte) in pageBytes.enumerated() {
                if byteIdx % 16 == 0 || byteIdx == pageBytes.count - 1 {
                    progress(.writingPage(
                        page: pageNum,
                        totalPages: pageCount,
                        byteInPage: byteIdx + 1,
                        pageSize: pageBytes.count
                    ))
                }
                let pkt = EasyControlBinaryCodec.encodeWriteNibblePacket(byte: byte)
                sendMIDISync(pkt, to: destinationRef, paceSeconds: 0.004)
            }

            // Original ControlSceneAction sleeps 1.0s before reading EEPROM page ACK and 1.0s after
            progress(.committingPage(page: pageNum, totalPages: pageCount))
            Thread.sleep(forTimeInterval: 1.0)
            guard popRxPacket(timeoutMs: 2500) != nil else {
                throw WorldeTransportError.writeAckTimeout(stage: "Page \(pageNum)/\(pageCount) Commit")
            }
            Thread.sleep(forTimeInterval: 0.05)
            drainRxQueue()
            Thread.sleep(forTimeInterval: 1.0)
        }

        if verifyAfterWrite {
            progress(.verifying)
            let readBack = try readAllScenesSync(destinationRef: destinationRef) { _ in }
            let expectedBytes = Array(encodedPayload)
            let actualBytes = Array(readBack.rawImage)
            let checkLen = min(expectedBytes.count, actualBytes.count)
            for i in 0..<checkLen where expectedBytes[i] != actualBytes[i] {
                throw WorldeTransportError.verificationMismatch(
                    byteOffset: i,
                    expected: expectedBytes[i],
                    actual: actualBytes[i]
                )
            }
        }

        return hs
    }

    // MARK: - Low-Level CoreMIDI Packet Handling

    private func sendMIDISync(_ bytes: [UInt8], to destination: MIDIEndpointRef, paceSeconds: TimeInterval) {
        guard outputPortRef != 0, destination != 0 else { return }
        var packetList = MIDIPacketList()
        withUnsafeMutablePointer(to: &packetList) { listPtr in
            let pkt = MIDIPacketListInit(listPtr)
            _ = MIDIPacketListAdd(listPtr, 1024, pkt, 0, bytes.count, bytes)
            MIDISend(outputPortRef, destination, listPtr)
        }
        if paceSeconds > 0 {
            Thread.sleep(forTimeInterval: paceSeconds)
        }
    }

    private func handleIncomingPacketList(_ packetListPtr: UnsafePointer<MIDIPacketList>) {
        let list = packetListPtr.pointee
        var packet = list.packet

        stateLock.lock()
        let inTransfer = isTransferring
        stateLock.unlock()

        for _ in 0..<list.numPackets {
            let length = Int(packet.length)
            if length > 0 {
                let rawBytes = withUnsafeBytes(of: &packet.data) { ptr in
                    Array(ptr.prefix(length))
                }
                let messages = splitMIDIMessages(rawBytes)
                for msg in messages {
                    if inTransfer {
                        enqueueRxPacket(msg)
                    } else {
                        let event = LiveMIDIEvent.decode(bytes: msg)
                        onLiveMIDIEvent?(event)
                    }
                }
            }
            packet = MIDIPacketNext(&packet).pointee
        }
    }

    /// Splits a raw CoreMIDI packet buffer into discrete MIDI messages (3-byte voice, 2-byte voice, or F0..F7 SysEx).
    private func splitMIDIMessages(_ bytes: [UInt8]) -> [[UInt8]] {
        var result: [[UInt8]] = []
        var idx = 0

        while idx < bytes.count {
            let b = bytes[idx]

            // Real-time 1-byte messages (F8..FF)
            if b >= 0xF8 {
                idx += 1
                continue
            }

            // SysEx start or continuation
            if b == 0xF0 || !sysexContinuationBuffer.isEmpty {
                if b == 0xF0 {
                    sysexContinuationBuffer = [0xF0]
                    idx += 1
                }
                while idx < bytes.count {
                    let sb = bytes[idx]
                    idx += 1
                    sysexContinuationBuffer.append(sb)
                    if sb == 0xF7 {
                        result.append(sysexContinuationBuffer)
                        sysexContinuationBuffer.removeAll()
                        break
                    }
                }
                continue
            }

            let hi = b & 0xF0
            if hi == 0x80 || hi == 0x90 || hi == 0xA0 || hi == 0xB0 || hi == 0xE0 {
                if idx + 3 <= bytes.count {
                    result.append(Array(bytes[idx..<(idx + 3)]))
                    idx += 3
                } else {
                    result.append(Array(bytes[idx...]))
                    break
                }
            } else if hi == 0xC0 || hi == 0xD0 {
                if idx + 2 <= bytes.count {
                    result.append(Array(bytes[idx..<(idx + 2)]))
                    idx += 2
                } else {
                    result.append(Array(bytes[idx...]))
                    break
                }
            } else {
                result.append(Array(bytes[idx...]))
                break
            }
        }
        return result
    }

    private func beginTransfer() throws {
        stateLock.lock()
        defer { stateLock.unlock() }
        if isTransferring {
            throw WorldeTransportError.transferAlreadyInProgress
        }
        isTransferring = true
        rxPackets.removeAll()
        rxSemaphore = DispatchSemaphore(value: 0)
    }

    private func endTransfer() {
        stateLock.lock()
        isTransferring = false
        rxPackets.removeAll()
        stateLock.unlock()
    }

    private func enqueueRxPacket(_ msg: [UInt8]) {
        stateLock.lock()
        rxPackets.append(msg)
        stateLock.unlock()
        rxSemaphore.signal()
    }

    private func drainRxQueue() {
        stateLock.lock()
        rxPackets.removeAll()
        stateLock.unlock()
        while rxSemaphore.wait(timeout: .now()) == .success {}
    }

    private func popRxPacket(timeoutMs: Int) -> [UInt8]? {
        let waitResult = rxSemaphore.wait(timeout: .now() + .milliseconds(timeoutMs))
        guard waitResult == .success else { return nil }
        stateLock.lock()
        defer { stateLock.unlock() }
        return rxPackets.isEmpty ? nil : rxPackets.removeFirst()
    }

    // MARK: - Property Helpers

    private func makeEndpointInfo(_ ref: MIDIEndpointRef) -> MIDIEndpointInfo {
        var uid: Int32 = 0
        MIDIObjectGetIntegerProperty(ref, kMIDIPropertyUniqueID, &uid)
        let name = midiStringProperty(ref, kMIDIPropertyDisplayName)
            ?? midiStringProperty(ref, kMIDIPropertyName)
            ?? "MIDI Endpoint \(uid)"
        let manufacturer = midiStringProperty(ref, kMIDIPropertyManufacturer) ?? ""
        let lower = (name + " " + manufacturer).lowercased()
        let isWorlde = lower.contains("worlde") || lower.contains("easy control") || lower.contains("easycontrol")
        return MIDIEndpointInfo(
            uniqueID: uid,
            endpointRef: ref,
            name: name,
            manufacturer: manufacturer,
            isWorldeMatch: isWorlde
        )
    }

    private func midiStringProperty(_ obj: MIDIObjectRef, _ prop: CFString) -> String? {
        var unmanaged: Unmanaged<CFString>?
        let err = MIDIObjectGetStringProperty(obj, prop, &unmanaged)
        guard err == noErr, let cfStr = unmanaged?.takeRetainedValue() else { return nil }
        return cfStr as String
    }

    private func ioIntProperty(_ service: io_service_t, _ key: String) -> Int? {
        guard let cf = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() else {
            return nil
        }
        return (cf as? NSNumber)?.intValue
    }

    private func ioStringProperty(_ service: io_service_t, _ key: String) -> String? {
        guard let cf = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() else {
            return nil
        }
        return cf as? String
    }
}
