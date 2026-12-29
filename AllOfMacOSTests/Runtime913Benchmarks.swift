import Darwin
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// Paired measurements, not release thresholds. Both paths see the same 20
/// inputs, in alternating order. Logs describe just these isolated fixtures,
/// not the CPU/energy of a complete panel or SwiftUI keystroke.
@MainActor
final class Runtime913Benchmarks: XCTestCase {
    private let rounds = 20

    private func paired<T: Equatable>(_ label: String, before: (Int) -> T, after: (Int) -> T) {
        func timed(_ run: () -> T) -> (T, Double) {
            let start = DispatchTime.now().uptimeNanoseconds
            let value = run()
            return (value, Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        }
        var old = [Double](), new = [Double]()
        for i in 0..<rounds {
            let lhs: (T, Double), rhs: (T, Double)
            if i.isMultiple(of: 2) {
                lhs = timed { before(i) }; rhs = timed { after(i) }
            } else {
                rhs = timed { after(i) }; lhs = timed { before(i) }
            }
            XCTAssertEqual(lhs.0, rhs.0, "\(label), round \(i)")
            old.append(lhs.1); new.append(rhs.1)
        }
        old.sort(); new.sort()
        let half = rounds / 2, tail = Int(ceil(Double(rounds) * 0.95)) - 1
        let old50 = (old[half - 1] + old[half]) / 2, new50 = (new[half - 1] + new[half]) / 2
        let old95 = old[tail], new95 = new[tail]
        func f(_ v: Double) -> String { String(format: "%.3f", v) }
        print("PROBE \(label) pairs=\(rounds) before_p50_ms=\(f(old50)) after_p50_ms=\(f(new50)) " +
              "before_p95_ms=\(f(old95)) after_p95_ms=\(f(new95)) p50_ratio=\(f(old50 / new50)) p95_ratio=\(f(old95 / new95))")
    }

    func testBusyPanelFootprintPairs() {
        var samples = (0..<500).map { i in
            ProcessTools.Sample(pid: pid_t(i), cpu: Double(max(0, 8 - i)), memory: Int64(i * 9), uid: 501, name: "p\(i)")
        }
        samples.append(.init(pid: 500, cpu: 3, memory: 1, uid: 501, name: "p6"))
        // Exercise the actual read-only syscall on this CI test process only.
        // Use reproducible bytes for ranking so changing runner RSS or the
        // presence of unrelated processes cannot alter the compared outputs.
        let ownPID = getpid()
        var oldCalls = 0, newCalls = 0, readable = 0
        func probe(_ pid: pid_t) -> UInt64? {
            if FocusSystemProbes.footprint(of: ownPID) != nil { readable += 1 }
            return pid == 6 ? nil : UInt64(pid + 1)
        }
        paired("perf01-system-group-and-footprint rows=501 groups=500", before: { _ in
            let parts = samples.map { row -> AOMBusyApp.Part in
                oldCalls += 1
                return .init(group: row.name, cpu: row.cpu, bytes: probe(row.pid) ?? UInt64(row.memory))
            }
            return AOMBusyApp.busiest(parts, cores: 2, count: 4) { $0 }
        }, after: { _ in
            AOMBusyApp.sampled(samples, cores: 2, count: 4, group: { $0.name }, footprint: {
                newCalls += 1; return probe($0)
            }, name: { $0 })
        })
        XCTAssertEqual(oldCalls, rounds * 501); XCTAssertEqual(newCalls, rounds * 6)
        print("PROBE perf01 pairs=\(rounds) footprints_per_read=\(oldCalls / rounds)->\(newCalls / rounds) self_pid_readable=\(readable)/\(oldCalls + newCalls)")
    }

    func testScratchpadSingleLineEdits() {
        // Mixed note: 799 prose lines, 200 stable formulas, 1 edited formula.
        let head = (0..<999).map { i in i.isMultiple(of: 5) ? "\(i) + 1 =" : "Follow up item \(i)" }.joined(separator: "\n")
        func note(_ i: Int) -> String { head + "\n\(10_000 + i) / 2 =" }
        let inputs = (0..<rounds).map(note)
        var cache = ScratchpadMath.AnswerCache(), newEvaluations = 0, oldAnswers = 0
        XCTAssertEqual(cache.answers(in: note(-1)).count, 201) // warm, as during editing
        paired("perf03-scratchpad-new-line-value lines=1000 formula_lines=201", before: { i in
            let answers = ScratchpadMath.answers(in: inputs[i])
            oldAnswers += answers.count // all baseline formulas here are unique and valid.
            return answers
        }, after: { i in
            cache.answers(in: inputs[i]) { expression, locale in
                newEvaluations += 1
                return AOMCalculator.evaluate(expression, locale: locale)?.display
            }
        })
        XCTAssertEqual(oldAnswers, rounds * 201); XCTAssertEqual(newEvaluations, rounds)
        print("PROBE perf03 pairs=\(rounds) formula_evaluations_per_edit=\(oldAnswers / rounds)->\(newEvaluations / rounds)")
    }
}
