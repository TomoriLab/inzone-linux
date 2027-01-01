import Foundation
import XCTest
@testable import InzoneCore
@testable import InzoneServiceCore

final class DeviceSessionTests: XCTestCase {
    private final class Device: ObservedDevice {
        let channel = AsyncStream<DeviceNotification>.makeStream()
        var current = DeviceSnapshot(
            reports: ["connection": [1], "headphone": [0, 10, 255]], watermarks: ["connection": 0, "headphone": 1]
        )
        var snapshots = 0
        var writes = 0
        var closes = 0
        var uncertain = false

        func observe() throws -> DeviceObservation {
            DeviceObservation(snapshot: try snapshotWithWatermarks(), notifications: channel.stream, startingRevision: 0)
        }

        func snapshotWithWatermarks() throws -> DeviceSnapshot {
            snapshots += 1
            return current
        }

        func setField(_ name: String, value: Int, verificationTimeout: TimeInterval) throws -> DeviceFieldReadback {
            writes += 1
            if uncertain { throw UnconfirmedDeviceWrite(message: "No reply") }
            return DeviceFieldReadback(event: "headphone", payload: Data([0, UInt8(value), 255]), watermark: 2)
        }

        func close() { closes += 1; channel.continuation.finish() }

        func notify(_ revision: UInt64, _ name: String, _ payload: [UInt8]) {
            channel.continuation.yield(DeviceNotification(
                revision: revision, eventName: name, event: name == "headphone" ? 33 : 1,
                payload: Data(payload), values: [:], status: [:]
            ))
        }
    }

    private func volume(_ session: DeviceSession) throws -> Int? {
        (try session.status()["fields"] as? [String: Int])?["headphone_volume"]
    }

    private func expectChange(_ session: DeviceSession, line: UInt = #line) {
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        while ProcessInfo.processInfo.systemUptime < deadline {
            if session.takeChange() { return }
            Thread.sleep(forTimeInterval: 0.005)
        }
        XCTFail("No device change was delivered.", line: line)
    }

    func testOneOwnerForRepeatedQueriesAndVerifiedWrites() throws {
        let device = Device()
        var waits: [TimeInterval] = []
        do {
            let session = DeviceSession { waits.append($0); return device }
            XCTAssertFalse(session.takeChange())
            for _ in 0..<100 { XCTAssertEqual(try volume(session), 10) }
            XCTAssertEqual(waits, [0])
            XCTAssertEqual(device.snapshots, 1)
            try session.setField("headphone_volume", value: 16)
            XCTAssertEqual(try volume(session), 16)
            device.notify(1, "headphone", [0, 1, 255])
            device.notify(2, "headphone", [0, 2, 255])
            device.notify(3, "headphone", [0, 19, 255])
            expectChange(session)
            XCTAssertEqual(try volume(session), 19)
            XCTAssertEqual(device.snapshots, 1)
            XCTAssertEqual(device.writes, 1)
        }
        XCTAssertEqual(device.closes, 1)
    }

    func testStaleReadbackAndPreSnapshotNotificationCannotReplaceNewerValues() {
        let device = Device()
        var snapshot = device.current
        let stale = DeviceNotification(revision: 1, eventName: "headphone", event: 33,
                                       payload: Data([0, 3, 255]), values: [:], status: [:])
        snapshot.apply(stale)
        XCTAssertEqual(snapshot.reports["headphone"], [0, 10, 255])
        snapshot.apply(DeviceFieldReadback(event: "headphone", payload: Data([0, 2, 255]), watermark: 0))
        XCTAssertEqual(snapshot.reports["headphone"], [0, 10, 255])
    }

    func testRevisionGapAndTimeLimitForceNewSnapshots() throws {
        var time: TimeInterval = 0
        let device = Device()
        let session = DeviceSession(now: { time }) { _ in device }
        XCTAssertEqual(try volume(session), 10)
        device.current = DeviceSnapshot(reports: ["connection": [1], "headphone": [0, 18, 255]],
                                        watermarks: ["headphone": 5])
        device.notify(4, "headphone", [0, 15, 255])
        expectChange(session)
        XCTAssertEqual(try volume(session), 18)
        XCTAssertEqual(device.snapshots, 2)
        time = 15
        XCTAssertFalse(session.takeChange())
        XCTAssertEqual(device.snapshots, 3)
    }

    func testWirelessDisconnectClearsFieldsAndReconnectRefreshesAllEvents() throws {
        let device = Device()
        let session = DeviceSession { _ in device }
        XCTAssertEqual(try volume(session), 10)
        device.notify(1, "connection", [0])
        expectChange(session)
        XCTAssertNil(try session.status()["fields"])
        XCTAssertEqual(try session.status()["connected"] as? Bool, false)
        XCTAssertThrowsError(try session.setField("headphone_volume", value: 20))
        XCTAssertEqual(device.writes, 0)
        device.notify(2, "connection", [1])
        expectChange(session)
        XCTAssertEqual(try volume(session), 10)
        XCTAssertEqual(device.snapshots, 2)
    }

    func testStreamEndClosesAndBacksOffBeforeReopening() throws {
        var time: TimeInterval = 0
        let first = Device()
        let second = Device()
        var opens = 0
        let session = DeviceSession(now: { time }) { _ in
            opens += 1
            if opens == 2 { throw InzoneError.message("Not ready") }
            return opens == 1 ? first : second
        }
        XCTAssertEqual(try volume(session), 10)
        first.channel.continuation.finish()
        expectChange(session)
        XCTAssertEqual(first.closes, 1)
        XCTAssertThrowsError(try session.status())
        XCTAssertEqual(opens, 1)
        time = 0.25
        XCTAssertThrowsError(try session.status())
        XCTAssertEqual(opens, 2)
        time = 0.7
        XCTAssertThrowsError(try session.status())
        XCTAssertEqual(opens, 2)
        time = 0.75
        XCTAssertEqual(try volume(session), 10)
        XCTAssertEqual(opens, 3)
    }

    func testUncertainWriteIsReconciledOnlyWithReads() throws {
        let device = Device()
        device.uncertain = true
        let session = DeviceSession { timeout in
            XCTAssertEqual(timeout, 5)
            return device
        }
        XCTAssertThrowsError(try session.setField("headphone_volume", value: 13)) {
            guard case ControlOperationError.outcomeUnknown = $0 else { return XCTFail("Expected uncertain outcome") }
        }
        XCTAssertEqual(try volume(session), 10)
        XCTAssertEqual(device.snapshots, 2)
        XCTAssertEqual(device.writes, 1)
    }
}
