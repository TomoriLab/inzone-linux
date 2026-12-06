import Foundation
import InzoneCore

/// Serializes fetching and consuming assets in the desktop user's shared setup cache.
public final class PackagedAssetCache {
    public let directory: URL
    private let catalog: URL
    private let userDownloads: URL
    private let lock: FileLock

    public init(resources: URL, home: URL, environment: [String: String] = ProcessInfo.processInfo.environment) throws {
        let cache = SetupDirectories.absoluteDirectory(environment["XDG_CACHE_HOME"]) ?? home.appendingPathComponent(".cache")
        directory = cache.appendingPathComponent("inzone-linux/setup", isDirectory: true)
        catalog = resources.appendingPathComponent("evidence/installer.json")
        userDownloads = SetupDirectories.downloads(home: home, environment: environment)
        lock = try FileLock(url: directory.appendingPathComponent("setup.lock"))
    }

    public func fetch(installer: URL? = nil, discover: Bool = true, offline: Bool = false,
                      downloadOnly: Bool = false, decompiler: URL? = nil) async throws {
        defer { withExtendedLifetime(lock) {} }
        try await AssetFetcher(options: AssetFetchOptions(
            repository: directory, installer: installer, offline: offline, downloadOnly: downloadOnly,
            decompiler: decompiler, catalog: catalog, userDownloads: discover ? userDownloads : nil
        )).run()
    }
}
