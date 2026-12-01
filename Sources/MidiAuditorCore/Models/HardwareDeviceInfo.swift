import Foundation

public struct MIDIEndpointDescriptor: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: Int32 { uniqueID }
    public let uniqueID: Int32
    public let endpointRef: UInt32
    public let name: String
    public let displayName: String
    public let manufacturer: String
    public let model: String
    public let driverOwner: String
    public let isSource: Bool
    public let isDestination: Bool
    public let isVirtual: Bool
    public let isOffline: Bool
    public let protocolName: String
    public let maxSysExSpeed: Int32

    public init(
        uniqueID: Int32,
        endpointRef: UInt32,
        name: String,
        displayName: String,
        manufacturer: String = "",
        model: String = "",
        driverOwner: String = "",
        isSource: Bool,
        isDestination: Bool,
        isVirtual: Bool = false,
        isOffline: Bool = false,
        protocolName: String = "MIDI 1.0",
        maxSysExSpeed: Int32 = 3125
    ) {
        self.uniqueID = uniqueID
        self.endpointRef = endpointRef
        self.name = name
        self.displayName = displayName
        self.manufacturer = manufacturer
        self.model = model
        self.driverOwner = driverOwner
        self.isSource = isSource
        self.isDestination = isDestination
        self.isVirtual = isVirtual
        self.isOffline = isOffline
        self.protocolName = protocolName
        self.maxSysExSpeed = maxSysExSpeed
    }
}

public struct USBHardwareDescriptor: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let productName: String
    public let vendorName: String
    public let vendorID: Int
    public let productID: Int
    public let serialNumber: String
    public let locationID: UInt32
    public let usbSpeedDescription: String
    public let busPowerMilliamps: Int
    public let deviceClassDescription: String
    public let hasHIDInterface: Bool
    public let hasAudioMIDIInterface: Bool

    public var vidPidHex: String {
        String(format: "%04X:%04X", vendorID, productID)
    }

    public init(
        id: String,
        productName: String,
        vendorName: String,
        vendorID: Int,
        productID: Int,
        serialNumber: String = "",
        locationID: UInt32 = 0,
        usbSpeedDescription: String = "Full/High Speed",
        busPowerMilliamps: Int = 0,
        deviceClassDescription: String = "Composite USB Device",
        hasHIDInterface: Bool = false,
        hasAudioMIDIInterface: Bool = false
    ) {
        self.id = id
        self.productName = productName
        self.vendorName = vendorName
        self.vendorID = vendorID
        self.productID = productID
        self.serialNumber = serialNumber
        self.locationID = locationID
        self.usbSpeedDescription = usbSpeedDescription
        self.busPowerMilliamps = busPowerMilliamps
        self.deviceClassDescription = deviceClassDescription
        self.hasHIDInterface = hasHIDInterface
        self.hasAudioMIDIInterface = hasAudioMIDIInterface
    }
}

public struct HardwareProbePreset: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let hexPayload: String
    public let category: String

    public init(id: String, title: String, subtitle: String, hexPayload: String, category: String) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.hexPayload = hexPayload
        self.category = category
    }

    public static let builtInProbes: [HardwareProbePreset] = [
        HardwareProbePreset(
            id: "universal_identity",
            title: "Universal Device Identity Inquiry",
            subtitle: "Standard MIDI SysEx ping (broadcast 0x7F). Almost all hardware replies with Manufacturer ID, Family, Model & Firmware.",
            hexPayload: "F0 7E 7F 06 01 F7",
            category: "Standard Discovery"
        ),
        HardwareProbePreset(
            id: "universal_identity_ch1",
            title: "Device Identity Inquiry (Device ID 0x00)",
            subtitle: "Direct SysEx inquiry for hardware that ignores 0x7F broadcast and listens on Device ID 0.",
            hexPayload: "F0 7E 00 06 01 F7",
            category: "Standard Discovery"
        ),
        HardwareProbePreset(
            id: "mcu_host_query",
            title: "Mackie Control Universal (MCU) Query",
            subtitle: "Wakes up DAW/Mackie control surfaces & motorized fader banks to report serial/challenge.",
            hexPayload: "F0 00 00 66 14 00 F7",
            category: "DAW Surface Handshakes"
        ),
        HardwareProbePreset(
            id: "hui_ping",
            title: "HUI Surface Heartbeat Ping",
            subtitle: "Note 0 Velocity 0 ping used by HUI-compatible DAW ports to unlock transport & channel strips.",
            hexPayload: "90 00 00",
            category: "DAW Surface Handshakes"
        ),
        HardwareProbePreset(
            id: "novation_daw_enable",
            title: "Novation Launchpad / Launchkey DAW Mode Ping",
            subtitle: "Note/SysEx style wake-up on Ch 16 Note 12 (0x9F 0x0C 0x7F) used by many InControl / DAW ports.",
            hexPayload: "9F 0C 7F",
            category: "DAW Surface Handshakes"
        ),
        HardwareProbePreset(
            id: "akai_ableton_mode",
            title: "Akai APC Controller Mode Inquiry",
            subtitle: "Standard Akai controller introduction header template (Device 0x47).",
            hexPayload: "F0 47 7F 29 60 00 04 41 01 01 00 F7",
            category: "Vendor Mode Unlocks"
        ),
        HardwareProbePreset(
            id: "reset_all_controllers",
            title: "Reset All Controllers + All Notes Off (Ch 1)",
            subtitle: "Sends CC 121 (Reset Controllers) and CC 123 (All Notes Off) to clear stuck states.",
            hexPayload: "B0 79 00 B0 7B 00",
            category: "Maintenance"
        )
    ]
}
