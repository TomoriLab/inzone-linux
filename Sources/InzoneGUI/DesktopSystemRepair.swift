import Foundation

@MainActor
final class DesktopSystemRepair {
    private var process: Process?
    private var output: Pipe?
    private var requested = false

    func start(request: Bool) throws -> Bool {
        guard process == nil else { return false }
        let executable = URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath()
        let prefix = executable.deletingLastPathComponent().deletingLastPathComponent()
        let helper = prefix.appendingPathComponent("libexec/inzone-linux/repair-system")
        // Source installations do not own the Debian package's system components.
        if !FileManager.default.fileExists(atPath: helper.path), prefix.path != "/usr" { return false }
        let task = Process()
        let pipe = Pipe()
        task.executableURL = helper
        task.arguments = [request ? "--request" : "--check"]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = pipe
        task.standardError = pipe
        try task.run()
        requested = request
        output = pipe
        process = task
        return true
    }

    func result() -> (stage: String, detail: String)? {
        guard let process, !process.isRunning, let output else { return nil }
        defer { self.process = nil; self.output = nil }
        let message = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if process.terminationReason == .exit {
            switch (requested, process.terminationStatus) {
            case (false, 0): return ("idle", "")
            case (false, 10): return ("required", message)
            case (true, 0): return ("done", "System files are ready. Reconnect the headset if USB access was repaired.")
            case (true, 126): return ("required", "Authentication was cancelled. You can retry the repair.")
            case (true, 127): return ("required", "Administrator authentication was denied or unavailable. Check that your desktop authentication agent is running and retry.")
            default: break
            }
        }
        return (requested ? "required" : "error", message.isEmpty ? "Could not check or repair the INZONE system files." : message)
    }
}
