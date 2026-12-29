import XCTest
@testable import AllOfMacOS

final class BusyPanel913ProbeTests: XCTestCase {
    func testFootprintsAreOnlyAskedForExactCPUContenders() {
        var rows = (0..<500).map { i in
            ProcessTools.Sample(pid: pid_t(i), cpu: Double(max(0, 8 - i)), memory: Int64(i * 9), uid: 501, name: "p\(i)")
        }
        // A helper lifts p6 into an exact tie at the cutoff. RSS and
        // footprint disagree; the latter must still decide which app appears.
        rows.append(.init(pid: 500, cpu: 3, memory: 1, uid: 501, name: "p6"))
        func bytes(_ pid: pid_t) -> UInt64? { pid == 6 ? nil : UInt64(pid + 1) }
        let old = rows.map { AOMBusyApp.Part(group: $0.name, cpu: $0.cpu,
            bytes: bytes($0.pid) ?? UInt64($0.memory)) }
        var queried: [pid_t] = []
        let result = AOMBusyApp.sampled(rows, cores: 2, count: 4, group: { $0.name }, footprint: {
            queried.append($0); return bytes($0)
        }, name: { $0 })
        XCTAssertEqual(result, AOMBusyApp.busiest(old, cores: 2, count: 4) { $0 })
        XCTAssertEqual(queried.sorted(), [0, 1, 2, 3, 6, 500])
        print("PROBE system-footprints before=\(rows.count) after=\(queried.count) equal=true")
    }

    func testAllIdleTiesStillUseFootprintNotRSS() {
        let rows = (0..<9).map { i in
            ProcessTools.Sample(pid: pid_t(i), cpu: 0, memory: Int64(9 - i), uid: 501, name: "p\(i)")
        }
        var probes = 0
        let result = AOMBusyApp.sampled(rows, cores: 0, count: 4, group: { $0.name },
            footprint: { probes += 1; return UInt64($0) }, name: { $0 })
        XCTAssertEqual(result.map(\.id), ["p8", "p7", "p6"])
        XCTAssertEqual(probes, 9)
    }
}
