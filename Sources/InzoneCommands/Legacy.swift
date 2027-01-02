import CCommandSystem

private let legacyHelp = """
    Usage: inzone-profile [COMMAND]

    With no arguments, print this help.
    Profiles: fps | music | voice | balanced | surround | restore
    --gui                               Open the Qt desktop interface
    --debug                             Show the service logging instructions
    --status                            Print the active profile
    --list, --help, -h                   Print this help
    --settings                          Print saved DSP settings
    --profiles                          List built-in and custom sound profiles
    --profile-create NAME [BASE]        Create a custom profile
    --profile-clone PROFILE [NAME]      Clone a built-in or custom profile
    --profile-rename PROFILE NAME       Rename a custom profile
    --profile-delete PROFILE            Delete an inactive, unreferenced custom profile
    --set PROFILE KEY JSON_VALUE        Save an option and reapply only if active
    --export FILE.json                  Export DSP settings
    --import FILE.json                  Import and apply DSP settings
    --preset [PROFILE PRESET]           List or apply Sony EQ presets
    --windows-list FILE.json            List Windows SoundProfile entries
    --windows-import PROFILE FILE INDEX Import a Windows entry (1-based index)
    --windows-export PROFILE FILE.json  Export a compatible Windows profile
    --windows-import-collection FILE.json
                                       Append Windows profiles with new identifiers
    --windows-replace-collection FILE.json
                                       Replace the custom collection and preserve identifiers
    --windows-export-collection FILE.json [--force]
                                       Export the complete collection; --force replaces an existing file
    --personalize-import FILE.hki YY2987.ba
                                       Validate and import personalized filters
    --personalize-reset                Reset all profiles to standard HRTF and remove personal filters
    --personalize-cleanup              Retry cleanup of retired personal filter banks
    --personalize-cleanup-status       List retired personal filter banks awaiting cleanup
    --device-status                     Read headset state
    --device-set FIELD VALUE            Set a headset field and verify readback
    --auto-config                       Print process association rules
    --auto-bind APP PROFILE [PRIORITY]   Add or replace a rule
    --auto-remove APP                   Remove a rule
    --auto-enable, --auto-disable       Enable or disable the user service
    --auto-watch                        Run the process association watcher
    --run-filter-chain                  Start the INZONE PipeWire filter service

    DSP keys: drc (0..2), output_alc, mic_agc, hrtf, eq, eq_enable,
              sound_mode, base_eq, playback_frames. Boolean values use JSON true or false.
    Game playback frames at 48 kHz: 32, 64, 128, 256, 512. Use null to inherit the template.
    EQ: ten integer gains from -12 to 12 dB, ordered from 31.5 Hz to 16 kHz.
    """

private func forwardDaemon(_ command: String) throws(CommandFailure) {
    let executable = try sibling("inzone-tools")
    guard let binary = strdup(executable) else { throw .io("Cannot launch inzone-tools") }
    defer { free(binary) }
    guard let argument = strdup(command) else { throw .io("Cannot prepare inzone-tools arguments") }
    defer { free(argument) }
    var arguments: [UnsafeMutablePointer<CChar>?] = [binary, argument, nil]
    _ = execv(binary, &arguments)
    throw .io("Cannot launch inzone-tools")
}

