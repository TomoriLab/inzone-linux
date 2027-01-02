import Foundation
import InzoneCore

public enum ControlMethod: String, CaseIterable {
    case getState = "GetState"
    case activateProfile = "ActivateProfile"
    case setProfileOptions = "SetProfileOptions"
    case setDeviceField = "SetDeviceField"
    case setHostField = "SetHostField"
    case setPlaybackVolume = "SetPlaybackVolume"
    case createProfile = "CreateProfile"
    case renameProfile = "RenameProfile"
    case deleteProfile = "DeleteProfile"
    case applyPreset = "ApplyPreset"
    case bindApplication = "BindApplication"
    case removeApplication = "RemoveApplication"
    case setAutomationEnabled = "SetAutomationEnabled"
    case cloneProfile = "CloneProfile"
    case importSettings = "ImportSettings"
    case exportSettings = "ExportSettings"
    case listWindows = "ListWindows"
    case importWindows = "ImportWindows"
    case exportWindows = "ExportWindows"
    case importWindowsCollection = "ImportWindowsCollection"
    case replaceWindowsCollection = "ReplaceWindowsCollection"
    case exportWindowsCollection = "ExportWindowsCollection"
    case importPersonalization = "ImportPersonalization"
    case resetPersonalization = "ResetPersonalization"
    case retryPersonalizationCleanup = "RetryPersonalizationCleanup"
    case getPersonalizationCleanupStatus = "GetPersonalizationCleanupStatus"

    var isQuery: Bool {
        switch self {
        case .getState, .exportSettings, .listWindows, .exportWindows, .exportWindowsCollection,
             .getPersonalizationCleanupStatus:
            true
        case .activateProfile, .setProfileOptions, .setDeviceField, .setHostField, .setPlaybackVolume,
             .createProfile, .cloneProfile, .renameProfile, .deleteProfile, .applyPreset, .bindApplication,
             .removeApplication, .setAutomationEnabled, .importSettings, .importWindows, .importWindowsCollection,
             .replaceWindowsCollection, .importPersonalization, .resetPersonalization, .retryPersonalizationCleanup:
            false
        }
    }

    var inputCount: Int {
        switch self {
        case .listWindows, .importWindows, .importWindowsCollection, .replaceWindowsCollection: 1
        case .importPersonalization: 2
        default: 0
        }
    }
}

public enum ControlOperationError: LocalizedError {
    case deviceUnavailable(String)
    case outcomeUnknown(String)

    public var errorDescription: String? {
        switch self {
        case .deviceUnavailable(let message), .outcomeUnknown(let message): message
        }
    }
}

public enum ControlRequestError: Error, LocalizedError {
    case invalid(String)

    public var errorDescription: String? {
        switch self {
        case .invalid(let message): message
        }
    }
}

public struct ControlRequest {
    public let method: ControlMethod
    public let first: String
    public let second: String
    public let value: Int
    public let options: [String: Any]?
    public let inputs: [Data]

