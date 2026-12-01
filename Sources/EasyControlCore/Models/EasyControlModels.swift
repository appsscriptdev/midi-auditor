import Foundation

// MARK: - Enumerations & Protocol Constants

public enum EasyControlConstants {
    public static let sceneCount = 4
    public static let sceneByteLength = 222          // 0xDE bytes per scene
    public static let totalScenesByteLength = 888    // 4 * 222 bytes
    public static let readBlockCount = 4
    public static let readBlockByteLength = 253      // 0xFD bytes per block
    public static let totalReadStreamLength = 1012   // 4 * 253 bytes
    public static let writePageByteLength = 512      // 0x200 bytes per EEPROM page
    public static let easyControlModelID: UInt8 = 0x32

    /// Known USB Vendor/Product ID pairs from CONTROL-project.plist
    public static let knownUSBIdentifiers: [(vid: Int, pid: Int)] = [
        (vid: 0x0218, pid: 0x0402), // (536, 1026) WORLDE EasyControl.9
        (vid: 0x1C75, pid: 0x0204), // (7285, 516) Arturia/WORLDE shared VID
        (vid: 0x0218, pid: 0x0204)  // (536, 516)  WORLDE alternate PID
    ]
}

public enum ButtonAssignType: UInt8, CaseIterable, Codable, Identifiable, Sendable {
    case noAssign = 0
    case controlChange = 1
    case note = 2

    public var id: UInt8 { rawValue }

    public var title: String {
        switch self {
        case .noAssign: return "No Assign"
        case .controlChange: return "Control Change (CC)"
        case .note: return "MIDI Note"
        }
    }

    public var shortBadge: String {
        switch self {
        case .noAssign: return "OFF"
        case .controlChange: return "CC"
        case .note: return "NOTE"
        }
    }
}

public enum ButtonBehavior: UInt8, CaseIterable, Codable, Identifiable, Sendable {
    case momentary = 0
    case toggle = 1

    public var id: UInt8 { rawValue }

    public var title: String {
        switch self {
        case .momentary: return "Momentary"
        case .toggle: return "Toggle"
        }
    }

    public var shortBadge: String {
        switch self {
        case .momentary: return "MOM"
        case .toggle: return "TOG"
        }
    }
}

public enum TransportAssignType: UInt8, CaseIterable, Codable, Identifiable, Sendable {
    case noAssign = 0
    case controlChange = 1
    case mmc = 2

    public var id: UInt8 { rawValue }

    public var title: String {
        switch self {
        case .noAssign: return "No Assign"
        case .controlChange: return "Control Change (CC)"
        case .mmc: return "MIDI Machine Control (MMC)"
        }
    }

    public var shortBadge: String {
        switch self {
        case .noAssign: return "OFF"
        case .controlChange: return "CC"
        case .mmc: return "MMC"
        }
    }
}

public enum MMCCommandType: UInt8, CaseIterable, Codable, Identifiable, Sendable {
    case stop = 0
    case play = 1
    case deferredPlay = 2
    case fastForward = 3
    case rewind = 4
    case recordStrobe = 5
    case recordExit = 6
    case recordPause = 7
    case pause = 8
    case eject = 9
    case chase = 10
    case commandErrorReset = 11
    case mmcReset = 12

    public var id: UInt8 { rawValue }

    public var title: String {
        switch self {
        case .stop: return "Stop"
        case .play: return "Play"
        case .deferredPlay: return "Deferred Play"
        case .fastForward: return "Fast Forward"
        case .rewind: return "Rewind"
        case .recordStrobe: return "Record Strobe"
        case .recordExit: return "Record Exit"
        case .recordPause: return "Record Pause"
        case .pause: return "Pause"
        case .eject: return "Eject"
        case .chase: return "Chase"
        case .commandErrorReset: return "Command Error Reset"
        case .mmcReset: return "MMC Reset"
        }
    }

    /// Standard MIDI MMC Sub-ID #2 byte sent inside F0 7F <devID> 06 <subID> F7
    public var wireSubID: UInt8 {
        rawValue + 1
    }
}

