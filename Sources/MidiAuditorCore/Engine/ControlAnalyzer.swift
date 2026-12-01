import Foundation

public final class ControlAnalyzer {
    public private(set) var controlsByFingerprint: [String: DiscoveredControl] = [:]
    public private(set) var orderedFingerprints: [String] = []
    public private(set) var lastTouchedFingerprint: String?

    private struct RecentDeltaState {
        var lastNonZeroPressTicks: UInt64?
        var recentValues: [Int] = []
        var pressTimestamps: [TimeInterval] = []
        var releaseTimestamps: [TimeInterval] = []
    }

    private var telemetryByFingerprint: [String: RecentDeltaState] = [:]
    private var active14BitMSBsByPortChannel: [String: Set<UInt8>] = [:]
    private var lastNRPNUpdateAtByPortChannel: [String: TimeInterval] = [:]

    public init() {}

    public func reset() {
        controlsByFingerprint.removeAll()
        orderedFingerprints.removeAll()
        telemetryByFingerprint.removeAll()
        active14BitMSBsByPortChannel.removeAll()
        lastNRPNUpdateAtByPortChannel.removeAll()
        lastTouchedFingerprint = nil
    }

    public func loadControls(_ controls: [DiscoveredControl]) {
        reset()
        for c in controls {
            controlsByFingerprint[c.fingerprint] = c
            orderedFingerprints.append(c.fingerprint)
        }
    }

    public var orderedControls: [DiscoveredControl] {
        orderedFingerprints.compactMap { controlsByFingerprint[$0] }
    }

    /// Processes an incoming packet record and returns the updated or newly discovered control, if applicable.
    @discardableResult
    public func ingest(_ packet: MIDIPacketRecord) -> DiscoveredControl? {
        guard packet.direction == .incoming,
              let fp = packet.controlFingerprint else {
            return nil
        }

        let now = packet.timestampDate.timeIntervalSince1970
        let portChKey = "\(packet.sourceUniqueID)|\(packet.channel ?? 0)"

        // Handle NRPN suppression of raw CC 6 / CC 38 data-entry helper messages
        if packet.kind == .nrpn || packet.kind == .rpn {
            lastNRPNUpdateAtByPortChannel[portChKey] = now
            let cc6FP = "src:\(packet.sourceUniqueID)|ch:\(packet.channel ?? 1)|cc:6"
            let cc38FP = "src:\(packet.sourceUniqueID)|ch:\(packet.channel ?? 1)|cc:38"
            removeControl(fingerprint: cc6FP)
            removeControl(fingerprint: cc38FP)
        } else if packet.kind == .controlChange, let cc = packet.number, (cc == 6 || cc == 38) {
            if let lastNRPN = lastNRPNUpdateAtByPortChannel[portChKey], (now - lastNRPN) < 0.25 {
                return nil
            }
        }

        // Handle 14-bit CC pair promotion (merge individual MSB & LSB CC controls into the unified 14-bit control)
        if packet.kind == .cc14Bit, let msb = packet.number.map({ UInt8(clamping: $0) }) {
            let lsb = msb + 32
            var set = active14BitMSBsByPortChannel[portChKey] ?? []
            set.insert(msb)
            active14BitMSBsByPortChannel[portChKey] = set

            let msbFP = "src:\(packet.sourceUniqueID)|ch:\(packet.channel ?? 1)|cc:\(msb)"
            let lsbFP = "src:\(packet.sourceUniqueID)|ch:\(packet.channel ?? 1)|cc:\(lsb)"
            let preservedLabel = controlsByFingerprint[msbFP]?.customLabel
            removeControl(fingerprint: msbFP)
            removeControl(fingerprint: lsbFP)

            if controlsByFingerprint[fp] == nil, let label = preservedLabel, !label.hasPrefix("CC ") {
                // Keep any custom name the user typed before 14-bit pair was detected
                var created = createInitialControl(from: packet, fingerprint: fp, now: now)
                created.customLabel = label
                controlsByFingerprint[fp] = created
                orderedFingerprints.append(fp)
                lastTouchedFingerprint = fp
                return created
            }
        } else if packet.kind == .controlChange, let ccNum = packet.number.map({ UInt8(clamping: $0) }) {
            if let set = active14BitMSBsByPortChannel[portChKey] {
                if set.contains(ccNum) || (ccNum >= 32 && set.contains(ccNum - 32)) {
                    // Already tracked as unified 14-bit high-res CC control
                    return controlsByFingerprint["src:\(packet.sourceUniqueID)|ch:\(packet.channel ?? 1)|cc14:\(ccNum >= 32 ? ccNum - 32 : ccNum)"]
                }
            }
        }

        if var existing = controlsByFingerprint[fp] {
            updateExistingControl(&existing, with: packet, now: now)
            controlsByFingerprint[fp] = existing
            if packet.kind != .noteOff {
                lastTouchedFingerprint = fp
            }
            return existing
        } else {
            let created = createInitialControl(from: packet, fingerprint: fp, now: now)
            controlsByFingerprint[fp] = created
            orderedFingerprints.append(fp)
            var state = RecentDeltaState()
            state.recentValues = [packet.value]
            if packet.value > 0 {
                state.pressTimestamps = [now]
            }
            telemetryByFingerprint[fp] = state
            lastTouchedFingerprint = fp
            return created
        }
    }

