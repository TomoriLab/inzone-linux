import Foundation
import InzoneCore

protocol ObservedDevice: AnyObject {
    func observe() throws -> DeviceObservation
    func snapshotWithWatermarks() throws -> DeviceSnapshot
    func setField(_ name: String, value: Int, verificationTimeout: TimeInterval) throws -> DeviceFieldReadback
    func close()
}

extension InzoneDevice: ObservedDevice {}

/// Only the stream consumer crosses threads. It never reads the backend or owns the device.
private final class NotificationInbox: @unchecked Sendable {
    struct Batch {
        var events: [DeviceNotification] = []
        var ended = false
        var lost = false
    }

    private let lock = NSLock()
    private var batch = Batch()
    private var revision: UInt64

    init(start: UInt64) { revision = start }

    func receive(_ event: DeviceNotification) {
        lock.withLock {
            if event.revision != revision &+ 1 || batch.events.count >= 256 {
                batch.lost = true
                batch.events.removeAll(keepingCapacity: true)
            }
            revision = event.revision
            batch.events.append(event)
        }
    }

    func finish() { lock.withLock { batch.ended = true } }

    func drain() -> Batch {
        lock.withLock {
            defer { batch = Batch() }
            return batch
        }
    }
}

/// All operations on the device and snapshot run on the service loop. Each new
/// connection gets a separate inbox so a late disconnect cannot close its successor.
final class DeviceSession {
    private let open: (TimeInterval) throws -> any ObservedDevice
    private let now: () -> TimeInterval
    private var device: (any ObservedDevice)?
    private var inbox: NotificationInbox?
    private var reader: Task<Void, Never>?
    private var snapshot: DeviceSnapshot?
    private var lastFailure: Error?
    private var nextRefresh: TimeInterval = 0
    private var retryDelay: TimeInterval = 0.25
    private var partialDelay: TimeInterval = 2
    private var started = false
    private var pending = false

    init(
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        open: @escaping (TimeInterval) throws -> any ObservedDevice
    ) {
        self.now = now
        self.open = open
    }

    deinit { disconnect() }

    private func disconnect() {
        reader?.cancel()
        reader = nil
        inbox = nil
        device?.close()
        device = nil
        snapshot = nil
        partialDelay = 2
    }

    private func connect(wait: TimeInterval) throws {
        let newDevice = try open(wait)
        let observation: DeviceObservation
        do { observation = try newDevice.observe() }
        catch { newDevice.close(); throw error }
        let queue = NotificationInbox(start: observation.startingRevision)
        device = newDevice
        snapshot = observation.snapshot
        inbox = queue
        let stream = observation.notifications
        reader = Task.detached {
            for await event in stream {
                if Task.isCancelled { return }
                queue.receive(event)
            }
            queue.finish()
        }
    }

    private func update(wait: TimeInterval = 0) {
        let before = snapshot?.reports
        let incompleteBefore = snapshot?.incompleteReports
        let errorBefore = lastFailure?.localizedDescription
        let wasStarted = started
        started = true
        defer {
            if wasStarted && (before != snapshot?.reports || incompleteBefore != snapshot?.incompleteReports
                             || errorBefore != lastFailure?.localizedDescription) {
                pending = true
            }
        }
        do {
            if let device, let inbox {
                let batch = inbox.drain()
                if batch.ended {
                    // An explicit edit may open the replacement before its first
                    // background poll. No SET has been sent at this point.
                    guard wait > 0 else { throw InzoneError.message("H9 II USB device disconnected.") }
                    disconnect()
                    try connect(wait: wait)
                } else {
                    var refresh = batch.lost || now() >= nextRefresh
                    var continuous = !batch.lost
                    for event in batch.events {
                        guard snapshot?.shouldApply(event) == true else { continue }
                        if event.eventName == "connection" {
                            continuous = false
                            if event.payload.first == 1 {
                                refresh = true
                            } else {
                                nextRefresh = min(nextRefresh, now() + 2)
                            }
                        }
                        snapshot?.apply(event)
                    }
                    guard refresh else { return }
                    var updated = try device.snapshotWithWatermarks()
                    if continuous, let snapshot { updated.retainMissingReports(from: snapshot) }
                    else { partialDelay = 2 }
                    snapshot = updated
                }
            } else {
                guard wait > 0 || now() >= nextRefresh else { return }
                try connect(wait: wait)
            }
            lastFailure = nil
            retryDelay = 0.25
            // Do not turn an unsupported report into a tight polling loop.
            if let snapshot, snapshot.connected, !snapshot.incompleteReports.isEmpty {
                nextRefresh = now() + partialDelay
                partialDelay = min(15, partialDelay * 2)
            } else {
                partialDelay = 2
                nextRefresh = now() + (snapshot?.connected == true ? 15 : 2)
            }
        } catch {
            disconnect()
            lastFailure = error
            nextRefresh = now() + retryDelay
            retryDelay = min(5, retryDelay * 2)
        }
    }

    func status() throws -> [String: Any] {
        update()
        if let lastFailure { throw lastFailure }
        guard let snapshot else { throw InzoneError.message("H9 II status is unavailable.") }
        return snapshot.status
    }

    func takeChange() -> Bool {
        guard started else { return false }
        update()
        defer { pending = false }
        return pending
    }

    func setField(_ name: String, value: Int) throws {
        update(wait: 5)
        if let busy = lastFailure as? FileLock.Busy { throw busy }
        guard let device, snapshot?.connected == true else {
            throw ControlOperationError.deviceUnavailable(lastFailure?.localizedDescription ?? "The headset is disconnected.")
        }
        do {
            let readback = try device.setField(name, value: value, verificationTimeout: 1.5)
            snapshot?.apply(readback)
        } catch let failure as UnconfirmedDeviceWrite {
            // The headset may have applied the SET. Reconcile with GETs and never replay it.
            nextRefresh = 0
            throw ControlOperationError.outcomeUnknown(failure.localizedDescription)
        } catch {
            nextRefresh = 0
            throw error
        }
    }
}
