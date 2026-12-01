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
        ),
        .library(
            name: "EasyControlCore",
            targets: ["EasyControlCore"]
        ),
        .executable(
            name: "EasyControlEdit",
            targets: ["EasyControlEditApp"]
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
        ),
        .target(
            name: "EasyControlCore",
            linkerSettings: [
                .linkedFramework("CoreMIDI"),
                .linkedFramework("IOKit"),
                .linkedFramework("Foundation")
            ]
        ),
        .executableTarget(
            name: "EasyControlEditApp",
            dependencies: ["EasyControlCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreMIDI"),
                .linkedFramework("IOKit")
            ]
        ),
        .testTarget(
            name: "EasyControlTests",
            dependencies: ["EasyControlCore"]
        )
    ]
)