    public func renameControl(fingerprint: String, newLabel: String, notes: String? = nil) {
        guard var ctrl = controlsByFingerprint[fingerprint] else { return }
        ctrl.customLabel = newLabel
        if let notes {
            ctrl.notes = notes
        }
        controlsByFingerprint[fingerprint] = ctrl
    }

    public func setTypeOverride(fingerprint: String, overrideType: InferredControlHardwareType?) {
        guard var ctrl = controlsByFingerprint[fingerprint] else { return }
        ctrl.typeOverride = overrideType
        controlsByFingerprint[fingerprint] = ctrl
    }

    public func addLEDBookmark(to fingerprint: String, bookmark: LEDBookmark) {
        guard var ctrl = controlsByFingerprint[fingerprint] else { return }
        ctrl.ledBookmarks.append(bookmark)
        controlsByFingerprint[fingerprint] = ctrl
    }

    public func removeLEDBookmark(from fingerprint: String, bookmarkID: UUID) {
        guard var ctrl = controlsByFingerprint[fingerprint] else { return }
        ctrl.ledBookmarks.removeAll { $0.id == bookmarkID }
        controlsByFingerprint[fingerprint] = ctrl
    }

    private func removeControl(fingerprint: String) {
        if controlsByFingerprint.removeValue(forKey: fingerprint) != nil {
            orderedFingerprints.removeAll { $0 == fingerprint }
            telemetryByFingerprint.removeValue(forKey: fingerprint)
        }
    }

