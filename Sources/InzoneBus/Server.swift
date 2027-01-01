import CInzoneDBus
import CSystemd

private struct ServiceContext {
    let handler: inzone_dbus_handler
    let data: UnsafeMutableRawPointer?
}

private func sendReply(_ message: OpaquePointer, json: CString?, fd: Int32 = -1) -> Int32 {
    var reply: OpaquePointer?
    defer { _ = sd_bus_message_unref(reply) }
    var status = sd_bus_message_new_method_return(message, &reply)
    guard status >= 0 else { return status }
    if fd >= 0 {
        var descriptor = fd
        status = sd_bus_message_append_basic(reply, CChar(SD_BUS_TYPE_UNIX_FD), &descriptor)
    } else if let json {
        status = sd_bus_message_append_basic(reply, CChar(SD_BUS_TYPE_STRING), json)
    } else {
        return -EBADMSG
    }
    guard status >= 0 else { return status }
    return sd_bus_send(nil, reply, nil)
}

@discardableResult
func emitState(_ bus: OpaquePointer?, _ json: CString) -> Int32 {
    var message: OpaquePointer?
    defer { _ = sd_bus_message_unref(message) }
    var status = sd_bus_message_new_signal(bus, &message, ControlBus.path, ControlBus.interface, ControlBus.signal)
    guard status >= 0 else { return status }
    status = sd_bus_message_append_basic(message, CChar(SD_BUS_TYPE_STRING), json)
    guard status >= 0 else { return status }
    return sd_bus_send(bus, message, nil)
}

private func errorName(_ code: Int32) -> CString {
    switch code {
    case 1: cString("dev.zeroday0619.Error.InvalidRequest")
    case 3: cString("dev.zeroday0619.Error.Busy")
    case 4: cString("dev.zeroday0619.Error.DeviceUnavailable")
    case 5: cString("dev.zeroday0619.Error.OutcomeUnknown")
    default: cString("dev.zeroday0619.Error.OperationFailed")
    }
}

private func sendProperties(_ message: OpaquePointer, _ error: UnsafeMutablePointer<sd_bus_error>?) -> Int32 {
    var name: CString?
    guard sd_bus_message_has_signature(message, "s") > 0,
          sd_bus_message_read_basic(message, CChar(SD_BUS_TYPE_STRING), &name) > 0, let name else {
        return sd_bus_error_set(error, "org.freedesktop.DBus.Error.InvalidArgs", "Expected an interface name.")
    }
    guard strcmp(name, ControlBus.interface) == 0 else {
        return sd_bus_error_set(error, "org.freedesktop.DBus.Error.UnknownInterface", "Unknown interface.")
    }
    // Control1 has methods and signals but no properties. Generic proxies
    // still enumerate its properties when they connect.
    var reply: OpaquePointer?
    defer { _ = sd_bus_message_unref(reply) }
    var status = sd_bus_message_new_method_return(message, &reply)
    guard status >= 0 else { return status }
    status = sd_bus_message_open_container(reply, CChar(SD_BUS_TYPE_ARRAY), "{sv}")
    guard status >= 0 else { return status }
    status = sd_bus_message_close_container(reply)
    guard status >= 0 else { return status }
    return sd_bus_send(nil, reply, nil)
}

