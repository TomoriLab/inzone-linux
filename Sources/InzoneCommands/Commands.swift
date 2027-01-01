import CCommandSystem

public typealias Arguments = UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>

private let help = """
Usage: inzonectl [--json] COMMAND

  status
  profile list | activate ID | restore | create NAME [BASE] | clone ID [NAME]
  profile rename ID NAME | delete ID | set ID KEY JSON_VALUE
  preset list | apply ID PRESET
  settings show | import FILE | export FILE
  device status | set FIELD VALUE
  host status | set FIELD VALUE
  automation list | bind APP PROFILE [PRIORITY] | remove APP | enable | disable
  windows list FILE | import PROFILE FILE INDEX | export PROFILE FILE
  windows append FILE | replace FILE | export-collection FILE [--force]
  personalize import HKI BA [--replace] | reset | cleanup | cleanup-status
  gui

An inactive profile is saved without switching audio. Use JSON null to
restore playback_frames to its template. Firmware versions are read-only.
"""

func request(for args: [String]) throws(CommandFailure) -> Request {
    let invalid = CommandFailure.usage("Invalid arguments. Run inzonectl --help for usage.")
    if args.count == 1, matches(args[0], "status") { return Request("GetState", view: .state) }
    guard args.count >= 2 else { throw invalid }
    let group = args[0]
    let action = args[1]
    let count = args.count - 2
    if matches(group, "profile") {
        if matches(action, "list"), count == 0 { return Request("GetState", view: .profiles) }
        if matches(action, "activate"), count == 1 { return Request("ActivateProfile", args[2]) }
        if matches(action, "restore"), count == 0 { return Request("ActivateProfile", "restore") }
        if matches(action, "create"), count == 1 || count == 2 {
            return Request("CreateProfile", args[2], count == 2 ? args[3] : "balanced")
        }
        if matches(action, "clone"), count == 1 || count == 2 {
            return Request("CloneProfile", args[2], count == 2 ? args[3] : "")
        }
        if matches(action, "rename"), count == 2 { return Request("RenameProfile", args[2], args[3]) }
        if matches(action, "delete"), count == 1 { return Request("DeleteProfile", args[2]) }
        if matches(action, "set"), count == 3 {
            if args[3].withCString({ strcasestr($0, "firmware") != nil }) {
                throw .usage("Firmware versions are read-only.")
            }
            guard parseJSON(args[4]) != nil else { throw .usage("The option value must be JSON.") }
            // Keep the value's original spelling so the service can reject fractional integers.
            return Request("SetProfileOptions", args[2], "{" + quoted(args[3]) + ":" + args[4] + "}")
        }
    } else if matches(group, "preset") {
        if matches(action, "list"), count == 0 { return Request("GetState", view: .presets) }
        if matches(action, "apply"), count == 2 { return Request("ApplyPreset", args[2], args[3]) }
    } else if matches(group, "settings") {
        if matches(action, "show"), count == 0 { return Request("ExportSettings", view: .settings) }
        if matches(action, "export"), count == 1 { return Request("ExportSettings", view: .export, output: args[2]) }
        if matches(action, "import"), count == 1 {
            return Request("ImportSettings", try readText(args[2], limit: 65536))
        }
    } else if matches(group, "device") || matches(group, "host") {
        let device = matches(group, "device")
        if matches(action, "status"), count == 0 { return Request("GetState", view: device ? .device : .host) }
        if matches(action, "set"), count == 2, let value = Int32(args[3]) {
            if args[2].withCString({ strcasestr($0, "firmware") != nil }) {
                throw .usage("Unknown device field or out-of-range value: " + args[2] + ". Firmware versions are read-only.")
            }
            if !device && matches(args[2], "playback_volume") {
                guard (0...100).contains(value) else { throw invalid }
                let state = try Request("GetState", view: .state).execute()
                guard let object = parseJSON(state) else { throw CommandFailure.badResponse }
                guard matches(object["supports_playback_volume"]?.encoded ?? "", "true") else {
                    throw CommandFailure.outdatedService
                }
                guard let sink = object["playback_sink"]?.string else {
                    throw CommandFailure(1, "output_unavailable", "No active INZONE playback output.")
                }
                return Request("SetPlaybackVolume", sink, "", value)
            }
            return Request(device ? "SetDeviceField" : "SetHostField", args[2], "", value)
        }
    } else if matches(group, "automation") {
        if matches(action, "list"), count == 0 { return Request("GetState", view: .rules) }
        if matches(action, "bind"), count == 2 || count == 3 {
            guard let priority = Int32(count == 3 ? args[4] : "0"), (-1000...1000).contains(priority) else {
                throw .usage("Priority must be an integer between -1000 and 1000.")
            }
            return Request("BindApplication", args[2], args[3], priority)
        }
        if matches(action, "remove"), count == 1 { return Request("RemoveApplication", args[2]) }
        if count == 0, matches(action, "enable") || matches(action, "disable") {
            return Request("SetAutomationEnabled", "", "", matches(action, "enable") ? 1 : 0)
        }
    } else if matches(group, "windows") {
        if matches(action, "list"), count == 1 { return Request("ListWindows", view: .windows, files: [args[2]]) }
        if matches(action, "import"), count == 3, let index = Int32(args[4]), (1...256).contains(index) {
            return Request("ImportWindows", args[2], "", index, files: [args[3]])
        }
        if matches(action, "export"), count == 2 {
            return Request("ExportWindows", args[2], view: .export, output: args[3])
        }
        if matches(action, "append"), count == 1 { return Request("ImportWindowsCollection", files: [args[2]]) }
        if matches(action, "replace"), count == 1 { return Request("ReplaceWindowsCollection", files: [args[2]]) }
        if matches(action, "export-collection"), count == 1 || (count == 2 && matches(args[3], "--force")) {
            return Request("ExportWindowsCollection", view: .export, output: args[2], replace: count == 2)
        }
    } else if matches(group, "personalize") {
        if matches(action, "import"), count == 2 || (count == 3 && matches(args[4], "--replace")) {
            return Request("ImportPersonalization", "", "", count == 3 ? 1 : 0, files: [args[2], args[3]])
        }
        if matches(action, "reset"), count == 0 { return Request("ResetPersonalization") }
        if matches(action, "cleanup"), count == 0 { return Request("RetryPersonalizationCleanup") }
        if matches(action, "cleanup-status"), count == 0 {
            return Request("GetPersonalizationCleanupStatus", view: .cleanup)
        }
    }
    throw invalid
}

public func runCommand(_ argc: Int32, _ argv: Arguments, environment: Arguments) -> Int32 {
    var args = (1..<Int(argc)).compactMap { argv[$0].map { String(cString: $0) } }
    let json = args.first.map { matches($0, "--json") } ?? false
    if json { args.removeFirst() }
    do {
        if args.isEmpty || (args.count == 1 && (matches(args[0], "--help") || matches(args[0], "-h"))) {
            try success(json: json, data: "{\"help\":" + quoted(help) + "}", text: help)
        } else if args.count == 1 && matches(args[0], "gui") {
            try launchGUI(environment: environment)
            try success(json: json, data: #"{"launched":true}"#, text: "Desktop launched.")
        } else {
            let command = try request(for: args)
            let text = try command.execute()
            try command.display(text, json: json)
        }
        return 0
    } catch {
        if json && !matches(error.code, "output_error") {
            let document = #"{"version":1,"ok":false,"error":{"code":"# + quoted(error.code)
                + #","message":"# + quoted(error.message) + "}}"
            if !writeLine(document) { writeLine("Cannot write standard output.", to: STDERR_FILENO) }
        } else {
            writeLine(safeText(error.message), to: STDERR_FILENO)
        }
        return error.status
    }
}
