// swift-tools-version: 6.3

import Foundation
import PackageDescription

// Swift Build 6.4 appends -static-stdlib after per-target flags. The embedded
// Swift module lives in lib/swift, even when the host links swift_static.
private let environment = Context.environment
private let compilers = [environment["SWIFTC"], environment["SWIFT_EXEC"]].compactMap { $0 } +
    (environment["PATH"] ?? "").split(separator: ":").map { $0 + "/swiftc" }
private let embeddedModules = compilers.filter { $0.hasPrefix("/") }.map {
    URL(fileURLWithPath: $0).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("lib/swift/embedded").path
}.first { FileManager.default.fileExists(atPath: $0 + "/Swift.swiftmodule") }
private let embeddedSearchPath = embeddedModules.map { ["-I", $0] } ?? []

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
        .systemLibrary(name: "CInzoneDBus", path: "Sources/CInzoneDBus/include"),
        .systemLibrary(name: "CSystemd"),
        .target(
            name: "InzoneBus", dependencies: ["CInzoneDBus", "CSystemd"],
            swiftSettings: [
                .enableExperimentalFeature("Embedded"),
                // Keep the embedded runtime from interposing on the service's Swift runtime.
                // The signal handler cannot call dynamic exclusivity checks on Swift 6.3.
                .unsafeFlags(["-whole-module-optimization", "-O", "-no-static-stdlib",
                              "-enforce-exclusivity=unchecked", "-Xllvm", "-link-embedded-runtime=false"] + embeddedSearchPath),
            ],
            linkerSettings: [.linkedLibrary("systemd")]
        ),
        .target(name: "InzoneServiceCore", dependencies: ["InzoneCore"]),
        .executableTarget(name: "InzoneService", dependencies: ["InzoneCore", "InzoneServiceCore", "CInzoneDBus", "InzoneBus"]),
        .testTarget(name: "InzoneServiceTests", dependencies: ["InzoneServiceCore", "InzoneCore", "CInzoneDBus", "InzoneBus"], resources: [.copy("Fixtures")]),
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