private func translate(_ args: [String]) throws(CommandFailure) -> Request {
    let aliases: [(String, [String])] = [
        ("--status", ["status"]), ("--settings", ["settings", "show"]), ("--profiles", ["profile", "list"]),
        ("--profile-create", ["profile", "create"]), ("--profile-clone", ["profile", "clone"]),
        ("--profile-rename", ["profile", "rename"]), ("--profile-delete", ["profile", "delete"]),
        ("--set", ["profile", "set"]), ("--import", ["settings", "import"]), ("--export", ["settings", "export"]),
        ("--preset", ["preset", args.count == 1 ? "list" : "apply"]),
        ("--windows-list", ["windows", "list"]), ("--windows-import", ["windows", "import"]),
        ("--windows-export", ["windows", "export"]), ("--windows-import-collection", ["windows", "append"]),
        ("--windows-replace-collection", ["windows", "replace"]),
        ("--windows-export-collection", ["windows", "export-collection"]),
        ("--personalize-import", ["personalize", "import"]), ("--personalize-reset", ["personalize", "reset"]),
        ("--personalize-cleanup", ["personalize", "cleanup"]), ("--personalize-cleanup-status", ["personalize", "cleanup-status"]),
        ("--device-status", ["device", "status"]), ("--device-set", ["device", "set"]),
        ("--auto-config", ["automation", "list"]), ("--auto-bind", ["automation", "bind"]),
        ("--auto-remove", ["automation", "remove"]), ("--auto-enable", ["automation", "enable"]),
        ("--auto-disable", ["automation", "disable"]),
    ]
    if let alias = aliases.first(where: { matches(args[0], $0.0) }) {
        return try request(for: alias.1 + args.dropFirst())
    }
    if args[0].withCString({ strcasestr($0, "firmware") != nil }) {
        throw .usage("Firmware update, flashing, and download operations are intentionally not implemented. Use --device-status to read the installed version.")
    }
    guard args.count == 1, !args[0].utf8.starts(with: "-".utf8) else {
        throw .usage("Unknown command or profile. Use --help.")
    }
    return Request("ActivateProfile", args[0])
}

private extension JSONValue {
    // Preserve Foundation's multiline layout, including empty containers.
    // The service already sorts object keys. Keep windows-list compact.
    func legacyJSON(depth: Int = 0) -> String {
        let indent = String(repeating: "  ", count: depth)
        let padding = indent + "  "
        switch self {
        case .object(let fields):
            let members = fields.map { pair in
                padding + quoted(pair.0) + " : " + pair.1.legacyJSON(depth: depth + 1)
            }
            return "{\n" + members.joined(separator: ",\n") + "\n" + indent + "}"
        case .array(let values):
            let members = values.map { padding + $0.legacyJSON(depth: depth + 1) }
            return "[\n" + members.joined(separator: ",\n") + "\n" + indent + "]"
        case .string, .literal: return encoded
        }
    }
}

