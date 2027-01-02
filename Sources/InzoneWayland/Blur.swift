import CWayland

public typealias Repaint = @convention(c) (UnsafeMutableRawPointer?) -> Void

// Qt creates and destroys effects on the GUI thread. Protocol descriptors have
// process lifetime because Wayland can still have events queued for a retired proxy.
nonisolated(unsafe) private var descriptors: UnsafePointer<wl_interface>?

// Use Wayland's storage for registry names. The embedded library has no
// dependency on the host Swift runtime. The owning Blur releases both lists.
private struct GlobalIDs {
    private var storage = wl_array()

    init() { wl_array_init(&storage) }

    var first: UInt32? {
        guard storage.size > 0 else { return nil }
        return storage.data?.load(as: UInt32.self)
    }

    mutating func append(_ name: UInt32) {
        let slot = wl_array_add(&storage, MemoryLayout<UInt32>.stride)
        slot?.storeBytes(of: name, as: UInt32.self)
    }

    mutating func remove(_ name: UInt32) {
        guard let data = storage.data else { return }
        let stride = MemoryLayout<UInt32>.stride
        let ids = data.assumingMemoryBound(to: UInt32.self)
        for index in 0..<(storage.size / stride) where ids[index] == name {
            storage.size -= stride
            memmove(ids + index, ids + index + 1, storage.size - index * stride)
            return
        }
    }

    mutating func release() { wl_array_release(&storage) }
}

private struct Blur {
    let registry: OpaquePointer
    let compositor: OpaquePointer
    let interfaces: UnsafePointer<wl_interface>
    let owner: UnsafeMutableRawPointer?
    let repaint: Repaint
    var surface: OpaquePointer?
    var manager: OpaquePointer?
    var kdeManager: OpaquePointer?
    var effect: OpaquePointer?
    // A compositor may advertise a replacement before removing the old global.
    var standardIDs = GlobalIDs()
    var legacyIDs = GlobalIDs()
    var managerID: UInt32 = 0
    var kdeID: UInt32 = 0
    var enabled = false
    var supportsBlur = false
    var legacy = false

    mutating func release(unset: Bool) {
        guard let effect else { return }
        if legacy && unset, let kdeManager, let surface {
            var arg = wl_argument(o: surface)
            send(kdeManager, OrgKdeKwinBlurManager.requestUnset, arguments: &arg)
        }
        let destroy = legacy ? OrgKdeKwinBlur.requestRelease : ExtBackgroundEffectSurfaceV1.requestDestroy
        send(effect, destroy, destroy: true)
        self.effect = nil
    }

    mutating func update(removedEffect: Bool = false) {
        let standard = manager != nil && supportsBlur
        let useKDE = manager == nil && kdeManager != nil
        guard enabled, let surface, standard || useKDE else {
            if removedEffect || effect != nil {
                release(unset: true)
                repaint(owner)
            }
            return
        }
        if effect != nil, legacy == useKDE { return }
        release(unset: true)
        legacy = useKDE
        guard let selected = useKDE ? kdeManager : manager else { return }
        let target = useKDE ? OrgKdeKwinBlur.index : ExtBackgroundEffectSurfaceV1.index
        let create = useKDE ? OrgKdeKwinBlurManager.requestCreate : ExtBackgroundEffectManagerV1.requestGetBackgroundEffect
        var args: InlineArray<2, wl_argument> = [.init(o: nil), .init(o: surface)]
        effect = withUnsafeMutablePointer(to: &args) { pointer in
            pointer.withMemoryRebound(to: wl_argument.self, capacity: 2) {
                wl_proxy_marshal_array_flags(selected, create, interfaces + target, 1, 0, $0)
            }
        }
        guard let effect else {
            if removedEffect { repaint(owner) }
            return
        }
        if useKDE {
            // An empty KDE region covers the whole surface.
            var area = wl_argument(o: nil)
            send(effect, OrgKdeKwinBlur.requestSetRegion, arguments: &area)
            send(effect, OrgKdeKwinBlur.requestCommit)
        } else if let region = wl_compositor_create_region(compositor) {
            // The compositor clips this region to the current surface, including after a resize.
            wl_region_add(region, 0, 0, Int32.max, Int32.max)
            var area = wl_argument(o: region)
            send(effect, ExtBackgroundEffectSurfaceV1.requestSetBlurRegion, arguments: &area)
            wl_region_destroy(region)
        } else {
            release(unset: false)
        }
        repaint(owner)
    }

    mutating func removed(_ name: UInt32) {
        standardIDs.remove(name)
        legacyIDs.remove(name)
        if name == managerID, let manager {
            release(unset: false)
            send(manager, ExtBackgroundEffectManagerV1.requestDestroy, destroy: true)
            self.manager = nil
            managerID = 0
            supportsBlur = false
        } else if name == kdeID, let kdeManager {
            if legacy { release(unset: false) }
            wl_proxy_destroy(kdeManager)
            self.kdeManager = nil
            kdeID = 0
        }
    }
}

private func send(
    _ proxy: OpaquePointer, _ opcode: UInt32, destroy: Bool = false,
    arguments: UnsafeMutablePointer<wl_argument>? = nil
) {
    _ = wl_proxy_marshal_array_flags(proxy, opcode, nil, 1, destroy ? UInt32(WL_MARSHAL_FLAG_DESTROY) : 0, arguments)
}

