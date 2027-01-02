import Foundation
import Glibc
import InzoneCore

/// The serial service loop owns this cache. Only lock contention permits stale data.
struct DeviceStatusCache {
    private var last: (value: [String: Any], time: TimeInterval)?

    // Include suspend time so a pre-sleep snapshot cannot look fresh on resume.
    private static func bootTime() -> TimeInterval {
        var value = timespec()
        guard clock_gettime(CLOCK_BOOTTIME, &value) == 0 else { return .infinity }
        return TimeInterval(value.tv_sec) + TimeInterval(value.tv_nsec) / 1_000_000_000
    }

    mutating func writeAndRefresh(
        write: () throws -> Void, read: () throws -> [String: Any]
    ) throws -> [String: Any] {
        last = nil
        try write()
        // A failed status read cannot turn a verified write into a rejected command.
        return poll(read: read)
    }

    mutating func poll(
        now: () -> TimeInterval = DeviceStatusCache.bootTime,
        read: () throws -> [String: Any]
    ) -> [String: Any] {
        do {
            let device = try read()
            last = device["connected"] as? Bool == true ? (device, now()) : nil
            return ["device": device, "device_stale": false, "device_age_ms": 0]
        } catch {
            if let busy = error as? FileLock.Busy, busy.name == "device.lock", let last {
                let age = now() - last.time
                if (0..<15).contains(age) {
                    return ["device": last.value, "device_stale": true, "device_age_ms": Int(age * 1000)]
                }
            }
            last = nil
            return ["device": ["connected": false], "device_stale": false, "device_error": error.localizedDescription]
        }
    }
}
