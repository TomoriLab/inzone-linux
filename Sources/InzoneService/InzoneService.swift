import CInzoneDBus
import Foundation
import Glibc
import InzoneCore
import InzoneServiceCore

private func readInput(_ fd: Int32) throws -> Data {
    var bytes: UnsafeMutableRawPointer?
    var length = 0
    let status = inzone_dbus_copy_file(fd, 16 * 1024 * 1024, &bytes, &length)
    guard status >= 0, let bytes else {
        throw ControlRequestError.invalid("Expected a readable regular file of at most 16 MiB.")
    }
    return Data(bytesNoCopy: bytes, count: length, deallocator: .free)
}

private func handleRequest(
    _ method: UnsafePointer<CChar>?, _ first: UnsafePointer<CChar>?, _ second: UnsafePointer<CChar>?,
    _ value: Int32, _ fd1: Int32, _ fd2: Int32, _ response: UnsafeMutablePointer<inzone_dbus_result>?,
    _ context: UnsafeMutableRawPointer?
) -> Int32 {
    guard let method, let context, let response else { return 1 }
    let dispatcher = Unmanaged<ControlDispatcher>.fromOpaque(context).takeUnretainedValue()
    do {
        let request = try ControlRequest(
            method: String(cString: method), first: first.map { String(cString: $0) } ?? "",
            second: second.map { String(cString: $0) } ?? "", value: Int(value),
            inputs: [fd1, fd2].filter { $0 >= 0 }.map(readInput)
        )
        let result = try dispatcher.dispatch(request)
        if let signal = result.signal {
            response.pointee.state = strdup(signal)
            guard response.pointee.state != nil else { return 5 }
        }
        switch result.payload {
        case .json(let text):
            response.pointee.json = strdup(text)
            guard response.pointee.json != nil else { return result.signal == nil ? 2 : 5 }
        case .file(let data):
            let fd = data.withUnsafeBytes { inzone_dbus_data_file($0.baseAddress, $0.count) }
            guard fd >= 0 else { throw InzoneError.message("Could not create an export descriptor.") }
            response.pointee.fd = fd
        }
        return 0
    } catch {
        response.pointee.error = strdup(error.localizedDescription)
        if let busy = error as? FileLock.Busy, ["device.lock", "switch.lock"].contains(busy.name) { return 3 }
        if let failure = error as? ControlOperationError {
            switch failure {
            case .deviceUnavailable: return 4
            case .outcomeUnknown: return 5
            }
        }
        return error is ControlRequestError ? 1 : 2
    }
}

private func pendingState(_ context: UnsafeMutableRawPointer?) -> UnsafeMutablePointer<CChar>? {
    guard let context else { return nil }
    let dispatcher = Unmanaged<ControlDispatcher>.fromOpaque(context).takeUnretainedValue()
    guard let state = try? dispatcher.pendingState() else { return nil }
    return strdup(state)
}

@main
struct InzoneControlService {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments == ["--help"] {
            print("Usage: inzone-service [--offline]\nServe INZONE controls on the session D-Bus.\n--offline disables hardware and audio operations for isolated diagnostics.")
            return
        }
        guard arguments.isEmpty || arguments == ["--offline"] else {
            FileHandle.standardError.write(Data("Usage: inzone-service [--offline]\n".utf8))
            exit(2)
        }
        let debug = ProcessInfo.processInfo.environment["INZONE_DEBUG"] == "1"
        let paths = InzonePaths()
        let logger: any DiagnosticLogging
        do {
            logger = debug ? try DiagnosticLogger(file: paths.debugLog) : DisabledDiagnosticLogger()
        } catch {
            FileHandle.standardError.write(Data("Could not open the service debug log.\n".utf8))
            exit(1)
        }
        let dispatcher = ControlDispatcher(backend: LiveControlBackend(
            paths: paths, runner: SystemCommandRunner(logger: logger), offline: arguments == ["--offline"],
            logger: logger, dspDebugLog: debug ? paths.debugLog : nil
        ))
        var errorMessage: UnsafeMutablePointer<CChar>?
        let result = withExtendedLifetime(dispatcher) {
            inzone_dbus_serve_observing(
                handleRequest, pendingState, Unmanaged.passUnretained(dispatcher).toOpaque(), &errorMessage
            )
        }
        defer { inzone_dbus_free(errorMessage) }
        if result < 0 {
            let message = errorMessage.map { String(cString: $0) } ?? "D-Bus service failed."
            FileHandle.standardError.write(Data((message + "\n").utf8))
            exit(1)
        }
    }
}