private func legacyOutput(_ call: Request, response: String) throws(CommandFailure) {
    let document = try call.responseDocument(response)
    let result = document["result"]
    let method = call.method
    let effect = matches(result?["effect"]?.string ?? "", "saved") ? "Saved" : "Applied"
    switch call.view {
    case .state:
        guard let profile = document["active_profile"]?.string else { throw .badResponse }
        if let error = document["profile_error"]?.string, !error.isEmpty {
            throw CommandFailure(1, "profile_unavailable", error)
        }
        try writeOutput(safeText(profile))
    case .profiles:
        guard case .array(let profiles) = document["profiles"] else { throw .badResponse }
        let rows = profiles.map { item in
            JSONValue.object(["built_in", "id", "name", "template"].compactMap { name in
                item[name].map { (name, $0) }
            })
        }
        try writeOutput(JSONValue.array(rows).legacyJSON())
    case .device:
        if let error = document["device_error"]?.string, !error.isEmpty {
            throw CommandFailure(1, "device_unavailable", error)
        }
        guard let device = document["device"] else { throw .badResponse }
        if matches(document["device_stale"]?.encoded ?? "", "true") {
            writeLine("Headset is busy. Showing the last confirmed status.", to: STDERR_FILENO)
        }
        try writeOutput(device.legacyJSON())
    case .rules:
        // Legacy --auto-config lists rules even when the user manager is unavailable.
        let failure = document["automation_rules_error"] ?? document["automation_error"]
        if let error = failure?.string, !error.isEmpty {
            throw CommandFailure(1, "rules_unavailable", error)
        }
        guard let rules = document["automation"]?["rules"] else { throw .badResponse }
        try writeOutput(rules.legacyJSON())
    case .presets:
        guard let presets = document["presets"] else { throw .badResponse }
        try writeOutput(presets.legacyJSON())
    case .windows:
        guard case .array(let entries) = document else { throw .badResponse }
        for (offset, entry) in entries.enumerated() {
            guard case .object(let fields) = entry else { throw .badResponse }
            let item = JSONValue.object(fields.filter { !matches($0.0, "index") })
            try writeOutput("\(offset + 1): " + item.encoded)
        }
    case .settings, .cleanup: try writeOutput(document.legacyJSON())
    case .host: throw .badResponse
    case .export:
        if matches(method, "ExportWindowsCollection") { try writeOutput("Exported Windows sound profile collection.") }
        else if matches(method, "ExportWindows") { try writeOutput("Exported Windows profile.") }
    case .mutation:
        if matches(method, "CreateProfile") || matches(method, "CloneProfile") {
            guard let id = result?["id"]?.string else { throw CommandFailure.uncertain("Missing profile ID.") }
            try writeOutput(safeText(id))
        } else if matches(method, "ActivateProfile") {
            try writeOutput("Applied profile: " + safeText(call.first) + ".")
        } else if matches(method, "SetProfileOptions") {
            try writeOutput(effect + " DSP settings for " + safeText(call.first) + ".")
        } else if matches(method, "ApplyPreset") {
            try writeOutput(effect + " Sony preset " + safeText(call.second) + ".")
        } else if matches(method, "ImportSettings") {
            try writeOutput("Imported DSP settings.")
        } else if matches(method, "ImportWindows") {
            try writeOutput("Imported Windows profile \(call.value).")
        } else if matches(method, "ImportWindowsCollection") || matches(method, "ReplaceWindowsCollection") {
            guard let count = result?["imported"]?.encoded, let skipped = result?["skipped"]?.encoded else { throw .badResponse }
            let verb = matches(method, "ImportWindowsCollection") ? "Imported " : "Replaced the custom collection with "
            try writeOutput(verb + count + " Windows sound profile(s).")
            if !matches(skipped, "0") {
                writeLine("Skipped " + skipped + " Windows sound profile(s) because the collection limit is 256.", to: STDERR_FILENO)
            }
        } else if matches(method, "SetDeviceField") {
            try writeOutput("Updated headset setting and verified readback.")
        } else if case .array(let remaining) = result?["cleanup_pending"] {
            if matches(method, "ImportPersonalization") {
                try writeOutput(safeText(homePath(".local/share/inzone-linux/personal") ?? "personal"))
            } else if matches(method, "ResetPersonalization") {
                let removed = matches(result?["removed"]?.encoded ?? "", "true")
                try writeOutput(removed ? "Removed personalized filters." : "No personalized filters were installed.")
            } else {
                try writeOutput(remaining.isEmpty ? "Retired personal filter banks were cleaned." : "Personalization cleanup remains pending.")
            }
            if !remaining.isEmpty {
                writeLine("Personalization cleanup remains pending for \(remaining.count) retired bank(s). Retry with --personalize-cleanup.", to: STDERR_FILENO)
            }
        }
    }
}

public func runLegacyCommand(_ argc: Int32, _ argv: Arguments, environment: Arguments) -> Int32 {
    let raw = (1..<Int(argc)).compactMap { argv[$0].map { String(cString: $0) } }
    let args = raw.filter { !matches($0, "--debug") }
    writeLine("inzone-profile is deprecated. Use inzonectl.", to: STDERR_FILENO)
    do throws(CommandFailure) {
        guard raw.count - args.count <= 1 else { throw CommandFailure.usage("Specify --debug only once.") }
        if raw.count != args.count {
            writeLine("Set INZONE_DEBUG=1 in inzone-control.service to enable service diagnostics.", to: STDERR_FILENO)
        }
        let command = args.first ?? "--help"
        if args.count <= 1 && ["--help", "--list", "-h"].contains(where: { matches(command, $0) }) {
            try writeOutput(legacyHelp)
        } else if matches(command, "--tui") {
            throw CommandFailure.usage("The TUI has been removed. Use --gui for the desktop or --help for CLI commands.")
        } else if args.count == 1 && matches(command, "--gui") {
            try launchGUI(environment: environment, waitForExit: true)
        } else if args.count == 1 && (matches(command, "--auto-watch") || matches(command, "--run-filter-chain")) {
            try forwardDaemon(matches(command, "--auto-watch") ? "auto-watch" : "run-filter-chain")
        } else {
            let call = try translate(args)
            try legacyOutput(call, response: call.execute())
        }
        return 0
    } catch {
        writeLine(safeText(error.message), to: STDERR_FILENO)
        return 1
    }
}
