// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MidiAuditor",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "MidiAuditorCore",
            targets: ["MidiAuditorCore"]
        ),
        .executable(
            name: "MidiAuditor",
            targets: ["MidiAuditorApp"]
        )
    ],
    targets: [
        .target(
            name: "MidiAuditorCore",
            linkerSettings: [
                .linkedFramework("CoreMIDI"),
                .linkedFramework("IOKit"),
                .linkedFramework("Foundation")
            ]
        ),
        .executableTarget(
            name: "MidiAuditorApp",
            dependencies: ["MidiAuditorCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreMIDI"),
                .linkedFramework("IOKit")
            ]
        ),
        .testTarget(
            name: "MidiAuditorTests",
            dependencies: ["MidiAuditorCore"]
        )
    ]
)
