import Foundation

/// Runs the setup utility independently of the audio service, including on the first launch.
@MainActor
final class DesktopSetup {
    private var process: Process?
    private var errorFile: FileHandle?
    private var workingDirectory: URL?
    private var pendingInstaller: String?

    func start(path: String, confirmed: Bool) throws {
        guard process == nil else { throw CocoaError(.userCancelled) }
        let previousInstaller = pendingInstaller
        pendingInstaller = nil
        let selection: URL
        if path.hasPrefix("/") {
            selection = URL(fileURLWithPath: path)
        } else if let file = URL(string: path), file.isFileURL, file.host == nil || file.host == "" || file.host == "localhost" {
            selection = file
        } else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        let installer = selection.resolvingSymlinksInPath()
        guard !confirmed || previousInstaller == installer.path else { throw CocoaError(.userCancelled) }
        let attributes = try installer.resourceValues(forKeys: [.isRegularFileKey])
        guard attributes.isRegularFile == true else { throw CocoaError(.fileReadInvalidFileName) }
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent("inzone-desktop-setup-" + UUID().uuidString)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        workingDirectory = directory
        do {
            let errors = directory.appendingPathComponent("errors")
            try Data().write(to: errors)
            let handle = try FileHandle(forWritingTo: errors)
            errorFile = handle
            let task = Process()
            let executable = URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath()
            task.executableURL = executable.deletingLastPathComponent().appendingPathComponent("inzone-tools")
            task.arguments = ["setup", "--installer", installer.path] + (confirmed ? ["--force"] : [])
            task.standardInput = FileHandle.nullDevice
            task.standardOutput = FileHandle.nullDevice
            task.standardError = handle
            try task.run()
            process = task
            pendingInstaller = installer.path
        } catch {
            cleanup()
            throw error
        }
    }

    func result() -> (stage: String, detail: String)? {
        guard let process, !process.isRunning else { return nil }
        defer { cleanup() }
        if process.terminationReason == .exit && process.terminationStatus == 3 {
            return ("confirm", "")
        }
        pendingInstaller = nil
        if process.terminationReason == .exit && process.terminationStatus == 0 {
            return ("done", "Audio assets and configuration are ready. Apply a sound profile to activate them.")
        }
        let detail = workingDirectory.flatMap { try? String(contentsOf: $0.appendingPathComponent("errors"), encoding: .utf8) }?.trimmingCharacters(in: .whitespacesAndNewlines)
        return ("error", detail.flatMap { $0.isEmpty ? nil : $0 } ?? "The setup utility stopped before installation completed.")
    }

    private func cleanup() {
        process = nil
        try? errorFile?.close()
        errorFile = nil
        if let workingDirectory { try? FileManager.default.removeItem(at: workingDirectory) }
        workingDirectory = nil
    }

    static func directory(_ path: String) -> String {
        struct Entry: Encodable { let name: String; let path: String; let directory: Bool }
        struct Listing: Encodable { let path: String; let parent: String; let entries: [Entry]; let error: String }
        let manager = FileManager.default
        let home = manager.homeDirectoryForCurrentUser
        let downloads = manager.urls(for: .downloadsDirectory, in: .userDomainMask).first
        let directory = path.isEmpty ? (downloads.flatMap { manager.fileExists(atPath: $0.path) ? $0 : nil } ?? home)
            : URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        let parent = directory.path == "/" ? "/" : directory.deletingLastPathComponent().path
        let listing: Listing
        do {
            let urls = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                       options: [.skipsHiddenFiles])
            let entries = urls.compactMap { url -> Entry? in
                var isDirectory: ObjCBool = false
                guard manager.fileExists(atPath: url.path, isDirectory: &isDirectory),
                      isDirectory.boolValue || url.pathExtension.lowercased() == "exe" else { return nil }
                return Entry(name: url.lastPathComponent, path: url.path, directory: isDirectory.boolValue)
            }.sorted { first, second in
                if first.directory != second.directory { return first.directory }
                return first.name.localizedStandardCompare(second.name) == .orderedAscending
            }
            listing = Listing(path: directory.path, parent: parent, entries: entries, error: "")
        } catch {
            listing = Listing(path: directory.path, parent: parent, entries: [], error: error.localizedDescription)
        }
        return (try? String(decoding: JSONEncoder().encode(listing), as: UTF8.self)) ?? "{}"
    }
}
