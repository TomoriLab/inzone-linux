// swift-tools-version: 6.3

import PackageDescription

let package = Package(
    name: "inzone-linux",
    products: [
        .executable(name: "inzone-profile", targets: ["InzoneCLI"]),
        .executable(name: "inzone-tools", targets: ["InzoneTools"]),
        .executable(name: "inzone-service", targets: ["InzoneService"]),
        .library(name: "InzoneCore", targets: ["InzoneCore"]),
    ],
    targets: [
        .target(name: "InzoneCore"),
        .target(name: "CInzoneDBus", linkerSettings: [.linkedLibrary("systemd")]),
        .target(name: "InzoneServiceCore", dependencies: ["InzoneCore"]),
        .executableTarget(name: "InzoneService", dependencies: ["InzoneCore", "InzoneServiceCore", "CInzoneDBus"]),
        .testTarget(name: "InzoneServiceTests", dependencies: ["InzoneServiceCore", "InzoneCore", "CInzoneDBus"], resources: [.copy("Fixtures")]),
        .target(name: "InzoneToolsCore", dependencies: ["InzoneCore"]),
        .target(name: "InzoneDiagnostics", dependencies: ["InzoneCore", "CLADSPA"]),
        .executableTarget(name: "InzoneTools", dependencies: ["InzoneCore", "InzoneToolsCore", "InzoneDiagnostics"]),
        .executableTarget(name: "InzoneCLI", dependencies: ["InzoneCore"]),
        .systemLibrary(name: "CLADSPA"),
        .testTarget(name: "InzoneCoreTests", dependencies: ["InzoneCore", "CLADSPA"], resources: [.copy("Fixtures")]),
        .testTarget(name: "InzoneToolsTests", dependencies: ["InzoneCore", "InzoneToolsCore"]),
        .testTarget(name: "InzoneDiagnosticsTests", dependencies: ["InzoneCore", "InzoneDiagnostics"]),
    ],
    swiftLanguageModes: [.v6]
)