public enum TransportButtonKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case rew = "REW"
    case play = "PLAY"
    case ff = "FF"
    case loop = "LOOP"
    case stop = "STOP"
    case rec = "REC"

    public var id: String { rawValue }

    /// Order stored in the 222-byte EEPROM scene structure (0xC0..0xDD)
    public static let eepromOrder: [TransportButtonKind] = [.rew, .play, .ff, .loop, .stop, .rec]

    /// Physical left-to-right order on the WORLDE EasyControl.9 front panel
    public static let hardwareSurfaceOrder: [TransportButtonKind] = [.loop, .rew, .ff, .stop, .play, .rec]

    public var symbolName: String {
        switch self {
        case .loop: return "repeat"
        case .rew: return "backward.end.fill"
        case .ff: return "forward.end.fill"
        case .stop: return "stop.fill"
        case .play: return "play.fill"
        case .rec: return "record.circle.fill"
        }
    }

    public var displayTitle: String {
        switch self {
        case .loop: return "Transport LOOP"
        case .rew: return "Transport REW"
        case .ff: return "Transport FF"
        case .stop: return "Transport STOP"
        case .play: return "Transport PLAY"
        case .rec: return "Transport REC"
        }
    }

    public var factoryDefault: TransportButtonConfig {
        switch self {
        case .rew:
            return TransportButtonConfig(assignType: .controlChange, ccNumber: 47, behavior: .momentary, mmcDeviceID: 127, mmcCommand: .rewind)
        case .play:
            return TransportButtonConfig(assignType: .controlChange, ccNumber: 45, behavior: .momentary, mmcDeviceID: 127, mmcCommand: .play)
        case .ff:
            return TransportButtonConfig(assignType: .controlChange, ccNumber: 48, behavior: .momentary, mmcDeviceID: 127, mmcCommand: .fastForward)
        case .loop:
            return TransportButtonConfig(assignType: .controlChange, ccNumber: 49, behavior: .momentary, mmcDeviceID: 127, mmcCommand: .deferredPlay)
        case .stop:
            return TransportButtonConfig(assignType: .controlChange, ccNumber: 46, behavior: .momentary, mmcDeviceID: 127, mmcCommand: .stop)
        case .rec:
            return TransportButtonConfig(assignType: .controlChange, ccNumber: 44, behavior: .momentary, mmcDeviceID: 127, mmcCommand: .recordStrobe)
        }
    }
}

public enum DisplayOverlayMode: String, CaseIterable, Identifiable, Sendable {
    case ccOrNote = "CC / Note #"
    case midiChannel = "MIDI Channel"
    case rangeOrValues = "Min–Max / Off–On"
    case behaviorOrMode = "Behavior / Mode"

    public var id: String { rawValue }
}

// MARK: - Selection Identifier for Interactive Hardware Surface

public enum SurfaceControlSelection: Hashable, Codable, Sendable {
    case sceneCommon
    case modButton(Int)              // 0 or 1 (Mod Button 1..2)
    case groupChannel(Int)           // 0..<9 (Strip 1..9 Group MIDI Channel)
    case knob(Int)                   // 0..<9 (Knob 1..9)
    case slider(Int)                 // 0..<9 (Slider 1..9)
    case channelButton(Int)          // 0..<9 (Button 1..9)
    case transportCommon
    case transportButton(TransportButtonKind)

    public var title: String {
        switch self {
        case .sceneCommon: return "Scene Global Settings"
        case .modButton(let idx): return "Mod Button \(idx + 1)"
        case .groupChannel(let idx): return "Strip \(idx + 1) MIDI Channel"
        case .knob(let idx): return "Knob \(idx + 1)"
        case .slider(let idx): return "Slider \(idx + 1)"
        case .channelButton(let idx): return "Button \(idx + 1)"
        case .transportCommon: return "Transport MIDI Channel"
        case .transportButton(let kind): return kind.displayTitle
        }
    }
}

// MARK: - Parameter Structs

public struct ContinuousControlConfig: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var ccNumber: UInt8
    public var minValue: UInt8   // LowerOrLeftValue
    public var maxValue: UInt8   // UpperOrRightValue

    public init(isEnabled: Bool = true, ccNumber: UInt8, minValue: UInt8 = 0, maxValue: UInt8 = 127) {
        self.isEnabled = isEnabled
        self.ccNumber = min(127, ccNumber)
        self.minValue = min(127, minValue)
        self.maxValue = min(127, maxValue)
    }
}