    public init(
        method: String, first: String = "", second: String = "", value: Int = 0, inputs: [Data] = []
    ) throws {
        guard let method = ControlMethod(rawValue: method) else {
            throw ControlRequestError.invalid("Unknown control method: \(method)")
        }
        guard inputs.count == method.inputCount, inputs.allSatisfy({ $0.count <= 16 * 1024 * 1024 }) else {
            throw ControlRequestError.invalid("Incorrect number or size of file inputs.")
        }
        self.inputs = inputs
        guard first.utf8.count <= (method == .importSettings ? 65536 : 4096), second.utf8.count <= 65536 else {
            throw ControlRequestError.invalid("Control arguments exceed the size limit.")
        }
        var options: [String: Any]?
        switch method {
        case .getState, .exportSettings, .exportWindowsCollection, .getPersonalizationCleanupStatus,
             .resetPersonalization, .retryPersonalizationCleanup, .listWindows,
             .importWindowsCollection, .replaceWindowsCollection:
            guard first.isEmpty, second.isEmpty, value == 0 else {
                throw ControlRequestError.invalid("\(method.rawValue) does not accept string or integer arguments.")
            }
        case .importSettings:
            do { _ = try SettingsStore(paths: InzonePaths()).decode(Data(first.utf8)) }
            catch { throw ControlRequestError.invalid(error.localizedDescription) }
        case .importWindows:
            guard !first.isEmpty, (1...256).contains(value) else {
                throw ControlRequestError.invalid("A profile and a one-based Windows index are required.")
            }
        case .importPersonalization:
            guard (0...1).contains(value) else {
                throw ControlRequestError.invalid("Replacement must be a boolean.")
            }
        case .setProfileOptions:
            guard !first.isEmpty else { throw ControlRequestError.invalid("A profile identifier is required.") }
            guard let updates = try? JSONSupport.decode(Data(second.utf8)) as? [String: Any] else {
                throw ControlRequestError.invalid("Profile options must be a JSON object.")
            }
            do { _ = try SettingsStore(paths: InzonePaths()).updated(ProfileOptions(), with: updates) }
            catch { throw ControlRequestError.invalid(error.localizedDescription) }
            options = updates
        case .setDeviceField:
            guard let field = InzoneDevice.fields.first(where: { $0.name == first }),
                  field.values.contains(value) else {
                throw ControlRequestError.invalid("Unknown device field or out-of-range value: \(first)")
            }
        case .setPlaybackVolume:
            guard !first.isEmpty, (0...100).contains(value) else {
                throw ControlRequestError.invalid("A playback sink and volume from 0 to 100 are required.")
            }
        case .setHostField:
            let range = first == "mic_mute" ? 0...1 : 0...100
            guard ["game_volume", "chat_volume", "mic_volume", "mic_mute"].contains(first),
                  range.contains(value) else {
                throw ControlRequestError.invalid("Unknown host audio field or out-of-range value: \(first)")
            }
        case .setAutomationEnabled:
            guard (0...1).contains(value) else {
                throw ControlRequestError.invalid("Automation enabled must be a boolean.")
            }
        case .bindApplication:
            guard !first.isEmpty, !second.isEmpty, (-1000...1000).contains(value) else {
                throw ControlRequestError.invalid("An application, profile, and priority from -1000 to 1000 are required.")
            }
        case .createProfile, .renameProfile, .applyPreset:
            guard !first.isEmpty, !second.isEmpty else {
                throw ControlRequestError.invalid("Two nonempty string arguments are required.")
            }
        case .activateProfile, .deleteProfile, .removeApplication, .cloneProfile, .exportWindows:
            guard !first.isEmpty else { throw ControlRequestError.invalid("A nonempty argument is required.") }
        }
        self.method = method
        self.first = first
        self.second = second
        self.value = value
        self.options = options
    }
}

public enum ControlPayload {
    case json(String)
    case file(Data)
}

public struct ControlReply {
    public let payload: ControlPayload
    public let signal: String?
}

public protocol ControlBackend: AnyObject {
    func state() throws -> [String: Any]
    func hasPendingState() -> Bool
    func query(_ request: ControlRequest) throws -> ControlPayload
    func apply(_ request: ControlRequest) throws -> [String: Any]
}

extension ControlBackend {
    public func hasPendingState() -> Bool { false }
}

/// The D-Bus loop serializes requests before they reach the existing core controllers.
public final class ControlDispatcher {
    private let backend: any ControlBackend

    public init(backend: any ControlBackend) { self.backend = backend }

    private var retryStateAfter: TimeInterval?

    public func pendingState(now: TimeInterval = ProcessInfo.processInfo.systemUptime) throws -> String? {
        // Draining the observation queue consumes its change flag. Keep the
        // request pending until a complete signal payload can be assembled.
        let changed = backend.hasPendingState()
        if let deadline = retryStateAfter {
            guard now >= deadline else { return nil }
        } else if !changed {
            return nil
        }
        do {
            let payload = try JSONSupport.encode(backend.state(), pretty: false)
            retryStateAfter = nil
            return payload
        } catch {
            retryStateAfter = now + 1
            throw error
        }
    }

    public func dispatch(_ request: ControlRequest) throws -> ControlReply {
        if request.method.isQuery {
            let payload = try request.method == .getState
                ? ControlPayload.json(JSONSupport.encode(backend.state(), pretty: false))
                : backend.query(request)
            return ControlReply(payload: payload, signal: nil)
        }
        let result = try backend.apply(request)
        do {
            var state = try backend.state()
            let signal = try JSONSupport.encode(state, pretty: false)
            if result.isEmpty { return ControlReply(payload: .json(signal), signal: signal) }
            state["result"] = result
            return ControlReply(payload: .json(try JSONSupport.encode(state, pretty: false)), signal: signal)
        } catch {
            // A mutation has committed. A busy refresh must not invite a second write.
            throw ControlOperationError.outcomeUnknown("Change completed but refresh failed: \(error.localizedDescription)")
        }
    }

    public func handle(method: String, first: String = "", second: String = "", value: Int = 0) throws -> String {
        let request = try ControlRequest(method: method, first: first, second: second, value: value)
        guard case .json(let value) = try dispatch(request).payload else {
            throw ControlRequestError.invalid("This method returns a file descriptor.")
        }
        return value
    }
}

public final class LiveControlBackend: ControlBackend {
    private let paths: InzonePaths
    private let runner: any CommandRunning
    private let controller: ProfileController
    private let offline: Bool
    private let deviceSession: DeviceSession
    private let stateLock = NSRecursiveLock()
    private var deviceCache = DeviceStatusCache()
    // Versions stay constant during a service run. A nested nil records a successful check.
    private var audioStackProblem: String??

