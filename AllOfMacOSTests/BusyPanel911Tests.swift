import XCTest
@testable import AllOfMacOS

final class BusyPanel911Tests: XCTestCase {
    private func previous(_ parts: [AOMBusyApp.Part], cores: Int, count: Int, least: Int = 3,
                          name: (String) -> String) -> [AOMBusyApp] {
        var totals: [String: (cpu: Double, bytes: UInt64)] = [:]
        for part in parts {
            let old = totals[part.group] ?? (0, 0)
            totals[part.group] = (old.cpu + part.cpu, old.bytes &+ part.bytes)
        }
        let sorted = totals.map { (id: $0.key, cpu: $0.value.cpu / Double(max(1, cores)), bytes: $0.value.bytes) }
            .sorted { ($0.cpu, $0.bytes, $1.id) > ($1.cpu, $1.bytes, $0.id) }
        return sorted.prefix(count).enumerated().filter { $0.offset < least || $0.element.cpu >= 0.5 }
            .map { AOMBusyApp(id: $0.element.id, name: name($0.element.id), cpu: min(100, $0.element.cpu), bytes: $0.element.bytes) }
    }

    func testPanelOrderingAndTies() {
        var parts: [AOMBusyApp.Part] = []
        for i in 0..<900 {
            let value = i % 4 == 0 ? 0.0 : Double(i % 90) / 100
            parts.append(.init(group: "app \(i % 560)", cpu: value, bytes: UInt64(i % 11)))
        }
        for count in [0, 1, 4, 16, 17, 1000] {
            for cores in [0, 1, 8] {
                XCTAssertEqual(previous(parts, cores: cores, count: count) { $0 },
                               AOMBusyApp.busiest(parts, cores: cores, count: count) { $0 })
            }
        }
        Speed99.compare("panel-top4-900", before: { self.previous(parts, cores: 8, count: 4) { $0 } },
                        after: { AOMBusyApp.busiest(parts, cores: 8, count: 4) { $0 } })
    }
}