public struct ModButtonConfig: Codable, Equatable, Sendable {
    public var assignType: ButtonAssignType
    public var behavior: ButtonBehavior
    public var ccOrNoteNumber: UInt8
    public var onValue: UInt8
    public var offValue: UInt8

    public init(
        assignType: ButtonAssignType = .controlChange,
        behavior: ButtonBehavior = .momentary,
        ccOrNoteNumber: UInt8 = 1,
        onValue: UInt8 = 127,
        offValue: UInt8 = 0
    ) {
        self.assignType = assignType
        self.behavior = behavior
        self.ccOrNoteNumber = min(127, ccOrNoteNumber)
        self.onValue = min(127, onValue)
        self.offValue = min(127, offValue)
    }
}

public struct ChannelButtonConfig: Codable, Equatable, Sendable {
    public var assignType: ButtonAssignType
    public var ccOrNoteNumber: UInt8
    public var behavior: ButtonBehavior
    public var onValue: UInt8
    public var offValue: UInt8
    public var upperValue: UInt8
    public var lowerValue: UInt8

    public init(
        assignType: ButtonAssignType = .controlChange,
        ccOrNoteNumber: UInt8 = 23,
        behavior: ButtonBehavior = .momentary,
        onValue: UInt8 = 127,
        offValue: UInt8 = 0,
        upperValue: UInt8 = 0,
        lowerValue: UInt8 = 0
    ) {
        self.assignType = assignType
        self.ccOrNoteNumber = min(127, ccOrNoteNumber)
        self.behavior = behavior
        self.onValue = min(127, onValue)
        self.offValue = min(127, offValue)
        self.upperValue = min(127, upperValue)
        self.lowerValue = min(127, lowerValue)
    }
}

public struct ChannelStripConfig: Codable, Equatable, Identifiable, Sendable {
    public var index: Int // 0..<9
    /// 0..15 = MIDI Ch 1..16, 16 = Follow Scene Global Channel
    public var groupMIDIChannel: UInt8
    public var knob: ContinuousControlConfig
    public var slider: ContinuousControlConfig
    public var button: ChannelButtonConfig

    public var id: Int { index }

    public init(
        index: Int,
        groupMIDIChannel: UInt8 = 16,
        knob: ContinuousControlConfig,
        slider: ContinuousControlConfig,
        button: ChannelButtonConfig
    ) {
        self.index = index
        self.groupMIDIChannel = min(16, groupMIDIChannel)
        self.knob = knob
        self.slider = slider
        self.button = button
    }
}

public struct TransportButtonConfig: Codable, Equatable, Sendable {
    public var assignType: TransportAssignType
    public var ccNumber: UInt8
    public var behavior: ButtonBehavior
    public var mmcDeviceID: UInt8
    public var mmcCommand: MMCCommandType

    public init(
        assignType: TransportAssignType = .controlChange,
        ccNumber: UInt8 = 45,
        behavior: ButtonBehavior = .momentary,
        mmcDeviceID: UInt8 = 127,
        mmcCommand: MMCCommandType = .play
    ) {
        self.assignType = assignType
        self.ccNumber = min(127, ccNumber)
        self.behavior = behavior
        self.mmcDeviceID = min(127, mmcDeviceID)
        self.mmcCommand = mmcCommand
    }
}

/// Preserves unused/reserved firmware struct slots (offsets 0x17..0x29, 0x33, 0x61, 0x6B, 0x75, 0x7F)
/// so round-tripping an EEPROM image from hardware is lossless, while new presets initialize cleanly.
public struct EasyControlReservedSlots: Codable, Equatable, Sendable {
    public var extraButtonsBytes: [UInt8]   // 15 bytes at 0x17..0x25
    public var extraSliderBytes: [UInt8]    // 4 bytes at 0x26..0x29
    public var extraGroupChannel: UInt8     // 1 byte at 0x33
    public var slider10Enable: UInt8        // 1 byte at 0x61
    public var slider10CC: UInt8            // 1 byte at 0x6B
    public var slider10Upper: UInt8         // 1 byte at 0x75
    public var slider10Lower: UInt8         // 1 byte at 0x7F

