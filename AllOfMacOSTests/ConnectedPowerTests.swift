import XCTest
@testable import AllOfMacOS

@MainActor
final class ConnectedPowerTests: XCTestCase {
    private final class Source: SystemSignalProvider {
        var report: ((SystemSignal) -> Void)?
        func start(_ needs: Set<SignalSource>, emit: @escaping (SystemSignal) -> Void) {
            XCTAssertEqual(needs, [.battery])
            report = emit
        }
        func stop() { report = nil }
    }

    func testPowerAndChargeUseOneReadingWithoutInventingAnAdapterOnWake() {
        let source = Source()
        var runs: [UUID] = []
        let monitor = SystemTriggerMonitor(provider: source, execute: { id, _ in runs.append(id) })
        defer { monitor.unregisterAll() }
        let kinds: [SystemTriggerKind] = [.powerSourceChanged(ac: false), .powerSourceChanged(ac: true), .batteryBelow(20)]
        let rules = kinds.map { kind in
            var trigger = Trigger(name: "Fixture", input: .systemEvent(kind))
            trigger.actions = [TriggerAction(actionType: .playPause)]
            return trigger
        }
        monitor.registerTriggers(rules)
        func send(_ power: SystemConditions) {
            source.report?(.battery(percent: power.batteryPercent, onAC: power.onAC))
        }
        send(SystemConditions(displayCount: 1))
        send(SystemConditions(batteryPercent: 20, powerSource: "ac", displayCount: 1))
        XCTAssertTrue(runs.isEmpty)
        let low = SystemConditions(batteryPercent: 19, powerSource: "battery", displayCount: 1)
        send(low)
        send(SystemConditions(displayCount: 1))
        send(low)
        XCTAssertEqual(runs, [rules[0].id, rules[2].id])
        let scene = MenuBarSceneContext(onBattery: low.onAC.map { !$0 }, batteryPercent: low.batteryPercent,
                                        externalDisplays: 0, weekday: 1, minute: 0)
        XCTAssertTrue(MenuBarSceneEngine.matches(.batteryAtMost(19), scene))
        monitor.registerTriggers(rules)
        send(SystemConditions(powerSource: "ac", displayCount: 1))
        XCTAssertEqual(runs.count, 2)
    }
}