    private func createInitialControl(from packet: MIDIPacketRecord, fingerprint: String, now: TimeInterval) -> DiscoveredControl {
        let initialType: InferredControlHardwareType
        let defaultLabel: String
        var lsbNum: UInt8? = nil
        var sysExTemplate: [UInt8] = []
        var sysExDynIndex: Int? = nil

        switch packet.kind {
        case .noteOn, .noteOff, .polyAftertouch:
            let n = UInt8(clamping: packet.number ?? 60)
            let isVariableVel = packet.value > 0 && packet.value < 127
            initialType = (isVariableVel || packet.kind == .polyAftertouch) ? .velocityPad : .momentaryButton
            defaultLabel = "Note \(n) (\(MIDINomenclature.noteName(n)))"

        case .controlChange:
            let cc = UInt8(clamping: packet.number ?? 0)
            initialType = (packet.value == 0 || packet.value == 127) ? .momentaryButton : .continuousFaderOrKnob
            defaultLabel = "CC \(cc) (\(MIDINomenclature.ccName(cc)))"

        case .cc14Bit:
            let msb = UInt8(clamping: packet.number ?? 0)
            lsbNum = msb + 32
            initialType = .highRes14BitFader
            defaultLabel = "High-Res CC \(msb)/\(msb + 32)"

        case .nrpn:
            let param = packet.number ?? 0
            initialType = .nrpnControl
            defaultLabel = "NRPN \(param >> 7):\(param & 0x7F)"

        case .rpn:
            let param = packet.number ?? 0
            initialType = .nrpnControl
            defaultLabel = "RPN \(param >> 7):\(param & 0x7F)"

        case .pitchBend:
            initialType = .pitchOrJogWheel
            defaultLabel = "Pitch / Jog Wheel (Ch \(packet.channel ?? 1))"

        case .channelPressure:
            initialType = .continuousFaderOrKnob
            defaultLabel = "Channel Pressure (Ch \(packet.channel ?? 1))"

        case .programChange:
            initialType = .programSelector
            defaultLabel = "Program Selector (Ch \(packet.channel ?? 1))"

        case .sysEx:
            initialType = .sysExProprietaryControl
            sysExTemplate = packet.rawBytes
            sysExDynIndex = packet.changedByteIndices.first ?? (packet.rawBytes.count >= 4 ? packet.rawBytes.count - 2 : nil)
            let mfg = packet.sysExManufacturer ?? "Vendor"
            if let idx = sysExDynIndex {
                defaultLabel = "\(mfg) Hidden SysEx [Byte \(idx)]"
            } else {
                defaultLabel = "\(mfg) SysEx Button (\(packet.rawBytes.count)B)"
            }

        default:
            initialType = .momentaryButton
            defaultLabel = packet.summary
        }

        let sample = ControlSamplePoint(timestamp: now, value: packet.value, normalized: packet.normalizedValue)
        return DiscoveredControl(
            fingerprint: fingerprint,
            sourceUniqueID: packet.sourceUniqueID,
            portName: packet.portName,
            channel: packet.channel,
            primaryKind: packet.kind == .noteOff ? .noteOn : packet.kind,
            addressNumber: packet.number,
            lsbNumber: lsbNum,
            customLabel: defaultLabel,
            inferredType: initialType,
            lastValue: packet.value,
            normalizedValue: packet.normalizedValue,
            observedMin: packet.value,
            observedMax: packet.value,
            distinctValuesSeen: [packet.value],
            eventCount: 1,
            hasAftertouch: packet.kind == .polyAftertouch,
            firstSeenAt: packet.timestampDate,
            lastSeenAt: packet.timestampDate,
            sysExTemplateBytes: sysExTemplate,
            sysExDynamicByteIndex: sysExDynIndex,
            recentSamples: [sample]
        )
    }

    private func updateExistingControl(_ control: inout DiscoveredControl, with packet: MIDIPacketRecord, now: TimeInterval) {
        var state = telemetryByFingerprint[control.fingerprint] ?? RecentDeltaState()
        let prevValue = control.lastValue

        control.eventCount += 1
        control.lastSeenAt = packet.timestampDate
        control.lastValue = packet.value
        control.normalizedValue = packet.normalizedValue
        control.observedMin = min(control.observedMin, packet.value)
        control.observedMax = max(control.observedMax, packet.value)
        if control.distinctValuesSeen.count < 256 {
            control.distinctValuesSeen.insert(packet.value)
        }
        if packet.kind == .polyAftertouch {
            control.hasAftertouch = true
        }
        if packet.kind == .sysEx {
            control.sysExTemplateBytes = packet.rawBytes
            if let changed = packet.changedByteIndices.first {
                control.sysExDynamicByteIndex = changed
            }
        }

        // Append sparkline sample (cap at 64)
        control.recentSamples.append(ControlSamplePoint(timestamp: now, value: packet.value, normalized: packet.normalizedValue))
        if control.recentSamples.count > 64 {
            control.recentSamples.removeFirst(control.recentSamples.count - 64)
        }

        // Update health metrics
        if (packet.kind == .noteOn || (packet.kind == .controlChange && packet.value > 0 && prevValue == 0)),
           let deltaMicros = packet.deltaMicroseconds,
           deltaMicros > 0 && deltaMicros < 8_000 {
            control.health.contactBounceCount += 1
        }

        state.recentValues.append(packet.value)
        if state.recentValues.count > 16 {
            state.recentValues.removeFirst(state.recentValues.count - 16)
        }

        // Detect ±1 noisy wiper oscillation: a, b, a, b where |a - b| == 1
        if state.recentValues.count >= 4 {
            let tail = Array(state.recentValues.suffix(4))
            if tail[0] == tail[2], tail[1] == tail[3], abs(tail[0] - tail[1]) == 1 {
                control.health.jitterOscillationCount += 1
            }
        }

        let step = abs(packet.value - prevValue)
        if step > control.health.maxJumpStep {
            control.health.maxJumpStep = step
        }

        if packet.value > 0 {
            state.pressTimestamps.append(now)
            if state.pressTimestamps.count > 8 { state.pressTimestamps.removeFirst() }
        } else {
            state.releaseTimestamps.append(now)
            if state.releaseTimestamps.count > 8 { state.releaseTimestamps.removeFirst() }
        }

        // Re-evaluate hardware behavioral classification
        control.inferredType = classifyHardwareType(control: control, state: state)
        if control.inferredType == .programEncoderWheel && control.customLabel.hasPrefix("Program Selector (") {
            control.customLabel = "Program Selector Wheel (Ch \(control.channel ?? 1))"
        }
        telemetryByFingerprint[control.fingerprint] = state
    }