    public init(
        extraButtonsBytes: [UInt8] = [
            1, 0, 1, 127, 0,
            1, 0, 1, 127, 0,
            1, 0, 1, 127, 0
        ],
        extraSliderBytes: [UInt8] = [0, 0, 0, 0],
        extraGroupChannel: UInt8 = 0,
        slider10Enable: UInt8 = 0,
        slider10CC: UInt8 = 0,
        slider10Upper: UInt8 = 0,
        slider10Lower: UInt8 = 0
    ) {
        self.extraButtonsBytes = Array(extraButtonsBytes.prefix(15)) + Array(repeating: 0, count: max(0, 15 - extraButtonsBytes.count))
        self.extraSliderBytes = Array(extraSliderBytes.prefix(4)) + Array(repeating: 0, count: max(0, 4 - extraSliderBytes.count))
        self.extraGroupChannel = extraGroupChannel
        self.slider10Enable = slider10Enable
        self.slider10CC = slider10CC
        self.slider10Upper = slider10Upper
        self.slider10Lower = slider10Lower
    }
}

// MARK: - Scene & Full 4-Bank Controller Document

public struct EasyControlScene: Codable, Equatable, Identifiable, Sendable {
    public var sceneNumber: Int // 1..4
    public var sceneName: String
    /// 0..15 = MIDI Channel 1..16
    public var globalMIDIChannel: UInt8
    public var modButtons: [ModButtonConfig] // 2 items
    public var strips: [ChannelStripConfig]  // 9 items
    /// 0..15 = MIDI Ch 1..16, 16 = Follow Scene Global Channel
    public var transportMIDIChannel: UInt8
    public var transportButtons: [TransportButtonKind: TransportButtonConfig]
    public var reserved: EasyControlReservedSlots

    public var id: Int { sceneNumber }

    public init(
        sceneNumber: Int,
        sceneName: String,
        globalMIDIChannel: UInt8 = 0,
        modButtons: [ModButtonConfig],
        strips: [ChannelStripConfig],
        transportMIDIChannel: UInt8 = 16,
        transportButtons: [TransportButtonKind: TransportButtonConfig],
        reserved: EasyControlReservedSlots = EasyControlReservedSlots()
    ) {
        self.sceneNumber = sceneNumber
        self.sceneName = String(sceneName.prefix(12))
        self.globalMIDIChannel = min(15, globalMIDIChannel)
        self.modButtons = modButtons
        self.strips = strips
        self.transportMIDIChannel = min(16, transportMIDIChannel)
        self.transportButtons = transportButtons
        self.reserved = reserved
    }

    public func transportConfig(for kind: TransportButtonKind) -> TransportButtonConfig {
        transportButtons[kind] ?? kind.factoryDefault
    }

    public mutating func setTransportConfig(_ config: TransportButtonConfig, for kind: TransportButtonKind) {
        transportButtons[kind] = config
    }

    /// Resolves effective 1-based MIDI channel (1..16) for a strip or transport channel setting (0..15 or 16=Global).
    public func effectiveMIDIChannelOneBased(for channelSetting: UInt8) -> Int {
        if channelSetting >= 16 {
            return Int(min(15, globalMIDIChannel)) + 1
        }
        return Int(channelSetting) + 1
    }

    /// Exact factory default matching CONTROL-default.plist from the original WORLDE EasyControl.9 editor.
    public static func factoryDefault(sceneNumber: Int) -> EasyControlScene {
        let clampedNum = max(1, min(4, sceneNumber))
        let mod1 = ModButtonConfig(assignType: .controlChange, behavior: .momentary, ccOrNoteNumber: 1, onValue: 127, offValue: 0)
        let mod2 = ModButtonConfig(assignType: .controlChange, behavior: .momentary, ccOrNoteNumber: 2, onValue: 127, offValue: 0)

        let strips: [ChannelStripConfig] = (0..<9).map { i in
            ChannelStripConfig(
                index: i,
                groupMIDIChannel: 16, // Global
                knob: ContinuousControlConfig(isEnabled: true, ccNumber: UInt8(14 + i), minValue: 0, maxValue: 127),
                slider: ContinuousControlConfig(isEnabled: true, ccNumber: UInt8(3 + i), minValue: 0, maxValue: 127),
                button: ChannelButtonConfig(
                    assignType: .controlChange,
                    ccOrNoteNumber: UInt8(23 + i),
                    behavior: .momentary,
                    onValue: 127,
                    offValue: 0,
                    upperValue: 0,
                    lowerValue: 0
                )
            )
        }

        var transport: [TransportButtonKind: TransportButtonConfig] = [:]
        for kind in TransportButtonKind.allCases {
            transport[kind] = kind.factoryDefault
        }

        return EasyControlScene(
            sceneNumber: clampedNum,
            sceneName: "SCENE \(clampedNum)",
            globalMIDIChannel: 0,
            modButtons: [mod1, mod2],
            strips: strips,
            transportMIDIChannel: 16,
            transportButtons: transport
        )
    }
}

