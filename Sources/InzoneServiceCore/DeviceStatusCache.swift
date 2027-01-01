import Foundation
import InzoneCore

/// The serial service loop owns this cache. Only lock contention permits stale data.
struct DeviceStatusCache {
    private var last: (value: [String: Any], time: TimeInterval)?

    mutating func poll(
        now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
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
