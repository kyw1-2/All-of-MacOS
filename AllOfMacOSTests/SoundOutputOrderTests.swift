import AOMCore
import CoreAudio
import XCTest
@testable import AllOfMacOS

/// 9.4: where sound goes when devices come and go.
final class SoundOutputOrderTests: XCTestCase {
    func testOnlyMissingSoundOrderCanBeSeededFromScratch() throws {
        typealias Service = SoundOutputOrderService
        XCTAssertEqual(Service.load(nil), [])
        XCTAssertNil(Service.load("broken"))
        XCTAssertNil(Service.load(Data([0])))
        let row = Service.Row(uid: "usb", name: "Desk", kind: 1, isNever: true)
        XCTAssertNil(Service.load(try JSONEncoder().encode([row, row])))
        XCTAssertEqual(Service.load(try JSONEncoder().encode([row])), [row])
    }

    private let order = ["airpods", "usb", "mac", "tv"]
    private func outputs(_ uids: String...) -> [SoundOutputOrder.Output] { uids.map { .init(uid: $0, isAirPlay: $0 == "homepod") } }

    func testNothingMovesWhenItIsTurnedOn() {
        let plan = SoundOutputOrder(outputs: outputs("mac", "usb"), current: "mac")
        XCTAssertNil(plan.wanted(order: order, never: []))
    }

    func testWhatIsHigherTakesTheSoundAndGivesItBack() {
        var plan = SoundOutputOrder(outputs: outputs("mac"), current: "mac")
        plan.changed(outputs: outputs("mac", "airpods"), current: "mac", order: order, at: 10)
        XCTAssertEqual(plan.wanted(order: order, never: []), "airpods")
        plan.changed(outputs: outputs("mac", "airpods"), current: "airpods", order: order, byAOM: true, at: 11)
        XCTAssertNil(plan.wanted(order: order, never: []))
        XCTAssertNil(plan.picked, "AOM's own move is no one's pick")
        // They go back in the case; macOS chooses the television.
        plan.changed(outputs: outputs("mac", "tv"), current: "tv", order: order, at: 100)
        XCTAssertEqual(plan.wanted(order: order, never: []), "mac")
    }

    func testAScreenDoesNotTakeTheSound() {
        var plan = SoundOutputOrder(outputs: outputs("mac"), current: "mac")
        plan.changed(outputs: outputs("mac", "tv"), current: "mac", order: order, at: 10)
        XCTAssertNil(plan.wanted(order: order, never: []))
        plan.changed(outputs: outputs("mac", "tv"), current: "tv", order: order, at: 11)
        XCTAssertEqual(plan.wanted(order: order, never: []), "mac")
    }

    func testAPickByHandStaysUntilItLeavesOrSomethingHigherIsPutOn() {
        var plan = SoundOutputOrder(outputs: outputs("mac", "airpods", "tv"), current: "airpods")
        plan.changed(outputs: outputs("mac", "airpods", "tv"), current: "tv", order: order, at: 100)
        XCTAssertEqual(plan.picked, "tv")
        XCTAssertNil(plan.wanted(order: order, never: ["tv"]), "even where sound never goes by itself")
        // The AirPods leave: the pick stands.
        plan.changed(outputs: outputs("mac", "tv"), current: "tv", order: order, at: 200)
        XCTAssertNil(plan.wanted(order: order, never: []))
        // And are put on again: they are higher.
        plan.changed(outputs: outputs("mac", "tv", "airpods"), current: "tv", order: order, at: 300)
        XCTAssertEqual(plan.wanted(order: order, never: []), "airpods")
        // The television goes.
        var other = SoundOutputOrder(outputs: outputs("mac", "tv"), current: "mac")
        other.changed(outputs: outputs("mac", "tv"), current: "tv", order: order, at: 100)
        other.changed(outputs: outputs("mac", "usb"), current: "mac", order: order, at: 200)
        XCTAssertEqual(other.wanted(order: order, never: []), "usb")
    }

    func testARoomIsAlwaysAPick() {
        var plan = SoundOutputOrder(outputs: outputs("mac"), current: "mac")
        plan.changed(outputs: outputs("mac", "homepod"), current: "homepod", order: order, at: 10)
        XCTAssertEqual(plan.picked, "homepod")
        XCTAssertNil(plan.wanted(order: order, never: []))
        plan.changed(outputs: outputs("mac"), current: "mac", order: order, at: 100)
        XCTAssertNil(plan.wanted(order: order, never: []))
    }

    func testNeverIsForWhatHappensByItself() {
        var plan = SoundOutputOrder(outputs: outputs("tv"), current: "tv")
        plan.changed(outputs: outputs("tv", "mac"), current: "tv", order: ["tv", "mac"], at: 10)
        XCTAssertNil(plan.wanted(order: ["tv", "mac"], never: ["tv"]), "it was playing there already")
        plan.changed(outputs: outputs("mac"), current: "mac", order: ["tv", "mac"], at: 20)
        plan.changed(outputs: outputs("mac", "tv"), current: "tv", order: ["tv", "mac"], at: 30)
        XCTAssertEqual(plan.wanted(order: ["tv", "mac"], never: ["tv"]), "mac")
    }

    func testTheFirstOrderAndNewDevices() {
        let found: [(uid: String, kind: SoundOutputOrder.Kind)] = [("tv", .screen), ("mac", .builtIn), ("usb", .plugged), ("airpods", .worn), ("tv2", .screen)]
        XCTAssertEqual(SoundOutputOrder.firstOrder(found), ["airpods", "usb", "mac", "tv", "tv2"])
        XCTAssertEqual(SoundOutputOrder.adding(["new", "mac"], to: ["mac"]), ["mac", "new"])
        XCTAssertEqual(SoundOutputOrderService.kind(kAudioDeviceTransportTypeBluetooth), .worn)
        XCTAssertEqual(SoundOutputOrderService.kind(kAudioDeviceTransportTypeHDMI), .screen)
        XCTAssertEqual(SoundOutputOrderService.kind(kAudioDeviceTransportTypeBuiltIn), .builtIn)
    }
}