public struct EasyControlPresetDocument: Codable, Equatable, Sendable {
    public var formatVersion: Int
    public var controllerModel: String
    public var exportedAtISO8601: String
    public var firmwareVersion: String?
    public var notes: String
    public var scenes: [EasyControlScene]

    public init(
        formatVersion: Int = 1,
        controllerModel: String = "WORLDE EasyControl.9",
        exportedAtISO8601: String = ISO8601DateFormatter().string(from: Date()),
        firmwareVersion: String? = nil,
        notes: String = "",
        scenes: [EasyControlScene] = EasyControlPresetDocument.factoryScenes()
    ) {
        self.formatVersion = formatVersion
        self.controllerModel = controllerModel
        self.exportedAtISO8601 = exportedAtISO8601
        self.firmwareVersion = firmwareVersion
        self.notes = notes
        self.scenes = scenes
    }

    public static func factoryScenes() -> [EasyControlScene] {
        (1...EasyControlConstants.sceneCount).map { EasyControlScene.factoryDefault(sceneNumber: $0) }
    }
}

// MARK: - Formatting & Legacy Plist Helpers

public enum MIDINoteFormatter {
    private static let pitchNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    /// Formats MIDI note 0..127 using WORLDE's C-1 = 0 convention (matching CONTROL-basic.plist).
    public static func label(for note: UInt8) -> String {
        let n = Int(min(127, note))
        let pitch = pitchNames[n % 12]
        let octave = (n / 12) - 1
        return "\(pitch)\(octave) (\(n))"
    }

    public static func shortLabel(for note: UInt8) -> String {
        let n = Int(min(127, note))
        let pitch = pitchNames[n % 12]
        let octave = (n / 12) - 1
        return "\(pitch)\(octave)"
    }

    public static func channelLabel(for rawChannel: UInt8, allowGlobal: Bool) -> String {
        if allowGlobal && rawChannel >= 16 {
            return "Global"
        }
        return "Ch \(Int(min(15, rawChannel)) + 1)"
    }
}

