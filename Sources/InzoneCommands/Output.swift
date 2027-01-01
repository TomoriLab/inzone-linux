import CCommandSystem

struct CommandFailure: Error {
    let status: Int32
    let code: String
    let message: String

    init(_ status: Int32, _ code: String, _ message: String) {
        self.status = status
        self.code = code
        self.message = message
    }

    static func usage(_ detail: String) -> CommandFailure { CommandFailure(2, "invalid_request", detail) }

    static func io(_ action: String) -> CommandFailure {
        let detail = String(cString: strerror(inzone_command_errno().pointee))
        return CommandFailure(1, "io_error", action + ". " + detail)
    }
}

func matches(_ value: String, _ expected: String) -> Bool {
    value.utf8.elementsEqual(expected.utf8)
}

@discardableResult
func writeLine(_ text: String, to fd: Int32 = STDOUT_FILENO) -> Bool {
    (text + "\n").withCString { pointer in
        var offset = 0
        let length = strlen(pointer)
        while offset < length {
            let count = write(fd, pointer + offset, length - offset)
            if count < 0 && inzone_command_errno().pointee == EINTR { continue }
            guard count > 0 else { return false }
            offset += count
        }
        return true
    }
}

func writeOutput(_ text: String) throws(CommandFailure) {
    guard writeLine(text) else {
        throw CommandFailure(1, "output_error", "Cannot write standard output. Check state before repeating a change.")
    }
}

func quoted(_ text: String) -> String {
    "\"" + safeText(text, json: true, quote: true) + "\""
}

extension CommandFailure {
    static var badResponse: Self { Self(1, "invalid_reply", "The service returned an invalid response.") }
}

func safeText(_ text: String, json: Bool = false, quote: Bool = false) -> String {
    // Preserve printable Unicode while escaping terminal controls and directional overrides.
    var output = ""
    for scalar in text.unicodeScalars {
        let value = scalar.value
        if quote && (value == 34 || value == 92) { output += "\\" }
        switch value {
        case 0...31, 127...159, 0xad, 0x600...0x605, 0x61c, 0x6dd, 0x70f, 0x890...0x891,
             0x8e2, 0x180e, 0x200b...0x200f, 0x2028...0x202e, 0x2060...0x206f, 0xfeff,
             0xfff9...0xfffb, 0x110bd, 0x110cd, 0x13430...0x1343f, 0x1bca0...0x1bca3,
             0x1d173...0x1d17a, 0xe0001, 0xe0020...0xe007f:
            func digits(_ number: UInt32) -> String {
                let encoded = String(number, radix: 16, uppercase: true)
                return String(repeating: "0", count: max(0, 4 - encoded.utf8.count)) + encoded
            }
            if !json {
                output += "\\u{" + digits(value) + "}"
            } else if value <= 0xffff {
                output += "\\u" + digits(value)
            } else {
                let offset = value - 0x10000
                output += "\\u" + digits(0xd800 + (offset >> 10)) + "\\u" + digits(0xdc00 + (offset & 1023))
            }
        default:
            output.unicodeScalars.append(scalar)
        }
    }
    return output
}

func success(json: Bool, data: String, text: String) throws(CommandFailure) {
    if json {
        try writeOutput(#"{"version":1,"ok":true,"data":"# + safeText(data, json: true) + "}")
    } else {
        try writeOutput(text)
    }
}

extension Request {
    func display(_ response: String, json: Bool) throws(CommandFailure) {
        let object = try responseDocument(response)
        let result = object["result"]
        let payload: JSONValue?
        switch view {
        case .state:
            if legacyUnitsPresent() {
                writeLine("Legacy user units still use inzone-profile. Run setup to migrate them.", to: STDERR_FILENO)
            }
            guard let profile = object["active_profile"]?.string else { throw .badResponse }
            let device = object["device"]
            let connected = matches(device?["connected"]?.encoded ?? "", "true")
            var headset = connected ? device?["device_name"]?.string ?? "Connected" : "Unavailable"
            if matches(object["device_stale"]?.encoded ?? "", "true") {
                headset += " (last confirmed status)"
            } else if device?["incomplete_reports"] != nil {
                headset += " (incomplete status)"
            }
            let issue = object["profile_error"]?.string ?? ""
            let active = issue.isEmpty ? profile : "Unavailable (" + issue + ")"
            let readable = "Active profile  " + safeText(active) + "\nHeadset         " + safeText(headset)
            try success(json: json, data: object.encoded, text: readable)
            return
        case .profiles: payload = object["profiles"]
        case .presets: payload = object["presets"]
        case .device:
            if let issue = object["device_error"]?.string, !issue.isEmpty {
                throw CommandFailure(1, "device_unavailable", issue)
            }
            guard case .object(var fields) = object["device"] else { throw .badResponse }
            if matches(object["device_stale"]?.encoded ?? "", "true") {
                fields.append(("device_stale", .literal("true")))
                if let age = object["device_age_ms"] { fields.append(("device_age_ms", age)) }
            }
            payload = .object(fields)
        case .host:
            guard case .object(let fields) = object["host_levels"] else { throw .badResponse }
            if let issue = object["audio_error"]?.string, !issue.isEmpty {
                if fields.isEmpty { throw CommandFailure(1, "audio_unavailable", issue) }
                writeLine(safeText(issue), to: STDERR_FILENO)
            }
            payload = object["host_levels"]
        case .rules:
            if let issue = object["automation_error"]?.string, !issue.isEmpty {
                throw CommandFailure(1, "automation_unavailable", issue)
            }
            payload = object["automation"]
        case .settings, .windows, .cleanup: payload = object
        case .export:
            try success(json: json, data: response, text: "Export complete.")
            return
        case .mutation:
            let detail = result?.encoded ?? "{}"
            let message: String
            if let id = result?["id"]?.string { message = safeText(id) }
            else if let effect = result?["effect"]?.string {
                message = matches(effect, "saved") ? "Profile saved." : "Profile applied."
            } else if result != nil { message = safeText(detail, json: true) }
            else { message = "Done." }
            try success(json: json, data: detail, text: message)
            return
        }
        guard let data = payload?.encoded else { throw .badResponse }
        if !json, view == .profiles, case .array(let profiles) = payload {
            for profile in profiles {
                guard let id = profile["id"]?.string, let name = profile["name"]?.string else {
                    throw .badResponse
                }
                try writeOutput(safeText(id) + "\t" + safeText(name))
            }
            return
        }
        try success(json: json, data: data, text: safeText(data, json: true))
    }
}
