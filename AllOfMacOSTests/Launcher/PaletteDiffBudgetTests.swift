import Foundation
import XCTest
@testable import AOMCore

/// Synthetic strings only. No clipboard access, live launcher or paste events.
final class PaletteDiffBudgetTests: XCTestCase {
    private typealias Diff = PaletteTextDiff

    private var measuresLargeFixtures: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["GITHUB_ACTIONS"] == "true"
            && (env["GITHUB_REF"] == "refs/heads/dot/audit-text-diff-budget" || env["AOM_TEXTDIFF_BENCH"] == "1")
    }

    func testDisjointDuplicatesKeepOrderCountsAndLiteralNewlineMarker() throws {
        let a = "head\r\nold\r\nold\r\nleft\r\ntail\r\n"
        let b = "head\nnew\nnew\ntail\n"
        let edit = Diff.LineChange.changed(old: "old", new: "new", oldSpan: 0..<3, newSpan: 0..<3)
        XCTAssertEqual(Diff.lines(a, b), [.same("head"), edit, edit, .removed("left"), .same("tail"),
                                         .same(Diff.newlineAtEnd + "\n")])
        guard case .complete(let report)? = Diff.review(a, b) else { return XCTFail("No complete result") }
        XCTAssertEqual(report.rows.map(\.copy), ["new", "new", "left"])
        XCTAssertEqual(report.tally, "2 changed, 1 removed")
        XCTAssertEqual(Diff.changes(b, a).last, .added("left"))
        XCTAssertFalse(Diff.changes("a\n", "a\n" + Diff.newlineAtEnd).isEmpty)
        XCTAssertEqual(Diff.changes("left\ncafé\na", "right\ncafe\u{301}\nb").count, 2)
        XCTAssertEqual(Diff.changes("a\r\nb\r\n", "a\nb\n"), [])
    }

    func testLargeDisjointMiddleAndSharedRepeatedLineStayExact() throws {
        let left = ["head"] + Array(repeating: "🍏", count: 2_500) + ["tail"]
        let right = ["head"] + Array(repeating: "🍎", count: 2_500) + ["tail"]
        let changes = Diff.changes(left.joined(separator: "\n"), right.joined(separator: "\n"))
        XCTAssertEqual(changes.count, 2_500)
        XCTAssertEqual(changes.first, .changed(old: "🍏", new: "🍎", oldSpan: 0..<1, newSpan: 0..<1))

        // No product-sized reference matrix. At most two shared lines
        // are possible; both must match even with the trace exhausted.
        let old = ["left", "같음", "같음", "같음"] + Array(repeating: "L", count: 2_000)
        let new = ["right", "같음", "같음"] + Array(repeating: "R", count: 4_000)
        let script = Diff.lines(old.joined(separator: "\n"), new.joined(separator: "\n"))
        assertScript(script, reconstructs: old, and: new, common: 2)
    }

    func testNearbyEditsUseTheBoundedTraceAndNeverTreatItsExhaustionAsEquality() throws {
        var before = (0..<2100).map { "row \($0)" }
        var after = before
        after[0] = "first"
        after[2099] = "last"
        XCTAssertEqual(Diff.changes(before.joined(separator: "\n"), after.joined(separator: "\n")).count, 2)
        before = ["a", "b", "a", "c"]; after = ["b", "a", "a", "d"]
        let ids = try Diff.numbered(before, after, shouldStop: { false })
        XCTAssertNil(try Diff.myers(before, after, x: ids.x, y: ids.y, distanceLimit: 1, shouldStop: { false }))
        let complete = try XCTUnwrap(Diff.myers(before, after, x: ids.x, y: ids.y, distanceLimit: 4, shouldStop: { false }))
        assertScript(complete, reconstructs: before, and: after, common: 2)
    }

    func testLinearFallbackHasTheTablesOptimumAcrossAmbiguousRepeats() throws {
        // Compare optimum length and ordered matches, not just row count.
        let patterns: [[Int32]] = [[], [1], [2, 1], [1, 2, 1], [2, 3, 1, 3], [1, 1, 1, 1],
                                   [3, 1, 2, 2, 1, 3], [2, 1, 2, 3, 3, 3, 1, 2, 1]]
        for x in patterns {
            for y in patterns {
                let matches = try Diff.linearMatches(x, y, shouldStop: { false })
                let table = try Diff.tableScript(x.map { String($0) }, y.map { String($0) }, x: x, y: y, shouldStop: { false })
                XCTAssertEqual(matches.count, table.filter { if case .same = $0 { return true }; return false }.count)
                var last = (-1, -1)
                for pair in matches {
                    XCTAssertGreaterThan(pair.0, last.0); XCTAssertGreaterThan(pair.1, last.1)
                    XCTAssertEqual(x[pair.0], y[pair.1]); last = pair
                }
            }
        }
    }

    func testTooLargeIsSeparateFromEqualAndCancelled() {
        let manyLines = String(repeating: "\n", count: Diff.lineLimit)
        XCTAssertEqual(Diff.review(manyLines, "x"), .tooLarge)
        guard case .complete(let report)? = Diff.review(manyLines, manyLines) else { return XCTFail("Equal input") }
        XCTAssertTrue(report.rows.isEmpty)
        // Two shared values, very different lengths, high product: neither
        // the empty-intersection proof nor a small trace can decide this.
        let left = "left\na\nb\n" + String(repeating: "L\n", count: 2_000)
        let right = "right\nb\na\n" + String(repeating: "R\n", count: 10_000)
        XCTAssertEqual(Diff.review(left, right), .tooLarge)
        XCTAssertNil(Diff.review(left, right, shouldStop: { true }))
        var checks = 0
        XCTAssertThrowsError(try Diff.linearMatches([1, 2, 3, 4], [2, 1, 4, 3], shouldStop: {
            checks += 1
            return checks >= 3
        }))
        checks = 0
        XCTAssertNil(Diff.review(String(repeating: "가", count: 8_000) + "1", String(repeating: "가", count: 8_000) + "2") {
            checks += 1
            return checks >= 9
        })
    }

    func testLongLineShowsTheActualGraphemeChangeAndCopiesTheEntireNewLine() {
        let prefix = String(repeating: "한", count: 15_000)
        let suffix = String(repeating: "끝", count: 900)
        let old = prefix + "👍🏽" + suffix, new = prefix + "👍🏿" + suffix
        guard case .complete(let report)? = Diff.review(old, new), let row = report.rows.first else {
            return XCTFail("Expected one long line")
        }
        XCTAssertTrue(row.preview.contains("[👍🏿]"))
        XCTAssertTrue(row.before?.contains("[👍🏽]") == true)
        XCTAssertLessThan(row.preview.count, 250)
        XCTAssertEqual(row.copy, new)
        XCTAssertEqual(Diff.Report.excerpt("a", span: 1..<1), "a‸")
    }

    @MainActor
    func testCopyGuardRejectsExpiredHiddenOrSingleUseAndChecksWriteResult() throws {
        let job = PaletteDiffJob.shared
        job.clear()
        defer { job.clear() }
        var a = ClipboardEntry(title: "Before", text: "left\ngone", items: [])
        var b = ClipboardEntry(title: "After", text: "right", items: [])
        let now = Date(timeIntervalSince1970: 1000)
        XCTAssertNotNil(job.comparison("left\ngone", "right", ready: {}))
        let page = try XCTUnwrap(job.page)
        var writes: [String] = []
        @MainActor func copy(_ index: Int, hidden: UUID? = nil, success: Bool = true) -> PaletteDiffJob.CopyOutcome {
            job.copy(at: index, on: page, left: a, right: b, now: now,
                     visibleText: { $0.id == hidden ? nil : $0.text },
                     write: { writes.append($0); return success })
        }
        a.expiresAt = now
        XCTAssertEqual(copy(0), .changed)
        a.expiresAt = nil
        b.expiresAt = now
        XCTAssertEqual(copy(1), .changed)
        b.expiresAt = nil
        XCTAssertEqual(copy(0, hidden: b.id), .changed)
        XCTAssertEqual(copy(1, hidden: a.id), .changed)
        a.burnAfterPaste = true
        b.burnAfterPaste = true
        XCTAssertEqual(copy(0), .singleUse)
        XCTAssertEqual(copy(1), .singleUse)
        XCTAssertTrue(writes.isEmpty)
        b.burnAfterPaste = nil
        XCTAssertEqual(copy(0, success: false), .failed)
        XCTAssertEqual(copy(0), .copied)
        XCTAssertEqual(copy(1), .singleUse)
        a.burnAfterPaste = nil
        XCTAssertEqual(copy(1), .copied)
        XCTAssertEqual(writes, ["right", "right", "gone"])
        job.clear()
        XCTAssertEqual(copy(0), .changed)
        XCTAssertEqual(writes.count, 3)
    }

    func testCopyDistinguishesTrailingLineBreakFromALiteralMarker() {
        guard case .complete(let added)? = Diff.review("line", "line\n"),
              case .complete(let literal)? = Diff.review("line", "line\n" + Diff.newlineAtEnd)
        else { return XCTFail("Expected completed reports") }
        XCTAssertEqual(added.rows.first?.isLineBreak, true)
        XCTAssertEqual(added.rows.first?.copy, "\n")
        XCTAssertEqual(literal.rows.first?.isLineBreak, false)
        XCTAssertEqual(literal.rows.first?.copy, Diff.newlineAtEnd)
    }

    @MainActor
    func testEquivalentButReplacedTextDoesNotCopyOldBytes() throws {
        let job = PaletteDiffJob.shared
        job.clear()
        defer { job.clear() }
        let composed = "café", decomposed = "cafe\u{301}"
        XCTAssertNotNil(job.comparison("apple", composed, ready: {}))
        let stale = try XCTUnwrap(job.page)
        XCTAssertNil(job.line(at: 0, on: stale, old: "apple", new: decomposed))
        XCTAssertNotNil(job.comparison("apple", decomposed, ready: {}))
        let current = try XCTUnwrap(job.page)
        XCTAssertNotEqual(stale, current)
        let copy = try XCTUnwrap(job.line(at: 0, on: current, old: "apple", new: decomposed))
        XCTAssertEqual(Array(copy.utf8), Array(decomposed.utf8))
    }

    @MainActor
    func testSmallBytesManyLinesUseWorkerAndPagesRejectLateCopies() async throws {
        let job = PaletteDiffJob.shared
        job.clear()
        defer { job.clear() }
        let left = (0..<203).map { "L\($0)" }.joined(separator: "\n")
        let right = (0..<203).map { "R\($0)" }.joined(separator: "\n")
        XCTAssertFalse(PaletteDiffJob.inline(left, right))
        XCTAssertTrue(PaletteDiffJob.inline("한글", "한국어"))
        let ready = expectation(description: "latest request")
        XCTAssertNil(job.comparison(left, right + "old") { XCTFail("Superseded callback") })
        XCTAssertNil(job.comparison(left, right + "cancelled") { XCTFail("Cleared callback") })
        job.clear()
        XCTAssertNil(job.comparison(left, right) { ready.fulfill() })
        await fulfillment(of: [ready], timeout: 10)
        guard case .complete(let report)? = job.comparison(left, right, ready: {}) else { return XCTFail("Missing result") }
        XCTAssertEqual(report.rows.count, 203)
        let first = try XCTUnwrap(job.page)
        XCTAssertEqual(first.range, 0..<100)
        XCTAssertNil(first.previous)
        XCTAssertEqual(job.line(at: 99, on: first, old: left, new: right), "R99")
        XCTAssertNil(job.line(at: 100, on: first, old: left, new: right))
        XCTAssertNil(job.line(at: 99, on: first, old: left, new: right + "!"))
        XCTAssertTrue(job.move(to: try XCTUnwrap(first.next), from: first))
        XCTAssertFalse(job.move(to: 100, from: first))
        XCTAssertNil(job.line(at: 99, on: first, old: left, new: right))
        let second = try XCTUnwrap(job.page)
        XCTAssertTrue(job.move(to: try XCTUnwrap(second.next), from: second))
        let third = try XCTUnwrap(job.page)
        XCTAssertEqual(third.range, 200..<203)
        XCTAssertNil(third.next)
        XCTAssertEqual(job.line(at: 202, on: third, old: left, new: right), "R202")
        XCTAssertTrue(job.move(to: try XCTUnwrap(third.previous), from: third))
        XCTAssertEqual(job.page, second)
        job.clear()
        XCTAssertNil(job.page)
        XCTAssertNil(job.line(at: 100, on: second, old: left, new: right))
    }

    /// Exercise the same numbering, pairing and previous algorithm choice
    /// on capped inputs. Larger workloads only run on this audit branch.
    func testExactDisjointAlgorithmAB() throws {
        let measure = measuresLargeFixtures
        for n in (measure ? [1_000, 2_001] : [32]) {
            let old = (0..<n).map { "A\($0)" }.joined(separator: "\n")
            let new = (0..<n).map { "B\($0)" }.joined(separator: "\n")
            var oldMS: [Double] = [], newMS: [Double] = []
            let oldTrace = n > 2_000 ? (2 * n + 1) * (2 * n + 3) * 4 : 0
            // Never materialize large historical traces in CI.
            guard oldTrace <= 65_000_000 else { return XCTFail("Reference trace over budget") }
            for iteration in 0..<(measure ? 3 : 1) {
                var a: [Diff.LineChange] = [], b: [Diff.LineChange] = []
                for reference in (iteration.isMultiple(of: 2) ? [true, false] : [false, true]) {
                    let start = DispatchTime.now().uptimeNanoseconds
                    if reference {
                        let x = Diff.split(old), y = Diff.split(new)
                        let ids = try Diff.numbered(x, y, shouldStop: { false })
                        let ops: [Diff.LineChange]
                        if n <= 2_000 {
                            ops = try Diff.tableScript(x, y, x: ids.x, y: ids.y, shouldStop: { false })
                        } else {
                            ops = try XCTUnwrap(Diff.myers(x, y, x: ids.x, y: ids.y, distanceLimit: n + n, shouldStop: { false }))
                        }
                        a = try Diff.paired(ops, includeSame: false, shouldStop: { false })
                    } else {
                        b = try Diff.compare(old, new, includeSame: false, interactive: true, shouldStop: { false })
                    }
                    let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
                    if reference { oldMS.append(ms) } else { newMS.append(ms) }
                }
                XCTAssertEqual(a, b)
                XCTAssertEqual(b.count, n)
            }
            if measure {
                print("TEXTDIFF_AB rows=\(n) old_ms=\(oldMS) new_ms=\(newMS) old_trace_bytes=\(oldTrace) new_trace_bytes=0")
            }
        }
    }

    /// Exercise large production reports *without* building the old full
    /// trace. The historical bytes are arithmetic, not an RSS reading.
    func testBoundedReportCountsAndLinearCrossover() throws {
        let measure = measuresLargeFixtures
        for n in (measure ? [5_000, 10_000] : [32]) {
            let old = (0..<n).map { "A\($0)" }.joined(separator: "\n")
            let new = (0..<n).map { "B\($0)" }.joined(separator: "\n")
            let start = DispatchTime.now().uptimeNanoseconds
            guard case .complete(let report)? = Diff.review(old, new) else { return XCTFail("Missing report") }
            let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
            XCTAssertEqual(report.rows.count, n)
            XCTAssertEqual(report.rows.last?.copy, "B\(n - 1)")
            XCTAssertEqual(report.tally, "\(n) changed")
            if measure {
                let historical = (2 * n + 1) * (2 * n + 3) * 4
                print("TEXTDIFF_REPORT rows=\(n) report_ms=\(ms) old_trace_estimated_bytes=\(historical) new_trace_bytes=0")
            }
        }
        // With >4M cells and >1024 extra lines the table and short trace
        // are both bypassed. Crossed anchors allow one and only one match.
        let left = ["left", "A", "B"] + Array(repeating: "L", count: measure ? 1_097 : 7)
        let right = ["right", "B", "A"] + Array(repeating: "R", count: measure ? 3_697 : 9)
        let edits = try Diff.compare(left.joined(separator: "\n"), right.joined(separator: "\n"),
                                     includeSame: true, interactive: true, shouldStop: { false })
        assertScript(edits, reconstructs: left, and: right, common: 1)
    }

    private func assertScript(_ script: [Diff.LineChange], reconstructs old: [String], and new: [String], common: Int) {
        var left: [String] = [], right: [String] = []
        var matches = 0
        for edit in script {
            switch edit {
            case .same(let line): left.append(line); right.append(line); matches += 1
            case .removed(let line): left.append(line)
            case .added(let line): right.append(line)
            case .changed(let x, let y, _, _): left.append(x); right.append(y)
            }
        }
        XCTAssertEqual(left, old); XCTAssertEqual(right, new); XCTAssertEqual(matches, common)
    }
}
