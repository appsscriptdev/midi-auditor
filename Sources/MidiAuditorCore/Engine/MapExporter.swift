import Foundation

public struct ControllerProfileBundle: Codable, Sendable {
    public var profileName: String
    public var createdAt: Date
    public var deviceNotes: String
    public var controls: [DiscoveredControl]
    public var translationRules: [TranslationRule]

    public init(
        profileName: String,
        createdAt: Date = Date(),
        deviceNotes: String = "",
        controls: [DiscoveredControl],
        translationRules: [TranslationRule]
    ) {
        self.profileName = profileName
        self.createdAt = createdAt
        self.deviceNotes = deviceNotes
        self.controls = controls
        self.translationRules = translationRules
    }
}

public enum MapExporter {
    public static func encodeJSONProfile(_ bundle: ControllerProfileBundle) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(bundle)
    }

    public static func decodeJSONProfile(_ data: Data) throws -> ControllerProfileBundle {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ControllerProfileBundle.self, from: data)
    }

    public static func generateMarkdownReport(
        controllerName: String,
        controls: [DiscoveredControl],
        rules: [TranslationRule],
        identities: [SysExIdentityReply] = []
    ) -> String {
        var lines: [String] = []
        let formatter = ISO8601DateFormatter()
        lines.append("# MIDI Hardware Audit & Function Map: \(controllerName)")
        lines.append("")
        lines.append("- **Generated**: \(formatter.string(from: Date()))")
        lines.append("- **Discovered Physical Controls**: \(controls.count)")
        let uncommonCount = controls.filter { $0.effectiveType.isUncommonOrHidden }.count
        lines.append("- **Uncommon / High-Res / Hidden SysEx Controls**: \(uncommonCount)")
        lines.append("- **Active Virtual Translation Rules**: \(rules.filter(\.isEnabled).count)")
        lines.append("")

        if !identities.isEmpty {
            lines.append("## Hardware SysEx Identity")
            lines.append("")
            for id in identities {
                lines.append("- **Manufacturer**: \(id.manufacturerName)")
                lines.append(String(format: "- **Family / Model**: `0x%04X` / `0x%04X`", id.familyCode, id.modelNumber))
                lines.append("- **Firmware**: `\(id.firmwareString)`")
            }
            lines.append("")
        }

        lines.append("## Complete Control Map")
        lines.append("")
        lines.append("| Label | Inferred Hardware Type | Port | Channel | MIDI Address / Pattern | Observed Range | LED / Feedback States | Health |")
        lines.append("| :--- | :--- | :--- | :---: | :--- | :---: | :--- | :--- |")

        for c in controls {
            let chStr = c.channel.map(String.init) ?? "SysEx"
            let addr: String
            if c.primaryKind == .sysEx {
                let pattern = c.sysExTemplateBytes.enumerated().map { idx, b in
                    idx == c.sysExDynamicByteIndex ? "XX" : String(format: "%02X", b)
                }.joined(separator: " ")
                addr = "`\(pattern)`"
            } else {
                addr = "`\(c.addressBadge)`"
            }
            let leds = c.ledBookmarks.isEmpty
                ? "—"
                : c.ledBookmarks.map { "\($0.label) (Ch\($0.channel) Val \($0.value))" }.joined(separator: "; ")

            lines.append("| **\(escapeMD(c.customLabel))** | \(c.effectiveType.rawValue) | \(escapeMD(c.portName)) | \(chStr) | \(addr) | `\(c.observedMin)…\(c.observedMax)` | \(escapeMD(leds)) | \(escapeMD(c.healthStatusText)) |")
        }

        if !rules.isEmpty {
            lines.append("")
            lines.append("## Virtual MIDI Remapping Rules (`MIDI Auditor Virtual Out`)")
            lines.append("")
            lines.append("| Rule Name | Trigger | Mode | Output | Enabled |")
            lines.append("| :--- | :--- | :--- | :--- | :---: |")
            for r in rules {
                let trig = r.triggerKind == .sysExPattern
                    ? "`\(r.sysExPattern)`"
                    : "\(r.triggerKind.rawValue) #\(r.triggerNumber) (Ch \(r.sourceChannel.map(String.init) ?? "Any"))"
                let out = "Ch \(r.outputChannel) \(r.outputKind.rawValue) #\(r.outputNumber) (`\(r.outputMin)…\(r.outputMax)`)"
                lines.append("| **\(escapeMD(r.name))** | \(trig) | \(r.transformMode.rawValue) | \(out) | \(r.isEnabled ? "Yes" : "No") |")
            }
        }

        lines.append("")
        return lines.joined(separator: "\n")
    }

    public static func generateCSV(controls: [DiscoveredControl]) -> String {
        var rows: [String] = [
            "Label,Category,HardwareType,Port,Channel,MessageKind,AddressNumber,ObservedMin,ObservedMax,EventCount,SysExPattern,LEDBookmarks,HealthStatus,Notes"
        ]
        for c in controls {
            let pattern = c.sysExTemplateBytes.enumerated().map { idx, b in
                idx == c.sysExDynamicByteIndex ? "XX" : String(format: "%02X", b)
            }.joined(separator: " ")
            let leds = c.ledBookmarks.map { "\($0.label):Ch\($0.channel)=\($0.value)" }.joined(separator: " | ")
            let cols: [String] = [
                csvField(c.customLabel),
                csvField(c.effectiveType.categoryName),
                csvField(c.effectiveType.rawValue),
                csvField(c.portName),
                c.channel.map(String.init) ?? "",
                csvField(c.primaryKind.rawValue),
                c.addressNumber.map(String.init) ?? "",
                String(c.observedMin),
                String(c.observedMax),
                String(c.eventCount),
                csvField(pattern),
                csvField(leds),
                csvField(c.healthStatusText),
                csvField(c.notes)
            ]
            rows.append(cols.joined(separator: ","))
        }
        return rows.joined(separator: "\n")
    }

    private static func escapeMD(_ text: String) -> String {
        text.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ")
    }

    private static func csvField(_ text: String) -> String {
        let escaped = text.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }
}