    public init(
        paths: InzonePaths = InzonePaths(), runner: any CommandRunning = SystemCommandRunner(),
        offline: Bool = false, logger: any DiagnosticLogging = DisabledDiagnosticLogger(), dspDebugLog: URL? = nil
    ) {
        self.paths = paths
        self.runner = runner
        self.controller = ProfileController(paths: paths, runner: runner, logger: logger, dspDebugLog: dspDebugLog)
        self.offline = offline
        self.deviceSession = DeviceSession { try InzoneDevice(home: paths.home, lockTimeout: $0) }
    }

    public func hasPendingState() -> Bool {
        stateLock.withLock { !offline && deviceSession.takeChange() }
    }

    public func state() throws -> [String: Any] {
        stateLock.lock()
        defer { stateLock.unlock() }
        let settings = SettingsStore(paths: paths)
        let profiles = try controller.availableProfiles().map { profile -> [String: Any] in
            // Older clients expect a numeric value even when the profile inherits its template.
            var options = settings.dictionary(profile.options)
            options["playback_frames"] = profile.gameFrames
            return ["id": profile.identifier, "name": profile.name, "template": profile.templateProfile,
                    "built_in": profile.isBuiltIn, "options": options,
                    "template_playback_frames": profile.templateFrames,
                    "playback_frames_inherited": profile.options.playbackFrames == nil]
        }
        let presets = SonyPresets(paths: paths)
        // A missing preset bank must not hide the rest of the state; the GUI then cannot preview presets.
        let presetEqualizers = SonyPresets.names.reduce(into: [String: Any]()) { gains, name in
            gains[name] = (try? presets.preset(name))?["eq"]
        }
        var activeProfile = ""
        var profileError = ""
        do { activeProfile = try controller.status() }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            activeProfile = "original"
        } catch { profileError = error.localizedDescription }
        var state: [String: Any] = [
            "version": 1,
            "supports_inactive_edits": true,
            "supports_playback_volume": true,
            "active_profile": activeProfile,
            "profile_error": profileError,
            "profiles": profiles,
            "playback_frame_choices": ProfileOptions.playbackFrameChoices,
            "presets": SonyPresets.labels,
            "preset_equalizers": presetEqualizers,
            "device": ["connected": false],
            "device_fields": InzoneDevice.fields.map { field -> [String: Any] in
                ["name": field.name, "label": field.label, "values": field.values, "labels": field.labels]
            },
            "host_levels": [String: Int](),
            "device_error": "", "audio_error": "", "automation_error": "",
            "automation_rules_error": "", "automation_status_error": "",
        ]
        var automation: [String: Any] = ["enabled": false, "rules": [[String: Any]]()]
        do {
            automation["rules"] = try AutomationStore(paths: paths).load().map { rule -> [String: Any] in
                ["app": rule.app, "profile": rule.profile, "priority": rule.priority]
            }
        } catch {
            state["automation_rules_error"] = error.localizedDescription
            state["automation_error"] = error.localizedDescription
        }
        if !offline {
            do {
                let status = try runner.run(
                    ["systemctl", "--user", "show", AutomationStore.unit, "--property=UnitFileState", "--value"],
                    input: nil, timeout: 5
                ).trimmingCharacters(in: .whitespacesAndNewlines)
                automation["enabled"] = ["enabled", "enabled-runtime"].contains(status)
            } catch {
                state["automation_status_error"] = error.localizedDescription
                if state["automation_error"] as? String == "" { state["automation_error"] = error.localizedDescription }
            }
        }
        state["automation"] = automation
        if offline {
            state["device_error"] = "Hardware access is disabled in offline mode."
            state["audio_error"] = "Audio access is disabled in offline mode."
            return state
        }
        let snapshot = deviceCache.poll { try deviceSession.status() }
        state.merge(snapshot) { _, new in new }
        do {
            var levels = try InzoneDevice.hostLevels(runner: runner)
            state["host_levels"] = levels
            if let playback = try controller.playbackVolume() {
                state["playback_sink"] = playback.sink
                levels["playback_volume"] = playback.percent
                state["host_levels"] = levels
            }
        } catch { state["audio_error"] = error.localizedDescription }
        if audioStackProblem == nil { audioStackProblem = AudioStackRequirements.problem(runner: runner) }
        if let problem = audioStackProblem ?? nil {
            let detail = state["audio_error"] as? String ?? ""
            state["audio_error"] = detail.isEmpty ? problem : problem + "\n" + detail
        }
        return state
    }

    public func query(_ request: ControlRequest) throws -> ControlPayload {
        let presets = SonyPresets(paths: paths)
        switch request.method {
        case .exportSettings:
            let settings = SettingsStore(paths: paths)
            let result = try settings.encode(settings.load())
            guard result.utf8.count <= 65536 else { throw InzoneError.message("Settings exceed 64 KiB.") }
            return .json(result)
        case .listWindows:
            let profiles = try presets.decodeWindows(request.inputs[0])
            let rows = profiles.enumerated().map { index, item -> [String: Any] in
                ["index": index + 1, "name": item.name, "surround": item.surround, "options": item.options]
            }
            return .json(try JSONSupport.encode(rows, pretty: false))
        case .exportWindows:
            return .file(try presets.encodeWindows(profile: request.first))
        case .exportWindowsCollection:
            return .file(try presets.encodeWindowsCollection(SoundProfileStore(paths: paths).load()))
        case .getPersonalizationCleanupStatus:
            return .json(try JSONSupport.encode(controller.personalizationCleanupPending(), pretty: false))
        default:
            throw ControlRequestError.invalid("Expected a read-only control method.")
        }
    }

    public func apply(_ request: ControlRequest) throws -> [String: Any] {
        let automation = AutomationStore(paths: paths)
        switch request.method {
        case .createProfile:
            let profile = try controller.createProfile(name: request.first, basedOn: request.second)
            return ["id": profile.identifier]
        case .cloneProfile:
            let profile = try controller.cloneProfile(request.first, name: request.second.isEmpty ? nil : request.second)
            return ["id": profile.identifier]
        case .renameProfile:
            try controller.renameProfile(request.first, to: request.second)
        case .deleteProfile:
            try controller.deleteProfile(request.first)
        case .bindApplication:
            try automation.edit(app: request.first, profile: request.second, priority: request.value)
        case .removeApplication:
            try automation.edit(app: request.first, profile: nil)
        case .importWindowsCollection:
            let result = try controller.importWindowsCollection(request.inputs[0], mode: .append)
            return ["imported": result.importedCount, "skipped": result.skippedCount]
        default:
            guard !offline else {
                throw InzoneError.message("This operation requires hardware and audio access. Restart the service without --offline.")
            }
            return try applyLive(request)
        }
        return [:]
    }

    private func applyLive(_ request: ControlRequest) throws -> [String: Any] {
        let presets = SonyPresets(paths: paths)
        switch request.method {
        case .activateProfile:
            try controller.activate(request.first)
        case .setProfileOptions:
            guard let options = request.options else { throw ControlRequestError.invalid("Profile options are missing.") }
            return ["effect": try controller.changeOptions(request.first, updates: options).rawValue]
        case .setDeviceField:
            try stateLock.withLock {
                _ = try deviceCache.writeAndRefresh(
                    write: { try deviceSession.setField(request.first, value: request.value) },
                    read: { try deviceSession.status() }
                )
            }
        case .setPlaybackVolume:
            try controller.setPlaybackVolume(expectedSink: request.first, percent: request.value)
        case .setHostField:
            try InzoneDevice.setHostField(request.first, value: request.value, runner: runner)
        case .applyPreset:
            let options = try presets.preset(request.second)
            return ["effect": try controller.changeOptions(request.first, updates: options).rawValue]
        case .setAutomationEnabled:
            try AutomationStore(paths: paths).service(request.value == 1 ? "enable" : "disable", runner: runner)
        case .importSettings:
            try controller.importSettings(Data(request.first.utf8))
        case .importWindows:
            let items = try presets.decodeWindows(request.inputs[0])
            guard request.value <= items.count else {
                throw ControlRequestError.invalid("The Windows profile index is outside the available range.")
            }
            let item = items[request.value - 1]
            guard item.surround == (try SettingsStore(paths: paths).resolvedProfile(request.first)).isSurround else {
                throw ControlRequestError.invalid("Windows Surround must match the destination profile's spatial processing.")
            }
            return ["effect": try controller.changeOptions(request.first, updates: item.importUpdates).rawValue]
        case .replaceWindowsCollection:
            let result = try controller.importWindowsCollection(request.inputs[0], mode: .replace)
            return ["imported": result.importedCount, "skipped": result.skippedCount]
        case .importPersonalization:
            let outcome = try controller.importPersonalizationResult(
                hki: request.inputs[0], ba: request.inputs[1], allowReplacing: request.value == 1
            )
            return ["cleanup_pending": outcome.cleanupPending]
        case .resetPersonalization:
            let outcome = try controller.resetPersonalizationResult()
            return ["removed": outcome.removed, "cleanup_pending": outcome.cleanupPending]
        case .retryPersonalizationCleanup:
            return ["cleanup_pending": try controller.retryPersonalizationCleanup()]
        default:
            throw ControlRequestError.invalid("Expected a control mutation.")
        }
        return [:]
    }
}
