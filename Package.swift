// swift-tools-version: 6.3

import Foundation
import PackageDescription

// Swift Build 6.4 appends -static-stdlib after per-target flags. The embedded
// Swift module lives in lib/swift, even when the host links swift_static.
private let environment = Context.environment
private let embeddedSearchPath: [String] = {
    let compiler = environment["SWIFT_EXEC"] ?? environment["SWIFTC"] ?? "swiftc"
    let candidates = compiler.contains("/") ? [compiler] :
        (environment["PATH"] ?? "").split(separator: ":").map { String($0) + "/" + compiler }
    // Stop at the selected executable. A later PATH entry can be a different
    // Swift release whose serialized Embedded modules are incompatible.
    guard let selected = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return [] }
    let compilerRoot = URL(fileURLWithPath: selected).resolvingSymlinksInPath()
        .deletingLastPathComponent().deletingLastPathComponent()
    let resources = environment["INZONE_SWIFT_RESOURCES"].flatMap {
        $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil
    } ?? compilerRoot.appendingPathComponent("lib/swift")
    let directory = resources.appendingPathComponent("embedded")
    guard FileManager.default.fileExists(atPath: directory.appendingPathComponent("Swift.swiftmodule").path) else {
        return []
    }
    return ["-I", directory.path]
}()

private let commandSettings: [SwiftSetting] = [
    .enableExperimentalFeature("Embedded"),
    .unsafeFlags(["-parse-as-library", "-whole-module-optimization", "-O", "-no-static-stdlib",
                  "-Xfrontend", "-function-sections"] + embeddedSearchPath),
]
private let commandLink: [LinkerSetting] = [
    .linkedLibrary("systemd"),
    .unsafeFlags(["-enable-experimental-feature", "Embedded", "-no-static-stdlib", "-Xlinker", "--gc-sections"]),
]

let package = Package(
    name: "inzone-linux",
    products: [
        .executable(name: "inzonectl", targets: ["InzoneCtl"]),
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
        .systemLibrary(name: "CCommandSystem"),
        .target(name: "InzoneCommands", dependencies: ["CInzoneDBus", "CCommandSystem", "InzoneBus"],
                swiftSettings: commandSettings),
        .executableTarget(name: "InzoneCtl", dependencies: ["InzoneCommands"],
                          swiftSettings: commandSettings, linkerSettings: commandLink),
        .target(name: "InzoneServiceCore", dependencies: ["InzoneCore"]),
        .executableTarget(name: "InzoneService", dependencies: ["InzoneCore", "InzoneServiceCore", "CInzoneDBus", "InzoneBus"]),
        .testTarget(name: "InzoneServiceTests", dependencies: ["InzoneServiceCore", "InzoneCore", "CInzoneDBus", "InzoneBus"], resources: [.copy("Fixtures")]),
        .target(name: "InzoneToolsCore", dependencies: ["InzoneCore"]),
        .target(name: "InzoneDiagnostics", dependencies: ["InzoneCore", "CLADSPA"]),
        .executableTarget(name: "InzoneTools", dependencies: ["InzoneCore", "InzoneToolsCore", "InzoneDiagnostics"]),
        .executableTarget(name: "InzoneCLI", dependencies: ["InzoneCommands"],
                          swiftSettings: commandSettings, linkerSettings: commandLink),
        .systemLibrary(name: "CLADSPA"),
        .testTarget(name: "InzoneCoreTests", dependencies: ["InzoneCore", "CLADSPA"], resources: [.copy("Fixtures")]),
        .testTarget(name: "InzoneToolsTests", dependencies: ["InzoneCore", "InzoneToolsCore"]),
        .testTarget(name: "InzoneDiagnosticsTests", dependencies: ["InzoneCore", "InzoneDiagnostics"]),
    ],
    swiftLanguageModes: [.v6]
)
