import Foundation
import XCTest

/// Compare identical inputs in one process. No pass/fail threshold on runner load.
enum Speed99 {
    static func compare<T: Equatable>(_ label: String, before: () -> T, after: () -> T) {
        let expected = before()
        XCTAssertTrue(expected == after())
        var times = [[Double](), [Double]()]
        for index in [0,1,1,0,1,0,0,1,0,1,1,0,1,0,0,1] {
            let start = DispatchTime.now().uptimeNanoseconds
            let result = index == 0 ? before() : after()
            let took = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
            XCTAssertTrue(result == expected)
            times[index].append(took)
        }
        let ms = times.map { values -> Double in
            let s = values.sorted()
            return (s[3] + s[4]) / 2
        }
        let machine = ProcessInfo.processInfo
        print("PROBE \(label) n=8 cpu=\(machine.processorCount) os=\(machine.operatingSystemVersionString) beforeMs=\(ms[0]) afterMs=\(ms[1]) ratio=\(ms[0] / ms[1])")
    }
}
