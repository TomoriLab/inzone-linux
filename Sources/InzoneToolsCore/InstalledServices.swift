import Foundation
import Glibc
import InzoneCore

/// Refresh only after installation has committed and released its switch lock.
public enum InstalledServices {
    public static func migrationMarker(_ paths: InzonePaths) -> URL {
        paths.configDirectory.appendingPathComponent("legacy-dsp-restart.pending")
    }

    public static func refresh(paths: InzonePaths, runner: any CommandRunning = SystemCommandRunner()) throws {
        do {
            _ = try runner.run(["systemctl", "--user", "daemon-reload"], input: nil, timeout: 30)
            let pending = migrationMarker(paths)
            if FileManager.default.fileExists(atPath: pending.path) {
                // An old daemon-owned module stays loaded until PipeWire restarts.
                _ = try runner.run([
                    "systemctl", "--user", "restart", "pipewire.service", "wireplumber.service",
                    "pipewire-pulse.service",
                ], input: nil, timeout: 30)
                guard Glibc.unlink(pending.path) == 0 || errno == ENOENT else {
                    throw InzoneError.message("Cannot clear the legacy DSP migration marker.")
                }
            }
            _ = try runner.run(
                ["systemctl", "--user", "try-restart", "inzone-control.service"], input: nil, timeout: 30
            )
        } catch {
            throw InzoneError.message(
                "User installation completed, but service activation failed: \(error.localizedDescription)"
            )
        }
    }
}
