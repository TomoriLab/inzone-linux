import Foundation
import XCTest
@testable import InzoneCore

final class PulseStreamParkingTests: XCTestCase {
    func testApplicationStreamsSurviveVirtualSinkReplacementWithoutMovingOtherRoutes() throws {
        let runner = ParkingRunner()
        let parking = try XCTUnwrap(PulseStreamParking.park(runner: runner))

        XCTAssertEqual(runner.parkingProperties, ["sink_properties=state.restore-props=false"])
        XCTAssertEqual(runner.inputs[101]?.sink, 50)
        XCTAssertEqual(runner.inputs[102]?.sink, 50)
        XCTAssertEqual(runner.inputs[105]?.sink, 50)
        XCTAssertEqual(runner.inputs[103]?.sink, 40)
        XCTAssertEqual(runner.inputs[104]?.sink, 20)

        runner.sinks.removeValue(forKey: 10)
        runner.sinks.removeValue(forKey: 11)
        try parking.finish(defaultSink: ProfileController.chat)

        XCTAssertEqual(runner.inputs[101]?.sink, 30)
        XCTAssertEqual(runner.inputs[102]?.sink, 20)
        XCTAssertEqual(runner.inputs[105]?.sink, 30)
        XCTAssertEqual(runner.inputs[103]?.sink, 40)
        XCTAssertEqual(runner.inputs[104]?.sink, 20)
        XCTAssertNil(runner.sinks[50])
        XCTAssertEqual(runner.unloadedModules, ["900"])
    }

    func testRollbackReparksPartiallyReleasedStreamsBeforeRestoringOldSink() throws {
        let runner = ParkingRunner()
        let parking = try XCTUnwrap(PulseStreamParking.park(
            runner: runner, previousDefaultSink: "inzone.sony-downmix"
        ))
        runner.inputs[101]?.sink = 30
        try parking.parkAgain()
        XCTAssertEqual(runner.inputs[101]?.sink, 50)

        try parking.restoreOriginalRouting()
        XCTAssertEqual(runner.inputs[101]?.sink, 10)
        XCTAssertEqual(runner.inputs[105]?.sink, 11)
        XCTAssertNil(runner.sinks[50])
    }

    func testParksOnlyTheHeadsetsProAudioStreams() throws {
        let runner = ParkingRunner()
        runner.sinks[60] = "alsa_output.usb-Sony_INZONE_H9_II-00.pro-output-1"
        runner.sinks[61] = "alsa_output.other.pro-output-1"
        runner.inputs = [201: (sink: 60, client: "701"), 202: (sink: 61, client: "702")]
        let parking = try XCTUnwrap(PulseStreamParking.park(runner: runner))
        XCTAssertEqual(runner.inputs[201]?.sink, 50)
        XCTAssertEqual(runner.inputs[202]?.sink, 61)
        try parking.restoreOriginalRouting()
        XCTAssertEqual(runner.inputs[201]?.sink, 60)
    }

    func testRollbackWaitsForPinnedChatAfterTheDefaultHasReturned() throws {
        let runner = ParkingRunner()
        runner.inputs[106] = (sink: 30, client: "506")
        let parking = try XCTUnwrap(PulseStreamParking.park(runner: runner))
        runner.sinks.removeValue(forKey: 30)
        runner.chatDelay = 2

        try parking.restoreOriginalRouting()

        XCTAssertEqual(runner.inputs[101]?.sink, 10)
        XCTAssertEqual(runner.inputs[106]?.sink, 30)
        XCTAssertEqual(runner.unloadedModules, ["900"])
    }

    func testFailedRestoreReleasesStreamsToAnAvailableDefault() throws {
        let runner = ParkingRunner()
        let parking = try XCTUnwrap(PulseStreamParking.park(runner: runner))
        runner.sinks.removeValue(forKey: 10)
        runner.defaultSink = ProfileController.game
        try parking.restoreOriginalRouting()
        XCTAssertEqual(runner.inputs[101]?.sink, 20)
        XCTAssertEqual(runner.inputs[105]?.sink, 11)
        XCTAssertNil(runner.sinks[50])
        XCTAssertEqual(runner.unloadedModules, ["900"])
    }

    func testNoManagedApplicationStreamDoesNotCreateParkingSink() throws {
        let runner = ParkingRunner()
        runner.inputs = [103: (sink: 40, client: "503"), 104: (sink: 20, client: "-")]
        XCTAssertNil(try PulseStreamParking.park(
            runner: runner, previousDefaultSink: "inzone.sony-downmix"
        ))
        XCTAssertEqual(runner.loadedModules, 0)
    }

    private final class ParkingRunner: CommandRunning, @unchecked Sendable {
        var sinks = [
            10: "inzone.sony-downmix", 11: "inzone.sony-downmix.5.1",
            20: ProfileController.game, 30: ProfileController.chat,
            40: "alsa_output.other-device",
        ]
        var inputs: [Int: (sink: Int, client: String)] = [
            101: (sink: 10, client: "501"), 102: (sink: 20, client: "502"),
            103: (sink: 40, client: "503"), 104: (sink: 20, client: "-"),
            105: (sink: 11, client: "505"),
        ]
        var defaultSink = "inzone.sony-downmix"
        var chatDelay: Int?
        var loadedModules = 0
        var parkingProperties: [String] = []
        var unloadedModules: [String] = []

        func run(_ arguments: [String], input: Data?, timeout: TimeInterval) throws -> String {
            if arguments == ["pactl", "get-default-sink"] {
                return defaultSink + "\n"
            }
            if arguments == ["pactl", "list", "short", "sinks"] {
                if let delay = chatDelay {
                    if delay == 0 { sinks[30] = ProfileController.chat }
                    chatDelay = delay - 1
                }
                return sinks.sorted { $0.key < $1.key }.map { "\($0.key)\t\($0.value)\tPipeWire\n" }.joined()
            }
            if arguments == ["pactl", "list", "short", "sink-inputs"] {
                return inputs.sorted { $0.key < $1.key }.map {
                    "\($0.key)\t\($0.value.sink)\t\($0.value.client)\tPipeWire\n"
                }.joined()
            }
            if arguments.count >= 4, arguments.prefix(3) == ["pactl", "load-module", "module-null-sink"] {
                parkingProperties = Array(arguments.dropFirst(4))
                loadedModules += 1
                sinks[50] = String(arguments[3].dropFirst("sink_name=".count))
                return "900\n"
            }
            if arguments.count == 4, arguments.prefix(2) == ["pactl", "move-sink-input"],
               let identifier = Int(arguments[2]), let sink = sinks.first(where: { $0.value == arguments[3] })?.key {
                inputs[identifier]?.sink = sink
                return ""
            }
            if arguments == ["pactl", "unload-module", "900"] {
                guard !inputs.values.contains(where: { $0.sink == 50 }) else {
                    throw InzoneError.message("The temporary sink still has active streams.")
                }
                sinks.removeValue(forKey: 50)
                unloadedModules.append("900")
                return ""
            }
            XCTFail("Unexpected command: \(arguments)")
            throw InzoneError.message("Unexpected test command.")
        }
    }
}
