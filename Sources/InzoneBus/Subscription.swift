import CSystemd

private struct StateSubscription {
    var bus: OpaquePointer?
    var slot: OpaquePointer?
    var changed = false
}

private func receiveChange(
    _ message: OpaquePointer?, _ data: UnsafeMutableRawPointer?, _ error: UnsafeMutablePointer<sd_bus_error>?
) -> Int32 {
    guard let message, let data, sd_bus_message_has_signature(message, "s") > 0 else { return 0 }
    data.assumingMemoryBound(to: StateSubscription.self).pointee.changed = true
    return 1
}

@c(inzone_dbus_subscribe)
public func subscribe() -> UnsafeMutableRawPointer? {
    guard let storage = malloc(MemoryLayout<StateSubscription>.stride) else { return nil }
    let context = storage.bindMemory(to: StateSubscription.self, capacity: 1)
    context.initialize(to: StateSubscription())
    guard sd_bus_open_user(&context.pointee.bus) >= 0,
          sd_bus_match_signal(context.pointee.bus, &context.pointee.slot, ControlBus.name, ControlBus.path,
                              ControlBus.interface, ControlBus.signal, receiveChange, storage) >= 0 else {
        unsubscribe(storage)
        return nil
    }
    return storage
}

@c(inzone_dbus_poll_changes)
public func pollChanges(_ storage: UnsafeMutableRawPointer?) -> Int32 {
    guard let storage else { return -EINVAL }
    let context = storage.assumingMemoryBound(to: StateSubscription.self)
    // Bound each pass so a burst of notifications cannot starve an interactive request.
    for _ in 0..<64 {
        let result = sd_bus_process(context.pointee.bus, nil)
        if result < 0 { return result }
        if result == 0 { break }
    }
    let changed = context.pointee.changed
    context.pointee.changed = false
    return changed ? 1 : 0
}

@c(inzone_dbus_unsubscribe)
public func unsubscribe(_ storage: UnsafeMutableRawPointer?) {
    guard let storage else { return }
    let context = storage.assumingMemoryBound(to: StateSubscription.self)
    _ = sd_bus_slot_unref(context.pointee.slot)
    _ = sd_bus_flush_close_unref(context.pointee.bus)
    context.deinitialize(count: 1)
    free(storage)
}