    private func classifyHardwareType(control: DiscoveredControl, state: RecentDeltaState) -> InferredControlHardwareType {
        switch control.primaryKind {
        case .cc14Bit:
            return .highRes14BitFader
        case .nrpn, .rpn:
            return .nrpnControl
        case .pitchBend:
            return .pitchOrJogWheel
        case .sysEx:
            return .sysExProprietaryControl
        case .programChange:
            return control.distinctValuesSeen.count >= 2 ? .programEncoderWheel : .programSelector
        case .noteOn, .noteOff, .polyAftertouch:
            let nonZeroVelocities = control.distinctValuesSeen.filter { $0 > 0 }
            if control.hasAftertouch || nonZeroVelocities.count >= 2 || (nonZeroVelocities.first.map { $0 != 127 && $0 != 1 } ?? false) {
                return .velocityPad
            }
            // Check hold duration for toggle vs momentary
            if let lastPress = state.pressTimestamps.last,
               let lastRelease = state.releaseTimestamps.last,
               lastRelease > lastPress,
               (lastRelease - lastPress) > 1.8,
               control.eventCount >= 4 {
                return .toggleButton
            }
            return .momentaryButton

        case .controlChange:
            let values = control.distinctValuesSeen
            let hasRepeatedIdentical = zip(state.recentValues, state.recentValues.dropFirst()).contains { $0 == $1 }

            // 1. Check Relative Encoder (2's Complement: 1..8 CW, 120..127 CCW)
            if control.eventCount >= 4 && hasRepeatedIdentical && !values.contains(0) {
                let allTwosComp = values.allSatisfy { ($0 >= 1 && $0 <= 12) || ($0 >= 116 && $0 <= 127) }
                if allTwosComp {
                    return .relativeEncoderTwosComplement
                }

                // 2. Check Relative Encoder (Binary Offset around 64: 52..76)
                let allBinOffset = values.allSatisfy { $0 >= 52 && $0 <= 76 }
                let hasNear64 = values.contains(63) || values.contains(65) || values.contains(62) || values.contains(66)
                if allBinOffset && hasNear64 && values.count <= 8 {
                    return .relativeEncoderBinaryOffset
                }

                // 3. Check Relative Encoder (Sign-Magnitude: 1..12 CW, 65..76 CCW)
                let allSignMag = values.allSatisfy { ($0 >= 1 && $0 <= 12) || ($0 >= 65 && $0 <= 76) }
                let hasSignBit = values.contains { $0 >= 65 && $0 <= 76 } && values.contains { $0 >= 1 && $0 <= 12 }
                if allSignMag && hasSignBit {
                    return .relativeEncoderSignMagnitude
                }
            }

            // 4. Binary CC Button (Momentary vs Latching Toggle)
            if values.count <= 2 && values.isSubset(of: [0, 1, 127]) {
                if control.eventCount >= 2 {
                    if let p = state.pressTimestamps.last, let r = state.releaseTimestamps.last, r > p, (r - p) < 0.9 {
                        return .momentaryButton
                    } else if state.pressTimestamps.count >= 2 && state.releaseTimestamps.isEmpty {
                        return .toggleButton
                    } else if let p = state.pressTimestamps.last, let r = state.releaseTimestamps.last, abs(r - p) > 1.5 {
                        return .toggleButton
                    }
                }
                return .momentaryButton
            }

            return .continuousFaderOrKnob

        default:
            return control.inferredType
        }
    }
}