private func capabilityEvent(
    _ data: UnsafeRawPointer?, _ target: UnsafeMutableRawPointer?, _ opcode: UInt32,
    _ message: UnsafePointer<wl_message>?, _ args: UnsafeMutablePointer<wl_argument>?
) -> Int32 {
    guard let data, let args, opcode == ExtBackgroundEffectManagerV1.eventCapabilities else { return 0 }
    let context = UnsafeMutableRawPointer(mutating: data).assumingMemoryBound(to: Blur.self)
    context.pointee.supportsBlur = args[0].u & ExtBackgroundEffectManagerV1.capabilityBlur != 0
    context.pointee.update()
    return 0
}

private func registryEvent(
    _ data: UnsafeRawPointer?, _ target: UnsafeMutableRawPointer?, _ opcode: UInt32,
    _ message: UnsafePointer<wl_message>?, _ args: UnsafeMutablePointer<wl_argument>?
) -> Int32 {
    guard let data, let args else { return 0 }
    let context = UnsafeMutableRawPointer(mutating: data).assumingMemoryBound(to: Blur.self)
    let name = args[0].u
    let standard = context.pointee.interfaces + ExtBackgroundEffectManagerV1.index
    let kde = context.pointee.interfaces + OrgKdeKwinBlurManager.index
    let hadEffect = context.pointee.effect != nil
    if opcode == 1 {
        context.pointee.removed(name)
    } else if opcode == 0, let interface = args[1].s, args[2].u >= 1 {
        if strcmp(interface, standard.pointee.name) == 0 {
            context.pointee.standardIDs.append(name)
        } else if strcmp(interface, kde.pointee.name) == 0 {
            context.pointee.legacyIDs.append(name)
        } else { return 0 }
    } else { return 0 }

    let removedEffect = hadEffect && context.pointee.effect == nil
    if context.pointee.manager == nil, let next = context.pointee.standardIDs.first,
       let bound = wl_registry_bind(context.pointee.registry, next, standard, 1) {
        let proxy = OpaquePointer(bound)
        if wl_proxy_add_dispatcher(proxy, capabilityEvent, data, nil) == 0 {
            context.pointee.manager = proxy
            context.pointee.managerID = next
        } else {
            send(proxy, ExtBackgroundEffectManagerV1.requestDestroy, destroy: true)
        }
    }
    if context.pointee.kdeManager == nil, let next = context.pointee.legacyIDs.first,
       let bound = wl_registry_bind(context.pointee.registry, next, kde, 1) {
        context.pointee.kdeManager = OpaquePointer(bound)
        context.pointee.kdeID = next
    }
    // Effect removal is double-buffered. A fallback creates its own repaint.
    context.pointee.update(removedEffect: removedEffect)
    return 0
}

@c(inzone_blur_create)
public func createBlur(
    _ display: OpaquePointer?, _ compositor: OpaquePointer?,
    _ surfaceType: UnsafePointer<wl_interface>?, _ regionType: UnsafePointer<wl_interface>?,
    _ owner: UnsafeMutableRawPointer?, _ repaint: Repaint?
) -> UnsafeMutableRawPointer? {
    guard let display, let compositor, let surfaceType, let regionType, let repaint else { return nil }
    if descriptors == nil { descriptors = makeInterfaces(surfaceType, regionType) }
    guard let descriptors, let storage = malloc(MemoryLayout<Blur>.stride) else { return nil }
    guard let registry = wl_display_get_registry(display) else { free(storage); return nil }
    let context = storage.bindMemory(to: Blur.self, capacity: 1)
    context.initialize(to: Blur(registry: registry, compositor: compositor, interfaces: descriptors,
                                owner: owner, repaint: repaint))
    guard wl_proxy_add_dispatcher(registry, registryEvent, storage, nil) == 0 else {
        destroyBlur(storage)
        return nil
    }
    return storage
}

@c(inzone_blur_update)
public func updateBlur(_ data: UnsafeMutableRawPointer?, _ surface: OpaquePointer?, _ enabled: Bool) {
    guard let context = data?.assumingMemoryBound(to: Blur.self) else { return }
    if surface != context.pointee.surface {
        context.pointee.release(unset: true)
        context.pointee.surface = surface
    }
    context.pointee.enabled = enabled
    context.pointee.update()
}

@c(inzone_blur_surface_destroyed)
public func surfaceDestroyed(_ data: UnsafeMutableRawPointer?) {
    guard let context = data?.assumingMemoryBound(to: Blur.self) else { return }
    context.pointee.surface = nil
    context.pointee.release(unset: false)
}

@c(inzone_blur_destroy)
public func destroyBlur(_ data: UnsafeMutableRawPointer?) {
    guard let data else { return }
    let context = data.assumingMemoryBound(to: Blur.self)
    context.pointee.release(unset: true)
    if let manager = context.pointee.manager {
        send(manager, ExtBackgroundEffectManagerV1.requestDestroy, destroy: true)
    }
    if let kde = context.pointee.kdeManager { wl_proxy_destroy(kde) }
    context.pointee.standardIDs.release()
    context.pointee.legacyIDs.release()
    wl_registry_destroy(context.pointee.registry)
    context.deinitialize(count: 1)
    free(data)
}