public enum LegacyPlistSceneImporter {
    /// Imports a single scene from a legacy 2020 EASY CONTROL EDIT plist dictionary (like CONTROL-default.plist).
    public static func parseLegacyScenePlist(data: Data, sceneNumber: Int = 1) throws -> EasyControlScene {
        guard let root = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let buttonArray = root["ButtonArray"] as? [[String: Any]],
              buttonArray.count >= 45 else {
            throw NSError(domain: "EasyControlCore", code: 1001, userInfo: [
                NSLocalizedDescriptionKey: "Invalid legacy EasyControl plist structure (expected ButtonArray[45+])."
            ])
        }

        func intVal(_ dict: [String: Any], _ key: String, fallback: Int = 0) -> Int {
            if let s = dict[key] as? String, let v = Int(s) { return v }
            if let n = dict[key] as? NSNumber { return n.intValue }
            return fallback
        }

        func clampedByte(_ v: Int, fallback: UInt8 = 0) -> UInt8 {
            guard v >= 0 else { return fallback }
            return UInt8(min(127, v))
        }

        let commonDict = root["CommonValue"] as? [String: Any] ?? [:]
        let globalCh = UInt8(max(0, min(15, intVal(commonDict, "globalMIDICh", fallback: 0))))

        let modButtons: [ModButtonConfig] = (0..<2).map { idx in
            let d = buttonArray[idx]
            return ModButtonConfig(
                assignType: ButtonAssignType(rawValue: clampedByte(intVal(d, "AssignType", fallback: 1))) ?? .controlChange,
                behavior: ButtonBehavior(rawValue: clampedByte(intVal(d, "PadBehavior", fallback: 0))) ?? .momentary,
                ccOrNoteNumber: clampedByte(intVal(d, "CCOrNoteNumber", fallback: idx + 1)),
                onValue: clampedByte(intVal(d, "OnValue", fallback: 127)),
                offValue: clampedByte(intVal(d, "OffValue", fallback: 0))
            )
        }

        let strips: [ChannelStripConfig] = (0..<9).map { i in
            let grpDict = buttonArray[2 + i]
            let knobDict = buttonArray[11 + i]
            let sliderDict = buttonArray[20 + i]
            let btnDict = buttonArray[29 + i]

            let grpCh = UInt8(max(0, min(16, intVal(grpDict, "MIDIChannel", fallback: 16))))
            let knob = ContinuousControlConfig(
                isEnabled: intVal(knobDict, "Enable", fallback: 1) != 0,
                ccNumber: clampedByte(intVal(knobDict, "CCOrNoteNumber", fallback: 14 + i)),
                minValue: clampedByte(intVal(knobDict, "LowerOrLeftValue", fallback: 0)),
                maxValue: clampedByte(intVal(knobDict, "UpperOrRightValue", fallback: 127))
            )
            let slider = ContinuousControlConfig(
                isEnabled: intVal(sliderDict, "Enable", fallback: 1) != 0,
                ccNumber: clampedByte(intVal(sliderDict, "CCOrNoteNumber", fallback: 3 + i)),
                minValue: clampedByte(intVal(sliderDict, "LowerOrLeftValue", fallback: 0)),
                maxValue: clampedByte(intVal(sliderDict, "UpperOrRightValue", fallback: 127))
            )
            let button = ChannelButtonConfig(
                assignType: ButtonAssignType(rawValue: clampedByte(intVal(btnDict, "AssignType", fallback: 1))) ?? .controlChange,
                ccOrNoteNumber: clampedByte(intVal(btnDict, "CCOrNoteNumber", fallback: 23 + i)),
                behavior: ButtonBehavior(rawValue: clampedByte(intVal(btnDict, "PadBehavior", fallback: 0))) ?? .momentary,
                onValue: clampedByte(intVal(btnDict, "OnValue", fallback: 127)),
                offValue: clampedByte(intVal(btnDict, "OffValue", fallback: 0)),
                upperValue: clampedByte(intVal(btnDict, "UpperOrRightValue", fallback: 0)),
                lowerValue: clampedByte(intVal(btnDict, "LowerOrLeftValue", fallback: 0))
            )
            return ChannelStripConfig(index: i, groupMIDIChannel: grpCh, knob: knob, slider: slider, button: button)
        }

        let transCommonDict = buttonArray[38]
        let transCh = UInt8(max(0, min(16, intVal(transCommonDict, "MIDIChannel", fallback: 16))))

        var transportButtons: [TransportButtonKind: TransportButtonConfig] = [:]
        for (offset, kind) in TransportButtonKind.eepromOrder.enumerated() {
            let td = buttonArray[39 + offset]
            transportButtons[kind] = TransportButtonConfig(
                assignType: TransportAssignType(rawValue: clampedByte(intVal(td, "AssignType", fallback: 1))) ?? .controlChange,
                ccNumber: clampedByte(intVal(td, "CCOrNoteNumber", fallback: Int(kind.factoryDefault.ccNumber))),
                behavior: ButtonBehavior(rawValue: clampedByte(intVal(td, "PadBehavior", fallback: 0))) ?? .momentary,
                mmcDeviceID: clampedByte(intVal(td, "MCCDeviceID", fallback: 127)),
                mmcCommand: MMCCommandType(rawValue: clampedByte(intVal(td, "MCCCommand", fallback: Int(kind.factoryDefault.mmcCommand.rawValue)))) ?? kind.factoryDefault.mmcCommand
            )
        }

        return EasyControlScene(
            sceneNumber: sceneNumber,
            sceneName: "SCENE \(sceneNumber)",
            globalMIDIChannel: globalCh,
            modButtons: modButtons,
            strips: strips,
            transportMIDIChannel: transCh,
            transportButtons: transportButtons
        )
    }
}
