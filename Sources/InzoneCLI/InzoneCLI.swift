import InzoneCommands

// SwiftPM's native and Swift Build drivers select different ELF entry point names.
@c(InzoneCLI_main)
public func nativeMain(_ argc: Int32, _ argv: Arguments, _ environment: Arguments) -> Int32 {
    runLegacyCommand(argc, argv, environment: environment)
}

@c(main)
public func swiftBuildMain(_ argc: Int32, _ argv: Arguments, _ environment: Arguments) -> Int32 {
    runLegacyCommand(argc, argv, environment: environment)
}
