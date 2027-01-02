import CSystemd

@c(inzone_dbus_call)
public func call(
    _ method: CString?, _ first: CString?, _ second: CString?, _ value: Int32,
    _ response: StringOutput?, _ errorMessage: StringOutput?
) -> Int32 {
    callNamed(method, first, second, value, response, nil, errorMessage)
}

@c(inzone_dbus_call_named)
public func callNamed(
    _ method: CString?, _ first: CString?, _ second: CString?, _ value: Int32,
    _ response: StringOutput?, _ errorName: StringOutput?, _ errorMessage: StringOutput?
) -> Int32 {
    callFull(method, first, second, value, -1, -1, response, nil, errorName, errorMessage)
}

@c(inzone_dbus_call_full)
public func callFull(
    _ method: CString?, _ first: CString?, _ second: CString?, _ value: Int32,
    _ fd1: Int32, _ fd2: Int32, _ response: StringOutput?, _ output: UnsafeMutablePointer<Int32>?,
    _ errorName: StringOutput?, _ errorMessage: StringOutput?
) -> Int32 {
    response?.pointee = nil
    output?.pointee = -1
    errorName?.pointee = nil
    errorMessage?.pointee = nil
    guard let method, let signature = signature(for: method) else {
        return failure(-EINVAL, cString("Unknown D-Bus method."), to: errorMessage)
    }
    guard signature.returnsFile ? output != nil : response != nil else {
        return failure(-EINVAL, cString("Missing D-Bus reply storage."), to: errorMessage)
    }

    var bus: OpaquePointer?
    var request: OpaquePointer?
    var reply: OpaquePointer?
    var error = sd_bus_error()
    defer {
        sd_bus_error_free(&error)
        _ = sd_bus_message_unref(request)
        _ = sd_bus_message_unref(reply)
        _ = sd_bus_flush_close_unref(bus)
    }
    var status = sd_bus_open_user(&bus)
    if status < 0 { return failure(status, nil, to: errorMessage) }
    status = sd_bus_message_new_method_call(
        bus, &request, ControlBus.name, ControlBus.path, ControlBus.interface, cString(signature.wireName)
    )
    if status < 0 { return failure(status, nil, to: errorMessage) }
    var argument = value
    var input = fd1
    var text = first
    for index in 0..<signature.input.utf8CodeUnitCount {
        let type = CChar(signature.input.utf8Start[index])
        switch Int(type) {
        case SD_BUS_TYPE_STRING:
            status = sd_bus_message_append_basic(request, type, text ?? cString(""))
            text = second
        case SD_BUS_TYPE_UNIX_FD:
            guard input >= 0 else { return failure(-EINVAL, cString("Missing file descriptor."), to: errorMessage) }
            status = sd_bus_message_append_basic(request, type, &input)
            input = fd2
        case SD_BUS_TYPE_BOOLEAN, SD_BUS_TYPE_INT32:
            if Int(type) == SD_BUS_TYPE_BOOLEAN { argument = argument == 0 ? 0 : 1 }
            status = sd_bus_message_append_basic(request, type, &argument)
        default:
            return failure(-EINVAL, cString("Unsupported method signature."), to: errorMessage)
        }
        if status < 0 { return failure(status, nil, to: errorMessage) }
    }
    status = sd_bus_call(bus, request, 90_000_000, &error, &reply)
    if status < 0 {
        if let name = error.name {
            errorName?.pointee = strdup(name)
        } else {
            errorName?.pointee = strdup("dev.zeroday0619.Error.TransportFailure")
        }
        return failure(status, error.message, to: errorMessage)
    }
    var decoded = false
    defer {
        if !decoded { errorName?.pointee = strdup("dev.zeroday0619.Error.InvalidReply") }
    }
    guard sd_bus_message_has_signature(reply, cString(signature.output)) > 0 else {
        return failure(-EBADMSG, cString("Unexpected D-Bus reply signature."), to: errorMessage)
    }
    if signature.returnsFile {
        var borrowed: Int32 = -1
        guard sd_bus_message_read_basic(reply, CChar(SD_BUS_TYPE_UNIX_FD), &borrowed) > 0, borrowed >= 0 else {
            return failure(-EBADMSG, nil, to: errorMessage)
        }
        let fd = inzone_fcntl(borrowed, F_DUPFD_CLOEXEC, 3)
        guard fd >= 0 else { return failure(-inzone_errno_location().pointee, nil, to: errorMessage) }
        output?.pointee = fd
    } else {
        var json: CString?
        guard sd_bus_message_read_basic(reply, CChar(SD_BUS_TYPE_STRING), &json) > 0, let json else {
            return failure(-EBADMSG, nil, to: errorMessage)
        }
        guard let copy = strdup(json) else { return failure(-ENOMEM, nil, to: errorMessage) }
        response?.pointee = copy
    }
    decoded = true
    return 0
}
