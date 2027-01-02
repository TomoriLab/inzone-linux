import CInzoneDBus
import Foundation
import InzoneCore
@testable import InzoneServiceCore
import XCTest

private final class RecordingBackend: ControlBackend {
    var requests: [ControlRequest] = []
    var failure: Error?
    var response: [String: Any] = ["version": 1, "active_profile": "balanced"]
    var refreshFailure: Error?
    func state() throws -> [String: Any] {
        if let refreshFailure { throw refreshFailure }
        return response
    }
    func query(_ request: ControlRequest) throws -> ControlPayload { .json("[]") }
    func apply(_ request: ControlRequest) throws -> [String: Any] {
        if let failure { throw failure }
        requests.append(request)
        return ["effect": "saved"]
    }
}

final class ControlServiceTests: XCTestCase {
    func testBusyPollOnlyReusesRecentConnectedSnapshots() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("device.lock")
        let owner = try FileLock(url: url)
        defer { withExtendedLifetime(owner) {} }
        func busy() throws -> [String: Any] {
            _ = try FileLock(url: url)
            XCTFail("Expected the lock to be held.")
            return [:]
        }
        var cache = DeviceStatusCache()
        XCTAssertNotNil(cache.poll(read: busy)["device_error"])
        let live = cache.poll(now: { 0 }) { ["connected": true] }
        XCTAssertEqual(live["device_stale"] as? Bool, false)
        let stale = cache.poll(now: { 14.5 }, read: busy)
        XCTAssertEqual((stale["device"] as? [String: Bool])?["connected"], true)
        XCTAssertEqual(stale["device_stale"] as? Bool, true)
        XCTAssertEqual(stale["device_age_ms"] as? Int, 14500)
        XCTAssertNotNil(cache.poll(now: { 15 }, read: busy)["device_error"])
        _ = cache.poll { ["connected": true] }
        _ = cache.poll { ["connected": false] }
        XCTAssertNotNil(cache.poll(read: busy)["device_error"])
        _ = cache.poll { ["connected": true] }
        let failed = cache.poll { throw InzoneError.message("Transport failure") }
        XCTAssertEqual(failed["device_error"] as? String, "Transport failure")
        XCTAssertNotNil(cache.poll(read: busy)["device_error"])
    }

    func testBusyAfterWriteUsesOnlyTheVerifiedSnapshot() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("device.lock")
        let owner = try FileLock(url: url)
        defer { withExtendedLifetime(owner) {} }
        func busy() throws -> [String: Any] {
            _ = try FileLock(url: url)
            XCTFail("Expected the lock to be held.")
            return [:]
        }
        var cache = DeviceStatusCache()
        _ = cache.poll { ["connected": true, "volume": 4] }
        let confirmed = try cache.writeAndRefresh(write: {}, read: { ["connected": true, "volume": 7] })
        XCTAssertEqual(confirmed["device_stale"] as? Bool, false)
        let stale = cache.poll(read: busy)
        XCTAssertEqual(stale["device_stale"] as? Bool, true)
        XCTAssertEqual((stale["device"] as? [String: Any])?["volume"] as? Int, 7)
        XCTAssertThrowsError(try cache.writeAndRefresh(
            write: { throw InzoneError.message("Write failed") },
            read: { XCTFail("Unexpected snapshot"); return [:] }
        ))
        XCTAssertNotNil(cache.poll(read: busy)["device_error"])
        let missing = try cache.writeAndRefresh(write: {}, read: { throw InzoneError.message("Read failed") })
        XCTAssertEqual(missing["device_error"] as? String, "Read failed")
        XCTAssertNotNil(cache.poll(read: busy)["device_error"])
    }

    func testSingleWindowsImportRestoresTemplateUnlessExplicitlyOverridden() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let paths = InzonePaths(home: home)
        let settings = SettingsStore(paths: paths)
        try settings.save(["music": ProfileOptions(playbackFrames: 64)])
        let backend = LiveControlBackend(paths: paths)
        for frames in [nil, 64] as [Int?] {
            var fields: [String: Any] = ["EQPreset": "CUSTOM", "ProfileName": "Sample", "EQGain_1kHz": 3]
            fields["x-inzone-linux-playback-frames"] = frames
            let request = try ControlRequest(
                method: "ImportWindows", first: "music", value: 1,
                inputs: [Data(try JSONSupport.encode([fields]).utf8)]
            )
            let result = try backend.apply(request)
            XCTAssertEqual(result["effect"] as? String, "saved")
            XCTAssertEqual(try settings.options("music").playbackFrames, frames)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.activeProfile.path))
    }

    func testGetStateDoesNotApplyAnOperation() throws {
        let backend = RecordingBackend()
        let result = try ControlDispatcher(backend: backend).handle(method: "GetState")
        let state = try XCTUnwrap(JSONSupport.decode(Data(result.utf8)) as? [String: Any])
        XCTAssertEqual(state["active_profile"] as? String, "balanced")
        XCTAssertTrue(backend.requests.isEmpty)
    }

    func testOnlySuccessfulMutationsProduceSignalsWithoutPrivateResults() throws {
        let backend = RecordingBackend()
        let dispatcher = ControlDispatcher(backend: backend)
        for name in ["GetState", "ExportSettings", "GetPersonalizationCleanupStatus", "ExportWindowsCollection"] {
            XCTAssertNil(try dispatcher.dispatch(ControlRequest(method: name)).signal)
        }
        XCTAssertNil(try dispatcher.dispatch(ControlRequest(method: "ExportWindows", first: "music")).signal)
        XCTAssertNil(try dispatcher.dispatch(ControlRequest(method: "ListWindows", inputs: [Data()])).signal)
        XCTAssertTrue(backend.requests.isEmpty)
        let edit = try ControlRequest(method: "SetProfileOptions", first: "music", second: #"{"drc":1}"#)
        let reply = try dispatcher.dispatch(edit)
        guard case .json(let text) = reply.payload else { return XCTFail("Missing JSON reply") }
        let response = try XCTUnwrap(JSONSupport.decode(Data(text.utf8)) as? [String: Any])
        XCTAssertEqual((response["result"] as? [String: String])?["effect"], "saved")
        let state = try XCTUnwrap(reply.signal)
        XCTAssertNil((try JSONSupport.decode(Data(state.utf8)) as? [String: Any])?["result"])
        backend.refreshFailure = InzoneError.message("state unavailable")
        XCTAssertThrowsError(try dispatcher.dispatch(edit)) { error in
            guard case ControlOperationError.outcomeUnknown = error else { return XCTFail("Unsafe retry classification") }
        }
        XCTAssertEqual(backend.requests.count, 2)
    }

    func testInputBoundsAndSettingsLimit() throws {
        XCTAssertThrowsError(try ControlRequest(method: "ImportPersonalization", inputs: [Data()]))
        XCTAssertThrowsError(try ControlRequest(method: "ImportWindows", first: "fps", value: 0, inputs: [Data()]))
        XCTAssertThrowsError(try ControlRequest(method: "ListWindows", inputs: [Data(count: 16 * 1024 * 1024 + 1)]))
        XCTAssertThrowsError(try ControlRequest(method: "GetState", inputs: [Data()]))
        let settings = "{}" + String(repeating: " ", count: 65534)
        XCTAssertNoThrow(try ControlRequest(method: "ImportSettings", first: settings))
        XCTAssertThrowsError(try ControlRequest(method: "ImportSettings", first: settings + " "))
        XCTAssertThrowsError(try ControlRequest(method: "ImportSettings", first: "[]"))
    }

    func testTypedRequestsReachBackendAndReturnUpdatedState() throws {
        let backend = RecordingBackend()
        let dispatcher = ControlDispatcher(backend: backend)
        let requests: [(String, String, String, Int)] = [
            ("ActivateProfile", "voice", "", 0),
            ("SetProfileOptions", "voice", #"{"mic_agc":true,"eq_enable":false}"#, 0),
            ("SetDeviceField", "ambient_level", "", 4),
            ("SetHostField", "mic_volume", "", 73),
            ("CreateProfile", "Meeting", "voice", 0),
            ("RenameProfile", "custom", "Meetings", 0),
            ("DeleteProfile", "custom", "", 0),
            ("ApplyPreset", "music", "bass_boost", 0),
            ("BindApplication", "Discord", "voice", -2),
            ("RemoveApplication", "Discord", "", 0),
            ("SetAutomationEnabled", "", "", 1),
        ]
        for (method, first, second, value) in requests {
            _ = try dispatcher.handle(method: method, first: first, second: second, value: value)
        }
        XCTAssertEqual(backend.requests.map { $0.method.rawValue }, requests.map { $0.0 })
        XCTAssertEqual(backend.requests[1].options?["mic_agc"] as? Bool, true)
        XCTAssertEqual(backend.requests[8].value, -2)
    }

    func testInvalidRequestsCannotReachBackend() throws {
        let backend = RecordingBackend()
        let dispatcher = ControlDispatcher(backend: backend)
        let invalid: [(String, String, String, Int)] = [
            ("Execute", "rm", "", 0), ("GetState", "unexpected", "", 0),
            ("ActivateProfile", "", "", 0), ("CreateProfile", "Name", "", 0),
            ("SetProfileOptions", "music", "[]", 0),
            ("SetProfileOptions", "music", #"{"mic_agc":1}"#, 0),
            ("SetProfileOptions", "music", #"{"eq":[0,0,0,0,0,0,0,0,0,0.5]}"#, 0),
            ("SetProfileOptions", "music", #"{"unknown":true}"#, 0),
            ("SetDeviceField", "firmware", "", 1),
            ("SetDeviceField", "ambient_level", "", 0),
            ("SetHostField", "mic_volume", "", 101),
            ("SetHostField", "mic_mute", "", 2),
            ("SetAutomationEnabled", "", "", 2),
            ("BindApplication", "Discord", "voice", 1001),
            ("ActivateProfile", String(repeating: "x", count: 4097), "", 0),
        ]
        for (method, first, second, value) in invalid {
            XCTAssertThrowsError(try dispatcher.handle(method: method, first: first, second: second, value: value)) { error in
                XCTAssertTrue(error is ControlRequestError, "\(method): \(error)")
            }
        }
        XCTAssertTrue(backend.requests.isEmpty)
    }

    func testMutationFailurePropagatesInsteadOfReturningSuccessState() throws {
        let backend = RecordingBackend()
        backend.failure = InzoneError.message("Device verification failed.")
        XCTAssertThrowsError(try ControlDispatcher(backend: backend).handle(method: "ActivateProfile", first: "voice")) { error in
            XCTAssertEqual(error.localizedDescription, "Device verification failed.")
        }
        XCTAssertTrue(backend.requests.isEmpty)
    }

    func testOfflineStateAndProfileLifecycleAvoidHardwareAccess() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let dispatcher = ControlDispatcher(backend: LiveControlBackend(paths: InzonePaths(home: directory), offline: true))
        func state(_ method: String, _ first: String = "", _ second: String = "", _ value: Int = 0) throws -> [String: Any] {
            let text = try dispatcher.handle(method: method, first: first, second: second, value: value)
            return try XCTUnwrap(JSONSupport.decode(Data(text.utf8)) as? [String: Any])
        }
        let initial = try state("GetState")
        XCTAssertEqual(initial["supports_inactive_edits"] as? Bool, true)
        XCTAssertEqual((initial["profiles"] as? [[String: Any]])?.count, 5)
        XCTAssertEqual((initial["device"] as? [String: Any])?["connected"] as? Bool, false)
        XCTAssertFalse((initial["device_error"] as? String)?.isEmpty ?? true)
        XCTAssertEqual((initial["device_fields"] as? [[String: Any]])?.count, InzoneDevice.fields.count)
        let created = try state("CreateProfile", "Meeting", "voice")
        let profiles = try XCTUnwrap(created["profiles"] as? [[String: Any]])
        let identifier = try XCTUnwrap(profiles.last?["id"] as? String)
        XCTAssertEqual(profiles.last?["name"] as? String, "Meeting")
        _ = try state("RenameProfile", identifier, "Daily meeting")
        let bound = try state("BindApplication", "Discord", identifier, -3)
        let rules = try XCTUnwrap((bound["automation"] as? [String: Any])?["rules"] as? [[String: Any]])
        XCTAssertEqual(rules.first?["profile"] as? String, identifier)
        XCTAssertEqual(rules.first?["priority"] as? Int, -3)
        XCTAssertThrowsError(try state("DeleteProfile", identifier))
        _ = try state("RemoveApplication", "Discord")
        let deleted = try state("DeleteProfile", identifier)
        XCTAssertEqual((deleted["profiles"] as? [[String: Any]])?.count, 5)
        XCTAssertThrowsError(try state("ActivateProfile", "voice"))
        XCTAssertThrowsError(try state("SetHostField", "mic_volume", "", 50))
    }

    func testStateExposesPresetBandGainsForPreview() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let paths = InzonePaths(home: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let backend = LiveControlBackend(paths: paths, offline: true)
        XCTAssertEqual((try backend.state()["preset_equalizers"] as? [String: Any])?.isEmpty, true)
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("assets/sony-presets.json")
        guard FileManager.default.fileExists(atPath: source.path) else {
            throw XCTSkip("Run make assets for the shipped Sony preset bank.")
        }
        try FileManager.default.createDirectory(at: paths.assetsDirectory, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: paths.assetsDirectory.appendingPathComponent("sony-presets.json"))
        let gains = try XCTUnwrap(backend.state()["preset_equalizers"] as? [String: [Int]])
        XCTAssertEqual(Set(gains.keys), Set(SonyPresets.names))
        for name in SonyPresets.names {
            XCTAssertEqual(gains[name], try SonyPresets(paths: paths).preset(name)["eq"] as? [Int], name)
        }
    }

    func testUnreadableProfileStatusRemainsAnError() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let paths = InzonePaths(home: directory)
        try FileManager.default.createDirectory(at: paths.activeProfile, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let state = try LiveControlBackend(paths: paths, offline: true).state()
        XCTAssertEqual(state["active_profile"] as? String, "")
        XCTAssertFalse((state["profile_error"] as? String)?.isEmpty ?? true)
    }

    func testIsolatedSessionBusRoundTrip() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("inzone-dbus-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = directory.appendingPathComponent("libinzone-dbus.so")
        let binary = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("inzone-service")
        let script = try XCTUnwrap(Bundle.module.url(forResource: "session_bus", withExtension: "py", subdirectory: "Fixtures"))
        guard FileManager.default.isExecutableFile(atPath: binary.path) else {
            throw XCTSkip("Build the inzone-service product before running the D-Bus integration test.")
        }
        func run(_ arguments: [String]) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = arguments
            let output = Pipe()
            process.standardOutput = output
            process.standardError = output
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0, String(decoding: data, as: UTF8.self))
        }
        let sources = try FileManager.default.contentsOfDirectory(
            at: root.appendingPathComponent("Sources/InzoneBus"), includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "swift" }.map(\.path).sorted()
        let compiler = ProcessInfo.processInfo.environment["SWIFTC"] ?? "swiftc"
        try run([compiler, "-swift-version", "6", "-parse-as-library", "-O", "-whole-module-optimization",
                 "-enable-experimental-feature", "Embedded", "-enforce-exclusivity=unchecked",
                 "-Xllvm", "-link-embedded-runtime=false",
                 "-I", root.appendingPathComponent("Sources/CInzoneDBus/include").path,
                 "-I", root.appendingPathComponent("Sources/CSystemd").path,
                 "-emit-library", "-lsystemd", "-o", library.path] + sources)
        let config = script.deletingLastPathComponent().appendingPathComponent("private-session.conf")
        try run(["dbus-run-session", "--config-file=" + config.path, "--", "python3",
                 script.path, binary.path, library.path])
    }

    func testEmbeddedCommandLineClient() throws {
        let bin = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        let script = try XCTUnwrap(Bundle.module.url(forResource: "cli_session", withExtension: "py", subdirectory: "Fixtures"))
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        task.arguments = ["python3", script.path, bin.appendingPathComponent("inzone-service").path,
                          bin.appendingPathComponent("inzonectl").path]
        try task.run()
        task.waitUntilExit()
        XCTAssertEqual(task.terminationStatus, 0)
    }

    func testClientRejectsUnknownMethodBeforeOpeningSessionBus() {
        var response: UnsafeMutablePointer<CChar>?
        var message: UnsafeMutablePointer<CChar>?
        let result = inzone_dbus_call("Unknown", "", "", 0, &response, &message)
        defer { inzone_dbus_free(response); inzone_dbus_free(message) }
        XCTAssertLessThan(result, 0)
        XCTAssertNil(response)
        XCTAssertEqual(message.map { String(cString: $0) }, "Unknown D-Bus method.")
    }
}
