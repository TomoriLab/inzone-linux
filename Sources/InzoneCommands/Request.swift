import CCommandSystem
import CInzoneDBus

enum View {
    case state, profiles, presets, settings, device, host, rules, windows, cleanup, mutation, export
}

extension CommandFailure {
    static var outdatedService: Self {
        Self(3, "outdated_service", "Upgrade the service and run systemctl --user try-restart inzone-control.service.")
    }

    static func uncertain(_ message: String) -> Self {
        Self(5, "outcome_unknown", message + " Check status before retrying a change.")
    }
}

struct Request {
    let method: String
    let first: String
    let second: String
    let value: Int32
    let view: View
    let files: [String]
    let output: String?
    let replace: Bool

    init(
        _ method: String, _ first: String = "", _ second: String = "", _ value: Int32 = 0,
        view: View = .mutation, files: [String] = [], output: String? = nil, replace: Bool = true
    ) {
        self.method = method
        self.first = first
        self.second = second
        self.value = value
        self.view = view
        self.files = files
        self.output = output
        self.replace = replace
    }

    func execute() throws(CommandFailure) -> String {
        let fd1 = files.isEmpty ? -1 : try openInput(files[0])
        defer { if fd1 >= 0 { _ = close(fd1) } }
        let fd2 = files.count > 1 ? try openInput(files[1]) : -1
        defer { if fd2 >= 0 { _ = close(fd2) } }
        var text: UnsafeMutablePointer<CChar>?
        var errorName: UnsafeMutablePointer<CChar>?
        var errorMessage: UnsafeMutablePointer<CChar>?
        var file: Int32 = -1
        let status = inzone_dbus_call_full(
            method, first, second, value, fd1, fd2, &text, &file, &errorName, &errorMessage
        )
        defer {
            inzone_dbus_free(text)
            inzone_dbus_free(errorName)
            inzone_dbus_free(errorMessage)
            if file >= 0 { _ = close(file) }
        }
        guard status >= 0 else {
            throw failure(status: status, name: errorName.map { String(cString: $0) } ?? "",
                               message: errorMessage.map { String(cString: $0) } ?? "D-Bus request failed.")
        }
        if let output {
            if file >= 0 {
                try publish(file, to: output, replace: replace)
            } else if let text, matches(method, "ExportSettings") {
                try publish(String(cString: text), to: output)
            } else {
                throw CommandFailure(1, "invalid_reply", "The service did not return export data.")
            }
            return #"{"exported":true}"#
        }
        guard let text else { throw invalidReply }
        return String(cString: text)
    }

    private var invalidReply: CommandFailure {
        view == .mutation ? .uncertain("The service did not confirm the requested change.") : .badResponse
    }

    func responseDocument(_ text: String) throws(CommandFailure) -> JSONValue {
        guard let document = parseJSON(text) else { throw invalidReply }
        guard view == .mutation else { return document }
        guard matches(document["version"]?.encoded ?? "", "1") else { throw invalidReply }
        let result = document["result"]
        if matches(method, "CreateProfile") || matches(method, "CloneProfile") {
            guard let id = result?["id"]?.string, !id.isEmpty else { throw invalidReply }
        } else if matches(method, "SetProfileOptions") || matches(method, "ApplyPreset") || matches(method, "ImportWindows") {
            guard let effect = result?["effect"]?.string, matches(effect, "saved") || matches(effect, "applied") else {
                throw invalidReply
            }
        }
        return document
    }

    private func failure(status: Int32, name: String, message: String) -> CommandFailure {
        if matches(name, "dev.zeroday0619.Error.Busy") { return CommandFailure(4, "busy", message) }
        if matches(name, "dev.zeroday0619.Error.InvalidRequest") { return .usage(message) }
        if matches(name, "dev.zeroday0619.Error.DeviceUnavailable") {
            return CommandFailure(1, "device_unavailable", message)
        }
        if matches(name, "org.freedesktop.DBus.Error.ServiceUnknown") {
            return CommandFailure(3, "service_unavailable", "Run make install from the source tree or reinstall the inzone-linux package.")
        }
        if matches(name, "org.freedesktop.DBus.Error.UnknownMethod") {
            return .outdatedService
        }
        if name.utf8.starts(with: "org.freedesktop.DBus.Error.Spawn.".utf8)
            || name.utf8.starts(with: "org.freedesktop.systemd1.".utf8) {
            return CommandFailure(3, "service_unavailable", message)
        }
        if matches(name, "dev.zeroday0619.Error.InvalidReply") { return invalidReply }
        if matches(name, "dev.zeroday0619.Error.TransportFailure")
            || matches(name, "org.freedesktop.DBus.Error.Disconnected")
            || matches(name, "org.freedesktop.DBus.Error.IOError")
            || (!name.isEmpty && (status == -ECONNRESET || status == -EPIPE || status == -ENOTCONN)) {
            return view == .mutation ? .uncertain(message) : CommandFailure(3, "bus_unavailable", message)
        }
        if matches(name, "org.freedesktop.DBus.Error.NoReply") || matches(name, "org.freedesktop.DBus.Error.Timeout")
            || matches(name, "dev.zeroday0619.Error.OutcomeUnknown") || status == -ETIMEDOUT {
            return .uncertain(message)
        }
        if name.isEmpty || matches(name, "org.freedesktop.DBus.Error.NameHasNoOwner") ||
            matches(name, "org.freedesktop.DBus.Error.UnknownObject") {
            return CommandFailure(3, "bus_unavailable", message)
        }
        return CommandFailure(1, "operation_failed", message)
    }
}