private func handleRequest(
    _ message: OpaquePointer?, _ opaque: UnsafeMutableRawPointer?, _ error: UnsafeMutablePointer<sd_bus_error>?
) -> Int32 {
    guard let message, let opaque else { return -EINVAL }
    if sd_bus_message_is_method_call(message, "org.freedesktop.DBus.Introspectable", "Introspect") > 0 {
        guard sd_bus_message_is_empty(message) > 0 else { return -EINVAL }
        guard let xml = introspection() else { return -ENOMEM }
        defer { free(xml) }
        return sendReply(message, json: CString(xml))
    }
    if sd_bus_message_is_method_call(message, "org.freedesktop.DBus.Properties", "GetAll") > 0 {
        return sendProperties(message, error)
    }
    guard sd_bus_message_is_method_call(message, ControlBus.interface, nil) > 0,
          let method = sd_bus_message_get_member(message), let signature = signature(for: method) else { return 0 }
    guard sd_bus_message_has_signature(message, cString(signature.input)) > 0 else {
        return sd_bus_error_set(error, "org.freedesktop.DBus.Error.InvalidArgs", "Unexpected method signature.")
    }
    let context = opaque.assumingMemoryBound(to: ServiceContext.self).pointee
    var first: CString?
    var second: CString?
    var value: Int32 = 0
    var fd1: Int32 = -1
    var fd2: Int32 = -1
    for index in 0..<signature.input.utf8CodeUnitCount {
        let type = CChar(signature.input.utf8Start[index])
        let status: Int32
        switch Int(type) {
        case SD_BUS_TYPE_STRING:
            if first == nil { status = sd_bus_message_read_basic(message, type, &first) }
            else { status = sd_bus_message_read_basic(message, type, &second) }
        case SD_BUS_TYPE_UNIX_FD:
            if fd1 < 0 { status = sd_bus_message_read_basic(message, type, &fd1) }
            else { status = sd_bus_message_read_basic(message, type, &fd2) }
        case SD_BUS_TYPE_BOOLEAN, SD_BUS_TYPE_INT32:
            status = sd_bus_message_read_basic(message, type, &value)
        default:
            return -EINVAL
        }
        guard status > 0 else { return status < 0 ? status : -EBADMSG }
    }

    var reply = inzone_dbus_result(json: nil, state: nil, error: nil, fd: -1)
    defer {
        free(reply.json)
        free(reply.state)
        free(reply.error)
        if reply.fd >= 0 { _ = close(reply.fd) }
    }
    let code = context.handler(cString(signature.operation), first, second, value, fd1, fd2, &reply, context.data)
    guard code == 0 else {
        return sd_bus_error_set(error, errorName(code), reply.error.map { CString($0) } ?? cString("The operation failed."))
    }
    guard signature.returnsFile == (reply.fd >= 0) else { return -EBADMSG }
    let sent = sendReply(message, json: reply.json.map { CString($0) }, fd: reply.fd)
    if let state = reply.state { emitState(sd_bus_message_get_bus(message), state) }
    return sent
}

nonisolated(unsafe) private var stopping: sig_atomic_t = 0

private func stopService(_ number: Int32) {
    stopping = 1
}

@c(inzone_dbus_serve)
public func serve(
    _ handler: inzone_dbus_handler?, _ data: UnsafeMutableRawPointer?, _ errorMessage: StringOutput?
) -> Int32 {
    serveObserving(handler, nil, data, errorMessage)
}

@c(inzone_dbus_serve_observing)
public func serveObserving(
    _ handler: inzone_dbus_handler?, _ pending: inzone_dbus_pending_state?,
    _ data: UnsafeMutableRawPointer?, _ errorMessage: StringOutput?
) -> Int32 {
    errorMessage?.pointee = nil
    guard let handler else { return failure(-EINVAL, cString("A request handler is required."), to: errorMessage) }
    var service = ServiceContext(handler: handler, data: data)
    return withUnsafeMutablePointer(to: &service) { context in
        var bus: OpaquePointer?
        var slot: OpaquePointer?
        defer {
            _ = sd_bus_slot_unref(slot)
            _ = sd_bus_flush_close_unref(bus)
        }
        var status = sd_bus_open_user(&bus)
        if status < 0 { return failure(status, nil, to: errorMessage) }
        status = sd_bus_add_object(bus, &slot, ControlBus.path, handleRequest, context)
        if status < 0 { return failure(status, nil, to: errorMessage) }
        status = sd_bus_request_name(bus, ControlBus.name, 0)
        if status < 0 { return failure(status, nil, to: errorMessage) }
        stopping = 0
        let previousTerm = signal(SIGTERM, stopService)
        let previousInterrupt = signal(SIGINT, stopService)
        defer {
            _ = signal(SIGTERM, previousTerm)
            _ = signal(SIGINT, previousInterrupt)
        }
        while stopping == 0 {
            if let state = pending?(data) {
                emitState(bus, state)
                free(state)
            }
            status = sd_bus_process(bus, nil)
            if status == 0 { status = sd_bus_wait(bus, pending == nil ? 1_000_000 : 200_000) }
            if status < 0 && status != -EINTR { return failure(status, nil, to: errorMessage) }
        }
        return 0
    }
}
